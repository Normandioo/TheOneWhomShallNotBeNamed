extends PanelContainer
## O quadro que acompanha o mouse (como no Azgaar): o que há no ponto do mapa sob o cursor. Lê os mesmos mapas das camadas
## e os territórios; a linha que faltar no mundo aberto simplesmente não aparece.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")
const MapLayers = preload("res://scripts/ui/map_layers.gd")
const LayerPanel = preload("res://scripts/ui/layer_panel.gd")  # só para o separador de milhares

const KOPPEN := {0x0000ff: "Af", 0x0077ff: "Am", 0x46a9ff: "Aw", 0xff0000: "BWh", 0xff9696: "BWk", 0xf5a300: "BSh", 0xffdb63: "BSk",
	0xffff00: "Csa", 0xc6c700: "Csb", 0x969600: "Csc", 0x96ff96: "Cwa", 0x63c764: "Cwb", 0x329633: "Cwc", 0xc6ff4e: "Cfa", 0x66ff33: "Cfb",
	0x33bf01: "Cfc", 0xff00ff: "Dsa", 0xc601c7: "Dsb", 0x963295: "Dsc", 0x966496: "Dsd", 0xaaafff: "Dwa", 0x5a78dc: "Dwb", 0x4c51b5: "Dwc",
	0x320087: "Dwd", 0x00ffff: "Dfa", 0x38c7ff: "Dfb", 0x007e7e: "Dfc", 0x00465f: "Dfd", 0xb2b2b2: "ET", 0x686868: "EF"}
const KOPPEN_GROUP := {"A": "tropical", "B": "árido", "C": "temperado", "D": "continental", "E": "polar"}
const PLACES := [["pais", "País"], ["provincia", "Província"], ["municipio", "Município"], ["cultura", "Cultura"], ["religiao", "Religião"], ["idioma", "Idioma"]]
const OFFSET := Vector2(18, 18)

var main  # a cena principal: terreno, territórios, temperatura e relógio
var _label := Label.new()
# shortcut: os mapas consultados ficam na memória (~25 MiB cada) enquanto o mundo está aberto.
const FILES := ["Average Rainfall.png", "Clima.png", "Bedrock.png", "Waterbodies.png", "Waterflow.png", "Oceano vetores.png"]
var _maps := {}
var _task := -1  # a leitura dos mapas, em segundo plano: ler na hora travava o primeiro passar do mouse


func _init() -> void:
	add_theme_stylebox_override("panel", UiKit.card_style())
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 13)
	add_child(_label)
	visible = false


func show_at(n: Vector3) -> void:
	visible = n != Vector3.ZERO
	if not visible:
		return
	if _task < 0:
		_task = WorkerThreadPool.add_task(_load)
	_label.text = "\n".join(_lines(n))
	reset_size()
	_follow()


func _process(_delta: float) -> void:
	if visible:
		if get_viewport().gui_get_hovered_control() != null:  # o mouse saiu do mapa para um painel
			visible = false
		else:
			_follow()


func _load() -> void:
	var read := {}
	for file in FILES:
		if FileAccess.file_exists(EvronMaps.directory() + file):
			read[file] = EvronMaps.load_layer(file)
	set_deferred("_maps", read)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


# Ao lado do cursor; vira para o outro lado junto das bordas da janela.
func _follow() -> void:
	var mouse: Vector2 = get_parent().get_local_mouse_position()
	var room: Vector2 = get_parent().size
	var at := mouse + OFFSET
	if at.x + size.x > room.x:
		at.x = mouse.x - OFFSET.x - size.x
	if at.y + size.y > room.y:
		at.y = mouse.y - OFFSET.y - size.y
	position = at


