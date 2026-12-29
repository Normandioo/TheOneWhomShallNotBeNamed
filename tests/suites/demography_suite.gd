extends "res://tests/test_suite.gd"
## A cidade que vive sozinha (docs/recursos/plano-producao-populacao.md, etapa 1; aceite A08 e A09), sem cena: a cidade planta, come, minera e
## cresce só com a população dada; a comida e a gente fecham a conta; as travas do autor ficam; a terra dividida não alimenta duas cidades;
## refazer o passado repete os mesmos números; o valor do autor prevalece; o sistema antigo fica como história.

const Calendar = preload("res://scripts/world/calendar.gd")
const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const Terrain = preload("res://scripts/world/Terrain.cs")
const Territory = preload("res://scripts/world/Territory.cs")
const FOOD := 0

var r
var terrain: Terrain
var biomes
var start: int = Calendar.to_seconds(1, 1, 1)


func run() -> void:
	var height := Image.create(1024, 512, false, Image.FORMAT_RF)
	height.fill(Color(100.0, 0, 0))
	terrain = Terrain.new()
	terrain.Setup(height)
	biomes = Territory.new()
	biomes.Setup(terrain)
	biomes.Dab(EvronGeo.dir(0.0, 60.0), 900.0, 1, false, -1)  # deserto
	r = load("res://scripts/world/Registry.cs").new()
	r.Open(":memory:")
	var country: int = r.Create("pais", "Lumen")
	var fertile := _city(country, "Aster", 10.0, 20.0, 10000)
	var desert := _city(country, "Seca", 0.0, 60.0, 60000)
	var empty: int = r.AddPlace("Sem censo", "assentamento", -20.0, -20.0, 0.0, "")

	# Um ano, sem configurar nada.
	_run(0, 12)
	var a: Array = r.DemographyHistory(fertile)
	var d: Array = r.DemographyHistory(desert)
	if a.size() != 12 or a[0].after <= 10000.0 or a[0].after > 10100.0 or d[0].after >= 60000.0:
		return fail("a terra boa cresce ~0,6%% ao ano e a cidade grande no deserto encolhe: %s, %s" % [a[0], d[0]])
	for h in a + d:
		if h.after != h.before + h.births - h.deaths - h.famine:
			return fail("depois = antes + nascimentos − mortes − fome: %s" % [h])
	if r.DemographyHistory(empty).size() != 0:
		return fail("cidade sem população em número não entra na conta")
	if r.RunWorldMonth(start, Calendar.add_months(start, 1), 7, terrain, {}, biomes, null).ran:
		return fail("o mesmo mês não roda duas vezes")
	ok("um ano: %s | %s" % [a[0].note, d[0].note])

	# A comida fecha: o que entrou menos o que saiu é o estoque; a gente por ocupação soma a população.
	for place in [fertile, desert]:
		var eco := _eco(place)
		var sum := 0.0
		for m in 12:
			var rep: Dictionary = r.CityReport(place, Calendar.add_months(start, m + 1))
			sum += rep.food_made - rep.food_eaten
			var people := 0
			for g in rep.groups:
				people += int(g.people)
			if people != int(rep.after) or absf(rep.food_stock - sum) > 1e-3 or absf(_stock(eco, FOOD, m + 1) - sum) > 1e-3 or rep.farmers > rep.workers:
				return fail("mês %d: a comida ou a gente não fecha: %s" % [m + 1, rep])
	var rich: Dictionary = r.CityReport(fertile, _at(12))
	var poor: Dictionary = r.CityReport(desert, _at(12))
	if not "Cresceu" in rich.text or not "Faltou" in poor.text or rich.food_stock <= 0.0:
		return fail("a frase da cidade diz o que houve: %s | %s" % [rich.text, poor.text])
	ok("contas fechadas: %s | %s" % [rich.text, poor.text])

	# A terra não alimenta duas: uma vizinha colada tira parte da terra da outra, e a soma não passa do que era.
	var alone: float = a[0].capacity
	var twin := _city(country, "Vizinha", 10.0, 20.3, 1000, 12)
	_run(12, 13)
	var shared: float = r.DemographyHistory(fertile)[0].capacity
	var other: float = r.DemographyHistory(twin)[0].capacity
	if shared >= alone or other <= 0.0 or shared + other > alone * 1.9:
		return fail("a terra comum fica com a cidade mais perto: %f sozinha, %f e %f juntas" % [alone, shared, other])
	var ghost := _city(country, "Vazia", 10.0, 20.1, 0, 13)
	_run(13, 14)
	if r.DemographyHistory(ghost)[0].after != 0.0 or r.DemographyHistory(fertile)[0].capacity < shared * 0.999:
		return fail("cidade vazia continua vazia e não toma a terra das outras")
	r.ResetWorld(_at(13))
	ok("terra dividida: %d sozinha; %d e %d com a vizinha" % [alone, shared, other])

	# Minas: sozinha, a cidade tira só minério de uso antigo; a trava do autor fica; a reserva desce o que o estoque sobe.
	if not r.ImportMinerals(_deposits()) in ["", null]:
		return fail("os minérios de teste entram")
	var copper := int(r.ResourceTypes("Cobre")[0].id)
	var uranium := int(r.ResourceTypes("Urânio")[0].id)
	var eco := _eco(fertile)
	_run(13, 14)
	var mined := _stock(eco, copper, 14)
	if mined <= 0.0 or _stock(eco, uranium, 14) != 0.0:
		return fail("sem perfil, a cidade tira cobre e deixa o urânio: %f, %f" % [mined, _stock(eco, uranium, 14)])
	r.AddActivity(eco, uranium, 300)
	_run(14, 15)
	var hand: Array = Array(r.Activities(eco)).filter(func(x): return int(x.good_id) == uranium and int(x.profile_id) == 0)
	if hand.size() != 1 or int(hand[0].workers) != 300 or _stock(eco, uranium, 15) <= 0.0:
		return fail("a trava do autor fica como ele pôs: %s" % [hand])
	var site: int = int(r.Occurrences(copper)[0].id)
	var res: Dictionary = r.OccurrenceReserve(site)
	var both := _stock(eco, copper, 15) + _stock(_eco(twin), copper, 15)  # a vizinha tira da mesma jazida
	if absf(res.extracted - both) > 1e-6 or res.wear >= 1.0:
		return fail("a jazida guarda o que saiu dela e rende menos: %s" % [res])
	ok("minas: %s cobre no mês, urânio só com a trava de 300" % mined)

	# Refazer o passado: os mesmos números, com estoque, reserva e população juntos.
	var before := _state([fertile, desert, twin])
	r.ResetWorld(_at(6))
	if r.DemographyHistory(fertile).size() != 6 or r.OccurrenceReserve(site).wear != 1.0 or _stock(eco, copper, 15) != 0.0:
		return fail("apagar devolve a reserva e o estoque, e guarda os meses de antes")
	_run(6, 15)
	# (nos meses refeitos valem as escolhas de hoje: por isso repete-se outra vez antes de comparar)
	var again := _state([fertile, desert, twin])
	r.ResetWorld(_at(6))
	_run(6, 15)
	if _state([fertile, desert, twin]) != again or before == "":
		return fail("refazer com a mesma semente e as mesmas escolhas repete os números")
	ok("refazer o passado repete população, comida, minério e reserva")

	# O autor: um número fixado prevalece e a gente se ajusta a ele; mudar o ponto de partida avisa; recalcular resolve.
	r.AddEstimate(country, fertile, _at(15) + 86400, 9000, 9000, "alta", "autor")
	_run(15, 16)
	var fixed: Dictionary = r.CityReport(fertile, _at(16))
	if r.DemographyHistory(fertile)[0].status != "fixado" or fixed.groups.map(func(g): return int(g.people)).reduce(func(x, y): return x + y, 0) != 9000:
		return fail("o valor do autor prevalece e os grupos somam ele: %s" % [fixed])
	r.AddEstimate(country, desert, _at(14), 20000, 20000, "alta", "censo revisto")
	var stale: Array = r.DemographyStale()
	if stale.size() != 1 or stale[0].place_id != desert:
		return fail("mudar o ponto de partida marca o resultado como desatualizado: %s" % [stale])
	if stale[0].month_start != _at(13):
		return fail("o aviso aponta o mês em que o número novo caiu")
	r.ResetWorld(_at(13))
	_run(13, 16)
	if r.DemographyStale().size() != 0 or r.DemographyHistory(desert)[0].before > 20100.0:
		return fail("recalcular parte do valor novo e fica em dia")
	ok("fixação e recalcular: %s" % stale[0].why)

	# Uma retirada do autor que deixa de caber não deixa o estoque negativo.
	r.Intervene(eco, copper, -_stock(eco, copper, 16), _at(16), "venda")
	r.ResetWorld(_at(13))
	r.DeleteProfile(int(Array(r.Profiles())[0].id))  # sem o perfil das minas, refazer não tira cobre
	_run(13, 16)
	if absf(_stock(eco, copper, 16)) > 1e-6:
		return fail("a retirada que não cabe tira só o que havia: %f" % _stock(eco, copper, 16))
	if Array(r.Profiles()).size() != 0:
		return fail("o perfil das minas apagado pelo autor não volta")
	ok("retirada antiga sem estoque: fica em zero, não negativo")

	# Uma cidade parada numa terra cheia acha o equilíbrio perto do que a terra sustenta, sem despencar.
	var full := _city(country, "Cheia", -10.0, -60.0, 150000, 16)
	_run(16, 16 + 240)
	var last: Dictionary = r.DemographyHistory(full)[0]
	if last.after < last.capacity * 0.8 or last.after > last.capacity * 1.15:
		return fail("em 20 anos a cidade fica perto do que a terra sustenta: %s" % [last])
	ok("equilíbrio: %d pessoas onde a terra sustenta %d" % [last.after, last.capacity])

	r.SetDemographyParam("inventado", 1)  # recusas: o erro do C# aparece no log
	r.SetDemographyParam("natalidade", -1)
	if r.DemographyParams().any(func(p): return p.key == "inventado") or r.DemographyParams()[0].value != 38.0:
		return fail("parâmetro desconhecido ou negativo é recusado")
	r.Close()
	if not _test_trade() or not _test_money():
		return
	_test_old_world()


