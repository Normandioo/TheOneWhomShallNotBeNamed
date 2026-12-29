using System;
using System.Collections.Generic;
using Godot;

namespace Evron;

/// A altitude do mundo em memória: metros, float32, equiretangular (EvronGeo), num float[] (rápido de ler e gravar).
/// Também guarda os rios do pincel Vales (0..255, mesma grade). Sabe achar os pixels de um disco na esfera (o pincel),
/// os vizinhos de um pixel e ler e gravar alturas. Não conhece tela nem comandos: quem edita guarda o "antes"
/// (BrushKernel). A GPU recebe as imagens por HeightImage() e RiversImage().
public partial class Terrain : RefCounted
{
    public Vector2I Size { get; private set; }
    public bool Dirty { get; set; }        // a altitude mudou desde o último HeightImage()
    public bool RiversDirty { get; set; }  // os rios mudaram desde o último RiversImage()

    internal float[] H = Array.Empty<float>();
    internal byte[] R = Array.Empty<byte>();
    private const int EditTileSize = 64;
    internal readonly HashSet<int> EditedTiles = new();

    /// Há edições de relevo ainda não gravadas no banco?
    public bool HasEdits => EditedTiles.Count > 0;
    private int EditTilesAcross => (Size.X + EditTileSize - 1) / EditTileSize;

    private Image? _heightImg;
    private Image? _riverImg;
    private int _rowTop = int.MaxValue;  // faixa de linhas mexidas desde o último HeightImage()
    private int _rowBottom = -1;

    // Os 8 vizinhos (dx, dy) e o passo de cada um em pixels (diagonal = √2).
    internal static readonly (int Dx, int Dy, double Step)[] Neighbors =
    {
        (-1, -1, 1.414), (0, -1, 1.0), (1, -1, 1.414), (-1, 0, 1.0),
        (1, 0, 1.0), (-1, 1, 1.414), (0, 1, 1.0), (1, 1, 1.414),
    };

    /// Copia a altitude (Image FORMAT_RF) para a memória do núcleo; a imagem passa a ser a que vai para a GPU.
    public void Setup(Image height)
    {
        if (height.GetFormat() != Image.Format.Rf)
            throw new ArgumentException($"altitude deveria ser FORMAT_RF, veio {height.GetFormat()}");
        Size = height.GetSize();
        EditedTiles.Clear();
        _base.Clear();
        _rowTop = int.MaxValue;
        _rowBottom = -1;
        Dirty = RiversDirty = false;
        H = new float[Size.X * Size.Y];
        Buffer.BlockCopy(height.GetData(), 0, H, 0, H.Length * sizeof(float));
        R = new byte[H.Length];
        _origSea = new bool[H.Length];
        for (int i = 0; i < H.Length; i++) _origSea[i] = H[i] < 0f;
        _heightImg = height;
        _riverImg = Image.CreateFromData(Size.X, Size.Y, false, Image.Format.R8, R);
    }

    private bool[] _origSea = [];  // o mar do Gleba (antes das edições): os mapas de imagem não sabem da costa nova

    /// Onde a água mudou desde o Gleba (costa e lagos), para os mapas de imagem (clima, satélite, solos...) seguirem a edição: R8, 255 =
    /// virou terra (inclusive lago seco), 128 = virou água (inclusive lago pintado), 0 = como no Gleba. Calculado junto da costa.
    public Image CoastChangeImage()
    {
        var b = new byte[H.Length];
        for (int i = 0; i < H.Length; i++)
        {
            bool was = _origSea[i] || (_lake != null && _lake[i]);
            bool now = Water(i);
            if (was != now) b[i] = now ? (byte)128 : (byte)255;
        }
        return Image.CreateFromData(Size.X, Size.Y, false, Image.Format.R8, b);
    }

