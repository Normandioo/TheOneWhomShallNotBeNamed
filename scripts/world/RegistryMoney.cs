using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// A moeda e os impostos (docs/recursos/plano-producao-populacao.md). Cada país escolhe a sua moeda e o seu imposto; quem não escolhe segue o padrão
/// do mundo. Vender comida gera moeda, na moeda do país de quem vende; a elite recolhe uma parte, dividida entre o cofre da cidade e o do país.
/// shortcut: a moeda registra a venda e não a impede (quem compra não paga com ela); trocar quando os cofres souberem gastar.
public partial class Registry
{
    const string MoneyMigration = """
        create table currency(id integer primary key, name text not null unique check (trim(name) <> ''));
        insert into currency(id, name) values (1, 'Moeda');

        -- O que cada país escolheu, desde quando: refazer o passado usa a escolha de cada época. country_id 0 = o padrão do mundo.
        -- mode: 'padrao' (segue o mundo), 'sem' (sem moeda) ou 'moeda'. tax: % da venda; country_share: % do imposto que vai para o país.
        create table money_policy(
            id integer primary key, country_id integer not null, t integer not null,
            mode text not null check (mode in ('padrao', 'sem', 'moeda')), currency_id integer references currency(id),
            tax real not null check (tax between 0 and 100), country_share real not null check (country_share between 0 and 100),
            unique (country_id, t), check (mode <> 'moeda' or currency_id is not null), check (country_id <> 0 or mode <> 'padrao'));

        -- O dinheiro que as vendas de uma cidade geraram no mês. O país é o daquela época: a fronteira pode mudar depois. Os saldos são somas daqui.
        create table money_month(
            id integer primary key, run_id integer not null references production_run(id), t integer not null, settlement_id integer not null,
            country_id integer not null, currency_id integer not null references currency(id),
            made real not null, city_tax real not null, country_tax real not null);
        create index money_month_run on money_month(run_id);
        create index money_month_country on money_month(country_id, t);
        create index money_month_city on money_month(settlement_id, t);

        -- O que o autor pôs ou tirou do cofre de um país.
        create table treasury_entry(
            id integer primary key, country_id integer not null, currency_id integer not null references currency(id),
            t integer not null, qty real not null check (qty <> 0), note text);
        create index treasury_entry_country on treasury_entry(country_id, t);
        """;

    sealed record MoneyPolicy(string Mode, long Currency, double Tax, double Share, long Since);

    static readonly MoneyPolicy FirstPolicy = new("moeda", 1, 10, 50, 0);  // o padrão do mundo enquanto ninguém mexe: escolha de projeto

    /// A escolha de cada país em t (a mais recente até lá), com a do mundo na chave 0.
    System.Collections.Generic.Dictionary<long, MoneyPolicy> MoneyPolicies(long t)
    {
        var all = new System.Collections.Generic.Dictionary<long, MoneyPolicy> { [0] = FirstPolicy };
        foreach (var r in _db.Rows("select country_id, mode, coalesce(currency_id, 0), tax, country_share, t from money_policy where t <= @0 order by t", t))
            all[Convert.ToInt64(r[0])] = new(Str(r[1]), Convert.ToInt64(r[2]), Convert.ToDouble(r[3]), Convert.ToDouble(r[4]), Convert.ToInt64(r[5]));
        return all;
    }

    /// As vendas do mês viram moeda. sold: rações vendidas por cidade, fora as pagas em minério. A mesma regra da tabela de Cidades diz de que país
    /// é a cidade: o vínculo dela, ou o território pintado onde está.
    void MintSales(long run, long start, long end, List<CityPlan> cities, double[] sold, Territory? countries)
    {
        if (!sold.Any(x => x > Eps)) return;
        double price = DemographyParam("preco_comida");
        if (price <= 0) return;
        var policies = MoneyPolicies(start);
        var linked = _db.Rows("select x.place_id, min(x.entity_id) from presence x join entity e on e.id = x.entity_id where e.kind = 'pais' " +
                              "and x.valid_from <= @0 and @0 < x.valid_to group by 1", start)
            .ToDictionary(r => Convert.ToInt64(r[0]), r => Convert.ToInt64(r[1]));
        for (int i = 0; i < cities.Count; i++)
        {
            if (sold[i] <= Eps) continue;
            var c = cities[i];
            if (!linked.TryGetValue(c.Place, out long country) && countries != null)
            {
                var at = Vec.FromLatLon(c.Lat, c.Lon);
                country = countries.OwnerAt(new Vector3((float)at.X, (float)at.Y, (float)at.Z));
            }
            if (country == 0) continue;  // fora de país não há quem cunhe
            var policy = policies.TryGetValue(country, out var own) && own.Mode != "padrao" ? own : policies[0];
            if (policy.Mode != "moeda") continue;
            double made = sold[i] * price;
            double tax = c.Services / 3 > 0 ? made * policy.Tax / 100 : 0;  // sem elite, ninguém recolhe
            double toCountry = tax * policy.Share / 100;
            _db.Run("insert into money_month(run_id, t, settlement_id, country_id, currency_id, made, city_tax, country_tax) values (@0, @1, @2, @3, @4, @5, @6, @7)",
                run, end, c.Settlement, country, policy.Currency, made, tax - toCountry, toCountry);
        }
    }

    public Array<Dictionary> Currencies() => new(_db.Rows("select id, name from currency order by name collate nocase, id").Select(r =>
        new Dictionary { ["id"] = Convert.ToInt64(r[0]), ["name"] = Str(r[1]) }));

