using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// A cidade que vive sozinha: produção e população no mesmo mês, na mesma transação (plano em docs/recursos/plano-producao-populacao.md).
///   1. trabalho: as travas do autor (atividades à mão) ficam; depois camponeses bastantes para comer; o resto vai para os perfis da cidade ou,
///      sem perfil, um pouco para as minas ao alcance; e ofícios, comércio e elite;
///   2. produção: a comida da terra e o que as atividades fazem (RunMonth);
///   3. comércio: quem não dá conta compra comida de quem planta a mais (RegistryTrade.cs); consumo: cada pessoa come uma ração por mês, do estoque;
///   4. população: nascimentos, mortes e fome (RegistryDemography.cs).
/// Só entram na conta as cidades com população em número. As outras seguem como antes: só as atividades delas rodam.
public partial class Registry
{
    /// A comida é um bem de fábrica, fora do catálogo do autor. 1 ração alimenta uma pessoa por um mês.
    public const long Food = 0;
    const string FoodName = "Comida", FoodUnit = "rações";

    const string EconomyMigration = """
        -- O saldo de hoje de cada estoque, sempre igual à soma das movimentações: somar o histórico todo a cada mês fica lento.
        create table stock_balance(
            settlement_id integer not null, good_id integer not null, qty real not null,
            primary key (settlement_id, good_id)) without rowid;
        insert into stock_balance select settlement_id, good_id, sum(qty) from stock_movement group by 1, 2;
        create trigger stock_in after insert on stock_movement begin
            insert into stock_balance values (new.settlement_id, new.good_id, new.qty)
                on conflict(settlement_id, good_id) do update set qty = qty + excluded.qty; end;
        create trigger stock_out after delete on stock_movement begin
            update stock_balance set qty = qty - old.qty where settlement_id = old.settlement_id and good_id = old.good_id; end;
        create index stock_movement_time on stock_movement(t);
        create index stock_movement_run on stock_movement(run_id) where run_id is not null;
        create index production_result_place on production_result(settlement_id, run_id);
        create index estimate_place on population_estimate(place_id, t);

        -- A renovação das jazidas mês a mês: recalcular precisa desfazer a de cada mês.
        create table regrowth(
            run_id integer not null references production_run(id), occurrence_id integer not null, qty real not null,
            primary key (run_id, occurrence_id));

        -- O trabalho e a comida de cada cidade no mês (o resto está em demography_result).
        create table city_month(
            run_id integer not null references demography_run(id), place_id integer not null,
            workers integer not null, farmers integer not null, idle integer not null,
            food_made real not null, food_eaten real not null, food_need real not null, food_stock real not null,
            primary key (run_id, place_id));

        -- A gente de cada cidade no fim do mês, por ocupação. Cultura e religião vazias = desconhecidas.
        create table population_group(
            run_id integer not null references demography_run(id), place_id integer not null,
            occupation text not null check (occupation in ('campones','mineiro','artesao','comerciante','elite','sem_trabalho')),
            culture_id integer references entity(id), religion_id integer references entity(id),
            people integer not null check (people > 0));
        create index population_group_place on population_group(run_id, place_id);
        """;

    // O que uma cidade sem perfil explora sozinha: minérios de uso antigo. Vira um perfil comum, que o autor edita.
    static readonly string[] AutoMinerals =
        ["cobre", "estanho", "ferro", "chumbo", "ouro", "prata", "sal", "calcario", "marmore", "granito", "argila", "areia", "carvao"];
    const string AutoProfileName = "Mineração das cidades";

    // Com metade da gente plantando e cada um rendendo 4, a cidade se alimenta até ocupar esta parte do máximo da terra: 2x = −ln(1 − x).
    // Assim "a densidade que a terra sustenta" é de fato a gente que ela sustenta (nessas condições; ver Sustained).
    const double FullLand = 0.797;

    /// Uma cidade com população no começo do mês e como ela reparte a gente que trabalha.
    sealed class CityPlan
    {
        public long Settlement, Place, Subject, Workers, Hand, Farmers, Pool, Services;
        public double Lat, Lon, ReachKm, People, LandMax, Stock;
        public bool HasProfile;
    }

