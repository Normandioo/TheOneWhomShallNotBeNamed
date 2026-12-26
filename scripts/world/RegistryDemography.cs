using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// Demografia (E4, primeiro módulo de simulação). A cada mês do calendário, cada cidade com população em número cresce ou encolhe:
///   nascimentos = P · natalidade/12; mortes = P · mortalidade/12;
///   aglomeração = P · (natalidade − mortalidade)/12 · P/teto (o crescimento para no teto e vira queda acima dele);
///   fome = P · mortalidade por fome/12 · a parte da comida que faltou (só com um bem de comida escolhido e a cidade com povoado).
///   teto = densidade × fator do bioma no ponto da cidade × área do círculo de alcance.
/// A parte fracionária de cada número vira 0 ou 1 pessoa por um sorteio da semente (semente do mundo + mês + cidade): o mesmo mundo, a
/// mesma versão do modelo e a mesma semente repetem os mesmos números; vilas pequenas não ficam paradas por arredondamento.
/// O resultado do mês vira uma estimativa exata da cidade (fonte "demografia") no fim do mês. Uma estimativa do autor dentro do mês é
/// FIXAÇÃO: prevalece, o modelo só registra o que teria dado. Cada mês fica registrado com a explicação de cada cidade.
/// Desatualizado: um resultado cujo ponto de partida mudou depois (o autor mudou uma estimativa antes dele) ou que tem agora uma
/// fixação no mês. Recalcular apaga do mês em diante o que o modelo gerou (estimativas e consumo de comida) e refaz.
public partial class Registry
{
    public const string DemographyModel = "demografia-1";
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
        ("alcance_km", "Alcance da cidade (raio do campo que a alimenta)", 30, "km"),
        ("comida_bem", "Produto que serve de comida (0 = sem comida no cálculo)", 0, "id do produto"),
        ("comida_por_pessoa", "Comida por pessoa", 1, "unidades do produto ao ano"),
        ("fome", "Mortalidade por fome (com toda a comida faltando)", 300, "‰ ao ano"),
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

