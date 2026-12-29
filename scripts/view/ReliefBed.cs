#nullable disable
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Godot;

namespace Evron;

/// O que o relevo 3D precisa além da altitude, só para o desenho (os mapas do mundo não mudam):
/// quantos metros somar em cada ponto para o chão sob os rios só descer até a foz, os lagos ficarem planos e a água não subir as encostas.
/// O gerador já escorre para baixo, mas o traçado suavizado (PlanetRivers) sai do fundo do vale de 10 km.
[GlobalClass]
public partial class ReliefBed : RefCounted
{
    private const int GridCells = 1024 * 512;      // o índice no começo de rivers_indexed.rgbaf
    private const float Reach = 2.5f, Bank = 500f; // até onde a margem cede (pontos da grade) e quanto sobe por ponto (m)
    private const float Beach = 40f;               // o máximo que a terra encostada na água fica acima dela (m)
    private int _w, _h;
    private float[] _bed;

    public Image Picture { get; private set; }

    /// heights: RF, metros. rivers: rivers_indexed.rgbaf inteiro. water: Waterbodies.png (RGB; lago = colorido).
    public void Build(Image heights, byte[] rivers, Image water)
    {
        (_w, _h) = (heights.GetWidth(), heights.GetHeight());
        var z = MemoryMarshal.Cast<byte, float>(heights.GetData().AsSpan(0, _w * _h * 4)).ToArray();
        for (int i = 0; i < z.Length; i++) z[i] = MathF.Max(z[i], 0f);
        var lake = Lakes(z, water);
        var level = (float[])z.Clone();
        foreach (var (i, surface) in lake) level[i] = surface;
        Carve(level, lake, MemoryMarshal.Cast<byte, float>(rivers.AsSpan(8)));
        Shore(level, lake, MemoryMarshal.Cast<byte, float>(heights.GetData().AsSpan(0, _w * _h * 4)).ToArray());
        _bed = level;
        Parallel.For(0, _h, y => { for (int i = y * _w; i < (y + 1) * _w; i++) _bed[i] -= z[i]; });
        Picture = Image.CreateFromData(_w, _h, false, Image.Format.Rf, MemoryMarshal.AsBytes(_bed.AsSpan()).ToArray());
    }

    /// Metros a somar no ponto (x, y) da grade da altitude.
    public float At(int x, int y) => _bed[Math.Clamp(y, 0, _h - 1) * _w + (x % _w + _w) % _w];

    /// Cada ponto de lago e o nível da água: o ponto mais baixo da margem.
    private Dictionary<int, float> Lakes(float[] z, Image water)
    {
        var rgb = water.GetData();
        bool Wet(int i) => rgb[3 * i] != rgb[3 * i + 1] || rgb[3 * i + 1] != rgb[3 * i + 2];
        var found = new Dictionary<int, float>();
        var group = new List<int>();
        for (int start = 0; start < z.Length; start++)
        {
            if (!Wet(start) || found.ContainsKey(start)) continue;
            group.Clear();
            group.Add(start);
            found[start] = 0f;
            float surface = float.MaxValue;
            for (int k = 0; k < group.Count; k++)
                for (int m = 0; m < 9; m++)
                {
                    int j = Near(group[k], m % 3 - 1, m / 3 - 1);
                    if (!Wet(j)) surface = MathF.Min(surface, z[j]);
                    else if (found.TryAdd(j, 0f)) group.Add(j);
                }
            foreach (int i in group) found[i] = surface;
        }
        return found;
    }

    /// A cor da água vai até o meio do caminho entre um ponto de água e um de terra, e o recorte da costa vai além: com a terra alta ali,
    /// a água apareceria subindo a encosta. Os pontos de terra encostados nela descem até quase o nível dela (só no desenho).
    private void Shore(float[] level, Dictionary<int, float> lake, float[] raw)
    {
        bool Water(int i) => raw[i] < 0f || lake.ContainsKey(i);
        Parallel.For(0, _h, y =>
        {
            for (int i = y * _w; i < (y + 1) * _w; i++)
            {
                if (Water(i)) continue;
                for (int m = 0; m < 9; m++)
                {
                    int j = Near(i, m % 3 - 1, m / 3 - 1);
                    if (Water(j)) level[i] = MathF.Min(level[i], (lake.TryGetValue(j, out float surface) ? surface : 0f) + Beach);
                }
            }
        });
    }

    private int Near(int i, int dx, int dy) => Math.Clamp(i / _w + dy, 0, _h - 1) * _w + (i % _w + dx + _w) % _w;