    /// A imagem da altitude, atualizada com as edições (a mesma instância sempre: a textura do globo a usa).
    /// Só a faixa de linhas mexidas é copiada (uma pincelada de 1000 km: ~2 MiB em vez de 32).
    public Image HeightImage()
    {
        if (_rowBottom >= _rowTop)
        {
            int rows = _rowBottom - _rowTop + 1;
            var band = new byte[rows * Size.X * sizeof(float)];
            Buffer.BlockCopy(H, _rowTop * Size.X * sizeof(float), band, 0, band.Length);
            var img = Image.CreateFromData(Size.X, rows, false, Image.Format.Rf, band);
            _heightImg!.BlitRect(img, new Rect2I(0, 0, Size.X, rows), new Vector2I(0, _rowTop));
            _rowTop = int.MaxValue;
            _rowBottom = -1;
        }
        return _heightImg!;
    }

    /// A imagem dos rios (R8), atualizada com as edições.
    public Image RiversImage()
    {
        _riverImg!.SetData(Size.X, Size.Y, false, Image.Format.R8, R);
        return _riverImg;
    }

    public float GetH(int idx) => H[idx];

    public void SetH(int idx, float meters)
    {
        MarkEditedTile(idx);  // antes de mudar: guarda o Gleba do bloco
        H[idx] = meters;
        MarkHeightRows(idx / Size.X, idx / Size.X);
    }

    private void MarkHeightRows(int top, int bottom)
    {
        _rowTop = Math.Min(_rowTop, top);
        _rowBottom = Math.Max(_rowBottom, bottom);
        Dirty = true;
    }

    private void MarkEditedTile(int index)
    {
        int tile = index / Size.X / EditTileSize * EditTilesAcross + index % Size.X / EditTileSize;
        if (EditedTiles.Add(tile)) KeepBase(tile);
    }

    // O Gleba de cada bloco que já teve edição, guardado antes da primeira mudança: a consulta a uma data anterior à primeira versão
    // do bloco volta a ele. Só os blocos editados (20 KiB cada), não o mapa inteiro.
    private readonly Dictionary<int, byte[]> _base = new();

    internal void KeepBase(int tile) => _base.TryAdd(tile, PackEditedTile(tile));

    internal byte[] BaseTile(int tile) => _base[tile];

    private Rect2I EditTileRect(int tile)
    {
        int x = tile % EditTilesAcross * EditTileSize, y = tile / EditTilesAcross * EditTileSize;
        return new Rect2I(x, y, Math.Min(EditTileSize, Size.X - x), Math.Min(EditTileSize, Size.Y - y));
    }

    internal bool ValidEditedTile(int tile, byte[] data) =>
        tile >= 0 && tile / EditTilesAcross <= (Size.Y - 1) / EditTileSize &&
        data.Length == EditTileRect(tile).Size.X * EditTileRect(tile).Size.Y * (sizeof(float) + 1);

    // Cada linha contém as altitudes float32 seguidas da intensidade dos rios editados.
    internal byte[] PackEditedTile(int tile)
    {
        var rect = EditTileRect(tile);
        int width = rect.Size.X, stride = width * (sizeof(float) + 1);
        var data = new byte[rect.Size.Y * stride];
        for (int y = 0; y < rect.Size.Y; y++)
        {
            int cell = (rect.Position.Y + y) * Size.X + rect.Position.X;
            Buffer.BlockCopy(H, cell * sizeof(float), data, y * stride, width * sizeof(float));
            Buffer.BlockCopy(R, cell, data, y * stride + width * sizeof(float), width);
        }
        return data;
    }

    internal void RestoreEditedTile(int tile, byte[] data)
    {
        var rect = EditTileRect(tile);
        int width = rect.Size.X, stride = width * (sizeof(float) + 1);
        for (int y = 0; y < rect.Size.Y; y++)
        {
            int cell = (rect.Position.Y + y) * Size.X + rect.Position.X;
            Buffer.BlockCopy(data, y * stride, H, cell * sizeof(float), width * sizeof(float));
            Buffer.BlockCopy(data, y * stride + width * sizeof(float), R, cell, width);
        }
        MarkHeightRows(rect.Position.Y, rect.End.Y - 1);
        RiversDirty = true;
    }

