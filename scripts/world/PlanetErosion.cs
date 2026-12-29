using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Numerics;
using System.Threading.Tasks;

namespace Evron;

/// Gerador de planetas, fase 2: erosão por rios sobre o relevo da fase 1, lagos e captação.
/// Cada passo enche as depressões (Priority-Flood, Barnes 2014), acha para onde cada ponto escorre, soma a área que
/// passa por ele e entalha pela lei de potência da corrente, no esquema implícito de Braun e Willett (2013).
/// A água de cada ponto vem do clima (Water). shortcut: toda bacia sai no mar, e uma depressão num deserto ainda vira lago.
internal sealed class PlanetErosion
{
    private const int Steps = 40;
    private const float K = 0.035f;            // força do entalhe por passo (vezes raiz da área / distância)
    private const float Rise = 0.45f;          // quanto do soerguimento volta durante a erosão, para a serra não só achatar
    private const float MaxSlope = 140f;       // m por km: encosta mais íngreme que isso desmorona
    private const float SeaKm2 = 100_000f;     // água abaixo de 0 menor que isto no interior não é mar
    private const float LakeMinKm2 = 600f, LakeMinDepth = 25f;

    public readonly float[] Z;                 // altitude (m)
    public readonly bool[] Sea, Lake;
    public readonly int[] Receiver;            // para onde cada ponto de terra escorre
    public readonly double[] Area;             // km² que passam pelo ponto
    public readonly double[] Flow;             // a água que passa: os km² pesados pelo que cada um escoa
    private float[] _water;                    // quanto cada ponto escoa (1 = a média da terra; null = todos iguais)
    public readonly List<int> Lakes = new();   // um ponto de cada lago

    private readonly int _w, _h;
    private readonly float[] _filled;
    private readonly int[] _order;             // da foz para a nascente
    private int _count;
    private readonly double[] _rowArea;
    private readonly float[] _dx;              // km entre colunas, por linha
    private readonly float _dy, _down;
    private readonly float[] _side, _diagonal;  // km até o vizinho ao lado e na diagonal, por linha
    private int[] _coast;                       // o mar que encosta em terra: de onde o enchimento parte (não muda)
    private readonly bool[] _seen;              // rascunho do enchimento, reaproveitado a cada passo
    private readonly Queue<int> _pit = new();
    private readonly RadixHeap _heap = new();

    public PlanetErosion(float[] z, int width, float[] water = null)
    {
        _water = water;
        _w = width;
        _h = width / 2;
        Z = z;
        int n = z.Length;
        Sea = new bool[n];
        Lake = new bool[n];
        Receiver = new int[n];
        Area = new double[n];
        Flow = new double[n];
        _filled = new float[n];
        _order = new int[n];
        _rowArea = new double[_h];
        _dx = new float[_h];
        _dy = (float)(Math.PI * 6371.0 / _h);
        _down = MathF.Sqrt(_dy * _dy);
        _side = new float[_h];
        _diagonal = new float[_h];
        _seen = new bool[n];
        for (int y = 0; y < _h; y++)
        {
            double c = Math.Cos(Math.PI * (0.5 - (y + 0.5) / _h));
            _dx[y] = (float)(2.0 * Math.PI * 6371.0 * c / _w);
            _rowArea[y] = (double)_dx[y] * _dy;
            _side[y] = MathF.Sqrt(_dx[y] * _dx[y]);
            _diagonal[y] = MathF.Sqrt(_dx[y] * _dx[y] + _dy * _dy);
        }
        FindSea();
    }

    public double CellArea(int i) => _rowArea[i / _w];

    /// Os vizinhos (a longitude dá a volta) e a distância a cada um, já calculada por linha.
    private int Neighbors(int i, Span<int> near, Span<float> km)
    {
        int x = i % _w, y = i / _w, count = 0, west = x == 0 ? _w - 1 : x - 1, east = x == _w - 1 ? 0 : x + 1;
        float side = _side[y], diagonal = _diagonal[y];
        for (int ny = Math.Max(y - 1, 0); ny <= Math.Min(y + 1, _h - 1); ny++)
        {
            int row = ny * _w;
            bool same = ny == y;
            near[count] = row + west; km[count++] = same ? side : diagonal;
            if (!same) { near[count] = row + x; km[count++] = _down; }
            near[count] = row + east; km[count++] = same ? side : diagonal;
        }
        return count;
    }

