using System;
using System.Collections.Generic;
using Godot;

/// As linhas de fluxo do vento e das correntes: caminhos curtos seguindo os vetores do planeta, semeados na parte à vista.
/// A malha é feita uma vez; quem anda é o brilho, no shader (flow_lines.gdshader).
[GlobalClass]
public partial class FlowLines : RefCounted
{
    private const int Points = 16;

    /// vectors: RGB8 (w × h), R = leste, G = norte, 127,5 = parado, ±4; B = calor da corrente (ver PlanetClimate.Vectors). As linhas nascem a até `cap` radianos de `center`.
    /// UV.x = posição ao longo da linha (0..1), UV.y = a fase dela. Os vértices ficam na esfera de raio 1.
    public static ArrayMesh Build(byte[] vectors, int w, int h, Vector3 center, float cap, int count)
    {
        var verts = new List<Vector3>(count * Points * 2);
        var uvs = new List<Vector2>(count * Points * 2);
        var colors = new List<Color>(count * Points * 2);
        var random = new Random(1);
        center = center.Normalized();
        var side = (MathF.Abs(center.Y) < 0.99f ? Vector3.Up : Vector3.Right).Cross(center).Normalized();
        var other = center.Cross(side);
        float low = MathF.Cos(cap), step = cap / 150f;
        for (int n = 0; n < count; n++)
        {
            // Espalhado por igual na calota.
            float z = 1f - (float)random.NextDouble() * (1f - low), turn = (float)random.NextDouble() * MathF.Tau;
            float phase = (float)random.NextDouble(), r = MathF.Sqrt(MathF.Max(1f - z * z, 0f));
            var p = center * z + (side * MathF.Cos(turn) + other * MathF.Sin(turn)) * r;
            var color = Tint(vectors, w, h, p);  // a linha inteira numa cor: a do ponto onde nasce
            for (int k = 0; k < Points; k++)
            {
                var v = Velocity(vectors, w, h, p);
                float speed = v.Length();
                if (speed < 0.08f) break;  // terra (correntes) ou calmaria
                var east = new Vector3(p.Z, 0f, -p.X).Normalized();
                var north = p.Cross(east);
                var q = (p + (east * v.X + north * v.Y) / speed * (step * Math.Clamp(0.4f + 0.45f * speed, 0.4f, 1.5f))).Normalized();
                // No mapa plano, um trecho que cruza os 180° atravessaria a tela toda.
                if (MathF.Abs(MathF.Atan2(q.X, q.Z) - MathF.Atan2(p.X, p.Z)) < MathF.PI)
                {
                    verts.Add(p);
                    uvs.Add(new Vector2((float)k / Points, phase));
                    verts.Add(q);
                    uvs.Add(new Vector2((k + 1f) / Points, phase));
                    colors.Add(color);
                    colors.Add(color);
                }
                p = q;
            }
        }
        var mesh = new ArrayMesh();
        if (verts.Count == 0) return mesh;
        var arrays = new Godot.Collections.Array();
        arrays.Resize((int)Mesh.ArrayType.Max);
        arrays[(int)Mesh.ArrayType.Vertex] = verts.ToArray();
        arrays[(int)Mesh.ArrayType.TexUV] = uvs.ToArray();
        arrays[(int)Mesh.ArrayType.Color] = colors.ToArray();
        mesh.AddSurfaceFromArrays(Mesh.PrimitiveType.Lines, arrays);
        mesh.CustomAabb = new Aabb(new Vector3(-4f, -4f, -4f), new Vector3(8f, 8f, 8f));  // cobre também o plano
        return mesh;
    }

    // Vermelho = corrente quente, azul = fria (cor cheia a partir de 3 °C); clara quando é normal ou não há dado (vento).
    private static Color Tint(byte[] vectors, int w, int h, Vector3 p)
    {
        var plain = new Color(0.93f, 0.96f, 1f);
        int x = Math.Min((int)((MathF.Atan2(p.X, p.Z) / MathF.Tau + 0.5f) * w), w - 1);
        int y = Math.Clamp((int)((0.5f - MathF.Asin(Math.Clamp(p.Y, -1f, 1f)) / MathF.PI) * h), 0, h - 1);
        int b = vectors[3 * (y * w + x) + 2];
        if (b == 0) return plain;
        float heat = Math.Clamp((b - 128) / 14f / 3f, -1f, 1f);
        return plain.Lerp(heat > 0f ? new Color(0.86f, 0.16f, 0.08f) : new Color(0.05f, 0.18f, 0.75f), MathF.Abs(heat));
    }

    /// Leste e norte no ponto p da esfera, pela mistura dos 4 vizinhos da grade.
    private static Vector2 Velocity(byte[] vectors, int w, int h, Vector3 p)
    {
        float x = (MathF.Atan2(p.X, p.Z) / MathF.Tau + 0.5f) * w - 0.5f;
        float y = Math.Clamp((0.5f - MathF.Asin(Math.Clamp(p.Y, -1f, 1f)) / MathF.PI) * h - 0.5f, 0f, h - 1);
        int x0 = (int)MathF.Floor(x), y0 = (int)y, y1 = Math.Min(y0 + 1, h - 1);
        float fx = x - x0, fy = y - y0;
        x0 = (x0 % w + w) % w;
        int x1 = (x0 + 1) % w;
        Vector2 At(int i, int j) => new((vectors[3 * (j * w + i)] - 127.5f) / 31.875f, (vectors[3 * (j * w + i) + 1] - 127.5f) / 31.875f);
        return At(x0, y0).Lerp(At(x1, y0), fx).Lerp(At(x0, y1).Lerp(At(x1, y1), fx), fy);
    }
}