## O comércio: a cidade do deserto compra da vizinha com terra livre; o que sai é o que chega; longe demais ou desligado, ninguém troca.
func _test_trade() -> bool:
	r = load("res://scripts/world/Registry.cs").new()
	r.Open(":memory:")
	var country: int = r.Create("pais", "Lumen")
	var seller := _city(country, "Celeiro", 11.0, 60.0, 20000)
	var buyer := _city(country, "Seca", 0.0, 60.0, 60000)
	var distant := _city(country, "Longe", 0.0, -120.0, 20000)
	_run(0, 6)
	var routes: Array = r.TradeRoutes(_at(6), 0, 0)
	if routes.size() != 1 or int(routes[0].from_id) != _eco(seller) or int(routes[0].to_id) != _eco(buyer) or r.TradeRoutes(_at(6), distant, 0).size() != 0:
		fail("a cidade com terra livre vende para a do deserto, e a distante fica de fora: %s" % [routes])
		return false
	var balance := {seller: 0.0, buyer: 0.0}  # o que cada uma ganhou nas trocas: estoque − (colhido − comido)
	for place in balance:
		balance[place] = _stock(_eco(place), FOOD, 6)
		for m in 6:
			var rep: Dictionary = r.CityReport(place, _at(m + 1))
			balance[place] -= rep.food_made - rep.food_eaten
			if place == seller and rep.food_eaten < rep.food_need - 1e-3:
				fail("quem vende não passa fome: %s" % [rep])
				return false
	if balance[buyer] <= 0.0 or absf(balance[buyer] + balance[seller]) > 1e-3:
		fail("o que sai de uma cidade é o que chega na outra: %s" % [balance])
		return false
	var before := var_to_str([routes, r.DemographyHistory(buyer), r.DemographyHistory(seller)])
	var fed: float = r.CityReport(buyer, _at(6)).food_eaten
	r.ResetWorld(_at(3))
	_run(3, 6)
	if var_to_str([r.TradeRoutes(_at(6), 0, 0), r.DemographyHistory(buyer), r.DemographyHistory(seller)]) != before:
		fail("refazer o passado repete as trocas")
		return false
	# A mina no deserto vive de comida comprada: paga com o cobre que tirou, e o cobre que sai é o que chega.
	r.ImportMinerals(JSON.stringify([{"tipo": "porfiro", "nome": "Pórfiro", "porte": "média", "tamanho": 1.0, "lat": 0.05, "lon": 60.05, "minerais": ["cobre"]}]))
	var copper := int(r.ResourceTypes("Cobre")[0].id)
	r.AddActivity(_eco(buyer), copper, 1000)
	r.ResetWorld(_at(5))
	_run(5, 6)
	var mined: float = r.OccurrenceReserve(int(r.Occurrences(copper)[0].id)).extracted
	var paid := _stock(_eco(seller), copper, 6)
	routes = r.TradeRoutes(_at(6), buyer, 0)
	if routes.size() != 1 or not "de Cobre" in routes[0].goods or paid <= 0.0 or absf(_stock(_eco(buyer), copper, 6) + paid - mined) > 1e-6:
		fail("a mina paga a comida com cobre: %s, tirou %f, pagou %f" % [routes, mined, paid])
		return false
	r.SetDemographyParam("comercio_km", 0)
	r.ResetWorld(_at(5))
	_run(5, 6)
	if r.TradeRoutes(_at(6), 0, 0).size() != 0 or r.CityReport(buyer, _at(6)).food_eaten >= fed:
		fail("sem comércio ninguém troca, e a cidade do deserto come menos")
		return false
	r.SetDemographyParam("comercio_km", 1500)
	r.Intervene(_eco(buyer), FOOD, 1e6, _at(5), "doação")
	r.ResetWorld(_at(5))
	_run(5, 6)
	if r.TradeRoutes(_at(6), 0, 0).size() != 0:
		fail("com o celeiro cheio, a cidade não compra")
		return false
	r.Close()
	ok("comércio: %d rações de %s para %s" % [routes[0].food, routes[0].from, routes[0].to])
	return true


