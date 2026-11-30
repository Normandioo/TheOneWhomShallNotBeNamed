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