    /// Mar é a água abaixo de 0 em manchas grandes; as poças pequenas do interior viram terra baixa (e talvez lago).
    private void FindSea()
    {
        var seen = new bool[Z.Length];
        var group = new List<int>();
        Span<int> near = stackalloc int[8];
        Span<float> km = stackalloc float[8];
        for (int start = 0; start < Z.Length; start++)
        {
            if (seen[start] || Z[start] >= 0f) continue;
            group.Clear();
            group.Add(start);
            seen[start] = true;
            double area = 0;
            for (int k = 0; k < group.Count; k++)
            {
                int i = group[k];
                area += CellArea(i);
                int c = Neighbors(i, near, km);
                for (int m = 0; m < c; m++)
                    if (!seen[near[m]] && Z[near[m]] < 0f) { seen[near[m]] = true; group.Add(near[m]); }
            }
            foreach (int i in group)
                if (area >= SeaKm2) Sea[i] = true;
                else Z[i] = 1f;
        }
        var coast = new List<int>();
        for (int i = 0; i < Z.Length; i++)
        {
            if (!Sea[i]) continue;
            int c = Neighbors(i, near, km);
            for (int m = 0; m < c; m++)
                if (!Sea[near[m]]) { coast.Add(i); break; }
        }
        _coast = coast.ToArray();
    }

    // O mar entra como nível 0: com a profundidade real, os rios cavariam a costa.
    private float Level(int i) => Sea[i] ? 0f : Z[i];

    /// Enche as depressões a partir do mar. Cada ponto cheio fica um fio acima de quem o alcançou, então todos têm
    /// saída. Empates pela posição: o resultado não depende da ordem interna da fila.
    private void Flood(int[] parent)
    {
        var (heap, pit, seen) = (_heap, _pit, _seen);
        heap.Clear();
        Sea.CopyTo(seen, 0);  // o mar já está no nível 0 (_filled nunca muda nele)
        Span<int> near = stackalloc int[8];
        Span<float> km = stackalloc float[8];
        ulong Key(int i) => (ulong)BitConverter.SingleToUInt32Bits(_filled[i]) << 32 | (uint)i;
        _count = 0;
        foreach (int i in _coast) heap.Push(Key(i));
        while (heap.Count > 0 || pit.Count > 0)
        {
            int i = pit.Count > 0 && (heap.Count == 0 || Key(pit.Peek()) <= heap.Min) ? pit.Dequeue() : (int)(uint)heap.Pop();
            if (!Sea[i]) _order[_count++] = i;
            int c = Neighbors(i, near, km);
            for (int m = 0; m < c; m++)
            {
                int j = near[m];
                if (seen[j]) continue;
                seen[j] = true;
                parent[j] = i;
                float up = MathF.BitIncrement(_filled[i]);
                if (Z[j] <= up) { _filled[j] = up; pit.Enqueue(j); }
                else { _filled[j] = Z[j]; heap.Push(Key(j)); }
            }
        }
    }

    /// Para onde escorre (a descida mais íngreme, com um sorteio fixo por vizinho para os rios não saírem em linhas
    /// retas da grade) e quanta área passa em cada ponto.
    private void Drain()
    {
        Flood(Receiver);
        // Cada ponto só escreve em si mesmo: pode ir em paralelo. A soma abaixo fica em ordem, para dar o mesmo número.
        if (_count > 0)
            Parallel.ForEach(Partitioner.Create(0, _count), range =>
            {
                Span<int> near = stackalloc int[8];
                Span<float> km = stackalloc float[8];
                for (int k = range.Item1; k < range.Item2; k++)
                {
                    int i = _order[k], c = Neighbors(i, near, km);
                    float best = 0f;
                    for (int m = 0; m < c; m++)
                    {
                        uint mix = (uint)i * 2654435761u ^ (uint)near[m] * 2246822519u;
                        mix = (mix ^ (mix >> 15)) * 2246822519u;
                        float slope = (_filled[i] - _filled[near[m]]) / km[m] * (0.6f + 0.8f * (mix >> 24) / 255f);
                        if (slope > best) { best = slope; Receiver[i] = near[m]; }
                    }
                    Area[i] = CellArea(i);
                    Flow[i] = Area[i] * (_water == null ? 1f : _water[i]);
                }
            });
        for (int k = _count - 1; k >= 0; k--)
        {
            int i = _order[k], r = Receiver[i];
            if (Sea[r]) continue;
            Area[r] += Area[i];
            Flow[r] += Flow[i];
        }
    }

