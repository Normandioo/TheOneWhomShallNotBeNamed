extends "res://tests/test_suite.gd"
## O mapa por data (aceite A06), com a cena: o relevo editado em duas datas; consultar cada data mostra o estado dela sem mudar o
## presente; em consulta o mapa não se edita nem se desfaz; gravar e reler devolve o presente. Avança o relógio: fica no fim da lista.

const Geo = preload("res://scripts/data/evron_geo.gd")
const TerrainBrush = preload("res://scripts/edit/terrain_brush.gd")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")
const DAY := 86400


func run() -> void:
	if main == null:
		return fail("esta suíte precisa da cena")
	_terrain()
	_territory()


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
