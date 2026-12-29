using System;
using System.Linq;
using System.Threading.Tasks;
using Godot;

namespace Evron;

/// Fase 4: biomas, rochas, províncias, vulcanismo, solos e vegetação, nas cores dos mapas do Gleba (as que o Evron e as
/// regras de recursos leem). As tabelas de bioma, solo e vegetação saíram do cruzamento dos mapas do Evron.
/// Não mexe na altitude: vale também para completar um mundo já gravado.
public partial class PlanetGenerator
{
    private static readonly double[,] Viridis9 =
    {
        { 68, 1, 84 }, { 72, 45, 123 }, { 59, 82, 139 }, { 44, 115, 142 }, { 33, 145, 140 }, { 40, 174, 128 }, { 94, 201, 98 },
        { 173, 220, 48 }, { 253, 231, 37 },
    };

    private static void Put(byte[] rgb, int i, int color)
    {
        rgb[3 * i] = (byte)(color >> 16);
        rgb[3 * i + 1] = (byte)(color >> 8);
        rgb[3 * i + 2] = (byte)color;
    }

    private static void PutViridis(byte[] rgb, int i, float index)  // 0..8
    {
        float v = Math.Clamp(index, 0f, 8f);
        int s = Math.Min((int)v, 7);
        for (int c = 0; c < 3; c++) rgb[3 * i + c] = (byte)Math.Round(Viridis9[s, c] + (Viridis9[s + 1, c] - Viridis9[s, c]) * (v - s));
    }

    /// O índice (0..8) de uma cor de PutViridis, pelo verde dela, que só cresce.
    private static float ViridisIndex(byte green)
    {
        int s = 0;
        while (s < 7 && green > Viridis9[s + 1, 1]) s++;
        return Math.Clamp((float)((green - Viridis9[s, 1]) / (Viridis9[s + 1, 1] - Viridis9[s, 1])) + s, 0f, 8f);
    }

    // Köppen (cor de Clima.png) -> bioma do Gleba. Quando há dois, u escolhe: a posição do ponto entre os do mesmo clima, do
    // mais seco ao mais chuvoso (na tundra, do mais frio ao mais quente). Assim a mistura fica nas bordas, não em ilhas.
    private static int Biome(int climate, float height, float u)
    {
        bool high = height >= 1500f;
        return climate switch
        {
            0x0000ff => 0x447821,
            0x0077ff => u < 0.3f ? 0xd4aa00 : 0x447821,
            0x46a9ff => u < 0.7f ? 0xd4aa00 : 0x447821,
            0x007e7e => high ? 0x87decd : 0x2ca05a,
            0x329633 or 0x33bf01 => 0xc6afe9,
            0x38c7ff => high ? 0xcdde87 : u < 0.85f ? 0x71c837 : 0x005500,
            0x686868 => 0xececec,
            0xb2b2b2 => high || u < 0.5f ? 0x87decd : 0x2ca05a,
            0xc6c700 or 0xffff00 or 0x969600 => 0xc87137,
            0xc6ff4e => !high && u < 0.35f ? 0xcdde87 : 0x71c837,
            0x66ff33 => high && u < 0.55f ? 0xcdde87 : 0x71c837,
            0xf5a300 => u < 0.78f ? 0xcdde87 : 0xffdd55,
            0xff0000 or 0xff9696 => u < 0.65f ? 0xfff6d5 : 0xcdde87,
            0xffdb63 => high && u < 0.4f ? 0xc6afe9 : 0xcdde87,
            0x4c51b5 or 0x320087 or 0x00465f or 0x5a78dc => 0x2ca05a,  // as classes frias que o Evron não tem
            _ => 0x71c837,
        };
    }

