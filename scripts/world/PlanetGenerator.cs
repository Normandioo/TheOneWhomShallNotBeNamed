using System;
using System.Linq;
using System.Threading.Tasks;
using Godot;

namespace Evron;

/// Gerador de planetas: placas e relevo (fase 1) e, por cima, erosão, rios e lagos (fase 2, PlanetErosion).
/// A altitude sai em metros (mar em 0), equiretangular, na ordem do EvronGeo.
/// Tudo é função da posição 3D na esfera (sem emenda em 180°) e da semente: os mesmos parâmetros dão o mesmo planeta.
public partial class PlanetGenerator : RefCounted
{
    public int Version { get; private set; } = 5;  // mudou o resultado, sobe a versão

    private const float R = 6371f;          // km
    private const float PairReachKm = 1600f; // até onde uma borda de placa mexe no relevo
    private const float ShelfExtra = 0.08f;  // crosta continental além da terra pedida: sobra plataforma no mar

    private struct Plate
    {
        public Vector3 Seed, Spin;
        public bool Continental;
    }

    // SplitMix64: a mesma sequência em qualquer versão do .NET.
    private sealed class Stream(long seed, int stage)
    {
        // Sem misturar antes, a semente s+1 daria a sequência da s adiantada em um sorteio.
        private ulong _state = Mix(Mix((ulong)seed) + (ulong)stage);

        private static ulong Mix(ulong z)
        {
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            return z ^ (z >> 31);
        }

        public float Next()
        {
            return (Mix(_state += 0x9E3779B97F4A7C15UL) >> 40) / (float)(1 << 24);
        }

        public Vector3 OnSphere()
        {
            float z = 2f * Next() - 1f, a = Mathf.Tau * Next(), r = MathF.Sqrt(1f - z * z);
            return new Vector3(r * MathF.Cos(a), z, r * MathF.Sin(a));
        }
    }

    private static FastNoiseLite Noise(Stream seeds, float frequency, int octaves, bool ridged = false) => new()
    {
        Seed = (int)(seeds.Next() * int.MaxValue),
        NoiseType = FastNoiseLite.NoiseTypeEnum.Simplex,
        FractalType = ridged ? FastNoiseLite.FractalTypeEnum.Ridged : FastNoiseLite.FractalTypeEnum.Fbm,
        FractalOctaves = octaves,
        Frequency = frequency,  // em ciclos por raio do planeta
    };

    private static float At(FastNoiseLite n, Vector3 p) => n.GetNoise3D(p.X, p.Y, p.Z);

    private static float Smooth(float t)
    {
        t = Math.Clamp(t, 0f, 1f);
        return t * t * (3f - 2f * t);
    }

    private static float Gauss(float x, float center, float width)
    {
        float t = (x - center) / width;
        return MathF.Exp(-t * t);
    }

    // Controles do clima (PlanetClimate): valem para os rios, que seguem a chuva.
    public float Warm { get; set; }
    public float Wet { get; set; } = 1f;
    public float Tilt { get; set; } = 23.5f;

    private static Vector3 PointAt(int i, int w)
    {
        float lat = Mathf.Pi * (0.5f - (i / w + 0.5f) / (w / 2)), lon = Mathf.Tau * ((i % w + 0.5f) / w - 0.5f);
        return new Vector3(MathF.Cos(lat) * MathF.Sin(lon), MathF.Sin(lat), MathF.Cos(lat) * MathF.Cos(lon));
    }

    private sealed record Plates(float[] Crust, float[] Up, float[] Down, byte[] Owner,
        float[] Arc, float[] Collision, float[] Rift, float[] Ridge, FastNoiseLite Hills, FastNoiseLite Detail, float[] Old, float[] Rifting);

