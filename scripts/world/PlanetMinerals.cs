using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using Godot;

namespace Evron;

/// Jazidas: cada uma nasce onde o seu ambiente existe (placas, vulcões, clima, rios) e traz os minerais que vêm juntos na Terra.
/// Só lê o mundo pronto: relevo, clima e rochas não mudam. Regras e fontes em docs/recursos/jazidas.md.
public partial class PlanetGenerator
{
    /// Código, nome e grupo de cada mineral.
    public static readonly (string Code, string Name, string Group)[] Minerals =
    [
        ("ferro", "Ferro", "ferrosos"), ("manganes", "Manganês", "ferrosos"), ("cromo", "Cromo", "ferrosos"), ("niquel", "Níquel", "ferrosos"),
        ("cobalto", "Cobalto", "ferrosos"), ("molibdenio", "Molibdênio", "ferrosos"), ("vanadio", "Vanádio", "ferrosos"),
        ("tungstenio", "Tungstênio", "ferrosos"), ("titanio", "Titânio", "ferrosos"), ("niobio", "Nióbio", "ferrosos"),
        ("cobre", "Cobre", "comuns"), ("chumbo", "Chumbo", "comuns"), ("zinco", "Zinco", "comuns"), ("estanho", "Estanho", "comuns"),
        ("aluminio", "Alumínio (bauxita)", "comuns"), ("mercurio", "Mercúrio", "comuns"), ("antimonio", "Antimônio", "comuns"),
        ("arsenio", "Arsênio", "comuns"), ("bismuto", "Bismuto", "comuns"),
        ("ouro", "Ouro", "preciosos"), ("prata", "Prata", "preciosos"), ("platina", "Platina", "preciosos"), ("paladio", "Paládio", "preciosos"),
        ("litio", "Lítio", "raros"), ("berilio", "Berílio", "raros"), ("tantalo", "Tântalo", "raros"), ("terras_raras", "Terras raras", "raros"),
        ("uranio", "Urânio", "raros"), ("zirconio", "Zircônio", "raros"),
        ("diamante", "Diamante", "gemas"), ("rubi", "Rubi", "gemas"), ("safira", "Safira", "gemas"), ("esmeralda", "Esmeralda", "gemas"),
        ("topazio", "Topázio", "gemas"), ("turmalina", "Turmalina", "gemas"), ("agua_marinha", "Água-marinha", "gemas"), ("granada", "Granada", "gemas"),
        ("jade", "Jade", "gemas"), ("opala", "Opala", "gemas"), ("ametista", "Ametista", "gemas"), ("lapis_lazuli", "Lápis-lazúli", "gemas"),
        ("turquesa", "Turquesa", "gemas"),
        ("sal", "Sal", "industriais"), ("gipsita", "Gipsita", "industriais"), ("potassio", "Potássio", "industriais"), ("boro", "Boro", "industriais"),
        ("nitrato", "Nitrato", "industriais"), ("fosfato", "Fosfato", "industriais"), ("enxofre", "Enxofre", "industriais"),
        ("fluorita", "Fluorita", "industriais"), ("barita", "Barita", "industriais"), ("grafita", "Grafita", "industriais"), ("talco", "Talco", "industriais"),
        ("mica", "Mica", "industriais"), ("feldspato", "Feldspato", "industriais"), ("quartzo", "Quartzo", "industriais"), ("amianto", "Amianto", "industriais"),
        ("obsidiana", "Obsidiana", "industriais"), ("pedra_pomes", "Pedra-pomes", "industriais"),
        ("calcario", "Calcário", "construcao"), ("marmore", "Mármore", "construcao"), ("granito", "Granito", "construcao"), ("ardosia", "Ardósia", "construcao"),
        ("argila", "Argila", "construcao"), ("caulim", "Caulim", "construcao"), ("areia", "Areia", "construcao"),
        ("carvao", "Carvão", "energia"), ("petroleo", "Petróleo", "energia"), ("gas", "Gás natural", "energia"),
    ];

    // Um lugar visto pelas jazidas, na grade grossa (~40 km). Os ambientes vão de 0 a 1.
    private struct Site
    {
        public float Z, Flat, Arc, Collision, Old, Rift, Craton, Basin, BeltKm, RiftKm, CoastKm, VolcanoKm, Lat;
        public float Rich, Depth, Perm;  // o solo, de 0 a 8 (só as lavouras de PlanetProduce.cs usam)
        public bool Land, Shelf, Flood, Island, Desert, Dry, Tropical, Lake, WestCoast, Ice;
        public bool Rain, Savanna, Steppe, Med, WarmWet, MildWet, WetHills, Cold, Boreal, River;  // para PlanetProduce.cs
    }

    // Rate: jazidas por milhão de km² do ambiente cheio. Escolha de projeto: a Terra dá a ordem, não o número.
    private const float Plenty = 0.55f;  // com as rochas, perto de 4.500 ocorrências por planeta (os ids do banco são limitados)
    private sealed record DepositType(string Code, string Name, float Rate, Func<Site, float> Fit, Func<Site, (string Code, float Chance)[]> Yields, bool Sea = false);

