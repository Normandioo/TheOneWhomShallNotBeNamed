using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// Diplomacia e crônica. A situação entre dois países é um vínculo (relation) de um tipo diplomático: os tipos têm o código começado
/// por "dip." e uma linha em diplomacy_type (mão dupla ou única, e as cores no mapa). Em cada instante um par de países tem no máximo
/// uma situação, seja qual for o sentido; sem registro, a relação é neutra (não se grava um vínculo para cada par do mundo).
/// A crônica é a lista do que aconteceu, escrita pelo mestre: nada aqui é calculado. A ideia das relações veio do Azgaar's Fantasy Map
/// Generator; o código e as cores são daqui.
public partial class Registry
{
    /// O ponto não sai do Slug: um tipo de vínculo criado pelo usuário nunca tem um código destes.
    const string Dip = "dip.";
    const string NotDiplomatic = "type not like 'dip.%'";

    const string ChronicleMigration = """
        -- rgb: a cor do OUTRO país para quem está na origem do vínculo; in_rgb: para quem está no destino. Iguais na mão dupla.
        create table diplomacy_type(
            code text primary key references relation_type(code),
            mutual integer not null check (mutual in (0, 1)),
            rgb integer not null,
            in_rgb integer not null);
        insert into relation_type(code, out_label, in_label, src_kind, dst_kind) values
            ('dip.aliado',       'Aliado',       'Aliado',       'pais', 'pais'),
            ('dip.amigo',        'Amigo',        'Amigo',        'pais', 'pais'),
            ('dip.suspeita',     'Suspeita',     'Suspeita',     'pais', 'pais'),
            ('dip.rival',        'Rival',        'Rival',        'pais', 'pais'),
            ('dip.inimigo',      'Inimigo',      'Inimigo',      'pais', 'pais'),
            ('dip.desconhecido', 'Desconhecido', 'Desconhecido', 'pais', 'pais'),
            ('dip.vassalo',      'Vassalo de',   'Suserano de',  'pais', 'pais');
        insert into diplomacy_type(code, mutual, rgb, in_rgb) values
            ('dip.aliado',       1, 0x2F9E44, 0x2F9E44),
            ('dip.amigo',        1, 0x9BD770, 0x9BD770),
            ('dip.suspeita',     1, 0xF2C14E, 0xF2C14E),
            ('dip.rival',        1, 0xE8772E, 0xE8772E),
            ('dip.inimigo',      1, 0xC92A2A, 0xC92A2A),
            ('dip.desconhecido', 1, 0x5B6168, 0x5B6168),
            ('dip.vassalo',      0, 0x1F5FBF, 0x74C0FC);

        -- t_to é o último instante do acontecimento (incluído): igual a t_from num momento só, o maior inteiro se ainda está em curso.
        create table chronicle_event(
            id integer primary key,
            title text not null,
            kind text not null default '',
            t_from integer not null,
            t_to integer not null,
            text text not null default '',
            lat real,
            lon real,
            check (t_from <= t_to),
            check ((lat is null) = (lon is null)));
        create index chronicle_event_from on chronicle_event(t_from);
        create table chronicle_country(
            event_id integer not null references chronicle_event(id),
            entity_id integer not null references entity(id),
            primary key (event_id, entity_id));
        create index chronicle_country_entity on chronicle_country(entity_id);
        """;

    // ---- tipos de relação entre países ----

    /// {code, label, in_label, mutual, rgb, in_rgb, used}: used = quantos vínculos de qualquer época usam o tipo.
    public Array<Dictionary> DiplomacyTypes() => new(
        _db.Rows("select d.code, t.out_label, t.in_label, d.mutual, d.rgb, d.in_rgb, (select count(*) from relation r where r.type = d.code) " +
                 "from diplomacy_type d join relation_type t on t.code = d.code order by d.rowid")
           .Select(r => new Dictionary { ["code"] = Str(r[0]), ["label"] = Str(r[1]), ["in_label"] = Str(r[2]), ["mutual"] = Convert.ToInt64(r[3]) == 1,
                                         ["rgb"] = Convert.ToInt64(r[4]), ["in_rgb"] = Convert.ToInt64(r[5]), ["used"] = Convert.ToInt64(r[6]) }));

