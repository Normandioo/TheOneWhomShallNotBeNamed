using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// A população no mês (a quarta parte de RunWorldMonth, em RegistryEconomy.cs). Cada cidade com população em número cresce ou encolhe:
///   nascimentos = P · natalidade/12 · a parte da comida que houve; mortes = P · mortalidade/12;
///   fome = P · mortalidade por fome/12 · a parte da comida que faltou.
/// Não há teto: quem limita a cidade é a comida da terra. A parte fracionária de cada número vira 0 ou 1 pessoa por um sorteio da semente
/// (semente do mundo + mês + cidade): o mesmo mundo, a mesma versão e a mesma semente repetem os mesmos números; vilas pequenas não ficam
/// paradas por arredondamento. O resultado do mês vira uma estimativa exata da cidade (fonte "demografia") no fim do mês. Uma estimativa do
/// autor dentro do mês é FIXAÇÃO: prevalece, o modelo só registra o que teria dado.
/// Desatualizado: um resultado cujo ponto de partida mudou depois (o autor mudou uma estimativa antes dele) ou que tem agora uma fixação no
/// mês. Recalcular (ResetWorld) apaga do mês em diante o que o modelo gerou, produção e população, e refaz.
public partial class Registry
{
    public const string DemographyModel = "demografia-2";
    public const string DemographySource = "demografia";

    const string DemographyMigration = """
        create table demography_param(
            key text primary key,
            value real not null check (value >= 0));
        create table demography_run(
            id integer primary key autoincrement,
            month_start integer not null,
            month_end integer not null unique,
            model text not null,
            seed integer not null,
            recorded_at integer not null default (unixepoch()));
        create table demography_result(
            run_id integer not null references demography_run(id),
            place_id integer not null,
            subject_id integer not null,
            before real not null,
            births real not null,
            deaths real not null,
            crowding real not null,
            famine real not null,
            after real not null,
            capacity real not null,
            status text not null check (status in ('calculado','fixado')),
            note text not null,
            primary key (run_id, place_id));
        """;

    /// Os parâmetros do modelo: chave, rótulo, valor padrão, unidade. Os fatores de bioma seguem os 12 biomas da camada "bioma".
    static readonly (string Key, string Label, double Value, string Unit)[] DemographyDefaults =
    {
        ("natalidade", "Natalidade", 38, "‰ ao ano"),
        ("mortalidade", "Mortalidade", 32, "‰ ao ano"),
        ("densidade", "Densidade que a terra sustenta", 20, "pessoas por km²"),
        ("rende", "Quantas pessoas um camponês alimenta com terra de sobra", 4, "pessoas"),
        ("reserva_meses", "Comida que a cidade procura guardar", 6, "meses"),
        ("extracao", "Gente nas minas quando a cidade não tem atividade econômica", 5, "% dos que trabalham"),
        ("servicos", "Comerciantes e elite, se sobrar gente", 10, "% dos que trabalham"),
        ("artesaos", "Artesãos, se sobrar gente", 15, "% dos que trabalham"),
        ("comercio_km", "Até onde uma cidade leva comida para vender (0 = sem comércio)", 1500, "km"),
        ("carga", "Quanto um comerciante leva por mês até perto (longe, menos)", 100, "rações"),
        ("preco_comida", "Quanto custa a comida de uma pessoa por um mês (0 = vender não gera moeda)", 1, "moedas"),
        ("comida_bem", "Produto que também serve de comida, quando falta (0 = nenhum)", 0, "id do produto"),
        ("comida_por_pessoa", "Quanto dele uma pessoa come", 1, "unidades do produto ao ano"),
        ("fome", "Mortalidade por fome (com toda a comida faltando)", 300, "‰ ao ano"),
        ("agua", "Fator: mar e lagos (pesca)", 0.1, "×"),
        ("bioma.0", "Fator: sem bioma", 1, "×"),
        ("bioma.1", "Fator: Deserto / rochoso", 0.1, "×"),
        ("bioma.2", "Fator: Tundra", 0.1, "×"),
        ("bioma.3", "Fator: Geleira", 0.02, "×"),
        ("bioma.4", "Fator: Taiga", 0.3, "×"),
        ("bioma.5", "Fator: Floresta de coníferas", 0.5, "×"),
        ("bioma.6", "Fator: Floresta temperada mista", 1, "×"),
        ("bioma.7", "Fator: Estepe", 0.6, "×"),
        ("bioma.8", "Fator: Mediterrânea", 1, "×"),
        ("bioma.9", "Fator: Campos de montanha", 0.3, "×"),
        ("bioma.10", "Fator: Savana", 0.6, "×"),
        ("bioma.11", "Fator: Floresta tropical seca", 0.7, "×"),
        ("bioma.12", "Fator: Floresta tropical úmida", 0.8, "×"),
    };