    // O sorteio de cada tipo vem do lugar dele na lista: tipo novo entra no fim, senão os planetas mudam.
    private static readonly DepositType[] DepositTypes =
    [
        new("porfiro", "Pórfiro", 22f, s => s.Arc * (s.Z > 200f ? 1f : 0.3f), s =>
            [("cobre", 1f), ("molibdenio", 0.5f), ("ouro", 0.4f), ("prata", 0.35f), ("turquesa", s.Dry ? 0.8f : 0f)]),
        new("epitermal", "Epitermal", 20f, s => MathF.Max(s.Arc, 0.5f * s.Rift) * Near(s.VolcanoKm, 150f), _ =>
            [("ouro", 0.75f), ("prata", 0.75f), ("mercurio", 0.25f), ("antimonio", 0.2f), ("opala", 0.08f)]),
        new("granito", "Granito com estanho e tungstênio", 13f, s => MathF.Max(s.Collision, MathF.Max(0.35f * s.Arc, 0.5f * s.Old)), _ =>
            [("estanho", 0.55f), ("tungstenio", 0.5f), ("bismuto", 0.2f), ("ferro", 0.15f), ("granito", 0.35f), ("fluorita", 0.12f)]),
        new("sulfeto", "Sulfeto vulcânico", 11f, s => MathF.Max(0.7f * s.Arc, 0.7f * s.Old), _ =>
            [("cobre", 0.8f), ("zinco", 0.85f), ("chumbo", 0.4f), ("prata", 0.35f), ("ouro", 0.2f)]),
        new("ouro_serra", "Ouro de cordilheira", 8f, s => MathF.Max(MathF.Max(0.8f * s.Collision, s.Old), 0.15f * s.Craton), _ =>
            [("ouro", 1f), ("arsenio", 0.35f), ("antimonio", 0.25f)]),
        new("pegmatito", "Pegmatito", 9f, s => MathF.Max(MathF.Max(s.Collision, 0.9f * s.Old), 0.12f * s.Craton), _ =>
            [("litio", 0.35f), ("berilio", 0.3f), ("tantalo", 0.3f), ("feldspato", 0.5f), ("mica", 0.4f), ("quartzo", 0.5f), ("esmeralda", 0.12f),
             ("agua_marinha", 0.15f), ("topazio", 0.12f), ("turmalina", 0.2f), ("estanho", 0.1f)]),
        new("metamorfico", "Metamórfico", 12f, s => MathF.Max(s.Collision, 0.6f * s.Old) * (s.Z > 400f ? 1f : 0.4f), _ =>
            [("marmore", 0.45f), ("ardosia", 0.4f), ("grafita", 0.25f), ("talco", 0.25f), ("granada", 0.25f), ("rubi", 0.12f), ("safira", 0.12f), ("lapis_lazuli", 0.1f)]),
        new("ofiolito", "Fundo oceânico erguido", 9f, s => MathF.Max(0.8f * s.Collision, 0.6f * s.Arc), _ =>
            [("cromo", 0.8f), ("amianto", 0.35f), ("jade", 0.45f), ("talco", 0.2f)]),
        new("ferro_faixas", "Ferro em faixas", 3.5f, s => s.Craton, _ => [("ferro", 1f), ("manganes", 0.4f)]),
        new("intrusao", "Intrusão em camadas", 1.6f, s => MathF.Max(s.Craton, s.Flood ? 0.6f : 0f), _ =>
            [("platina", 0.55f), ("paladio", 0.55f), ("cromo", 0.4f), ("niquel", 0.7f), ("cobre", 0.4f), ("cobalto", 0.3f), ("vanadio", 0.35f), ("titanio", 0.35f)]),
        new("kimberlito", "Kimberlito", 1.4f, s => s.Craton > 0.75f ? 1f : 0f, _ => [("diamante", 1f), ("granada", 0.15f)]),
        new("alcalina", "Alcalina e carbonatito", 7f, s => MathF.Max(s.Rift, 0.05f * s.Craton), _ =>
            [("terras_raras", 0.75f), ("niobio", 0.6f), ("fosfato", 0.4f), ("fluorita", 0.25f), ("zirconio", 0.15f)]),
        new("derrame", "Derrame de basalto", 4f, s => s.Flood ? 1f : 0f, _ => [("ametista", 0.9f), ("safira", 0.15f)]),
        new("chumbo_zinco", "Bacia com chumbo e zinco", 4.5f, s => s.Basin * Gauss(s.BeltKm, 250f, 250f), _ =>
            [("chumbo", 0.9f), ("zinco", 0.95f), ("prata", 0.3f), ("fluorita", 0.25f), ("barita", 0.35f)]),
        new("cobre_sedimentar", "Cobre sedimentar", 5f, s => s.Basin * Near(s.RiftKm, 300f), _ => [("cobre", 1f), ("cobalto", 0.45f), ("prata", 0.2f)]),
        new("arenito", "Arenito com urânio", 2.5f, s => s.Basin * Smooth((s.CoastKm - 150f) / 300f), s =>
            [("uranio", 0.9f), ("vanadio", 0.45f), ("opala", s.Dry ? 0.35f : 0f)]),
        // O níquel e o cobalto pedem rocha ultramáfica (cinturões e crátons) e latitude até 26 graus.
        new("laterita", "Laterita", 5f, s => s.Tropical ? s.Flat * (s.Z < 1300f ? 1f : 0.2f) : 0f, s =>
            [("aluminio", 0.8f), ("caulim", 0.3f), ("ferro", 0.15f),
             ("niquel", MathF.Abs(s.Lat) < 26f && (s.Arc > 0.1f || s.Collision > 0.1f || s.Craton > 0.4f) ? 0.7f : 0f), ("cobalto", MathF.Abs(s.Lat) < 26f && (s.Arc > 0.1f || s.Collision > 0.1f) ? 0.4f : 0f)]),
        // Fora dos desertos de hoje, sal de um mar que secou há muito tempo.
        new("evaporito", "Evaporito", 10f, s => MathF.Max(s.Basin, s.Lake ? 0.8f : 0f) * (s.Desert ? 1f : s.Dry ? 0.7f : 0.08f), s =>
            [("sal", 0.8f), ("gipsita", 0.6f), ("potassio", 0.3f), ("litio", s.Dry ? 0.25f : 0f), ("boro", s.Dry ? (s.VolcanoKm < 400f ? 0.6f : 0.2f) : 0f),
             ("nitrato", s.Desert ? 0.35f : 0f)]),
        new("praia", "Areia pesada de praia", 7f, s => s.CoastKm < 60f ? s.Flat * (s.Z < 150f ? 1f : 0f) : 0f, _ =>
            [("titanio", 0.9f), ("zirconio", 0.7f), ("terras_raras", 0.1f)]),
        new("fosforito", "Fosforito", 40f, s => s.WestCoast && MathF.Abs(s.Lat) < 40f && s.Z < 500f ? s.Flat : 0f, _ => [("fosfato", 1f)]),
        new("carvao", "Bacia de carvão", 5f, s => s.Basin, _ => [("carvao", 1f)]),
        new("petroleo", "Bacia de petróleo e gás", 6f, s => s.Shelf ? 0.5f : s.Basin, _ => [("petroleo", 0.75f), ("gas", 0.7f)], true),
        new("vulcanico", "Vulcânico recente", 22f, s => s.Island ? 0.8f : Near(s.VolcanoKm, 60f), _ =>
            [("enxofre", 0.6f), ("obsidiana", 0.4f), ("pedra_pomes", 0.45f)]),
        new("pedreira", "Pedreira", 2.5f, s => s.Flat * (s.Ice ? 0f : 1f), s =>
            [("calcario", 0.15f + 0.5f * s.Basin), ("argila", 0.45f), ("areia", s.Desert || s.CoastKm < 80f ? 0.7f : 0.25f)]),
    ];

