extends Node3D
## Câmera que gira em volta do globo e dá zoom em escala logarítmica, da órbita até perto do chão.
## Arrastar (esquerdo ou direito) = girar · roda = zoom · clique parado (esquerdo) = `clicked`. Com um pincel ativo
## o Main fica com o botão esquerdo e só o direito gira. A entrada vem de handle_input (o SubViewport não
## recebe mouse). A luz vai junto com o giro da câmera: o lado que se olha está sempre iluminado, como num mapa.

## O usuário clicou (sem arrastar) na posição da janela.
signal clicked(screen_pos: Vector2)

const MIN_FACTOR := 1.002   # mais perto que isso não: ~17 km acima da superfície
const MAX_FACTOR := 12.0    # o planeta inteiro com folga
const WHEEL_FACTOR := 1.3
const SMOOTH := 7.0         # 1/s: rapidez com que a distância alcança o alvo
const ORBIT_SENSITIVITY := 0.005  # rad por pixel arrastado, a 3 raios; mais devagar quando perto
const FOV := 40.0

var orbit_speed := 1.0  # opções do jogador: 1 = o padrão
var zoom_speed := 1.0

var cam: Camera3D
var radius := 1.0            # raio do globo na cena
var yaw := 0.0
var pitch := 0.3
var dist := 3.0
var target_dist := 3.0

var relief := false  # relevo 3D: a câmera pode inclinar e não desce para dentro das serras
var tilt := 0.0     # rad: 0 olha de cima; maior, olha de lado
var heading := 0.0  # rad: giro em volta do ponto no centro da tela; 0 = norte para cima
var ground := Callable()  # direção → quantas vezes o raio o chão fica ali (relevo 3D)
var ceiling := 0.0  # altura do pico mais alto possível no relevo 3D, na cena

var flat := false  # mapa plano: a câmera olha o plano de frente, em (lon · raio, lat · raio), à altura dist − raio

var _dragging := false
var _drag_moved := 0.0


func _ready() -> void:
	cam = Camera3D.new()
	cam.fov = FOV
	add_child(cam)
	cam.make_current()
	var light := DirectionalLight3D.new()
	light.rotation = Vector3(0.35, 0.45, 0.0)  # um pouco de lado e de cima: o relevo aparece
	add_child(light)  # no suporte, não na câmera: inclinar a vista não escurece o chão


## Olha para a direção n do globo (referencial do planeta) a `zoom` raios do centro.
func look_at_dir(n: Vector3, zoom: float) -> void:
	yaw = atan2(n.x, n.z)
	pitch = asin(clampf(n.y, -1.0, 1.0))
	target_dist = clampf(radius * zoom, radius * MIN_FACTOR, radius * MAX_FACTOR)
	snap()


## Termina o zoom na hora (sem animação): usado ao abrir e nos testes.
func snap() -> void:
	dist = target_dist
	advance(0.0)


func advance(delta: float) -> void:
	var lowest := radius * MIN_FACTOR
	if relief and not flat:
		lowest = radius + ceiling * 1.2  # acima do pico mais alto
	target_dist = clampf(target_dist, lowest, radius * MAX_FACTOR)
	dist = maxf(exp(lerpf(log(dist), log(target_dist), 1.0 - exp(-SMOOTH * delta))), lowest if relief else 0.0)  # ligar o relevo de perto sobe na hora
	var surface := maxf(dist - radius, radius * 0.0005)
	if flat:
		rotation = Vector3.ZERO
		cam.rotation = Vector3.ZERO
		cam.position = Vector3(yaw * radius, pitch * radius, surface)
		cam.near = surface * 0.05
		cam.far = surface + radius * 0.5
		return
	rotation = Vector3(-pitch, yaw, heading if relief else 0.0)
	# Inclinada, a câmera gira em volta do ponto do chão que está no centro da tela.
	var lean := tilt if relief else 0.0
	while true:  # só ergue a vista se a câmera fosse entrar no chão que está debaixo dela
		cam.rotation = Vector3(lean, 0.0, 0.0)
		cam.position = Vector3(0.0, -sin(lean) * (dist - radius), radius + cos(lean) * (dist - radius))
		var at := basis * cam.position
		if lean <= 0.0 or not ground.is_valid() or at.length() >= radius * ground.call(at) + (dist - radius) * 0.1:
			break
		lean = maxf(lean - 0.02, 0.0)
	cam.near = surface * 0.05
	cam.far = dist + radius * 1.5


func handle_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			# O zoom age na altura acima do chão, não na distância ao centro: perto da superfície ainda aproxima.
			target_dist = radius + (target_dist - radius) / pow(WHEEL_FACTOR, zoom_speed)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			target_dist = radius + (target_dist - radius) * pow(WHEEL_FACTOR, zoom_speed)
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			# Só é clique no mapa se o aperto também chegou aqui: um botão da UI que se refaz ao ser clicado deixa o soltar passar.
			var pressed_here := _dragging
			_dragging = mb.pressed
			if mb.double_click and mb.button_index == MOUSE_BUTTON_MIDDLE:
				heading = 0.0  # de volta ao norte para cima
			if mb.pressed:
				_drag_moved = 0.0
			elif pressed_here and _drag_moved < 4.0 and mb.button_index == MOUSE_BUTTON_LEFT:
				clicked.emit(mb.position)
	elif e is InputEventMouseMotion and _dragging:
		var mm := e as InputEventMouseMotion
		_drag_moved += mm.relative.length()
		if relief and not flat and (mm.shift_pressed or mm.button_mask & MOUSE_BUTTON_MASK_MIDDLE):
			tilt = clampf(tilt - mm.relative.y * 0.006, 0.0, 1.5)
			heading = wrapf(heading + mm.relative.x * 0.006, -PI, PI)
			return
		if flat:  # no plano o mapa acompanha o mouse: um pixel arrastado = um pixel do mapa
			var per_px := 2.0 * (dist - radius) * tan(deg_to_rad(FOV) / 2.0) / maxf(cam.get_viewport().get_visible_rect().size.y, 1.0)
			yaw = clampf(yaw - mm.relative.x * per_px / radius, -PI, PI)
			pitch = clampf(pitch + mm.relative.y * per_px / radius, -PI / 2.0, PI / 2.0)
			return
		var k := ORBIT_SENSITIVITY * orbit_speed * clampf((dist - radius) / (2.0 * radius), 0.002, 1.0)
		var drag := mm.relative.rotated(-heading) if relief else mm.relative  # o chão acompanha o mouse mesmo com a vista girada
		yaw = wrapf(yaw - drag.x * k, -PI, PI)
		pitch = clampf(pitch + drag.y * k, -1.5, 1.5)
