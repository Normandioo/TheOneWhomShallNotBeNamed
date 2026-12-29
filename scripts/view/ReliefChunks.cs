#nullable disable
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using Godot;

namespace Evron;

/// O relevo 3D em pedaços de 16×16 quadros: cada um tem um ponto a cada 1, 2, 4 ou 8 pontos da altitude (10 a 80 km na grade de 4096),
/// conforme o erro que a malha grossa teria ali, visto de onde a câmera está. Mar e planície ficam grossos; serra e vale, finos.
/// As posições saem no shader (globe.gdshader, place()); aqui só se escolhe quais pedaços desenhar.
[GlobalClass]
public partial class ReliefChunks : Node3D
{
    private const int Quads = 16, RootCols = 32, RootRows = 16, Cap = 1800;
    private const float Pixels = 3f;  // o erro tolerado na tela: com 1,5 a imagem quase não muda, e os pedaços finos dobram

    private sealed class Table
    {
        public int W, H, MaxStep, Depths;
        public ReliefBed Bed;
        public float[][] Error, Low, High;  // por profundidade: (32 << d) × (16 << d) pedaços
    }

    private Table _table;
    private Task<Table> _building;
    private Image _pending;
    private byte[] _rivers;
    private Image _water;
    private ShaderMaterial _material;
    private float _radius;
    private MultiMeshInstance3D _land, _sea;
    private Transform3D _lastCamera;
    private float _lastExaggeration;
    private bool _dirty = true;
    private readonly List<(int D, int X, int Y)> _chosen = new();

    /// rivers: rivers_indexed.rgbaf (vazio = sem leito); water: Waterbodies.png em RGB (null = sem leito).
    public void Setup(ShaderMaterial material, float radius, byte[] rivers, Image water)
    {
        (_material, _radius, _rivers, _water) = (material, radius, rivers, water);
        material.SetShaderParameter("chunk_radius", radius);
        _land = Pool(2);
        _sea = Pool(1);
    }

    /// A altitude mudou. A primeira vez monta na hora; depois monta ao lado, e a tabela antiga serve até a nova ficar pronta.
    public void SetHeights(Image heights)
    {
        if (_table == null)
            Swap(Make(heights));
        else
            _pending = heights;
    }

    /// Metros que o leito dos rios soma no ponto (x, y) da grade.
    public float BedAt(int x, int y) => _table?.Bed?.At(x, y) ?? 0f;

    private Table Make(Image heights)
    {
        var t = new Table { W = heights.GetWidth(), H = heights.GetHeight() };
        if (_water != null && _rivers.Length > 8 && _water.GetWidth() == t.W && _water.GetHeight() == t.H)
        {
            t.Bed = new ReliefBed();
            t.Bed.Build(heights, _rivers, _water);
        }
        var z = MemoryMarshal.Cast<byte, float>(heights.GetData().AsSpan(0, t.W * t.H * 4)).ToArray();
        if (t.Bed != null)
            Parallel.For(0, t.H, y => { for (int x = 0; x < t.W; x++) z[y * t.W + x] += t.Bed.At(x, y); });
        t.MaxStep = Math.Max(1, t.W / (RootCols * Quads));
        while (1 << t.Depths <= t.MaxStep) t.Depths++;
        (t.Error, t.Low, t.High) = (new float[t.Depths][], new float[t.Depths][], new float[t.Depths][]);
        for (int d = t.Depths - 1; d >= 0; d--)
        {
            int depth = d, cols = RootCols << d, rows = RootRows << d, step = t.MaxStep >> d;
            (t.Error[d], t.Low[d], t.High[d]) = (new float[cols * rows], new float[cols * rows], new float[cols * rows]);
            Parallel.For(0, cols * rows, n =>
            {
                int x0 = n % cols * Quads * step, y0 = n / cols * Quads * step;
                float error = 0f, low = float.MaxValue, high = float.MinValue;
                float At(int x, int y) => z[Math.Min(y, t.H - 1) * t.W + x % t.W];
                for (int j = 0; j <= Quads * step; j++)
                    for (int i = 0; i <= Quads * step; i++)
                    {
                        float h = At(x0 + i, y0 + j);
                        low = MathF.Min(low, h);
                        high = MathF.Max(high, h);
                        if (step == 1) continue;
                        // A altura do triângulo grosso neste ponto, com a mesma diagonal da malha.
                        int ci = Math.Min(i / step, Quads - 1), cj = Math.Min(j / step, Quads - 1);
                        float fx = (float)(i - ci * step) / step, fy = (float)(j - cj * step) / step;
                        float a = At(x0 + ci * step, y0 + cj * step), b = At(x0 + (ci + 1) * step, y0 + cj * step);
                        float c = At(x0 + ci * step, y0 + (cj + 1) * step), e = At(x0 + (ci + 1) * step, y0 + (cj + 1) * step);
                        float drawn = fx + fy < 1f ? a + fx * (b - a) + fy * (c - a) : e + (1f - fx) * (c - e) + (1f - fy) * (b - e);
                        // Debaixo do mar o erro não aparece; o que aparece é terra sumir ou surgir.
                        if (h > 0f || drawn > 0f) error = MathF.Max(error, MathF.Abs(MathF.Max(h, 0f) - MathF.Max(drawn, 0f)));
                    }
                if (depth < t.Depths - 1)
                    for (int child = 0; child < 4; child++)
                        error = MathF.Max(error, t.Error[depth + 1][(n / cols * 2 + child / 2) * cols * 2 + n % cols * 2 + child % 2]);
                (t.Error[depth][n], t.Low[depth][n], t.High[depth][n]) = (error, low, high);
            });
        }
        return t;
    }

