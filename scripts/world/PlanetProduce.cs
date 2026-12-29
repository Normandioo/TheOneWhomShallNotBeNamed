using System;
using System.Collections.Generic;
using System.Linq;
using Godot;

namespace Evron;

/// Os recursos do primeiro Evron que não são minério: lavouras, criações, produtos da natureza, pedras de construção e formações.
/// Seguem as jazidas (PlanetMinerals.cs): cada tipo de lugar tem um ambiente e dá os recursos que vivem juntos ali.
/// Regras em docs/recursos/jazidas.md.
public partial class PlanetGenerator
{
    /// Código, nome, grupo, categoria ("" = não se produz), unidade e quanto uma pessoa tira por mês (escolha de projeto).
    public static readonly (string Code, string Name, string Group, string Category, string Unit, double PerPerson)[] Produce =
    [
        ("trigo", "Trigo", "agricultura", "vegetal", "t", 0.3), ("cevada", "Cevada", "agricultura", "vegetal", "t", 0.3),
        ("arroz", "Arroz", "agricultura", "vegetal", "t", 0.35), ("milho", "Milho", "agricultura", "vegetal", "t", 0.4),
        ("batata", "Batata", "agricultura", "vegetal", "t", 0.8), ("painco", "Painço", "agricultura", "vegetal", "t", 0.2),
        ("centeio", "Centeio", "agricultura", "vegetal", "t", 0.25), ("lentilha", "Lentilha", "agricultura", "vegetal", "t", 0.15),
        ("grao_de_bico", "Grão-de-bico", "agricultura", "vegetal", "t", 0.15), ("linho", "Linho", "agricultura", "vegetal", "t", 0.05),
        ("canhamo", "Cânhamo", "agricultura", "vegetal", "t", 0.08), ("gergelim", "Gergelim", "agricultura", "vegetal", "t", 0.08),
        ("gado", "Gado", "pecuaria", "animal", "cabeça", 0.5), ("caprinos", "Caprinos", "pecuaria", "animal", "cabeça", 2),
        ("ovinos", "Ovinos", "pecuaria", "animal", "cabeça", 2), ("suinos", "Suínos", "pecuaria", "animal", "cabeça", 2),
        ("equinos", "Equinos", "pecuaria", "animal", "cabeça", 0.2), ("galinaceos", "Galináceos", "pecuaria", "animal", "cabeça", 20),
        ("incenso", "Incenso", "produtos", "vegetal", "kg", 5), ("baunilha", "Baunilha", "produtos", "vegetal", "kg", 1),
        ("oliva", "Oliva", "produtos", "vegetal", "t", 0.2), ("tamara", "Tâmara", "produtos", "vegetal", "t", 0.2),
        ("cana", "Cana-de-açúcar", "produtos", "vegetal", "t", 2), ("acafrao", "Açafrão", "produtos", "vegetal", "kg", 0.05),
        ("nozes", "Nozes", "produtos", "vegetal", "t", 0.1), ("cha", "Chá", "produtos", "vegetal", "kg", 20),
        ("madeiras_nobres", "Madeiras nobres", "produtos", "vegetal", "m³", 1), ("peixes", "Peixes", "produtos", "animal", "t", 0.2),
        ("mel", "Mel", "produtos", "animal", "kg", 15), ("seda", "Seda", "produtos", "animal", "kg", 1),
        ("perolas", "Pérolas", "produtos", "animal", "kg", 0.01), ("ambar", "Âmbar", "produtos", "mineral", "kg", 0.2),
        ("arenito", "Arenito", "construcao", "mineral", "t", 10), ("basalto", "Basalto", "construcao", "mineral", "t", 10),
        ("vulcao", "Vulcão", "formacoes", "", "", 1), ("termas", "Termas", "formacoes", "", "", 1),
        ("cristal_azul", "Cristais azuis", "magicos", "mineral", "kg", 0.1),
    ];

    /// Os que se fabricam: entram na lista de recursos, sem lugar no mapa (como todo fabricado).
    public static readonly (string Name, string Unit, double PerPerson)[] Crafted =
    [
        ("Vinho", "L", 100), ("Cerveja", "L", 200), ("Óleos", "L", 40), ("Tecidos", "m²", 15), ("Couro", "kg", 20), ("Corantes", "kg", 2),
        ("Vidro", "kg", 30), ("Cerâmica", "unidade", 100), ("Porcelana", "unidade", 20), ("Papel/Papiro", "kg", 10),
    ];

