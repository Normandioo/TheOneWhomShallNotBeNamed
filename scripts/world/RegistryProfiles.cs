using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// Perfis de economia: um perfil é um conjunto de bens com peso (Mineração: ferro 2, cobre 1). Um povoado recebe vários,
/// cada um com um peso nele. A gente que sobra das atividades à mão vai para os perfis: entre os perfis que têm algum bem possível
/// ali (GoodBlocks), pelo peso deles; dentro de cada perfil, pelo peso dos bens possíveis. As atividades que isso cria levam o
/// perfil (activity.profile_id) e são refeitas a cada mês e a cada mudança, reaproveitando a mesma linha por bem (o resultado do mês
/// continua preso a ela). Como o resto da produção, configuração sem desfazer.
public partial class Registry
{
    const string ProfilesMigration = """
        create table profile(
            id integer primary key autoincrement,
            name text not null,
            created_at integer not null default (unixepoch()));
        create table profile_recipe(
            profile_id integer not null references profile(id),
            recipe_id integer not null,
            weight real not null check (weight > 0),
            primary key (profile_id, recipe_id));
        create table settlement_profile(
            settlement_id integer not null references settlement(id),
            profile_id integer not null references profile(id),
            weight real not null check (weight > 0),
            primary key (settlement_id, profile_id));
        alter table activity add column profile_id integer references profile(id);
        """;

    const long AutoPosition = 100000;  // as atividades dos perfis ficam depois de todas as à mão

    // ---- o catálogo ----

    public long CreateProfile(string name) => _db.Insert("insert into profile(name) values (@0)", Clean(name));

    public void RenameProfile(long id, string name)
    {
        if (_db.Run("update profile set name = @0 where id = @1", Clean(name), id) == 0) throw new ArgumentException($"a atividade econômica {id} não existe");
    }

    /// Tira o perfil do catálogo e de todos os povoados (as atividades que ele pôs saem junto).
    public void DeleteProfile(long id) => _db.Tx(() =>
    {
        _db.Run("delete from activity where profile_id = @0", id);
        _db.Run("delete from settlement_profile where profile_id = @0", id);
        _db.Run("delete from profile_good where profile_id = @0", id);
        return _db.Run("delete from profile where id = @0", id) == 0 ? throw new ArgumentException($"a atividade econômica {id} não existe") : 0;
    });

    /// O peso do bem no perfil (0 = tira).
    public void SetProfileGood(long profileId, long goodId, double weight)
    {
        if (!(weight >= 0 && double.IsFinite(weight))) throw new ArgumentException("a proporção é um número de 0 para cima");
        if (_db.Scalar("select 1 from profile where id = @0", profileId) == null) throw new ArgumentException("a atividade econômica não existe");
        if (!GoodExists(goodId)) throw new ArgumentException("o produto não existe");
        if (weight == 0) _db.Run("delete from profile_good where profile_id = @0 and good_id = @1", profileId, goodId);
        else _db.Run("insert into profile_good(profile_id, good_id, weight) values (@0, @1, @2) " +
                     "on conflict(profile_id, good_id) do update set weight = @2", profileId, goodId, weight);
    }

    /// {id, name, users (quantos povoados o usam), goods: [{good_id, name, weight}]}, por nome.
    public Array<Dictionary> Profiles()
    {
        var goods = _db.Rows("select x.profile_id, x.good_id, coalesce(g.name, '(produto que não existe mais)'), x.weight from profile_good x left join resource_type g on g.id = x.good_id order by g.name collate nocase")
            .GroupBy(r => Convert.ToInt64(r[0])).ToDictionary(g => g.Key, g => g.ToList());
        return new(_db.Rows("select p.id, p.name, (select count(*) from settlement_profile s where s.profile_id = p.id) from profile p order by p.name collate nocase, p.id")
            .Select(r =>
            {
                long id = Convert.ToInt64(r[0]);
                var list = new Godot.Collections.Array();
                foreach (var x in goods.GetValueOrDefault(id) ?? new List<object?[]>())
                    list.Add(new Dictionary { ["good_id"] = Convert.ToInt64(x[1]), ["name"] = Str(x[2]), ["weight"] = Convert.ToDouble(x[3]) });
                return new Dictionary { ["id"] = id, ["name"] = Str(r[1]), ["users"] = Convert.ToInt64(r[2]), ["goods"] = list };
            }));
    }

    // ---- nos povoados ----