    // O nome da jazida -> por que ela nasce ali. O que não está aqui é um afloramento de rocha.
    // A área típica (km²) da região mineral em volta da jazida, não só da mina, e por que ele está ali. As áreas são escolha de projeto.
    private static readonly Dictionary<string, (float Km2, string Why)> Reasons = new()
    {
        ["Pórfiro"] = (1200, "Magma que sobe onde o fundo do mar mergulha sob um continente deixa cobre espalhado na rocha."),
        ["Epitermal"] = (1000, "Água quente perto de vulcões deposita ouro e prata em veios rasos."),
        ["Granito com estanho e tungstênio"] = (6400, "O choque de continentes derrete a base da serra; o granito que sobra leva estanho e tungstênio."),
        ["Sulfeto vulcânico"] = (1000, "Fontes quentes no fundo do mar, junto de vulcões antigos, empilharam cobre e zinco."),
        ["Ouro de cordilheira"] = (2400, "Água empurrada pelas falhas de uma serra deixa ouro em veios de quartzo."),
        ["Pegmatito"] = (1000, "A última parte do granito a esfriar forma cristais grandes e guarda os elementos raros."),
        ["Metamórfico"] = (7200, "A pressão e o calor de uma serra transformam as rochas: nascem mármore, ardósia e gemas."),
        ["Fundo oceânico erguido"] = (4000, "Um pedaço do fundo do mar foi empurrado para cima da terra na formação da serra."),
        ["Ferro em faixas"] = (12000, "No miolo antigo do continente ficou o ferro que os mares primitivos depositaram."),
        ["Intrusão em camadas"] = (16000, "Um grande bolsão de magma esfriou devagar, e os metais pesados afundaram em camadas."),
        ["Kimberlito"] = (1000, "Só sob o miolo antigo e espesso do continente há pressão para o diamante; a chaminé o trouxe para cima."),
        ["Alcalina e carbonatito"] = (1000, "Onde o continente se abre, sobe um magma raro, rico em terras raras e nióbio."),
        ["Derrame de basalto"] = (24000, "As bolhas da lava dos grandes derrames viraram geodos."),
        ["Bacia com chumbo e zinco"] = (8000, "Água salgada saiu da bacia ao pé da serra e deixou chumbo e zinco nas rochas da borda."),
        ["Cobre sedimentar"] = (20000, "Numa bacia aberta por um rifte, água salgada levou cobre até as camadas de sedimento."),
        ["Arenito com urânio"] = (9600, "A água da chuva atravessa o arenito da bacia e larga o urânio onde encontra matéria orgânica."),
        ["Laterita"] = (12000, "Calor, muita chuva e terreno plano lavam a rocha até sobrarem alumínio, ferro ou níquel."),
        ["Evaporito"] = (32000, "Água presa numa bacia de clima seco evapora e deixa os sais."),
        ["Areia pesada de praia"] = (2400, "As ondas levam a areia leve e deixam os grãos pesados, como os de titânio e zircônio."),
        ["Fosforito"] = (24000, "Na costa oeste a água fria do fundo sobe cheia de vida, e os restos viram fosfato."),
        ["Bacia de carvão"] = (48000, "Pântanos antigos foram soterrados na bacia e viraram carvão."),
        ["Bacia de petróleo e gás"] = (40000, "Restos de vida soterrados fundo no sedimento cozinharam até virar petróleo e gás."),
        ["Vulcânico recente"] = (1600, "Vulcões recentes deixam enxofre, vidro natural e pedra-pomes."),
        ["Pedreira"] = (1000, "Terreno baixo e plano, onde rios e mares juntaram areia, argila e calcário."),
        ["Aluvião"] = (1600, "Um rio carregou os grãos de uma jazida rio acima e os largou aqui."),
        ["Bauxita"] = (16000, "Calor e chuva lavaram a rocha deste terreno plano até sobrar o alumínio."),
    };

