using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// Produção: povoados com trabalhadores e estoque. A cada mês do calendário cada pessoa posta num bem produz o que o bem diz
/// (resource_type.per_person, na unidade dele). Quem está em cada bem vem dos perfis (RegistryProfiles.cs) e, como exceção, de
/// atividades postas à mão. Não há receitas nem insumos. Contratos em docs/recursos/contratos.md.
///
/// · Os bens são os tipos de recurso (resource_type). Fabricado (categoria manufatura): produzido em qualquer povoado.
///   Da natureza: precisa de uma ocorrência do bem ao alcance. Renovável (por padrão vegetação e animal): ela nunca acaba.
///   Não renovável (mineral e sem categoria): precisa de quantidade, e a produção a gasta.
/// · Estoque = soma das movimentações (stock_movement). Nunca fica negativo.
/// · Reserva de uma ocorrência = a quantidade do autor − o extraído + o que se renovou (occurrence_state). A política do autor
///   pode repor a reserva (magia) ou bloqueá-la.
/// · O mês processado fica registrado (production_run) na MESMA transação dos estoques e da renovação: o mesmo mês não roda duas vezes.
/// · Configuração e intervenções NÃO têm desfazer: as movimentações são histórico.
public partial class Registry
{
    public const string ProductionEngine = "producao-4";  // 4: no mesmo mês da população (RegistryEconomy.cs)
    const double Eps = 1e-9;

    const string ProductionMigration = """
        alter table resource_occurrence add column reserve real check (reserve is null or reserve >= 0);

        create table settlement(
            id integer primary key autoincrement,
            world_id integer not null default 1 references world(id),
            name text not null,
            lat real not null check (lat >= -90 and lat <= 90),
            lon real not null check (lon >= -180 and lon <= 180),
            workers integer not null default 0 check (workers >= 0),
            reach_km real not null default 50 check (reach_km >= 0 and reach_km <= 1000),
            created_at integer not null default (unixepoch()));

        create table recipe(
            id integer primary key autoincrement,
            name text not null,
            kind text not null check (kind in ('extracao','fabricacao')),
            output_id integer not null,
            output_qty real not null check (output_qty > 0),
            labor_days real not null check (labor_days > 0),
            created_at integer not null default (unixepoch()));
        create table recipe_input(
            recipe_id integer not null references recipe(id),
            good_id integer not null,
            qty real not null check (qty > 0),
            primary key (recipe_id, good_id));

        create table activity(
            id integer primary key autoincrement,
            settlement_id integer not null references settlement(id),
            recipe_id integer not null,
            workers integer not null check (workers >= 0),
            position integer not null);
        create index activity_settlement on activity(settlement_id, position);

        create table production_run(
            id integer primary key autoincrement,
            month_start integer not null,
            month_end integer not null unique,
            engine text not null,
            recorded_at integer not null default (unixepoch()));
        create table stock_movement(
            id integer primary key autoincrement,
            settlement_id integer not null references settlement(id),
            good_id integer not null,
            t integer not null,
            qty real not null check (qty <> 0),
            reason text not null check (reason in ('producao','consumo','intervencao')),
            run_id integer references production_run(id),
            occurrence_id integer,
            note text);
        create index stock_movement_place on stock_movement(settlement_id, good_id);
        create index stock_movement_occurrence on stock_movement(occurrence_id) where occurrence_id is not null;
        create table production_result(
            run_id integer not null references production_run(id),
            activity_id integer not null,
            settlement_id integer not null,
            cycles real not null,
            produced real not null,
            note text not null,
            primary key (run_id, activity_id));
        """;

    // As receitas saem: o perfil passa a listar bens, a atividade aponta para o bem e cada bem diz quanto uma pessoa produz por mês
    // (convertido da primeira receita dele: saída × 30 ÷ pessoas-dia). Duas atividades do mesmo bem viram uma. Saem também as
    // capacidades, que só serviam às receitas. A cópia do mundo feita antes de migrar guarda tudo o que saiu.
    const string NoRecipesMigration = """
        alter table resource_type add column per_person real check (per_person is null or per_person > 0);
        alter table resource_type add column renewable integer check (renewable is null or renewable in (0, 1));
        update resource_type set per_person =
            (select r.output_qty * 30.0 / r.labor_days from recipe r where r.output_id = resource_type.id order by r.id limit 1);
        create table profile_good(
            profile_id integer not null references profile(id),
            good_id integer not null,
            weight real not null check (weight > 0),
            primary key (profile_id, good_id));
        insert into profile_good
            select x.profile_id, r.output_id, sum(x.weight) from profile_recipe x join recipe r on r.id = x.recipe_id group by 1, 2;
        create table activity_new(
            id integer primary key autoincrement,
            settlement_id integer not null references settlement(id),
            good_id integer not null,
            workers integer not null check (workers >= 0),
            position integer not null,
            profile_id integer references profile(id));
        insert into activity_new
            select min(a.id), a.settlement_id, r.output_id, sum(a.workers), min(a.position), min(a.profile_id)
            from activity a join recipe r on r.id = a.recipe_id group by a.settlement_id, r.output_id, a.profile_id is null;
        -- o resultado de um mês aponta para o id da atividade: um id antigo não pode voltar em outra
        delete from sqlite_sequence where name = 'activity_new';
        insert into sqlite_sequence select 'activity_new', seq from sqlite_sequence where name = 'activity';
        drop table activity;
        alter table activity_new rename to activity;
        create index activity_settlement on activity(settlement_id, position);
        drop table profile_recipe;
        drop table recipe_requirement;
        drop table recipe_input;
        drop table recipe;
        drop table settlement_capability;
        drop table capability;
        """;

    // Toda cidade tem economia: a linha em settlement é criada sozinha (SyncCityEconomies). Os trabalhadores seguem a % padrão do
    // mundo, a % própria da cidade (work_pct) ou um número digitado (work_manual = 1, como eram os povoados de antes). O gatilho solta o
    // vínculo quando a cidade é apagada, inclusive por um desfazer.
    const string CityEconomyMigration = """
        alter table settlement add column work_manual integer not null default 1;
        update settlement set work_manual = 0 where work_pct is not null;
        create table economy_setting(key text primary key, value real not null);
        create trigger place_gone before delete on place begin update settlement set place_id = null where place_id = old.id; end;
        """;