    /// Para cada ponto em terra, a fração dos pontos do mesmo clima com chave menor (0..1).
    private static float[] Ranks(float[] z, byte[] climate, byte[] rain, FastNoiseLite ragged, int w)
    {
        const int Bins = 512;
        var key = new ushort[z.Length];
        Parallel.For(0, z.Length, i =>
        {
            if (z[i] < 0f) return;
            bool tundra = climate[3 * i] == 0xb2 && climate[3 * i + 1] == 0xb2;
            float lat = MathF.Abs(0.5f - (i / w + 0.5f) / (w / 2)) * 2f;  // 0 no equador, 1 no polo
            // O verde da escala da chuva só cresce. O ruído deixa a borda recortada.
            float v = (tundra ? 1f - lat : rain[3 * i + 1] / 255f) + 0.05f * At(ragged, PointAt(i, w));
            key[i] = (ushort)Math.Clamp((int)(v * (Bins - 1)), 0, Bins - 1);
        });
        var counts = new System.Collections.Generic.Dictionary<int, int[]>();
        int Class(int i) => climate[3 * i] << 16 | climate[3 * i + 1] << 8 | climate[3 * i + 2];
        for (int i = 0; i < z.Length; i++)
        {
            if (z[i] < 0f) continue;
            if (!counts.TryGetValue(Class(i), out var bins)) counts[Class(i)] = bins = new int[Bins];
            bins[key[i]]++;
        }
        foreach (var bins in counts.Values)
            for (int b = 1; b < Bins; b++) bins[b] += bins[b - 1];
        var rank = new float[z.Length];
        for (int i = 0; i < z.Length; i++)
        {
            if (z[i] < 0f) continue;
            var bins = counts[Class(i)];
            rank[i] = (bins[key[i]] - 0.5f) / bins[Bins - 1];
        }
        return rank;
    }

    // Por bioma: vegetação (arbusto R, grama G, árvore B), textura (areia, silte, argila) e os índices de riqueza, espessura e
    // permeabilidade do solo (0..8 na escala de cor).
    private static (int Veg, int Texture, float Rich, float Depth, float Perm) Soil(int biome) => biome switch
    {
        0x005500 => (0x0c18d5, 0x23a138, 3.6f, 6.4f, 7.3f),
        0x2ca05a => (0x0c18c5, 0x11c328, 3.0f, 7.2f, 7.9f),
        0x447821 => (0x0d19d3, 0x674a4b, 3.3f, 4.5f, 5.5f),
        0x71c837 => (0x1122c7, 0x6e4945, 3.3f, 3.4f, 5.3f),
        0x87decd => (0x062007, 0x5b5f43, 4.3f, 2.9f, 5.8f),
        0xc6afe9 => (0x0b3b04, 0x841c5c, 5.4f, 1.7f, 4.4f),
        0xc87137 => (0x24577f, 0x774144, 3.5f, 2.8f, 5.1f),
        0xcdde87 => (0x3a8529, 0x714249, 3.4f, 2.6f, 5.2f),
        0xd4aa00 => (0x0d18d6, 0x69494b, 3.3f, 4.4f, 5.4f),
        0xececec => (0x000000, 0x28b023, 3.2f, 4.1f, 7.5f),
        0xffdd55 => (0x3d8d1e, 0x734544, 3.0f, 2.6f, 5.2f),
        _ => (0x1e0700, 0x9e2936, 3.5f, 1.1f, 4.1f),  // deserto
    };