    /// O peso do perfil no povoado (0 = tira; as atividades que ele pôs ali saem).
    public void SetSettlementProfile(long settlementId, long profileId, double weight)
    {
        if (!(weight >= 0 && double.IsFinite(weight))) throw new ArgumentException("a proporção é um número de 0 para cima");
        if (_db.Scalar("select 1 from profile where id = @0", profileId) == null) throw new ArgumentException("a atividade econômica não existe");
        if (_db.Scalar("select 1 from settlement where id = @0", settlementId) == null) throw new ArgumentException("a cidade não existe");
        _db.Tx(() =>
        {
            if (weight == 0)
            {
                _db.Run("delete from activity where settlement_id = @0 and profile_id = @1", settlementId, profileId);
                return _db.Run("delete from settlement_profile where settlement_id = @0 and profile_id = @1", settlementId, profileId);
            }
            return _db.Run("insert into settlement_profile(settlement_id, profile_id, weight) values (@0, @1, @2) " +
                           "on conflict(settlement_id, profile_id) do update set weight = @2", settlementId, profileId, weight);
        });
    }

    /// {profile_id, name, weight, share (a parte do peso entre os perfis do povoado, 0 a 1)}, por nome.
    public Array<Dictionary> SettlementProfiles(long settlementId)
    {
        var rows = _db.Rows("select s.profile_id, p.name, s.weight from settlement_profile s join profile p on p.id = s.profile_id where s.settlement_id = @0 order by p.name collate nocase", settlementId);
        double total = rows.Sum(r => Convert.ToDouble(r[2]));
        return new(rows.Select(r => new Dictionary
        {
            ["profile_id"] = Convert.ToInt64(r[0]), ["name"] = Str(r[1]), ["weight"] = Convert.ToDouble(r[2]),
            ["share"] = total > 0 ? Convert.ToDouble(r[2]) / total : 0.0,
        }));
    }

    // ---- a distribuição ----

    /// Refaz as atividades dos perfis de um povoado com a gente que sobra das à mão (e da comida, se a cidade tem população), pelo que dá
    /// para fazer ali em t. Devolve {bem: motivo} dos bens dos perfis que ficaram de fora (para a tela dizer por quê).
    public Dictionary DistributeWorkers(long settlementId, long t, Terrain terrain, Dictionary layers, Territory? biomes) => _db.Tx(() =>
        Distribute(settlementId, GroundAt(t, terrain, Maps(layers)), PlanCities(t, terrain, biomes).Cities.Find(c => c.Settlement == settlementId)));

    /// DistributeWorkers de todas as cidades.
    public void DistributeAll(long t, Terrain terrain, Dictionary layers, Territory? biomes) => _db.Tx(() =>
    {
        DistributeAll(PlanCities(t, terrain, biomes).Cities, GroundAt(t, terrain, Maps(layers)));
        return 0;
    });

    void DistributeAll(List<CityPlan> cities, Ground ground)
    {
        var plans = cities.ToDictionary(c => c.Settlement);
        foreach (var r in _db.Rows("select id from settlement where id in (select settlement_id from settlement_profile) or id in (select settlement_id from activity where profile_id is not null)"))
            plans.TryAdd(Convert.ToInt64(r[0]), null!);  // sem população: só os perfis dela
        foreach (var (id, plan) in plans) Distribute(id, ground, plan);
    }

    /// plan null = a cidade não tem população em número: toda a gente livre vai para os perfis.
    Dictionary Distribute(long settlementId, Ground ground, CityPlan? plan)
    {
        long auto = plan is { HasProfile: false } ? AutoProfile() : 0;
        var wanted = _db.Rows("select good_id from profile_good where profile_id = @1 or profile_id in (select profile_id from settlement_profile where settlement_id = @0)", settlementId, auto)
            .Select(r => Convert.ToInt64(r[0])).ToHashSet();
        var blocks = GoodBlocks(settlementId, ground, wanted);
        long free = plan?.Pool ?? Math.Max(Convert.ToInt64(_db.Scalar("""
            select workers - coalesce((select sum(workers) from activity where settlement_id = settlement.id and profile_id is null), 0)
            from settlement where id = @0
            """, settlementId)), 0);
        var shares = Shares(settlementId, blocks, auto);
        var counts = Split(free, shares.Select(x => x.Share).ToList());
        var outside = new Dictionary();
        foreach (var r in _db.Rows("select distinct x.good_id from profile_good x join settlement_profile p on p.profile_id = x.profile_id where p.settlement_id = @0", settlementId))
        {
            long good = Convert.ToInt64(r[0]);
            string why = blocks.ContainsKey(good) ? (string)blocks[good] : "O produto não existe mais";
            if (why != "") outside[good] = why;
        }
        _db.Tx(() =>
        {
            var existing = _db.Rows("select id, good_id from activity where settlement_id = @0 and profile_id is not null", settlementId)
                .ToDictionary(r => Convert.ToInt64(r[1]), r => Convert.ToInt64(r[0]));
            var kept = new HashSet<long>();
            for (int i = 0; i < shares.Count; i++)
            {
                var (good, profile, _) = shares[i];
                if (existing.TryGetValue(good, out long id))
                    _db.Run("update activity set workers = @0, profile_id = @1, position = @2 where id = @3", counts[i], profile, AutoPosition + i, id);
                else
                    id = _db.Insert("insert into activity(settlement_id, good_id, workers, position, profile_id) values (@0, @1, @2, @3, @4)",
                        settlementId, good, counts[i], AutoPosition + i, profile);
                kept.Add(id);
            }
            foreach (long id in existing.Values.Where(id => !kept.Contains(id))) _db.Run("delete from activity where id = @0", id);
            return 0;
        });
        return outside;
    }