    private static (float Km2, string Why)? Place(string name) => Reasons.TryGetValue(name, out var r) || ProduceReasons.TryGetValue(name, out r) ? r : null;

    public static string DepositReason(string name) => Place(name) is var (_, why) ? why : "A rocha deste lugar traz estes minerais em pouca quantidade. Rochas assim há em toda parte.";

    /// A área de uma jazida em km², com dois algarismos: a típica do tipo, pelo porte e com uma variação própria do lugar
    /// (os minerais do mesmo lugar têm a mesma). Não é gravada: sai sempre igual destes dados.
    public static double DepositArea(string name, string size, double lat, double lon)
    {
        double km2 = Place(name)?.Km2 ?? 20000;
        km2 *= size switch { "pequena" => 0.4, "grande" => 2.5, "gigante" => 6, _ => 1 };
        km2 *= 0.75 + 0.6 * Math.Abs(Math.Sin(lat * 12.9898 + lon * 78.233));
        return double.Parse(km2.ToString("E1", System.Globalization.CultureInfo.InvariantCulture), System.Globalization.CultureInfo.InvariantCulture);
    }

    private static readonly string[] SizeNames = ["pequena", "média", "grande", "gigante"];

    private static float Near(float km, float reach) => Smooth(1.5f - km / reach);

    /// Todo recurso do catálogo sai de algum tipo de jazida, e todo mineral das jazidas está no catálogo. "" = tudo certo.
    public string CheckMinerals()
    {
        var made = new HashSet<string> { "ouro", "estanho", "diamante", "arenito", "basalto", "cristal_azul" };
        foreach (var type in DepositTypes.Concat(ProduceTypes))
            foreach (var (code, _) in type.Yields(new Site())) made.Add(code);
        foreach (var (_, yields) in OreRocks.Values.Append(Bauxite).Append(Laterite))
            foreach (var (code, _) in yields) made.Add(code);
        var known = Minerals.Select(m => m.Code).Concat(Produce.Select(p => p.Code)).ToHashSet();
        return string.Join(", ", known.Except(made).Concat(made.Except(known)).Concat(DepositTypes.Append(Placer).Concat(ProduceTypes).Concat([Crater, CrystalRain, StrayCrystal]).Select(d => d.Name).Where(d => Place(d) == null)));
    }