    /// O chão do mês: os bens, as ocorrências, os mapas e o que já saiu de cada jazida, lidos uma vez só para todas as cidades.
    sealed class Ground
    {
        public required Terrain Terrain;
        public required System.Collections.Generic.Dictionary<long, Territory> Maps;
        public long T;
        public ILookup<long, Spot> Spots = null!;
        public required System.Collections.Generic.Dictionary<long, Good> Goods;
        public System.Collections.Generic.Dictionary<long, double> Net = new();  // renovado − extraído, por ocorrência
    }

    sealed record Spot(long Id, bool Area, Vec At, object? Reserve, string Policy, double Quality);

    Ground GroundAt(long t, Terrain terrain, System.Collections.Generic.Dictionary<long, Territory> maps) => new()
    {
        Terrain = terrain, Maps = maps, T = t, Goods = GoodsById(),
        Spots = _db.Rows("""
            select o.type_id, o.id, o.kind, o.lat, o.lon, o.reserve, o.reserve_policy, t.mineral, o.grade, o.deposit
            from resource_occurrence o join resource_type t on t.id = o.type_id
            where (valid_from is null or valid_from <= @0) and (valid_to is null or @0 < valid_to)
            """, t).ToLookup(r => Convert.ToInt64(r[0]), r => new Spot(Convert.ToInt64(r[1]), Str(r[2]) == "area",
                r[3] == null ? default : Vec.FromLatLon(Convert.ToDouble(r[3]), Convert.ToDouble(r[4])), r[5], Str(r[6]),
                Quality(Str(r[7]), r[8], Str(r[9]), r[3] == null ? 0 : Convert.ToDouble(r[3]), r[4] == null ? 0 : Convert.ToDouble(r[4])))),
    };

    // ---- a terra ----

    /// Quanta gente a terra de cada cidade alimenta no máximo (rações por mês). Um pedaço de terra ao alcance de duas é da mais perto.
    void FillLand(List<CityPlan> cities, Terrain terrain, Territory? biomes)
    {
        double density = DemographyParam("densidade"), water = DemographyParam("agua");
        var factor = Enumerable.Range(0, 13).Select(b => DemographyParam($"bioma.{b}")).ToArray();
        var owner = new System.Collections.Generic.Dictionary<int, (int City, double Km)>();
        var disk = new List<int>();
        var weights = new List<float>();
        for (int i = 0; i < cities.Count; i++)
        {
            var c = cities[i];
            if (c.People <= 0) continue;  // cidade vazia não ocupa a terra das outras
            var dir = EvronGeo.Dir(c.Lat, c.Lon);
            terrain.DiskInto(dir, Math.Max(c.ReachKm, 0.01), disk, weights);
            int own = terrain.PixelOf(dir);
            if (!disk.Contains(own)) disk.Add(own);
            foreach (int p in disk)
            {
                double km = p == own ? 0 : EvronGeo.Angle(terrain.DirOf(p), dir) * EvronGeo.RadiusKm;
                if (!owner.TryGetValue(p, out var o) || km < o.Km) owner[p] = (i, km);
            }
        }
        foreach (var (p, o) in owner)
        {
            int biome = biomes?.Get(p) ?? 0;
            double f = terrain.Water(p) ? water : factor[biome is >= 0 and <= 12 ? biome : 0];
            cities[o.City].LandMax += Territory.RowCellKm2(p / terrain.Size.X, terrain.Size.X, terrain.Size.Y) * density * f / FullLand;
        }
    }

    /// As rações que n camponeses tiram da terra: perto de `rende` cada um com terra de sobra, cada vez menos quando ela enche.
    static double Harvest(double n, double yields, double landMax) => landMax <= Eps ? 0 : landMax * (1 - Math.Exp(-yields * n / landMax));

    /// Quantos camponeses tiram q rações (infinito se a terra não dá).
    static double FarmersFor(double q, double yields, double landMax) =>
        q <= 0 ? 0 : q >= landMax ? double.PositiveInfinity : -landMax / yields * Math.Log(1 - q / landMax);

    /// A gente que a cidade consegue alimentar se todos os que trabalham plantarem (share = a parte que trabalha).
    static double Sustained(double share, double yields, double landMax)
    {
        double people = landMax;
        for (int i = 0; i < 60; i++) people = Harvest(people * share, yields, landMax);
        return people;
    }