    private void Swap(Table table)
    {
        _table = table;
        _dirty = true;
        if (table.Bed != null)
            _material.SetShaderParameter("relief_bed", ImageTexture.CreateFromImage(table.Bed.Picture));
    }

    /// Escolhe os pedaços para esta câmera. exaggeration: quantas vezes a altura é exagerada.
    public void Update(Camera3D camera, float exaggeration)
    {
        if (_building is { IsCompleted: true })
        {
            if (_building.IsCompletedSuccessfully) Swap(_building.Result);
            else GD.PushWarning("relevo 3D: " + _building.Exception?.GetBaseException().Message);
            _building = null;
        }
        if (_building == null && _pending != null)
        {
            var heights = (Image)_pending.Duplicate();  // o Terrain mexe na mesma imagem enquanto a tabela é montada
            _pending = null;
            _building = Task.Run(() => Make(heights));
        }
        if (_table == null || (!_dirty && camera.GlobalTransform.IsEqualApprox(_lastCamera) && exaggeration == _lastExaggeration)) return;
        (_lastCamera, _lastExaggeration, _dirty) = (camera.GlobalTransform, exaggeration, false);
        float focal = camera.GetViewport().GetVisibleRect().Size.Y / (2f * MathF.Tan(Mathf.DegToRad(camera.Fov) / 2f));
        var planes = new List<Plane>();
        foreach (var plane in camera.GetFrustum()) planes.Add(plane);
        Choose(camera.GlobalPosition, focal, exaggeration, planes);
        Place();
    }

    /// Divide primeiro o pedaço com o maior erro na tela, até todos ficarem abaixo de Pixels ou a conta chegar ao teto.
    private void Choose(Vector3 eye, float focal, float exaggeration, List<Plane> planes)
    {
        _chosen.Clear();
        var queue = new PriorityQueue<(int D, int X, int Y), float>();
        int count = 0;
        void Add(int d, int x, int y)
        {
            if (!Sphere(d, x, y, exaggeration, out var center, out float reach)) return;
            if (planes != null)
            {
                // Atrás do horizonte (contando o pico, que aparece por cima dele) ou fora da tela.
                float away = eye.Length(), top = center.Length() + reach;
                if (away > _radius)
                {
                    float horizon = MathF.Acos(_radius / away) + MathF.Acos(Math.Min(1f, _radius / Math.Max(top, _radius)));
                    if (eye.Normalized().AngleTo(center.Normalized()) - MathF.Asin(Math.Min(1f, reach / center.Length())) > horizon) return;
                }
                foreach (var plane in planes)
                    if (plane.DistanceTo(center) > reach) return;
            }
            float distance = Math.Max(eye.DistanceTo(center) - reach, 0.005f);
            float error = _table.Error[d][y * (RootCols << d) + x] * exaggeration / 1e6f;  // 1 unidade da cena = 1000 km
            queue.Enqueue((d, x, y), -error / distance * focal);
            count++;
        }
        for (int y = 0; y < RootRows; y++)
            for (int x = 0; x < RootCols; x++)
                Add(0, x, y);
        while (queue.TryDequeue(out var node, out float negative))
        {
            var (d, x, y) = node;
            if (-negative <= Pixels || d == _table.Depths - 1 || count + 3 > Cap)
            {
                _chosen.Add(node);
                continue;
            }
            count--;
            for (int child = 0; child < 4; child++) Add(d + 1, x * 2 + child % 2, y * 2 + child / 2);
        }
    }