    /// As jazidas do mundo, em JSON: [{tipo, nome, lat, lon, mar, porte, tamanho, minerais}]. tamanho é relativo (1 = a mediana do tipo).
    /// Os recursos de PlanetProduce.cs vêm em lugares próprios, nunca misturados com os minerais.
    /// Os mapas são os do mundo gravado, em RGB8; landPercent, placas e relevo, os do mundo.json.
    public string Deposits(long seed, float landPercent, int plateCount, float relief, byte[] height, byte[] climate, byte[] flow, byte[] water,
        byte[] volcanoes, byte[] provinces, byte[] bedrock, byte[] rich, byte[] depth, byte[] perm, bool oldRanges)
    {
        int n = height.Length / sizeof(float), w = (int)Math.Sqrt(n * 2);
        if (new[] { climate, flow, water, volcanoes, provinces, bedrock, rich, depth, perm }.Any(m => m.Length != 3 * n)) throw new ArgumentException("mapas de tamanhos diferentes");
        var z = new float[n];
        Buffer.BlockCopy(height, 0, z, 0, height.Length);
        int block = Math.Max(1, w / 1024), gw = w / block;
        var sites = Sites(seed, landPercent, plateCount, relief, z, w, climate, flow, water, volcanoes, provinces, rich, depth, perm, oldRanges, gw, block);

        var found = new List<(DepositType Type, int Pixel, float Size, List<string> Goods)>();
        for (int k = 0; k < DepositTypes.Length + ProduceTypes.Length; k++)
        {
            int other = k - DepositTypes.Length;
            var type = other < 0 ? DepositTypes[k] : ProduceTypes[other];
            var rng = new Stream(seed, other < 0 ? 100 + k : 200 + other);  // um sorteio por tipo: mexer num não muda os outros
            var province = Noise(rng, 2.5f, 3);   // cinturões ricos e pobres neste tipo
            var sum = new double[sites.Length];
            double total = 0;
            float Fit(int c) => (sites[c].Land || type.Sea && sites[c].Shelf) ? type.Fit(sites[c]) * (sites[c].Ice ? 0.15f : 1f) : 0f;
            for (int c = 0; c < sites.Length; c++)
            {
                float fit = Fit(c);
                if (fit > 0.02f) total += fit * (0.4f + 1.1f * Smooth(At(province, PointAt(c, gw)) * 2.5f + 0.4f)) * CellMkm2(c, gw);
                sum[c] = total;
            }
            int wanted = (int)(total * type.Rate * Plenty + rng.Next());
            for (int made = 0, tries = 0; made < wanted && tries < 20 * wanted; tries++)
            {
                int camp = Math.Min(~Array.BinarySearch(sum, rng.Next() * total, Comparer<double>.Create((a, b) => a <= b ? -1 : 1)), sites.Length - 1);
                Vector3 center = PointAt(camp, gw);
                float limit = Fit(camp);
                int group = 1;  // jazidas do mesmo tipo vêm em grupos
                while (group < 6 && rng.Next() < 0.3f) group++;
                for (int g = 0; g < group && made < wanted; g++)
                    for (int spot = 0; spot < 12; spot++)
                    {
                        Vector3 way = rng.OnSphere().Cross(center).Normalized();
                        int pixel = PixelAt((center + way * (rng.Next() * (g == 0 ? 25f : 220f) / R)).Normalized(), w);
                        int c = pixel / w / block * gw + pixel % w / block;
                        bool wet = z[pixel] < 0f;
                        if (wet != sites[c].Shelf || Fit(c) < 0.5f * limit || Fit(c) <= 0.02f) continue;
                        var goods = Goods(type.Yields(sites[c]), rng);
                        found.Add((type, pixel, Size(rng), goods));
                        made++;
                        break;
                    }
            }
        }
        Placers(found, z, flow, w, new Stream(seed, 99));
        Outcrops(found, sites, z, bedrock, w, gw, block, new Stream(seed, 97));
        // A própria rocha, como pedra de construção: um recurso à parte, no mesmo lugar do afloramento.
        foreach (var (rock, good) in new[] { ("Arenito", "arenito"), ("Basalto", "basalto") })
            found.AddRange(found.Where(d => d.Type.Code == "rocha" && d.Type.Name == rock).Select(d => (d.Type, d.Pixel, d.Size, new List<string> { good })).ToList());

        Meteor(found, z, w, new Stream(seed, 300));

        return JsonSerializer.Serialize(found.Select(d => new
        {
            tipo = d.Type.Code, nome = d.Type.Name, lat = Math.Round(90.0 - (d.Pixel / w + 0.5) * 360.0 / w, 3), lon = Math.Round((d.Pixel % w + 0.5) * 360.0 / w - 180.0, 3),
            mar = z[d.Pixel] < 0f, porte = SizeNames[d.Size < 1f ? 0 : d.Size < 19f ? 1 : d.Size < 110f ? 2 : 3], tamanho = Math.Round(d.Size, 4), minerais = d.Goods,
        }));
    }

    // Área de um ponto da grade, em milhões de km².
    private static double CellMkm2(int i, int w)
    {
        double side = Math.PI * R / (w / 2);
        return side * side * Math.Cos(Math.PI * (0.5 - (i / w + 0.5) / (w / 2))) / 1e6;
    }

    private static int PixelAt(Vector3 p, int w) =>
        Math.Clamp((int)((0.5f - MathF.Asin(Math.Clamp(p.Y, -1f, 1f)) / Mathf.Pi) * (w / 2)), 0, w / 2 - 1) * w
        + Math.Clamp((int)((MathF.Atan2(p.X, p.Z) / Mathf.Tau + 0.5f) * w), 0, w - 1);

    // Log-normal com desvio 2,28: os 10% maiores guardam 84% do metal, como no cobre da Terra (Singer 1995).
    private static float Size(Stream rng) =>
        MathF.Exp(2.28f * MathF.Sqrt(-2f * MathF.Log(1f - rng.Next())) * MathF.Cos(Mathf.Tau * rng.Next()));

    private static List<string> Goods((string Code, float Chance)[] yields, Stream rng)
    {
        var goods = yields.Where(y => rng.Next() < y.Chance).Select(y => y.Code).ToList();
        if (goods.Count == 0) goods.Add(yields.MaxBy(y => y.Chance).Code);
        return goods;
    }

    private static readonly DepositType Placer = new("aluviao", "Aluvião", 0f, _ => 0f, _ => []);

    /// Aluvião: desce o terreno a partir de uma jazida de ouro, estanho ou diamante e para no primeiro rio de bom tamanho.
    private static void Placers(List<(DepositType Type, int Pixel, float Size, List<string> Goods)> found, float[] z, byte[] flow, int w, Stream rng)
    {
        float cell = Mathf.Pi * R / (w / 2);
        foreach (var source in found.ToArray())
        {
            var goods = source.Goods.Where(g => g is "ouro" or "estanho" or "diamante").ToList();
            if (goods.Count == 0 || rng.Next() > 0.25f) continue;
            float target = 30f + 150f * rng.Next(), km = 0f;
            for (int at = source.Pixel; km < 400f;)
            {
                int x = at % w, y = at / w, low = at;
                for (int dy = -1; dy <= 1; dy++)
                    for (int dx = -1; dx <= 1; dx++)
                        if (y + dy >= 0 && y + dy < w / 2 && z[(y + dy) * w + (x + dx + w) % w] < z[low]) low = (y + dy) * w + (x + dx + w) % w;
                if (low == at || z[low] < 0f) break;  // lago ou mar
                at = low;
                km += cell;
                // O verde da escala do fluxo só cresce: 175 é perto de 62%, um rio dos 7% maiores.
                if (km < target || flow[3 * at + 1] < 175 || flow[3 * at] == flow[3 * at + 1]) continue;
                found.Add((Placer, at, source.Size * 0.2f, goods));
                break;
            }
        }
    }