    /// Calcula o mês [start, end) de todas as cidades com população em número. biomes: a camada "bioma" (null = fator "sem bioma").
    /// {ran: false} se o mês já foi feito; senão {ran: true, cities: quantas}.
    public Dictionary RunDemography(long start, long end, long seed, Territory? biomes)
    {
        if (end <= start) throw new ArgumentException("o mês termina antes de começar");
        if (DemographyMonthDone(end)) return new Dictionary { ["ran"] = false };
        double months = (end - start) / (365.0 * 86400.0 / 12.0);  // a fração de ano do mês, em doze avos
        double birth = DemographyParam("natalidade") / 1000.0, death = DemographyParam("mortalidade") / 1000.0;
        double density = DemographyParam("densidade"), reach = DemographyParam("alcance_km");
        long food = (long)DemographyParam("comida_bem");
        double perPerson = DemographyParam("comida_por_pessoa"), famineRate = DemographyParam("fome") / 1000.0;
        double area = Math.PI * reach * reach;
        string foodName = food > 0 ? Str(_db.Scalar("select name from resource_type where id = @0", food)) : "";

        var cities = _db.Rows("""
            select p.id, p.name, p.lat, p.lon, x.subject_id, x.low,
                   (select s.id from settlement s where s.place_id = p.id and (exists (select 1 from activity a where a.settlement_id = s.id)
                       or exists (select 1 from stock_movement m where m.settlement_id = s.id)))
            from place p join population_estimate x on x.id = (
                select y.id from population_estimate y where y.place_id = p.id and y.t <= @0 and y.level is null and y.low = y.high
                order by y.t desc, y.id desc limit 1)
            where p.kind = 'assentamento' order by p.id
            """, start);
        return _db.Tx(() =>
        {
            long run = _db.Insert("insert into demography_run(month_start, month_end, model, seed) values (@0, @1, @2, @3)", start, end, DemographyModel, seed);
            foreach (var c in cities)
            {
                long place = Convert.ToInt64(c[0]), subject = Convert.ToInt64(c[4]);
                double p0 = Convert.ToDouble(c[5]);
                int biome = 0;
                if (biomes != null)
                {
                    biome = biomes.OwnerAt(EvronGeo.Dir(Convert.ToDouble(c[2]), Convert.ToDouble(c[3])));
                    if (biome < 0 || biome > 12) biome = 0;
                }
                double factor = DemographyParam($"bioma.{biome}");
                double cap = density * factor * area;
                var rng = new SeedRandom(seed, end, place);
                double births = Whole(p0 * birth / 12 * months, rng);
                double deaths = Whole(p0 * death / 12 * months, rng);
                double crowding = cap > 0 ? Whole(Math.Max(0, p0 * (birth - death) / 12 * months * p0 / cap), rng) : Whole(p0 * birth / 12 * months, rng);
                double famine = 0, missing = 0;
                string foodNote = "";
                if (food > 0 && c[6] is object sid)
                {
                    double need = p0 * perPerson / 12 * months;
                    double have = Math.Max(0, Convert.ToDouble(_db.Scalar("select coalesce(sum(qty), 0) from stock_movement where settlement_id = @0 and good_id = @1 and t <= @2", sid, food, end)));
                    double eaten = Math.Min(need, have);
                    missing = need > 0 ? 1 - eaten / need : 0;
                    if (eaten > Eps)
                        _db.Run("insert into stock_movement(settlement_id, good_id, t, qty, reason, note) values (@0, @1, @2, @3, 'consumo', @4)",
                                sid, food, end, -eaten, DemographySource);
                    famine = Whole(p0 * famineRate / 12 * months * missing, rng);
                    foodNote = $"; comeu {People(eaten)} de {People(need)} de {foodName}" + (missing > 0 ? $" (faltou {Math.Round(missing * 100)}%)" : "");
                }
                else if (food > 0) foodNote = "; sem economia: a comida não entra";
                double after = Math.Max(0, p0 + births - deaths - crowding - famine);
                string note = $"Nascimentos {People(births)} ({People(birth * 1000)}‰/ano), mortes {People(deaths)} ({People(death * 1000)}‰/ano), " +
                              $"aglomeração {People(crowding)} (teto {People(Math.Round(cap))}: {People(density)}/km² × bioma ×{People(factor)} × {People(Math.Round(area))} km²), " +
                              $"fome {People(famine)}{foodNote}.";
                var fixedRow = _db.Rows("""
                    select low from population_estimate where place_id = @0 and t > @1 and t <= @2 and level is null and low = high
                    and coalesce(source, '') <> @3 order by t desc, id desc limit 1
                    """, place, start, end, DemographySource);
                string status = "calculado";
                double value = after;
                if (fixedRow.Count > 0)
                {
                    status = "fixado";
                    value = Convert.ToDouble(fixedRow[0][0]);
                    note += $" O autor fixou {People(value)}; o modelo daria {People(after)}.";
                }
                else
                    _db.Run("insert into population_estimate(subject_id, place_id, t, low, high, certainty, source) values (@0, @1, @2, @3, @3, 'media', @4)",
                            subject, place, end, after, DemographySource);
                _db.Run("""
                    insert into demography_result(run_id, place_id, subject_id, before, births, deaths, crowding, famine, after, capacity, status, note)
                    values (@0, @1, @2, @3, @4, @5, @6, @7, @8, @9, @10, @11)
                    """, run, place, subject, p0, births, deaths, crowding, famine, value, cap, status, note);
            }
            return new Dictionary { ["ran"] = true, ["cities"] = cities.Count };
        });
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
    public Array<Dictionary> DemographyHistory(long placeId) => new(_db.Rows("""
            select r.month_start, r.month_end, x.before, x.births, x.deaths, x.crowding, x.famine, x.after, x.capacity, x.status, x.note, r.model, r.seed
            from demography_result x join demography_run r on r.id = x.run_id where x.place_id = @0 order by r.month_end desc
            """, placeId).Select(r => new Dictionary
        {
            ["month_start"] = Convert.ToInt64(r[0]), ["month_end"] = Convert.ToInt64(r[1]), ["before"] = Convert.ToDouble(r[2]),
            ["births"] = Convert.ToDouble(r[3]), ["deaths"] = Convert.ToDouble(r[4]), ["crowding"] = Convert.ToDouble(r[5]),
            ["famine"] = Convert.ToDouble(r[6]), ["after"] = Convert.ToDouble(r[7]), ["capacity"] = Convert.ToDouble(r[8]),
            ["status"] = Str(r[9]), ["note"] = Str(r[10]), ["model"] = Str(r[11]), ["seed"] = Convert.ToInt64(r[12]),
            ["stale"] = StaleReason(placeId, Convert.ToInt64(r[0]), Convert.ToInt64(r[1]), Convert.ToDouble(r[2]), Str(r[9])),
        }));

    string StaleReason(long place, long start, long end, double before, string status)
    {
        var now = _db.Scalar("""
            select low from population_estimate where place_id = @0 and t <= @1 and level is null and low = high order by t desc, id desc limit 1
            """, place, start);
        if (now == null || Math.Abs(Convert.ToDouble(now) - before) > 1e-6)
            return $"o ponto de partida mudou: era {People(before)}, agora é " + (now == null ? "nenhum" : People(Convert.ToDouble(now)));
        if (status == "calculado" && _db.Scalar("""
                select 1 from population_estimate where place_id = @0 and t > @1 and t <= @2 and level is null and low = high and coalesce(source, '') <> @3
                """, place, start, end, DemographySource) != null)
            return "o autor fixou um valor neste mês depois do cálculo";
        return "";
    }

    /// As cidades com algum mês desatualizado: {place_id, name, month_start e month_end (o primeiro), why}. Recalcular a partir do mais antigo resolve.
    public Array<Dictionary> DemographyStale()
    {
        var list = new Array<Dictionary>();
        foreach (var p in _db.Rows("select distinct x.place_id, p.name from demography_result x join place p on p.id = x.place_id order by p.name"))
        {
            long place = Convert.ToInt64(p[0]);
            var first = Enumerable.Reverse(DemographyHistory(place)).FirstOrDefault(h => (string)h["stale"] != "");
            if (first != null)
                list.Add(new Dictionary { ["place_id"] = place, ["name"] = Str(p[1]), ["month_start"] = first["month_start"],
                                          ["month_end"] = first["month_end"], ["why"] = first["stale"] });
        }
        return list;
    }

    /// Apaga o que a demografia fez nos meses que terminam depois de `from`: os registros, as estimativas geradas e o consumo de comida.
    /// Quem chama refaz os meses (o calendário é do GDScript). As estimativas do autor ficam. Devolve quantos meses foram apagados.
    public long ResetDemography(long from) => _db.Tx(() =>
    {
        _db.Run("delete from demography_result where run_id in (select id from demography_run where month_end > @0)", from);
        long n = _db.Run("delete from demography_run where month_end > @0", from);
        _db.Run("delete from population_estimate where source = @0 and t > @1 and id not in (select denominator_id from distribution where denominator_id is not null)",
                DemographySource, from);
        _db.Run("delete from stock_movement where note = @0 and reason = 'consumo' and t > @1", DemographySource, from);
        return n;
    });

    /// O primeiro mês calculado (o começo dele), ou Forever se nenhum.
    public long DemographyFirstMonth() => _db.Scalar("select min(month_start) from demography_run") is long o ? o : Forever;
}