    public float HeightAt(Vector3 n) => H[PixelOf(n)];

    /// O contorno irregular de uma área de km2 em volta de n, sempre o mesmo para o mesmo lugar. Para na margem: o que está em terra não
    /// entra na água, nem o contrário. shortcut: o pedaço cortado pela margem não é compensado do outro lado; ali o desenho é menor que o número.
    public Vector3[] Outline(Vector3 n, double km2)
    {
        n = n.Normalized();
        var u = n.Cross(Math.Abs(n.Y) < 0.99f ? Vector3.Up : Vector3.Right).Normalized();
        var v = n.Cross(u);
        double radius = Math.Sqrt(km2 / Math.PI) / EvronGeo.RadiusKm;
        double seed = Math.Abs(n.X * 127.1 + n.Y * 311.7 + n.Z * 74.7) * 10;
        bool water = Water(PixelOf(n));
        var ring = new Vector3[40];
        for (int i = 0; i < ring.Length; i++)
        {
            double t = Math.Tau * i / ring.Length;
            double a = radius * (1 + 0.24 * Math.Cos(2 * t + seed) + 0.13 * Math.Cos(3 * t + 2.3 * seed) + 0.08 * Math.Cos(5 * t + 3.7 * seed) + 0.05 * Math.Cos(8 * t + 5.1 * seed));
            var side = u * (float)Math.Cos(t) + v * (float)Math.Sin(t);
            ring[i] = n;
            int steps = Math.Max(6, (int)(a * EvronGeo.RadiusKm / 8));  // passos de até ~8 km, menos que um pixel do mapa
            for (int k = 1; k <= steps; k++)
            {
                double b = a * k / steps;
                var p = n * (float)Math.Cos(b) + side * (float)Math.Sin(b);
                if (Water(PixelOf(p)) != water) break;
                ring[i] = p;
            }
        }
        return ring;
    }

    // ---- costa (para o mapa político) ----

    public const float CoastMaxKm = 80f;  // até onde a distância à costa interessa (o halo e os anéis vão até ~40 km)
    private bool[]? _lake;  // lagos do Gleba: água acima do nível do mar; fixos (a edição de altura não os move)

    /// Os lagos do Gleba ("Waterbodies.png": cinza 30 = oceano, cinza 80 = terra, as outras cores são lagos). Outro tamanho é recusado (false).
    public bool SetLakes(Image waterbodies)
    {
        if (waterbodies == null || waterbodies.GetSize() != Size) return false;
        var img = (Image)waterbodies.Duplicate();
        img.Convert(Image.Format.Rgb8);
        var rgb = img.GetData();
        _lake = new bool[H.Length];
        for (int i = 0; i < H.Length; i++)
        {
            int r = rgb[3 * i], g = rgb[3 * i + 1], b = rgb[3 * i + 2];
            _lake[i] = !(r == g && g == b && (r == 30 || r == 80));
        }
        return true;
    }

    /// As edições dos lagos (camada pintada "lago"): 1 = lago, 2 = seco, 0 = como no Gleba. null = nenhuma.
    public Territory? LakeEdits { get; set; }
    public const int LakeAdded = 1, LakeRemoved = 2;

    /// Lago no pixel: o do Gleba, com as edições por cima.
    public bool IsLake(int p) => LakeEdits?.Get(p) switch
    {
        LakeAdded => true,
        LakeRemoved => false,
        _ => _lake != null && _lake[p],
    };

    /// Água no pixel: mar (altitude abaixo de 0) ou lago.
    internal bool Water(int p) => H[p] < 0f || IsLake(p);