    private float Distance(int i, int j)
    {
        int y = i / _w, dx = Math.Abs(i % _w - j % _w);
        dx = Math.Min(dx, _w - dx);
        float ex = dx * _dx[y], ey = (j / _w - y) * _dy;
        return MathF.Sqrt(ex * ex + ey * ey);
    }

    /// report: chamada antes de cada passo com a fração feita; devolver false para (o gerador foi cancelado).
    public void Run(float[] uplift, float[] dig, Func<int, int, bool> report = null)
    {
        for (int step = 0; step < Steps; step++)
        {
            if (report != null && !report(step, Steps)) return;
            Drain();
            for (int k = 0; k < _count; k++)  // da foz para a nascente: quem recebe já desceu
            {
                int i = _order[k], r = Receiver[i];
                // Perto do teto a serra já não sobe: sem isso os picos viram mesas achatadas.
                float z = Z[i] + uplift[i] * Rise / Steps * Math.Clamp(1f - Z[i] / 7000f, 0f, 1f);
                if (_filled[i] > Z[i] + 0.5f) { Z[i] = z + 0.04f * (_filled[i] - Z[i]); continue; }  // depressão: assoreia
                // Junto dos polos as colunas quase se tocam: sem um piso, a encosta máxima aplainaria as linhas em riscos.
                float km = MathF.Max(Distance(i, r), 0.5f * _dy), below = Level(r);
                if (z > below)
                {
                    float f = K * MathF.Sqrt((float)Flow[i]) / km;
                    z = MathF.Min((z + f * below) / (1f + f), below + MaxSlope * km);
                }
                Z[i] = MathF.Max(z, 0.5f);
            }
        }
        for (int i = 0; i < Z.Length; i++)  // depois do último entalhe, senão a erosão desfaria as bacias
            if (!Sea[i] && dig[i] > 0f) Z[i] = MathF.Max(Z[i] - dig[i], 0.5f);
        KeepLakes();
        Drain();
    }

    /// Refaz só a água que passa, com o clima do relevo pronto (o relevo não muda).
    public void Redrain(float[] water)
    {
        _water = water;
        Drain();
    }

    /// Só os lagos grandes e fundos ficam; o resto das depressões é aterrado, para nenhum rio morrer nelas.
    private void KeepLakes()
    {
        Flood(Receiver);
        var seen = new bool[Z.Length];
        var group = new List<int>();
        Span<int> near = stackalloc int[8];
        Span<float> km = stackalloc float[8];
        bool Wet(int i) => !Sea[i] && _filled[i] - Z[i] > 1f;
        // Vale estreito alagado vira um risco no mapa: aterra a água com menos de 4 vizinhos de água, até sobrar só o corpo.
        var wetCells = new List<int>();
        for (int i = 0; i < Z.Length; i++)
            if (Wet(i)) wetCells.Add(i);
        var thin = new List<int>();
        for (int pass = 0; pass < 12; pass++)
        {
            thin.Clear();
            foreach (int i in wetCells)
            {
                if (!Wet(i)) continue;
                int c = Neighbors(i, near, km), wet = 0;
                for (int m = 0; m < c; m++)
                    if (Wet(near[m])) wet++;
                if (wet < 4) thin.Add(i);
            }
            if (thin.Count == 0) break;
            foreach (int i in thin) Z[i] = _filled[i];  // só depois de olhar todos: a ordem não pode pesar
        }
        for (int start = 0; start < Z.Length; start++)
        {
            if (seen[start] || !Wet(start)) continue;
            group.Clear();
            group.Add(start);
            seen[start] = true;
            double area = 0;
            float depth = 0f;
            for (int k = 0; k < group.Count; k++)
            {
                int i = group[k];
                area += CellArea(i);
                depth = MathF.Max(depth, _filled[i] - Z[i]);
                int c = Neighbors(i, near, km);
                for (int m = 0; m < c; m++)
                    if (!seen[near[m]] && Wet(near[m])) { seen[near[m]] = true; group.Add(near[m]); }
            }
            bool keep = area >= LakeMinKm2 && depth >= LakeMinDepth;
            if (keep) Lakes.Add(start);
            foreach (int i in group)
                if (keep) Lake[i] = true;
                else Z[i] = _filled[i];
        }
    }

