extends Control
## A rosa dos ventos no canto do globo: gira com a vista e se deita com ela, para nunca se perder o norte. Clicar numa letra põe
## aquele lado em cima; clicar no centro põe o norte em cima e olha de cima. Some no mapa plano, em que o norte é sempre em cima.

const UiKit = preload("res://scripts/ui/ui_kit.gd")

const SIDE := 112.0
const RING := 42.0         # raio das letras
const CENTER := 15.0       # raio do botão do meio
const POINTS := [["N", 0.0], ["L", PI / 2.0], ["S", PI], ["O", -PI / 2.0]]  # o ângulo de cada letra, do norte no sentido do relógio

var _globe: Node  # GlobeView
var _shown := Vector2.INF


func _init(globe: Node) -> void:
	_globe = globe
	custom_minimum_size = Vector2(SIDE, SIDE)
	size = custom_minimum_size
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Clique numa letra para olhar para aquele lado, ou no centro para voltar ao norte e olhar de cima.\nPara outros ângulos, arraste o mapa com o botão direito."


func _process(_delta: float) -> void:
	visible = not _globe.flat
	var now := Vector2(_globe.camera.heading, _globe.camera.lean())
	if now != _shown:
		_shown = now
		queue_redraw()


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
		_click(e.position - size / 2.0)
		accept_event()


func _click(at: Vector2) -> void:
	if at.length() <= CENTER:
		_globe.camera.heading_to = 0.0
		_globe.camera.tilt_to = 0.0
		return
	var nearest: Array = POINTS[0]
	for p in POINTS:
		if _place(p[1], RING).distance_to(at) < _place(nearest[1], RING).distance_to(at):
			nearest = p
	_globe.camera.heading_to = -nearest[1]


## Um ponto da rosa (ângulo a partir do norte), girado e deitado como a vista.
func _place(angle: float, distance: float) -> Vector2:
	var p := Vector2.UP.rotated(angle + _globe.camera.heading) * distance
	return Vector2(p.x, p.y * maxf(cos(_globe.camera.lean()), 0.45))


func _draw() -> void:
	draw_set_transform(size / 2.0)
	var disc := PackedVector2Array()
	for i in 48:
		disc.append(_place(i * TAU / 48.0, SIDE / 2.0 - 2.0))
	draw_colored_polygon(disc, Color(0.05, 0.055, 0.08, 0.62))
	disc.append(disc[0])
	draw_polyline(disc, Color(1, 1, 1, 0.55), 1.5, true)
	for i in 8:
		var angle := (i * 2 + 1) * PI / 4.0 if i < 4 else (i - 4) * PI / 2.0  # as pontas pequenas primeiro
		var tip := _place(angle, 17.0 if i < 4 else 30.0)
		var dark := Color("#8d8792") if i != 4 else Color("#a8322b")
		var light := Color("#f1ecee") if i != 4 else Color("#e0574d")
		draw_colored_polygon([Vector2.ZERO, tip, _place(angle - PI / 4.0, 8.0)], light)
		draw_colored_polygon([Vector2.ZERO, tip, _place(angle + PI / 4.0, 8.0)], dark)
	var font := UiKit.heading_font()
	for p in POINTS:
		var north: bool = p[0] == "N"
		var font_size := 19 if north else 15
		var extent := font.get_string_size(p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var at := _place(p[1], RING) + Vector2(-extent.x / 2.0, font.get_ascent(font_size) - extent.y / 2.0)
		draw_string(font, at, p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color("#ff8f86") if north else Color.WHITE)