    /// Cria (code "") ou muda um tipo de relação entre países; devolve o código. inLabel é o nome visto do outro lado: vazio = mão dupla,
    /// os dois lados leem o mesmo. O sentido só se escolhe ao criar, porque os vínculos já gravados dependem dele.
    public string SaveDiplomacyType(string code, string label, string inLabel, long rgb, long inRgb) => _db.Tx(() =>
    {
        label = Clean(label);
        bool mutual = code == "" ? inLabel.Trim() == "" : Convert.ToInt64(
            _db.Scalar("select mutual from diplomacy_type where code = @0", code) ?? throw new ArgumentException($"tipo de relação inexistente: {code}")) == 1;
        inLabel = mutual ? label : Clean(inLabel);
        if (mutual) inRgb = rgb;
        if (rgb is < 0 or > 0xFFFFFF || inRgb is < 0 or > 0xFFFFFF) throw new ArgumentException("cor fora de 0..16777215");
        foreach (var name in new[] { label, inLabel })
            if (_db.Scalar("select 1 from relation_type t join diplomacy_type d on d.code = t.code where t.code <> @0 and " +
                           "(t.out_label = @1 collate nocase or t.in_label = @1 collate nocase)", code, name) != null)
                throw new ArgumentException($"já existe uma relação chamada {name}");
        if (code != "")
        {
            _db.Run("update relation_type set out_label = @1, in_label = @2 where code = @0", code, label, inLabel);
            _db.Run("update diplomacy_type set rgb = @1, in_rgb = @2 where code = @0", code, rgb, inRgb);
            return code;
        }
        code = UniqueCode(Dip + Slug(label, "relacao"), c => _db.Scalar("select 1 from relation_type where code = @0", c) != null);
        _db.Run("insert into relation_type(code, out_label, in_label, src_kind, dst_kind) values (@0, @1, @2, 'pais', 'pais')", code, label, inLabel);
        _db.Run("insert into diplomacy_type(code, mutual, rgb, in_rgb) values (@0, @1, @2, @3)", code, mutual ? 1 : 0, rgb, inRgb);
        return code;
    });

    /// Apaga um tipo que nenhum país usa, em época nenhuma.
    public void DeleteDiplomacyType(string code) => _db.Tx(() =>
    {
        if (_db.Scalar("select 1 from relation where type = @0", code) != null) throw new ArgumentException("há países com essa relação; mude-os antes de apagar o tipo");
        if (_db.Run("delete from diplomacy_type where code = @0", code) == 0) throw new ArgumentException($"tipo de relação inexistente: {code}");
        return _db.Run("delete from relation_type where code = @0", code);
    });

    // ---- relações entre países ----

    const string OfPair = "((r.src = @0 and r.dst = @1) or (r.src = @1 and r.dst = @0)) and r.type like 'dip.%'";

    /// Um par de países não tem duas situações ao mesmo tempo, mesmo escritas em sentidos contrários (chamado por LinkDuring).
    void RefuseSecondSituation(long a, long b, long from, long to)
    {
        if (_db.Scalar($"select 1 from relation r where {OfPair} and r.valid_from < @3 and @2 < r.valid_to", a, b, from, to) != null)
            throw new ArgumentException($"os países {a} e {b} já têm uma relação nesse período");
    }

