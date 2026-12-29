using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Evron;

/// O mundo como pasta portátil (especificação 8.4, aceite 12): Evron.world/ com world.sqlite, clock.json (o relógio) e manifest.json
/// (formato, versão do esquema, data e o SHA-256 de cada arquivo). Exportar copia o banco com VACUUM INTO (cópia consistente com o banco
/// aberto); o export é montado em uma pasta temporária e publicado com uma única renomeação. Importar verifica tudo ANTES de trocar o banco do usuário e guarda o
/// banco anterior ao lado. O conteúdo importado não é confiável: nada nele é executado, e um esquema mais novo é recusado.
public partial class Registry
{
    public const string WorldFormat = "evron.world";
    public const int WorldFormatVersion = 3;  // 2: "base", o planeta por baixo das edições; 3: os mapas do planeta em maps/
    private const string MapsPrefix = "maps/", PlanetHeight = "height_4096x2048.f32", PlanetInfo = "mundo.json";

    // Só mapas: o nome vem de um manifesto que não é confiável, e a pasta do mundo também guarda o banco e o relógio.
    static bool IsMapName(string name) => name != "" && Path.GetFileName(name) == name && !name.Contains(':')
        && (name == PlanetInfo || Path.GetExtension(name) is ".png" or ".f32" or ".rgbaf" or ".rgh");

    /// O SHA-256 da altitude de base do mundo aberto; "" = Evron. O banco só vale sobre ela.
    public string WorldBase { get; set; } = "";