    /// Quanto da população trabalha nas cidades sem escolha própria, em %. Metade até o autor definir.
    public double WorldWorkShare() => Convert.ToDouble(_db.Scalar("select coalesce((select value from economy_setting where key = 'work_pct'), 50)"));

    public void SetWorldWorkShare(double pct)
    {
        if (!(pct >= 0 && pct <= 100)) throw new ArgumentException("a parte que trabalha vai de 0 a 100%");
        _db.Run("insert into economy_setting(key, value) values ('work_pct', @0) on conflict(key) do update set value = @0", pct);
    }

    /// Põe em dia a economia das cidades no instante t: cria a de quem não tem, tira a de uma cidade que deixou de existir sem nada
    /// nela, e refaz os trabalhadores de quem segue uma % da população.
    public void SyncCityEconomies(long t) => _db.Tx(() =>
    {
        _db.Run("""
            delete from settlement where place_id is null and work_manual = 0
                and not exists (select 1 from activity a where a.settlement_id = settlement.id)
                and not exists (select 1 from settlement_profile x where x.settlement_id = settlement.id)
                and not exists (select 1 from stock_movement m where m.settlement_id = settlement.id)
            """);
        _db.Run("""
            insert into settlement(name, lat, lon, workers, place_id, work_manual)
                select p.name, p.lat, p.lon, 0, p.id, 0 from place p
                where p.kind = 'assentamento' and not exists (select 1 from settlement s where s.place_id = p.id)
            """);
        double world = WorldWorkShare();
        foreach (var r in _db.Rows("""
            select s.id, s.workers, coalesce(s.work_pct, @1),
                   (select x.low from population_estimate x where x.place_id = s.place_id and x.t <= @0 and x.level is null and x.low = x.high
                    order by x.t desc, x.id desc limit 1)
            from settlement s where s.work_manual = 0
            """, t, world))
        {
            if (r[3] == null) continue;  // sem população não há de onde tirar o número
            long workers = (long)Math.Round(Convert.ToDouble(r[3]) * Convert.ToDouble(r[2]) / 100.0);
            if (workers != Convert.ToInt64(r[1])) _db.Run("update settlement set workers = @0 where id = @1", workers, r[0]);
        }
        return 0;
    });

    /// A cidade volta a seguir a % padrão do mundo.
    public void FollowWorldShare(long id)
    {
        if (_db.Run("update settlement set work_manual = 0, work_pct = null where id = @0", id) == 0) throw new ArgumentException($"a cidade {id} não existe");
    }

    // ---- povoados ----

    // O povoado é a economia de uma cidade (um lugar 'assentamento'): aponta para ela, com o mesmo nome e o mesmo ponto. Os povoados que já
    // existiam viram cidades novas no lugar deles (sem país: o autor liga depois, pela ficha). work_pct: a parte da população que trabalha,
    // escolhida pelo autor (vazio = os trabalhadores foram digitados direto).
    const string SettlementCityMigration = """
        alter table settlement add column place_id integer references place(id);
        alter table settlement add column work_pct real check (work_pct is null or (work_pct >= 0 and work_pct <= 100));
        insert into place(name, kind, lat, lon, radius_km, note)
            select name, 'assentamento', lat, lon, 0, 'evron:povoado:' || id from settlement;
        update settlement set place_id = (select p.id from place p where p.note = 'evron:povoado:' || settlement.id);
        update place set note = null where note like 'evron:povoado:%';
        create unique index settlement_place on settlement(place_id) where place_id is not null;
        """;

    /// Um povoado num lugar novo: cria a cidade (o lugar) e a economia dela.
    public long CreateSettlement(string name, double lat, double lon, long workers)
    {
        CheckPoint(lat, lon);
        if (workers < 0) throw new ArgumentException("trabalhadores não podem ser negativos");
        name = Clean(name);
        return _db.Tx(() =>
        {
            long place = AddPlace(name, "assentamento", lat, lon, 0, "");
            return _db.Insert("insert into settlement(name, lat, lon, workers, place_id) values (@0, @1, @2, @3, @4)", name, lat, lon, workers, place);
        });
    }

    /// A economia de uma cidade que já existe (com o nome e o ponto dela). Recusa um lugar que não é cidade ou que já tem povoado.
    public long CreateSettlementInCity(long placeId, long workers)
    {
        if (workers < 0) throw new ArgumentException("trabalhadores não podem ser negativos");
        var p = _db.Rows("select name, lat, lon, kind from place where id = @0", placeId);
        if (p.Count == 0 || Str(p[0][3]) != "assentamento") throw new ArgumentException("o lugar não é uma cidade");
        if (_db.Scalar("select 1 from settlement where place_id = @0", placeId) != null) throw new ArgumentException("esta cidade já tem economia");
        return _db.Insert("insert into settlement(name, lat, lon, workers, place_id) values (@0, @1, @2, @3, @4)",
            Str(p[0][0]), Convert.ToDouble(p[0][1]), Convert.ToDouble(p[0][2]), workers, placeId);
    }

    /// As cidades (lugares 'assentamento'), por nome: {place_id, name, country ("" = sem país), population (NaN = sem número na data),
    /// settlement_id (0 = ainda sem economia)}. population: a estimativa exata mais recente até t.
    public Array<Dictionary> Cities(long t) => new(_db.Rows("""
            select p.id, p.name,
                   coalesce((select n.name from presence x join entity e on e.id = x.entity_id join entity_name n on n.entity_id = e.id
                             where x.place_id = p.id and e.kind = 'pais' and n.role = 'principal' and n.valid_from <= @0 and @0 < n.valid_to limit 1), ''),
                   (select x.low from population_estimate x where x.place_id = p.id and x.t <= @0 and x.level is null and x.low = x.high
                    order by x.t desc, x.id desc limit 1),
                   coalesce((select s.id from settlement s where s.place_id = p.id), 0)
            from place p where p.kind = 'assentamento' order by p.name collate nocase, p.id
            """, t).Select(r => new Dictionary
        {
            ["place_id"] = Convert.ToInt64(r[0]), ["name"] = Str(r[1]), ["country"] = Str(r[2]),
            ["population"] = r[3] == null ? double.NaN : Convert.ToDouble(r[3]), ["settlement_id"] = Convert.ToInt64(r[4]),
        }));