    private static float Sun(Site s) => Smooth((68f - MathF.Abs(s.Lat)) / 8f);  // perto do polo falta luz para lavoura
    private static float Below(float z, float top) => Smooth(1.5f - z / top);

    // O solo, na escala de 0 a 8 dos mapas. Cada preferência vale perto de 1 no solo mediano: muda onde a lavoura fica, não quantas há.
    private static float Prefer(float v, float middle, float half) => 0.15f + 1.7f * Smooth(0.5f + (v - middle) / (2f * half));
    private static float Fertile(Site s) => Prefer(s.Rich, 3.2f, 1.6f);
    private static float Drained(Site s) => Prefer(s.Perm, 5.4f, 0.9f);
    private static float Soggy(Site s) => Prefer(-s.Perm, -5.4f, 0.9f);
    private static float DeepSoil(Site s) => 0.2f + 0.8f * Smooth((s.Depth - 0.8f) / 1.8f);

    // Os sorteios são 200, 201... pelo lugar na lista: tipo novo entra no fim, senão os planetas mudam.
    private static readonly DepositType[] ProduceTypes =
    [
        new("cereais", "Campo de cereais", 16f, s => (0.4f + 0.6f * Fertile(s)) * Sun(s) * s.Flat * Below(s.Z, 1000f) * (s.MildWet || s.Cold ? 1f : s.WarmWet ? 0.7f : s.Med ? 0.6f : s.Steppe && s.River ? 0.5f : 0f), s =>
            [("trigo", (s.Cold ? 0.65f : 0.9f) * (s.Rich < 2.6f ? 0.5f : 1f)), ("cevada", 0.45f), ("centeio", (s.Cold ? 0.55f : s.MildWet ? 0.15f : 0f) + (s.Rich < 2.6f && (s.Cold || s.MildWet) ? 0.4f : 0f))]),
        new("arrozal", "Arrozal", 14f, s => s.Rain || s.Savanna || s.WarmWet ? Soggy(s) * s.Flat * Below(s.Z, 350f) * (s.River || s.CoastKm < 80f ? 1f : 0.2f) : 0f, _ => [("arroz", 1f)]),
        new("milharal", "Milharal", 9f, s => Fertile(s) * s.Flat * Below(s.Z, 1500f) * (s.WarmWet || s.Savanna ? 1f : s.MildWet ? 0.5f : 0f), _ => [("milho", 1f)]),
        new("altiplano", "Roça de altitude", 10f, s => s.Ice || s.Desert ? 0f : DeepSoil(s) * (Gauss(s.Z, 2400f, 900f) * (MathF.Abs(s.Lat) < 45f ? 1f : 0.3f) + (s.MildWet || s.Cold ? 0.12f * s.Flat : 0f)), _ => [("batata", 1f)]),
        new("sequeiro", "Lavoura de terra seca", 7f, s => Sun(s) * s.Flat * Below(s.Z, 1500f) * (s.Steppe ? 1f : s.Savanna ? 0.5f : 0f), s =>
            [("painco", s.Rich < 2.6f ? 0.85f : 0.5f), ("grao_de_bico", 0.4f), ("gergelim", 0.45f), ("lentilha", 0.4f)]),
        new("mediterranea", "Encosta mediterrânea", 40f, s => Drained(s) * (s.Med ? 1f : s.Steppe && MathF.Abs(s.Lat) is > 25f and < 46f && s.CoastKm < 300f ? 0.6f : 0f) * Below(s.Z, 900f), _ =>
            [("oliva", 0.75f), ("lentilha", 0.25f), ("grao_de_bico", 0.3f), ("acafrao", 0.2f), ("nozes", 0.25f)]),
        new("fibras", "Campo de fibras", 16f, s => DeepSoil(s) * Sun(s) * s.Flat * Below(s.Z, 700f) * (s.MildWet || s.Cold ? 1f : s.WarmWet ? 0.5f : 0f) * (s.River ? 1f : 0.4f), _ => [("linho", 0.7f), ("canhamo", 0.6f)]),
        new("oasis", "Oásis", 30f, s => s.Desert && (s.Lake || s.River) && MathF.Abs(s.Lat) < 38f ? 1f : 0f, _ => [("tamara", 1f), ("gergelim", 0.15f)]),
        new("incenso", "Mata de incenso", 6f, s => (s.Desert || s.Steppe) && MathF.Abs(s.Lat) < 26f ? Below(s.Z, 1400f) * (s.CoastKm < 500f ? 1f : 0.3f) : 0f, _ => [("incenso", 1f)]),
        new("canavial", "Canavial", 7f, s => s.Rain || s.Savanna || s.WarmWet && MathF.Abs(s.Lat) < 32f ? Fertile(s) * s.Flat * Below(s.Z, 500f) * (s.River || s.CoastKm < 200f ? 1f : 0.3f) : 0f, _ => [("cana", 1f)]),
        new("floresta_tropical", "Floresta tropical", 5f, s => s.Rain ? Below(s.Z, 1200f) : s.Savanna ? 0.15f : 0f, s => [("madeiras_nobres", 0.9f), ("baunilha", s.Rain ? 0.4f : 0.1f)]),
        new("cha", "Encosta de chá", 15f, s => s.WarmWet || s.Rain || s.WetHills ? Drained(s) * (1.1f - s.Flat) * Gauss(s.Z, 1100f, 700f) : 0f, _ => [("cha", 1f)]),
        new("bosque", "Bosque temperado", 8f, s => (s.MildWet || s.WarmWet || s.Cold ? 1f : 0f) * Below(s.Z, 1400f), s =>
            [("mel", 0.6f), ("nozes", 0.5f), ("madeiras_nobres", 0.25f)]),
        new("amoreiral", "Amoreiral", 13f, s => s.WarmWet ? Below(s.Z, 800f) : s.Med ? 0.25f : 0f, _ => [("seda", 1f)]),
        new("ambar", "Costa de âmbar", 32f, s => (s.Cold || s.MildWet || s.Boreal) && s.CoastKm < 90f ? s.Flat * Below(s.Z, 200f) : 0f, _ => [("ambar", 1f)]),
        new("pasto", "Pastagem", 8f, s => s.Flat * Below(s.Z, 1500f) * (s.MildWet || s.WarmWet || s.Savanna ? 1f : s.Cold ? 0.6f : 0f), _ => [("gado", 0.85f), ("equinos", 0.3f)]),
        new("estepe", "Estepe", 5f, s => s.Steppe ? 0.3f + 0.7f * s.Flat : 0f, _ => [("equinos", 0.6f), ("ovinos", 0.6f), ("caprinos", 0.3f)]),
        new("pasto_serra", "Pasto de serra", 8f, s => s.Ice || s.Desert ? 0f : s.Med ? 0.7f : Gauss(s.Z, 1700f, 800f) * (1.1f - s.Flat), _ => [("caprinos", 0.7f), ("ovinos", 0.6f)]),
        new("criacao", "Criação de quintal", 8f, s => s.Flat * Below(s.Z, 900f) * (s.MildWet || s.WarmWet ? 1f : s.Rain || s.Savanna || s.Cold ? 0.6f : 0f), _ => [("suinos", 0.7f), ("galinaceos", 0.75f)]),
        new("pesqueiro", "Pesqueiro", 20f, s => s.Shelf && MathF.Abs(s.Lat) < 72f ? (MathF.Abs(s.Lat) > 30f ? 1f : 0.5f) : 0f, _ => [("peixes", 1f)], true),
        new("perolas", "Banco de pérolas", 13f, s => s.Shelf && s.Z > -120f && MathF.Abs(s.Lat) < 28f ? 1f : 0f, _ => [("perolas", 1f)], true),
        new("vulcao", "Vulcão", 50f, s => s.VolcanoKm <= 0f ? 1f : 0f, _ => [("vulcao", 1f)]),
        new("termas", "Fonte termal", 12f, s => MathF.Max(Near(s.VolcanoKm, 100f), 0.15f * MathF.Max(s.Rift, s.Collision)), _ => [("termas", 1f)]),
    ];