    /// O país (0 = o padrão do mundo) passa a usar isto a partir do primeiro mês que começar em t ou depois. mode "moeda": currency, ou a moeda
    /// de nome newName, criada se não existir (várias escolhas podem usar a mesma).
    public void SetMoneyPolicy(long country, string mode, long currency, string newName, double tax, double countryShare, long t)
    {
        if (country != 0 && Kind(country) != "pais") throw new ArgumentException("só um país escolhe moeda e imposto");
        if (mode is not ("padrao" or "sem" or "moeda") || country == 0 && mode == "padrao") throw new ArgumentException($"escolha de moeda desconhecida: {mode}");
        if (!(tax is >= 0 and <= 100) || !(countryShare is >= 0 and <= 100)) throw new ArgumentException("o imposto e a parte do país vão de 0 a 100%");
        _db.Tx(() =>
        {
            string name = newName.Trim();
            if (mode == "moeda" && name != "")
                currency = _db.Scalar("select id from currency where name = @0 collate nocase", name) is long known ? known
                    : _db.Insert("insert into currency(name) values (@0)", name);
            if (mode == "moeda" && _db.Scalar("select 1 from currency where id = @0", currency) == null) throw new ArgumentException("a moeda não existe");
            _db.Run("delete from money_policy where country_id = @0 and t = @1", country, t);
            return _db.Insert("insert into money_policy(country_id, t, mode, currency_id, tax, country_share) values (@0, @1, @2, @3, @4, @5)",
                country, t, mode, mode == "moeda" ? currency : null, tax, countryShare);
        });
    }

    /// O autor põe (qty > 0) ou tira (qty < 0) dinheiro do cofre do país. Recusa tirar mais do que há.
    public void AdjustTreasury(long country, long currency, double qty, long t, string note)
    {
        if (Kind(country) != "pais") throw new ArgumentException("só um país tem cofre");
        if (!(Math.Abs(qty) > Eps && double.IsFinite(qty))) throw new ArgumentException("informe uma quantia diferente de zero");
        if (_db.Scalar("select 1 from currency where id = @0", currency) == null) throw new ArgumentException("a moeda não existe");
        double have = Treasury(country, Forever).GetValueOrDefault(currency);
        if (qty < 0 && have + qty < -Eps) throw new ArgumentException($"o cofre tem só {Num(have)}: não dá para tirar {Num(-qty)}");
        _db.Run("insert into treasury_entry(country_id, currency_id, t, qty, note) values (@0, @1, @2, @3, @4)", country, currency, t, qty, Optional(note));
    }

    System.Collections.Generic.Dictionary<long, double> Treasury(long country, long t) =>
        _db.Rows("select c, sum(q) from (select currency_id c, country_tax q from money_month where country_id = @0 and t <= @1 " +
                 "union all select currency_id, qty from treasury_entry where country_id = @0 and t <= @1) group by c", country, t)
            .ToDictionary(r => Convert.ToInt64(r[0]), r => Convert.ToDouble(r[1]));

    /// O dinheiro de um país em t: {mode, currency_id, tax, share (a escolha dele), uses (a moeda que vale, "" = sem moeda), world ("" = sem moeda),
    /// made, taxed (o último mês calculado), purses: [{currency_id, name, treasury (cofre do país; negativo = dívida), cities (cofres das cidades),
    /// merchants (com os comerciantes)}]}.
    public Dictionary CountryMoney(long country, long t)
    {
        var policies = MoneyPolicies(t);
        var world = policies[0];
        var own = policies.TryGetValue(country, out var p) ? p : new MoneyPolicy("padrao", 0, world.Tax, world.Share, 0);
        var used = own.Mode == "padrao" ? world : own;
        var names = _db.Rows("select id, name from currency").ToDictionary(r => Convert.ToInt64(r[0]), r => Str(r[1]));
        string NameOf(MoneyPolicy q) => q.Mode == "moeda" ? names[q.Currency] : "";
        var treasury = Treasury(country, t);
        var local = _db.Rows("select currency_id, sum(city_tax), sum(made - city_tax - country_tax) from money_month where country_id = @0 and t <= @1 group by 1", country, t)
            .ToDictionary(r => Convert.ToInt64(r[0]), r => (Cities: Convert.ToDouble(r[1]), Merchants: Convert.ToDouble(r[2])));
        var last = _db.Rows("select coalesce(sum(made), 0), coalesce(sum(city_tax + country_tax), 0) from money_month where country_id = @0 " +
                            "and t = (select max(month_end) from production_run where month_end <= @1)", country, t)[0];
        return new Dictionary
        {
            ["mode"] = own.Mode, ["currency_id"] = used.Currency, ["tax"] = used.Tax, ["share"] = used.Share, ["uses"] = NameOf(used), ["world"] = NameOf(world),
            ["made"] = Convert.ToDouble(last[0]), ["taxed"] = Convert.ToDouble(last[1]),
            ["purses"] = new Array<Dictionary>(treasury.Keys.Union(local.Keys).Order().Select(id => new Dictionary
            {
                ["currency_id"] = id, ["name"] = names[id], ["treasury"] = treasury.GetValueOrDefault(id),
                ["cities"] = local.GetValueOrDefault(id).Cities, ["merchants"] = local.GetValueOrDefault(id).Merchants,
            })),
        };
    }
}