    /// Nome, trabalhadores e alcance (km até onde o povoado chega para extrair). Menos trabalhadores que os já postos em atividades é
    /// aceito: no mês, as atividades de cima na lista ficam com eles e as de baixo ficam sem. O nome é o da cidade: muda nos dois.
    public void SetSettlement(long id, string name, long workers, double reachKm)
    {
        if (workers < 0) throw new ArgumentException("trabalhadores não podem ser negativos");
        if (!(reachKm >= 0 && reachKm <= 1000)) throw new ArgumentException("o alcance vai de 0 a 1000 km");
        name = Clean(name);
        _db.Tx(() =>
        {
            if (_db.Run("update settlement set name = @0, workers = @1, reach_km = @2 where id = @3", name, workers, reachKm, id) == 0)
                throw new ArgumentException($"a cidade {id} não existe");
            return _db.Run("update place set name = @0 where id = (select place_id from settlement where id = @1)", name, id);
        });
    }

    /// A % própria da cidade (NaN = não segue %: os trabalhadores são o número digitado).
    public void SetSettlementShare(long id, double pct)
    {
        if (!double.IsNaN(pct) && !(pct >= 0 && pct <= 100)) throw new ArgumentException("a parte que trabalha vai de 0 a 100%");
        if (_db.Run("update settlement set work_pct = @0, work_manual = @1 where id = @2", double.IsNaN(pct) ? null : pct, double.IsNaN(pct) ? 1 : 0, id) == 0)
            throw new ArgumentException($"a cidade {id} não existe");
    }

    /// Move o povoado e a cidade dele (são o mesmo lugar).
    public void MoveSettlement(long id, double lat, double lon)
    {
        CheckPoint(lat, lon);
        _db.Tx(() =>
        {
            if (_db.Run("update settlement set lat = @0, lon = @1 where id = @2", lat, lon, id) == 0) throw new ArgumentException($"a cidade {id} não existe");
            return _db.Run("update place set lat = @0, lon = @1 where id = (select place_id from settlement where id = @2)", lat, lon, id);
        });
    }

    /// Exclui um povoado criado por engano. Recusa se ele já tem histórico de estoque (o histórico não some).
    public void DeleteSettlement(long id)
    {
        if (Convert.ToInt64(_db.Scalar("select count(*) from stock_movement where settlement_id = @0", id)) > 0)
            throw new ArgumentException("esta cidade já tem histórico de estoque e não pode ser excluída");
        _db.Tx(() =>
        {
            var place = _db.Scalar("select place_id from settlement where id = @0", id);
            _db.Run("delete from activity where settlement_id = @0", id);
            _db.Run("delete from settlement_profile where settlement_id = @0", id);
            if (_db.Run("delete from settlement where id = @0", id) == 0) throw new ArgumentException($"a cidade {id} não existe");
            // A cidade fica se a ficha de alguém a usa; criada só para este povoado, sai junto.
            if (place != null) _db.Run("""
                delete from place where id = @0 and not exists (select 1 from presence where place_id = @0)
                    and not exists (select 1 from population_estimate where place_id = @0) and not exists (select 1 from distribution where place_id = @0)
                """, place);
            return 0;
        });
    }

    /// {id, name, lat, lon, workers, reach_km, assigned (trabalhadores postos em atividades), place_id (a cidade; 0 = nenhuma),
    /// work_pct (NaN = digitados direto), population (a da cidade em t; NaN = sem número)}, por nome.
    public Array<Dictionary> Settlements() => SettlementsAt(long.MaxValue);

    public Array<Dictionary> SettlementsAt(long t) => new(_db.Rows("""
            select s.id, s.name, s.lat, s.lon, s.workers, s.reach_km, coalesce((select sum(a.workers) from activity a where a.settlement_id = s.id), 0),
                   coalesce(s.place_id, 0), s.work_pct,
                   (select x.low from population_estimate x where x.place_id = s.place_id and x.t <= @0 and x.level is null and x.low = x.high
                    order by x.t desc, x.id desc limit 1),
                   s.work_manual, (select count(*) from settlement_profile x where x.settlement_id = s.id)
            from settlement s order by s.name collate nocase, s.id
            """, t).Select(r => new Dictionary
        {
            ["id"] = Convert.ToInt64(r[0]), ["name"] = Str(r[1]), ["lat"] = Convert.ToDouble(r[2]), ["lon"] = Convert.ToDouble(r[3]),
            ["workers"] = Convert.ToInt64(r[4]), ["reach_km"] = Convert.ToDouble(r[5]), ["assigned"] = Convert.ToInt64(r[6]),
            ["place_id"] = Convert.ToInt64(r[7]), ["work_pct"] = r[8] == null ? double.NaN : Convert.ToDouble(r[8]),
            ["population"] = r[9] == null ? double.NaN : Convert.ToDouble(r[9]),
            ["follows_world"] = Convert.ToInt64(r[10]) == 0 && r[8] == null, ["profiles"] = Convert.ToInt64(r[11]),
        }));

    // ---- bens ----

    bool GoodExists(long id) => _db.Scalar("select 1 from resource_type where id = @0", id) != null;

    static string Num(double v) => Math.Abs(v - Math.Round(v)) < 1e-9 ? Math.Round(v).ToString("#,0", Pt) : v.ToString("#,0.##", Pt);

    static readonly System.Globalization.CultureInfo Pt = System.Globalization.CultureInfo.GetCultureInfo("pt-BR");

    System.Collections.Generic.Dictionary<long, (string Name, string Unit)> GoodNames() =>
        _db.Rows("select id, name, coalesce(unit, '') from resource_type").Append([Food, FoodName, FoodUnit])
            .ToDictionary(r => Convert.ToInt64(r[0]), r => (Str(r[1]), Str(r[2])));

    sealed record Good(string Name, string Unit, string Category, bool Renewable, double PerPerson, string Mineral)
    {
        public bool Made => Category == "manufatura";
    }

    System.Collections.Generic.Dictionary<long, Good> GoodsById() =>
        _db.Rows("select id, name, coalesce(unit, ''), coalesce(category, ''), renewable, coalesce(per_person, 1), mineral from resource_type")
            .ToDictionary(r => Convert.ToInt64(r[0]), r => new Good(Str(r[1]), Str(r[2]), Str(r[3]),
                IsRenewable(Str(r[3]), r[4]), Convert.ToDouble(r[5]), Str(r[6])));