    /// {key, label, value, unit, default} de cada parâmetro, na ordem.
    public Array<Dictionary> DemographyParams()
    {
        var saved = _db.Rows("select key, value from demography_param").ToDictionary(r => Str(r[0]), r => Convert.ToDouble(r[1]));
        return new(DemographyDefaults.Select(d => new Dictionary
        {
            ["key"] = d.Key, ["label"] = d.Label, ["unit"] = d.Unit, ["default"] = d.Value,
            ["value"] = saved.TryGetValue(d.Key, out var v) ? v : d.Value,
        }));
    }

    /// Muda um parâmetro (recusa chave desconhecida e valor negativo ou não finito). Os meses já calculados ficam como estão.
    public void SetDemographyParam(string key, double value)
    {
        if (!DemographyDefaults.Any(d => d.Key == key)) throw new ArgumentException($"parâmetro desconhecido: {key}");
        if (!(value >= 0) || !double.IsFinite(value)) throw new ArgumentException("o valor precisa ser um número de 0 para cima");
        _db.Run("insert into demography_param(key, value) values (@0, @1) on conflict(key) do update set value = @1", key, value);
    }

    double DemographyParam(string key) =>
        _db.Scalar("select value from demography_param where key = @0", key) is object o ? Convert.ToDouble(o)
        : DemographyDefaults.First(d => d.Key == key).Value;

    /// Algum mês da demografia já foi calculado até este instante (inclusive)?
    public bool DemographyMonthDone(long monthEnd) => _db.Scalar("select 1 from demography_run where month_end = @0", monthEnd) != null;

    /// O consumo e a população do mês [start, end), depois da produção `run`. Grava a colheita, o que se comeu, a gente por ocupação e o registro.
    double[] LiveMonth(long start, long end, long seed, long run, List<CityPlan> cities, List<Shipment> sent, List<Work> works)
    {
        double months = (end - start) / (365.0 * 86400.0 / 12.0);  // a fração de ano do mês, em doze avos
        double birth = DemographyParam("natalidade") / 1000.0, death = DemographyParam("mortalidade") / 1000.0, famineRate = DemographyParam("fome") / 1000.0;
        double yields = DemographyParam("rende"), crafts = DemographyParam("artesaos") / 100;
        long extra = (long)DemographyParam("comida_bem");
        double extraPerPerson = DemographyParam("comida_por_pessoa") / 12;
        var later = LaterMoves(end);
        double Balance(long settlement, long good) => Math.Max(0, StockOf(settlement, good) - later.GetValueOrDefault((settlement, good)));
        void Move(long settlement, long good, double qty)
        {
            if (Math.Abs(qty) > Eps)
                _db.Run("insert into stock_movement(settlement_id, good_id, t, qty, reason, run_id, note) values (@0, @1, @2, @3, @4, @5, @6)",
                    settlement, good, end, qty, qty > 0 ? "producao" : "consumo", run, DemographySource);
        }
        var busy = works.ToLookup(w => w.Settlement);
        long life = _db.Insert("insert into demography_run(month_start, month_end, model, seed) values (@0, @1, @2, @3)", start, end, DemographyModel, seed);
        var crop = cities.Select(c => Harvest(c.Farmers, yields, c.LandMax)).ToArray();
        var barn = cities.Select(c => Balance(c.Settlement, Food)).ToArray();
        TrimTrade(sent, cities, crop, barn);
        var traded = new double[cities.Count];
        foreach (var s in sent) { traded[s.From] -= s.Qty; traded[s.To] += s.Qty; }
        var sold = SettleTrade(run, end, sent, cities, busy, yields, Balance);
        for (int city = 0; city < cities.Count; city++)
        {
            var c = cities[city];
            double p0 = c.People, need = p0;
            double made = crop[city], stock = barn[city] + traded[city];
            double eaten = Math.Min(need, stock + made);
            Move(c.Settlement, Food, made + traded[city] - eaten);  // uma linha só; a colheita e o consumo ficam em city_month, e as trocas em trade
            stock += made - eaten;
            if (extra > 0 && extraPerPerson > 0 && need - eaten > Eps)
            {
                double used = Math.Min((need - eaten) * extraPerPerson, Balance(c.Settlement, extra));
                Move(c.Settlement, extra, -used);
                eaten += used / extraPerPerson;
            }
            double missing = need > Eps ? Math.Max(0, 1 - eaten / need) : 0;
            var rng = new SeedRandom(seed, end, c.Place);
            double births = Whole(p0 * birth / 12 * months * (1 - missing), rng);
            double deaths = Whole(p0 * death / 12 * months, rng);
            double famine = Whole(p0 * famineRate / 12 * months * missing, rng);
            double after = Math.Max(0, p0 + births - deaths - famine), value = after;
            string note = "", status = "calculado";
            var fixedRow = _db.Rows("""
                select low from population_estimate where place_id = @0 and t > @1 and t <= @2 and level is null and low = high
                and coalesce(source, '') <> @3 order by t desc, id desc limit 1
                """, c.Place, start, end, DemographySource);
            if (fixedRow.Count > 0)
            {
                status = "fixado";
                value = Convert.ToDouble(fixedRow[0][0]);
                note = $" O autor fixou {People(value)}; o modelo daria {People(after)}.";
            }
            else
                _db.Run("insert into population_estimate(subject_id, place_id, t, low, high, certainty, source) values (@0, @1, @2, @3, @3, 'media', @4)",
                        c.Subject, c.Place, end, after, DemographySource);
            _db.Run("""
                insert into demography_result(run_id, place_id, subject_id, before, births, deaths, crowding, famine, after, capacity, status, note)
                values (@0, @1, @2, @3, @4, @5, 0, @6, @7, @8, @9, @10)
                """, life, c.Place, c.Subject, p0, births, deaths, famine, value, Math.Round(Sustained(p0 > 0 ? c.Workers / p0 : 0, yields, c.LandMax)), status, note);

            long rural = c.Farmers, miners = 0, artisans = 0;
            foreach (var w in busy[c.Settlement])
                if (w.Category == "manufatura") artisans += (long)w.People;
                else if (w.Category is "vegetal" or "animal") rural += (long)w.People;
                else miners += (long)w.People;
            long idle = Math.Max(0, c.Workers - rural - miners - artisans - c.Services);
            long crafted = Math.Min(idle, Math.Max(0, (long)Math.Round(c.Workers * crafts) - artisans));
            artisans += crafted;
            idle -= crafted;
            long elite = c.Services / 3;
            _db.Run("insert into city_month values (@0, @1, @2, @3, @4, @5, @6, @7, @8)", life, c.Place, c.Workers, c.Farmers, idle, made, eaten, need, stock);
            // Quem não trabalha (crianças, velhos) conta com a ocupação da família.
            var jobs = new (string Name, long Workers)[]
                { ("campones", rural), ("mineiro", miners), ("artesao", artisans), ("comerciante", c.Services - elite), ("elite", elite), ("sem_trabalho", idle) };
            double all = jobs.Sum(j => j.Workers);
            if (all == 0) { jobs = [("sem_trabalho", 1)]; all = 1; }
            var people = Split((long)Math.Round(value), jobs.Select(j => j.Workers / all).ToList());
            for (int i = 0; i < jobs.Length; i++)
                if (people[i] > 0) _db.Run("insert into population_group(run_id, place_id, occupation, people) values (@0, @1, @2, @3)", life, c.Place, jobs[i].Name, people[i]);
        }
        return sold;
    }