    /// Fase 1a: as placas e o que as bordas fazem. A altitude e a geologia saem do mesmo resultado.
    private static Plates Tectonics(long seed, int plateCount, float relief, int w)
    {
        int h = w / 2;
        var rng = new Stream(seed, 1);
        var plates = new Plate[plateCount];
        for (int i = 0; i < plateCount; i++)
            plates[i] = new Plate { Seed = rng.OnSphere(), Spin = rng.OnSphere() * (0.3f + 0.7f * rng.Next()), Continental = rng.Next() < 0.4f };

        var seeds = new Stream(seed, 2);
        FastNoiseLite warpX = Noise(seeds, 1.6f, 5), warpY = Noise(seeds, 1.6f, 5), warpZ = Noise(seeds, 1.6f, 5),
            crustNoise = Noise(seeds, 1.3f, 7), strength = Noise(seeds, 2.5f, 3), ridges = Noise(seeds, 9f, 5, true),
            islands = Noise(seeds, 14f, 4), hills = Noise(seeds, 4f, 6), detail = Noise(seeds, 30f, 4);

        // Sub-placas: pedaços de cada placa que ainda se mexem um pouco entre si. Onde dois se apertam sobe uma cordilheira
        // larga, que nasce e morre com a própria borda; onde se afastam abre um vale (lagos). Sorteio à parte: as placas,
        // e com elas os continentes, não mudam.
        var past = new Stream(seed, 8);
        var parts = new (Vector3 Seed, Vector3 Spin, int Plate)[plateCount * 7];
        for (int i = 0; i < parts.Length; i++)
        {
            var at = past.OnSphere();
            int home = 0;
            for (int k = 1; k < plateCount; k++)
                if (at.Dot(plates[k].Seed) > at.Dot(plates[home].Seed)) home = k;
            parts[i] = (at, past.OnSphere(), home);
        }
        var partsOf = Enumerable.Range(0, plateCount).Select(k => parts.Where(s => s.Plate == k).ToArray()).ToArray();
        FastNoiseLite bend = Noise(past, 3.5f, 5), broad = Noise(past, 5f, 3), spurs = Noise(past, 16f, 5, true);

        Vector3 Point(int i) => PointAt(i, w);

        // 1. Crosta (contínua ou oceânica) e o que as bordas fazem. A crosta não é a placa: uma placa leva os dois tipos.
        var crust = new float[w * h];
        var up = new float[w * h];    // soerguimento (m)
        var down = new float[w * h];  // fossas e riftes (m, negativo)
        var owner = new byte[w * h];  // a placa de cada ponto
        var old = new float[w * h];   // altura das serras de sub-placa (m), antes de recortar no continente
        var rifting = new float[w * h];  // 0..1: vale onde duas sub-placas se afastam
        // O quanto cada ambiente vale no ponto (0..1), para as rochas e os vulcões (PlanetGeology).
        float[] arc = new float[w * h], collision = new float[w * h], rift = new float[w * h], ridge = new float[w * h];
        Parallel.For(0, h, () => (new float[plateCount], new int[plateCount]), (y, _, scratch) =>
        {
            var (angle, near) = scratch;
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                Vector3 p = Point(i);
                // Bordas tortas: a placa é escolhida numa posição deslocada por ruído.
                var q = (p + new Vector3(At(warpX, p), At(warpY, p), At(warpZ, p)) * 0.22f).Normalized();
                float nearest = float.MaxValue;
                for (int k = 0; k < plateCount; k++)
                {
                    angle[k] = MathF.Acos(Math.Clamp(q.Dot(plates[k].Seed), -1f, 1f));
                    if (angle[k] < nearest) owner[i] = (byte)k;
                    nearest = MathF.Min(nearest, angle[k]);
                }
                int count = 0;
                float bias = 0f, total = 0f;
                for (int k = 0; k < plateCount; k++)
                {
                    float km = (angle[k] - nearest) * R;
                    if (km >= PairReachKm) continue;
                    near[count++] = k;
                    float weight = MathF.Exp(-km / 350f);
                    bias += weight * (plates[k].Continental ? 1f : -1f);
                    total += weight;
                }
                crust[i] = At(crustNoise, p) + 0.22f * bias / total;

                var mine = partsOf[owner[i]];
                if (mine.Length >= 2)
                {
                    var r = (q + new Vector3(At(bend, p), At(bend, new Vector3(p.Y, p.Z, p.X)), At(bend, new Vector3(p.Z, p.X, p.Y))) * 0.14f).Normalized();
                    float d1 = float.MaxValue, d2 = float.MaxValue, d3 = float.MaxValue;
                    int a = 0, b = 0;
                    for (int k = 0; k < mine.Length; k++)
                    {
                        float d = MathF.Acos(Math.Clamp(r.Dot(mine[k].Seed), -1f, 1f));
                        if (d < d1) { (d3, d2, b, d1, a) = (d2, d1, a, d, k); }
                        else if (d < d2) { (d3, d2, b) = (d2, d, k); }
                        else if (d < d3) d3 = d;
                    }
                    // Some perto da borda da placa (quem manda lá é ela) e onde três sub-placas se encontram.
                    float other = float.MaxValue;
                    for (int k = 0; k < plateCount; k++)
                        if (k != owner[i]) other = MathF.Min(other, angle[k]);
                    float inside = Smooth((other - nearest) * R / 350f) * Smooth((d3 - d2) * R / 250f);
                    Vector3 across = mine[b].Seed - mine[a].Seed;
                    across = (across - p * across.Dot(p)).Normalized();
                    float squeeze = (mine[a].Spin.Cross(p) - mine[b].Spin.Cross(p)).Dot(across);
                    float km = (d2 - d1) * R * 0.5f;
                    float wide = Math.Clamp(1f + 1.6f * At(broad, p), 0.45f, 1.9f);
                    float crest = Math.Clamp(0.75f + 0.8f * At(spurs, p), 0.15f, 1.5f);  // picos e contrafortes
                    float rise = Smooth(squeeze * 1.3f - 0.1f) * inside;
                    old[i] = rise * (1000f * Gauss(km, 0, 170f * wide) * crest + 350f * Gauss(km, 0, 420f * wide)) * relief;
                    rifting[i] = Smooth(-squeeze * 1.5f - 0.2f) * inside * Gauss(km, 0, 35f);
                }
                float mountains = 0f, trenches = 0f;
                for (int a = 0; a < count; a++)
                    for (int b = a + 1; b < count; b++)
                    {
                        // "Over" é a placa que fica por cima: a continental, ou a de menor índice.
                        int over = near[a], under = near[b];
                        if (plates[under].Continental && !plates[over].Continental) (over, under) = (under, over);
                        // Some quando um dos dois deixa de estar perto: nada de degrau onde três placas se encontram.
                        float fade = Smooth(1f - (MathF.Max(angle[over], angle[under]) - nearest) * R / PairReachKm);
                        float s = (angle[under] - angle[over]) * R * 0.5f;  // km até a borda, positivo do lado de cima
                        Vector3 normal = plates[under].Seed - plates[over].Seed;
                        normal = (normal - p * normal.Dot(p)).Normalized();
                        float conv = Math.Clamp((plates[over].Spin.Cross(p) - plates[under].Spin.Cross(p)).Dot(normal), -1f, 1f);
                        float push = MathF.Max(conv, 0f), pull = MathF.Max(-conv, 0f);
                        bool c1 = plates[over].Continental, c2 = plates[under].Continental;
                        if (c2) { Mark(collision, fade * push * Gauss(s, 0, 300)); Mark(rift, fade * pull * Gauss(s, 0, 150)); }
                        else if (c1) Mark(arc, fade * push * Gauss(s, 230, 110));
                        else { Mark(arc, fade * push * Smooth(At(islands, p) * 2.5f + 0.4f) * Gauss(s, 170, 90)); Mark(ridge, fade * pull * Gauss(s, 0, 90)); }
                        void Mark(float[] to, float v) => to[i] = MathF.Max(to[i], v);
                        if (c2)  // continente com continente: cordilheira larga e planalto; afastando, rifte
                        {
                            mountains += fade * (push * (4200f * Gauss(s, 0, 220) + 1500f * Gauss(s, 0, 600))
                                + pull * 700f * (Gauss(s, 220, 110) + Gauss(s, -220, 110)));
                            trenches -= fade * pull * 1400f * Gauss(s, 0, 80);
                        }
                        else if (c1)  // oceano sob continente: fossa no mar e serra na costa
                        {
                            mountains += fade * push * 4600f * Gauss(s, 230, 160);
                            trenches -= fade * push * 3800f * Gauss(s, -60, 90);
                        }
                        else  // oceano com oceano: fossa e arco de ilhas; afastando, dorsal
                        {
                            float chain = Smooth(At(islands, p) * 2.5f + 0.4f);
                            mountains += fade * (push * 5200f * chain * Gauss(s, 170, 90) + pull * 1700f * Gauss(s, 0, 260));
                            trenches -= fade * push * 3600f * Gauss(s, -50, 80);
                        }
                    }
                // A força varia ao longo da borda e os picos não são todos iguais. Ridged vai de ~-1 a 1.
                float vary = Math.Clamp(1f + 1.4f * At(strength, p), 0.2f, 1.7f);
                float peak = Math.Clamp(0.95f + 0.6f * At(ridges, p), 0.35f, 1.5f);
                up[i] = MathF.Min(mountains * vary, 7500f) * peak * relief;
                down[i] = MathF.Max(trenches * vary, -5500f);
            }
            return scratch;
        }, _ => { });