    // O que cada rocha do mapa costuma trazer, em teor baixo. As chances são escolha de projeto.
    private static readonly Dictionary<string, (string Name, (string Code, float Chance)[] Yields)> OreRocks = new()
    {
        ["arenito"] = ("Arenito", [("areia", 0.8f), ("quartzo", 0.3f), ("ferro", 0.35f), ("uranio", 0.04f)]),
        ["conglomerado"] = ("Conglomerado", [("areia", 0.7f), ("ouro", 0.08f)]),
        ["brecha"] = ("Brecha", [("cobre", 0.25f), ("zinco", 0.2f), ("fluorita", 0.15f), ("areia", 0.3f)]),
        ["siltito"] = ("Siltito", [("argila", 0.6f), ("areia", 0.2f), ("ferro", 0.3f)]),
        ["lamito"] = ("Lamito", [("argila", 0.9f), ("ferro", 0.3f)]),
        ["argilito"] = ("Argilito", [("argila", 0.9f), ("caulim", 0.25f)]),
        ["folhelho"] = ("Folhelho", [("argila", 0.7f), ("gas", 0.12f), ("vanadio", 0.1f), ("molibdenio", 0.06f)]),
        ["cre"] = ("Cré", [("calcario", 1f), ("fosfato", 0.15f)]),
        ["calcario"] = ("Calcário", [("calcario", 1f), ("zinco", 0.08f), ("chumbo", 0.08f)]),
        ["dolomito"] = ("Dolomito", [("calcario", 0.6f), ("zinco", 0.2f), ("talco", 0.15f), ("chumbo", 0.12f)]),
        ["silex"] = ("Sílex", [("quartzo", 0.8f), ("ferro", 0.3f), ("manganes", 0.12f)]),
        ["halita"] = ("Sal-gema", [("sal", 1f), ("gipsita", 0.4f), ("potassio", 0.25f)]),
        ["granito"] = ("Granito", [("granito", 0.9f), ("feldspato", 0.4f), ("mica", 0.25f), ("quartzo", 0.3f), ("estanho", 0.06f), ("uranio", 0.04f)]),
        ["granodiorito"] = ("Granodiorito", [("granito", 0.6f), ("feldspato", 0.4f), ("cobre", 0.12f), ("molibdenio", 0.05f)]),
        ["diorito"] = ("Diorito", [("feldspato", 0.5f), ("cobre", 0.15f), ("ferro", 0.2f)]),
        ["gabro"] = ("Gabro", [("titanio", 0.5f), ("ferro", 0.4f), ("vanadio", 0.25f), ("niquel", 0.15f)]),
        ["peridotito"] = ("Peridotito", [("cromo", 0.6f), ("niquel", 0.5f), ("amianto", 0.25f), ("cobalto", 0.2f)]),
        ["riolito"] = ("Riolito", [("obsidiana", 0.35f), ("pedra_pomes", 0.4f), ("fluorita", 0.1f), ("opala", 0.05f), ("feldspato", 0.3f)]),
        ["dacito"] = ("Dacito", [("pedra_pomes", 0.6f), ("prata", 0.08f), ("ouro", 0.06f)]),
        ["andesito"] = ("Andesito", [("enxofre", 0.3f), ("cobre", 0.25f), ("ferro", 0.2f), ("prata", 0.08f)]),
        ["basalto"] = ("Basalto", [("ferro", 0.6f), ("titanio", 0.2f), ("cobre", 0.12f), ("ametista", 0.06f)]),
        ["picrobasalto"] = ("Picrobasalto", [("niquel", 0.4f), ("ferro", 0.5f), ("cromo", 0.2f)]),
        ["marmore"] = ("Mármore", [("marmore", 1f), ("grafita", 0.1f), ("rubi", 0.02f)]),
        ["quartzito"] = ("Quartzito", [("quartzo", 1f)]),
        ["skarn"] = ("Skarn", [("ferro", 0.6f), ("cobre", 0.35f), ("tungstenio", 0.25f), ("zinco", 0.25f), ("granada", 0.2f)]),
        ["hornfels"] = ("Hornfels", [("granada", 0.3f), ("grafita", 0.3f), ("tungstenio", 0.12f)]),
        ["ardosia"] = ("Ardósia", [("ardosia", 1f)]),
        ["filito"] = ("Filito", [("mica", 0.6f), ("talco", 0.25f), ("grafita", 0.15f)]),
        ["xisto"] = ("Xisto", [("mica", 0.7f), ("ferro", 0.2f), ("granada", 0.3f), ("grafita", 0.25f)]),
        ["gnaisse"] = ("Gnaisse", [("feldspato", 0.6f), ("mica", 0.35f), ("ferro", 0.25f), ("granada", 0.2f), ("grafita", 0.1f)]),
        ["migmatito"] = ("Migmatito", [("feldspato", 0.6f), ("quartzo", 0.5f)]),
        ["xisto_azul"] = ("Xisto azul", [("jade", 0.25f), ("talco", 0.4f), ("mica", 0.4f)]),
        ["eclogito"] = ("Eclogito", [("granada", 0.8f), ("titanio", 0.3f)]),
        ["rocha_verde"] = ("Rocha verde", [("cobre", 0.35f), ("ferro", 0.35f), ("ouro", 0.12f), ("talco", 0.2f)]),
        ["anfibolito"] = ("Anfibolito", [("ferro", 0.4f), ("granada", 0.4f)]),
        ["xisto_verde"] = ("Xisto verde", [("talco", 0.5f), ("cobre", 0.15f), ("ouro", 0.08f)]),
        ["granulito"] = ("Granulito", [("granada", 0.6f), ("grafita", 0.3f), ("feldspato", 0.4f)]),
    };
    // Em terra quente, úmida e plana a chuva lava a rocha: sobra bauxita, ou laterita onde a rocha era escura.
    private static readonly (string Name, (string Code, float Chance)[] Yields) Bauxite = ("Bauxita", [("aluminio", 1f), ("caulim", 0.25f)]);
    private static readonly (string Name, (string Code, float Chance)[] Yields) Laterite = ("Laterita", [("ferro", 0.9f), ("aluminio", 0.3f), ("niquel", 0.2f)]);
    private static readonly HashSet<string> DarkRocks = ["basalto", "picrobasalto", "gabro", "peridotito", "rocha_verde", "anfibolito", "xisto_verde"];
    private const float OutcropKm = 400f;  // distância mínima entre dois afloramentos