    /// Sem escolha do autor, a categoria decide: vegetação e animal se renovam; mineral (e sem categoria) acaba.
    static bool IsRenewable(string category, object? chosen) => chosen != null ? Convert.ToInt64(chosen) == 1 : category is "vegetal" or "animal";

    /// Quanto uma pessoa produz do bem por mês (na unidade dele) e se o recurso é renovável.
    public ResourceEdit SetGoodProduction(long id, double perPerson, bool renewable)
    {
        if (!(perPerson > 0 && double.IsFinite(perPerson))) throw new ArgumentException("cada pessoa produz uma quantidade maior que zero");
        return Change("resource_type", TypeColumns, id, () => _db.Run("update resource_type set per_person = @0, renewable = @1 where id = @2",
            perPerson, renewable ? 1 : 0, id));
    }

    // ---- atividades ----

    /// Põe gente à mão num bem (soma à atividade à mão que já houver dele). Recusa passar do total de trabalhadores do povoado.
    public long AddActivity(long settlementId, long goodId, long workers)
    {
        if (!GoodExists(goodId)) throw new ArgumentException("o produto não existe");
        var have = _db.Rows("select id, workers from activity where settlement_id = @0 and good_id = @1 and profile_id is null", settlementId, goodId);
        if (have.Count > 0)
        {
            long id = Convert.ToInt64(have[0][0]);
            SetActivityWorkers(id, Convert.ToInt64(have[0][1]) + workers);
            return id;
        }
        CheckWorkers(settlementId, 0, workers);
        long position = Convert.ToInt64(_db.Scalar("select coalesce(max(position), 0) + 1 from activity where settlement_id = @0 and profile_id is null", settlementId));
        return _db.Insert("insert into activity(settlement_id, good_id, workers, position) values (@0, @1, @2, @3)", settlementId, goodId, workers, position);
    }

    public void SetActivityWorkers(long id, long workers)
    {
        var r = _db.Rows("select settlement_id from activity where id = @0", id);
        if (r.Count == 0) throw new ArgumentException($"a produção {id} não existe");
        CheckWorkers(Convert.ToInt64(r[0][0]), id, workers);
        _db.Run("update activity set workers = @0 where id = @1", workers, id);
    }

    void CheckWorkers(long settlementId, long exceptActivity, long workers)
    {
        if (workers < 0) throw new ArgumentException("trabalhadores não podem ser negativos");
        // Só as atividades à mão disputam a gente: as dos perfis ficam com o que sobra (DistributeWorkers).
        var s = _db.Rows("select workers, coalesce((select sum(workers) from activity where settlement_id = @0 and id <> @1 and profile_id is null), 0) from settlement where id = @0",
            settlementId, exceptActivity);
        if (s.Count == 0) throw new ArgumentException("a cidade não existe");
        long free = Convert.ToInt64(s[0][0]) - Convert.ToInt64(s[0][1]);
        if (workers > free) throw new ArgumentException($"só há {Math.Max(free, 0)} pessoas sem ocupação nesta cidade");
    }

    public void DeleteActivity(long id) => _db.Run("delete from activity where id = @0", id);

    /// O que impede cada bem neste povoado, em t: {good_id: motivo} ("" = dá para produzir). layers: {bem: a camada pintada dele}.
    public Dictionary GoodBlocks(long settlementId, long t, Terrain terrain, Dictionary layers) => GoodBlocks(settlementId, GroundAt(t, terrain, Maps(layers)));

    /// only: só estes bens (null = todos).
    Dictionary GoodBlocks(long settlementId, Ground ground, ICollection<long>? only = null)
    {
        var s = _db.Rows("select lat, lon, reach_km from settlement where id = @0", settlementId);
        if (s.Count == 0) throw new ArgumentException($"a cidade {settlementId} não existe");
        return Blocks(Convert.ToDouble(s[0][0]), Convert.ToDouble(s[0][1]), Convert.ToDouble(s[0][2]), ground, only);
    }

    static System.Collections.Generic.Dictionary<long, Territory> Maps(Dictionary layers)
    {
        var maps = new System.Collections.Generic.Dictionary<long, Territory>();
        foreach (var (key, value) in layers) maps[key.AsInt64()] = value.As<Territory>();
        return maps;
    }

    /// GoodBlocks de um ponto qualquer (serve também a uma cidade sem economia ainda).
    Dictionary Blocks(double lat, double lon, double reachKm, Ground ground, ICollection<long>? only = null)
    {
        var here = Vec.FromLatLon(lat, lon);
        var blocks = new Dictionary();
        foreach (long id in only ?? ground.Goods.Keys)
        {
            if (!ground.Goods.TryGetValue(id, out var good)) continue;
            string why = "";
            if (!good.Made)
            {
                var (sources, reason) = Sources(here, reachKm, id, good, ground, new(), new());
                // O motivo vale só sem fonte ou sem nada para tirar (como no mês).
                if (sources.Count == 0 || (!good.Renewable && sources.Sum(o => o.Weight) <= Eps))
                    why = char.ToUpper(reason.Replace("parou: ", "")[0]) + reason.Replace("parou: ", "")[1..];
            }
            blocks[id] = why;
        }
        return blocks;
    }

    /// As atividades do povoado (as à mão primeiro): {id, good_id, good, unit, per_person, workers, last (o que aconteceu no último
    /// mês processado), profile_id (0 = à mão), profile (o nome do perfil que a pôs)}.
    public Array<Dictionary> Activities(long settlementId)
    {
        var goods = GoodsById();
        var last = _db.Rows("""
            select r.activity_id, r.note from production_result r
            where r.settlement_id = @0 and r.run_id = (select max(run_id) from production_result where settlement_id = @0)
            """, settlementId).ToDictionary(r => Convert.ToInt64(r[0]), r => Str(r[1]));
        return new(_db.Rows("""
            select a.id, a.good_id, a.workers, coalesce(a.profile_id, 0), coalesce(p.name, '')
            from activity a left join profile p on p.id = a.profile_id
            where a.settlement_id = @0 order by a.profile_id is not null, a.position, a.id
            """, settlementId).Select(r =>
        {
            long id = Convert.ToInt64(r[0]), good = Convert.ToInt64(r[1]);
            var g = goods.GetValueOrDefault(good) ?? new Good("(produto que não existe mais)", "", "manufatura", false, 1, "");
            return new Dictionary
            {
                ["id"] = id, ["good_id"] = good, ["good"] = g.Name, ["unit"] = g.Unit, ["per_person"] = g.PerPerson,
                ["workers"] = Convert.ToInt64(r[2]), ["last"] = last.GetValueOrDefault(id, ""),
                ["profile_id"] = Convert.ToInt64(r[3]), ["profile"] = Str(r[4]),
            };
        }));
    }