    private static readonly DepositType Crater = new("meteoro", "Cratera do meteoro", 0f, _ => 0f, _ => []),
        CrystalRain = new("chuva_cristais", "Chuva de cristais", 0f, _ => 0f, _ => []),
        StrayCrystal = new("cristal_solto", "Cristal caído", 0f, _ => 0f, _ => []);

    /// Os cristais azuis não seguem clima nem rocha: vieram num meteoro. Um impacto, a faixa de pedaços que caíram antes dele, na direção
    /// de onde o meteoro vinha (menores quanto mais longe), e fragmentos soltos pelo mundo. O que caiu no mar se perdeu.
    private static void Meteor(List<(DepositType Type, int Pixel, float Size, List<string> Goods)> found, float[] z, int w, Stream rng)
    {
        Vector3 center = default;
        bool landed = false;
        for (int tries = 0; tries < 5000 && !landed; tries++)
        {
            center = rng.OnSphere();
            landed = MathF.Abs(center.Y) < 0.9f && z[PixelAt(center, w)] >= 0f;  // fora dos polos (até ~64 graus)
        }
        if (!landed) return;
        void Fall(DepositType type, Vector3 at, float size) => found.Add((type, PixelAt(at, w), size, ["cristal_azul"]));
        Fall(Crater, center, 400f);
        Vector3 back = rng.OnSphere().Cross(center).Normalized(), side = center.Cross(back);
        for (int made = 0, tries = 0; made < 50 && tries < 2000; tries++)
        {
            float u = rng.Next(), along = 60f + 3500f * u * u, across = (rng.Next() + rng.Next() - 1f) * (120f + 0.3f * along);
            Vector3 at = (center + (back * along + side * across) / R).Normalized();
            if (z[PixelAt(at, w)] < 0f) continue;
            Fall(CrystalRain, at, Size(rng) * 8f * MathF.Exp(-along / 1200f));
            made++;
        }
        for (int made = 0, tries = 0; made < 40 && tries < 2000; tries++)
        {
            Vector3 at = rng.OnSphere();
            if (z[PixelAt(at, w)] < 0f) continue;
            Fall(StrayCrystal, at, 0.3f * MathF.Sqrt(Size(rng)));
            made++;
        }
    }