    /// Rochas com minério: afloramentos pobres espalhados por igual em toda a terra, com o que a rocha do mapa traz ali.
    private static void Outcrops(List<(DepositType Type, int Pixel, float Size, List<string> Goods)> found, Site[] sites, float[] z, byte[] bedrock,
        int w, int gw, int block, Stream rng)
    {
        var codes = ResourceGenerator.RockTable.ToDictionary(r => r.Color, r => r.Code);
        var placed = new List<Vector3>();
        float close = MathF.Cos(OutcropKm / R);
        for (int tries = 0; tries < 30000; tries++)
        {
            Vector3 p = rng.OnSphere();
            int i = PixelAt(p, w);
            ref var s = ref sites[i / w / block * gw + i % w / block];
            if (z[i] < 0f || s.Ice || !codes.TryGetValue(bedrock[3 * i] << 16 | bedrock[3 * i + 1] << 8 | bedrock[3 * i + 2], out var code)) continue;
            if (placed.Any(q => q.Dot(p) > close)) continue;
            placed.Add(p);
            bool washed = s.Tropical && s.Flat > 0.5f && s.Z < 1300f && rng.Next() < 0.5f;
            var (name, yields) = !washed ? OreRocks[code] : DarkRocks.Contains(code) ? Laterite : Bauxite;
            found.Add((new("rocha", name, 0f, _ => 0f, _ => []), i, 0.3f * MathF.Sqrt(Size(rng)), Goods(yields, rng)));
        }
    }

