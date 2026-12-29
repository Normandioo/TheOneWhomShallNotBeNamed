using System;
using System.Collections.Generic;
using System.Linq;
using Godot;
using Godot.Collections;

namespace Evron;

/// O comércio entre cidades (docs/recursos/plano-producao-populacao.md, etapa 3). A cidade que não dá conta de se alimentar compra de quem tem
/// gente e terra livres, que planta a mais para vender; e paga com parte do minério que tirou no mês. Sem moeda nem preço: um mês de trabalho
/// vale um mês de trabalho. O que sai de uma cidade é o que chega na outra.
/// shortcut: a distância é em linha reta e ignora mar, montanha e fronteira; trocar quando houver estradas e portos.
public partial class Registry
{
    const string TradeMigration = """
        -- O que cada cidade mandou para outra no mês. O estoque já conta isso em stock_movement; aqui fica quem trocou com quem.
        create table trade(
            run_id integer not null references production_run(id), from_id integer not null, to_id integer not null,
            good_id integer not null, qty real not null check (qty > 0));
        create index trade_run on trade(run_id);
        """;

    const string TradeNote = "comércio";

    /// Comida que vai de uma cidade para outra (as posições na lista de cidades do mês).
    sealed class Shipment
    {
        public int From, To;
        public double Qty;
    }

    /// Quantos camponeses ainda valem a pena: daí em diante, cada um a mais colhe menos do que come.
    static double WorthFarming(double yields, double landMax) => yields <= 1 ? 0 : landMax * Math.Log(yields) / yields;

    /// Quem compra comida de quem neste mês. Quem vende planta a mais com a gente parada (c.Farmers sobe); quem consegue comprar solta os
    /// camponeses que colhiam quase nada. Do par mais perto para o mais longe, para a ordem do banco não favorecer ninguém.
    List<Shipment> PlanTrade(List<CityPlan> cities, double yields, double months, double services, double mining)
    {
        var sent = new List<Shipment>();
        double reach = DemographyParam("comercio_km"), load = DemographyParam("carga");
        if (reach <= 0 || load <= 0) return sent;

        var buyers = new List<int>();
        var sellers = new List<int>();
        var need = new double[cities.Count];    // rações que faltam comprar
        var spare = new double[cities.Count];   // rações que dá para vender
        var carts = new double[cities.Count];   // comerciantes ainda livres
        var worth = new double[cities.Count];
        for (int i = 0; i < cities.Count; i++)
        {
            var c = cities[i];
            if (c.People <= 0) continue;
            long free = c.Workers - c.Hand;
            worth[i] = Math.Min(free, Math.Ceiling(WorthFarming(yields, c.LandMax)));
            need[i] = c.People - Math.Max(0, c.Stock) - Harvest(worth[i], yields, c.LandMax);
            if (c.Farmers > worth[i] || need[i] > Eps)
            {
                if (need[i] > Eps) buyers.Add(i);
                continue;
            }
            var (servants, pool) = Rest(c, free - c.Farmers, services, mining);
            long idle = free - c.Farmers - servants - pool;  // antes dos artesãos: eles ainda não fabricam nada sozinhos
            carts[i] = servants - servants / 3;  // o resto é a elite
            spare[i] = Math.Max(0, c.Stock - months * c.People)
                + (idle > 0 ? Harvest(Math.Min(c.Farmers + idle, worth[i]), yields, c.LandMax) - Harvest(c.Farmers, yields, c.LandMax) : 0);
            if (carts[i] > 0 && spare[i] > Eps) sellers.Add(i);
        }
        if (buyers.Count == 0 || sellers.Count == 0) return sent;

        var at = cities.Select(c => Vec.FromLatLon(c.Lat, c.Lon)).ToArray();
        double far = Math.Cos(Math.Min(reach / EvronGeo.RadiusKm, Math.PI)) - 1e-9;
        var pairs = new List<(double Km, int From, int To)>();
        foreach (int to in buyers)
            foreach (int from in sellers)
            {
                if (at[from].Dot(at[to]) < far) continue;
                double km = Vec.Angle(at[from], at[to]) * EvronGeo.RadiusKm;
                if (km <= reach) pairs.Add((km, from, to));
            }
        var left = (double[])need.Clone();
        foreach (var (km, from, to) in pairs.OrderBy(p => p.Km).ThenBy(p => cities[p.From].Place).ThenBy(p => cities[p.To].Place))
        {
            double carry = load / (1 + km / 100);  // a cada 100 km, mais uma viagem do mesmo tempo
            double qty = Math.Min(left[to], Math.Min(spare[from], carts[from] * carry));
            if (qty < 1) continue;
            left[to] -= qty;
            spare[from] -= qty;
            carts[from] -= qty / carry;
            sent.Add(new Shipment { From = from, To = to, Qty = qty });
        }
        foreach (var group in sent.GroupBy(s => s.From))
        {
            var c = cities[group.Key];
            double extra = group.Sum(s => s.Qty) - Math.Max(0, c.Stock - months * c.People);
            if (extra > 0) c.Farmers = (long)Math.Min(c.Workers - c.Hand, Math.Ceiling(FarmersFor(Harvest(c.Farmers, yields, c.LandMax) + extra, yields, c.LandMax)));
        }
        foreach (int to in sent.Select(s => s.To).Distinct())
        {
            var c = cities[to];
            double farmers = left[to] <= 1 ? worth[to] : FarmersFor(c.People - Math.Max(0, c.Stock) - (need[to] - left[to]), yields, c.LandMax);
            c.Farmers = (long)Math.Min(c.Farmers, Math.Max(worth[to], Math.Ceiling(Math.Min(farmers, c.Farmers))));
        }
        return sent;
    }