    // ---- estoque ----

    /// O estoque do povoado hoje: {good_id, name, unit, qty}, só os bens com saldo.
    public Array<Dictionary> Stock(long settlementId) => StockAt(settlementId, long.MaxValue);

    /// Onde está um bem fabricado: os povoados com atividade que o produz ou com saldo dele. {settlement_id, name, workers (postos nessas
    /// atividades), qty (o saldo até t)}, por nome.
    public Array<Dictionary> GoodMakers(long goodId, long t) => new(_db.Rows("""
            select s.id, s.name,
                   coalesce((select sum(a.workers) from activity a where a.settlement_id = s.id and a.good_id = @0), 0),
                   coalesce((select sum(m.qty) from stock_movement m where m.settlement_id = s.id and m.good_id = @0 and m.t <= @1), 0)
            from settlement s
            where exists (select 1 from activity a where a.settlement_id = s.id and a.good_id = @0)
               or abs(coalesce((select sum(m.qty) from stock_movement m where m.settlement_id = s.id and m.good_id = @0 and m.t <= @1), 0)) > 1e-9
            order by s.name collate nocase, s.id
            """, goodId, t).Select(r => new Dictionary
        {
            ["settlement_id"] = Convert.ToInt64(r[0]), ["name"] = Str(r[1]), ["workers"] = Convert.ToInt64(r[2]), ["qty"] = Convert.ToDouble(r[3]),
        }));

    /// O estoque do povoado no instante t (a soma das movimentações até t): consultar uma data passada não muda nada.
    public Array<Dictionary> StockAt(long settlementId, long t)
    {
        var goods = GoodNames();
        return new(_db.Rows("select good_id, sum(qty) from stock_movement where settlement_id = @0 and t <= @1 group by good_id having abs(sum(qty)) > 1e-9", settlementId, t)
            .Select(r =>
            {
                long good = Convert.ToInt64(r[0]);
                var (name, unit) = goods.TryGetValue(good, out var g) ? g : ("(produto que não existe mais)", "");
                return new Dictionary { ["good_id"] = good, ["name"] = name, ["unit"] = unit, ["qty"] = Convert.ToDouble(r[1]) };
            }).OrderBy(d => (string)d["name"], StringComparer.Create(Pt, true)));
    }

    /// A soma dos estoques dos povoados que ficam em cada país (pelo território pintado), no instante t. É uma consulta: não há um
    /// segundo estoque que possa ser gasto. {country_id, country, good_id, name, unit, qty}. Povoado fora de país: country_id 0.
    public Array<Dictionary> StockByCountry(Territory countries, Terrain terrain, long t)
    {
        var sums = new System.Collections.Generic.Dictionary<(long Country, long Good), double>();
        var info = new System.Collections.Generic.Dictionary<long, (string Name, string Unit)>();
        foreach (var s in Settlements())
        {
            var p = Vec.FromLatLon((double)s["lat"], (double)s["lon"]);
            long country = countries.OwnerAt(new Vector3((float)p.X, (float)p.Y, (float)p.Z));
            foreach (var item in StockAt((long)s["id"], t))
            {
                long good = (long)item["good_id"];
                sums[(country, good)] = sums.GetValueOrDefault((country, good)) + (double)item["qty"];
                info[good] = ((string)item["name"], (string)item["unit"]);
            }
        }
        return new(sums.OrderBy(kv => kv.Key.Country).ThenBy(kv => info[kv.Key.Good].Name).Select(kv => new Dictionary
        {
            ["country_id"] = kv.Key.Country, ["country"] = kv.Key.Country == 0 ? "Fora de país" : Name(kv.Key.Country),
            ["good_id"] = kv.Key.Good, ["name"] = info[kv.Key.Good].Name, ["unit"] = info[kv.Key.Good].Unit, ["qty"] = kv.Value,
        }));
    }

    double StockOf(long settlementId, long good) =>
        Convert.ToDouble(_db.Scalar("select coalesce((select qty from stock_balance where settlement_id = @0 and good_id = @1), 0)", settlementId, good));

    /// Intervenção do autor: põe (qty > 0) ou tira (qty < 0) um bem do estoque, no instante t. Fica no histórico; não tem desfazer
    /// (para corrigir, outra intervenção). Recusa deixar o estoque negativo.
    public void Intervene(long settlementId, long good, double qty, long t, string note)
    {
        if (!(Math.Abs(qty) > Eps && double.IsFinite(qty))) throw new ArgumentException("informe uma quantidade diferente de zero");
        if (good != Food && !GoodExists(good)) throw new ArgumentException("o produto não existe");
        if (_db.Scalar("select 1 from settlement where id = @0", settlementId) == null) throw new ArgumentException("a cidade não existe");
        _db.Tx(() =>
        {
            double have = StockOf(settlementId, good);
            if (have + qty < -Eps) throw new ArgumentException($"o estoque tem só {Num(have)}: não dá para tirar {Num(-qty)}");
            return _db.Insert("insert into stock_movement(settlement_id, good_id, t, qty, reason, note) values (@0, @1, @2, @3, 'intervencao', @4)",
                settlementId, good, t, qty, Optional(note));
        });
    }

    // ---- o rendimento das jazidas ----

    // Uma jazida cheia de gente rende metade em uns 80 anos. O tamanho das jazidas varia milhares de vezes; a gente que cabe cresce com a
    // raiz dele, em volta de CommonWorkers, para a gigante caber dezenas de milhares e também se gastar. Escolhas de projeto.
    const double FullYears = 100, WearSpeed = 3, CommonWorkers = 1000;

