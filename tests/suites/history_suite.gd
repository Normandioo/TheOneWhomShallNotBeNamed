extends "res://tests/test_suite.gd"
## O mapa por data (aceite A06), com a cena: o relevo editado em duas datas; consultar cada data mostra o estado dela sem mudar o
## presente; em consulta o mapa não se edita nem se desfaz; gravar e reler devolve o presente. Avança o relógio: fica no fim da lista.

const Geo = preload("res://scripts/data/evron_geo.gd")
const TerrainBrush = preload("res://scripts/edit/terrain_brush.gd")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")
const DAY := 86400
const Calendar = preload("res://scripts/world/calendar.gd")


func run() -> void:
	if main == null:
		return fail("esta suíte precisa da cena")
	_terrain()
	_territory()
	_acceptance()
	_reopen()
	await _demography_on_clock()


## Um ponto de terra alta, longe da costa.
func _highland() -> Vector3:
	for lat in range(-50, 51, 5):
		for lon in range(-175, 176, 5):
			var n := Geo.dir(lat, lon)
			if main.terrain.HeightAt(n) > 300.0:
				return n
	return Vector3.ZERO


func _terrain() -> void:
	var t = main.terrain
	var brush = main.brush
	var clock = main.clock
	var p := _highland()
	if p == Vector3.ZERO:
		return fail("não achei terra alta")
	var h0: float = t.HeightAt(p)
	var t1: int = clock.now
	brush.op = TerrainBrush.Op.SEA
	brush.radius_km = 50.0
	brush.begin(p)
	brush.end()
	if not clock.advance_by(DAY):
		return fail("avançar um dia")
	var t2: int = clock.now
	brush.op = TerrainBrush.Op.LAND
	brush.begin(p)
	brush.end()
	if t.HeightAt(p) != 5.0:
		return fail("a segunda pincelada deveria deixar terra baixa: %.1f" % t.HeightAt(p))
	var dates: PackedInt64Array = main.domains.registry.TerrainDates()
	if not (t1 in dates):
		return fail("a pincelada de antes do avanço deveria ficar gravada na data em que foi feita")

	clock.enter_view(t1 - 1)
	if t.HeightAt(p) != h0:
		return fail("antes da primeira edição vale o relevo original: %.1f, não %.1f" % [t.HeightAt(p), h0])
	clock.enter_view(t1)
	if t.HeightAt(p) != -50.0:
		return fail("na data da primeira edição vale o mar raso: %.1f" % t.HeightAt(p))
	main.undo()
	if t.HeightAt(p) != -50.0 or not main.refuse_map_edit():
		return fail("em consulta o desfazer é recusado")
	clock.enter_view(t2 + DAY)
	if t.HeightAt(p) != 5.0:
		return fail("depois da segunda edição vale a terra baixa: %.1f" % t.HeightAt(p))
	clock.exit_view()
	if t.HeightAt(p) != 5.0 or clock.now != t2:
		return fail("voltar ao presente devolve o relevo e a data do presente")
	ok("relevo por data: original antes, cada edição na sua data, consulta não edita nem desfaz, o presente volta")

	if not main.save_terrain():
		return fail("gravar o relevo")
	var again = load("res://scripts/world/Terrain.cs").new()
	again.Setup(EvronMaps.load_height())
	if not main.domains.registry.LoadTerrain(again) or again.HeightAt(p) != 5.0:
		return fail("reler o banco devolve o presente")
	if not main.domains.registry.ShowTerrainAt(again, t1) or again.HeightAt(p) != -50.0:
		return fail("reler e consultar a primeira data devolve o estado dela")
	main.undo()
	main.undo()
	if t.HeightAt(p) != h0:
		return fail("desfazer as duas pinceladas no presente devolve o original")
	ok("relevo por data: grava e relê o presente e as datas")