    // As rochas de cada ambiente, com o peso de cada uma.
    private static readonly (string Code, float Weight)[] Platform =
    {
        ("arenito", 16), ("siltito", 15), ("silex", 5), ("conglomerado", 6), ("calcario", 9), ("dolomito", 4), ("lamito", 4), ("argilito", 4),
        ("folhelho", 6), ("cre", 3), ("brecha", 2), ("granito", 8), ("gnaisse", 6), ("granodiorito", 4), ("migmatito", 3), ("granulito", 2), ("quartzito", 3), ("diorito", 3),
    };
    private static readonly (string Code, float Weight)[] Mountains =
    {
        ("gnaisse", 14), ("xisto", 12), ("filito", 8), ("ardosia", 8), ("granito", 14), ("quartzito", 8), ("marmore", 7), ("migmatito", 6),
        ("granulito", 4), ("anfibolito", 6), ("eclogito", 3), ("skarn", 4), ("hornfels", 3), ("calcario", 5), ("granodiorito", 8), ("diorito", 6), ("andesito", 5),
    };
    private static readonly (string Code, float Weight)[] Arc =
    {
        ("andesito", 22), ("dacito", 12), ("diorito", 11), ("granodiorito", 13), ("riolito", 8), ("basalto", 7), ("gabro", 4), ("hornfels", 4),
        ("skarn", 5), ("xisto_azul", 3), ("eclogito", 2), ("rocha_verde", 4), ("xisto_verde", 4), ("granito", 6),
    };
    private static readonly (string Code, float Weight)[] Rifts =
    {
        ("basalto", 30), ("picrobasalto", 8), ("riolito", 14), ("brecha", 12), ("conglomerado", 16), ("arenito", 10), ("halita", 6), ("gabro", 4),
    };
    private static readonly (string Code, float Weight)[] Floods = { ("basalto", 80), ("picrobasalto", 12), ("gabro", 8) };
    private static readonly (string Code, float Weight)[] Deep = { ("basalto", 55), ("gabro", 20), ("silex", 12), ("peridotito", 8), ("argilito", 5) };

    private static int Pick((string Code, float Weight)[] rocks, float u)
    {
        float left = u * rocks.Sum(r => r.Weight);
        foreach (var (code, weight) in rocks)
            if ((left -= weight) <= 0f) return ResourceGenerator.RockColors[code][0];
        return ResourceGenerator.RockColors[rocks[^1].Code][0];
    }

    // Manchas de ~200 km com um valor de 0 a 1 cada.
    private static FastNoiseLite Patches(Stream seeds, float frequency) => new()
    {
        Seed = (int)(seeds.Next() * int.MaxValue),
        NoiseType = FastNoiseLite.NoiseTypeEnum.Cellular,
        CellularReturnType = FastNoiseLite.CellularReturnTypeEnum.CellValue,
        FractalType = FastNoiseLite.FractalTypeEnum.None,
        Frequency = frequency,
    };