    private static Site[] Sites(long seed, float landPercent, int plateCount, float relief, float[] z, int w, byte[] climate, byte[] flow, byte[] water, byte[] volcanoes,
        byte[] provinces, byte[] rich, byte[] depth, byte[] perm, bool oldRanges, int gw, int block)
    {
        int gh = gw / 2, count = gw * gh;
        var t = Tectonics(seed, plateCount, relief, gw);  // é função da posição: a grade grossa dá os mesmos valores
        float edge = AreaQuantile(t.Crust, gw, gh, 1f - Math.Min(landPercent / 100f + ShelfExtra, 0.95f));
        var thick = Noise(new Stream(seed, 98), 3f, 4);   // onde o sedimento é mais grosso
        var sites = new Site[count];
        bool[] sea = new bool[count], belt = new bool[count], rift = new bool[count], volcano = new bool[count];
        System.Threading.Tasks.Parallel.For(0, count, c =>
        {
            ref var s = ref sites[c];
            float min = float.MaxValue, max = float.MinValue, sum = 0f;
            int dry = 0;
            float soilRich = 0f, soilDepth = 0f, soilPerm = 0f;
            for (int dy = 0; dy < block; dy++)
                for (int dx = 0; dx < block; dx++)
                {
                    int i = (c / gw * block + dy) * w + c % gw * block + dx;
                    min = MathF.Min(min, z[i]);
                    max = MathF.Max(max, z[i]);
                    sum += z[i];
                    if (z[i] >= 0f)
                    {
                        dry++;
                        soilRich += ViridisIndex(rich[3 * i + 1]);
                        soilDepth += ViridisIndex(depth[3 * i + 1]);
                        soilPerm += ViridisIndex(perm[3 * i + 1]);
                    }
                    s.Lake |= z[i] >= 0f && !(water[3 * i] == water[3 * i + 1] && water[3 * i + 1] == water[3 * i + 2]);
                    s.River |= z[i] >= 0f && flow[3 * i + 1] >= 175 && flow[3 * i] != flow[3 * i + 1];  // como em Placers
                    int v = Color(volcanoes, i);
                    volcano[c] |= v != 0x505050 && v != 0x1e1e1e;
                }
            int mid = (c / gw * block + block / 2) * w + c % gw * block + block / 2, koppen = Color(climate, mid);
            s.Land = dry * 2 >= block * block;
            if (dry > 0) (s.Rich, s.Depth, s.Perm) = (soilRich / dry, soilDepth / dry, soilPerm / dry);
            s.Z = sum / (block * block);
            s.Shelf = !s.Land && s.Z > -250f;
            s.Flat = Smooth(1.2f - (max - min) / 500f);
            s.Lat = 90f - (c / gw + 0.5f) * 180f / gh;
            s.Arc = Smooth(t.Arc[c] * 2f);
            s.Collision = Smooth(t.Collision[c] * 2f);
            s.Old = oldRanges && s.Z > 200f ? Smooth(t.Old[c] / 800f) : 0f;
            s.Rift = Smooth(MathF.Max(t.Rift[c], oldRanges ? t.Rifting[c] : 0f) * 1.5f);
            s.Flood = Color(provinces, mid) == 0x996699;
            s.Island = s.Land && t.Crust[c] < edge - 0.09f;
            s.Desert = koppen is 0xff0000 or 0xff9696;
            s.Dry = s.Desert || koppen is 0xf5a300 or 0xffdb63;
            s.Tropical = koppen is 0x0000ff or 0x0077ff or 0x46a9ff;
            s.Ice = koppen == 0x686868;
            s.Rain = koppen is 0x0000ff or 0x0077ff;
            s.Savanna = koppen == 0x46a9ff;
            s.Steppe = s.Dry && !s.Desert;
            s.Med = koppen is 0xffff00 or 0xc6c700;
            s.WarmWet = koppen is 0xc6ff4e or 0x96ff96;
            s.MildWet = koppen is 0x66ff33 or 0x63c764;
            s.WetHills = koppen == 0x63c764;
            s.Cold = koppen is 0xff00ff or 0xc601c7 or 0xaaafff or 0x5a78dc or 0x00ffff or 0x38c7ff;
            s.Boreal = koppen is 0x33bf01 or 0x329633 or 0x963295 or 0x4c51b5 or 0x007e7e;
            sea[c] = !s.Land;
            belt[c] = MathF.Max(s.Arc, MathF.Max(s.Collision, s.Old)) > 0.35f;
            rift[c] = s.Rift > 0.35f;
        });
        float[] coastKm = Distance(sea, gw), beltKm = Distance(belt, gw), riftKm = Distance(rift, gw), volcanoKm = Distance(volcano, gw);
        System.Threading.Tasks.Parallel.For(0, count, c =>
        {
            ref var s = ref sites[c];
            (s.CoastKm, s.BeltKm, s.RiftKm, s.VolcanoKm) = (coastKm[c], beltKm[c], riftKm[c], volcanoKm[c]);
            // Cráton: o miolo antigo do continente, longe de tudo o que as placas mexeram.
            s.Craton = s.Land ? Smooth((s.BeltKm - 150f) / 450f) * Smooth((s.RiftKm - 100f) / 250f) * Smooth((s.CoastKm - 150f) / 400f) : 0f;
            // Bacia: baixo, plano, com sedimento; mais funda no pé das serras e nos riftes.
            s.Basin = s.Land && !s.Island ? s.Flat * Smooth(1.6f - s.Z / 600f) * (1f - MathF.Max(s.Arc, MathF.Max(s.Collision, s.Old)))
                * Smooth(0.35f + 1.6f * At(thick, PointAt(c, gw)) + 0.35f * MathF.Max(Gauss(s.BeltKm, 200f, 250f), Near(s.RiftKm, 200f))) : 0f;
            // Costa oeste: mar aberto a até ~250 km para oeste.
            float cell = Mathf.Tau * R / gw * MathF.Cos(Mathf.DegToRad(s.Lat));
            for (int step = 1; s.Land && !s.WestCoast && step < gw && step * cell < 250f; step++) s.WestCoast = sites[c / gw * gw + (c % gw - step + gw) % gw].Z < -1000f;
        });
        return sites;

        static int Color(byte[] rgb, int i) => rgb[3 * i] << 16 | rgb[3 * i + 1] << 8 | rgb[3 * i + 2];
    }

    /// Distância (km) de cada ponto da grade à origem mais próxima, por chanfro (erro de até ~8% na diagonal).
    private static float[] Distance(bool[] from, int w)
    {
        int h = w / 2;
        var d = new float[from.Length];
        for (int i = 0; i < d.Length; i++) d[i] = from[i] ? 0f : 1e6f;
        float dy = Mathf.Pi * R / h;
        for (int round = 0; round < 2; round++)  // a segunda volta passa pela emenda de 180 graus
            for (int dir = 1; dir >= -1; dir -= 2)
                for (int y = dir > 0 ? 0 : h - 1; y >= 0 && y < h; y += dir)
                {
                    float dx = dy * MathF.Max(MathF.Cos(Mathf.Pi * (0.5f - (y + 0.5f) / h)), 0.02f), slant = MathF.Sqrt(dx * dx + dy * dy);
                    for (int x = dir > 0 ? 0 : w - 1; x >= 0 && x < w; x += dir)
                    {
                        int i = y * w + x, back = (x - dir + w) % w, ahead = (x + dir + w) % w, row = y - dir;
                        float best = MathF.Min(d[i], d[y * w + back] + dx);
                        if (row >= 0 && row < h)
                            best = MathF.Min(best, MathF.Min(d[row * w + x] + dy, MathF.Min(d[row * w + back], d[row * w + ahead]) + slant));
                        d[i] = best;
                    }
                }
        return d;
    }
}