        return new Plates(crust, up, down, owner, arc, collision, rift, ridge, hills, detail, old, rifting);
    }

    /// A média do soerguimento numa vizinhança de uns 120 km: é o que dá base às cristas estreitas.
    private static float[] Foothills(float[] up, int w)
    {
        const int Cell = 8;
        int h = w / 2, sw = w / Cell, sh = h / Cell, reach = Math.Max(w / 2048 * 6 / 4, 1);
        var small = new float[sw * sh];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
                small[Math.Min(y / Cell, sh - 1) * sw + Math.Min(x / Cell, sw - 1)] += up[y * w + x] / (Cell * Cell);
        for (int pass = 0; pass < 4; pass++)  // duas caixas em cada direção: quase uma gaussiana
        {
            var from = small;
            var to = new float[from.Length];
            bool across = pass % 2 == 0;
            Parallel.For(0, sh, y =>
            {
                for (int x = 0; x < sw; x++)
                {
                    float sum = 0f;
                    for (int k = -reach; k <= reach; k++)
                        sum += from[across ? y * sw + (x + k + sw) % sw : Math.Clamp(y + k, 0, sh - 1) * sw + x];
                    to[y * sw + x] = sum / (2 * reach + 1);
                }
            });
            small = to;
        }
        var result = new float[w * h];
        Parallel.For(0, h, y =>
        {
            float fy = Math.Clamp((y + 0.5f) / Cell - 0.5f, 0f, sh - 1.001f);
            for (int x = 0; x < w; x++)
            {
                float fx = (x + 0.5f) / Cell - 0.5f + sw;
                int x0 = (int)fx % sw, x1 = (x0 + 1) % sw, y0 = (int)fy;
                float ax = fx - (int)fx, ay = fy - y0;
                result[y * w + x] = Mathf.Lerp(Mathf.Lerp(small[y0 * sw + x0], small[y0 * sw + x1], ax),
                    Mathf.Lerp(small[(y0 + 1) * sw + x0], small[(y0 + 1) * sw + x1], ax), ay);
            }
        });
        return result;
    }

    /// Arquipélagos: cadeias de pontos quentes (uma fileira no rumo em que a placa anda) e enxames na plataforma.
    private static void Islands(float[] height, Plates t, long seed, int plateCount, float edge, int w)
    {
        int h = w / 2;
        var rng = new Stream(seed, 9);
        FastNoiseLite groups = Noise(rng, 6f, 3), bits = Noise(rng, 26f, 4), ragged = Noise(rng, 60f, 4);
        Parallel.For(0, w * h, i =>
        {
            float u = (t.Crust[i] - edge) / 0.09f;
            if (u > -0.1f || u < -2.5f) return;
            Vector3 p = PointAt(i, w);
            float swarm = Smooth((At(groups, p) - 0.12f) * 4f);
            if (swarm <= 0f) return;
            float bit = Smooth((At(bits, p) - 0.2f) * 3f) * swarm;
            if (bit > 0f) height[i] = MathF.Max(height[i], Mathf.Lerp(height[i], 450f, bit));
        });
        for (int chain = 0; chain < plateCount * 3 / 2; chain++)
        {
            Vector3 at = rng.OnSphere(), motion = rng.OnSphere().Cross(at).Normalized();
            int count = 4 + (int)(rng.Next() * 9);
            for (int n = 0; n < count; n++)
            {
                float age = n / (float)count;  // as mais antigas afundam
                float radius = (30f + 70f * rng.Next() * rng.Next()) * (1f - 0.5f * age);
                Stamp(at, radius, 1400f * (1f - age) + 150f);
                var side = at.Cross(motion) * (rng.Next() - 0.5f);
                at = (at + (motion + side) * ((70f + 130f * rng.Next()) / R)).Normalized();
            }
        }

        void Stamp(Vector3 c, float km, float peak)
        {
            float lat = MathF.Asin(Math.Clamp(c.Y, -1f, 1f)), lon = MathF.Atan2(c.X, c.Z);
            float reach = 2.5f * km / R;
            int cy = (int)((0.5f - lat / Mathf.Pi) * h), cx = (int)((lon / Mathf.Tau + 0.5f) * w);
            int dy = (int)(reach / Mathf.Pi * h) + 1, dx = (int)Math.Min(reach / MathF.Max(MathF.Cos(lat), 0.05f) / Mathf.Tau * w + 1, w / 2 - 1);
            for (int y = Math.Max(cy - dy, 0); y <= Math.Min(cy + dy, h - 1); y++)
                for (int x = cx - dx; x <= cx + dx; x++)
                {
                    int i = y * w + (x % w + w) % w;
                    Vector3 p = PointAt(i, w);
                    float d = MathF.Acos(Math.Clamp(p.Dot(c), -1f, 1f)) * R / km * (1f + 1.1f * At(ragged, p));  // costa recortada
                    if (d < 2.5f) height[i] = MathF.Max(height[i], -4200f + (4200f + peak) * MathF.Exp(-0.45f * d * d));
                }
        }
    }

    /// Quanto escavar depois da erosão (m), para os lagos: vales de rifte, bacias soltas e, perto dos polos, as do gelo.
    private static float[] Basins(Plates t, long seed, int w)
    {
        var rng = new Stream(seed, 10);
        FastNoiseLite ice = Noise(rng, 24f, 4), hollow = Noise(rng, 13f, 4), cut = Noise(rng, 11f, 3);
        var dig = new float[w * (w / 2)];
        Parallel.For(0, dig.Length, i =>
        {
            Vector3 p = PointAt(i, w);
            float cold = Smooth((MathF.Abs(p.Y) - 0.68f) * 6f);  // além de uns 45 graus
            dig[i] = 260f * t.Rifting[i] * Smooth(At(cut, p) * 3f + 0.2f)
                + 160f * cold * Smooth((At(ice, p) - 0.38f) * 4f)
                + 140f * Smooth((At(hollow, p) - 0.5f) * 5f);
        });
        return dig;
    }

    // A de Generate, guardada até a geologia usar (calcular leva alguns segundos).
    private ((long, int, float, int) Key, Plates Value) _plates;

    /// O que Generate e o clima guardam para a etapa seguinte; cancelada ou com erro, ela não vem buscar.
    public void Release()
    {
        _plates = default;
        PlanetClimate.Forget();
    }

    public bool Cancelled { get; set; }           // ligado pela tela: Generate para na próxima etapa e devolve vazio
    public float Progress { get; private set; }  // 0..1 de Generate

    /// Os outros programas na frente: gerar um planeta ocupa todos os núcleos por minutos.
    public void LowPriority(bool on) => System.Diagnostics.Process.GetCurrentProcess().PriorityClass =
        on ? System.Diagnostics.ProcessPriorityClass.BelowNormal : System.Diagnostics.ProcessPriorityClass.Normal;

    /// landPercent: terra em % da área. relief: multiplica a altura das serras. width: 4096 no mundo de verdade.
    /// "height": float32, pronta para height_4096x2048.f32. "land" (cinza), "flow" e "water" (RGB): os pixels de
    /// Landmask.png, Waterflow.png e Waterbodies.png. "rivers": o rivers_indexed.rgbaf. E as conferências: "balance", "uphill", "hack" e "lakes".
    public Godot.Collections.Dictionary Generate(long seed, float landPercent, int plateCount, float relief, int width)
    {
        if (width < 64 || width % 2 != 0 || plateCount < 2 || plateCount > 60 || landPercent < 5 || landPercent > 90 || relief <= 0)
            throw new ArgumentException("parâmetros fora do intervalo do gerador");
        int w = width, h = width / 2;

        Progress = 0f;
        var t = Tectonics(seed, plateCount, relief, w);
        if (Cancelled) return new();
        Progress = 0.1f;
        var (crust, down, hills, detail) = (t.Crust, t.Down, t.Hills, t.Detail);
        var up = (float[])t.Up.Clone();  // ganha as cadeias antigas; t.Up fica como a geologia o recalcularia
        Vector3 Point(int i) => PointAt(i, w);

        // 2. Relevo: oceano, talude, plataforma e continente, pelo limiar de crosta que dá a área pedida (mais a plataforma).
        float share = Math.Min(landPercent / 100f + ShelfExtra, 0.95f);
        float edge = AreaQuantile(crust, w, h, 1f - share);
        var foot = Foothills(t.Up, w);
        var height = new float[w * h];
        Parallel.For(0, h, y =>
        {
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                Vector3 p = Point(i);
                float u = (crust[i] - edge) / 0.09f;
                float land = Smooth(u);
                up[i] += (t.Old[i] + MathF.Max(0.7f * foot[i] - 0.45f * up[i], 0f)) * Smooth(u - 0.3f);  // só terra adentro: a costa fica onde estava
                // O interior do continente fica mais alto que a costa.
                float ground = u < 0f ? Mathf.Lerp(-4200f, -180f, Smooth(u + 1f)) : -180f + 420f * land + 600f * Smooth((u - 1f) / 3f) * relief;
                float roll = At(hills, p), fine = At(detail, p);
                // No continente, colinas e planaltos; no fundo do mar, ondulação menor.
                ground += u < 0f ? 450f * roll : (120f * roll + 2600f * MathF.Max(roll, 0f) * MathF.Max(roll, 0f) * relief) * land + 80f * roll;
                float m = up[i] + down[i];
                height[i] = ground + m + fine * (70f + 0.16f * up[i]);
            }
        });

        Islands(height, t, seed, plateCount, edge, w);

        // 3. O nível do mar é a altura que deixa a porcentagem pedida de área acima dele.
        float sea = AreaQuantile(height, w, h, 1f - landPercent / 100f);
        Parallel.For(0, w * h, i =>
        {
            float v = height[i] - sea;
            if (v > 6000f) v = 6000f + 2900f * MathF.Tanh((v - 6000f) / 2900f);  // picos comprimidos em vez de cortados
            height[i] = Math.Max(v, -10900f);
        });

        if (Cancelled) return new();
        Progress = 0.15f;

        // 4. Rios e lagos.
        var climate = new PlanetClimate { Warm = Warm, Wet = Wet, Tilt = Tilt };
        var erosion = new PlanetErosion(height, w, climate.Runoff(height, w));
        erosion.Run(up, Basins(t, seed, w), (step, steps) =>
        {
            Progress = 0.2f + 0.7f * step / steps;
            return !Cancelled;
        });
        if (Cancelled) return new();
        for (int i = 0; i < height.Length; i++)  // o soerguimento da erosão pode passar do teto; a curva mantém a ordem (e os rios)
            if (height[i] > 8000f) height[i] = 8000f + 900f * MathF.Tanh((height[i] - 8000f) / 900f);

        // Os rios desenhados levam a chuva do relevo pronto, a mesma dos mapas de clima.
        erosion.Redrain(climate.Runoff(height, w, true));

        var bytes = new byte[height.Length * sizeof(float)];
        Buffer.BlockCopy(height, 0, bytes, 0, bytes.Length);
        var (land8, flow, water, scale) = WaterMaps(erosion);
        var (balance, uphill, hack) = erosion.Check();
        if (Cancelled) return new();
        Progress = 1f;
        _plates = ((seed, plateCount, relief, w), t with { Crust = null, Down = null, Rifting = null });  // sem o que a geologia não usa
        return new Godot.Collections.Dictionary
        {
            ["height"] = bytes, ["land"] = land8, ["flow"] = flow, ["water"] = water,
            ["rivers"] = PlanetRivers.Atlas(erosion, scale, w),
            ["balance"] = balance, ["uphill"] = uphill, ["hack"] = hack, ["lakes"] = erosion.Lakes.Count,
        };
    }

    // Viridis, e a distribuição do fluxo no mapa de Evron (fração da terra -> posição na escala): assim os limiares que o
    // programa já usa ("rio grande" a partir de 70%) valem igual no planeta novo.
    private static readonly float[,] Viridis =
    {
        { 68, 1, 84 }, { 71, 45, 123 }, { 59, 82, 139 }, { 44, 114, 142 }, { 33, 145, 140 },
        { 40, 174, 128 }, { 94, 201, 98 }, { 173, 220, 48 }, { 253, 231, 37 },
    };
    private static readonly float[] FlowShare = [0f, 0.25f, 0.5f, 0.75f, 0.9f, 0.95f, 0.963f, 0.98f, 0.99f, 0.997f, 0.999f, 1f];
    private static readonly float[] FlowValue = [0f, 0f, 0.365f, 0.451f, 0.569f, 0.667f, 0.702f, 0.78f, 0.871f, 0.965f, 1f, 1f];

    private static (byte[] Land, byte[] Flow, byte[] Water, float[] Share) WaterMaps(PlanetErosion e)
    {
        int n = e.Z.Length, count = 0;
        var areas = new double[n];
        for (int i = 0; i < n; i++)
            if (!e.Sea[i] && !e.Lake[i]) areas[count++] = e.Flow[i];
        Array.Sort(areas, 0, count);
        var limit = new double[FlowShare.Length];  // a captação em cada fração da terra
        for (int k = 0; k < limit.Length; k++) limit[k] = count > 0 ? areas[(int)(FlowShare[k] * (count - 1))] : 0;

        var land = new byte[n];
        var flow = new byte[n * 3];
        var water = new byte[n * 3];
        var scale = new float[n];  // a posição de cada ponto na escala do fluxo (0..1)
        Parallel.For(0, n, i =>
        {
            bool dry = !e.Sea[i] && !e.Lake[i];
            land[i] = dry ? (byte)80 : (byte)30;
            byte ground = e.Sea[i] ? (byte)30 : (byte)80;
            water[3 * i] = water[3 * i + 1] = water[3 * i + 2] = ground;
            if (e.Sea[i]) { flow[3 * i] = flow[3 * i + 1] = flow[3 * i + 2] = 30; return; }
            double a = e.Flow[i];
            int k = 1;
            while (k < limit.Length - 1 && a > limit[k]) k++;
            double span = limit[k] - limit[k - 1];
            float t = span > 0 ? (float)Math.Clamp((a - limit[k - 1]) / span, 0, 1) : 0f;
            scale[i] = Mathf.Lerp(FlowValue[k - 1], FlowValue[k], t);  // no lago também: o traçado dos rios o atravessa
            if (e.Lake[i]) { flow[3 * i] = flow[3 * i + 1] = flow[3 * i + 2] = 30; return; }
            float v = scale[i] * 8f;
            int s = Math.Min((int)v, 7);
            for (int c = 0; c < 3; c++) flow[3 * i + c] = (byte)MathF.Round(Mathf.Lerp(Viridis[s, c], Viridis[s + 1, c], v - s));
        });
        // Cada lago uma cor, como no mapa de Evron (e nunca um dos cinzas de mar e terra).
        var colored = new bool[n];
        var queue = new System.Collections.Generic.Queue<int>();
        int w = (int)Math.Sqrt(n * 2);
        for (int id = 0; id < e.Lakes.Count; id++)
        {
            uint mix = (uint)(id + 1) * 2654435761u;
            byte red = (byte)(40 + (mix >> 24) % 200), green = (byte)(red ^ 0x55), blue = (byte)(120 + (mix >> 8) % 135);
            queue.Enqueue(e.Lakes[id]);
            colored[e.Lakes[id]] = true;
            while (queue.Count > 0)
            {
                int i = queue.Dequeue(), x = i % w;
                (water[3 * i], water[3 * i + 1], water[3 * i + 2]) = (red, green, blue);
                for (int dy = -1; dy <= 1; dy++)
                    for (int dx = -1; dx <= 1; dx++)
                    {
                        int j = i - x + dy * w + (x + dx + w) % w;
                        if (j >= 0 && j < n && e.Lake[j] && !colored[j]) { colored[j] = true; queue.Enqueue(j); }
                    }
            }
        }
        return (land, flow, water, scale);
    }

    /// O valor abaixo do qual está a fração `q` da área do planeta (cada linha pesa o cosseno da latitude).
    private static float AreaQuantile(float[] values, int w, int h, float q)
    {
        float min = float.MaxValue, max = float.MinValue;
        foreach (float v in values) { min = MathF.Min(min, v); max = MathF.Max(max, v); }
        var bins = new double[1 << 16];
        double total = 0;
        float scale = (bins.Length - 1) / MathF.Max(max - min, 1e-6f);
        for (int y = 0; y < h; y++)
        {
            double weight = Math.Cos(Math.PI * (0.5 - (y + 0.5) / h));
            for (int x = 0; x < w; x++) bins[(int)((values[y * w + x] - min) * scale)] += weight;
            total += weight * w;
        }
        double acc = 0;
        int b = 0;
        while (b < bins.Length - 1 && acc + bins[b] < q * total) acc += bins[b++];
        return min + (b + 0.5f) / scale;
    }
}