    /// O tamanho, na unidade do bem, que FullYears de trabalho de uma pessoa representam.
    static double PerWorker(double perPerson) => perPerson * 12 * FullYears;

    /// Quanta gente trabalha numa jazida deste tamanho sem um atrapalhar o outro.
    static double WorkersFor(double size, double perPerson) => Math.Sqrt(CommonWorkers * size / PerWorker(perPerson));

    /// Define o tamanho da jazida pela gente que cabe nela (NaN = desconhecido).
    public ResourceEdit SetOccurrenceWorkers(long id, double workers)
    {
        double perPerson = Convert.ToDouble(_db.Scalar("select coalesce(t.per_person, 1) from resource_occurrence o join resource_type t on t.id = o.type_id where o.id = @0", id)
            ?? throw new ArgumentException($"ocorrência {id} não existe"));
        return SetOccurrenceReserve(id, workers < 0 ? workers : workers * workers / CommonWorkers * PerWorker(perPerson));
    }

    /// Só os cristais do meteoro têm quantidade contada e acabam: não há mais de onde vir.
    static bool IsLimited(string mineral) => mineral == "cristal_azul";

    /// Quanto o lugar rende perto do comum (1): o teor diante do típico do mineral e, numa jazida do gerador, uma variação própria dela.
    static double Quality(string mineral, object? grade, string deposit, double lat, double lon)
    {
        double typical = MineralAmounts.GetValueOrDefault(mineral).Grade;
        double q = grade == null || typical <= 0 ? 1 : Math.Clamp(Convert.ToDouble(grade) / typical, 0.05, 3);
        return deposit == "" ? q : q * (0.7 + 0.6 * Math.Abs(Math.Sin(lat * 39.3467 + lon * 11.1351)));
    }

    /// Uma jazida de um bem que não se renova. Out: o que já saiu dela, menos o que voltou.
    sealed record Vein(long Id, double Size, double Out, double PerPerson, double Quality, bool Limited)
    {
        public double Workers => WorkersFor(Size, PerPerson);
        double Room => Workers * PerWorker(PerPerson);  // o tamanho que conta para a queda
        public double Left => Math.Max(Size - Out, 0);
        /// A parte do rendimento original que resta (1 = intacta); nunca chega a zero.
        public double Wear => Limited || Size <= 0 ? 1 : 1 / (1 + WearSpeed * Out / Room);
        /// Como a gente de uma cidade se divide entre as jazidas ao alcance.
        public double Weight => Limited ? Left : Workers * Quality * Wear;

        /// O que esta gente toda tira num mês: cada um a mais tira menos, e a jazida rende menos enquanto sai (a conta exata da queda
        /// dentro do mês, para nunca passar do que há).
        public double Mined(double people)
        {
            if (Limited) return Math.Min(people * PerPerson, Left);
            if (Size <= 0) return 0;
            double fresh = Quality * PerPerson * Workers * (1 - Math.Exp(-people / Workers)), now = 1 / Wear;
            return 2 * fresh / (now + Math.Sqrt(now * now + 2 * fresh * WearSpeed / Room));
        }
    }


    /// O tamanho da jazida, na unidade do bem (NaN = desconhecida: volta a ser narrativa). Editar uma sugestão a protege.
    public ResourceEdit SetOccurrenceReserve(long id, double reserve)
    {
        if (!double.IsNaN(reserve) && !(reserve >= 0 && double.IsFinite(reserve))) throw new ArgumentException("a quantidade é zero ou mais");
        return Change("resource_occurrence", OccurrenceColumns, id, () => _db.Run(
            "update resource_occurrence set reserve = @0, fixed = case when origin = 'gerada' then 1 else fixed end where id = @1",
            double.IsNaN(reserve) ? null : reserve, id));
    }

    /// {reserve (o tamanho; NaN = desconhecido), extracted (o que já saiu), regrown (o que se renovou), policy, limited (tem quantidade contada),
    /// left (o que resta, se contada; senão NaN), workers (quantas cabem),
    /// yield (o que cada uma tira por mês hoje) e wear (a parte do rendimento original que resta)}. NaN se desconhecido.
    public Dictionary OccurrenceReserve(long id)
    {
        var r = _db.Rows("""
            select o.reserve, o.reserve_policy, o.grade, o.deposit, o.lat, o.lon, t.mineral, coalesce(t.per_person, 1)
            from resource_occurrence o join resource_type t on t.id = o.type_id where o.id = @0
            """, id);
        if (r.Count == 0) throw new ArgumentException($"ocorrência {id} não existe");
        double extracted = Extracted(id), regrown = Regrown(id);
        var v = r[0];
        var info = new Dictionary { ["extracted"] = extracted, ["regrown"] = regrown, ["policy"] = Str(v[1]) };
        foreach (var (key, value) in VeinInfo(v[0], Str(v[1]), v[2], Str(v[3]), v[4], v[5], Str(v[6]), Convert.ToDouble(v[7]), extracted - regrown)) info[key] = value;
        return info;
    }

    /// O que as telas mostram de uma jazida (os campos de OccurrenceReserve). outNow: o que já saiu, menos o que voltou.
    static Dictionary VeinInfo(object? size, string policy, object? grade, string deposit, object? lat, object? lon, string mineral, double perPerson, double outNow)
    {
        bool known = size != null, limited = IsLimited(mineral);
        var vein = new Vein(0, known ? Convert.ToDouble(size) : 0, policy == "reposicao" ? 0 : Math.Max(outNow, 0), perPerson,
            Quality(mineral, grade, deposit, lat == null ? 0 : Convert.ToDouble(lat), lon == null ? 0 : Convert.ToDouble(lon)), limited);
        return new Dictionary
        {
            ["reserve"] = known ? vein.Size : double.NaN, ["limited"] = limited, ["left"] = known && limited ? vein.Left : double.NaN,
            ["workers"] = known && !limited ? vein.Workers : double.NaN,
            ["yield"] = known && !limited ? perPerson * vein.Quality * vein.Wear : double.NaN, ["wear"] = vein.Wear,
        };
    }

    double Extracted(long occurrence) =>
        Convert.ToDouble(_db.Scalar("select coalesce(sum(qty), 0) from stock_movement where occurrence_id = @0 and reason = 'producao'", occurrence));

    double Regrown(long occurrence) =>
        Convert.ToDouble(_db.Scalar("select coalesce((select regrown from occurrence_state where occurrence_id = @0), 0)", occurrence));