    private bool Sphere(int d, int x, int y, float exaggeration, out Vector3 center, out float reach)
    {
        float width = 1f / (RootCols << d), height = 1f / (RootRows << d);
        float high = Math.Max(_table.High[d][y * (RootCols << d) + x], 0f) * exaggeration / 1e6f;
        Vector3 Point(float u, float v)
        {
            float lat = MathF.PI * (0.5f - v), lon = MathF.Tau * (u - 0.5f);
            return new Vector3(MathF.Cos(lat) * MathF.Sin(lon), MathF.Sin(lat), MathF.Cos(lat) * MathF.Cos(lon)) * _radius;
        }
        center = Point((x + 0.5f) * width, (y + 0.5f) * height);
        reach = 0f;
        for (int corner = 0; corner < 9; corner++)
            reach = Math.Max(reach, center.DistanceTo(Point((x + corner % 3 * 0.5f) * width, (y + corner / 3 * 0.5f) * height)));
        reach += high;
        return true;
    }

    /// Quantas vezes o passo do vizinho é maior que o deste lado (em potência de 2): a borda encosta na dele, sem fresta.
    private static int Coarser(HashSet<(int, int, int)> set, int d, int x, int y)
    {
        if (y < 0 || y >= RootRows << d) return 0;
        x = (x + (RootCols << d)) % (RootCols << d);
        for (int up = 0; up <= d; up++)
            if (set.Contains((d - up, x >> up, y >> up))) return up;
        return 0;
    }

    private void Place()
    {
        var set = new HashSet<(int, int, int)>(_chosen);
        int land = 0, sea = 0;
        foreach (var (d, x, y) in _chosen)
        {
            int step = _table.MaxStep >> d, n = y * (RootCols << d) + x;
            int edges = Coarser(set, d, x - 1, y) | Coarser(set, d, x + 1, y) << 3 | Coarser(set, d, x, y - 1) << 6 | Coarser(set, d, x, y + 1) << 9;
            var data = new Color(x * Quads * step, y * Quads * step, step, edges);
            if (_table.High[d][n] > 0f) _land.Multimesh.SetInstanceCustomData(land++, data);
            if (_table.Low[d][n] <= 0f) _sea.Multimesh.SetInstanceCustomData(sea++, data);
        }
        _land.Multimesh.VisibleInstanceCount = land;
        _sea.Multimesh.VisibleInstanceCount = sea;
    }

    /// Os pedaços desenhados agora: (x0, y0, passo), em pontos da altitude.
    public Vector3[] Chosen()
    {
        var list = new Vector3[_chosen.Count];
        for (int i = 0; i < list.Length; i++)
        {
            var (d, x, y) = _chosen[i];
            int step = _table.MaxStep >> d;
            list[i] = new Vector3(x * Quads * step, y * Quads * step, step);
        }
        return list;
    }

    /// Para o teste: a escolha de uma câmera em `eye`, sem cortar o que está fora da vista.
    public Vector3[] ChooseAll(Vector3 eye, float exaggeration)
    {
        Choose(eye, 800f, exaggeration, null);
        _dirty = true;
        return Chosen();
    }

    /// A grade de um pedaço: o vértice é (i, 0, j); o shader o põe no lugar. UV2.x: 2 = terra, 1 = mar.
    private MultiMeshInstance3D Pool(int kind)
    {
        const int Wide = Quads + 1;
        var points = new Vector3[Wide * Wide];
        var normals = new Vector3[Wide * Wide];
        var kinds = new Vector2[Wide * Wide];
        for (int i = 0; i < points.Length; i++)
            (points[i], normals[i], kinds[i]) = (new Vector3(i % Wide, 0, i / Wide), Vector3.Up, new Vector2(kind, 0));
        var index = new int[Quads * Quads * 6];
        for (int j = 0, o = 0; j < Quads; j++)
            for (int k = 0; k < Quads; k++, o += 6)
            {
                int a = j * Wide + k;
                (index[o], index[o + 1], index[o + 2], index[o + 3], index[o + 4], index[o + 5]) = (a, a + 1, a + Wide, a + 1, a + Wide + 1, a + Wide);
            }
        var arrays = new Godot.Collections.Array();
        arrays.Resize((int)Mesh.ArrayType.Max);
        arrays[(int)Mesh.ArrayType.Vertex] = points;
        arrays[(int)Mesh.ArrayType.Normal] = normals;
        arrays[(int)Mesh.ArrayType.TexUV2] = kinds;
        arrays[(int)Mesh.ArrayType.Index] = index;
        var mesh = new ArrayMesh();
        mesh.AddSurfaceFromArrays(Mesh.PrimitiveType.Triangles, arrays);
        var many = new MultiMesh { TransformFormat = MultiMesh.TransformFormatEnum.Transform3D, UseCustomData = true, Mesh = mesh };
        many.InstanceCount = Cap;
        for (int i = 0; i < Cap; i++) many.SetInstanceTransform(i, Transform3D.Identity);
        many.VisibleInstanceCount = 0;
        var node = new MultiMeshInstance3D { Multimesh = many, MaterialOverride = _material };
        node.CustomAabb = new Aabb(Vector3.One * -4f * _radius, Vector3.One * 8f * _radius);
        AddChild(node);
        return node;
    }
}