    /// A costa para o mapa político, RGH (meia precisão): R = distância com sinal até a costa em km (+ terra, − água,
    /// até ±CoastMaxKm), G = 1 em lago. A costa é um traçado em linhas (TraceCoast) pela altitude, esticado para sumir a
    /// escada da grade; perto dele a distância é exata, e o zero entre os pixels segue a linha no zoom. Longe, chanfro.
    public Image? CoastImage()
    {
        try { return CoastImageCore(); }
        catch (Exception e) when (e is OutOfMemoryException || (e is AggregateException a && a.InnerException is OutOfMemoryException))
        {
            GC.Collect();  // ~200 MB de arrays temporários: sem RAM, devolve null e quem chama mantém a costa anterior
            GD.PushWarning("CoastImage: sem memória; a costa anterior foi mantida.");
            return null;
        }
    }

    Image CoastImageCore()
    {
        int w = Size.X, h = Size.Y, n = w * h;
        double dyKm = Math.PI * EvronGeo.RadiusKm / h;
        var dx = new float[h];
        var diag = new float[h];  // entre a linha y e a y−1
        for (int y = 0; y < h; y++)
        {
            double c = Math.Max(Math.Cos(Math.PI * (0.5 - (y + 0.5) / h)), 0.01);
            dx[y] = (float)(c * 2 * Math.PI * EvronGeo.RadiusKm / w);
            double cm = Math.Max(Math.Cos(Math.PI * (0.5 - (double)y / h)), 0.01) * 2 * Math.PI * EvronGeo.RadiusKm / w;
            diag[y] = (float)Math.Sqrt(cm * cm + dyKm * dyKm);
        }
        var water = new bool[n];
        for (int i = 0; i < n; i++) water[i] = Water(i);
        float dy = (float)dyKm;
        // Uma varredura de ida e uma de volta; as colunas x de x0 até x1 (exclusive), andando em volta da longitude.
        void Sweep(float[] d, int x0, int x1)
        {
            int cols = ((x1 - x0) % w + w) % w;
            if (cols == 0) cols = w;
            for (int y = 0; y < h; y++)
            {
                int row = y * w, up = row - w;
                float sx = dx[y], sd = diag[y];
                for (int c = 0, x = x0; c < cols; c++, x = x == w - 1 ? 0 : x + 1)
                {
                    int xl = x == 0 ? w - 1 : x - 1, xr = x == w - 1 ? 0 : x + 1;
                    float v = Math.Min(d[row + x], d[row + xl] + sx);
                    if (y > 0) v = Math.Min(v, Math.Min(d[up + x] + dy, Math.Min(d[up + xl], d[up + xr]) + sd));
                    d[row + x] = v;
                }
            }
            int last = (x0 + cols - 1) % w;
            for (int y = h - 1; y >= 0; y--)
            {
                int row = y * w, down = row + w;
                float sx = dx[y], sd = y < h - 1 ? diag[y + 1] : 0f;
                for (int c = 0, x = last; c < cols; c++, x = x == 0 ? w - 1 : x - 1)
                {
                    int xl = x == 0 ? w - 1 : x - 1, xr = x == w - 1 ? 0 : x + 1;
                    float v = Math.Min(d[row + x], d[row + xr] + sx);
                    if (y < h - 1) v = Math.Min(v, Math.Min(d[down + x] + dy, Math.Min(d[down + xl], d[down + xr]) + sd));
                    d[row + x] = v;
                }
            }
        }
        float[] Chamfer(bool sourceIsWater)
        {
            var d = new float[n];
            for (int i = 0; i < n; i++) d[i] = water[i] == sourceIsWater ? 0f : CoastMaxKm;
            Sweep(d, 0, w);
            // A volta na longitude 180°: o que atravessa a emenda só chega numa segunda varredura, e só a faixa em volta dela pode mudar.
            int band = Math.Min(w / 2 - 1, (int)Math.Ceiling(CoastMaxKm / dx[h / 20]) + 2);  // largura do pixel a ~81° (mais perto do polo, aproximada)
            Sweep(d, w - band, band);
            return d;
        }
        float[] toWater = null!, toLand = null!;
        System.Threading.Tasks.Parallel.Invoke(() => toWater = Chamfer(true), () => toLand = Chamfer(false));
        // Longe da costa vale o chanfro, que mede de centro a centro (meio pixel a mais que a distância até a costa).
        // Perto dela, a distância exata até o traçado.
        var dist = toWater;  // no mesmo vetor: menos 33 MB de pico
        float half = 0.5f * dy;
        for (int i = 0; i < n; i++)
        {
            float d = water[i] ? toLand[i] : dist[i];
            if (d < CoastMaxKm) d = Math.Max(d - half, 0f);
            dist[i] = water[i] ? -d : d;
        }
        var near = toLand;   // já não é preciso: passa a guardar a distância ao traçado
        Array.Fill(near, float.MaxValue);
        NearestOnCoast(TraceCoast(water), near, dx, dy);
        for (int i = 0; i < n; i++)
            if (near[i] != float.MaxValue) dist[i] = water[i] ? -near[i] : near[i];

        ushort one = BitConverter.HalfToUInt16Bits((Half)1f), zero = BitConverter.HalfToUInt16Bits((Half)0f);
        var data = new byte[n * 4];  // escrito direto como ushort (RGH): sem cópia intermediária de 33 MB
        System.Threading.Tasks.Parallel.For(0, h, y =>
        {
            var halves = System.Runtime.InteropServices.MemoryMarshal.Cast<byte, ushort>(data.AsSpan());
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                halves[2 * i] = BitConverter.HalfToUInt16Bits((Half)Math.Clamp(dist[i], -CoastMaxKm, CoastMaxKm));
                halves[2 * i + 1] = IsLake(i) && H[i] >= 0f ? one : zero;
            }
        });
        return Image.CreateFromData(w, h, false, Image.Format.Rgh, data);
    }

    /// Um ponto do traçado da costa: fica na aresta entre dois centros de pixel vizinhos, um em terra e outro na água.
    private struct CoastPoint
    {
        public float X, Y;            // em pixels, com o centro do pixel (i, j) em (i, j)
        public float Fixed, Min;      // a coordenada presa da aresta e o começo do trecho em que a outra anda
        public bool Vertical;         // aresta entre linhas (anda em Y) ou entre colunas (anda em X)
        public int A, B;              // os vizinhos no traçado (-1 = nenhum)
    }

    /// A costa como linhas: onde a altitude cruza o nível do mar entre dois pixels, depois esticadas para sumir a
    /// escada da grade. Cada ponto só anda na própria aresta, então nenhum pixel troca de lado.
    private List<CoastPoint> TraceCoast(bool[] water)
    {
        int w = Size.X, h = Size.Y;
        var points = new List<CoastPoint>();
        var index = new Dictionary<int, int>();  // aresta (2·pixel + vertical) -> ponto

        int Point(int x, int y, bool vertical)
        {
            int p = y * w + x, edge = 2 * p + (vertical ? 1 : 0);
            if (index.TryGetValue(edge, out int k)) return k;
            int q = vertical ? p + w : y * w + (x + 1) % w;
            // Onde o nível do mar cai entre os dois. Lago (água acima de 0) não tem como dizer: no meio.
            float land = H[water[p] ? q : p], sea = H[water[p] ? p : q];
            float t = land >= 0f && sea < 0f ? land / (land - sea) : 0.5f;  // a partir do lado de terra
            t = Math.Clamp(water[p] ? 1f - t : t, 0.02f, 0.98f);
            points.Add(new CoastPoint
            {
                X = vertical ? x : x + t, Y = vertical ? y + t : y, Vertical = vertical,
                Fixed = vertical ? x : y, Min = vertical ? y : x, A = -1, B = -1,
            });
            index[edge] = points.Count - 1;
            return points.Count - 1;
        }

        void Link(int a, int b)
        {
            var pa = points[a];
            if (pa.A < 0) pa.A = b; else pa.B = b;
            points[a] = pa;
            var pb = points[b];
            if (pb.A < 0) pb.A = a; else pb.B = a;
            points[b] = pb;
        }

        // Marching squares: cada quadrado de 4 centros liga as arestas em que a terra vira água.
        Span<int> cut = stackalloc int[4];
        for (int y = 0; y < h - 1; y++)
            for (int x = 0; x < w; x++)
            {
                int xr = (x + 1) % w;
                bool a = water[y * w + x], b = water[y * w + xr], c = water[(y + 1) * w + xr], d = water[(y + 1) * w + x];
                if (a == b && b == c && c == d) continue;
                int count = 0;
                if (a != b) cut[count++] = Point(x, y, false);      // cima
                if (b != c) cut[count++] = Point(xr, y, true);      // direita
                if (c != d) cut[count++] = Point(x, y + 1, false);  // baixo
                if (d != a) cut[count++] = Point(x, y, true);       // esquerda
                if (count == 2) Link(cut[0], cut[1]);
                else
                {
                    // Terra em diagonal: a altura média decide se ela se liga (ou a água).
                    bool joinLand = H[y * w + x] + H[y * w + xr] + H[(y + 1) * w + xr] + H[(y + 1) * w + x] >= 0f;
                    if (joinLand == !a) { Link(cut[0], cut[1]); Link(cut[2], cut[3]); }
                    else { Link(cut[3], cut[0]); Link(cut[1], cut[2]); }
                }
            }

        // Estica: cada ponto vai para a média dos vizinhos, sem sair da sua aresta. Um degrau longo vira uma reta.
        // Coordenada que anda (u) e a fixa em vetores soltos: 40 passos sobre centenas de milhares de pontos.
        int count2 = points.Count;
        var all = points.ToArray();
        var u = new float[count2];
        for (int k = 0; k < count2; k++) u[k] = all[k].Vertical ? all[k].Y : all[k].X;
        var next = new float[count2];
        var chunks = System.Collections.Concurrent.Partitioner.Create(0, Math.Max(count2, 1));
        for (int pass = 0; pass < 40; pass++)
        {
            System.Threading.Tasks.Parallel.ForEach(chunks, range =>
            {
                for (int k = range.Item1; k < Math.Min(range.Item2, count2); k++)
                {
                    ref readonly var p = ref all[k];
                    float now = u[k];
                    if (p.A >= 0 && p.B >= 0)
                    {
                        ref readonly var a = ref all[p.A];
                        ref readonly var b = ref all[p.B];
                        float ua = a.Vertical == p.Vertical ? u[p.A] : p.Vertical ? a.Y : a.X;
                        float ub = b.Vertical == p.Vertical ? u[p.B] : p.Vertical ? b.Y : b.X;
                        float mean = p.Vertical ? 0.5f * (ua + ub) : now + 0.5f * (WrapColumns(ua - now) + WrapColumns(ub - now));
                        now = Math.Clamp(0.5f * (now + mean), p.Min + 0.02f, p.Min + 0.98f);
                    }
                    next[k] = now;
                }
            });
            (u, next) = (next, u);
        }
        for (int k = 0; k < count2; k++)
        {
            var p = points[k];
            if (p.Vertical) p.Y = u[k]; else p.X = u[k];
            points[k] = p;
        }
        return points;
    }

    private float WrapColumns(float d) => d - MathF.Round(d / Size.X) * Size.X;

    /// Para os pixels a até 3 linhas do traçado, a distância (km) ao trecho mais próximo.
    private void NearestOnCoast(List<CoastPoint> points, float[] near, float[] dx, float dy)
    {
        int w = Size.X, h = Size.Y;
        const int Reach = 3, Band = 32;
        var bands = new List<int>[h / Band + 1];
        for (int k = 0; k < bands.Length; k++) bands[k] = new List<int>();
        for (int k = 0; k < points.Count; k++) bands[(int)points[k].Y / Band].Add(k);
        for (int parity = 0; parity < 2; parity++)
            System.Threading.Tasks.Parallel.For(0, (bands.Length - parity + 1) / 2, half =>
            {
                foreach (int k in bands[2 * half + parity]) Splat(k);
            });

        void Splat(int k)
        {
            var a = points[k];
            for (int side = 0; side < 2; side++)
            {
                int other = side == 0 ? a.A : a.B;
                if (other <= k) continue;  // cada trecho uma vez (e -1 = ponta solta no polo)
                var b = points[other];
                float bx = a.X + WrapColumns(b.X - a.X), by = b.Y;
                int y0 = Math.Max((int)Math.Floor(Math.Min(a.Y, by)) - Reach, 0);
                int y1 = Math.Min((int)Math.Ceiling(Math.Max(a.Y, by)) + Reach, h - 1);
                for (int y = y0; y <= y1; y++)
                {
                    float sx = dx[y];
                    int across = Math.Min((int)Math.Ceiling(Reach * dy / sx), 64);  // perto dos polos as colunas se apertam
                    int x0 = (int)Math.Floor(Math.Min(a.X, bx)) - across, x1 = (int)Math.Ceiling(Math.Max(a.X, bx)) + across;
                    float ex = (bx - a.X) * sx, ey = (by - a.Y) * dy, length = ex * ex + ey * ey;
                    for (int x = x0; x <= x1; x++)
                    {
                        float px = (x - a.X) * sx, py = (y - a.Y) * dy;
                        float t = length > 0f ? Math.Clamp((px * ex + py * ey) / length, 0f, 1f) : 0f;
                        float d = MathF.Sqrt((px - t * ex) * (px - t * ex) + (py - t * ey) * (py - t * ey));
                        int i = y * w + ((x % w) + w) % w;
                        if (d < near[i]) near[i] = d;
                    }
                }
            }
        }
    }

    public float GetRiver(int idx) => R[idx] / 255f;

    public void SetRiver(int idx, float value)
    {
        SetRiverByte(idx, (byte)Math.Round(Math.Clamp(value, 0f, 1f) * 255f));
    }

    internal void SetRiverByte(int idx, byte value)
    {
        if (R[idx] == value) return;
        MarkEditedTile(idx);
        R[idx] = value;
        RiversDirty = true;
    }

    /// Índice do pixel que contém a direção n.
    public int PixelOf(Vector3 n)
    {
        var (lat, lon) = EvronGeo.LatLon(n);
        int x = Mod((int)Math.Floor((lon / 360.0 + 0.5) * Size.X), Size.X);
        int y = Math.Clamp((int)Math.Floor((0.5 - lat / 180.0) * Size.Y), 0, Size.Y - 1);
        return y * Size.X + x;
    }

    /// Direção na esfera do centro do pixel idx.
    public Vector3 DirOf(int idx)
    {
        int x = idx % Size.X, y = idx / Size.X;
        return EvronGeo.Dir(90.0 - (y + 0.5) * 180.0 / Size.Y, ((x + 0.5) / Size.X - 0.5) * 360.0);
    }

    /// Os pixels a menos de radiusKm (pela superfície) da direção n, com o peso do pincel, para o GDScript:
    /// [PackedInt32Array índices, PackedFloat32Array pesos].
    public Godot.Collections.Array Disk(Vector3 n, float radiusKm)
    {
        var idx = new List<int>();
        var w = new List<float>();
        DiskInto(n, radiusKm, idx, w);
        return new Godot.Collections.Array { idx.ToArray(), w.ToArray() };
    }

    /// O disco do pincel: peso 1 no centro e 0 na borda, sem degrau ((1 − (d/r)²)²). Dá a volta na longitude 180°
    /// e passa pelos polos.
    internal void DiskInto(Vector3 n, double radiusKm, List<int> idx, List<float> weight)
    {
        idx.Clear();
        weight.Clear();
        double a = radiusKm / EvronGeo.RadiusKm;  // raio angular (rad)
        var (latDeg, lonDeg) = EvronGeo.LatLon(n);
        double lat0 = latDeg * Math.PI / 180.0;
        int yTop = Math.Clamp((int)Math.Floor((0.5 - (lat0 + a) / Math.PI) * Size.Y), 0, Size.Y - 1);
        int yBottom = Math.Clamp((int)Math.Floor((0.5 - (lat0 - a) / Math.PI) * Size.Y), 0, Size.Y - 1);
        double xc = (lonDeg / 360.0 + 0.5) * Size.X;
        double cosA = Math.Cos(a);
        for (int y = yTop; y <= yBottom; y++)
        {
            double lat = Math.PI * (0.5 - (y + 0.5) / Size.Y);
            // Meia largura em longitude do disco nesta linha (lei dos cossenos); perto do polo, a linha inteira.
            double c = (cosA - Math.Sin(lat) * Math.Sin(lat0)) / Math.Max(Math.Cos(lat) * Math.Cos(lat0), 1e-9);
            if (c > 1.0)
                continue;
            double halfLon = c < -1.0 ? Math.PI : Math.Acos(c);
            int nPx = Math.Min((int)Math.Ceiling(halfLon / Math.Tau * Size.X) + 1, Size.X / 2);
            for (int k = -nPx; k <= nPx; k++)
            {
                int x = Mod((int)Math.Floor(xc) + k, Size.X);
                var p = EvronGeo.Dir(lat * 180.0 / Math.PI, ((x + 0.5) / Size.X - 0.5) * 360.0);
                double d = EvronGeo.Angle(p, n) / a;
                if (d < 1.0)
                {
                    idx.Add(y * Size.X + x);
                    weight.Add((float)((1.0 - d * d) * (1.0 - d * d)));
                }
            }
        }
    }

    /// O vizinho (dx, dy) do pixel p, com a volta na longitude; −1 fora do mapa (acima do polo).
    internal int Neighbor(int p, int dx, int dy)
    {
        int y = p / Size.X + dy;
        if (y < 0 || y >= Size.Y)
            return -1;
        return y * Size.X + Mod(p % Size.X + dx, Size.X);
    }

    /// Para onde a água escoa (D8): o vizinho de maior declive descendo, ou −1 (poço). height dá a altura a usar.
    internal int Steepest(int p, Func<int, double> height, out double drop)
    {
        double h = height(p);
        int best = -1;
        drop = 0.0;
        foreach (var (dx, dy, step) in Neighbors)
        {
            int q = Neighbor(p, dx, dy);
            if (q < 0)
                continue;
            double dd = (h - height(q)) / step;
            if (dd > drop)
            {
                drop = dd;
                best = q;
            }
        }
        return best;
    }

    /// Média das alturas num quadrado (2r+1)² em volta de um pixel, com a volta na longitude. Em double: nos platôs
    /// planos do Gleba as médias diferem por pouco, e arredondar para float mudaria o rumo da água.
    internal double NeighborMean(int idx, int r = 1)
    {
        int x = idx % Size.X, y = idx / Size.X;
        double s = 0.0;
        int count = 0;
        for (int dy = -r; dy <= r; dy++)
        {
            int yy = y + dy;
            if (yy < 0 || yy >= Size.Y)
                continue;
            for (int dx = -r; dx <= r; dx++)
            {
                s += H[yy * Size.X + Mod(x + dx, Size.X)];
                count++;
            }
        }
        return s / count;
    }

    internal static int Mod(int a, int m) => ((a % m) + m) % m;
}