    private void Carve(float[] level, Dictionary<int, float> lake, ReadOnlySpan<float> atlas)
    {
        // Cada trecho está no atlas uma vez por célula do índice; o começo dele identifica o nó.
        static (int, int) Key(float u, float v) => ((int)MathF.Round((u - MathF.Floor(u)) * 65536f) & 65535, (int)MathF.Round(v * 65536f));
        var node = new Dictionary<(int, int), int>();
        var line = new List<(float U, float V, float Du, float Dv)>();
        for (int s = 4 * GridCells; s + 8 <= atlas.Length; s += 8)
        {
            if (atlas[s + 4] <= 0f || !node.TryAdd(Key(atlas[s], atlas[s + 1]), line.Count)) continue;
            line.Add((atlas[s], atlas[s + 1], atlas[s + 2], atlas[s + 3]));
        }
        int n = line.Count;
        int Cell(float u, float v) => Math.Clamp((int)(v * _h), 0, _h - 1) * _w + ((int)MathF.Floor(u * _w) % _w + _w) % _w;
        var down = new int[n];
        var waiting = new int[n];
        var bed = new float[n];
        for (int a = 0; a < n; a++)
        {
            var (u, v, du, dv) = line[a];
            var (kx, ky) = Key(u + du, v + dv);
            down[a] = -1;
            for (int m = 0; m < 9 && down[a] < 0; m++)  // o fim foi arredondado: pode cair na chave ao lado
                if (node.TryGetValue(((kx + m % 3 - 1) & 65535, ky + m / 3 - 1), out int b) && b != a) down[a] = b;
            if (down[a] >= 0) waiting[down[a]]++;
            int here = Cell(u, v);
            if (lake.TryGetValue(here, out bed[a])) continue;
            bed[a] = float.MaxValue;
            for (int m = 0; m < 9; m++)  // o fundo do vale está num dos vizinhos
            {
                int j = Near(here, m % 3 - 1, m / 3 - 1);
                bed[a] = MathF.Min(bed[a], level[j]);
            }
        }
        // Da nascente para a foz: ninguém fica acima de quem deságua nele. O lago fica no nível dele.
        var ready = new Queue<int>();
        for (int a = 0; a < n; a++) if (waiting[a] == 0) ready.Enqueue(a);
        while (ready.TryDequeue(out int a))
        {
            int b = down[a];
            if (b < 0) continue;
            if (!lake.ContainsKey(Cell(line[b].U, line[b].V))) bed[b] = MathF.Min(bed[b], bed[a]);
            if (--waiting[b] == 0) ready.Enqueue(b);
        }
        for (int a = 0; a < n; a++)
        {
            var (u, v, du, dv) = line[a];
            float to = down[a] >= 0 ? MathF.Min(bed[down[a]], bed[a]) : 0f;  // sem trecho abaixo: chegou ao mar
            if (down[a] < 0 && level[Cell(u + du, v + dv)] > 0f) to = bed[a];
            float squeeze = MathF.Max(MathF.Sin(MathF.PI * v), 0.05f);  // perto dos polos as colunas se apertam
            float ax = u * _w - 0.5f, ay = v * _h - 0.5f, ex = du * _w, ey = dv * _h;
            float length = MathF.Max(ex * ex + ey * ey, 1e-6f);
            int pad = (int)MathF.Ceiling(Reach);
            for (int y = (int)MathF.Floor(MathF.Min(ay, ay + ey)) - pad; y <= MathF.Max(ay, ay + ey) + pad; y++)
                for (int x = (int)MathF.Floor(MathF.Min(ax, ax + ex)) - pad; x <= MathF.Max(ax, ax + ex) + pad; x++)
                {
                    if (y < 0 || y >= _h) continue;
                    float t = Math.Clamp(((x - ax) * ex + (y - ay) * ey) / length, 0f, 1f);
                    float px = x - ax - t * ex, py = y - ay - t * ey, d = MathF.Sqrt(px * px + py * py);
                    if (d > Reach) continue;
                    int i = y * _w + (x % _w + _w) % _w;
                    if (lake.ContainsKey(i)) continue;
                    // Os 4 cantos em volta da linha ficam a menos de 1,42 ponto dela.
                    float cap = bed[a] + t * (to - bed[a]) + MathF.Max(d - 1.42f, 0f) * Bank * squeeze;
                    if (cap < level[i]) level[i] = cap;
                }
        }
    }
}
