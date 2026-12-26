extends PanelContainer
## A barra de título que faz de um painel uma janela solta: arrastar, esticar pelo canto, minimizar, devolver ao lugar e fechar.
## Entra dentro do painel, por cima do que ele já mostrava: a janela continua sendo o painel (visible, posição e tamanho são dele).
## Quem escolhe o lugar de cada janela é o hud_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")

signal close_requested
signal changed  # arrastada, esticada, minimizada ou devolvida ao lugar: a tela se arruma

const GRIP := 16.0

var panel: PanelContainer
var preferred: Vector2       # o tamanho com que abre
var wanted: Vector2          # o que vale agora: o de abrir, ou o que o usuário deu pelo canto
var moved := false           # o usuário a arrastou ou esticou: a tela só a impede de sair da borda
var slot := Vector2(-1, -1)  # o lugar que ganhou ao abrir, a partir do canto do espaço livre; negativo = ainda nenhum
var minimized := false
var stretched := false       # o usuário deu o tamanho pelo canto
var _title: Label
var _body: MarginContainer
var _grip: Control
var _dragging := false


func _init(target: PanelContainer, title: String, size: Vector2) -> void:
	panel = target
	preferred = size
	wanted = size
	add_theme_stylebox_override("panel", UiKit.window_bar_style())
	mouse_default_cursor_shape = Control.CURSOR_MOVE
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_title = Label.new()
	_title.text = title
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_override("font", UiKit.bold_font())
	_title.add_theme_font_size_override("font_size", 16)
	_title.add_theme_color_override("font_color", Color.WHITE)
	row.add_child(_title)
	if panel.has_signal("tutorial_requested"):
		_button(row, "help", "Ver como funciona", func() -> void: panel.emit_signal("tutorial_requested"))
	_button(row, "restore", "Devolver a janela ao lugar", reset)
	_button(row, "minimize", "Minimizar ou abrir de novo", func() -> void:
		set_minimized(not minimized)
		changed.emit())
	_button(row, "close", "Fechar", func() -> void: close_requested.emit())

	var old := panel.get_theme_stylebox("panel")
	panel.add_theme_stylebox_override("panel", UiKit.window_style())
	var content := panel.get_child(0)
	panel.remove_child(content)
	_body = MarginContainer.new()
	for side in [["margin_left", SIDE_LEFT], ["margin_right", SIDE_RIGHT], ["margin_top", SIDE_TOP], ["margin_bottom", SIDE_BOTTOM]]:
		_body.add_theme_constant_override(side[0], roundi(old.get_margin(side[1])))
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(content)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.add_child(self)
	box.add_child(_body)
	panel.add_child(box)
	_grip = Control.new()
	_grip.custom_minimum_size = Vector2(GRIP, GRIP)
	_grip.size_flags_horizontal = Control.SIZE_SHRINK_END
	_grip.size_flags_vertical = Control.SIZE_SHRINK_END
	_grip.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	_grip.tooltip_text = "Arraste para mudar o tamanho"
	_grip.gui_input.connect(_drag.bind(true))
	_grip.draw.connect(func() -> void:
		for i in [5.0, 10.0]:
			_grip.draw_line(Vector2(GRIP - i, GRIP - 2), Vector2(GRIP - 2, GRIP - i), UiKit.WINDOW_BAR, 1.5))
	panel.add_child(_grip)
	gui_input.connect(_drag.bind(false))


func set_title(text: String) -> void:
	_title.text = text


## Só a barra fica na tela. O painel continua "aberto" (visible): quem pergunta se a janela está aberta ouve que sim.
func set_minimized(on: bool) -> void:
	if on == minimized:
		return
	minimized = on
	_body.visible = not on
	_grip.visible = not on
	panel.size.y = 0.0 if on else wanted.y


## Esquece o que o usuário arrastou: a janela volta ao tamanho dela, no primeiro espaço livre.
func reset() -> void:
	set_minimized(false)
	moved = false
	stretched = false
	wanted = preferred
	slot = Vector2(-1, -1)
	changed.emit()


func _drag(e: InputEvent, stretch: bool) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		_dragging = e.pressed
		if not e.pressed and moved:
			changed.emit()
	elif e is InputEventMouseMotion and _dragging:
		moved = true
		if stretch:
			stretched = true
			panel.size += e.relative
			wanted = panel.size
		else:
			panel.position += e.relative


## Clicar em qualquer parte da janela a traz para a frente (o clique segue para o botão que estava embaixo dele).
func _input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton and e.pressed) or not panel.is_visible_in_tree() or not panel.get_global_rect().has_point(e.position):
		return
	for above in panel.get_parent().get_children().slice(panel.get_index() + 1):
		if above.visible and above.get_global_rect().has_point(e.position):
			return
	panel.move_to_front()


func _button(row: HBoxContainer, icon_name: String, tip: String, on_press: Callable) -> void:
	var b := Button.new()
	b.icon = UiIcons.get_icon(icon_name, 14)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(26, 26)
	b.tooltip_text = tip
	b.accessibility_name = "%s: %s" % [tip, _title.text]
	for state in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(state, UiKit.window_button_style(state != "normal"))
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(state, Color.WHITE)
	b.pressed.connect(on_press)
	row.add_child(b)
