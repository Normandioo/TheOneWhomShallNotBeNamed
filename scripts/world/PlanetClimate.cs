using System;
using System.Threading.Tasks;
using Godot;

/// Clima de um planeta a partir só da altitude e dos lagos: temperatura por latitude, mês, distância do mar e altitude;
/// vento em cinturões que acompanham o sol, puxado pela terra quente (monções); correntes marítimas empurradas pelo vento e
/// desviadas pelas costas, que esquentam ou esfriam o litoral; chuva por ar que ganha umidade no mar,
/// perde ao andar e ao subir serra; Köppen pelos critérios de Peel et al. (2007). Os números foram ajustados com o relevo
/// do Evron contra os mapas do Gleba. A chuva do relevo antes da erosão (Runoff) decide quanta água cada rio leva.
[GlobalClass]
public partial class PlanetClimate : RefCounted
{
    private const int Months = 12;
    private const float Lapse = 5.5f / 1000f;       // °C por metro (menos que os 6,5 do ar livre: casa melhor com as serras do Gleba)
    private const float EarthKm = 6371f;

    // Temperatura ao nível do mar no interior (°C) e meia amplitude do ano, por latitude absoluta.
    private static readonly float[] Lats = { 0, 18, 34, 51, 67, 84, 90 };
    private static readonly float[] Mean = { 28, 27.5f, 22.5f, 11.5f, 3, -9, -12 };
    private static readonly float[] Swing = { 0.5f, 3.5f, 7.5f, 14.5f, 15.5f, 13, 13 };

    // Quanto o ar sobe (chove) pela latitude medida a partir do equador térmico: convergência, deserto, tempestades, polo.
    private static readonly float[] LiftLats = { 0, 8, 16, 25, 37, 48, 60, 75, 90 };
    private static readonly float[] Lift = { 1.0f, 0.75f, 0.24f, 0.0f, 0.18f, 0.62f, 0.5f, 0.2f, 0.12f };

    private const float RainScale = 4700f;           // mm por mês com o ar saturado e subindo ao máximo
    private const float Orographic = 0.22f;         // fração da umidade que cai por 1000 m de subida
    private const float LandRecycle = 0.55f;        // quanto da chuva sobre a terra volta ao ar
    private const float BeltBase = 5f, BeltPull = 13f, TropicBase = 2f, TropicPull = 4f;  // graus: o quanto os cinturões andam no verão (no equador e nos trópicos), sem terra e a mais com ela
    private const float SeaGain = 0.16f;            // quanto o ar se aproxima da saturação por passo sobre o mar
    private const float StepKm = 110f;
    private const int Steps = 110;

    // Controles do planeta (os padrões não mudam nada).
    public float Warm { get; set; }             // °C somados em todo lugar
    public float Wet { get; set; } = 1f;        // fator da chuva
    public float Tilt { get; set; } = 23.5f;    // inclinação do eixo em graus: a força das estações
    private float Lean => Tilt / 23.5f;
    private const float CurrentHeat = 1f;           // quanto a anomalia das correntes pesa no ar

    /// O que um mês deixa: a chuva e o que as camadas mostram.
    private sealed class Month
    {
        public float[] Rain, East, North, Humidity, Pressure, Heat;
        public float[] North0, South0, Equator0;  // quanto os cinturões sobem em cada coluna: nos trópicos de cada hemisfério e no equador
    }

    private static float[] Zonal(int w, int h)
    {
        var t = new float[w * h];
        for (int y = 0; y < h; y++)
        {
            float mean = Table(Lats, Mean, Math.Abs(90f - (y + 0.5f) * 180f / h));
            for (int x = 0; x < w; x++) t[y * w + x] = mean;
        }
        return t;
    }

