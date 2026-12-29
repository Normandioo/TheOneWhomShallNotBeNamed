extends PanelContainer
## A janela Mapas: o nome do modo atual e o botão das sobreposições; MUNDO (política, subdivisões, religião,
## cultura, etnia, raça, idioma e biomas, que são camadas pintadas sobre o mapa político) e PLANETA (um botão por grupo de camadas:
## satélite, relevo, clima, ecologia…). Cada botão traz o nome por extenso; os de grupo abrem as variantes; o atual fica marcado.
## Só mostra e pede: avisa por sinal (o Main escolhe a camada e o nível).

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")
const MapLayers = preload("res://scripts/ui/map_layers.gd")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")

signal layer_selected(index: int)
signal level_selected(level: String)  # "pais", "religiao"...: o mapa político nesse nível
signal overlays_toggled(open: bool)
signal tutorial_requested  # o botão "?" da barra da janela

const COLUMNS := 5
# Nível territorial (mundo): [nível, ícone, dica, nome]
const WORLD := [["pais", "politics", "Política: países", "Países"], ["subdivisoes", "organization", "Política: subdivisões do país aberto (cada uma na sua cor, os outros países em cinza)", "Subdivisões"], ["religiao", "religion", "Religião", "Religiões"], ["cultura", "culture", "Cultura", "Culturas"],
	["etnia", "ethnicity", "Etnia", "Etnias"], ["raca", "race", "Raça", "Raças"], ["idioma", "language", "Idioma", "Idiomas"],
	["bioma", "ecology", "Biomas (a camada editável: todos os biomas; pinte pela barra Esculpir relevo)", "Biomas"],
	["relacoes", "diplomacy", "Relações: cada país na cor da relação dele com o país selecionado (aliado, inimigo, vassalo…)", "Relações"],
	["recursos", "resources", "Recursos: todos juntos, cada um na sua cor (a legenda liga e desliga; o clique abre o recurso)", "Recursos"]]
const LEVEL_NAME := {"pais": "político", "subdivisoes": "subdivisões", "religiao": "religiões", "cultura": "culturas", "etnia": "etnias", "raca": "raças", "idioma": "idiomas", "bioma": "biomas", "relacoes": "relações", "recursos": "recursos"}
# Grupo de camadas (planeta): [grupo em MapLayers, ícone]
const PLANET := [["Relevo", "relief"], ["Clima", "climate"], ["Ecologia", "ecology"], ["Solos", "soils"], ["Hidrologia", "hydrology"],
	["Geologia", "geology"], ["Organização", "organization"]]
const SATELLITE_GROUP := "Visão geral"

var _level_buttons := {}  # nível -> Button
var _group_buttons := {}  # grupo -> MenuButton
var _items := {}          # grupo -> {id do item no popup: índice em MapLayers.LAYERS}
var _overlays: Button
var _layer := 0
var _level := "pais"
var _subs := false
var _title: Label


func _init() -> void:
	add_theme_stylebox_override("panel", UiKit.bar_style(8, 6))
	visible = false  # abre pelo menu
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	_title = Label.new()
	UiKit.style_heading(_title)
	_title.add_theme_font_size_override("font_size", 14)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	head.add_child(_title)
	_overlays = Button.new()
	_overlays.text = "Sobreposições"
	_overlays.icon = UiIcons.get_icon("overlays", 14)
	UiKit.tint_icon(_overlays, "overlays")
	_overlays.add_theme_font_size_override("font_size", 14)
	_overlays.tooltip_text = "Sobreposições: nomes, rios, áreas e presenças desenhados por cima do mapa"
	_overlays.toggle_mode = true
	_overlays.toggled.connect(func(open: bool) -> void: overlays_toggled.emit(open))
	head.add_child(_overlays)
	_caption(box, "Países e povos")
	var world := _grid(box)
	for spec in WORLD:
		var b := Button.new()
		_style(b, spec[1], spec[3])
		b.tooltip_text = spec[2]
		b.pressed.connect(func() -> void: level_selected.emit(spec[0]))
		world.add_child(b)
		_level_buttons[spec[0]] = b
	_caption(box, "Planeta (cada um abre uma lista)")
	var planet := _grid(box)
	_group(planet, SATELLITE_GROUP, "satellite", "Satélite")
	for spec in PLANET:
		_group(planet, spec[0], spec[1], spec[0])