func _lines(n: Vector3) -> PackedStringArray:
	var ll := EvronGeo.lat_lon(n)
	var h: float = main.terrain.HeightAt(n)
	var out := PackedStringArray([
		("%.2f° %s · %.2f° %s" % [absf(ll.x), "N" if ll.x >= 0.0 else "S", absf(ll.y), "L" if ll.y >= 0.0 else "O"]).replace(".", ","),
		"Altitude: %s m (%s)" % [LayerPanel._thousands(roundi(h)), "terra" if h >= 0.0 else "mar"]])
	if main.seasonal != null:
		var t: Dictionary = main.seasonal.value_at(n, main.clock.shown())
		if t.has("value"):
			out.append(("Temperatura: %s%.0f °C" % ["≤ " if t.saturated else "", t.value]))
	var rain := _ramp("Average Rainfall.png", n)
	if rain >= 0.0:
		out.append("Chuva: ~%d mm por mês (média)" % roundi(lerpf(20.0, 318.0, rain)))
	if h >= 0.0:
		var code: String = KOPPEN.get(_color("Clima.png", n), "")
		if code != "":
			out.append("Clima: %s (%s)" % [KOPPEN_GROUP[code[0]], code])
		_land(n, out)
	else:
		_current(n, out)
	_places(n, out)
	return out


# A temperatura acima já é a da água; aqui, o quanto a corrente a puxa (o azul de "Oceano vetores.png", só nos planetas gerados).
func _current(n: Vector3, out: PackedStringArray) -> void:
	var rgb := _color("Oceano vetores.png", n)
	if rgb < 0 or (rgb & 255) == 0:
		return
	var heat := ((rgb & 255) - 128) / 14.0
	if absf(heat) >= 0.5:
		out.append("Corrente %s: %d °C %s do normal" % ["quente" if heat > 0.0 else "fria", maxi(roundi(absf(heat)), 1), "acima" if heat > 0.0 else "abaixo"])


func _land(n: Vector3, out: PackedStringArray) -> void:
	# O bioma é o pintável: vale o que o autor mudou.
	var biomes = main.territories.layer("bioma") if main.domains.usable else null
	var biome: int = biomes.OwnerAt(n) if biomes != null else 0
	if biome != 0:
		out.append("Bioma: " + main.territories.category_name("bioma", biome))
	if main.domains.usable:
		var rock: String = main.domains.registry.RockName(_color("Bedrock.png", n))
		if rock != "":
			out.append("Rocha: " + rock)
	var lake := _color("Waterbodies.png", n)
	if lake >= 0 and not ((lake >> 16) == (lake >> 8 & 255) and (lake >> 8 & 255) == (lake & 255)):
		out.append("Lago")
	elif _ramp("Waterflow.png", n) >= 0.7:  # o mesmo corte de "rio grande" das regras de recursos
		out.append("Rio grande")


func _places(n: Vector3, out: PackedStringArray) -> void:
	if not main.domains.usable:
		return
	for place in PLACES:
		var layer = main.territories.layer(place[0])
		var id: int = layer.OwnerAt(n) if layer != null else 0
		if id != 0:
			out.append("%s: %s" % [place[1], main.domains.registry.Name(id)])


## A cor (0xRRGGBB) do mapa em n, ou -1 se o mundo não o tem.
func _color(file: String, n: Vector3) -> int:
	var image: Image = _maps.get(file)  # nulo enquanto lê, ou se o mundo não o tem
	if image == null:
		return -1
	var at := EvronGeo.pixel(n, image.get_size())
	return image.get_pixel(at.x, at.y).to_rgba32() >> 8


## A posição 0..1 da cor na escala viridis das legendas, ou -1 (sem mapa, ou o cinza de "sem dado").
func _ramp(file: String, n: Vector3) -> float:
	var rgb := _color(file, n)
	if rgb < 0 or ((rgb >> 16) == (rgb >> 8 & 255) and (rgb >> 8 & 255) == (rgb & 255)):
		return -1.0
	var c := Vector3(rgb >> 16, rgb >> 8 & 255, rgb & 255) / 255.0
	var best := INF
	var at := 0.0
	for i in 8:
		var a: Color = MapLayers.VIRIDIS[i]
		var b: Color = MapLayers.VIRIDIS[i + 1]
		var from := Vector3(a.r, a.g, a.b)
		var step := Vector3(b.r, b.g, b.b) - from
		var t := clampf((c - from).dot(step) / step.length_squared(), 0.0, 1.0)
		var miss := c.distance_squared_to(from + step * t)
		if miss < best:
			best = miss
			at = (i + t) / 8.0
	return at
