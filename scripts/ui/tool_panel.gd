extends PanelContainer
## As ferramentas e os comandos do mundo. Este painel é a barra de baixo ao centro (Navegar, Território, Relevo, Criar, desfazer e refazer);
## ele monta também o bloco do alto à direita (world_block: o tempo), o fim do menu do alto (menu_items), o aviso de "salvo" que
## vai para a barra de estado (status_items) e a barra dos pincéis de relevo (edit_bar), que só aparece com a ferramenta ativa.
## Só mostra e pede: avisa por sinais, e a pilha de comandos diz o que dá para desfazer.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")
const TerritoryEditor = preload("res://scripts/app/territory_editor.gd")
const TerrainBrush = preload("res://scripts/edit/terrain_brush.gd")

signal tool_selected(op: int)  # -1 = navegar; senão TerrainBrush.Op
signal territory_requested     # o modo Território: pintar o cadastro aberto na ficha
signal radius_changed(km: float)
signal strength_changed(value: float)
signal roughness_changed(value: float)
signal create_requested(what: String)  # uma chave de CREATE
signal undo_requested
signal redo_requested
signal export_requested
signal import_requested
signal world_requested  # escolher outro mundo (Evron ou um planeta importado)
signal search_requested        # a caixa de busca: abre o Índice na aba Busca
signal config_requested(which: String)  # "tipos", "regras" ou "calendarios"
signal help_requested
signal relief_tutorial_requested  # o botão "?" da barra de relevo
signal data_paint_requested(level: String, category: int)
signal flat_toggled(on: bool)   # globo ou mapa plano
signal ruler_toggled(on: bool)  # a régua de distâncias  # pintar lagos ou biomas (TerritoryEditor.DATA_LEVELS)
signal resources_toggled(open: bool)  # o painel de recursos
signal settlements_toggled(open: bool)  # o painel dos povoados (produção)

const NAVIGATE := -1
## O menu Criar: [nome, chave]
const CREATE := [["País, província ou área no mapa…", "area"], ["Cidade…", "cidade"], ["Recurso…", "recurso"], ["Acontecimento…", "acontecimento"], ["Outro cadastro…", "outro"]]
const BRUSH_ICONS := ["raise", "lower", "level", "smooth", "mountains", "erosion", "valley", "geology", "hydrology"]

var radius: HSlider
var strength: HSlider
var roughness: HSlider
var data_buttons := {}  # "lago" / "bioma" -> o botão com a lista do que pintar
var flat_toggle: Button
var ruler_toggle: Button
var edit_bar: PanelContainer  # embaixo, ao centro: o main a põe no HUD
var world_block: PanelContainer  # no alto à direita: o main o põe no HUD
var menu_items: HBoxContainer  # a busca, o menu Mundo e a ajuda: o main os encaixa no menu do alto
var _compact := false
var status_items: HBoxContainer  # "salvo": o main põe na barra de estado
var time_slot: VBoxContainer     # onde a barra de tempo é encaixada, no alto do world_block
var _buttons: Array[Button] = []
var _undo: Button
var _redo: Button
var _radius_label: Label
var _strength_label: Label
var _roughness_label: Label
var _terrain_toggle: Button
var _territory_toggle: Button
var _navigate: Button
var resources_toggle: Button
var settlements_toggle: Button
var _saved: Label
var _workspace: HBoxContainer
var _territory_active := false


