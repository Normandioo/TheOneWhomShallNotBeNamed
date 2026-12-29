using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using Godot;

namespace Evron;

/// Os minerais e os outros recursos (PlanetProduce.cs) de um planeta gerado no banco: as jazidas de PlanetGenerator.Deposits viram pontos de recurso, com quantidade e teor.
/// Cada um dos dois grupos entra uma vez só (na criação ou pelo botão): um mundo que já tinha os minerais recebe só os outros. A origem é 'importada': a geração por regra troca apenas as 'gerada', e estas ficam.
public partial class Registry
{
    const string MineralsMigration = """
        alter table resource_type add column mineral text;         -- o código em PlanetGenerator.Minerals
        alter table resource_occurrence add column deposit text;   -- o nome do tipo de jazida ou da rocha
        alter table resource_occurrence add column size text;      -- o porte: pequena, média, grande, gigante ou rocha comum
        """;

    public const string OutcropSize = "rocha comum";

    static readonly Dictionary<string, string> MineralGroups = new()
    {
        ["ferrosos"] = "Metais do ferro e ligas", ["comuns"] = "Metais comuns", ["preciosos"] = "Metais preciosos", ["raros"] = "Raros e estratégicos",
        ["gemas"] = "Gemas", ["industriais"] = "Minerais industriais", ["construcao"] = "Construção", ["energia"] = "Energia",
        ["agricultura"] = "Agricultura", ["pecuaria"] = "Pecuária", ["produtos"] = "Produtos da natureza", ["formacoes"] = "Formações naturais", ["magicos"] = "Recursos mágicos",
    };

    // Quanto uma pessoa tira por mês, na unidade do mineral (kg nos preciosos e gemas, t no resto). Escolha de projeto; o autor muda em Editar.
    static readonly Dictionary<string, double> MinedPerPerson = new()
    {
        ["ferrosos"] = 0.5, ["comuns"] = 0.1, ["preciosos"] = 0.05, ["raros"] = 0.02, ["gemas"] = 0.02, ["industriais"] = 3, ["construcao"] = 10, ["energia"] = 5,
    };

    // (quantidade de uma jazida mediana, teor em %; 0 = não se aplica). A soma de um planeta fica na ordem de grandeza da Terra.
    static readonly Dictionary<string, (double Amount, double Grade)> MineralAmounts = new()
    {
        ["ferro"] = (8e7, 50), ["manganes"] = (4e6, 35), ["cromo"] = (4e6, 30), ["niquel"] = (3e5, 1.5),
        ["cobalto"] = (4e4, 0.2), ["molibdenio"] = (5e4, 0.1), ["vanadio"] = (4e4, 0.5), ["tungstenio"] = (9e3, 0.5),
        ["titanio"] = (1e6, 10), ["niobio"] = (6e4, 1), ["cobre"] = (5e5, 0.6), ["chumbo"] = (2e5, 4),
        ["zinco"] = (3e5, 6), ["estanho"] = (9e3, 0.5), ["aluminio"] = (9e6, 25), ["mercurio"] = (4e4, 0.5),
        ["antimonio"] = (4e3, 3), ["arsenio"] = (2e3, 1), ["bismuto"] = (2e3, 0.1), ["ouro"] = (3e4, 0.0003),
        ["prata"] = (5e5, 0.01), ["platina"] = (1e5, 0.0003), ["paladio"] = (2e5, 0.0003), ["litio"] = (7e4, 1),
        ["berilio"] = (5e2, 0.2), ["tantalo"] = (5e2, 0.02), ["terras_raras"] = (2e5, 3), ["uranio"] = (1e4, 0.1),
        ["zirconio"] = (1e5, 3), ["diamante"] = (2e3, 2e-05), ["rubi"] = (5e2, 0), ["safira"] = (4e2, 0),
        ["esmeralda"] = (7e2, 0), ["topazio"] = (1e4, 0), ["turmalina"] = (2e3, 0), ["agua_marinha"] = (1e3, 0),
        ["granada"] = (7e5, 0), ["jade"] = (4e6, 0), ["opala"] = (7e4, 0), ["ametista"] = (7e5, 0),
        ["lapis_lazuli"] = (4e5, 0), ["turquesa"] = (3e4, 0), ["sal"] = (3e9, 90), ["gipsita"] = (4e8, 80),
        ["potassio"] = (4e7, 15), ["boro"] = (1e7, 25), ["nitrato"] = (1e7, 8), ["fosfato"] = (1e8, 25),
        ["enxofre"] = (8e6, 30), ["fluorita"] = (8e5, 35), ["barita"] = (6e6, 70), ["grafita"] = (4e6, 8),
        ["talco"] = (5e6, 50), ["mica"] = (1e6, 20), ["feldspato"] = (2e7, 40), ["quartzo"] = (2e8, 90),
        ["amianto"] = (1e6, 6), ["obsidiana"] = (4e6, 0), ["pedra_pomes"] = (3e7, 0), ["calcario"] = (2e9, 0),
        ["marmore"] = (3e7, 0), ["granito"] = (2e9, 0), ["ardosia"] = (2e7, 0), ["argila"] = (9e8, 0),
        ["caulim"] = (7e7, 0), ["areia"] = (1e9, 0), ["carvao"] = (1e9, 0), ["petroleo"] = (2e8, 0),
        ["gas"] = (1e8, 0), ["ambar"] = (3e5, 0), ["arenito"] = (1e9, 0), ["basalto"] = (2e9, 0), ["cristal_azul"] = (2e3, 0),
    };

