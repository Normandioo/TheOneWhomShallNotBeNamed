#nullable disable
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Runtime;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Godot;

namespace Evron;

/// O satélite de um planeta gerado: natural.png (8192x4096), rivers_8192x4096.rgh e rivers_width.png na pasta do mundo,
/// a partir dos mapas que o gerador gravou. São as contas de tools/build_natural.py e build_rivers.py (que continuam
/// sendo os do Evron), com o mesmo ruído e quase a mesma paleta (terra mais clara, neve em manchas, lagos e margens mais sóbrios), pixel a pixel em todos os núcleos. O que só existe no Evron
/// (Satelite.png, bacias endorreicas, o remendo de costa) não entra. A explicação das regras está nos scripts.
/// Roda numa thread própria; quem chama acompanha por Done e Ok.
[GlobalClass]
public partial class PlanetSatellite : RefCounted
{
    private const int SW = 4096, SH = 2048, W = 8192, H = 4096, Seed = 20261117;
    private const double RadiusKm = 6371.0;

    private Thread _thread;
    private readonly CancellationTokenSource _cancel = new();
    private ParallelOptions _cores;
    private string _dir;

    public bool Done => _thread == null || !_thread.IsAlive;
    public bool Ok { get; private set; }

    public void Start(string dir)
    {
        _dir = ProjectSettings.GlobalizePath(dir);  // o System.IO não entende user://
        // Sobram núcleos para o programa: o satélite é montado com o globo na tela.
        _cores = new ParallelOptions { CancellationToken = _cancel.Token, MaxDegreeOfParallelism = Math.Max(1, System.Environment.ProcessorCount - 2) };
        _thread = new Thread(() =>
        {
            try
            {
                Rivers();
                GC.Collect(GC.MaxGeneration, GCCollectionMode.Forced, false);
                Picture();
                Ok = true;
            }
            catch (Exception e)
            {
                if (!_cancel.IsCancellationRequested) GD.PushWarning("satélite: " + e.Message);
            }
            _maps.Clear();
            Release();
        }) { IsBackground = true, Priority = ThreadPriority.BelowNormal };
        _thread.Start();
    }