func _init(radius_km: float, strength_m: float, roughness_value := 0.5) -> void:
	add_theme_stylebox_override("panel", UiKit.bar_style(6, 5))
	resized.connect(func() -> void: size = get_combined_minimum_size())
	_workspace = HBoxContainer.new()
	_workspace.add_theme_constant_override("separation", 4)
	add_child(_workspace)
	_navigate = _mode("Navegar", "navigate", "Navegar: girar, aproximar e selecionar · V")
	_navigate.button_pressed = true
	_navigate.pressed.connect(func() -> void: tool_selected.emit(NAVIGATE))
	_territory_toggle = _mode("Pintar território", "territory", "Pintar território: o país, a subdivisão ou a área selecionada · T")
	_territory_toggle.toggled.connect(func(open: bool) -> void:
		if open:
			territory_requested.emit()
		else:
			tool_selected.emit(NAVIGATE))
	_terrain_toggle = _mode("Esculpir relevo", "relief", "Esculpir relevo: montanhas, vales e erosão · R")
	_terrain_toggle.toggled.connect(func(open: bool) -> void:
		if open:
			tool_selected.emit(0)
		else:
			tool_selected.emit(NAVIGATE))
	var create := MenuButton.new()
	create.text = "Criar"
	create.icon = UiIcons.get_icon("plus", 16)
	create.flat = false
	create.tooltip_text = "Criar um país, uma cidade, um recurso, um acontecimento…"
	for item in CREATE:
		create.get_popup().add_item(item[0])
	create.get_popup().index_pressed.connect(func(i: int) -> void: create_requested.emit(CREATE[i][1]))
	_workspace.add_child(create)
	_workspace.add_child(VSeparator.new())
	_undo = _history_button("undo", "Desfazer", undo_requested)
	_redo = _history_button("redo", "Refazer", redo_requested)
	_workspace.add_child(VSeparator.new())
	flat_toggle = _mode("Mapa plano", "world", "Mapa plano: as mesmas camadas, cadastros e coordenadas num mapa equiretangular · M")
	flat_toggle.toggled.connect(flat_toggled.emit)
	ruler_toggle = _mode("Medir", "border", "Régua: clique nos pontos para medir a distância pela superfície · Esc encerra")
	ruler_toggle.toggled.connect(ruler_toggled.emit)
	# Os painéis de recursos e de povoados são abertos pelas categorias do alto; estes botões escondidos guardam o estado deles.
	resources_toggle = _hidden_toggle(resources_toggled)
	settlements_toggle = _hidden_toggle(settlements_toggled)
	_build_world_block()
	_build_menu_items()
	_build_status()
	_build_edit_bar(radius_km, strength_m, roughness_value)
	_show_values()
	show_history(false, false, "", "")


## Em janela estreita, só os nomes: a barra cabe ao lado dos modos de mapa.
func set_compact(compact: bool) -> void:
	if compact != _compact:
		_compact = compact
		UiKit.compact_buttons(_workspace, compact)


func _hidden_toggle(signal_to: Signal) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.visible = false
	b.toggled.connect(func(open: bool) -> void: signal_to.emit(open))
	add_child(b)
	return b


func _build_world_block() -> void:
	world_block = PanelContainer.new()
	world_block.add_theme_stylebox_override("panel", UiKit.bar_style(8, 6))
	var shrink := func() -> void: world_block.size = world_block.get_combined_minimum_size()
	world_block.resized.connect(shrink)
	world_block.minimum_size_changed.connect(shrink)  # um aviso recém-mostrado ainda não tem largura e pede altura demais por um quadro
	time_slot = VBoxContainer.new()
	world_block.add_child(time_slot)