    static bool SoldByKilo(string group) => group is "preciosos" or "gemas";

    sealed record MapGood(string Code, string Name, string Group, string Category, string Unit, double PerPerson, bool Produce);

    /// Tudo o que o gerador põe no mapa: os minerais e depois os outros, na ordem das cores.
    static readonly MapGood[] MapGoods = PlanetGenerator.Minerals
        .Select(m => new MapGood(m.Code, m.Name, m.Group, "mineral", SoldByKilo(m.Group) ? "kg" : "t", MinedPerPerson[m.Group], false))
        .Concat(PlanetGenerator.Produce.Select(p => new MapGood(p.Code, p.Name, p.Group, p.Category, p.Unit, p.PerPerson, true))).ToArray();

    /// O grupo que a tabela mostra ("" = não é do gerador, ou o autor mudou a categoria).
    static string MineralGroup(string code, string category) =>
        MapGoods.FirstOrDefault(m => m.Code == code && m.Category == category) is { } g ? MineralGroups[g.Group] : "";

    bool HasBatch(bool produce)
    {
        var codes = MapGoods.Where(m => m.Produce == produce).Select(m => m.Code).ToHashSet();
        return _db.Rows("select mineral from resource_type where mineral is not null").Any(r => codes.Contains(Str(r[0])));
    }

    /// O mundo já recebeu tudo do gerador (os minerais e os outros recursos)?
    public bool HasMinerals() => HasBatch(false) && HasBatch(true);

    /// Este recurso veio do gerador de planetas (ou foi aproveitado por ele)?
    public bool IsMineral(long typeId) => _db.Scalar("select 1 from resource_type where id = @0 and mineral is not null", typeId) != null;

    /// Recurso -> km² somados das jazidas dele (as áreas pintadas pelo autor ficam de fora).
    public Godot.Collections.Dictionary DepositAreas()
    {
        var sums = new Godot.Collections.Dictionary();
        foreach (var g in _db.Rows("select type_id, deposit, size, lat, lon from resource_occurrence where deposit is not null").GroupBy(r => Convert.ToInt64(r[0])))
            sums[g.Key] = g.Sum(r => PlanetGenerator.DepositArea(Str(r[1]), Str(r[2]), Convert.ToDouble(r[3]), Convert.ToDouble(r[4])));
        return sums;
    }

    /// Muda quando um lugar entra, sai, anda ou troca de tamanho, ou o que uma pessoa tira muda: ler todos de novo só vale a pena aí.
    public string OccurrenceStamp() =>
        string.Join("|", _db.Rows("select count(*), total(id), total(id * lat), total(id * lon), total(id * reserve), total(id * grade), (select total(id * coalesce(per_person, 1)) from resource_type) from resource_occurrence")[0].Select(v => Convert.ToString(v, CultureInfo.InvariantCulture)));