    // ---- o trabalho ----

    /// As cidades com população em número em t e como cada uma reparte a gente, e a comida que uma manda para a outra. Os trabalhadores são os de SyncCityEconomies.
    (List<CityPlan> Cities, List<Shipment> Sent) PlanCities(long t, Terrain terrain, Territory? biomes)
    {
        var cities = _db.Rows("""
            select s.id, p.id, x.subject_id, p.lat, p.lon, s.reach_km, x.low, s.workers,
                   coalesce((select sum(a.workers) from activity a where a.settlement_id = s.id and a.profile_id is null), 0),
                   coalesce((select b.qty from stock_balance b where b.settlement_id = s.id and b.good_id = @1), 0),
                   exists (select 1 from settlement_profile y where y.settlement_id = s.id)
            from settlement s join place p on p.id = s.place_id join population_estimate x on x.id = (
                select y.id from population_estimate y where y.place_id = p.id and y.t <= @0 and y.level is null and y.low = y.high
                order by y.t desc, y.id desc limit 1)
            where p.kind = 'assentamento' order by p.id
            """, t, Food).Select(r => new CityPlan
        {
            Settlement = Convert.ToInt64(r[0]), Place = Convert.ToInt64(r[1]), Subject = Convert.ToInt64(r[2]), Lat = Convert.ToDouble(r[3]),
            Lon = Convert.ToDouble(r[4]), ReachKm = Convert.ToDouble(r[5]), People = Convert.ToDouble(r[6]), Workers = Convert.ToInt64(r[7]),
            Hand = Math.Min(Convert.ToInt64(r[8]), Convert.ToInt64(r[7])), Stock = Convert.ToDouble(r[9]), HasProfile = Convert.ToInt64(r[10]) == 1,
        }).ToList();
        FillLand(cities, terrain, biomes);
        var later = LaterMoves(t);
        double yields = DemographyParam("rende"), months = DemographyParam("reserva_meses");
        double services = DemographyParam("servicos") / 100, mining = DemographyParam("extracao") / 100;
        foreach (var c in cities)
        {
            c.Stock -= later.GetValueOrDefault((c.Settlement, Food));
            // Planta para comer e encher o celeiro devagar; com celeiro de sobra, planta menos.
            double want = c.People * (c.Stock < months * c.People ? 1.1 : c.Stock > 2 * months * c.People ? 0.9 : 1.0);
            long free = c.Workers - c.Hand;
            c.Farmers = (long)Math.Min(free, Math.Ceiling(Math.Min(FarmersFor(want, yields, c.LandMax), free)));
        }
        var sent = PlanTrade(cities, yields, months, services, mining);
        foreach (var c in cities) (c.Services, c.Pool) = Rest(c, c.Workers - c.Hand - c.Farmers, services, mining);
        return (cities, sent);
    }

    /// A gente que sobra dos camponeses: comércio e elite, e a dos perfis (ou das minas, sem perfil).
    static (long Services, long Pool) Rest(CityPlan c, long free, double services, double mining)
    {
        long servants = Math.Min(free / 2, (long)Math.Round(c.Workers * services));  // sobrando pouca gente, metade fica para as minas
        free -= servants;
        return (servants, c.HasProfile ? free : Math.Min(free, (long)Math.Round(c.Workers * mining)));
    }

    /// O que foi movimentado depois de t (só há quando se refaz o passado): o saldo de hoje menos isto é o saldo em t.
    System.Collections.Generic.Dictionary<(long Settlement, long Good), double> LaterMoves(long t) =>
        _db.Rows("select settlement_id, good_id, sum(qty) from stock_movement where t > @0 group by 1, 2", t)
            .ToDictionary(r => (Convert.ToInt64(r[0]), Convert.ToInt64(r[1])), r => Convert.ToDouble(r[2]));