func _build_menu_items() -> void:
	menu_items = HBoxContainer.new()
	menu_items.add_theme_constant_override("separation", 4)
	var row := menu_items
	var search := Button.new()
	search.text = "Buscar"
	search.icon = UiIcons.get_icon("search", 16)
	search.custom_minimum_size.y = 36
	search.tooltip_text = "Buscar entidades, lugares e nomes · Ctrl+F"
	search.pressed.connect(func() -> void: search_requested.emit())
	row.add_child(search)
	var world := MenuButton.new()  # o mundo como um todo: o que o configura, exportar e importar
	world.text = "Mundo"
	world.flat = false
	world.icon = UiIcons.get_icon("chevron_down", 14)
	world.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	world.tooltip_text = "Opções, tipos, regras, calendários, exportar e importar o mundo"
	var popup := world.get_popup()
	for item in [["Opções…", "opcoes"], ["Tipos, campos e vínculos…", "tipos"], ["Regras…", "regras"], ["Calendários…", "calendarios"], ["Abrir outro mundo…", "mundos"], ["Exportar mundo…", "exportar"], ["Importar mundo…", "importar"]]:
		if item[1] == "mundos":
			popup.add_separator()
		popup.add_item(item[0])
		popup.set_item_metadata(popup.item_count - 1, item[1])
	popup.index_pressed.connect(func(i: int) -> void:
		var key: String = popup.get_item_metadata(i)
		if key == "exportar":
			export_requested.emit()
		elif key == "importar":
			import_requested.emit()
		elif key == "mundos":
			world_requested.emit()
		else:
			config_requested.emit(key))
	row.add_child(world)
	var help := Button.new()
	help.icon = UiIcons.get_icon("help", 18)
	help.tooltip_text = "Ajuda e tutoriais de cada menu (F1: atalhos)"
	help.pressed.connect(func() -> void: help_requested.emit())
	row.add_child(help)


## O nome do mundo aberto na barra de estado, quando não é o Evron.
func show_world(world_name: String) -> void:
	var label := Label.new()
	label.text = "Mundo: " + world_name
	label.add_theme_font_size_override("font_size", 14)
	status_items.add_child(label)
	status_items.move_child(label, 0)


func _build_status() -> void:
	status_items = HBoxContainer.new()
	status_items.add_theme_constant_override("separation", 16)
	_saved = Label.new()
	_saved.add_theme_font_size_override("font_size", 14)
	status_items.add_child(_saved)
	show_saved(true)


## Um modo da barra: botão de alternância com ícone e nome.
func _mode(label: String, icon_name: String, tip: String) -> Button:
	var b := Button.new()
	b.text = label
	b.icon = UiIcons.get_icon(icon_name, 16)
	UiKit.tint_icon(b, icon_name)
	b.tooltip_text = tip
	b.toggle_mode = true
	_workspace.add_child(b)
	return b


func _history_button(icon_name: String, label: String, signal_to: Signal) -> Button:
	var b := Button.new()
	b.icon = UiIcons.get_icon(icon_name, 16)
	b.text = label
	b.pressed.connect(signal_to.emit)
	_workspace.add_child(b)
	return b


## A barra de edição do relevo: os sete pincéis (ícone e nome) e os três controles, embaixo ao centro.
func _build_edit_bar(radius_km: float, strength_m: float, roughness_value: float) -> void:
	edit_bar = PanelContainer.new()
	edit_bar.add_theme_stylebox_override("panel", UiKit.panel_style())
	edit_bar.visible = false
	edit_bar.resized.connect(func() -> void: edit_bar.size = edit_bar.get_combined_minimum_size())  # o Main a põe no lugar (_layout)
	var box := VBoxContainer.new()
	edit_bar.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := Label.new()
	title.text = "Relevo"
	UiKit.style_heading(title)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var help := Button.new()
	help.text = "?"
	help.custom_minimum_size = Vector2(28, 24)
	help.tooltip_text = "Ver como funciona o relevo"
	help.pressed.connect(func() -> void: relief_tutorial_requested.emit())
	head.add_child(help)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	var group := ButtonGroup.new()
	for item in _brush_items():
		var b := Button.new()
		b.text = item[1]
		b.tooltip_text = "%s · %d" % [item[1], item[0] + 1]
		b.icon = UiIcons.get_icon(BRUSH_ICONS[item[0]], 20)
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = item[0] == NAVIGATE
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		b.custom_minimum_size = Vector2(78, 54)
		b.pressed.connect(tool_selected.emit.bind(item[0]))
		b.set_meta("op", item[0])
		row.add_child(b)
		_buttons.append(b)
	# Lagos e biomas, na mesma fileira: o clique abre a lista do que pintar (lago ou seco; os biomas). Não mudam a altitude: são camadas
	# pintadas, e a pintura usa a barra do território (pincel, balde, borracha, conta-gotas); Terminar ou Esc volta.
	for level in ["lago", "bioma"]:
		var b := MenuButton.new()
		b.text = "Lagos" if level == "lago" else "Biomas"
		b.icon = UiIcons.get_icon("hydrology" if level == "lago" else "ecology", 20)
		b.tooltip_text = "Lagos: pintar lago novo ou secar um lago" if level == "lago" else "Biomas: escolher o bioma e pintar"
		b.flat = false
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		b.custom_minimum_size = Vector2(78, 54)
		for c in TerritoryEditor.DATA_LEVELS[level]:
			b.get_popup().add_item(c.name, int(c.id))
		b.get_popup().id_pressed.connect(func(id: int) -> void: data_paint_requested.emit(level, id))
		row.add_child(b)
		data_buttons[level] = b
	row.add_child(VSeparator.new())
	var sliders := VBoxContainer.new()
	row.add_child(sliders)
	for spec in [["radius", 20.0, 1000.0, 10.0, radius_km, radius_changed], ["strength", 10.0, 1000.0, 10.0, strength_m, strength_changed],
			["roughness", 0.0, 1.0, 0.05, roughness_value, roughness_changed]]:
		var line := HBoxContainer.new()
		sliders.add_child(line)
		var label := Label.new()
		label.custom_minimum_size = Vector2(150, 0)
		set("_%s_label" % spec[0], label)
		set(spec[0], _add_slider(line, label, spec[1], spec[2], spec[3], spec[4], spec[5]))