    private static readonly Dictionary<string, (float Km2, string Why)> ProduceReasons = new()
    {
        ["Campo de cereais"] = (12000, "Terra plana, de chuva regular e inverno marcado, é onde o trigo e a cevada rendem; o centeio aguenta o solo pobre."),
        ["Arrozal"] = (6000, "Calor e uma várzea baixa, de solo que segura a água: o arroz cresce com o pé na água."),
        ["Milharal"] = (10000, "Verão quente e chuvoso em terra plana e fértil, o que o milho pede."),
        ["Roça de altitude"] = (3000, "Terra fria e alta, onde o cereal rende pouco e a batata aguenta."),
        ["Lavoura de terra seca"] = (9000, "Chove pouco aqui: só vingam os grãos que aguentam a seca."),
        ["Encosta mediterrânea"] = (4000, "Costa de verão seco e inverno brando, em solo que drena: o que a oliveira pede."),
        ["Campo de fibras"] = (3000, "Terra fresca, úmida e funda, boa para as plantas de fio."),
        ["Oásis"] = (600, "Um rio ou lago no meio do deserto: a tamareira quer a raiz na água e a copa no calor."),
        ["Mata de incenso"] = (5000, "As árvores que dão a resina do incenso crescem na borda quente e seca do deserto."),
        ["Canavial"] = (5000, "Calor o ano todo, chuva e terra baixa e fértil: a cana não aguenta geada."),
        ["Floresta tropical"] = (20000, "Chove quase o ano inteiro; na mata densa crescem as madeiras duras e a orquídea da baunilha."),
        ["Encosta de chá"] = (2000, "Encosta quente, úmida e bem drenada, como o chá gosta."),
        ["Bosque temperado"] = (8000, "Bosque de estações marcadas: flores para as abelhas, nogueiras e madeira boa."),
        ["Amoreiral"] = (3000, "Verão quente e úmido faz crescer a amoreira, que alimenta o bicho-da-seda."),
        ["Costa de âmbar"] = (1500, "A resina de uma floresta muito antiga endureceu, e o mar frio a devolve à praia."),
        ["Pastagem"] = (15000, "Capim verde em terra plana e com chuva: pasto para rebanhos grandes."),
        ["Estepe"] = (25000, "Campo aberto e seco demais para lavoura, mas bom para rebanhos que andam."),
        ["Pasto de serra"] = (5000, "Encosta de capim ralo, que cabras e ovelhas aproveitam."),
        ["Criação de quintal"] = (4000, "Terra de lavoura e bosque, com sobras para engordar porcos e aves."),
        ["Pesqueiro"] = (20000, "Mar raso, com luz até o fundo e comida trazida pelos rios: os cardumes se juntam aqui."),
        ["Banco de pérolas"] = (1000, "Mar raso e quente, onde as ostras formam bancos."),
        ["Cratera do meteoro"] = (400, "O corpo do meteoro caiu aqui. É a maior concentração de cristais azuis do mundo."),
        ["Chuva de cristais"] = (800, "O meteoro se partiu no caminho e fez chover cristais nesta faixa, antes de bater no chão."),
        ["Cristal caído"] = (100, "Um pedaço do meteoro que se soltou cedo e caiu longe dos outros."),
        ["Vulcão"] = (300, "O magma encontra saída aqui."),
        ["Fonte termal"] = (100, "A água desce pelas falhas, esquenta perto do magma e volta à superfície."),
    };
}