    /// O perfil das cidades que não têm nenhum (0 = o mundo não tem minérios). Nasce uma vez; apagado pelo autor, não volta.
    long AutoProfile()
    {
        if (_db.Scalar("select value from economy_setting where key = 'perfil_auto'") is object saved)
            return _db.Scalar("select id from profile where id = @0", (long)Convert.ToDouble(saved)) is long id ? id : 0;
        var goods = _db.Rows("select id, mineral from resource_type where mineral is not null").Where(r => AutoMinerals.Contains(Str(r[1]))).ToList();
        if (goods.Count == 0) return 0;
        long made = CreateProfile(AutoProfileName);
        foreach (var g in goods) SetProfileGood(made, Convert.ToInt64(g[0]), 1);
        _db.Run("insert into economy_setting(key, value) values ('perfil_auto', @0)", made);
        return made;
    }

    // ---- o mês ----

    /// O mês [start, end) do mundo: trabalho, produção, consumo e população, tudo ou nada. layers: {bem: camada pintada}; biomes: a camada
    /// "bioma" (null = fator "sem bioma"); countries: a dos países (de quem é cada venda). {ran: false} se o mês já foi feito; senão {ran: true, cities, activities}.
    public Dictionary RunWorldMonth(long start, long end, long seed, Terrain terrain, Dictionary layers, Territory? biomes, Territory? countries)
    {
        if (end <= start) throw new ArgumentException("o mês termina antes de começar");
        if (MonthDone(end) || DemographyMonthDone(end)) return new Dictionary { ["ran"] = false };
        return _db.Tx(() =>
        {
            SyncCityEconomies(start);  // cidades novas e a gente do começo do mês
            var ground = GroundAt(start, terrain, Maps(layers));
            var (cities, sent) = PlanCities(start, terrain, biomes);
            DistributeAll(cities, ground);
            var (run, works) = Produce(start, end, ground);
            FixNegative(run, end);
            var sold = LiveMonth(start, end, seed, run, cities, sent, works);
            MintSales(run, start, end, cities, sold, countries);
            Prune(end);
            return new Dictionary { ["ran"] = true, ["cities"] = cities.Count, ["activities"] = works.Count };
        });
    }

    /// Ao refazer o passado, uma retirada antiga do autor pode não caber mais no estoque: sai só o que havia.
    void FixNegative(long run, long end)
    {
        var later = LaterMoves(end);
        if (later.Count == 0 && _db.Scalar("select 1 from stock_balance where qty < -1e-6 limit 1") == null) return;
        foreach (var r in _db.Rows("select settlement_id, good_id, qty from stock_balance"))
        {
            var key = (Convert.ToInt64(r[0]), Convert.ToInt64(r[1]));
            double have = Convert.ToDouble(r[2]) - later.GetValueOrDefault(key);
            if (have < -1e-6)
                _db.Run("insert into stock_movement(settlement_id, good_id, t, qty, reason, run_id, note) values (@0, @1, @2, @3, 'consumo', @4, @5)",
                    key.Item1, key.Item2, end, -have, run, "a retirada do autor não cabia no estoque: saiu só o que havia");
        }
    }

    /// Os detalhes de cada mês ficam por dois anos; depois, a gente por ocupação só do fim de cada ano. Estoque e população ficam sempre.
    void Prune(long end)
    {
        const long Year = 365L * 86400;
        long old = end - 2 * Year;
        _db.Run("delete from production_result where run_id in (select id from production_run where month_end <= @0 and month_end > @1 and engine = @2)",
            old, old - Year, ProductionEngine);
        _db.Run("delete from trade where run_id in (select id from production_run where month_end <= @0 and month_end > @1 and month_end % @2 <> 0)", old, old - Year, Year);
        _db.Run("delete from population_group where run_id in (select id from demography_run where month_end <= @0 and month_end > @1 and month_end % @2 <> 0)",
            old, old - Year, Year);
    }