    /// height: float32 (metros); climate, rain e water: os pixels RGB de Clima.png, Average Rainfall.png e Waterbodies.png. Devolve os pixels RGB de cada
    /// mapa, pelo nome do arquivo. A semente, as placas e o relevo são os do mundo (mundo.json).
    public Godot.Collections.Dictionary Geology(long seed, int plateCount, float relief, byte[] height, byte[] climate, byte[] rain, byte[] water, bool oldRanges)
    {
        int n = height.Length / sizeof(float), w = (int)Math.Sqrt(n * 2), h = w / 2;
        if (w * h != n || climate.Length != 3 * n || rain.Length != 3 * n || water.Length != 3 * n || plateCount < 2 || plateCount > 60)
            throw new ArgumentException("mapas de tamanhos diferentes ou placas fora do intervalo");
        var z = new float[n];
        Buffer.BlockCopy(height, 0, z, 0, height.Length);
        var t = _plates.Key == (seed, plateCount, relief, w) ? _plates.Value : Tectonics(seed, plateCount, relief, w);
        _plates = default;

        var seeds = new Stream(seed, 3);
        FastNoiseLite warp = Noise(seeds, 20f, 4), rocks = Patches(seeds, 18f), mix = Patches(seeds, 40f), floods = Noise(seeds, 3f, 4), tone = Noise(seeds, 12f, 4),
            ragged = Noise(seeds, 14f, 5);
        var plateColor = new int[plateCount];
        for (int k = 0; k < plateCount; k++) plateColor[k] = 0x303030 + (int)(seeds.Next() * 0xc0) * 0x10000 + (int)(seeds.Next() * 0xc0) * 0x100 + (int)(seeds.Next() * 0xc0);

        // As serras que fazem "orógeno": o décimo da terra que mais soergueu (como no Evron).
        var rises = Enumerable.Range(0, n).Where(i => z[i] >= 0f).Select(i => t.Up[i]).ToArray();
        Array.Sort(rises);
        float orogen = rises.Length == 0 ? float.MaxValue : MathF.Max(rises[(int)(rises.Length * 0.9f)], 300f);

        var rank = Ranks(z, climate, rain, ragged, w);

        byte[] Map() => new byte[3 * n];
        byte[] biomes = Map(), bedrock = Map(), provinces = Map(), volcanoes = Map(), vegetation = Map(), texture = Map(),
            rich = Map(), depth = Map(), perm = Map(), plates = Map(), uplift = Map();
        Parallel.For(0, h, y =>
        {
            float cos = MathF.Max(MathF.Cos(Mathf.Pi * (0.5f - (y + 0.5f) / h)), 0.05f), step = 20015f / h * 1000f;
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                Vector3 p = PointAt(i, w);
                var q = p + new Vector3(At(warp, p), At(warp, new Vector3(p.Y, p.Z, p.X)), At(warp, new Vector3(p.Z, p.X, p.Y))) * 0.035f;  // bordas tortas
                float u = At(rocks, q) * 0.5f + 0.5f, blend = At(mix, q) * 0.5f + 0.5f, shade = At(tone, p);
                bool sea = z[i] < 0f;
                bool lake = !sea && !(water[3 * i] == water[3 * i + 1] && water[3 * i + 1] == water[3 * i + 2]);
                bool flood = At(floods, p) > 0.52f;
                int koppen = climate[3 * i] << 16 | climate[3 * i + 1] << 8 | climate[3 * i + 2];

                // Serra de sub-placa só onde o relevo a tem de pé (no mar e na costa ela foi recortada).
                bool ancient = oldRanges && t.Old[i] > 500f && z[i] > 700f;
                Put(plates, i, plateColor[t.Owner[i]]);
                PutViridis(uplift, i, (t.Up[i] + (oldRanges ? t.Old[i] * Smooth(z[i] / 700f) : 0f)) / 5000f * 8f);
                Put(provinces, i, flood && !sea ? 0x996699 : !sea && (t.Up[i] > orogen || ancient) ? 0x99ffcc : z[i] < -2000f ? 0x8899aa : 0x323232);
                Put(volcanoes, i, sea ? 0x1e1e1e : 0x505050);

                var group = z[i] < -2000f ? Deep : flood ? Floods
                    : t.Arc[i] > 0.15f && t.Arc[i] >= t.Collision[i] ? Arc
                    : t.Collision[i] > 0.3f || t.Up[i] > orogen || ancient ? Mountains
                    : t.Rift[i] > 0.4f ? Rifts : Platform;
                int rock = Pick(group, u);
                // Sal-gema: baixadas secas.
                if (group == Platform && koppen is 0xff0000 or 0xff9696 && z[i] < 500f && blend > 0.88f) rock = ResourceGenerator.RockColors["halita"][0];
                if (sea) rock = (rock >> 16) / 5 << 16 | (rock >> 8 & 255) / 5 << 8 | (rock & 255) / 5;
                Put(bedrock, i, rock);

                if (sea || lake)
                {
                    Put(biomes, i, 0xffffff);
                    foreach (var map in new[] { vegetation, texture, rich, depth, perm }) Put(map, i, 0x1e1e1e);
                    continue;
                }
                int biome = Biome(koppen, z[i], rank[i]);
                Put(biomes, i, biome);
                var soil = Soil(biome);
                int east = y * w + (x + 1) % w, south = Math.Min(y + 1, h - 1) * w + x;
                float slope = MathF.Sqrt(MathF.Pow((z[east] - z[i]) / (step * cos), 2) + MathF.Pow((z[south] - z[i]) / step, 2));
                float steep = Math.Clamp(slope * 40f, 0f, 2.5f);
                bool volcanic = group == Arc || group == Rifts || flood;
                float Channel(int color, int shift) => Math.Clamp((color >> shift & 255) * (1f + 0.6f * shade), 0f, 255f);
                Put(vegetation, i, (int)Channel(soil.Veg, 16) << 16 | (int)Channel(soil.Veg, 8) << 8 | (int)Channel(soil.Veg, 0));
                Put(texture, i, (int)Channel(soil.Texture, 16) << 16 | (int)Channel(soil.Texture, 8) << 8 | (int)Channel(soil.Texture, 0));
                PutViridis(rich, i, soil.Rich + 4f * shade + (volcanic ? 1.2f : 0f) - 0.5f * steep);
                PutViridis(depth, i, soil.Depth + 2f * shade - steep);
                PutViridis(perm, i, soil.Perm + 2f * shade);
            }
        });
        Volcanoes(volcanoes, z, t, seeds, w);