## Marca a ferramenta atual, sem repetir o evento.
func show_tool(op: int) -> void:
	_navigate.set_pressed_no_signal(op == NAVIGATE and not _territory_active)
	_territory_toggle.set_pressed_no_signal(_territory_active)
	_terrain_toggle.set_pressed_no_signal(op != NAVIGATE)
	edit_bar.visible = op != NAVIGATE
	for b in _buttons:
		b.set_pressed_no_signal(b.get_meta("op") == op)


func show_territory_editing(active: bool) -> void:
	_territory_active = active
	show_tool(NAVIGATE)


## "Salvo" ou "Alterações pendentes" (o Main avisa depois de gravar e quando algo muda).
func show_saved(saved: bool) -> void:
	_saved.text = "● Salvo" if saved else "● Alterações pendentes"
	_saved.add_theme_color_override("font_color", UiKit.OK_INK if saved else UiKit.WARN_INK)


func show_history(can_undo: bool, can_redo: bool, undo_name: String, redo_name: String) -> void:
	_undo.disabled = not can_undo
	_redo.disabled = not can_redo
	_undo.tooltip_text = ("Desfazer: " + undo_name + " (Ctrl+Z)") if can_undo else "Nada para desfazer"
	_redo.tooltip_text = ("Refazer: " + redo_name + " (Ctrl+Y)") if can_redo else "Nada para refazer"


func _brush_items() -> Array:
	var items := []
	for op in TerrainBrush.NAMES.size():
		items.append([op, TerrainBrush.NAMES[op]])
	return items


func _show_values() -> void:
	_radius_label.text = "Raio %d km" % roundi(radius.value)
	_strength_label.text = "Intensidade %d" % roundi(strength.value)
	_roughness_label.text = "Rugosidade %d%%" % roundi(roughness.value * 100.0)
	roughness.tooltip_text = "Quanto o ruído manda na forma. Elevar/Rebaixar/Nivelar: de liso a irregular. Montanhas: de maciço arredondado a cristas finas."
	strength.tooltip_text = "Elevar/rebaixar: metros por marca no centro. Nivelar/suavizar: força (1000 = máxima)."


func _add_slider(box: Container, label: Label, lo: float, hi: float, step: float, value: float, changed: Signal) -> HSlider:
	box.add_child(label)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(130, 0)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(func(v: float) -> void:
		_show_values()
		changed.emit(v))
	box.add_child(s)
	return s
