using System;
using System.Collections.Generic;

namespace Evron;

/// Os trechos de rio do planeta gerado, no formato de rivers_indexed.rgbaf (o de tools/build_indexed_rivers.py),
/// que "Rios em destaque" desenha. Cada ponto com rio liga-se a quem o recebe, com a mesma largura pelo fluxo.
internal static class PlanetRivers
{
    private const float MinFlow = 0.69f;             // posição na escala do Waterflow ("rio grande") para desenhar
    private const int GridW = 1024, GridH = 512;     // índice espacial: as mesmas medidas que o shader espera
    private const double HaloKm = 20.5, VerticalKm = Math.PI * 6371.0;

    public static byte[] Atlas(PlanetErosion e, float[] flow, int w)
    {
        // Índice grande demais para a textura: fica só com os rios maiores.
        for (float min = MinFlow; ; min += 0.03f)
            if (Build(e, flow, w, min) is { } atlas) return atlas;
    }

    private static byte[]? Build(PlanetErosion e, float[] flow, int w, float minFlow)
    {
        int h = w / 2, n = w * h;
        int cap = h / 15;  // 12° de cada polo: é gelo, e cada trecho ali cairia em centenas de células do índice
        bool River(int i) => !e.Sea[i] && flow[i] >= minFlow && i / w >= cap && i / w < h - cap;

        // Posição de cada nó (0..1 nos dois eixos) e o afluente principal de cima.
        var x = new float[n];
        var y = new float[n];
        var up = new int[n];
        Array.Fill(up, -1);
        var nodes = new List<int>();
        for (int i = 0; i < n; i++)
        {
            x[i] = (i % w + 0.5f) / w;
            y[i] = (i / w + 0.5f) / h;
            if (!River(i)) continue;
            nodes.Add(i);
            int r = e.Receiver[i];
            if (River(r) && (up[r] < 0 || e.Flow[i] > e.Flow[up[r]])) up[r] = i;
        }
        // A escada da grade vira curva: cada nó vai para a média com o de cima e o de baixo.
        static float Wrap(float d) => d - MathF.Round(d);
        for (int pass = 0; pass < 3; pass++)
        {
            var nx = (float[])x.Clone();
            var ny = (float[])y.Clone();
            foreach (int i in nodes)
            {
                int a = up[i], b = e.Receiver[i];
                if (a < 0 || !River(b)) continue;
                nx[i] = x[i] + 0.25f * (Wrap(x[a] - x[i]) + Wrap(x[b] - x[i]));
                ny[i] = y[i] + 0.25f * (y[a] - y[i] + y[b] - y[i]);
            }
            (x, y) = (nx, ny);
        }

        // Largura pelo fluxo, como em build_indexed_rivers.py (vazão relativa, escala de exibição 0,42).
        static float Width(float t) => MathF.Max(0.04f, 3.2f * MathF.Sqrt(MathF.Pow(10f, 7.4f * (t - 1f)))) * 0.42f;

        var segments = new float[nodes.Count * 8];
        var buckets = new Dictionary<int, List<int>>();
        double yPad = HaloKm / VerticalKm;
        for (int s = 0; s < nodes.Count; s++)
        {
            int i = nodes[s], r = e.Receiver[i];
            float wa = Width(flow[i]), wb = River(r) ? MathF.Min(Width(flow[r]), 1.25f * wa) : wa;
            float u = x[i], v = y[i], du = Wrap(x[r] - u), dv = y[r] - v;
            (segments[8 * s], segments[8 * s + 1], segments[8 * s + 2], segments[8 * s + 3], segments[8 * s + 4], segments[8 * s + 5]) =
                (u, v, du, dv, wa, wb);

            double low = Math.Max(0.0, Math.Min(v, v + dv) - yPad), high = Math.Min(1.0, Math.Max(v, v + dv) + yPad);
            double edge = Math.PI * Math.Max(Math.Abs(0.5 - low), Math.Abs(0.5 - high));
            double xPad = Math.Min(0.5, yPad / (2 * Math.Max(1e-6, Math.Cos(edge))));  // perto dos polos há menos km por grau
            int first = (int)Math.Floor((Math.Min(u, u + du) - xPad) * GridW), last = (int)Math.Floor((Math.Max(u, u + du) + xPad) * GridW);
            if (last - first + 1 >= GridW) (first, last) = (0, GridW - 1);
            for (int row = (int)(low * GridH); row <= Math.Min(GridH - 1, (int)(high * GridH)); row++)
                for (int col = first; col <= last; col++)
                {
                    int cell = row * GridW + ((col % GridW) + GridW) % GridW;
                    if (!buckets.TryGetValue(cell, out var list)) buckets[cell] = list = new List<int>();
                    list.Add(s);
                }
        }

        // As primeiras linhas guardam (início, quantidade) por célula; o resto, dois texels por trecho.
        long samples = 0;
        foreach (var list in buckets.Values) samples += list.Count;
        int rows = (int)((GridW * GridH + 2 * samples + GridW - 1) / GridW);
        if (rows > 4096) return null;  // ~64 MB, menos que o de Evron
        var atlas = new float[rows * GridW * 4];
        int cursor = GridW * GridH;
        for (int cell = 0; cell < GridW * GridH; cell++)
        {
            if (!buckets.TryGetValue(cell, out var list)) continue;
            atlas[4 * cell] = cursor;
            atlas[4 * cell + 1] = list.Count;
            foreach (int s in list)
            {
                Array.Copy(segments, 8 * s, atlas, 4 * cursor, 8);
                cursor += 2;
            }
        }
        var bytes = new byte[8 + atlas.Length * sizeof(float)];
        "EVR2"u8.CopyTo(bytes);
        BitConverter.TryWriteBytes(bytes.AsSpan(4), rows);
        Buffer.BlockCopy(atlas, 0, bytes, 8, atlas.Length * sizeof(float));
        return bytes;
    }
}