func _territory() -> void:
	var terr = main.territories
	var reg = main.domains.registry
	var clock = main.clock
	var t = main.terrain
	var a: int = reg.Create("pais", "Arvel")
	var b: int = reg.Create("pais", "Brisa")
	var spot := Geo.dir(-20, 130)
	var lake := Vector3.ZERO
	for lat in range(20, 60, 2):  # terra firme, sem lago do Gleba
		var n := Geo.dir(lat, 25.0)
		if t.HeightAt(n) > 200.0 and not t.IsLake(t.PixelOf(n)):
			lake = n
			break
	if lake == Vector3.ZERO:
		return fail("não achei terra firme para o lago")
	var countries = terr.layer("pais")
	var before: int = countries.OwnerAt(spot)
	var t1: int = clock.now
	countries.Begin()
	countries.Dab(spot, 300, a, false, -1)
	countries.End()
	if not terr.save():
		return fail("gravar o território")
	if not clock.advance_by(DAY):
		return fail("avançar um dia")
	var t2: int = clock.now
	countries.Begin()
	countries.Dab(spot, 300, b, false, -1)
	countries.End()
	terr.start_data("lago", 1)
	terr.territory_radius = 30.0
	terr.territory_begin(lake)
	terr.territory_end()
	terr.stop_painting()
	if not terr.save() or not t.IsLake(t.PixelOf(lake)):
		return fail("gravar o território e o lago da segunda data")
	var dates: PackedInt64Array = reg.TerritoryDates("pais")
	if not (t1 in dates and t2 in dates):
		return fail("o território grava uma versão em cada data: %s" % [dates])

	clock.enter_view(t1 - 1)
	if countries.OwnerAt(spot) != before:
		return fail("antes da primeira pintura o ponto é de quem era: %d" % countries.OwnerAt(spot))
	clock.enter_view(t1)
	if countries.OwnerAt(spot) != a or t.IsLake(t.PixelOf(lake)):
		return fail("na primeira data o ponto é de Arvel e o lago ainda não existe")
	if not terr.save() or reg.TerritoryDates("pais").size() != dates.size():
		return fail("em consulta gravar não grava nada")
	clock.enter_view(t2)
	if countries.OwnerAt(spot) != b or not t.IsLake(t.PixelOf(lake)):
		return fail("na segunda data o ponto é de Brisa e o lago existe")
	clock.exit_view()
	if countries.OwnerAt(spot) != b or not t.IsLake(t.PixelOf(lake)):
		return fail("voltar ao presente devolve o território e o lago")
	var again = load("res://scripts/world/Territory.cs").new()
	again.Setup(t)
	if not reg.LoadTerritoryLevelAt("pais", again, t1) or again.OwnerAt(spot) != a:
		return fail("reler a primeira data do banco")
	ok("território por data: países e lagos mudam em cada data, a consulta não grava, o presente volta")


## A06 inteiro: relevo, governo e população mudados em datas distintas; cada data mostra o seu estado e o presente não muda.
func _acceptance() -> void:
	var clock = main.clock
	var reg = main.domains.registry
	var t = main.terrain
	var brush = main.brush
	var c: int = reg.Create("pais", "Corvia")
	var p := _highland()
	var ta: int = clock.now
	reg.SetField(c, "pais.governo", "known", "Monarquia")
	reg.SetTotal(c, ta, 1000)
	brush.op = TerrainBrush.Op.SEA
	brush.begin(p)
	brush.end()
	clock.advance_by(DAY)
	var tb: int = clock.now
	reg.SetField(c, "pais.governo", "known", "República")
	reg.SetTotal(c, tb, 1500)
	clock.advance_by(DAY)
	brush.op = TerrainBrush.Op.LAND
	brush.begin(p)
	brush.end()
	var expect := {ta: ["Monarquia", 1000.0, -50.0], tb: ["República", 1500.0, -50.0]}
	for when in expect:
		clock.enter_view(when)
		var got := [reg.GetField(c, "pais.governo").value, reg.PopulationOf(c, when).total, t.HeightAt(p)]
		if got != expect[when]:
			return fail("na data %d deveria ser %s, é %s" % [when, expect[when], got])
	clock.exit_view()
	var now := [reg.GetField(c, "pais.governo").value, reg.PopulationOf(c, clock.now).total, t.HeightAt(p)]
	if now != ["República", 1500.0, 5.0]:
		return fail("o presente não muda com as consultas: %s" % [now])
	main.undo()
	ok("A06: governo, população e relevo em datas distintas; cada consulta mostra o seu estado e o presente fica intacto")