    // A parte inteira, mais 1 com a probabilidade da fração (sorteio da semente).
    static double Whole(double x, SeedRandom rng)
    {
        double whole = Math.Floor(x);
        return whole + (rng.NextDouble() < x - whole ? 1 : 0);
    }

    /// Sorteio estável (SplitMix64): o mesmo (semente, mês, cidade) dá a mesma sequência em qualquer execução e máquina. O Random do .NET
    /// e o HashCode não prometem isso.
    sealed class SeedRandom
    {
        ulong _state;

        public SeedRandom(long seed, long month, long place) =>
            _state = (ulong)seed ^ ((ulong)month * 0x9E3779B97F4A7C15UL) ^ ((ulong)place * 0xC2B2AE3D27D4EB4FUL);

        public double NextDouble()
        {
            ulong z = _state += 0x9E3779B97F4A7C15UL;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            z ^= z >> 31;
            return (z >> 11) * (1.0 / (1UL << 53));
        }
    }

    static string People(double x) => x.ToString("#,0.##", CultureInfo.GetCultureInfo("pt-BR"));

    /// Os meses calculados de uma cidade, do mais recente: {month_start, month_end, before, births, deaths, crowding, famine, after,
    /// capacity, status, note, model, seed, stale (texto: por que está desatualizado; "" = em dia)}.
    public Array<Dictionary> DemographyHistory(long placeId) => History(placeId, Forever, -1);

    /// O último mês calculado até t, como em DemographyHistory ({} = nenhum).
    public Dictionary DemographyLast(long placeId, long t) => History(placeId, t, 1).FirstOrDefault() ?? new Dictionary();

