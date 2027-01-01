extends PanelContainer
## Controles do mapa de presenças: de quem (a ficha aberta ou todas as entidades) e quais camadas aparecem no globo. Cada camada tem a
## sua cor: fronteira política, presença cultural, distribuição étnica, área linguística e presença religiosa não se confundem.
## Só mostra e pede: avisa por sinal quando o usuário muda; o DomainHub decide o que desenhar.

const UiKit = preload("res://scripts/ui/ui_kit.gd")

const EvronMaps = preload("res://scripts/data/evron_maps.gd")

signal changed
signal tutorial_requested  # o botão "?" da barra da janela
signal political_visibility_changed(on: bool)
signal rivers_highlight_changed(on: bool)
signal sea_ice_changed(on: bool)
signal cursor_info_changed(on: bool)
signal relief_changed(exaggeration: float)  # 0 = desligado
signal mesh_lines_changed(on: bool)
signal legend_visibility_changed(on: bool)
signal area_overlay_changed(level: String)  # "" = nenhuma
signal country_names_changed(on: bool)

var _scope: OptionButton
var _checks := {}  # camada -> CheckBox
var _box: VBoxContainer
var rivers_check: CheckBox
var ice_check: CheckBox
var cursor_check: CheckBox
var names_check: CheckBox
var legend_check: CheckBox
var _presence_box: VBoxContainer   # as presenças por lugar (o sistema antigo de marcadores), recolhidas por padrão
var _area_checks := {}  # nível -> CheckBox: a sobreposição de área na tela (uma por vez)


func _init() -> void:
	add_theme_stylebox_override("panel", UiKit.panel_style())
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.x = 300
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 2)
	scroll.add_child(_box)

	_caption("No mapa")
	legend_check = _check("Legenda do mapa", "A legenda das cores, no canto da tela, enquanto a janela Mapas está aberta.", legend_visibility_changed.emit)
	legend_check.button_pressed = true
	names_check = _check("Nomes dos países", "Escreve o nome de cada país no mapa político.", country_names_changed.emit)
	names_check.button_pressed = true  # ligado por padrão (o Main começa com os nomes ligados)
	rivers_check = _check("Rios em destaque", "Realça a rede de rios em azul por cima de qualquer mapa (de longe, só os grandes).", rivers_highlight_changed.emit)
	var height := HSlider.new()
	var relief := _check("Relevo em 3D", "A terra sobe de verdade no globo, exagerada. Arraste com o botão direito para girar e inclinar a vista em volta do ponto no centro da tela.",
		func(on: bool) -> void:
			height.visible = on
			relief_changed.emit(height.value if on else 0.0))
	height.min_value = 1.0
	height.max_value = 60.0
	height.value = 15.0
	height.visible = false
	height.tooltip_text = "Quanto a altura é exagerada (todo à esquerda: escala real, 1:1)"
	height.value_changed.connect(func(v: float) -> void:
		if relief.button_pressed:
			relief_changed.emit(v))
	_box.add_child(height)
	var lines := _check("Mostrar a malha", "As linhas dos triângulos que formam o relevo em 3D. A cor mostra o detalhe de cada pedaço: laranja 10 km, amarelo 20 km, verde 40 km, preto 80 km. Azul: o mar.",
		mesh_lines_changed.emit)
	lines.visible = false
	relief.toggled.connect(func(on: bool) -> void: lines.visible = on)
	cursor_check = _check("Informações no cursor", "Um quadro ao lado do mouse com o que há no ponto do mapa.", cursor_info_changed.emit)
	ice_check = _check("Gelo no mar", "O mar congelado no mês da data exibida (só planetas gerados com clima).", sea_ice_changed.emit)
	ice_check.visible = EvronMaps.world != "" and FileAccess.file_exists(EvronMaps.directory() + "Gelo mensal.png")

	_caption("Áreas sobre o mapa político")
	var hint := Label.new()
	hint.text = "Uma de cada vez; os países ficam em cinza (nas reivindicações, na cor deles)."
	hint.add_theme_font_size_override("font_size", 14)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 280
	hint.modulate = Color(1, 1, 1, 0.75)
	_box.add_child(hint)
	for spec in [["cultura", "Culturas"], ["etnia", "Etnias"], ["raca", "Raças"], ["religiao", "Religiões"], ["idioma", "Idiomas"], ["reivindicacao", "Reivindicações"]]:
		var tip := "Em listras, na cor de quem reivindica, sobre os países (que ficam na cor deles): a fronteira não muda." if spec[0] == "reivindicacao" 			else "Mostra o território pintado, com a cor e o nome, sobre os países em cinza."
		var area_check := _check(spec[1], tip, func(on: bool) -> void:
			if on:
				for other in _area_checks:
					if other != spec[0]:
						_area_checks[other].set_pressed_no_signal(false)
			area_overlay_changed.emit(spec[0] if on else ""))
		_area_checks[spec[0]] = area_check

	_caption("Presenças por lugar")
	var presence_toggle := Button.new()
	presence_toggle.text = "▸ Marcadores por lugar"
	presence_toggle.flat = true
	presence_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	presence_toggle.tooltip_text = "Os marcadores por lugar (círculos e áreas ligados a um lugar): o que os mapas de área não mostram."
	_box.add_child(presence_toggle)
	_presence_box = VBoxContainer.new()
	_presence_box.visible = false
	_box.add_child(_presence_box)
	_scope = OptionButton.new()
	_scope.add_item("Só a ficha aberta")
	_scope.add_item("Todas as entidades")
	_scope.item_selected.connect(func(_i: int) -> void: changed.emit())
	_presence_box.add_child(_scope)
	presence_toggle.toggled.connect(func(open: bool) -> void:
		_presence_box.visible = open
		presence_toggle.text = ("▾ " if open else "▸ ") + "Marcadores por lugar")
	presence_toggle.toggle_mode = true
	refresh_layers()


func _caption(text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", UiKit.MUTED)
	var gap := Control.new()
	gap.custom_minimum_size.y = 6
	_box.add_child(gap)
	_box.add_child(label)


func _check(text: String, tip: String, on_toggled: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.tooltip_text = tip
	c.toggled.connect(on_toggled)
	_box.add_child(c)
	return c


## Acrescenta as camadas que ainda não têm caixa (UiKit.layer_list, vindas do banco): uma camada nova já aparece marcada.
func refresh_layers() -> void:
	for layer in UiKit.layer_list:
		if _checks.has(layer):
			continue
		var c := CheckBox.new()
		c.text = UiKit.layer_label[layer]
		c.button_pressed = true
		c.add_theme_color_override("font_color", UiKit.layer_color[layer])
		c.toggled.connect(func(_on: bool) -> void: changed.emit())
		if layer == "politica":
			c.toggled.connect(political_visibility_changed.emit)
		_presence_box.add_child(c)
		_checks[layer] = c


## As camadas marcadas.
func layers() -> PackedStringArray:
	var out := PackedStringArray()
	for layer in UiKit.layer_list:
		if _checks.has(layer) and _checks[layer].button_pressed:
			out.append(layer)
	return out


## O nível mostrado mudou por outro caminho (a coluna de modos): marca só a caixa dele.
func set_area_level(level: String) -> void:
	for k in _area_checks:
		_area_checks[k].set_pressed_no_signal(k == level)


func set_political_visible(on: bool) -> void:
	_checks["politica"].button_pressed = on


## true = todas as entidades; false = só a da ficha aberta.
func all_entities() -> bool:
	return _scope.selected == 1
