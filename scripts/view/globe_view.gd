extends Node
## A vista 3D: o globo de Evron numa SubViewport, a câmera e a conversão de tela para ponto da superfície.
## Avisa por sinais o ponto sob o mouse (`surface_hovered`) e o ponto clicado (`surface_clicked`), como direções
## no referencial do planeta (lat/lon de EvronGeo). Fora do globo, a direção é Vector3.ZERO.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const GlobeCamera = preload("res://scripts/view/globe_camera.gd")
const TileLayer = preload("res://scripts/view/tile_layer.gd")
const PlaceLayer = preload("res://scripts/view/place_layer.gd")

signal surface_hovered(direction: Vector3)
signal surface_clicked(direction: Vector3)

const UNIT_KM := 1000.0  # 1 unidade da cena = 1000 km
const RADIUS := EvronGeo.RADIUS_KM / UNIT_KM
# Com blocos na tela, o globo de baixo desce ~10 km: as cordas dos blocos grandes afundam e ele apareceria por cima.
# Ele continua lá para tapar qualquer fresta entre blocos de níveis diferentes (com a mesma imagem em 4K).
const UNDER_TILES_SCALE := 0.9988

const EvronMaps = preload("res://scripts/data/evron_maps.gd")

var camera: GlobeCamera
var tiles: TileLayer
const ReliefChunks = preload("res://scripts/view/ReliefChunks.cs")
var _chunks: ReliefChunks  # o terreno e o mar do relevo 3D, feitos na primeira vez
var _heights: Image        # a altitude atual (set_heights)
var height_at := Callable()  # altitude em metros numa direção (Terrain.HeightAt)
var _exaggeration := 0.0
const PEAK_M := 10000.0  # shortcut: teto fixo para a câmera e o mouse; usar o pico real se um mundo passar disso
var _pivot_mark: Control  # o ponto em volta do qual a vista gira, enquanto gira
var places: PlaceLayer  # as presenças dos cadastros (discos e rótulos) sobre o globo
var resources: PlaceLayer  # as ocorrências de recursos, numa camada própria
var settlements: PlaceLayer  # os povoados da produção
var ruler: PlaceLayer  # a linha da régua
var pin: PlaceLayer    # o ponto onde uma cidade ou um lugar vai ser criado
var _globe: MeshInstance3D
var flat := false  # mapa plano (set_flat)
var _material: ShaderMaterial
const FlowLines = preload("res://scripts/view/FlowLines.cs")
const FLOW_LINES := 5000
const SATELLITE_MODE := 2  # GlobeMaterial.MODES["natural"]
var _air: MeshInstance3D  # a atmosfera, só no satélite
var _flow: MeshInstance3D      # linhas do vento ou das correntes
var _flow_vectors: Image
var _flow_center := Vector3.ZERO
var _flow_cap := 0.0
var _flow_stale := false
var _flow_built := 0  # ms da última malha: com o relógio correndo os meses passam rápido


## Chamar antes de add_child.
func setup(material: ShaderMaterial) -> void:
	_material = material


func _ready() -> void:
	var container := SubViewportContainer.new()
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(container)
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	container.add_child(viewport)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.03, 0.035, 0.05)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR  # o lado de trás não fica preto
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.35
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	viewport.add_child(world_env)

	_globe = MeshInstance3D.new()
	_globe.mesh = _latlon_sphere(256, 128)
	_globe.material_override = _material
	viewport.add_child(_globe)
	_air = MeshInstance3D.new()
	_air.mesh = _latlon_sphere(128, 64)
	_air.scale = Vector3.ONE * 1.06
	_air.material_override = ShaderMaterial.new()
	_air.material_override.shader = preload("res://shaders/atmosphere.gdshader")
	_air.material_override.set_shader_parameter("radius", RADIUS)
	viewport.add_child(_air)
	_flow = MeshInstance3D.new()
	_flow.material_override = ShaderMaterial.new()
	_flow.material_override.shader = preload("res://shaders/flow_lines.gdshader")
	_flow.material_override.set_shader_parameter("radius", RADIUS)
	viewport.add_child(_flow)
	tiles = TileLayer.new()
	viewport.add_child(tiles)
	places = PlaceLayer.new()
	places.radius = RADIUS
	viewport.add_child(places)
	resources = PlaceLayer.new()
	resources.radius = RADIUS
	viewport.add_child(resources)
	settlements = PlaceLayer.new()
	settlements.radius = RADIUS
	viewport.add_child(settlements)
	ruler = PlaceLayer.new()
	ruler.radius = RADIUS
	viewport.add_child(ruler)
	pin = PlaceLayer.new()
	pin.radius = RADIUS
	viewport.add_child(pin)

	_pivot_mark = Control.new()
	_pivot_mark.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pivot_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pivot_mark.draw.connect(_draw_pivot)
	add_child(_pivot_mark)
	camera = GlobeCamera.new()
	camera.radius = RADIUS
	viewport.add_child(camera)
	camera.clicked.connect(func(pos: Vector2) -> void: surface_clicked.emit(pick(pos)))
	camera.look_at_dir(EvronGeo.dir(20.0, 0.0), 3.0)