func _caption(box: Container, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", UiKit.MUTED)
	box.add_child(label)


func _grid(box: Container) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = COLUMNS
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	box.add_child(grid)
	return grid


## O desenho e o nome lado a lado: o mapa se escolhe lendo, sem passar o mouse.
func _style(b: Button, icon_name: String, label: String) -> void:
	b.text = label
	b.icon = UiIcons.get_icon(icon_name, 16)
	UiKit.tint_icon(b, icon_name)
	b.flat = false
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_constant_override("h_separation", 4)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL


## Um botão de grupo de camadas: o clique abre a lista das variantes.
func _group(box: Container, group: String, icon_name: String, label: String) -> void:
	var b := MenuButton.new()
	_style(b, icon_name, label)
	b.tooltip_text = "%s: escolher a variante" % label
	b.get_popup().id_pressed.connect(_on_item.bind(group))
	_group_buttons[group] = b
	_items[group] = {}
	box.add_child(b)
	_fill_group(group)


func _fill_group(group: String) -> void:
	var b: MenuButton = _group_buttons[group]
	var popup := b.get_popup()
	popup.clear()
	_items[group] = {}
	for i in MapLayers.LAYERS.size():
		if MapLayers.LAYERS[i]["group"] == group and EvronMaps.has_layer(MapLayers.LAYERS[i]):
			var id := popup.item_count
			popup.add_item(MapLayers.LAYERS[i]["menu"], id)
			_items[group][id] = i
	b.visible = not _items[group].is_empty()


## Um mapa apareceu com o mundo aberto (o satélite de um planeta novo): refaz as listas.
func refresh_layers() -> void:
	for group in _group_buttons:
		_fill_group(group)
	_refresh()


func _on_item(id: int, group: String) -> void:
	layer_selected.emit(_items[group][id])


## Marca o modo da camada atual, sem repetir o evento.
func show_layer(index: int) -> void:
	_layer = index
	_refresh()


## Marca o nível mostrado, sem repetir o evento. subdivisions: o mapa político está no modo por subdivisões.
func show_level(level: String, subdivisions := false) -> void:
	_level = level
	_subs = subdivisions
	_refresh()


func _refresh() -> void:
	var data: Dictionary = MapLayers.LAYERS[_layer]
	var rec := _level == "recursos"  # o Rec vai por cima de qualquer mapa: o botão dele vale mais que o do mapa de baixo
	var political: bool = data["kind"] == "political" or rec
	_title.text = "Mapa: %s" % data["menu"]
	if political:
		var level := "subdivisoes" if _subs else _level
		_title.text = "Mapa: %s" % LEVEL_NAME.get(level, "recursos" if level.begins_with("recurso") else "político")
	for level in _level_buttons:
		_mark(_level_buttons[level], political and (level == "subdivisoes" if _subs else level == _level))
	for group in _group_buttons:
		var b: MenuButton = _group_buttons[group]
		var active: bool = not political and data["group"] == group
		_mark(b, active)
		var popup := b.get_popup()
		for id in _items[group]:
			var name: String = MapLayers.LAYERS[_items[group][id]]["menu"]
			popup.set_item_text(id, ("● " if _items[group][id] == _layer else "    ") + name)  # a variante atual leva o marcador


func _mark(b: Button, active: bool) -> void:
	if active:
		b.add_theme_stylebox_override("normal", UiKit.active_style())
		b.add_theme_stylebox_override("hover", UiKit.active_style())
	else:
		b.remove_theme_stylebox_override("normal")
		b.remove_theme_stylebox_override("hover")