    /// Apaga os meses do sistema atual que terminam depois de `from`: produção, consumo, renovação e população. Ficam as intervenções e os números
    /// do autor, e os meses do sistema antigo. Quem chama refaz os meses. Devolve quantos apagou.
    public long ResetWorld(long from) => _db.Tx(() =>
    {
        const string Runs = "select id from production_run where month_end > @0 and engine = @1";
        _db.Run($"update occurrence_state set regrown = regrown - coalesce((select sum(g.qty) from regrowth g where g.occurrence_id = occurrence_state.occurrence_id and g.run_id in ({Runs})), 0)",
            from, ProductionEngine);
        foreach (string table in new[] { "regrowth", "production_result", "trade", "money_month", "stock_movement" })
            _db.Run($"delete from {table} where run_id in ({Runs})", from, ProductionEngine);
        const string Lives = "select id from demography_run where month_end > @0 and model = @1";
        _db.Run($"""
            delete from population_estimate where source = @2 and t in (select month_end from demography_run where id in ({Lives}))
                and id not in (select denominator_id from distribution where denominator_id is not null)
            """, from, DemographyModel, DemographySource);
        foreach (string table in new[] { "city_month", "population_group", "demography_result" })
            _db.Run($"delete from {table} where run_id in ({Lives})", from, DemographyModel);
        _db.Run("delete from production_run where month_end > @0 and engine = @1", from, ProductionEngine);
        return (long)_db.Run("delete from demography_run where month_end > @0 and model = @1", from, DemographyModel);
    });

    /// O começo do primeiro mês do sistema atual (Forever = nenhum): recalcular não vai antes dele.
    public long WorldFirstMonth() => _db.Scalar("select min(month_start) from demography_run where model = @0", DemographyModel) is long t ? t : Forever;

    // ---- entender ----

    static readonly System.Collections.Generic.Dictionary<string, string> Occupations = new()
    {
        ["campones"] = "Camponeses", ["mineiro"] = "Mineiros", ["artesao"] = "Artesãos", ["comerciante"] = "Comerciantes",
        ["elite"] = "Elite", ["sem_trabalho"] = "Sem trabalho",
    };

    /// A cidade no último mês calculado até t: {} se nenhum; senão {text (o que aconteceu, em frases), before, after, food_made, food_eaten,
    /// food_need, food_stock, workers, farmers, idle, groups: [{occupation, name, people}]}.
    public Dictionary CityReport(long placeId, long t)
    {
        var rows = _db.Rows("""
            select r.id, x.before, x.after, x.famine, x.status, m.workers, m.farmers, m.idle, m.food_made, m.food_eaten, m.food_need, m.food_stock
            from demography_run r join demography_result x on x.run_id = r.id join city_month m on m.run_id = r.id and m.place_id = x.place_id
            where x.place_id = @0 and r.month_end <= @1 order by r.month_end desc limit 1
            """, placeId, t);
        if (rows.Count == 0) return new Dictionary();
        var v = rows[0];
        double D(int i) => Convert.ToDouble(v[i]);
        double change = D(2) - D(1), need = D(10), missing = need > 0 ? 1 - D(9) / need : 0;
        string text = Str(v[4]) == "fixado" ? $"O autor fixou {People(D(2))} pessoas."
            : Math.Abs(change) < 0.5 ? "A população ficou igual." : $"{(change > 0 ? "Cresceu" : "Perdeu")} {People(Math.Abs(change))} pessoas.";
        if (missing > 0.005) text += $" Faltou {Math.Max(1, Math.Round(missing * 100))}% da comida" + (D(3) > 0 ? $" e {People(D(3))} morreram de fome." : ".");
        else if (need > 0) text += D(11) / need >= 1 ? $" Há comida guardada para {People(Math.Floor(D(11) / need))} {(D(11) / need < 2 ? "mês" : "meses")}." : " Há comida, mas quase nada guardado.";
        if (D(5) > 0 && D(7) / D(5) >= 0.1) text += $" {Math.Round(D(7) / D(5) * 100)}% dos que trabalham estão sem trabalho.";
        var groups = new Array<Dictionary>(_db.Rows("select occupation, sum(people) from population_group where run_id = @0 and place_id = @1 group by 1 order by 2 desc", v[0], placeId)
            .Select(g => new Dictionary { ["occupation"] = Str(g[0]), ["name"] = Occupations[Str(g[0])], ["people"] = Convert.ToInt64(g[1]) }));
        return new Dictionary
        {
            ["text"] = text, ["before"] = D(1), ["after"] = D(2), ["workers"] = Convert.ToInt64(v[5]), ["farmers"] = Convert.ToInt64(v[6]),
            ["idle"] = Convert.ToInt64(v[7]), ["food_made"] = D(8), ["food_eaten"] = D(9), ["food_need"] = need, ["food_stock"] = D(11), ["groups"] = groups,
        };
    }
}