func update(delta: float) -> void:
	camera.advance(delta)
	_pivot_mark.visible = camera.orbiting
	_pivot_mark.queue_redraw()
	_air.visible = not flat and _material.get_shader_parameter("mode") == SATELLITE_MODE
	var raised := _chunks != null and camera.relief and not flat
	_globe.visible = not raised
	if _chunks != null:
		_chunks.visible = raised
		if raised:
			_chunks.Update(camera.cam, _exaggeration)
	if not flat:
		tiles.update(camera.cam)
	if _flow_vectors != null:
		_update_flow()


## Um anel deitado no chão, no centro da tela.
func _draw_pivot() -> void:
	for ring in [[Color(0, 0, 0, 0.55), 5.0], [Color(1, 1, 1, 0.95), 2.0]]:
		_pivot_mark.draw_set_transform(_pivot_mark.size / 2.0, 0.0, Vector2(1.0, maxf(cos(camera.lean()), 0.25)))
		_pivot_mark.draw_arc(Vector2.ZERO, 16.0, 0.0, TAU, 40, ring[0], ring[1], true)
		_pivot_mark.draw_circle(Vector2.ZERO, ring[1], ring[0])


## null = sem linhas.
func set_flow(vectors: Image) -> void:
	if vectors == _flow_vectors:
		return
	if _flow_vectors == null or vectors == null:
		_flow_cap = 0.0  # refaz no próximo quadro
	_flow_stale = true
	_flow_vectors = vectors
	_flow.visible = vectors != null


## As linhas cobrem só a parte à vista, para terem o mesmo tamanho na tela em qualquer zoom: refeitas quando a vista anda ou muda de zoom.
func _update_flow() -> void:
	var center := EvronGeo.dir(rad_to_deg(camera.pitch), rad_to_deg(camera.yaw)) if flat else camera.cam.global_position.normalized()
	var height := maxf(camera.dist - RADIUS, 0.002 * RADIUS)
	var cap := height * tan(deg_to_rad(camera.cam.fov) / 2.0) * 2.0 / RADIUS
	if not flat:
		cap = minf(cap, acos(clampf(RADIUS / camera.dist, -1.0, 1.0)))  # além do horizonte não se vê
	cap = clampf(cap, 0.002, PI)
	var due := _flow_stale and Time.get_ticks_msec() - _flow_built > 250
	if not due and _flow_cap > 0.0 and center.angle_to(_flow_center) < _flow_cap * 0.3 and cap < _flow_cap * 1.3 and cap > _flow_cap / 1.3:
		return
	_flow_stale = false
	_flow_built = Time.get_ticks_msec()
	_flow_center = center
	_flow_cap = cap
	_flow.material_override.set_shader_parameter("flat_map", 1.0 if flat else 0.0)
	_flow.mesh = FlowLines.Build(_flow_vectors.get_data(), _flow_vectors.get_width(), _flow_vectors.get_height(), center, cap, FLOW_LINES)