    /// A relação entre a e b passa a ser essa a partir de t ("" = neutra). Num tipo de mão única, a é a origem (a é vassalo de b).
    /// A situação que valia em t termina ali; a nova vale até o fim dela ou até a próxima mudança já registrada, que não é tocada.
    public void SetDiplomacy(long a, long b, string type, long t) => _db.Tx(() =>
    {
        if (a == b || Kind(a) != "pais" || Kind(b) != "pais") throw new ArgumentException("a relação é entre dois países diferentes");
        bool mutual = false;
        if (type != "")
            mutual = Convert.ToInt64(_db.Scalar("select mutual from diplomacy_type where code = @0", type) ?? throw new ArgumentException($"tipo de relação inexistente: {type}")) == 1;
        bool Same(object?[] r) => Str(r[1]) == type && (mutual || Convert.ToInt64(r[2]) == a);

        var rows = _db.Rows($"select r.id, r.type, r.src, r.valid_from, r.valid_to from relation r where {OfPair} order by r.valid_from", a, b);
        var now = rows.Find(r => Convert.ToInt64(r[3]) <= t && t < Convert.ToInt64(r[4]));
        if (now == null ? type == "" : Same(now)) return 0;
        var next = rows.Find(r => Convert.ToInt64(r[3]) > t);
        long end = Convert.ToInt64(now != null ? now[4] : next != null ? next[3] : Forever);
        if (now != null && Convert.ToInt64(now[3]) == t) DeleteLink(Convert.ToInt64(now[0]));  // mudou no mesmo instante em que começou: é correção
        else if (now != null) _db.Run("update relation set valid_to = @0 where id = @1", t, now[0]);
        if (type == "") return 0;
        // Voltou, no mesmo instante, ao que era antes: a anterior continua, em vez de ser cortada em duas.
        var before = rows.Find(r => Convert.ToInt64(r[4]) == t && Same(r));
        if (before != null) _db.Run("update relation set valid_to = @0 where id = @1", end, before[0]);
        else LinkDuring(a, b, type, t, end);
        return 0;
    });

    /// As relações do país no instante t, vistas do lado dele: {id, type, outgoing, label, rgb, other_id, other_name, from, to}.
    /// Quem não está na lista é neutro.
    public Array<Dictionary> Diplomacy(long country, long t) =>
        DiplomacyRows(country, "(r.src = @0 or r.dst = @0) and r.valid_from <= @1 and @1 < r.valid_to order by d.rowid, r.id", t);

    /// Todas as situações entre dois países, da mais antiga à mais nova, vistas do lado de a (mesmo formato de Diplomacy).
    public Array<Dictionary> DiplomacyBetween(long a, long b) => DiplomacyRows(a, OfPair + " order by r.valid_from", b);

    Array<Dictionary> DiplomacyRows(long country, string where, long arg) => new(
        _db.Rows("select r.id, r.type, r.src, r.dst, r.valid_from, r.valid_to, t.out_label, t.in_label, d.rgb, d.in_rgb from relation r " +
                 "join diplomacy_type d on d.code = r.type join relation_type t on t.code = r.type where " + where, country, arg)
           .Select(r =>
           {
               bool outgoing = Convert.ToInt64(r[2]) == country;
               long other = Convert.ToInt64(outgoing ? r[3] : r[2]);
               return new Dictionary { ["id"] = Convert.ToInt64(r[0]), ["type"] = Str(r[1]), ["outgoing"] = outgoing, ["label"] = Str(outgoing ? r[6] : r[7]),
                                       ["rgb"] = Convert.ToInt64(outgoing ? r[8] : r[9]), ["other_id"] = other, ["other_name"] = Name(other),
                                       ["from"] = Convert.ToInt64(r[4]), ["to"] = Convert.ToInt64(r[5]) };
           }));

    // ---- crônica ----