## A moeda: a venda vira dinheiro na moeda de quem vende; imposto repartido; refazer usa a escolha de cada época; sem moeda, nada é gerado;
## excluir o país leva o dinheiro dele, e desfazer devolve.
func _test_money() -> bool:
	r = load("res://scripts/world/Registry.cs").new()
	r.Open(":memory:")
	var north: int = r.Create("pais", "Norte")
	var south: int = r.Create("pais", "Sul")
	var plain: int = r.Create("pais", "Planície")
	var sellers := {}
	for it in [[north, "Celeiro", 11.0, 60.0], [south, "Horta", -11.0, 60.0], [plain, "Campo", 0.0, 71.0]]:
		sellers[it[0]] = _city(it[0], it[1], it[2], it[3], 20000)
		r.AddPresence(it[0], sellers[it[0]], "presenca", "alta")
	var _buyer := _city(north, "Seca", 0.0, 60.0, 90000)
	r.SetMoneyPolicy(north, "moeda", 0, "Real", 20.0, 25.0, _at(0))
	r.SetMoneyPolicy(south, "sem", 0, "", 0.0, 0.0, _at(0))
	_run(0, 3)
	var sold := 0.0
	for x in r.TradeRoutes(_at(3), sellers[north], 0):
		sold += x.food
	var money: Dictionary = r.CountryMoney(north, _at(3))
	if sold <= 0.0 or money.uses != "Real" or absf(money.made - sold) > 1e-6 or absf(money.taxed - 0.2 * sold) > 1e-6 or money.purses.size() != 1:
		return _wrong("cada ração vendida vira uma moeda, e 20%% é imposto: vendeu %f, %s" % [sold, money])
	var p: Dictionary = money.purses[0]
	if absf(p.treasury / (p.treasury + p.cities) - 0.25) > 1e-9 or absf((p.treasury + p.cities) / (p.treasury + p.cities + p.merchants) - 0.2) > 1e-9:
		return _wrong("um quarto do imposto vai para o país: %s" % [p])
	var world: Dictionary = r.CountryMoney(plain, _at(3))
	if r.CountryMoney(south, _at(3)).purses.size() != 0 or world.uses != "Moeda" or world.made <= 0.0:
		return _wrong("um país sem moeda não gera nada, e quem não escolheu segue o mundo: %s" % [world])

	# Mudar o imposto vale dali para a frente, também ao refazer.
	r.SetMoneyPolicy(north, "moeda", 0, "real", 50.0, 25.0, _at(2) + 86400)
	r.ResetWorld(_at(0))
	_run(0, 3)
	if var_to_str(r.CountryMoney(north, _at(3)).purses) != var_to_str(money.purses) or r.Currencies().size() != 2:
		return _wrong("refazer o passado usa o imposto de cada época, e o mesmo nome é a mesma moeda: %s" % [r.CountryMoney(north, _at(3))])
	_run(3, 4)
	var after: Dictionary = r.CountryMoney(north, _at(4))
	if absf(after.taxed / after.made - 0.5) > 1e-9:
		return _wrong("o imposto novo vale do mês seguinte em diante: %s" % [after])

	r.AdjustTreasury(north, int(p.currency_id), -1e12, _at(4), "")  # recusa: o erro do C# aparece no log
	r.AdjustTreasury(north, int(p.currency_id), 1000.0, _at(4), "tesouro achado")
	if absf(r.CountryMoney(north, _at(4)).purses[0].treasury - after.purses[0].treasury - 1000.0) > 1e-6:
		return _wrong("o autor põe dinheiro no cofre, e tirar mais do que há é recusado")
	var full := var_to_str(r.CountryMoney(plain, _at(4)))
	r.BeginRecord()
	r.Delete(plain)
	var edit = r.EndRecord()
	if r.CountryMoney(plain, _at(4)).purses.size() != 0:
		return _wrong("excluir o país leva o dinheiro dele")
	edit.Undo()
	if var_to_str(r.CountryMoney(plain, _at(4))) != full:
		return _wrong("desfazer devolve o dinheiro do país")
	r.Close()
	ok("moeda: %d de Real num mês, com imposto e cofres" % money.made)
	return true