    /// Grava as jazidas (o JSON de PlanetGenerator.Deposits), tudo ou nada. "" ou por que não deu.
    /// Um recurso do autor com o mesmo nome é aproveitado: os lugares, a cor e a unidade dele não mudam.
    public string ImportMinerals(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var late = MapGoods.Where(m => m.Produce).Select(m => m.Code).ToHashSet();
        bool hasMinerals = HasBatch(false), hasProduce = HasBatch(true);
        bool IsProduce(JsonElement s) => late.Contains(s.GetProperty("minerais")[0].GetString()!);
        var sites = doc.RootElement.EnumerateArray().Where(s => IsProduce(s) ? !hasProduce : !hasMinerals).ToList();
        if (sites.Count == 0) return "este mundo já tem os recursos do gerador";
        long last = Convert.ToInt64(_db.Scalar("select coalesce((select seq from sqlite_sequence where name = 'resource_occurrence'), 0)"));
        // Áreas e pontos dividem os ids, e o de uma área tem de caber em 2 bytes: sobra espaço para o autor pintar.
        if (last + sites.Sum(s => s.GetProperty("minerais").GetArrayLength()) > ResourcePlan.PreviewBase - 10000)
            return "o mundo está perto do limite de lugares de recurso";
        return _db.Tx(() =>
        {
            var used = sites.SelectMany(s => s.GetProperty("minerais").EnumerateArray().Select(m => m.GetString()!)).ToHashSet();
            var mine = _db.Rows("select id, name, category, unit from resource_type");
            var types = new Dictionary<string, (long Id, double Scale)>();  // Scale: da unidade do gerador para a do recurso (0 = não dá para converter)
            for (int k = 0; k < MapGoods.Length; k++)
            {
                var (code, name, _, category, unit, perPerson, _) = MapGoods[k];
                if (!used.Contains(code)) continue;
                var same = mine.Where(r => CultureInfo.InvariantCulture.CompareInfo.Compare(Str(r[1]), name, Loose) == 0).ToList();
                if (same.FirstOrDefault(r => Str(r[2]) == "" || Str(r[2]) == category) is { } own)
                {
                    long id = Convert.ToInt64(own[0]);
                    _db.Run("update resource_type set mineral = @0, category = @2 where id = @1", code, id, Optional(category));
                    types[code] = (id, (unit, Str(own[3])) switch { var (a, b) when a == b => 1, ("t", "kg") => 1000, ("kg", "t") => 0.001, _ => 0 });
                    continue;
                }
                // Passos do ângulo de ouro: vizinhos na lista ficam com cores bem diferentes.
                long rgb = code == "cristal_azul" ? 0x3A7BFF : Color.FromHsv(k * 0.618034f % 1f, 0.45f + 0.2f * (k % 3), 0.95f - 0.12f * (k / 3 % 2)).ToRgba32() >> 8;
                types[code] = (_db.Insert("insert into resource_type(name, category, unit, rgb, per_person, mineral) values (@0, @5, @1, @2, @3, @4)",
                    same.Count > 0 ? $"{name} ({(category == "" ? "natural" : category)})" : name, Optional(unit), rgb, perPerson, code, Optional(category)), 1);
            }
            if (sites.Any(IsProduce))
                foreach (var (name, unit, perPerson) in PlanetGenerator.Crafted)
                    if (!mine.Any(r => CultureInfo.InvariantCulture.CompareInfo.Compare(Str(r[1]), name, Loose) == 0))
                        _db.Insert("insert into resource_type(name, category, unit, rgb, per_person) values (@0, 'manufatura', @1, @2, @3)", name, unit, 0xB09A80, perPerson);
            foreach (var s in sites)
            {
                bool rock = s.GetProperty("tipo").GetString() == "rocha";
                double size = s.GetProperty("tamanho").GetDouble();
                foreach (var m in s.GetProperty("minerais").EnumerateArray())
                {
                    var (id, scale) = types[m.GetString()!];
                    var (amount, grade) = MineralAmounts.GetValueOrDefault(m.GetString()!);  // o que se renova não tem quantidade
                    _db.Insert("insert into resource_occurrence(type_id, kind, lat, lon, origin, reserve, grade, deposit, size) values (@0, 'ponto', @1, @2, 'importada', @3, @4, @5, @6)",
                        id, s.GetProperty("lat").GetDouble(), s.GetProperty("lon").GetDouble(), scale == 0 || amount == 0 ? null : TwoDigits(amount * size * scale),
                        grade == 0 ? null : TwoDigits(rock ? grade * 0.3 : grade), s.GetProperty("nome").GetString(), rock ? OutcropSize : s.GetProperty("porte").GetString());
                }
            }
            return "";
        });
    }

    // Dois algarismos: a quantidade é estimativa, e o número não finge ser mais do que isso.
    static double TwoDigits(double v) => v <= 0 ? 0 : double.Parse(v.ToString("E1", CultureInfo.InvariantCulture), CultureInfo.InvariantCulture);

    /// Por que uma jazida do gerador está ali: o ambiente dela e o que mais há no mesmo lugar. Vazio se não é uma.
    Godot.Collections.Dictionary ExplainDeposit(long occurrenceId)
    {
        var r = _db.Rows("select deposit, size, lat, lon from resource_occurrence where id = @0 and deposit is not null", occurrenceId);
        if (r.Count == 0) return new Godot.Collections.Dictionary();
        string name = Str(r[0][0]);
        var others = _db.Rows("select distinct t.name from resource_occurrence o join resource_type t on t.id = o.type_id " +
            "where o.lat = @0 and o.lon = @1 and o.deposit = @2 and o.id <> @3 order by t.name", r[0][2], r[0][3], name, occurrenceId).Select(x => Str(x[0]).ToLower());
        string text = $"{name}, {Str(r[0][1])}. {PlanetGenerator.DepositReason(name)}" + (others.Any() ? $"\n\nNo mesmo lugar há também: {string.Join(", ", others)}." : "");
        return new Godot.Collections.Dictionary { ["text"] = text, ["lat"] = Convert.ToDouble(r[0][2]), ["lon"] = Convert.ToDouble(r[0][3]),
            ["scored"] = false, ["conditions"] = new Godot.Collections.Array() };
    }
}