        var result = new Godot.Collections.Dictionary();
        foreach (var (name, map) in new[] {
            ("BiomasGleba", biomes), ("Bedrock", bedrock), ("Provincias geologicas", provinces), ("Vulcanismo", volcanoes),
            ("Vegetação", vegetation), ("Soil Texture", texture), ("Soil Richness", rich), ("Soil Depth", depth),
            ("Soil Permeability", perm), ("Placas tectonicas", plates), ("Orogeny Strenght", uplift) })
            result[name + ".png"] = map;
        return result;
    }

    /// Vulcões são pontos (no Evron, menos de 1% da terra): as regras de recursos olham até centenas de km em volta.
    private static void Volcanoes(byte[] rgb, float[] z, Plates t, Stream seeds, int w)
    {
        int h = w / 2;
        float radius = MathF.Max(w / 1400f, 1f);  // ~30 km
        void Dot(Vector3 p, int color)
        {
            float lat = MathF.Asin(Math.Clamp(p.Y, -1f, 1f)), lon = MathF.Atan2(p.X, p.Z);
            int cx = (int)((lon / Mathf.Tau + 0.5f) * w), cy = (int)((0.5f - lat / Mathf.Pi) * h);
            float wide = radius / MathF.Max(MathF.Cos(lat), 0.1f);
            for (int dy = -(int)radius; dy <= (int)radius; dy++)
                for (int dx = -(int)wide; dx <= (int)wide; dx++)
                    if (cy + dy >= 0 && cy + dy < h && dx * dx / (wide * wide) + dy * dy / (radius * radius) <= 1f)
                        Put(rgb, (cy + dy) * w + (cx + dx + w) % w, color);
        }
        int Pixel(Vector3 p) => Math.Min((int)((0.5f - MathF.Asin(Math.Clamp(p.Y, -1f, 1f)) / Mathf.Pi) * h), h - 1) * w
            + Math.Min((int)((MathF.Atan2(p.X, p.Z) / Mathf.Tau + 0.5f) * w), w - 1);

        // Ativo (cor forte) ou extinto (escura).
        foreach (var (strength, live, dead, count) in new[] {
            (t.Arc, 0x00fa32, 0x003e0c, 500), (t.Collision, 0xffffff, 0x3f3f3f, 120), (t.Rift, 0xfa0000, 0x3e0000, 160), (t.Ridge, 0xfa0000, 0x3e0000, 200) })
            for (int tries = 0, made = 0; tries < 200000 && made < count; tries++)
            {
                var p = seeds.OnSphere();
                int i = Pixel(p);
                bool water = strength == t.Ridge;  // dorsal é no fundo do mar; os outros, em terra
                if (strength[i] < 0.5f || water != z[i] < 0f) continue;
                Dot(p, seeds.Next() < 0.6f ? live : dead);
                made++;
            }
        // Pontos quentes: correntes de vulcões, só o primeiro ativo.
        for (int k = 0; k < 14; k++)
        {
            Vector3 p = seeds.OnSphere(), way = seeds.OnSphere().Cross(p).Normalized();
            for (int v = 0; v < 6; v++) Dot((p + way * (v * 0.025f)).Normalized(), v == 0 ? 0xfa9600 : 0x3e2500);
        }
    }
}