    /// Conferências do aceite: área que chega ao mar sobre a área de terra (1 = nada se perde), pontos que escorrem
    /// para cima (0) e o expoente da lei de Hack (comprimento do rio ~ área^h; perto de 0,6).
    public (double Balance, int Uphill, double Hack) Check()
    {
        double land = 0, out_ = 0;
        int uphill = 0;
        var length = new float[Z.Length];
        for (int k = _count - 1; k >= 0; k--)
        {
            int i = _order[k], r = Receiver[i];
            land += CellArea(i);
            if (_filled[r] >= _filled[i]) uphill++;
            if (Sea[r]) out_ += Area[i];
            else length[r] = MathF.Max(length[r], length[i] + Distance(i, r));
        }
        double n = 0, sx = 0, sy = 0, sxx = 0, sxy = 0;
        for (int k = 0; k < _count; k++)
        {
            int i = _order[k];
            if (Area[i] < 3000 || length[i] <= 0) continue;
            double x = Math.Log(Area[i]), y = Math.Log(length[i]);
            n++; sx += x; sy += y; sxx += x * x; sxy += x * y;
        }
        return (land > 0 ? out_ / land : 0, uphill, n > 2 ? (n * sxy - sx * sy) / (n * sxx - sx * sx) : 0);
    }
}

/// Fila de prioridade para chaves que nunca voltam atrás (o caso do enchimento): bem mais rápida que o heap binário.
/// O balde de uma chave é o bit mais alto em que ela difere da última tirada.
internal sealed class RadixHeap
{
    private readonly List<ulong>[] _buckets = new List<ulong>[65];
    private readonly ulong[] _low = new ulong[65];  // a menor chave de cada balde
    private ulong _last, _used;                     // _used: bit i ligado = o balde i+1 tem chaves
    private bool _zero;                             // há uma chave igual a _last

    public RadixHeap()
    {
        for (int i = 0; i < 65; i++) _buckets[i] = new List<ulong>();
        Clear();
    }

    public int Count { get; private set; }

    public void Clear()
    {
        foreach (var bucket in _buckets) bucket.Clear();
        Array.Fill(_low, ulong.MaxValue);
        _last = _used = 0;
        _zero = false;
        Count = 0;
    }

    public void Push(ulong key)
    {
        Count++;
        Put(key);
    }

    private void Put(ulong key)
    {
        if (key == _last) { _zero = true; return; }  // as chaves não se repetem: cabe uma só
        int b = 64 - BitOperations.LeadingZeroCount(key ^ _last);
        _buckets[b].Add(key);
        _low[b] = Math.Min(_low[b], key);
        _used |= 1UL << (b - 1);
    }

    /// A menor chave, sem tirar (não pode mexer em _last: ainda podem entrar chaves menores que ela).
    public ulong Min => _zero ? _last : _low[BitOperations.TrailingZeroCount(_used) + 1];

    public ulong Pop()
    {
        if (!_zero)
        {
            int b = BitOperations.TrailingZeroCount(_used) + 1;
            var bucket = _buckets[b];
            _last = _low[b];
            _low[b] = ulong.MaxValue;
            _used &= ~(1UL << (b - 1));
            foreach (ulong key in bucket) Put(key);  // todas descem para um balde menor
            bucket.Clear();
        }
        _zero = false;
        Count--;
        return _last;
    }
}