    /// Grava um acontecimento {id (0 = novo), title, kind, from, to, text, lat, lon, countries}; devolve o id. to é o último instante
    /// (igual a from = um momento só; Forever = ainda em curso). Sem lat e lon, não tem lugar.
    public long SaveEvent(Dictionary e) => _db.Tx(() =>
    {
        long id = e.TryGetValue("id", out var i) ? i.AsInt64() : 0;
        string title = Clean(e["title"].AsString()), kind = e["kind"].AsString().Trim(), text = e["text"].AsString().Trim();
        long from = e["from"].AsInt64(), to = e["to"].AsInt64();
        if (to < from) throw new ArgumentException("o fim do acontecimento é antes do começo");
        object? lat = null, lon = null;
        if (e.ContainsKey("lat"))
        {
            double la = e["lat"].AsDouble(), lo = e["lon"].AsDouble();
            if (!(Math.Abs(la) <= 90 && Math.Abs(lo) <= 180)) throw new ArgumentException($"lugar fora do globo: {la}, {lo}");
            (lat, lon) = (la, lo);
        }
        var countries = e["countries"].AsGodotArray().Select(c => c.AsInt64()).Distinct().ToList();
        if (countries.Any(c => Kind(c) != "pais")) throw new ArgumentException("só países entram na lista de países do acontecimento");
        if (id == 0)
            id = _db.Insert("insert into chronicle_event(title, kind, t_from, t_to, text, lat, lon) values (@0, @1, @2, @3, @4, @5, @6)", title, kind, from, to, text, lat, lon);
        else if (_db.Run("update chronicle_event set title = @1, kind = @2, t_from = @3, t_to = @4, text = @5, lat = @6, lon = @7 where id = @0", id, title, kind, from, to, text, lat, lon) == 0)
            throw new ArgumentException($"o acontecimento {id} não existe");
        _db.Run("delete from chronicle_country where event_id = @0", id);
        foreach (var c in countries) _db.Run("insert into chronicle_country(event_id, entity_id) values (@0, @1)", id, c);
        return id;
    });

    public void DeleteEvent(long id) => _db.Tx(() =>
    {
        _db.Run("delete from chronicle_country where event_id = @0", id);
        return _db.Run("delete from chronicle_event where id = @0", id) == 0 ? throw new ArgumentException($"o acontecimento {id} não existe") : 0;
    });

    /// Os acontecimentos que tocam o período [from, to], do mais novo ao mais antigo. country 0 = qualquer país; kind "" = qualquer tipo.
    /// Cada um no formato de SaveEvent, com countries = [{id, name}] (o nome que o país tinha na época). No máximo limit.
    public Array<Dictionary> Chronicle(long country, string kind, long from, long to, long limit) => new(
        _db.Rows("select id, title, kind, t_from, t_to, text, lat, lon from chronicle_event e where t_from <= @3 and @2 <= t_to and (@1 = '' or kind = @1 collate nocase) " +
                 "and (@0 = 0 or exists (select 1 from chronicle_country c where c.event_id = e.id and c.entity_id = @0)) order by t_from desc, id desc limit @4",
                 country, kind, from, to, limit).Select(EventRow));

    /// Um acontecimento, no mesmo formato; vazio se não existe.
    public Dictionary Event(long id) =>
        _db.Rows("select id, title, kind, t_from, t_to, text, lat, lon from chronicle_event where id = @0", id).Select(EventRow).FirstOrDefault() ?? new Dictionary();

    Dictionary EventRow(object?[] r)
    {
        long t = Convert.ToInt64(r[3]);
        var e = new Dictionary { ["id"] = Convert.ToInt64(r[0]), ["title"] = Str(r[1]), ["kind"] = Str(r[2]), ["from"] = t, ["to"] = Convert.ToInt64(r[4]), ["text"] = Str(r[5]) };
        if (r[6] != null) { e["lat"] = Convert.ToDouble(r[6]); e["lon"] = Convert.ToDouble(r[7]); }
        e["countries"] = new Array<Dictionary>(_db.Rows("select entity_id from chronicle_country where event_id = @0 order by rowid", r[0]).Select(c =>
        {
            long id = Convert.ToInt64(c[0]);
            return new Dictionary { ["id"] = id, ["name"] = NameAt(id, t) is { Length: > 0 } n ? n : Name(id) };
        }));
        return e;
    }

    /// Os tipos de acontecimento já escritos, em ordem alfabética.
    public string[] EventKinds() => _db.Rows("select distinct kind from chronicle_event where kind <> '' order by kind collate nocase").Select(r => Str(r[0])).ToArray();
}