    /// Os mapas intermediários somam gigabytes: sem pedir, o .NET fica com eles muito depois de o satélite acabar.
    private static void Release()
    {
        GCSettings.LargeObjectHeapCompactionMode = GCLargeObjectHeapCompactionMode.CompactOnce;
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, true, true);
    }

    /// Para e espera largar os arquivos.
    public void Cancel()
    {
        _cancel.Cancel();
        _thread?.Join();
    }

    // --- leitura -------------------------------------------------------------------------------------------------------

    private readonly ConcurrentDictionary<string, byte[]> _maps = new();  // os já lidos, para Network e Build

    private void Preload(params string[] names) => Parallel.ForEach(names, _cores, name => Rgb(name));

    private bool _taking;  // em Build: cada mapa sai da lista ao ser usado, para o GC poder levá-lo

    private byte[] Rgb(string name) => _taking && _maps.TryRemove(name, out var map) ? map : _maps.GetOrAdd(name, Load);

    private byte[] Load(string name)
    {
        using var image = Image.LoadFromFile(Path.Combine(_dir, name));  // sem o using os 19 mapas ficam na memória do Godot até o GC
        if (image == null || image.GetWidth() != SW || image.GetHeight() != SH) throw new IOException("falta o mapa " + name);
        image.Convert(Image.Format.Rgb8);
        return image.GetData();
    }

    private float[] Heights()
    {
        var bytes = File.ReadAllBytes(Path.Combine(_dir, "height_4096x2048.f32"));
        var h = new float[SW * SH];
        MemoryMarshal.Cast<byte, float>(bytes).CopyTo(h);
        return h;
    }

    private static int Key(byte[] rgb, int i) => rgb[3 * i] << 16 | rgb[3 * i + 1] << 8 | rgb[3 * i + 2];
    private static int Key(int r, int g, int b) => r << 16 | g << 8 | b;

    /// Recolhe os temporários que já morreram. Sem isso o .NET os acumula em PC com memória de sobra e o pico passa de 6 GB.
    private static void Trim() => GC.Collect(GC.MaxGeneration, GCCollectionMode.Forced, true);

    private float[] Plane(Func<int, float> value)
    {
        Trim();
        var plane = new float[SW * SH];
        Parallel.For(0, SH, _cores, y =>
        {
            for (int i = y * SW; i < (y + 1) * SW; i++) plane[i] = value(i);
        });
        return plane;
    }

    private static readonly double[] Viridis =
    {
        0.267, 0.005, 0.329, 0.279, 0.175, 0.483, 0.230, 0.322, 0.546, 0.173, 0.449, 0.558, 0.128, 0.567, 0.551,
        0.158, 0.684, 0.502, 0.369, 0.789, 0.383, 0.678, 0.864, 0.190, 0.993, 0.906, 0.144,
    };
    private static readonly double[] Magma =
    {
        0.001, 0.000, 0.014, 0.113, 0.065, 0.277, 0.317, 0.072, 0.485, 0.513, 0.148, 0.508, 0.716, 0.215, 0.475,
        0.904, 0.320, 0.388, 0.987, 0.536, 0.382, 0.997, 0.770, 0.535, 0.987, 0.991, 0.750,
    };

    /// Posição 0..1 de cada cor numa escala de cores (9 pontos interpolados para 256), pela cor mais próxima.
    private float[] Ramp(string name, double[] stops)
    {
        var lut = new double[256 * 3];
        for (int i = 0; i < 256; i++)
        {
            double at = i / 255.0 * 8;
            int s = Math.Min((int)at, 7);
            for (int c = 0; c < 3; c++) lut[3 * i + c] = (stops[3 * s + c] + (stops[3 * s + 3 + c] - stops[3 * s + c]) * (at - s)) * 255;
        }
        var rgb = Rgb(name);
        var t = new float[SW * SH];
        Parallel.For(0, SH, _cores, () => new Dictionary<int, float>(), (y, _, seen) =>
        {
            for (int i = y * SW; i < (y + 1) * SW; i++)
            {
                int key = Key(rgb, i);
                if (!seen.TryGetValue(key, out float v))
                {
                    int best = 0;
                    float near = float.MaxValue;
                    for (int k = 0; k < 256; k++)
                    {
                        float r = (key >> 16) - (float)lut[3 * k], g = ((key >> 8) & 255) - (float)lut[3 * k + 1], b = (key & 255) - (float)lut[3 * k + 2];
                        float d = r * r + g * g + b * b;
                        if (d < near) { near = d; best = k; }
                    }
                    seen[key] = v = (float)(best / 255.0);
                }
                t[i] = v;
            }
            return seen;
        }, _ => { });
        return t;
    }

    // --- filtros (longitude dá a volta, latitude não) -----------------------------------------------------------------

    /// Média móvel 2x (quase gaussiana) de raio r.
    private float[] _across;  // o rascunho do Blur, o mesmo em todas as chamadas (uma de cada vez)

    private float[] Blur(float[] source, int r)
    {
        Trim();
        var across = _across ??= new float[SW * SH];
        var down = new float[SW * SH];
        var from = source;
        for (int pass = 0; pass < 2; pass++)
        {
            var input = from;
            Parallel.For(0, SH, _cores, y =>
            {
                for (int x = 0; x < SW; x++)
                {
                    float sum = 0f;
                    for (int k = -r; k <= r; k++) sum += input[y * SW + ((x - k + SW) % SW)];
                    across[y * SW + x] = sum / (2 * r + 1);
                }
            });
            Parallel.For(0, SH, _cores, y =>
            {
                for (int x = 0; x < SW; x++)
                {
                    float sum = 0f;
                    for (int k = -r; k <= r; k++) sum += across[Math.Clamp(y + k, 0, SH - 1) * SW + x];
                    down[y * SW + x] = sum / (2 * r + 1);
                }
            });
            from = down;
        }
        return down;
    }

    /// Estende `a` (válido só onde há terra) para o mar, por pirâmide de médias ponderadas (push-pull).
    private static float[] Fill(float[] a, float[] land)
    {
        var levels = new List<(float[] Sum, float[] Weight, int W, int H)>();
        var sum = new float[a.Length];
        for (int i = 0; i < a.Length; i++) sum[i] = a[i] * land[i];
        var weight = land;
        int w = SW, h = SH;
        while (Math.Min(w, h) > 4)
        {
            levels.Add((sum, weight, w, h));
            int hw = w / 2, hh = h / 2;
            var s = new float[hw * hh];
            var k = new float[hw * hh];
            for (int y = 0; y < hh; y++)
                for (int x = 0; x < hw; x++)
                {
                    int i = 2 * y * w + 2 * x, j = y * hw + x;
                    s[j] = (sum[i] + sum[i + w] + sum[i + 1] + sum[i + w + 1]) / 4;
                    k[j] = (weight[i] + weight[i + w] + weight[i + 1] + weight[i + w + 1]) / 4;
                }
            (sum, weight, w, h) = (s, k, hw, hh);
        }
        var result = new float[w * h];
        for (int i = 0; i < result.Length; i++) result[i] = sum[i] / MathF.Max(weight[i], 1e-6f);
        for (int level = levels.Count - 1; level >= 0; level--)
        {
            var (s, k, lw, lh) = levels[level];
            var finer = new float[lw * lh];
            for (int y = 0; y < lh; y++)
                for (int x = 0; x < lw; x++)
                {
                    int i = y * lw + x;
                    float t = MathF.Min(k[i] * 4, 1), here = k[i] > 0 ? s[i] / MathF.Max(k[i], 1e-6f) : 0f;
                    finer[i] = here * t + result[(y / 2) * w + x / 2] * (1 - t);
                }
            (result, w, h) = (finer, lw, lh);
        }
        return result;
    }

    // --- ruído na esfera ----------------------------------------------------------------------------------------------

    private static float Hash(uint x, uint y, uint z, uint seed)
    {
        uint h = (x * 0x8DA6B343u) ^ (y * 0xD8163841u) ^ (z * 0xCB1AB31Fu) ^ seed;
        h ^= h >> 15;
        h *= 0x2C1B3C6Du;
        h ^= h >> 12;
        h *= 0x297A2D39u;
        h ^= h >> 15;
        return h * (float)(1 / 4294967295.0);
    }

    private static float ValueNoise(float px, float py, float pz, int seed)
    {
        float ix = MathF.Floor(px), iy = MathF.Floor(py), iz = MathF.Floor(pz);
        float fx = px - ix, fy = py - iy, fz = pz - iz;
        uint x = (uint)(long)ix, y = (uint)(long)iy, z = (uint)(long)iz, s = (uint)seed;
        float ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy), uz = fz * fz * (3 - 2 * fz);
        float vx = 1 - ux, vy = 1 - uy, vz = 1 - uz;
        float o = vx * vy * vz * Hash(x, y, z, s);
        o += vx * vy * uz * Hash(x, y, z + 1, s);
        o += vx * uy * vz * Hash(x, y + 1, z, s);
        o += vx * uy * uz * Hash(x, y + 1, z + 1, s);
        o += ux * vy * vz * Hash(x + 1, y, z, s);
        o += ux * vy * uz * Hash(x + 1, y, z + 1, s);
        o += ux * uy * vz * Hash(x + 1, y + 1, z, s);
        o += ux * uy * uz * Hash(x + 1, y + 1, z + 1, s);
        return o * 2 - 1;
    }

    private static float Fbm(float x, float y, float z, float freq, int octaves, int seed)
    {
        float total = 0f, amp = 1f, norm = 0f;
        for (int o = 0; o < octaves; o++)
        {
            float f = freq * (1 << o);
            total += amp * ValueNoise(x * f, y * f, z * f, seed + 101 * o);
            norm += amp;
            amp *= 0.5f;
        }
        return total / norm;
    }

    /// Seno e cosseno das latitudes das linhas e das longitudes das colunas de um mapa w x h (convenção de EvronGeo).
    private static (float[] SinLat, float[] CosLat, float[] SinLon, float[] CosLon) Directions(int w, int h)
    {
        var d = (new float[h], new float[h], new float[w], new float[w]);
        for (int y = 0; y < h; y++)
        {
            float lat = (float)((90 - (y + 0.5) * 180 / h) * Math.PI / 180);
            (d.Item1[y], d.Item2[y]) = (MathF.Sin(lat), MathF.Cos(lat));
        }
        for (int x = 0; x < w; x++)
        {
            float lon = (float)(((x + 0.5) * 360 / w - 180) * Math.PI / 180);
            (d.Item3[x], d.Item4[x]) = (MathF.Sin(lon), MathF.Cos(lon));
        }
        return d;
    }

    private float[] NoiseGrid(float freq, int octaves, int seed)
    {
        var (sinLat, cosLat, sinLon, cosLon) = Directions(SW, SH);
        return Plane(i =>
        {
            int x = i % SW, y = i / SW;
            return Fbm(cosLat[y] * sinLon[x], sinLat[y], cosLat[y] * cosLon[x], freq, octaves, seed);
        });
    }

    // --- campos na grade do gerador -----------------------------------------------------------------------------------

    /// Gelo marinho: graus abaixo do limiar (> 0 = gelo) e o efeito das costas (°C a somar).
    private (float[] Cold, float[] Coast) SeaIce(bool[] land, float[] warmest)
    {
        var threshold = new float[SH];
        foreach (bool north in new[] { true, false })
        {
            var sea = new List<float>();
            for (int i = north ? 0 : SW * SH / 2; i < (north ? SW * SH / 2 : SW * SH); i++)
                if (!land[i]) sea.Add(warmest[i]);
            if (sea.Count == 0) continue;
            var sorted = sea.ToArray();
            Array.Sort(sorted);
            int frozen = 0;
            foreach (float t in sorted) if (t < -1.8f) frozen++;
            double at = Math.Clamp((double)frozen / sorted.Length, 1e-6, 1.0) * (sorted.Length - 1);
            int lo = (int)at, hi = Math.Min(lo + 1, sorted.Length - 1);
            float value = (float)(sorted[lo] + (sorted[hi] - sorted[lo]) * (at - lo));
            for (int y = north ? 0 : SH / 2; y < (north ? SH / 2 : SH); y++) threshold[y] = value;
        }
        var cold = Plane(i => threshold[i / SW] - warmest[i]);
        var coast = new float[SW * SH];
        Parallel.For(0, SH, _cores, y =>
        {
            double lat = 90 - (y + 0.5) * 180 / SH;
            double km = 2 * Math.PI * RadiusKm / SW * Math.Max(Math.Cos(lat * Math.PI / 180), 0.02);
            float subpolar = (float)Math.Clamp((Math.Abs(lat) - 45) / 15, 0, 1);
            var west = new int[SW];  // pixels até a terra a oeste (e a leste): a longitude dá a volta
            var east = new int[SW];
            for (int last = -1000000, k = 0; k < 2 * SW; k++)
            {
                if (land[y * SW + k % SW]) last = k;
                if (k >= SW) west[k - SW] = k - last;
            }
            for (int last = -1000000, k = 0; k < 2 * SW; k++)
            {
                if (land[y * SW + SW - 1 - k % SW]) last = k;
                if (k >= SW) east[SW - 1 - (k - SW)] = k - last;
            }
            for (int x = 0; x < SW; x++)
            {
                if (land[y * SW + x]) continue;
                double w = west[x] * km, e = east[x] * km;
                double pull = 6.0 * (Math.Exp(-w / 800) - Math.Exp(-e / 800)) + 2.0 * Math.Exp(-Math.Min(w, e) / 150);
                coast[y * SW + x] = (float)pull * subpolar;
            }
        });
        return (cold, Blur(coast, 3));
    }

    private static readonly int[] Groups =  // cor em "BiomasGleba.png" -> grupo (a ordem de tools/build_natural.py)
    {
        Key(68, 120, 33), 0, Key(212, 170, 0), 1, Key(113, 200, 55), 2, Key(0, 85, 0), 3, Key(44, 160, 90), 3,
        Key(200, 113, 55), 4, Key(198, 175, 233), 5, Key(135, 222, 205), 6, Key(255, 246, 213), 7, Key(255, 221, 85), 8,
        Key(205, 222, 135), 9, Key(236, 236, 236), 10,
    };
    private const int GroupCount = 11, Trees = 6;

    private static readonly int[] Rocks =  // cor em "Bedrock.png", cor real da rocha
    {
        200,190,15, 240,224,192, 190,155,165, 175,155,135, 180,124,135, 150,130,120, 166,131,17, 240,208,192,
        163,78,30, 128,96,64, 160,40,46, 160,128,64, 239,228,176, 160,160,145, 195,220,195, 230,230,210,
        82,242,77, 220,210,230, 34,177,76, 230,210,210, 30,147,56, 210,210,215, 255,235,235, 200,200,200,
        190,100,220, 150,140,125, 170,80,200, 150,140,145, 150,60,180, 150,150,180, 130,40,160, 70,60,80,
        110,20,140, 100,220,110, 15,21,239, 135,140,200, 13,20,211, 124,130,150, 11,19,190, 40,40,50,
        10,18,165, 30,30,40, 6,15,140, 200,200,170, 200,200,250, 240,230,200, 250,200,200, 230,220,200,
        40,145,145, 180,210,170, 20,223,200, 160,190,155, 56,56,56, 100,110,100, 85,85,85, 140,140,165,
        100,100,100, 180,180,200, 120,120,120, 96,112,96, 143,143,143, 76,92,76, 0,50,100, 76,72,120,
        0,50,50, 206,142,120, 0,100,0, 75,150,100, 0,50,0, 140,200,125, 0,75,0, 70,140,90, 0,25,0, 70,80,110,
    };

    private sealed class Fields
    {
        public float[] Shrub, Grass, Tree, Sand, Silt, Clay, Depth, Rich, RockR, RockG, RockB, Slope, Orogeny, Volcano, Lip,
            Playa, LandIce, Valley, Riparian, TMean, TMax, Rain, RainMin, Humidity, NLow, NMid, NMid2, NXLow, IceCold, IceCoast,
            WarpX, WarpY, CoastX, CoastY, Land, Lake, Saline, River;
        public float[][] Biomes;
    }

    private Fields Build()
    {
        var f = new Fields();
        Preload("Landmask.png", "Waterbodies.png", "BiomasGleba.png", "Clima.png", "Temperatura Janeiro.png", "Temperatura Julho.png",
            "Average Rainfall.png", "January Rainfall.png", "July Rainfall.png", "Umidade Média.png", "Vegetação.png", "Soil Texture.png",
            "Soil Depth.png", "Soil Richness.png", "Bedrock.png", "Orogeny Strenght.png", "Vulcanismo.png", "Provincias geologicas.png",
            "Waterflow.png");
        _taking = true;
        var mask = Rgb("Landmask.png");
        var land = new bool[SW * SH];
        for (int i = 0; i < land.Length; i++) land[i] = mask[3 * i] == 80;
        var ground = Plane(i => land[i] ? 1f : 0f);
        var water = Rgb("Waterbodies.png");
        var lake = new bool[SW * SH];
        for (int i = 0; i < lake.Length; i++) lake[i] = Key(water, i) != Key(30, 30, 30) && Key(water, i) != Key(80, 80, 80);
        var biome = Rgb("BiomasGleba.png");
        var koppen = Rgb("Clima.png");

        float[] Degrees(string name)
        {
            var t = Ramp(name, Magma);
            return Plane(i => -20 + 60 * t[i]);
        }
        float[] Millimetres(string name)
        {
            var t = Ramp(name, Viridis);
            return Plane(i => 20 + 298 * t[i]);
        }
        var jan = Degrees("Temperatura Janeiro.png");
        var jul = Degrees("Temperatura Julho.png");
        f.Rain = Millimetres("Average Rainfall.png");
        var rainJan = Millimetres("January Rainfall.png");
        var rainJul = Millimetres("July Rainfall.png");
        f.RainMin = Plane(i => MathF.Min(rainJan[i], rainJul[i]));
        f.Humidity = Ramp("Umidade Média.png", Viridis);
        f.TMean = Plane(i => (jan[i] + jul[i]) / 2);
        f.TMax = Plane(i => MathF.Max(jan[i], jul[i]));
        jan = jul = rainJan = rainJul = null;

        // Vegetação: R arbustos, G gramíneas, B árvores; o resto é chão nu.
        var veg = Rgb("Vegetação.png");
        var shrub = Blur(Plane(i => veg[3 * i] / 255f), 1);
        var grass = Blur(Plane(i => veg[3 * i + 1] / 255f), 1);
        var tree = Blur(Plane(i => veg[3 * i + 2] / 255f), 1);
        var fit = Plane(i => MathF.Min(1f, 1f / MathF.Max(shrub[i] + grass[i] + tree[i], 1e-6f)));
        f.Shrub = Plane(i => shrub[i] * fit[i]);
        f.Grass = Plane(i => grass[i] * fit[i]);
        f.Tree = Plane(i => tree[i] * fit[i]);
        shrub = grass = tree = fit = null;

        var group = new Dictionary<int, int>();
        for (int k = 0; k < Groups.Length; k += 2) group[Groups[k]] = Groups[k + 1];
        var kind = new int[SW * SH];
        for (int i = 0; i < kind.Length; i++) kind[i] = group.TryGetValue(Key(biome, i), out int g) ? g : -1;
        f.Biomes = new float[GroupCount][];
        for (int n = 0; n < GroupCount; n++) f.Biomes[n] = Blur(Plane(i => kind[i] == n ? 1f : 0f), 3);
        kind = null;

        var texture = Rgb("Soil Texture.png");
        float[] Grain(int c) => Blur(Plane(i => texture[3 * i + c] / MathF.Max(texture[3 * i] + texture[3 * i + 1] + texture[3 * i + 2], 1)), 2);
        (f.Sand, f.Silt, f.Clay) = (Grain(0), Grain(1), Grain(2));
        f.Depth = Blur(Ramp("Soil Depth.png", Viridis), 2);
        f.Rich = Blur(Ramp("Soil Richness.png", Viridis), 2);

        // Rocha: a cor dessaturada, com o brilho na faixa de rocha exposta vista do alto.
        var bed = Rgb("Bedrock.png");
        var table = new Dictionary<int, (float, float, float)>();
        for (int k = 0; k < Rocks.Length; k += 6)
            table[Key(Rocks[k], Rocks[k + 1], Rocks[k + 2])] = (Rocks[k + 3], Rocks[k + 4], Rocks[k + 5]);
        var rocks = new[] { new float[SW * SH], new float[SW * SH], new float[SW * SH] };
        Parallel.For(0, SW * SH, _cores, i =>
        {
            var (r, g, b) = table.TryGetValue(Key(bed, i), out var real) ? real : (128f, 124f, 118f);
            r /= 255f; g /= 255f; b /= 255f;
            float lum = r * 0.30f + g * 0.59f + b * 0.11f, gain = (0.16f + 0.46f * lum) / MathF.Max(lum, 1e-3f);
            rocks[0][i] = (lum + 0.35f * (r - lum)) * gain;
            rocks[1][i] = (lum + 0.35f * (g - lum)) * gain;
            rocks[2][i] = (lum + 0.35f * (b - lum)) * gain;
        });
        (f.RockR, f.RockG, f.RockB) = (Blur(rocks[0], 2), Blur(rocks[1], 2), Blur(rocks[2], 2));
        Array.Clear(rocks);

        // Declividade: o mar conta como 0 m, senão o degrau da costa vira "encosta".
        var z = Heights();
        for (int i = 0; i < z.Length; i++) z[i] = MathF.Max(z[i], 0f);
        double dy = RadiusKm * 1e3 * Math.PI / SH;
        f.Slope = Plane(i =>
        {
            int x = i % SW, y = i / SW;
            double dx = Math.Max(Math.Cos((90 - (y + 0.5) * 180 / SH) * Math.PI / 180), 0.05) * dy * 2;
            double gx = (z[y * SW + (x + 1) % SW] - z[y * SW + (x + SW - 1) % SW]) / (2 * dx);
            double gy = (z[Math.Min(y + 1, SH - 1) * SW + x] - z[Math.Max(y - 1, 0) * SW + x]) / (2 * dy);
            return (float)(Math.Atan(Math.Sqrt(gx * gx + gy * gy)) * 180 / Math.PI);
        });
        f.Orogeny = Ramp("Orogeny Strenght.png", Viridis);

        var volcanoes = Rgb("Vulcanismo.png");
        var erupting = Blur(Plane(i => Key(volcanoes, i) is int k && (k == Key(0, 250, 50) || k == Key(255, 255, 255)
            || k == Key(250, 0, 0) || k == Key(250, 150, 0)) ? 1f : 0f), 2);
        f.Volcano = Plane(i => erupting[i] * 3);
        erupting = null;
        var provinces = Rgb("Provincias geologicas.png");
        f.Lip = Blur(Plane(i => Key(provinces, i) == Key(153, 102, 153) ? 1f : 0f), 2);
        // Sem bacias fechadas a halita é só rocha enterrada: clareia o chão, não vira salina branca.
        f.Playa = Plane(i => Key(bed, i) == Key(255, 235, 235) ? 0.2f : 0f);
        f.LandIce = Blur(Plane(i => Key(koppen, i) == Key(104, 104, 104) || Key(biome, i) == Key(236, 236, 236) ? 1f : 0f), 2);  // sem o serrilhado da grade de 10 km

        var flow = Ramp("Waterflow.png", Viridis);
        for (int i = 0; i < flow.Length; i++) flow[i] *= ground[i];
        var river = Plane(i => (float)Math.Pow(Math.Clamp((flow[i] - 0.68f) / 0.20f, 0f, 1f), 1.5));
        f.Valley = Plane(i => Math.Clamp((flow[i] - 0.35f) / 0.35f, 0f, 1f));
        var bank = Blur(river, 1);
        f.Riparian = Plane(i => Math.Clamp(bank[i] * 3, 0f, 1f));

        var arid = Plane(i => Math.Clamp((35 - f.Rain[i]) / 15, 0f, 1f));
        var dry = Blur(arid, 3);
        f.Saline = Blur(Plane(i => lake[i] && dry[i] > 0.5f ? 1f : 0f), 1);

        f.NLow = NoiseGrid(28, 4, Seed + 1);
        f.NMid = NoiseGrid(160, 3, Seed + 2);
        f.NMid2 = NoiseGrid(160, 3, Seed + 3);
        f.NXLow = NoiseGrid(5, 3, Seed + 7);
        (f.IceCold, f.IceCoast) = SeaIce(land, f.TMax);
        (f.WarpX, f.WarpY) = (NoiseGrid(200, 2, Seed + 4), NoiseGrid(200, 2, Seed + 5));
        (f.CoastX, f.CoastY) = (NoiseGrid(55, 4, Seed + 12), NoiseGrid(55, 4, Seed + 13));

        f.Land = Blur(ground, 2);
        f.Lake = Blur(Plane(i => lake[i] ? 1f : 0f), 1);
        f.River = Blur(river, 1);

        // Os dados da terra entram no mar: a amostragem na costa não traz valores do mar.
        z = null;
        arid = dry = bank = null;
        _across = null;
        Trim();
        var onLand = new[] { f.Shrub, f.Grass, f.Tree, f.Sand, f.Silt, f.Clay, f.Depth, f.Rich, f.RockR, f.RockG, f.RockB,
            f.Slope, f.Orogeny, f.Volcano, f.Lip, f.Playa, f.LandIce, f.Valley, f.Riparian };
        var few = new ParallelOptions { CancellationToken = _cancel.Token, MaxDegreeOfParallelism = Math.Min(4, _cores.MaxDegreeOfParallelism) };
        Parallel.For(0, onLand.Length + GroupCount, few, k =>
        {
            var plane = k < onLand.Length ? onLand[k] : f.Biomes[k - onLand.Length];
            Fill(plane, ground).CopyTo(plane, 0);
            Trim();
        });
        return f;
    }

    // --- a imagem -----------------------------------------------------------------------------------------------------

    /// Os quatro vizinhos e o peso de uma leitura bilinear na grade do gerador.
    private readonly struct At
    {
        private readonly int _a, _b, _c, _d;
        private readonly float _x, _y;

        public At(float sx, float sy)
        {
            int x = (int)MathF.Floor(sx), y = (int)MathF.Floor(sy);
            _x = sx - x;
            _y = sy - y;
            int x0 = ((x % SW) + SW) % SW, x1 = (x0 + 1) % SW, y0 = Math.Clamp(y, 0, SH - 1) * SW, y1 = Math.Clamp(y + 1, 0, SH - 1) * SW;
            (_a, _b, _c, _d) = (y0 + x0, y0 + x1, y1 + x0, y1 + x1);
        }

        public float this[float[] p] => (p[_a] * (1 - _x) + p[_b] * _x) * (1 - _y) + (p[_c] * (1 - _x) + p[_d] * _x) * _y;
    }

    private static float Smooth(float e0, float e1, float x)
    {
        float t = Math.Clamp((x - e0) / (e1 - e0), 0f, 1f);
        return t * t * (3 - 2 * t);
    }

    private static float Unit(float v) => Math.Clamp(v, 0f, 1f);

    private readonly record struct Tone(float R, float G, float B)
    {
        public static Tone operator *(Tone a, float k) => new(a.R * k, a.G * k, a.B * k);
        public static Tone operator +(Tone a, Tone b) => new(a.R + b.R, a.G + b.G, a.B + b.B);
        public Tone To(Tone b, float t) => new(R + (b.R - R) * t, G + (b.G - G) * t, B + (b.B - B) * t);
        public float Grey => (R + G + B) / 3;
    }

    private static readonly Tone[] TreeTones =
    {
        new(0.07f, 0.20f, 0.06f), new(0.19f, 0.27f, 0.09f), new(0.14f, 0.27f, 0.09f), new(0.07f, 0.14f, 0.08f),
        new(0.24f, 0.28f, 0.14f), new(0.15f, 0.23f, 0.11f),
    };
    private static readonly Tone DryCanopy = new(0.30f, 0.31f, 0.15f), ShrubWet = new(0.26f, 0.32f, 0.16f),
        ShrubDry = new(0.46f, 0.41f, 0.28f), GrassWet = new(0.29f, 0.37f, 0.18f), GrassDry = new(0.64f, 0.56f, 0.39f),
        GrassTundra = new(0.43f, 0.42f, 0.31f), Sandy = new(0.86f, 0.75f, 0.55f), Silty = new(0.67f, 0.59f, 0.47f),
        Clayey = new(0.58f, 0.40f, 0.28f), Lava = new(0.12f, 0.11f, 0.11f), Salt = new(0.90f, 0.88f, 0.83f),
        Snow = new(0.93f, 0.95f, 0.98f), PackIce = new(0.86f, 0.89f, 0.93f), Riverside = new(0.23f, 0.29f, 0.15f),
        LakeFresh = new(0.07f, 0.15f, 0.20f), LakeSalt = new(0.19f, 0.31f, 0.33f), Young = new(0.10f, 0.18f, 0.26f);

    private void Picture()
    {
        var f = Build();
        _maps.Clear();  // os mapas lidos já viraram os campos
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Forced, false);  // os temporários dos campos, sem parar a tela
        var (sinLat, cosLat, sinLon, cosLon) = Directions(W, H);
        var pixels = new byte[W * H * 4];
        Parallel.For(0, H, _cores, y =>
        {
            float sy = (float)((y + 0.5) * SH / H - 0.5);
            Span<float> biome = stackalloc float[GroupCount];
            for (int x = 0; x < W; x++)
            {
                float sx = (float)((x + 0.5) * SW / W - 0.5);
                var here = new At(sx, sy);
                var at = new At(sx + here[f.WarpX] * 2.0f, sy + here[f.WarpY] * 2.0f);
                float landA = new At(sx + here[f.CoastX] * 1.1f, sy + here[f.CoastY] * 1.1f)[f.Land];
                float fine = Fbm(cosLat[y] * sinLon[x], sinLat[y], cosLat[y] * cosLon[x], 650, 2, Seed + 6);
                float mid = at[f.NMid], mid2 = at[f.NMid2], low = at[f.NLow];

                float total = 0f;
                for (int k = 0; k < GroupCount; k++) total += biome[k] = Smooth(0f, 1f, at[f.Biomes[k]] + 0.20f * mid + 0.08f * fine);
                for (int k = 0; k < GroupCount; k++) biome[k] /= MathF.Max(total, 1e-6f);

                static float Patchy(float v, float n) => Unit(v + n * v * (1 - v) * 2.2f);
                float trees = Patchy(at[f.Tree], 0.20f * mid + 0.30f * fine);
                float grass = Patchy(at[f.Grass], 0.20f * mid2 + 0.25f * fine);
                float shrub = Patchy(at[f.Shrub], 0.20f * mid2 - 0.25f * fine);

                float rain = at[f.Rain], mean = at[f.TMean], warmest = at[f.TMax];
                float wet = Unit(0.8f * Unit((rain - 30) / 90) + 0.2f * at[f.Humidity]);
                // Onde chove, a falha na mata é mata baixa, não chão nu: a terra só aparece onde a encosta ou o solo raso pedem (abaixo).
                // "Chove" é em relação ao calor: o limite de aridez de Köppen, 20 T + 140 mm por ano.
                float moist = Smooth(0.8f, 2f, rain * 12 / MathF.Max(20 * mean + 140, 60));
                float gap = MathF.Max(1 - trees - grass - shrub, 0f) * moist * Unit((warmest - 6) / 8);
                trees += 0.7f * gap;
                shrub += 0.3f * gap;

                float thin = 1 - at[f.Depth];
                float expo = Unit((at[f.Slope] - 0.8f) / 3.0f) * 0.85f + thin * thin * 0.35f + at[f.Orogeny] * 0.15f;
                expo = Math.Clamp(expo + (0.18f * mid + 0.10f * fine) * Unit(expo * 3), 0f, 0.95f);
                float keep = 1 - 0.75f * expo;
                trees *= keep; grass *= keep; shrub *= keep;
                float fit = MathF.Min(1f, 1f / MathF.Max(trees + grass + shrub, 1e-6f));
                trees *= fit; grass *= fit; shrub *= fit;
                float bare = 1 - trees - grass - shrub;

                float drySeason = Unit((40 - at[f.RainMin]) / 30);
                float hot = Unit((mean - 12) / 12), cold = Unit((4 - mean) / 10), arid = Unit((40 - rain) / 25);

                Tone canopy = default;
                float woods = 0f;
                for (int k = 0; k < Trees; k++) { canopy += TreeTones[k] * biome[k]; woods += biome[k]; }
                canopy += TreeTones[2] * (1 - woods);
                float deciduous = (biome[1] + 0.6f * biome[8] + 0.4f * biome[4]) * drySeason;
                canopy = canopy.To(DryCanopy, Math.Clamp(deciduous, 0f, 0.35f));
                var meadow = GrassDry.To(GrassWet, wet * (1 - 0.3f * drySeason)).To(GrassTundra, Unit(biome[6] + cold));
                var bush = ShrubDry.To(ShrubWet, wet);

                var soil = Sandy * at[f.Sand] + Silty * at[f.Silt] + Clayey * at[f.Clay];
                float iron = arid * hot * Unit(0.45f + 0.6f * low + 0.2f * mid);
                soil = new Tone(soil.R * (1 + iron * 0.08f), soil.G * (1 + iron * -0.10f), soil.B * (1 + iron * -0.22f));
                soil *= 1 - 0.40f * at[f.Rich] * wet;
                float grey = soil.Grey;
                soil = soil.To(new Tone(grey, grey, grey), 0.45f * cold);
                var rock = new Tone(at[f.RockR], at[f.RockG], at[f.RockB]).To(soil, 0.25f).To(Lava, Unit(at[f.Lip]) * 0.35f);
                var rgb = canopy * trees + bush * shrub + meadow * grass + soil.To(rock, expo) * bare;
                grey = rgb.Grey;
                var g3 = new Tone(grey, grey, grey);
                rgb = g3.To(rgb, 1.05f) * 0.80f;  // menos saturada e mais clara que a do Evron (LAND_SATURATE, LAND_DARKEN): de longe a terra virava lama
                rgb = rgb.To(Lava, Unit(at[f.Volcano]) * (0.35f + 0.25f * mid));
                rgb = rgb.To(Salt, Unit(at[f.Playa] * (0.75f + 0.35f * mid + 0.2f * fine)));
                rgb *= 1 - 0.04f * at[f.Valley];
                rgb = rgb.To(Riverside, Unit(at[f.Riparian] * (1 - wet) * (0.42f + 0.30f * mid + 0.15f * fine)));
                rgb *= 1 + 0.05f * fine + 0.035f * mid + 0.03f * low;

                // A neve começa em manchas, nos lados menos íngremes, e só depois cobre tudo.
                float perm = Smooth(0f, 1f, Unit((1.5f - warmest) / 7 + 0.38f * mid + 0.24f * fine - 0.35f * expo));
                float snow = Unit(MathF.Max(Smooth(0.25f, 0.75f, at[f.LandIce] + 0.30f * mid + 0.22f * fine), perm));
                rgb = rgb.To(Snow * (1 - 0.04f * fine), snow);

                // Gelo marinho em placas: borda nova e fina (cinza-azulada), dentro velho e grosso.
                float score = at[f.IceCold] + 14.0f * at[f.NXLow] + at[f.IceCoast] + 1.4f * mid + 0.6f * fine;
                float seaIce = Smooth(-0.5f, 0.5f, score) * (1 - landA);
                float leads = 1 - 0.18f * Unit(-fine * 2);
                float young = 1 - Smooth(0.0f, 4.0f, score);
                rgb = rgb.To(PackIce * leads * (1 - 0.22f * young) + Young * (0.22f * young), seaIce);

                // Água interior: o RGB guarda a cor da água.
                float lake = here[f.Lake], saline = Unit(here[f.Saline] * 1.5f);
                float lakeIce = lake * Smooth(-1, 1, -warmest);
                rgb *= 1 - 0.12f * Unit(here[f.River] * 2) * (1 - snow);
                rgb = rgb.To(LakeFresh.To(LakeSalt, saline), Smooth(0.3f, 0.7f, lake) * (1 - lakeIce));

                float alpha = Unit(landA * (1 - lake) + lakeIce + seaIce);
                int o = (y * W + x) * 4;
                pixels[o] = (byte)MathF.Round(Unit(rgb.R) * 255);
                pixels[o + 1] = (byte)MathF.Round(Unit(rgb.G) * 255);
                pixels[o + 2] = (byte)MathF.Round(Unit(rgb.B) * 255);
                pixels[o + 3] = (byte)MathF.Round(alpha * 255);
            }
        });
        Write("natural.png", path => SavePng(path, pixels, W, H, 4));
    }

    // Grava ao lado e renomeia: o programa pode olhar a pasta enquanto isto roda.
    private void Write(string name, Action<string> save)
    {
        _cancel.Token.ThrowIfCancellationRequested();
        string path = Path.Combine(_dir, name);
        save(path + ".tmp");
        File.Move(path + ".tmp", path, true);
    }

    /// Para o planet_writer (o GDScript não recebe a exceção do C#): false = não gravou.
    public bool TrySavePng(string path, byte[] pixels, int w, int h, int channels)
    {
        try
        {
            SavePng(ProjectSettings.GlobalizePath(path), pixels, w, h, channels);
            return true;
        }
        catch (IOException e) { GD.PushWarning(e.Message); }
        catch (UnauthorizedAccessException e) { GD.PushWarning(e.Message); }
        return false;
    }

    /// PNG de 8 bits (1 canal = cinza, 3 = RGB, 4 = RGBA) com a compressão mais leve: o SavePng do Godot leva uns 14 s numa imagem de 8K.
    private static void SavePng(string path, byte[] pixels, int w, int h, int channels)
    {
        using var packed = new MemoryStream();
        using (var zip = new ZLibStream(packed, CompressionLevel.Fastest, true))
        {
            int stride = w * channels;
            var row = new byte[stride + 1];
            row[0] = 2;  // filtro "Up": a diferença para a linha de cima comprime bem
            for (int y = 0; y < h; y++)
            {
                for (int i = 0; i < stride; i++) row[i + 1] = (byte)(pixels[y * stride + i] - (y > 0 ? pixels[(y - 1) * stride + i] : 0));
                zip.Write(row);
            }
        }
        var table = new uint[256];
        for (uint n = 0; n < 256; n++)
        {
            uint c = n;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[n] = c;
        }
        using var file = new BinaryWriter(File.Create(path));
        void Big(uint v) => file.Write(System.Buffers.Binary.BinaryPrimitives.ReverseEndianness(v));
        void Chunk(string type, ReadOnlySpan<byte> data)
        {
            Big((uint)data.Length);
            uint crc = 0xFFFFFFFFu;
            foreach (char ch in type) { file.Write((byte)ch); crc = table[(crc ^ ch) & 255] ^ (crc >> 8); }
            file.Write(data);
            foreach (byte value in data) crc = table[(crc ^ value) & 255] ^ (crc >> 8);
            Big(~crc);
        }
        file.Write(new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 });
        var header = new byte[13];
        System.Buffers.Binary.BinaryPrimitives.WriteInt32BigEndian(header, w);
        System.Buffers.Binary.BinaryPrimitives.WriteInt32BigEndian(header.AsSpan(4), h);
        (header[8], header[9]) = (8, (byte)(channels == 1 ? 0 : channels == 3 ? 2 : 6));  // 8 bits: cinza, RGB ou RGBA
        Chunk("IHDR", header);
        Chunk("IDAT", packed.GetBuffer().AsSpan(0, (int)packed.Length));
        Chunk("IEND", default);
    }

    // --- rios (tools/build_rivers.py) ---------------------------------------------------------------------------------

    private const float T0 = 0.60f;
    private const double MinKm = 0.1, MaxKm = 5.0, WindowKm = 20.0, KmPerDeg = 2 * Math.PI * RadiusKm / 360;
    private const float FarKm = 30f;

    private readonly record struct Segment(double ALon, double ALat, double AW, double BLon, double BLat, double BW);

    private static double Wrap(double degrees) => ((degrees + 180) % 360 + 360) % 360 - 180;

    /// Afinamento de Zhang-Suen (1984): a faixa vira uma linha de 1 pixel conectada, sem encurtar as pontas.
    private static void Thin(bool[] on)
    {
        var set = new List<int>();
        for (int i = 0; i < on.Length; i++) if (on[i]) set.Add(i);
        var gone = new List<int>();
        Span<int> p = stackalloc int[8];
        bool changed = true;
        while (changed)
        {
            changed = false;
            for (int step = 0; step < 2; step++)
            {
                gone.Clear();
                foreach (int i in set)
                {
                    if (!on[i]) continue;
                    int x = i % SW, y = i / SW, west = x == 0 ? SW - 1 : x - 1, east = x == SW - 1 ? 0 : x + 1;
                    bool north = y > 0, south = y < SH - 1;
                    int row = y * SW;
                    // P2..P9: N, NE, L, SE, S, SO, O, NO
                    p[0] = north && on[row - SW + x] ? 1 : 0;
                    p[1] = north && on[row - SW + east] ? 1 : 0;
                    p[2] = on[row + east] ? 1 : 0;
                    p[3] = south && on[row + SW + east] ? 1 : 0;
                    p[4] = south && on[row + SW + x] ? 1 : 0;
                    p[5] = south && on[row + SW + west] ? 1 : 0;
                    p[6] = on[row + west] ? 1 : 0;
                    p[7] = north && on[row - SW + west] ? 1 : 0;
                    int count = 0, turns = 0;
                    for (int k = 0; k < 8; k++)
                    {
                        count += p[k];
                        if (p[k] == 0 && p[(k + 1) % 8] == 1) turns++;
                    }
                    if (count < 2 || count > 6 || turns != 1) continue;
                    bool free = step == 0 ? p[0] * p[2] * p[4] == 0 && p[2] * p[4] * p[6] == 0 : p[0] * p[2] * p[6] == 0 && p[0] * p[4] * p[6] == 0;
                    if (free) gone.Add(i);
                }
                foreach (int i in gone) on[i] = false;
                changed |= gone.Count > 0;
            }
        }
    }

    /// Os trechos da rede de rios, já suavizados.
    private List<Segment> Network()
    {
        Preload("Landmask.png", "Waterflow.png", "Temperatura Janeiro.png", "Temperatura Julho.png", "Clima.png", "BiomasGleba.png");
        var mask = Rgb("Landmask.png");
        var flow = Ramp("Waterflow.png", Viridis);
        var jan = Ramp("Temperatura Janeiro.png", Magma);
        var jul = Ramp("Temperatura Julho.png", Magma);
        var koppen = Rgb("Clima.png");
        var biome = Rgb("BiomasGleba.png");
        var on = new bool[SW * SH];
        for (int i = 0; i < on.Length; i++)  // sem rio sob a calota nem onde a água não descongela
            on[i] = mask[3 * i] == 80 && flow[i] > T0 && Key(koppen, i) != Key(104, 104, 104) && Key(biome, i) != Key(236, 236, 236)
                && -20 + 60 * MathF.Max(jan[i], jul[i]) > 0;
        // A água encostada na faixa entra no afinamento, para a linha chegar até a costa.
        var wide = (bool[])on.Clone();
        for (int i = 0; i < on.Length; i++)
        {
            if (mask[3 * i] == 80) continue;
            int x = i % SW, y = i / SW;
            for (int dy = -1; dy <= 1; dy++)
                for (int dx = -1; dx <= 1; dx++)
                    if ((dx != 0 || dy != 0) && y + dy >= 0 && y + dy < SH && on[(y + dy) * SW + (x + dx + SW) % SW]) wide[i] = true;
        }
        Thin(wide);
        _cancel.Token.ThrowIfCancellationRequested();

        var cells = new List<int>();
        var index = new int[SW * SH];
        Array.Fill(index, -1);
        for (int i = 0; i < wide.Length; i++)
            if (wide[i] && mask[3 * i] == 80) { index[i] = cells.Count; cells.Add(i); }
        int n = cells.Count;
        var near = new int[n * 8];   // o nó vizinho (-1 = nenhum)
        var place = new int[n * 8];  // o ponto vizinho
        var mouth = new int[n];      // um vizinho de água: a foz (-1 = não encosta)
        for (int a = 0; a < n; a++)
        {
            int x = cells[a] % SW, y = cells[a] / SW, k = 0;
            mouth[a] = -1;
            for (int dy = -1; dy <= 1; dy++)
                for (int dx = -1; dx <= 1; dx++)
                {
                    if (dy == 0 && dx == 0) continue;
                    int j = Math.Clamp(y + dy, 0, SH - 1) * SW + (x + dx + SW) % SW;
                    place[a * 8 + k] = j;
                    near[a * 8 + k] = j == cells[a] ? -1 : index[j];
                    if (mouth[a] < 0 && mask[3 * j] != 80) mouth[a] = j;
                    k++;
                }
        }
        // Cada rio corre para a sua foz pelo caminho mais curto dentro da rede; a rede sem saída termina no ponto mais baixo.
        var dist = new int[n];
        Array.Fill(dist, int.MaxValue);
        void Spread(List<int> front)
        {
            foreach (int a in front) dist[a] = 0;
            for (int d = 1; front.Count > 0; d++)
            {
                var next = new List<int>();
                foreach (int a in front)
                    for (int k = 0; k < 8; k++)
                    {
                        int b = near[a * 8 + k];
                        if (b >= 0 && dist[b] > d) { dist[b] = d; next.Add(b); }
                    }
                front = next;
            }
        }
        var seeds = new List<int>();
        for (int a = 0; a < n; a++) if (mouth[a] >= 0) seeds.Add(a);
        Spread(seeds);
        var height = Heights();
        var lowest = new List<int>();
        for (int a = 0; a < n; a++)
        {
            if (dist[a] != int.MaxValue) continue;
            bool bottom = true;
            for (int k = 0; k < 8; k++)
            {
                int b = near[a * 8 + k];
                if (b >= 0 && dist[b] == int.MaxValue && height[cells[a]] > height[place[a * 8 + k]]) bottom = false;
            }
            if (bottom) lowest.Add(a);
        }
        Spread(lowest);

        var down = new int[n];
        var lon = new double[n];
        var lat = new double[n];
        var t = new float[n];
        for (int a = 0; a < n; a++)
        {
            down[a] = -1;
            float best = -2f;
            for (int k = 0; k < 8 && dist[a] > 0; k++)
            {
                int b = near[a * 8 + k];
                if (b >= 0 && dist[b] == dist[a] - 1 && flow[place[a * 8 + k]] > best) { best = flow[place[a * 8 + k]]; down[a] = b; }
            }
            lon[a] = (cells[a] % SW + 0.5) * 360 / SW - 180;
            lat[a] = 90 - (cells[a] / SW + 0.5) * 180 / SH;
            t[a] = flow[cells[a]];
        }
        var mouthLon = new double[n];
        var mouthLat = new double[n];
        for (int a = 0; a < n; a++)
        {
            if (mouth[a] < 0) continue;
            mouthLon[a] = lon[a] + 0.5 * Wrap((mouth[a] % SW + 0.5) * 360 / SW - 180 - lon[a]);
            mouthLat[a] = lat[a] + 0.5 * (90 - (mouth[a] / SW + 0.5) * 180 / SH - lat[a]);
        }

        // Suavização pelo curso principal (o afluente de maior fluxo): a escada de pixels vira curva.
        var order = new int[n];
        for (int a = 0; a < n; a++) order[a] = a;
        Array.Sort(order, (a, b) => t[a] != t[b] ? t[a].CompareTo(t[b]) : a.CompareTo(b));
        var up = new int[n];
        Array.Fill(up, -1);
        bool Flows(int a) => down[a] >= 0 && mouth[a] < 0;
        foreach (int a in order) if (Flows(a)) up[down[a]] = a;
        for (int pass = 0; pass < 4; pass++)
        {
            var nextLon = (double[])lon.Clone();
            var nextLat = (double[])lat.Clone();
            for (int a = 0; a < n; a++)
            {
                if (!Flows(a) || up[a] < 0) continue;
                nextLon[a] = Wrap(lon[a] + 0.25 * (Wrap(lon[down[a]] - lon[a]) + Wrap(lon[up[a]] - lon[a])));
                nextLat[a] = lat[a] + 0.25 * (lat[down[a]] - lat[a] + (lat[up[a]] - lat[a]));
            }
            (lon, lat) = (nextLon, nextLat);
        }

        double Width(int a) => MinKm * Math.Pow(MaxKm / MinKm, Math.Clamp((t[a] - T0) / (1 - T0), 0f, 1f));
        var segments = new List<Segment>();
        for (int a = 0; a < n; a++)
            if (Flows(a)) segments.Add(new(lon[a], lat[a], Width(a), lon[down[a]], lat[down[a]], Width(down[a])));
        for (int a = 0; a < n; a++)  // a foz alarga um pouco
            if (mouth[a] >= 0) segments.Add(new(lon[a], lat[a], Width(a), mouthLon[a], mouthLat[a], Width(a) * 1.2));
        return segments;
    }

    /// Para cada texel de 8K perto de um trecho: vetor (leste, norte) em km até o ponto mais próximo, e a largura.
    private void Rivers()
    {
        var segments = Network();
        var best = new float[W * H];
        var off = new Half[W * H * 2];
        var width = new byte[W * H];  // 0 = longe de todo rio, o código de MinKm
        Array.Fill(best, float.PositiveInfinity);
        Array.Fill(off, (Half)FarKm);
        int rows = (int)Math.Ceiling((WindowKm + 15) / (KmPerDeg * 180 / H));
        const int Band = 128;
        // Cada faixa de linhas vê os trechos na mesma ordem: o empate fica com o primeiro, como numa volta só.
        Parallel.For(0, H / Band, _cores, band =>
        {
            int top = band * Band, end = top + Band;
            foreach (var s in segments)
            {
                double dlon = Wrap(s.BLon - s.ALon), middle = (s.ALat + s.BLat) / 2;
                int cy = (int)Math.Round((90 - middle) * H / 180 - 0.5);
                if (cy + rows < top || cy - rows >= end) continue;
                int cols = (int)Math.Ceiling((WindowKm + 15) / Math.Max(Math.Cos(middle * Math.PI / 180), 0.2) / (KmPerDeg * 360 / W));
                int cx = (int)Math.Round((((s.ALon + dlon / 2 + 180) % 360 + 360) % 360) * W / 360 - 0.5);
                for (int ty = Math.Max(cy - rows, top); ty <= Math.Min(cy + rows, end - 1); ty++)
                {
                    double tlat = 90 - (ty + 0.5) * 180 / H, cos = Math.Cos(tlat * Math.PI / 180);
                    double ay = (s.ALat - tlat) * KmPerDeg, by = (s.BLat - tlat) * KmPerDeg;
                    for (int k = -cols; k <= cols; k++)
                    {
                        int tx = ((cx + k) % W + W) % W;
                        double ax = Wrap(s.ALon - ((tx + 0.5) * 360 / W - 180)) * cos * KmPerDeg, bx = ax + dlon * cos * KmPerDeg;
                        double ex = bx - ax, ey = by - ay;
                        double at = Math.Clamp(-(ax * ex + ay * ey) / Math.Max(ex * ex + ey * ey, 1e-9), 0, 1);
                        double px = ax + at * ex, py = ay + at * ey, d = Math.Sqrt(px * px + py * py);
                        int i = ty * W + tx;
                        if (d >= WindowKm || (float)d >= best[i]) continue;
                        best[i] = (float)d;
                        off[2 * i] = (Half)(float)px;
                        off[2 * i + 1] = (Half)(float)py;
                        float km = (float)(s.AW + at * (s.BW - s.AW));
                        width[i] = (byte)Math.Clamp(Math.Round(255 * Math.Log(Math.Max(km, MinKm) / MinKm) / Math.Log(MaxKm / MinKm)), 0, 255);
                    }
                }
            }
        });
        string vectors = Path.Combine(_dir, "rivers_8192x4096.rgh");
        using (var file = File.Create(vectors + ".tmp")) file.Write(MemoryMarshal.AsBytes(off.AsSpan()));  // sem uma segunda cópia na memória
        File.Move(vectors + ".tmp", vectors, true);
        Write("rivers_width.png", path => SavePng(path, width, W, H, 1));
    }
}