    /// Correntes: o vento médio do ano (só a parte leste-oeste) tornado sem acúmulo de água, sem atravessar costa. O que sobra
    /// são os giros. Depois o mar leva o calor com elas; a anomalia é o quanto cada ponto foge da média da latitude.
    /// shortcut: trata as células da grade como quadradas; só a forma dos giros perto dos polos sente.
    private static (float[] East, float[] North, float[] Anomaly) Currents(float[] sea, int w, int h)
    {
        int n = w * h;
        var wet = new bool[n];
        for (int i = 0; i < n; i++) wet[i] = sea[i] > 0.5f;
        var drive = new float[n];
        for (int y = 0; y < h; y++)
        {
            float a = Math.Abs(90f - (y + 0.5f) * 180f / h);
            float east = Table(new float[] { 0, 6, 12, 24, 34, 45, 56, 68, 90 }, new float[] { -0.3f, -0.8f, -1, -0.5f, 0.6f, 1, 0.6f, -0.5f, -0.3f }, a);
            for (int x = 0; x < w; x++) drive[y * w + x] = east;
        }
        // Fluxo pelas faces leste e sul de cada célula; face que toca terra fica fechada.
        var fe = new float[n];
        var fs = new float[n];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x, right = y * w + (x + 1) % w;
                fe[i] = wet[i] && wet[right] ? drive[i] : 0f;
            }
        var p = new float[n];
        var div = new float[n];
        for (int i = 0; i < n; i++)
        {
            int y = i / w, x = i % w;
            div[i] = fe[i] - fe[y * w + (x - 1 + w) % w];
        }
        for (int step = 0; step < 900; step++)
            for (int i = 0; i < n; i++)
            {
                if (!wet[i]) continue;
                int y = i / w, x = i % w;
                float sum = 0f;
                int open = 0;
                int left = y * w + (x - 1 + w) % w, right = y * w + (x + 1) % w;
                if (wet[left]) { sum += p[left]; open++; }
                if (wet[right]) { sum += p[right]; open++; }
                if (y > 0 && wet[i - w]) { sum += p[i - w]; open++; }
                if (y < h - 1 && wet[i + w]) { sum += p[i + w]; open++; }
                if (open > 0) p[i] += 1.8f * ((sum - div[i]) / open - p[i]);
            }
        for (int i = 0; i < n; i++)
        {
            int y = i / w, x = i % w, right = y * w + (x + 1) % w;
            fe[i] = wet[i] && wet[right] ? fe[i] - (p[right] - p[i]) : 0f;
            fs[i] = y < h - 1 && wet[i] && wet[i + w] ? -(p[i + w] - p[i]) : 0f;
        }
        var u = new float[n];
        var v = new float[n];  // para o norte
        for (int i = 0; i < n; i++)
        {
            int y = i / w, x = i % w;
            u[i] = 0.5f * (fe[i] + fe[y * w + (x - 1 + w) % w]);
            v[i] = -0.5f * (fs[i] + (y > 0 ? fs[i - w] : 0f));
        }
        u = Blur(u, w, h, 2);
        v = Blur(v, w, h, 2);
        float top = 1e-3f;
        for (int i = 0; i < n; i++)
            if (wet[i]) top = MathF.Max(top, MathF.Sqrt(u[i] * u[i] + v[i] * v[i]));
        for (int i = 0; i < n; i++)
        {
            u[i] = wet[i] ? u[i] / top * 3f : 0f;  // 1 = uma corrente comum; as de borda passam disso
            v[i] = wet[i] ? v[i] / top * 3f : 0f;
        }