    // ---- o mês ----

    /// Os bens com áreas pintadas: o chamador entrega a camada de cada um (para achar as áreas ao alcance).
    public long[] ExtractedGoods() => _db.Rows("select distinct type_id from resource_occurrence where kind = 'area'")
        .Select(r => Convert.ToInt64(r[0])).ToArray();

    /// Algum mês já foi processado até este instante (inclusive)?
    public bool MonthDone(long monthEnd) => _db.Scalar("select 1 from production_run where month_end = @0", monthEnd) != null;

    sealed class Draw
    {
        public required Vein From;
        public double People, Taken;
    }

    sealed class Work
    {
        public long Activity, Settlement, Output;
        public double People, Made, PerPerson;
        public string Category = "";
        public List<Draw> Draws = new();  // só de um recurso não renovável
        public string Reason = "";        // o que limitou
    }

    /// Processa o mês [start, end) de todos os povoados. layers: id do bem -> Territory (a camada pintada do recurso). Devolve
    /// {ran: false} se esse mês já foi feito (nada muda); senão {ran: true, activities: quantas atividades rodaram}.
    public Dictionary RunMonth(long start, long end, Terrain terrain, Dictionary layers)
    {
        if (end <= start) throw new ArgumentException("o mês termina antes de começar");
        if (MonthDone(end)) return new Dictionary { ["ran"] = false };
        return new Dictionary { ["ran"] = true, ["activities"] = Produce(start, end, GroundAt(start, terrain, Maps(layers))).Works.Count };
    }

    /// O que as atividades de todas as cidades fazem no mês, gravado: o id do mês e o que cada uma fez.
    (long Run, List<Work> Works) Produce(long start, long end, Ground ground)
    {
        double days = (end - start) / 86400.0;
        var goods = ground.Goods;
        var regrowth = Regrowth(days);                                           // ocorrência -> renovação deste mês
        var veins = new System.Collections.Generic.Dictionary<long, Vein>();    // as jazidas no começo do mês
        var works = new List<Work>();
        // As atividades de todas as cidades, na ordem de Activities: as à mão primeiro.
        var activities = _db.Rows("select settlement_id, id, good_id, workers from activity order by profile_id is not null, position, id")
            .ToLookup(r => Convert.ToInt64(r[0]), r => (Id: Convert.ToInt64(r[1]), Good: Convert.ToInt64(r[2]), Workers: Convert.ToInt64(r[3])));

        foreach (var s in Settlements())
        {
            long sid = (long)s["id"];
            long free = (long)s["workers"];
            var here = Vec.FromLatLon((double)s["lat"], (double)s["lon"]);
            foreach (var a in activities[sid])
            {
                var w = new Work { Activity = a.Id, Settlement = sid, Output = a.Good };
                works.Add(w);
                if (!goods.TryGetValue(w.Output, out var good))
                {
                    w.Reason = "parou: o produto não existe mais";
                    continue;
                }
                w.Category = good.Category;
                w.PerPerson = good.PerPerson;
                long assigned = a.Workers, used = Math.Min(assigned, free);
                free -= used;
                w.People = used;
                w.Reason = used == 0 ? "parou: ninguém sem ocupação" : used < assigned ? $"só {used} de {assigned} pessoas: a cidade não tem mais" : "";
                w.Made = used * good.PerPerson;
                if (good.Made || used == 0) continue;
                var (sources, why) = Sources(here, (double)s["reach_km"], w.Output, good, ground, veins, regrowth);
                double weight = good.Renewable ? 0 : sources.Sum(o => o.Weight);
                if (sources.Count == 0 || (!good.Renewable && weight <= Eps))
                {
                    w.Made = 0;
                    w.Reason = why;
                    continue;
                }
                if (good.Renewable) continue;
                // A gente se divide entre as jazidas ao alcance, mais onde cabe mais e rende mais.
                foreach (var o in sources.Where(o => o.Weight > 0)) w.Draws.Add(new Draw { From = o, People = used * o.Weight / weight });
            }
        }

        // O que sai de cada jazida depende da gente de todas as cidades nela, e cada cidade leva pela gente que pôs:
        // assim a ordem das cidades no banco não favorece nenhuma.
        var shared = new HashSet<long>();
        foreach (var group in works.SelectMany(w => w.Draws.Select(d => (w.Settlement, Draw: d))).GroupBy(x => x.Draw.From.Id))
        {
            double people = group.Sum(x => x.Draw.People), mined = group.First().Draw.From.Mined(people);
            foreach (var x in group) x.Draw.Taken = mined * x.Draw.People / people;
            if (group.Select(x => x.Settlement).Distinct().Count() > 1) shared.Add(group.Key);
        }
        foreach (var w in works.Where(w => w.Draws.Count > 0))
        {
            double asked = w.Made, best = w.Draws.Sum(d => d.People * d.From.PerPerson * d.From.Quality * d.From.Wear);
            w.Made = w.Draws.Sum(d => d.Taken);
            string name = goods[w.Output].Name, why = "";
            if (w.Draws[0].From.Limited)
            {
                if (w.Made < asked - Eps)
                    why = $"limitado: a reserva de {name} " + (w.Draws.Any(d => shared.Contains(d.From.Id)) ? "foi dividida com outra cidade" : "ao alcance acabou");
            }
            else if (w.Made < 0.5 * best)
                why = $"gente demais para as jazidas de {name}: cada pessoa tira {Percent(w.Made / best)} do que tiraria com espaço";
            else if (w.Draws.Sum(d => d.People * d.From.Wear) / w.People is < 0.9 and var wear)
                why = $"jazidas de {name} gastas: rendem {Percent(wear)} do que rendiam";
            if (why != "") w.Reason = why;
        }

        return _db.Tx(() =>
        {
            long run = _db.Insert("insert into production_run(month_start, month_end, engine) values (@0, @1, @2)", start, end, ProductionEngine);
            foreach (var (occurrence, add) in regrowth)
                if (add > Eps)
                {
                    _db.Run("insert into regrowth(run_id, occurrence_id, qty) values (@0, @1, @2)", run, occurrence, add);
                    _db.Run("insert into occurrence_state(occurrence_id, regrown) values (@0, @1) on conflict(occurrence_id) do update set regrown = regrown + @1", occurrence, add);
                }
            foreach (var w in works)
            {
                if (w.Made > Eps)
                {
                    if (w.Draws.Count > 0)
                        foreach (var d in w.Draws.Where(d => d.Taken > Eps))
                            _db.Run("insert into stock_movement(settlement_id, good_id, t, qty, reason, run_id, occurrence_id) values (@0, @1, @2, @3, 'producao', @4, @5)",
                                w.Settlement, w.Output, end, d.Taken, run, d.From.Id);
                    else
                        _db.Run("insert into stock_movement(settlement_id, good_id, t, qty, reason, run_id) values (@0, @1, @2, @3, 'producao', @4)",
                            w.Settlement, w.Output, end, w.Made, run);
                }
                var g = goods.GetValueOrDefault(w.Output);
                string note = w.Made > Eps ? $"+{Num(w.Made)}{(g!.Unit != "" ? " " + g.Unit : "")} de {g.Name}" + (w.Reason != "" ? $" ({w.Reason})" : "") : w.Reason;
                // a coluna "cycles" guarda as pessoas que trabalharam
                _db.Run("insert into production_result(run_id, activity_id, settlement_id, cycles, produced, note) values (@0, @1, @2, @3, @4, @5)",
                    run, w.Activity, w.Settlement, w.People, w.Made, note == "" ? "nada produzido" : note);
            }
            return (run, works);
        });
    }