    /// O que chega de fato: quem vende tira primeiro a própria comida (o autor pode ter esvaziado o celeiro). made e stock: por cidade.
    static void TrimTrade(List<Shipment> sent, List<CityPlan> cities, double[] made, double[] stock)
    {
        foreach (var group in sent.GroupBy(s => s.From))
        {
            double can = Math.Max(0, stock[group.Key] + made[group.Key] - cities[group.Key].People), asked = group.Sum(s => s.Qty);
            if (asked > can) foreach (var s in group) s.Qty *= can / asked;
        }
        sent.RemoveAll(s => s.Qty <= Eps);
    }

    /// Grava as trocas do mês: a comida (o estoque dela entra na linha única de LiveMonth) e o pagamento, em minério tirado neste mês.
    /// Devolve as rações que cada cidade vendeu sem receber minério por elas: é o que vira moeda (RegistryMoney.cs).
    double[] SettleTrade(long run, long end, List<Shipment> sent, List<CityPlan> cities, ILookup<long, Work> busy, double yields, Func<long, long, double> balance)
    {
        void Record(long from, long to, long good, double qty) =>
            _db.Run("insert into trade(run_id, from_id, to_id, good_id, qty) values (@0, @1, @2, @3, @4)", run, from, to, good, qty);
        void Move(long settlement, long good, double qty) =>
            _db.Run("insert into stock_movement(settlement_id, good_id, t, qty, reason, run_id, note) values (@0, @1, @2, @3, @4, @5, @6)",
                settlement, good, end, qty, qty > 0 ? "producao" : "consumo", run, TradeNote);
        var unpaid = new double[cities.Count];
        foreach (var s in sent)
        {
            Record(cities[s.From].Settlement, cities[s.To].Settlement, Food, s.Qty);
            unpaid[s.From] += s.Qty;
        }
        foreach (var group in sent.GroupBy(s => s.To))
        {
            long buyer = cities[group.Key].Settlement;
            double food = group.Sum(s => s.Qty);
            var goods = busy[buyer].Where(w => w.Category == "mineral" && w.Made > Eps && w.PerPerson > 0)
                .GroupBy(w => w.Output).Select(g => (Good: g.Key, Qty: g.Sum(w => w.Made), Work: g.Sum(w => w.Made / w.PerPerson))).ToList();
            double worth = goods.Sum(g => g.Work);
            if (worth <= Eps) continue;  // não tem com que pagar: a venda inteira vira moeda
            double part = Math.Min(1, food / yields / worth);
            foreach (var g in goods)
            {
                // Outra retirada do mês pode ter esvaziado o estoque: nunca paga o que não tem.
                double paid = Math.Min(g.Qty * part, balance(buyer, g.Good));
                if (paid <= Eps) continue;
                Move(buyer, g.Good, -paid);
                double covered = paid * g.Work / g.Qty * yields / food;  // a parte da compra que este minério cobre
                foreach (var s in group)
                {
                    unpaid[s.From] = Math.Max(0, unpaid[s.From] - s.Qty * covered);
                    long seller = cities[s.From].Settlement;
                    Move(seller, g.Good, paid * s.Qty / food);
                    Record(buyer, seller, g.Good, paid * s.Qty / food);
                }
            }
        }
        return unpaid;
    }

    /// As trocas do último mês calculado até t, das que levam mais trabalho para as menores: {from_id, to_id, from, to, from_lat, from_lon, to_lat,
    /// to_lon, food (rações), goods: "12 t de Cobre, …" (o que voltou em pagamento), km}. placeId 0 = do mundo todo; limit 0 = todas.
    public Array<Dictionary> TradeRoutes(long t, long placeId, long limit)
    {
        var rows = _db.Rows("""
            with last as (select id from production_run where month_end <= @0 order by month_end desc limit 1)
            select x.from_id, x.to_id, a.name, b.name, a.lat, a.lon, b.lat, b.lon, x.qty
            from trade x join last on x.run_id = last.id join settlement a on a.id = x.from_id join settlement b on b.id = x.to_id
            where x.good_id = 0 and (@1 = 0 or a.place_id = @1 or b.place_id = @1)
            order by x.qty desc, x.from_id, x.to_id limit @2
            """, t, placeId, limit > 0 ? limit : -1);
        if (rows.Count == 0) return new();
        var paid = _db.Rows("""
            with last as (select id from production_run where month_end <= @0 order by month_end desc limit 1)
            select x.to_id, x.from_id, g.name, coalesce(g.unit, ''), x.qty from trade x join last on x.run_id = last.id
            join resource_type g on g.id = x.good_id where x.good_id <> 0 order by g.name
            """, t).ToLookup(r => (Convert.ToInt64(r[0]), Convert.ToInt64(r[1])), r => $"{Num(Convert.ToDouble(r[4]))} {Str(r[3])}".Trim() + $" de {Str(r[2])}");
        double D(object? o) => Convert.ToDouble(o);
        return new(rows.Select(r => new Dictionary
        {
            ["from_id"] = Convert.ToInt64(r[0]), ["to_id"] = Convert.ToInt64(r[1]), ["from"] = Str(r[2]), ["to"] = Str(r[3]),
            ["from_lat"] = D(r[4]), ["from_lon"] = D(r[5]), ["to_lat"] = D(r[6]), ["to_lon"] = D(r[7]), ["food"] = D(r[8]),
            ["goods"] = string.Join(", ", paid[(Convert.ToInt64(r[0]), Convert.ToInt64(r[1]))]),
            ["km"] = Vec.Angle(Vec.FromLatLon(D(r[4]), D(r[5])), Vec.FromLatLon(D(r[6]), D(r[7]))) * EvronGeo.RadiusKm,
        }));
    }
}