        var zonal = Zonal(w, h);
        var t = (float[])zonal.Clone();
        var next = new float[n];
        for (int step = 0; step < 300; step++)
        {
            for (int i = 0; i < n; i++)
            {
                if (!wet[i]) { next[i] = zonal[i]; continue; }
                float carried = Sample(t, w, h, i % w - u[i] * 1.5f, i / w + v[i] * 1.5f);
                next[i] = carried + 0.025f * (zonal[i] - carried);
            }
            (t, next) = (next, t);
        }
        // A anomalia vaza do mar para o litoral.
        var anomaly = new float[n];
        var weight = new float[n];
        for (int i = 0; i < n; i++)
            if (wet[i]) { anomaly[i] = Math.Clamp(t[i] - zonal[i], -9f, 9f); weight[i] = 1f; }
        int radius = Math.Max(1, w / 64);
        anomaly = Blur(anomaly, w, h, radius);
        weight = Blur(weight, w, h, radius);
        for (int i = 0; i < n; i++) anomaly[i] = anomaly[i] / MathF.Max(weight[i], 0.15f) * CurrentHeat;
        return (u, v, anomaly);
    }

    private static float Table(float[] x, float[] y, float at)
    {
        int i = 1;
        while (i < x.Length - 1 && at > x[i]) i++;
        return Mathf.Lerp(y[i - 1], y[i], Math.Clamp((at - x[i - 1]) / (x[i] - x[i - 1]), 0f, 1f));
    }

    /// −1 no auge do inverno do norte (janeiro), +1 no do verão (julho): as âncoras da temperatura sazonal do Evron.
    private float Season(float month) => -MathF.Cos(MathF.Tau * month / Months);

    private float Temperature(float lat, float month, float continental, float height)
    {
        float a = Math.Abs(lat);
        float amplitude = Table(Lats, Swing, a) * (0.35f + 0.9f * continental) * Lean;
        return Table(Lats, Mean, a) + Math.Sign(lat) * Season(month) * amplitude - Lapse * Math.Max(height, 0f) + Warm;
    }

    /// height: float32 (metros, mar < 0), largura × largura/2; water: o Waterbodies.png em RGB8 (cor não cinza = lago).
    /// Devolve temp_jan e temp_jul (float32), e as imagens RGB8 t_jan, t_jul, rain, rain_jan, rain_jul, koppen e as de Layers; na grade do vento (largura até 512): ocean_vec (RGB8) e, com os 12 meses empilhados,
    /// winds_vec e rain_months (RGB8) e ice_months (L8).
    public Godot.Collections.Dictionary Generate(byte[] height, byte[] water)
    {
        int n = height.Length / 4, w = (int)Math.Round(Math.Sqrt(2.0 * n)), h = w / 2;
        var z = new float[n];
        Buffer.BlockCopy(height, 0, z, 0, n * 4);
        var lake = new bool[n];
        for (int i = 0; i < n; i++) lake[i] = z[i] >= 0f && (water[3 * i] != water[3 * i + 1] || water[3 * i + 1] != water[3 * i + 2]);

        var last = _last;
        _last = default;
        var (months, continental, current, air, ground, sea, gw, gh, block) =
            last.Z != null && last.Knobs == (Warm, Wet, Tilt) && z.AsSpan().SequenceEqual(last.Z) ? last.Result : Simulate(z, w);

        var tJan = new float[n];
        var tJul = new float[n];
        var png = new byte[6][];
        for (int k = 0; k < png.Length; k++) png[k] = new byte[3 * n];
        Parallel.For(0, h, y =>
        {
            float lat = 90f - (y + 0.5f) * 180f / h;
            Span<float> t = stackalloc float[Months], p = stackalloc float[Months];
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                float gx = (x + 0.5f) / block - 0.5f, gy = (y + 0.5f) / block - 0.5f;
                float far = Sample(continental, gw, gh, gx, gy);
                float year = 0f, warm = Sample(air, gw, gh, gx, gy);
                for (int m = 0; m < Months; m++)
                {
                    t[m] = Temperature(lat, m, z[i] < 0f ? 0f : far, z[i]) + warm;
                    p[m] = Sample(months[m].Rain, gw, gh, gx, gy);
                    year += p[m];
                }
                tJan[i] = Math.Clamp(t[0], -20f, 40f);
                tJul[i] = Math.Clamp(t[6], -20f, 40f);
                Magma(png[0], i, (tJan[i] + 20f) / 60f);
                Magma(png[1], i, (tJul[i] + 20f) / 60f);
                RainColor(png[2], i, year / Months);
                RainColor(png[3], i, p[0]);
                RainColor(png[4], i, p[6]);
                int color = z[i] < 0f || lake[i] ? 0xFFFFFF : Koppen(t, p, lat >= 0f);
                png[5][3 * i] = (byte)(color >> 16);
                png[5][3 * i + 1] = (byte)(color >> 8);
                png[5][3 * i + 2] = (byte)color;
            }
        });
        var layers = Layers(z, months, continental, current.East, current.North, current.Anomaly, ground, sea, w, h, gw, gh);
        var jan = new byte[4 * n];
        var jul = new byte[4 * n];
        Buffer.BlockCopy(tJan, 0, jan, 0, 4 * n);
        Buffer.BlockCopy(tJul, 0, jul, 0, 4 * n);
        var result = new Godot.Collections.Dictionary
        {
            ["temp_jan"] = jan, ["temp_jul"] = jul, ["t_jan"] = png[0], ["t_jul"] = png[1],
            ["rain"] = png[2], ["rain_jan"] = png[3], ["rain_jul"] = png[4], ["koppen"] = png[5],
        };
        foreach (var (name, image) in layers) result[name] = image;
        result["ice_months"] = Ice(current.Anomaly, gw, gh);
        return result;
    }

    /// A grade grossa (até 512 de largura), onde o vento e a umidade andam, e os 12 meses nela.
    private (Month[], float[], (float[] East, float[] North, float[] Anomaly), float[], float[], float[], int, int, int) Simulate(float[] z, int w)
    {
        int n = z.Length, gw = Math.Min(512, w), gh = gw / 2, block = w / gw;
        var ground = new float[gw * gh];
        var sea = new float[gw * gh];
        for (int i = 0; i < n; i++)
        {
            int c = i / w / block * gw + i % w / block;
            ground[c] += Math.Max(z[i], 0f) / (block * block);
            if (z[i] < 0f) sea[c] += 1f / (block * block);
        }
        var continental = Continentality(sea, gw, gh);
        var current = Currents(sea, gw, gh);
        // No litoral a corrente pesa inteira; continente adentro, quase nada.
        var air = new float[gw * gh];
        for (int i = 0; i < air.Length; i++) air[i] = current.Anomaly[i] * (sea[i] > 0.5f ? 1f : 1f - continental[i]);
        var months = new Month[Months];
        Parallel.For(0, Months, month => months[month] = Rain(month, ground, sea, continental, air, gw, gh));
        return (months, continental, current, air, ground, sea, gw, gh, block);
    }

    // A do relevo pronto, que o Generate seguinte (outro PlanetClimate) reaproveita e solta.
    private static (float[] Z, (float, float, float) Knobs, (Month[], float[], (float[] East, float[] North, float[] Anomaly), float[], float[], float[], int, int, int) Result) _last;

    internal static void Forget() => _last = default;

    /// Quanta água cada ponto de terra entrega aos rios, para a erosão: a chuva do ano menos o que o calor evapora. A média da
    /// terra é 1 (vezes o controle de umidade), então a força dos rios do planeta não muda, só onde ela fica.
    internal float[] Runoff(float[] z, int w, bool keep = false)
    {
        int n = z.Length, h = w / 2;
        var result = Simulate(z, w);
        if (keep) _last = ((float[])z.Clone(), (Warm, Wet, Tilt), result);
        var (months, continental, _, air, _, _, gw, gh, block) = result;
        var water = new float[n];
        Parallel.For(0, h, y =>
        {
            float lat = 90f - (y + 0.5f) * 180f / h;
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                float gx = (x + 0.5f) / block - 0.5f, gy = (y + 0.5f) / block - 0.5f;
                float far = Sample(continental, gw, gh, gx, gy), warm = Sample(air, gw, gh, gx, gy), rain = 0f, heat = 0f;
                for (int m = 0; m < Months; m++)
                {
                    rain += Sample(months[m].Rain, gw, gh, gx, gy) / Months;
                    heat += (Temperature(lat, m, far, z[i]) + warm) / Months;
                }
                rain = MathF.Max(rain / Wet, 1f);
                water[i] = rain * MathF.Exp(-MathF.Max(4.9f * heat, 8f) / rain);
            }
        });
        double sum = 0, area = 0;
        for (int i = 0; i < n; i++)
        {
            if (z[i] < 0f) continue;
            double weight = Math.Cos(Math.PI * (0.5 - (i / w + 0.5) / h));
            sum += water[i] * weight;
            area += weight;
        }
        float mean = (float)(sum / Math.Max(area, 1e-9));
        for (int i = 0; i < n; i++) water[i] = MathF.Max(water[i] / mean, 0.04f) * Wet;
        return water;
    }

    /// 0 no mar aberto, perto de 1 no meio de um continente (distância ao mar em km, por chanfro).
    private static float[] Continentality(float[] sea, int w, int h)
    {
        var d = new float[w * h];
        for (int i = 0; i < d.Length; i++) d[i] = sea[i] > 0.5f ? 0f : 1e6f;
        float dy = MathF.PI * EarthKm / h;
        for (int round = 0; round < 2; round++)
            for (int pass = 0; pass < 2; pass++)
            {
                int dir = pass == 0 ? 1 : -1;
                for (int y = pass == 0 ? 0 : h - 1; y >= 0 && y < h; y += dir)
                {
                    float dx = dy * MathF.Max(MathF.Cos(Mathf.DegToRad(90f - (y + 0.5f) * 180f / h)), 0.02f);
                    for (int x = pass == 0 ? 0 : w - 1; x >= 0 && x < w; x += dir)
                    {
                        int i = y * w + x;
                        float best = MathF.Min(d[i], d[y * w + (x - dir + w) % w] + dx);
                        if (y - dir >= 0 && y - dir < h) best = MathF.Min(best, d[(y - dir) * w + x] + dy);
                        d[i] = best;
                    }
                }
            }
        for (int i = 0; i < d.Length; i++) d[i] = 1f - MathF.Exp(-d[i] / 900f);
        return d;
    }

    /// Quanto de terra há em cada coluna entre 5° e 40° de um hemisfério, bem liso em longitude: é o que puxa os cinturões.
    private static float[] LandByColumn(float[] sea, int w, int h, int sign)
    {
        var land = new float[w];
        for (int y = 0; y < h; y++)
        {
            float lat = sign * (90f - (y + 0.5f) * 180f / h);
            if (lat < 5f || lat > 40f) continue;
            float part = 1f / (h * 35f / 180f);
            for (int x = 0; x < w; x++) land[x] += (1f - sea[y * w + x]) * part;
        }
        int radius = Math.Max(1, w / 24);
        for (int pass = 0; pass < 2; pass++) land = Blur(land, w, 1, radius);
        return land;
    }

    /// Quanto o cinturão sobe (graus para o norte) na coluna x, visto da latitude lat: no equador vale o hemisfério que está
    /// no verão; nos trópicos e além, a terra do próprio hemisfério; perto dos polos, pouco.
    private static float Shift(Month m, float lat, int x)
    {
        float tropics = lat >= 0f ? m.North0[x] : m.South0[x];
        float a = Math.Abs(lat);
        return Mathf.Lerp(m.Equator0[x], tropics, Math.Clamp((a - 5f) / 20f, 0f, 1f)) * (1f - 0.6f * Math.Clamp((a - 35f) / 35f, 0f, 1f));
    }

    private Month Rain(int month, float[] ground, float[] sea, float[] continental, float[] ocean, int w, int h)
    {
        int n = w * h;
        float season = Season(month), cellY = MathF.PI * EarthKm / h;

        // Terra quente puxa o vento (monção): o excesso de calor da terra sobre o do mar, bem borrado.
        var heat = new float[n];
        for (int y = 0; y < h; y++)
        {
            float lat = 90f - (y + 0.5f) * 180f / h;
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                heat[i] = (1f - sea[i]) * (Temperature(lat, month, continental[i], 0f) - Temperature(lat, month, 0f, 0f));
            }
        }
        int radius = Math.Max(1, w / 40);
        for (int pass = 0; pass < 2; pass++) heat = Blur(heat, w, h, radius);

        var wind = new Month
        {
            East = new float[n], North = new float[n], Pressure = new float[n], Humidity = new float[n], Heat = heat,
            North0 = new float[w], South0 = new float[w], Equator0 = new float[w],
        };
        float[] landNorth = LandByColumn(sea, w, h, 1), landSouth = LandByColumn(sea, w, h, -1);
        float summer = season * Lean;
        for (int x = 0; x < w; x++)
        {
            wind.North0[x] = summer * (TropicBase + TropicPull * landNorth[x]);
            wind.South0[x] = summer * (TropicBase + TropicPull * landSouth[x]);
            wind.Equator0[x] = summer * (BeltBase + 1.2f * BeltPull * (summer >= 0f ? landNorth[x] : landSouth[x]));
        }
        var fromX = new float[n];
        var fromY = new float[n];
        var lift = new float[n];
        var climb = new float[n];
        var hold = new float[n];
        for (int y = 0; y < h; y++)
        {
            float lat = 90f - (y + 0.5f) * 180f / h, cos = MathF.Max(MathF.Cos(Mathf.DegToRad(lat)), 0.08f), cellX = cellY * cos;
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                // Os cinturões seguem o sol, e vão mais longe onde há terra aquecida.
                float shift = Shift(wind, lat, x);
                float r = lat - shift, a = Math.Abs(r);
                float east = Table(new float[] { 0, 24, 34, 56, 68, 90 }, new float[] { -1, -0.8f, 0.9f, 0.9f, -0.6f, -0.6f }, a);
                float north = Math.Sign(r) * Table(new float[] { 0, 6, 24, 34, 56, 68, 90 }, new float[] { 0, -0.4f, -0.3f, 0.25f, 0.2f, -0.3f, -0.2f }, a);
                int left = y * w + (x - 1 + w) % w, right = y * w + (x + 1) % w, up = Math.Max(y - 1, 0) * w + x, down = Math.Min(y + 1, h - 1) * w + x;
                east += Math.Clamp((heat[right] - heat[left]) / (2f * cellX) * 260f, -0.9f, 0.9f);
                north += Math.Clamp((heat[up] - heat[down]) / (2f * cellY) * 260f, -0.9f, 0.9f);
                wind.East[i] = east;
                wind.North[i] = north;
                wind.Pressure[i] = Table(new float[] { 0, 12, 30, 45, 60, 75, 90 }, new float[] { -0.5f, 0, 0.8f, 0, -0.8f, 0, 0.5f }, a) - heat[i] * 0.2f;
                fromX[i] = x - east * StepKm / cellX;
                fromY[i] = y + north * StepKm / cellY;
                lift[i] = Table(LiftLats, Lift, a) * (1f + Math.Clamp(heat[i] * 0.06f, -0.4f, 0.6f)) * (1f + Math.Clamp(ocean[i] * 0.09f, -0.6f, 0.3f));
                // Ar frio segura menos água.
                hold[i] = Math.Clamp(MathF.Exp(0.045f * (Temperature(lat, month, 0f, 0f) + ocean[i] - 27f)), 0.12f, 1f);
            }
        }
        for (int i = 0; i < n; i++)
            climb[i] = MathF.Max(ground[i] - Sample(ground, w, h, fromX[i], fromY[i]), 0f) / 1000f;

        var q = (float[])hold.Clone();
        var next = new float[n];
        var rain = new float[n];
        for (int step = 0; step < Steps; step++)
        {
            for (int i = 0; i < n; i++)
            {
                float air = Sample(q, w, h, fromX[i], fromY[i]);
                air += sea[i] * SeaGain * MathF.Max(hold[i] - air, 0f);
                float fall = air * (0.001f + 0.085f * lift[i]);
                float wall = air * MathF.Min(Orographic * climb[i], 0.7f);
                rain[i] = (fall * 7.5f + wall * 1.6f) * RainScale * 0.1f + RainScale * 0.04f * lift[i] * air;
                next[i] = air - (fall + wall) * (1f - (1f - sea[i]) * LandRecycle * (wall > fall ? 0.3f : 1f));
            }
            (q, next) = (next, q);
        }
        for (int i = 0; i < n; i++) wind.Humidity[i] = Math.Clamp(q[i] / hold[i], 0f, 1f);
        for (int i = 0; i < n; i++) rain[i] *= Wet;
        wind.Rain = Blur(rain, w, h, 3);
        return wind;
    }

    /// As camadas do menu Clima, no tamanho do planeta: ventos, correntes, faixas, continentalidade, sombra e umidade.
    private static (string, byte[])[] Layers(float[] z, Month[] months, float[] continental, float[] flowEast, float[] flowNorth,
        float[] anomaly, float[] ground, float[] sea, int w, int h, int gw, int gh)
    {
        int n = w * h;
        float scale = (float)gw / w;
        byte[] Paint(Func<int, float, float, int> color)
        {
            var rgb = new byte[3 * n];
            Parallel.For(0, h, y =>
            {
                for (int x = 0; x < w; x++)
                {
                    int i = y * w + x, c = color(i, (x + 0.5f) * scale - 0.5f, (y + 0.5f) * scale - 0.5f);
                    rgb[3 * i] = (byte)(c >> 16);
                    rgb[3 * i + 1] = (byte)(c >> 8);
                    rgb[3 * i + 2] = (byte)c;
                }
            });
            return rgb;
        }
        int Mix(int a, int b, float t)
        {
            t = Math.Clamp(t, 0f, 1f);
            int r = (int)Mathf.Lerp(a >> 16, b >> 16, t), g = (int)Mathf.Lerp((a >> 8) & 255, (b >> 8) & 255, t), c = (int)Mathf.Lerp(a & 255, b & 255, t);
            return r << 16 | g << 8 | c;
        }
        int Viridis(float t)
        {
            var one = new byte[3];
            Ramp(one, 0, ViridisRamp, t, 1f);
            return one[0] << 16 | one[1] << 8 | one[2];
        }

        var jan = months[0];
        var winds = Paint((i, gx, gy) =>
        {
            float p = Sample(jan.Pressure, gw, gh, gx, gy);
            int back = p >= 0f ? Mix(0x6E6E6E, 0x4C73E6, p) : Mix(0x6E6E6E, 0xF2D94C, -p);
            if (z[i] < 0f) return back;
            return Mix(back, 0x000000, 0.25f);
        });
        // Nas costas: vermelho = o vento sai da terra para o mar; azul = entra do mar.
        for (int y = 1; y < h - 1; y++)
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x, l = y * w + (x - 1 + w) % w, r = y * w + (x + 1) % w;
                if (z[i] < 0f || (z[l] >= 0f && z[r] >= 0f && z[i - w] >= 0f && z[i + w] >= 0f)) continue;
                int c = y / (w / gw) * gw + x / (w / gw);
                float toSeaX = (z[r] < 0f ? 1 : 0) - (z[l] < 0f ? 1 : 0), toSeaY = (z[i - w] < 0f ? 1 : 0) - (z[i + w] < 0f ? 1 : 0);
                float outward = jan.East[c] * toSeaX + jan.North[c] * toSeaY;
                if (outward == 0f) continue;
                for (int dy = -1; dy <= 1; dy++)
                    for (int dx = -1; dx <= 1; dx++) Dot(winds, w, h, x + dx, y + dy, outward > 0f ? 0xE6261A : 0x2659F2);
            }

        var ocean = Paint((i, gx, gy) =>
        {
            if (z[i] >= 0f) return 0x505050;
            float a = Sample(anomaly, gw, gh, gx, gy) / 5f;
            return a >= 0f ? Mix(0x23333F, 0xB4462E, a) : Mix(0x23333F, 0x2E86C8, -a);
        });

        // Faixas: azul = janeiro, vermelha = julho.
        byte[] Belt(float away)
        {
            var rgb = Paint((i, gx, gy) => z[i] < 0f ? 0x161616 : 0x3C3C3C);
            foreach (var (month, color) in new[] { (months[0], 0x3C78F0), (months[6], 0xE6463C) })
                foreach (float side in away == 0f ? new float[] { 0 } : new[] { -away, away })
                    for (int x = 0; x < w; x++)
                    {
                        // A latitude em que o cinturão está: onde lat − quanto ele subiu = a distância dele ao equador.
                        int column = Math.Min((int)(x * scale), gw - 1);
                        float lat = side;
                        for (int k = 0; k < 6; k++) lat = 0.5f * (lat + side + Shift(month, lat, column));
                        int y = (int)((90f - lat) / 180f * h);
                        for (int dy = -4; dy <= 4; dy++) Dot(rgb, w, h, x, y + dy, color);
                    }
            return rgb;
        }

        // Sombra de chuva: a maior serra que o vento cruzou antes de chegar, menos a altitude daqui (média de janeiro e julho).
        var shadow = new float[gw * gh];
        foreach (var month in new[] { months[0], months[6] })
            for (int i = 0; i < gw * gh; i++)
            {
                float x = i % gw, y = i / gw, barrier = 0f;
                for (int k = 1; k <= 8; k++)
                {
                    int c = Math.Clamp((int)y, 0, gh - 1) * gw + (((int)MathF.Round(x)) % gw + gw) % gw;
                    x -= month.East[c] * 1.3f;
                    y += month.North[c] * 1.3f;
                    barrier = MathF.Max(barrier, Sample(ground, gw, gh, x, y) * (1f - k / 12f));
                }
                shadow[i] += Math.Clamp((barrier - ground[i]) / 2000f, 0f, 1f) * 0.5f;
            }

        var year = new float[gw * gh];
        foreach (var month in months)
            for (int i = 0; i < year.Length; i++) year[i] += month.Humidity[i] / Months;

        byte[] Humidity(float[] q) => Paint((i, gx, gy) => Viridis(Sample(q, gw, gh, gx, gy)));

        return new[]
        {
            ("winds", winds), ("ocean", ocean), ("winds_vec", WindYear(months)), ("ocean_vec", Vectors(flowEast, flowNorth, anomaly)),
            ("rain_months", RainYear(months)), ("itcz", Belt(0f)), ("sthz", Belt(29f)), ("polar", Belt(58f)),
            ("continental", Paint((i, gx, gy) => z[i] < 0f ? 0x1E1E1E : Viridis(Sample(continental, gw, gh, gx, gy)))),
            ("shadow", Paint((i, gx, gy) => z[i] < 0f ? 0x1E1E1E : Viridis(Sample(shadow, gw, gh, gx, gy)))),
            ("hum", Humidity(year)), ("hum_jan", Humidity(jan.Humidity)), ("hum_jul", Humidity(months[6].Humidity)),
        };
    }

    // Os 12 meses empilhados de cima para baixo (mês 0 = janeiro), na grade do vento.
    private static byte[] WindYear(Month[] months)
    {
        int size = months[0].East.Length * 3;
        var year = new byte[size * Months];
        for (int m = 0; m < Months; m++) Buffer.BlockCopy(Vectors(months[m].East, months[m].North), 0, year, m * size, size);
        return year;
    }

    private static byte[] RainYear(Month[] months)
    {
        int n = months[0].Rain.Length;
        var year = new byte[3 * n * Months];
        for (int m = 0; m < Months; m++)
            for (int i = 0; i < n; i++) RainColor(year, m * n + i, months[m].Rain[i]);
        return year;
    }

    /// Gelo no mar mês a mês (0..255), na grade do vento: o mar congela e derrete com um mês e meio de atraso sobre o sol.
    private byte[] Ice(float[] anomaly, int w, int h)
    {
        var year = new byte[w * h * Months];
        for (int m = 0; m < Months; m++)
            for (int i = 0; i < w * h; i++)
            {
                float lat = 90f - (i / w + 0.5f) * 180f / h;
                float t = Temperature(lat, m - 1.5f, 0f, 0f) + anomaly[i];
                year[m * w * h + i] = (byte)(255f * Math.Clamp((-0.5f - t) / 1.5f, 0f, 1f));
            }
        return year;
    }

    private static void Dot(byte[] rgb, int w, int h, int x, int y, int color)
    {
        if (y < 0 || y >= h) return;
        int i = y * w + (x % w + w) % w;
        rgb[3 * i] = (byte)(color >> 16);
        rgb[3 * i + 1] = (byte)(color >> 8);
        rgb[3 * i + 2] = (byte)color;
    }

    /// A direção para a animação da tela, na grade do vento: R = leste, G = norte, 0,5 = parado (±4).
    // heat (só nas correntes): o quanto o mar está mais quente ou frio que o normal da latitude, no azul (128 = normal,
    // 14 por °C; 0 = sem dado, como no vento e nos mundos de antes).
    private static byte[] Vectors(float[] east, float[] north, float[] heat = null)
    {
        var rgb = new byte[3 * east.Length];
        for (int i = 0; i < east.Length; i++)
        {
            rgb[3 * i] = (byte)Math.Clamp((int)MathF.Round(127.5f + east[i] * 31.875f), 0, 255);
            rgb[3 * i + 1] = (byte)Math.Clamp((int)MathF.Round(127.5f + north[i] * 31.875f), 0, 255);
            if (heat != null) rgb[3 * i + 2] = (byte)Math.Clamp((int)MathF.Round(128f + heat[i] * 14f), 1, 255);
        }
        return rgb;
    }

    private static float[] Blur(float[] v, int w, int h, int radius)
    {
        var mid = new float[v.Length];
        var result = new float[v.Length];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                float sum = 0f;
                for (int k = -radius; k <= radius; k++) sum += v[y * w + ((x + k) % w + w) % w];
                mid[y * w + x] = sum / (2 * radius + 1);
            }
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                float sum = 0f;
                for (int k = -radius; k <= radius; k++) sum += mid[Math.Clamp(y + k, 0, h - 1) * w + x];
                result[y * w + x] = sum / (2 * radius + 1);
            }
        return result;
    }

    private static float Sample(float[] v, int w, int h, float x, float y)
    {
        y = Math.Clamp(y, 0f, h - 1);
        int x0 = (int)MathF.Floor(x), y0 = (int)y, y1 = Math.Min(y0 + 1, h - 1);
        float fx = x - x0, fy = y - y0;
        x0 = (x0 % w + w) % w;
        int x1 = (x0 + 1) % w;
        return Mathf.Lerp(Mathf.Lerp(v[y0 * w + x0], v[y0 * w + x1], fx), Mathf.Lerp(v[y1 * w + x0], v[y1 * w + x1], fx), fy);
    }

    /// A classe de Köppen (cor do Clima.png do Gleba, as de ResourceGenerator.ClimateColors) de 12 meses de °C e mm.
    private static int Koppen(Span<float> t, Span<float> p, bool north)
    {
        float mat = 0f, map = 0f, hot = -99f, cold = 99f, driest = 1e9f, summer = 0f;
        float summerDry = 1e9f, summerWet = 0f, winterDry = 1e9f, winterWet = 0f;
        int warm = 0;
        for (int m = 0; m < Months; m++)
        {
            mat += t[m] / Months;
            map += p[m];
            hot = MathF.Max(hot, t[m]);
            cold = MathF.Min(cold, t[m]);
            driest = MathF.Min(driest, p[m]);
            if (t[m] >= 10f) warm++;
            if ((m >= 3 && m <= 8) == north)
            {
                summer += p[m];
                summerDry = MathF.Min(summerDry, p[m]);
                summerWet = MathF.Max(summerWet, p[m]);
            }
            else
            {
                winterDry = MathF.Min(winterDry, p[m]);
                winterWet = MathF.Max(winterWet, p[m]);
            }
        }
        float limit = summer >= 0.7f * map ? 2f * mat + 28f : summer <= 0.3f * map ? 2f * mat : 2f * mat + 14f;
        if (map < 10f * limit)
            return map < 5f * limit ? (mat >= 18f ? 0xFF0000 : 0xFF9696) : (mat >= 18f ? 0xF5A300 : 0xFFDB63);
        if (cold >= 18f) return driest >= 60f ? 0x0000FF : driest >= 100f - map / 25f ? 0x0077FF : 0x46A9FF;
        if (hot < 10f) return hot > 0f ? 0xB2B2B2 : 0x686868;
        int dry = summerDry < 40f && summerDry < winterWet / 3f ? 0 : winterDry < summerWet / 10f ? 1 : 2;   // s, w, f
        int heat = hot >= 22f ? 0 : warm >= 4 ? 1 : cold < -38f ? 3 : 2;                                  // a, b, c, d
        if (cold > 0f) return Temperate[dry * 3 + Math.Min(heat, 2)];
        return Continental[dry * 4 + heat];
    }

    private static readonly int[] Temperate = { 0xFFFF00, 0xC6C700, 0x969600, 0x96FF96, 0x63C764, 0x329633, 0xC6FF4E, 0x66FF33, 0x33BF01 };
    private static readonly int[] Continental =
        { 0xFF00FF, 0xC601C7, 0x963295, 0x966496, 0xAAAFFF, 0x5A78DC, 0x4C51B5, 0x320087, 0x00FFFF, 0x38C7FF, 0x007E7E, 0x00465F };

    private static readonly float[,] MagmaRamp =
    {
        { 0.001f, 0.000f, 0.014f }, { 0.113f, 0.065f, 0.277f }, { 0.317f, 0.071f, 0.485f }, { 0.513f, 0.148f, 0.508f },
        { 0.716f, 0.215f, 0.475f }, { 0.904f, 0.319f, 0.388f }, { 0.987f, 0.535f, 0.382f }, { 0.997f, 0.767f, 0.533f }, { 0.987f, 0.991f, 0.750f },
    };
    private static readonly float[,] ViridisRamp =
    {
        { 0.267f, 0.005f, 0.329f }, { 0.279f, 0.175f, 0.483f }, { 0.230f, 0.322f, 0.546f }, { 0.173f, 0.449f, 0.558f }, { 0.128f, 0.567f, 0.551f },
        { 0.158f, 0.684f, 0.502f }, { 0.369f, 0.789f, 0.383f }, { 0.678f, 0.864f, 0.190f }, { 0.993f, 0.906f, 0.144f },
    };

    private static void Ramp(byte[] rgb, int i, float[,] ramp, float t, float dim)
    {
        float at = Math.Clamp(t, 0f, 1f) * 8f;
        int k = Math.Min((int)at, 7);
        for (int c = 0; c < 3; c++) rgb[3 * i + c] = (byte)MathF.Round(Mathf.Lerp(ramp[k, c], ramp[k + 1, c], at - k) * dim * 255f);
    }

    private static void Magma(byte[] rgb, int i, float t) => Ramp(rgb, i, MagmaRamp, t, 1f);

    /// A escala de chuva do Gleba: viridis de 20 a 318 mm; abaixo de 20, o primeiro roxo escurecido.
    private static void RainColor(byte[] rgb, int i, float mm) => Ramp(rgb, i, ViridisRamp, (mm - 20f) / 298f, MathF.Min(mm / 20f, 1f));
}