func _wrong(text: String) -> bool:
	fail(text)
	return false


## Um mundo da versão anterior: estoque e meses antigos ficam; recalcular não os toca.
func _test_old_world() -> void:
	var path := OS.get_temp_dir().path_join("evron_testes/demography_old.db")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	DirAccess.remove_absolute(path)
	r.OpenAtVersion(path, 33)
	r.Close()
	var db = load("res://scripts/data/WorldDb.cs").new()
	db.Open(path)
	for sql in ["insert into place(id, name, kind, lat, lon, radius_km) values (1, 'Velha', 'assentamento', 10, 20, 0)",
			"insert into settlement(id, name, lat, lon, workers, place_id, work_manual) values (1, 'Velha', 10, 20, 0, 1, 0)",
			"insert into resource_type(id, name, rgb) values (5, 'Trigo', 0)",
			"insert into production_run(id, month_start, month_end, engine) values (1, 0, 100, 'producao-3')",
			"insert into demography_run(id, month_start, month_end, model, seed) values (1, 0, 100, 'demografia-1', 1)",
			"insert into stock_movement(settlement_id, good_id, t, qty, reason, run_id) values (1, 5, 100, 40, 'producao', 1), (1, 5, 100, -15, 'consumo', 1)"]:
		db.Execute(sql)
	db.Close()
	r.Open(path)
	if _stock(1, 5, 1) != 25.0 or r.WorldFirstMonth() < start or r.ResetWorld(-1) != 0 or not r.MonthDone(100) or _stock(1, 5, 1) != 25.0:
		return fail("os meses do sistema antigo ficam como história")
	r.Intervene(1, 5, -30.0, start, "")  # recusa: só há 25
	r.Intervene(1, 5, -25.0, start, "")
	if _stock(1, 5, 1) != 0.0:
		return fail("o saldo guardado é a soma das movimentações")
	r.Close()
	ok("mundo antigo: estoque e meses preservados")