## Fechar e reabrir o banco: os campos e o relevo de cada data voltam.
func _reopen() -> void:
	var path := out_dir.path_join("history_suite_%d.db" % Time.get_ticks_usec())
	var reg = load("res://scripts/world/Registry.cs").new()
	reg.Open(path)
	var c: int = reg.Create("pais", "Dorna")
	var terrain = load("res://scripts/world/Terrain.cs").new()
	terrain.Setup(Image.create(258, 129, false, Image.FORMAT_RF))
	reg.FieldTime = 10
	reg.SetField(c, "pais.governo", "known", "Conselho")
	terrain.SetH(500, 100.0)
	reg.SaveTerrain(terrain, 10)
	reg.FieldTime = 20
	reg.SetField(c, "pais.governo", "known", "")
	terrain.SetH(500, 200.0)
	reg.SaveTerrain(terrain, 20)
	reg.Close()
	var again = load("res://scripts/world/Registry.cs").new()
	again.Open(path)
	var back = load("res://scripts/world/Terrain.cs").new()
	back.Setup(Image.create(258, 129, false, Image.FORMAT_RF))
	again.FieldTime = 15
	if again.GetField(c, "pais.governo").value != "Conselho" or not again.LoadTerrain(back) or back.GetH(500) != 200.0:
		return fail("reabrir: o campo de 15 é Conselho e o relevo do presente é 200 m")
	again.FieldTime = 25
	if again.GetField(c, "pais.governo").state != "unfilled":
		return fail("reabrir: o campo apagado em 20 está vazio depois")
	if not again.ShowTerrainAt(back, 15) or back.GetH(500) != 100.0 or not again.ShowTerrainAt(back, 5) or back.GetH(500) != 0.0:
		return fail("reabrir: o relevo de 15 é 100 m e o de antes de tudo é o original")
	again.Close()
	ok("A06: fechar e reabrir devolve os campos e o relevo de cada data")


## A demografia é módulo do relógio: virar o mês calcula as cidades; recalcular repete os mesmos números.
func _demography_on_clock() -> void:
	var clock = main.clock
	var reg = main.domains.registry
	var c: int = reg.Create("pais", "Elmar")
	var city: int = reg.AddPlace("Porto Elmar", "assentamento", 5.0, 30.0, 3.0, "")
	var d := Calendar.from_seconds(clock.now)
	var month := Calendar.to_seconds(d.year, d.month, 1)
	reg.AddEstimate(c, city, month, 5000, 5000, "alta", "autor")
	var next := Calendar.add_months(month, 1)
	if not clock.advance_to(next):
		return fail("avançar até a virada do mês")
	var hist: Array = reg.DemographyHistory(city)
	if hist.size() != 1 or hist[0].month_end != next or hist[0].before != 5000.0:
		return fail("virar o mês calcula a cidade: %s" % [hist])
	var after: float = hist[0].after
	if main.demography.recompute(month) != 1 or reg.DemographyHistory(city)[0].after != after:
		return fail("recalcular o mês dá o mesmo número com a mesma semente")
	ok("demografia no relógio: o mês de Porto Elmar deu %d → %d; recalcular repete" % [5000, after])
	await _demography_screen(city)


## A tela: a Economia → Demografia mostra a cidade com o último mês e o porquê; mudar um parâmetro grava e o desfazer volta.
func _demography_screen(city: int) -> void:
	var panel = main.production.panel
	panel.visible = true
	panel.demography_requested.emit()
	if panel.current_screen() != "demografia" or not panel.demography_rows().any(func(r): return r.get_child(0).text.begins_with("Porto Elmar")):
		return fail("a tela da demografia lista a cidade com população")
	var reg = main.domains.registry
	panel.demography_param_set.emit("natalidade", 45.0)
	if reg.DemographyParams()[0].value != 45.0:
		return fail("mudar a natalidade na tela grava")
	main.undo()
	if reg.DemographyParams()[0].value != 38.0 or panel._param_inputs["natalidade"].value != 38.0:
		return fail("desfazer volta a natalidade e a tela acompanha")
	reg.AddEstimate(reg.Create("pais", "Fenda"), city, reg.DemographyHistory(city)[0].month_start, 6000, 6000, "alta", "revisão")
	main.production.refresh()
	if not panel.demography_stale.visible or not panel.demography_recompute.visible:
		return fail("o ponto de partida mudou: a tela avisa e oferece recalcular")
	await frames(5)
	await save("demografia")
	panel.demography_recompute.pressed.emit()
	if panel.demography_stale.visible or reg.DemographyHistory(city)[0].before != 6000.0:
		return fail("recalcular pela tela parte do valor novo e tira o aviso")
	panel.show_screen("lista")
	panel.visible = false
	ok("tela da demografia: cidades, porquê, parâmetro com desfazer, aviso de desatualizado e recalcular")