    /// Exporta o mundo aberto para a pasta dir (criada se faltar). clockPath: o salvamento do relógio ("" ou inexistente = sem relógio).
    /// mapsDir: a pasta de um planeta gerado, para a exportação levar os mapas dele ("" = sem mapas).
    /// Devolve "" se deu certo, senão o motivo.
    public string ExportWorld(string dir, string clockPath, string mapsDir)
    {
        string? staging = null;
        try
        {
            dir = Path.TrimEndingDirectorySeparator(Path.GetFullPath(dir));
            if (Directory.Exists(dir) || File.Exists(dir))
                return "já existe uma exportação nesse caminho";
            staging = dir + ".tmp-" + Guid.NewGuid().ToString("N");
            Directory.CreateDirectory(staging);
            string db = Path.Combine(staging, "world.sqlite");
            _db.Run("vacuum into @0", db);
            var files = new JsonObject { ["world.sqlite"] = Describe(db) };
            if (clockPath != "" && File.Exists(clockPath))
            {
                string clock = Path.Combine(staging, "clock.json");
                File.Copy(clockPath, clock);
                files["clock.json"] = Describe(clock);
            }
            if (mapsDir != "")
            {
                Directory.CreateDirectory(Path.Combine(staging, "maps"));
                foreach (var source in Directory.GetFiles(mapsDir))
                {
                    string name = Path.GetFileName(source);
                    if (!IsMapName(name)) continue;
                    string copy = Path.Combine(staging, "maps", name);
                    File.Copy(source, copy);
                    files[MapsPrefix + name] = Describe(copy);
                }
                if (!files.ContainsKey(MapsPrefix + PlanetHeight) || !files.ContainsKey(MapsPrefix + PlanetInfo))
                    return "faltam a altitude ou o mundo.json do planeta";
            }
            var manifest = new JsonObject
            {
                ["format"] = WorldFormat,
                ["format_version"] = mapsDir != "" ? WorldFormatVersion : WorldBase == "" ? 1 : 2,  // assim um programa antigo aceita o Evron e recusa os outros
                ["base"] = WorldBase,
                ["schema_version"] = _db.SchemaVersion(),
                ["exported_at"] = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                ["files"] = files,
            };
            File.WriteAllText(Path.Combine(staging, "manifest.json"), manifest.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
            Directory.Move(staging, dir);
            return "";
        }
        catch (Exception e)
        {
            return "não consegui exportar: " + e.Message;
        }
        finally
        {
            if (staging != null && Directory.Exists(staging))
            {
                try
                {
                    Directory.Delete(staging, true);  // a pasta temporária é nossa (nome com GUID)
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }

    /// Confere uma pasta exportada sem mudar nada: manifesto, formato, hashes, integridade do SQLite e versão do esquema.
    /// Devolve "" se pode ser importada, senão o motivo.
    public string CheckWorld(string dir)
    {
        try
        {
            string manifestPath = Path.Combine(dir, "manifest.json");
            if (!File.Exists(manifestPath)) return "a pasta não tem manifest.json";
            var manifest = JsonNode.Parse(File.ReadAllText(manifestPath)) as JsonObject;
            if (manifest == null || (string?)manifest["format"] != WorldFormat) return "não é um mundo do Evron";
            if ((int?)manifest["format_version"] is not int fv || fv > WorldFormatVersion) return "formato de uma versão mais nova do Evron";
            if (manifest["files"] is not JsonObject files || files["world.sqlite"] == null) return "o manifesto não lista o world.sqlite";
            string madeOn = (string?)manifest["base"] ?? "";
            if (files.ContainsKey(MapsPrefix + PlanetHeight))  // traz o planeta: entra como um mundo novo
            {
                if (!files.ContainsKey(MapsPrefix + PlanetInfo)) return "falta o mundo.json do planeta";
                if ((string?)files[MapsPrefix + PlanetHeight]?["sha256"] != madeOn) return "a altitude do planeta não é a do banco";
            }
            else if (madeOn != WorldBase) return "ele foi feito sobre outro planeta: abra esse planeta antes de importar";
            if (File.Exists(Path.Combine(dir, "clock.json")) && !files.ContainsKey("clock.json"))
                return "clock.json existe, mas não está listado no manifesto";
            foreach (var (name, info) in files)
            {
                if (name != "world.sqlite" && name != "clock.json" && !(name.StartsWith(MapsPrefix) && IsMapName(name[MapsPrefix.Length..]))) return $"arquivo inesperado no manifesto: {name}";
                string path = Path.Combine(dir, name);
                if (!File.Exists(path)) return $"falta {name}";
                if (Sha256(path) != (string?)info?["sha256"]) return $"{name} não confere com o manifesto (arquivo alterado ou corrompido)";
            }
            var check = new WorldDb();
            check.Open(Path.Combine(dir, "world.sqlite"));
            try
            {
                if (check.QueryText("PRAGMA integrity_check") != "ok") return "o banco está corrompido";
                if (check.SchemaVersion() > Migrations.Length) return "o banco é de uma versão mais nova do Evron";
            }
            finally { check.Close(); }
            return "";
        }
        catch (Exception e)
        {
            return "não consegui ler a pasta: " + e.Message;
        }
    }

    /// Troca o banco (dbPath) e o relógio (clockPath) do usuário pelos da pasta, depois de CheckWorld. O banco e o relógio anteriores
    /// ficam ao lado com o sufixo .antes-importacao. Este Registry não pode estar com dbPath aberto. Devolve "" ou o motivo.
    public string ImportWorld(string dir, string dbPath, string clockPath)
    {
        string why = CheckWorld(dir);
        if (why != "") return why;
        var changes = new List<(string Destination, string? Stage, string Backup, bool Existed)>();
        var installed = new Stack<(string Destination, string Backup, bool Existed)>();
        string suffix = ".evron-import-" + Guid.NewGuid().ToString("N");
        try
        {
            var manifest = JsonNode.Parse(File.ReadAllText(Path.Combine(dir, "manifest.json")))!;
            var files = manifest["files"]!.AsObject();
            void Stage(string destination, string? name)
            {
                if (Directory.Exists(destination)) throw new IOException("O destino é uma pasta: " + destination);
                string? staged = name == null ? null : destination + suffix;
                string backup = destination + ".antes-importacao";
                bool existed = File.Exists(destination);
                changes.Add((destination, staged, backup, existed));
                if (staged != null)
                {
                    File.Copy(Path.Combine(dir, name!), staged);
                    if (Sha256(staged) != (string?)files[name!]!["sha256"])
                        throw new IOException(name + " mudou durante a importação");
                }
                if (existed) File.Copy(destination, backup, true);
            }
            Stage(dbPath + "-journal", null);
            Stage(dbPath, "world.sqlite");
            if (clockPath != "")
            {
                Stage(clockPath, files.ContainsKey("clock.json") ? "clock.json" : null);
                Stage(clockPath + ".bak", null);
            }
            foreach (var change in changes)
            {
                if (change.Stage == null) File.Delete(change.Destination);
                else File.Move(change.Stage, change.Destination, true);
                installed.Push((change.Destination, change.Backup, change.Existed));
            }
            return "";
        }
        catch (Exception e)
        {
            string restoreError = "";
            while (installed.TryPop(out var change))
            {
                try
                {
                    if (change.Existed) File.Copy(change.Backup, change.Destination, true);
                    else File.Delete(change.Destination);
                }
                catch (Exception rollback) { restoreError += " Falha ao restaurar: " + rollback.Message; }
            }
            return "não consegui importar: " + e.Message + restoreError;
        }
        finally
        {
            foreach (var change in changes)
                if (change.Stage != null)
                    try { File.Delete(change.Stage); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }

    /// A pasta exportada traz os mapas do próprio planeta?
    public bool IsPlanetWorld(string dir)
    {
        try { return File.Exists(Path.Combine(dir, "maps", PlanetHeight)); }
        catch (Exception) { return false; }
    }

    /// Cria um mundo novo em worldsDir com o planeta, o banco e o relógio da pasta (nunca por cima de outro). Devolve
    /// {"folder": nome da pasta} ou {"why": o motivo}.
    public Godot.Collections.Dictionary ImportPlanet(string dir, string worldsDir)
    {
        string why = CheckWorld(dir);
        if (why != "") return new() { ["why"] = why };
        string? partial = null;
        try
        {
            var manifest = JsonNode.Parse(File.ReadAllText(Path.Combine(dir, "manifest.json")))!;
            var files = manifest["files"]!.AsObject();
            string stem = "importado-" + ((string)manifest["base"]!)[..8], folder = stem;
            for (int n = 2; Directory.Exists(Path.Combine(worldsDir, folder)); n++) folder = stem + "-" + n;
            partial = Path.Combine(worldsDir, folder + ".parcial-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(partial);
            foreach (var (name, info) in files)
            {
                string target = Path.Combine(partial, name == "world.sqlite" ? "evron_world.db" : name == "clock.json" ? "evron_world.json" : name[MapsPrefix.Length..]);
                File.Copy(Path.Combine(dir, name), target);
                if (Sha256(target) != (string?)info?["sha256"]) throw new IOException(name + " mudou durante a importação");
            }
            Directory.Move(partial, Path.Combine(worldsDir, folder));
            return new() { ["folder"] = folder };
        }
        catch (Exception e)
        {
            if (partial != null && Directory.Exists(partial)) Directory.Delete(partial, true);
            return new() { ["why"] = "não consegui importar: " + e.Message };
        }
    }

    static JsonObject Describe(string path) => new() { ["bytes"] = new FileInfo(path).Length, ["sha256"] = Sha256(path) };

    static string Sha256(string path)
    {
        using var f = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(f)).ToLowerInvariant();
    }
}