func _city(country: int, city_name: String, lat: float, lon: float, people: int, month := 0) -> int:
	var place: int = r.AddPlace(city_name, "assentamento", lat, lon, 0.0, "")
	r.AddEstimate(country, place, _at(month), people, people, "alta", "censo")
	return place


func _at(month: int) -> int:
	return Calendar.add_months(start, month)


func _run(from: int, to: int) -> void:
	for m in range(from, to):
		r.RunWorldMonth(_at(m), _at(m + 1), 7, terrain, {}, biomes, null)


func _eco(place: int) -> int:
	return int(Array(r.Settlements()).filter(func(s): return int(s.place_id) == place)[0].id)


func _stock(eco: int, good: int, month: int) -> float:
	for s in r.StockAt(eco, _at(month)):
		if int(s.good_id) == good:
			return s.qty
	return 0.0


func _state(places: Array) -> String:
	var all := []
	for p in places:
		all.append(r.DemographyHistory(p))
		all.append(r.StockAt(_eco(p), _at(15)))
	return var_to_str(all)


func _deposits() -> String:
	return JSON.stringify([{"tipo": "porfiro", "nome": "Pórfiro", "porte": "média", "tamanho": 1.0, "lat": 10.05, "lon": 19.95, "minerais": ["cobre", "uranio"]}])