## A esfera como grade de lat/lon (costura em 180°, UV equiretangular): o shader a desdobra no mapa plano sem triângulo atravessando o mapa.
static func _latlon_sphere(cols: int, rows: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in rows + 1:
		for i in cols + 1:
			var uv := Vector2(float(i) / cols, float(j) / rows)
			var n := EvronGeo.dir(90.0 - uv.y * 180.0, uv.x * 360.0 - 180.0)
			verts.append(n * RADIUS)
			normals.append(n)
			uvs.append(uv)
	for j in rows:
		for i in cols:
			var a := j * (cols + 1) + i
			idx.append_array([a, a + 1, a + cols + 1, a + 1, a + cols + 2, a + cols + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-PI, -PI, -PI) * RADIUS, Vector3(TAU, TAU, TAU) * RADIUS)  # cobre também o plano desdobrado
	return mesh


## Globo ou mapa plano (equiretangular). As mesmas camadas, entidades e coordenadas: só a geometria e a câmera mudam. Os blocos de
## alta resolução ficam só no globo (shortcut: o plano usa o mapa de 4K; levar a pirâmide ao plano se fizer falta de perto).
func set_flat(on: bool) -> void:
	if on == flat:
		return
	flat = on
	_flow_cap = 0.0
	_material.set_shader_parameter("flat_map", 1.0 if on else 0.0)
	tiles.visible = not on and not camera.relief
	PlaceLayer.flat = on
	for layer in [places, resources, settlements, pin]:
		layer.redraw()
	camera.flat = on
	camera.snap()


## O ponto da cena de uma direção do planeta, a `height` raios do centro (no plano, `height` vira uma pequena folga acima dele).
static func world_of(n: Vector3, height := 1.0) -> Vector3:
	return PlaceLayer.at(n, RADIUS, height)


## Mostra a pirâmide de blocos `tile_set` por cima do globo ("" = nenhuma).
func set_tiles(tile_set: String, height_tex: Texture2D, river_tex: Texture2D) -> void:
	if tile_set == tiles.name_id:
		return
	var on := tile_set != "" and tiles.open(tile_set, RADIUS, height_tex, river_tex)
	if not on:
		tiles.close()
	_globe.scale = Vector3.ONE * (UNDER_TILES_SCALE if on and not flat else 1.0)


## Quantas vezes o raio o chão fica na direção n, com o relevo 3D (1 = esfera lisa).
func _lift(n: Vector3) -> float:
	# Entre os quatro pontos vizinhos, como o desenho: HeightAt sozinho dá degraus, e o mouse cairia na parede deles.
	var ll := EvronGeo.lat_lon(n.normalized())
	var at := Vector2((ll.y + 180.0) / 360.0 * EvronMaps.HEIGHT_SIZE.x, (90.0 - ll.x) / 180.0 * EvronMaps.HEIGHT_SIZE.y) - Vector2(0.5, 0.5)
	var base := at.floor()
	var f := at - base
	var h: Array[float] = []
	for corner in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
		var p: Vector2 = base + corner + Vector2(0.5, 0.5)
		var bed: float = _chunks.BedAt(int(base.x + corner.x), int(base.y + corner.y)) if _chunks != null else 0.0
		h.append(bed + height_at.call(EvronGeo.dir(90.0 - p.y / EvronMaps.HEIGHT_SIZE.y * 180.0, p.x / EvronMaps.HEIGHT_SIZE.x * 360.0 - 180.0)))
	var metres := lerpf(lerpf(h[0], h[1], f.x), lerpf(h[2], h[3], f.x), f.y)
	return 1.0 + maxf(metres, 0.0) * _exaggeration / (UNIT_KM * RADIUS * 1000.0)


## Relevo 3D: a terra sobe `exaggeration` vezes a altura real (0 = desliga). Os blocos de alta resolução ficam de fora
## (são uma esfera lisa). Marcadores e o ponto sob o mouse sobem junto.
func set_relief(exaggeration: float) -> void:
	var on := exaggeration > 0.0
	_material.set_shader_parameter("relief_3d", exaggeration)
	_flow.material_override.set_shader_parameter("relief_3d", exaggeration)
	_flow.material_override.set_shader_parameter("height_map", _material.get_shader_parameter("height_map"))
	_exaggeration = exaggeration
	PlaceLayer.lift = _lift if on else Callable()
	for layer in [places, resources, settlements, pin]:
		layer.redraw()
	camera.ceiling = RADIUS * PEAK_M * exaggeration / (UNIT_KM * RADIUS * 1000.0)
	if on and _chunks == null:
		_build_relief()
	camera.ground = _lift
	if on != camera.relief:
		camera.tilt_to = 0.7 if on else 0.0  # de cima o relevo quase não aparece
	camera.relief = on
	tiles.visible = not on and not flat
	_globe.scale = Vector3.ONE * (UNDER_TILES_SCALE if tiles.name_id != "" and tiles.visible else 1.0)


## As linhas dos triângulos do relevo 3D, na cor do detalhe de cada pedaço (globe.gdshader).
func set_mesh_lines(on: bool) -> void:
	_material.set_shader_parameter("show_mesh", on)


## A altitude mudou (pincel, outra data, ao abrir).
func set_heights(heights: Image) -> void:
	_heights = heights
	if _chunks != null:
		_chunks.SetHeights(heights)


func _build_relief() -> void:
	_chunks = ReliefChunks.new()
	_globe.add_sibling(_chunks)
	var rivers := PackedByteArray()
	var water: Image
	var folder := EvronMaps.directory()
	if EvronMaps.world != "" and FileAccess.file_exists(folder + "rivers_indexed.rgbaf") and FileAccess.file_exists(folder + "Waterbodies.png"):
		rivers = FileAccess.get_file_as_bytes(folder + "rivers_indexed.rgbaf")
		water = EvronMaps.load_layer("Waterbodies.png")
		if water != null:
			water.convert(Image.FORMAT_RGB8)
	_chunks.Setup(_material, RADIUS, rivers, water)
	_chunks.SetHeights(_heights)


## Leva a câmera para olhar a direção n do globo, a `zoom` raios do centro (3 = o planeta inteiro; perto do chão, ~1,05).
func focus(n: Vector3, zoom: float) -> void:
	camera.look_at_dir(n, zoom)


func handle_input(e: InputEvent) -> void:
	camera.handle_input(e)
	if e is InputEventMouseMotion:
		surface_hovered.emit(pick((e as InputEventMouseMotion).position))


## Altitude da câmera acima da superfície, em km.
func camera_altitude_km() -> float:
	return (camera.dist - RADIUS) * UNIT_KM


## O ponto do globo sob a posição da tela (direção no referencial do planeta), ou Vector3.ZERO fora dele.
func pick(screen_pos: Vector2) -> Vector3:
	var cam := camera.cam
	var origin := cam.project_ray_origin(screen_pos)
	var dir := cam.project_ray_normal(screen_pos)
	if flat:  # o plano z = 0: x = lon · raio, y = lat · raio
		if absf(dir.z) < 1e-9:
			return Vector3.ZERO
		var hit := origin + dir * (-origin.z / dir.z)
		var lon := hit.x / RADIUS
		var lat := hit.y / RADIUS
		if absf(lon) > PI or absf(lat) > PI / 2.0:
			return Vector3.ZERO
		return EvronGeo.dir(rad_to_deg(lat), rad_to_deg(lon))
	var b := origin.dot(dir)
	var outer := RADIUS + (camera.ceiling if camera.relief else 0.0)
	var disc := b * b - (origin.length_squared() - outer * outer)
	if disc < 0.0 or -b + sqrt(disc) <= 0.0:
		return Vector3.ZERO
	if not camera.relief:
		return (origin + dir * (-b - sqrt(disc))).normalized()
	# Com relevo, o raio desce em passos da casca de fora até entrar no chão, e a última volta é refinada pela metade.
	var from := maxf(-b - sqrt(disc), 0.0)
	var step := (-b + sqrt(disc) - from) / 400.0
	for i in 400:
		var t := from + step * (i + 1)
		var p := origin + dir * t
		if p.length() <= RADIUS * _lift(p):
			var lo := t - step
			for k in 12:
				var mid := (lo + t) / 2.0
				var q := origin + dir * mid
				if q.length() <= RADIUS * _lift(q):
					t = mid
				else:
					lo = mid
			return (origin + dir * t).normalized()
	return Vector3.ZERO