    Array<Dictionary> History(long placeId, long until, int limit)
    {
        var known = Estimates(placeId)[placeId].ToList();
        return new(_db.Rows("""
            select r.month_start, r.month_end, x.before, x.births, x.deaths, x.crowding, x.famine, x.after, x.capacity, x.status, x.note, r.model, r.seed,
                   m.food_made, m.food_eaten, m.food_need, m.food_stock, m.farmers
            from demography_result x join demography_run r on r.id = x.run_id left join city_month m on m.run_id = x.run_id and m.place_id = x.place_id where x.place_id = @0 and r.month_end <= @1 order by r.month_end desc limit @2
            """, placeId, until, limit).Select(r => new Dictionary
        {
            ["month_start"] = Convert.ToInt64(r[0]), ["month_end"] = Convert.ToInt64(r[1]), ["before"] = Convert.ToDouble(r[2]),
            ["births"] = Convert.ToDouble(r[3]), ["deaths"] = Convert.ToDouble(r[4]), ["crowding"] = Convert.ToDouble(r[5]),
            ["famine"] = Convert.ToDouble(r[6]), ["after"] = Convert.ToDouble(r[7]), ["capacity"] = Convert.ToDouble(r[8]),
            ["status"] = Str(r[9]), ["note"] = r[13] == null ? Str(r[10]) : Explain(r), ["model"] = Str(r[11]), ["seed"] = Convert.ToInt64(r[12]),
            // um mês do sistema antigo não se recalcula
            ["stale"] = Str(r[11]) == DemographyModel ? StaleReason(known, Convert.ToInt64(r[0]), Convert.ToInt64(r[1]), Convert.ToDouble(r[2]), Str(r[9])) : "",
        }));
    }

    // A conta do mês por extenso, dos números gravados (as colunas de DemographyHistory).
    static string Explain(object?[] r)
    {
        string N(int i) => People(Math.Round(Convert.ToDouble(r[i])));
        return $"Nascimentos {N(3)}, mortes {N(4)}, fome {N(6)}. {N(17)} camponeses colheram {N(13)} rações; a cidade comeu {N(14)} de {N(15)} e guarda {N(16)}. " +
               $"A terra em volta sustenta {N(8)} pessoas.{Str(r[10])}";
    }

    /// Os números exatos de população de cada cidade (place 0 = todas), do mais antigo.
    ILookup<long, (long T, double People, bool Author)> Estimates(long place) => _db.Rows("""
        select place_id, t, low, coalesce(source, '') <> @1 from population_estimate
        where (@0 = 0 or place_id = @0) and level is null and low = high order by place_id, t, id
        """, place, DemographySource).ToLookup(r => Convert.ToInt64(r[0]), r => (Convert.ToInt64(r[1]), Convert.ToDouble(r[2]), Convert.ToInt64(r[3]) == 1));

    /// known: os números da cidade, do mais antigo (Estimates).
    static string StaleReason(List<(long T, double People, bool Author)> known, long start, long end, double before, string status)
    {
        int low = 0, high = known.Count;  // o primeiro depois de start
        while (low < high)
        {
            int mid = (low + high) / 2;
            if (known[mid].T <= start) low = mid + 1; else high = mid;
        }
        if (low == 0 || Math.Abs(known[low - 1].People - before) > 1e-6)
            return $"o ponto de partida mudou: era {People(before)}, agora é " + (low == 0 ? "nenhum" : People(known[low - 1].People));
        if (status == "calculado")
            for (int i = low; i < known.Count && known[i].T <= end; i++)
                if (known[i].Author) return "o autor fixou um valor neste mês depois do cálculo";
        return "";
    }

    /// As cidades com algum mês desatualizado: {place_id, name, month_start e month_end (o primeiro), why}. Recalcular a partir do mais antigo resolve.
    public Array<Dictionary> DemographyStale()
    {
        var list = new Array<Dictionary>();
        var estimates = Estimates(0);
        foreach (var months in _db.Rows("""
            select x.place_id, p.name, r.month_start, r.month_end, x.before, x.status
            from demography_result x join demography_run r on r.id = x.run_id join place p on p.id = x.place_id
            where r.model = @0 order by p.name, p.id, r.month_end
            """, DemographyModel).GroupBy(r => Convert.ToInt64(r[0])))
        {
            var known = estimates[months.Key].ToList();
            foreach (var r in months)
            {
                string why = StaleReason(known, Convert.ToInt64(r[2]), Convert.ToInt64(r[3]), Convert.ToDouble(r[4]), Str(r[5]));
                if (why == "") continue;
                list.Add(new Dictionary { ["place_id"] = months.Key, ["name"] = Str(r[1]), ["month_start"] = Convert.ToInt64(r[2]), ["month_end"] = Convert.ToInt64(r[3]), ["why"] = why });
                break;
            }
        }
        return list;
    }
}