    /// A parte de cada bem possível (0 a 1, somam 1): entre os perfis com algo possível, pelo peso deles; dentro de cada um, pelo
    /// peso dos bens possíveis. Um bem em dois perfis soma as partes e fica com o perfil que deu mais.
    List<(long Good, long Profile, double Share)> Shares(long settlementId, Dictionary blocks, long auto)
    {
        var profiles = _db.Rows("select profile_id, weight from settlement_profile where settlement_id = @0 order by profile_id", settlementId)
            .Select(r => (Id: Convert.ToInt64(r[0]), Weight: Convert.ToDouble(r[1]))).ToList();
        if (profiles.Count == 0 && auto != 0) profiles.Add((auto, 1));  // sem perfil, a cidade segue o padrão
        var possible = new System.Collections.Generic.Dictionary<long, List<(long Good, double Weight)>>();
        foreach (var p in profiles)
            possible[p.Id] = _db.Rows("select good_id, weight from profile_good where profile_id = @0 order by good_id", p.Id)
                .Select(r => (Good: Convert.ToInt64(r[0]), Weight: Convert.ToDouble(r[1])))
                .Where(x => blocks.ContainsKey(x.Good) && (string)blocks[x.Good] == "").ToList();
        var active = profiles.Where(p => possible[p.Id].Count > 0).ToList();
        double total = active.Sum(p => p.Weight);
        var share = new System.Collections.Generic.Dictionary<long, double>();
        var owner = new System.Collections.Generic.Dictionary<long, (long Profile, double Part)>();
        foreach (var p in active)
        {
            double inner = possible[p.Id].Sum(x => x.Weight);
            foreach (var (good, weight) in possible[p.Id])
            {
                double part = p.Weight / total * weight / inner;
                share[good] = share.GetValueOrDefault(good) + part;
                if (!owner.TryGetValue(good, out var o) || part > o.Part) owner[good] = (p.Id, part);
            }
        }
        return share.OrderBy(kv => kv.Key).Select(kv => (kv.Key, owner[kv.Key].Profile, kv.Value)).ToList();
    }

    /// Reparte n pessoas pelas partes (que somam 1), em inteiros que somam n: o resto vai para as maiores sobras.
    static List<long> Split(long n, List<double> parts)
    {
        var whole = parts.Select(p => (long)Math.Floor(n * p)).ToList();
        long rest = n - whole.Sum();
        foreach (int i in parts.Select((p, i) => (Left: n * p - Math.Floor(n * p), I: i)).OrderByDescending(x => x.Left).ThenBy(x => x.I).Take((int)Math.Max(rest, 0)).Select(x => x.I))
            whole[i]++;
        return whole;
    }

    /// O que um perfil faria em cada cidade (para aplicar em lote): {place_id, name, country, population, settlement_id, possible
    /// (os nomes dos bens do perfil que dá para produzir ali)}. Uma cidade sem economia é vista com o alcance padrão.
    public Array<Dictionary> ProfilePreview(long profileId, long t, Terrain terrain, Dictionary layers)
    {
        var ground = GroundAt(t, terrain, Maps(layers));
        var goods = _db.Rows("select x.good_id, g.name from profile_good x join resource_type g on g.id = x.good_id where x.profile_id = @0 order by g.name collate nocase", profileId)
            .Select(r => (Id: Convert.ToInt64(r[0]), Name: Str(r[1]))).ToList();
        var result = new Array<Dictionary>();
        foreach (var c in Cities(t))
        {
            long sid = (long)c["settlement_id"];
            Dictionary blocks;
            if (sid != 0) blocks = GoodBlocks(sid, ground);
            else
            {
                var p = _db.Rows("select lat, lon from place where id = @0", (long)c["place_id"]);
                blocks = Blocks(Convert.ToDouble(p[0][0]), Convert.ToDouble(p[0][1]), 50, ground);
            }
            var row = c.Duplicate();
            var names = new Godot.Collections.Array();
            foreach (var g in goods.Where(g => blocks.ContainsKey(g.Id) && (string)blocks[g.Id] == "")) names.Add(g.Name);
            row["possible"] = names;
            result.Add(row);
        }
        return result;
    }
}