    static string Percent(double part) => part < 0.01 ? "menos de 1%" : $"{Math.Round(part * 100)}%";

    /// A renovação do mês de cada ocorrência renovável (por ano × dias ÷ 365), sem passar do que já foi tirado dela.
    System.Collections.Generic.Dictionary<long, double> Regrowth(double days)
    {
        var add = new System.Collections.Generic.Dictionary<long, double>();
        foreach (var r in _db.Rows("select id, renewal from resource_occurrence where renewal > 0 and reserve is not null and reserve_policy = 'normal'"))
        {
            long id = Convert.ToInt64(r[0]);
            double missing = Extracted(id) - Regrown(id);
            if (missing > Eps) add[id] = Math.Min(missing, Convert.ToDouble(r[1]) * days / 365.0);
        }
        return add;
    }

    /// As ocorrências do bem ao alcance que existem no instante t, a mais perto primeiro, e o motivo se não há nenhuma utilizável.
    /// Do que não se renova, veins guarda cada jazida como está no começo do mês (já com a renovação dele).
    (List<Vein> Sources, string Why) Sources(Vec here, double reachKm, long id, Good good, Ground ground,
        System.Collections.Generic.Dictionary<long, Vein> veins, System.Collections.Generic.Dictionary<long, double> regrowth)
    {
        var near = new List<(Spot At, double Km)>();
        var spots = ground.Spots[id];
        if (ground.Maps.TryGetValue(id, out var map) && spots.Any(o => o.Area))
        {
            var disk = new List<int>();
            var dir = new Vector3((float)here.X, (float)here.Y, (float)here.Z);
            ground.Terrain.DiskInto(dir, Math.Max(reachKm, 0.01), disk, new List<float>());
            disk.Add(ground.Terrain.PixelOf(dir));
            var best = new System.Collections.Generic.Dictionary<long, double>();
            foreach (int p in disk)
            {
                long owner = map.Get(p);
                if (owner == 0) continue;
                var c = ground.Terrain.DirOf(p);
                double km = Vec.Angle(here, new Vec(c.X, c.Y, c.Z)) * EvronGeo.RadiusKm;
                best[owner] = Math.Min(best.GetValueOrDefault(owner, double.MaxValue), km);
            }
            foreach (var o in spots.Where(o => o.Area))
                if (best.TryGetValue(o.Id, out double km)) near.Add((o, km));
        }
        double far = Math.Cos(Math.Min(reachKm / EvronGeo.RadiusKm, Math.PI)) - 1e-9;  // longe demais: descarta sem medir a distância exata
        foreach (var o in spots)
        {
            if (o.Area || here.Dot(o.At) < far) continue;
            double km = Vec.Angle(here, o.At) * EvronGeo.RadiusKm;
            if (km <= reachKm) near.Add((o, km));
        }
        if (near.Count == 0) return (new(), $"parou: nenhuma ocorrência de {good.Name} a até {Num(reachKm)} km");
        if (near.All(n => n.At.Policy == "bloqueada")) return (new(), $"parou: a ocorrência de {good.Name} ao alcance está bloqueada pelo autor");
        var usable = near.Where(n => (good.Renewable || n.At.Reserve != null) && n.At.Policy != "bloqueada").OrderBy(n => n.Km).ThenBy(n => n.At.Id).Select(n => n.At).ToList();
        if (usable.Count == 0) return (new(), $"parou: a ocorrência de {good.Name} ao alcance ainda não diz quantas pessoas cabem nela (preencha no painel Recursos)");
        return (usable.Select(o =>
        {
            if (veins.TryGetValue(o.Id, out var vein)) return vein;
            if (good.Renewable) return new Vein(o.Id, 0, 0, good.PerPerson, 1, false);  // basta estar ao alcance
            if (!ground.Net.TryGetValue(o.Id, out double net)) ground.Net[o.Id] = net = Regrown(o.Id) - Extracted(o.Id);
            return veins[o.Id] = new Vein(o.Id, Convert.ToDouble(o.Reserve), o.Policy == "reposicao" ? 0  // reposta pelo autor (magia): não se gasta
                : Math.Max(-net - regrowth.GetValueOrDefault(o.Id), 0), good.PerPerson, o.Quality, IsLimited(good.Mineral));
        }).ToList(), $"parou: a reserva de {good.Name} ao alcance acabou");
    }

    /// Exclui um tipo de recurso só se ninguém o usa: nem perfil, nem atividade, nem estoque.
    void CheckGoodUnused(long id)
    {
        long uses = Convert.ToInt64(_db.Scalar("""
            select (select count(*) from profile_good where good_id = @0) + (select count(*) from activity where good_id = @0)
                 + (select count(*) from stock_movement where good_id = @0)
            """, id));
        if (uses > 0) throw new ArgumentException("este recurso é usado em atividades econômicas, produções ou estoques: tire-o de lá antes");
    }
}
