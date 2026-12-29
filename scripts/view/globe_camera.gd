extends Node3D
## Câmera que gira em volta do globo e dá zoom em escala logarítmica, da órbita até perto do chão.
## Como no KSP, a câmera gira em volta de um ponto fixo, o do chão no centro da tela: arrastar com o direito gira e inclina a vista
## (a cena acompanha o mouse) · roda = zoom nesse ponto · arrastar com o esquerdo ou o do meio = mover o globo, isto é, escolher outro
## ponto. O ângulo fica como foi deixado. Clique parado (esquerdo) = `clicked`. Com um pincel ativo o Main fica com o botão esquerdo.
## A entrada vem de handle_input (o SubViewport não recebe mouse).
## A luz vai junto com o giro da câmera: o lado que se olha está sempre iluminado, como num mapa.

## O usuário clicou (sem arrastar) na posição da janela.
signal clicked(screen_pos: Vector2)

const MIN_FACTOR := 1.002   # mais perto que isso não: ~17 km acima da superfície
const MAX_FACTOR := 12.0    # o planeta inteiro com folga
const WHEEL_FACTOR := 1.3
const SMOOTH := 7.0         # 1/s: rapidez com que a distância alcança o alvo
const FOV := 40.0
const TURN_SMOOTH := 14.0   # 1/s: o giro desliza um pouco até onde o mouse mandou
const TURN_SENSITIVITY := 0.005  # rad por pixel
const FLATTEST := 1.45      # rad: o mais deitada que o jogador a deixa, perto do chão...
const FAR_TILT := 0.6       # ...e com o planeta inteiro à vista: mais que isso o tira da tela
const CLEARANCE := 0.12     # folga até o chão, em partes da distância ao ponto do centro

var orbit_speed := 1.0  # opções do jogador: 1 = o padrão
var zoom_speed := 1.0

var cam: Camera3D
var radius := 1.0            # raio do globo na cena
var yaw := 0.0
var pitch := 0.3
var dist := 3.0              # raio + distância da câmera ao ponto do chão no centro da tela
var target_dist := 3.0

var heading := 0.0  # rad: giro em volta do ponto no centro da tela; 0 = norte para cima
var tilt := 0.0     # rad: 0 olha de cima; maior, olha de lado
var heading_to := 0.0  # para onde os dois estão indo
var tilt_to := 0.0
var orbiting := false  # o jogador está girando a vista
var relief := false  # relevo 3D: a câmera segue a altura do chão
var ground := Callable()  # direção → quantas vezes o raio o chão fica ali (relevo 3D)
var ceiling := 0.0  # altura do pico mais alto possível no relevo 3D, na cena

var flat := false  # mapa plano: a câmera olha o plano de frente, em (lon · raio, lat · raio), à altura dist − raio

var _dragging := false
var _drag_moved := 0.0
var _pivot := 0.0  # o raio do chão no centro da tela; segue o relevo aos poucos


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
	heading = heading_to
	tilt = tilt_to
	_pivot = _ground_at(_focus())
	advance(0.0)


## A inclinação de fato: longe do planeta ela é limitada.
func lean() -> float:
	return 0.0 if flat else minf(tilt, _flattest())


func _flattest() -> float:
	return lerpf(FLATTEST, FAR_TILT, smoothstep(0.3, 2.0, (dist - radius) / radius))


func advance(delta: float) -> void:
	target_dist = clampf(target_dist, radius * MIN_FACTOR, radius * MAX_FACTOR)
	var ease := 1.0 - exp(-SMOOTH * delta)
	dist = radius + exp(lerpf(log(dist - radius), log(target_dist - radius), ease))
	_pivot = lerpf(_pivot, _ground_at(_focus()), ease)
	var turn := 1.0 - exp(-TURN_SMOOTH * delta)
	heading = lerp_angle(heading, heading_to, turn)
	tilt = lerpf(tilt, tilt_to, turn)
	_place()


func _focus() -> Vector3:
	return Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))


func _ground_at(n: Vector3) -> float:
	return radius * (float(ground.call(n)) if relief and ground.is_valid() else 1.0)


## Põe a câmera no lugar: `dist` − raio de distância do ponto do chão no centro da tela, inclinada em volta dele.
func _place() -> void:
	var away := dist - radius
	if flat:
		rotation = Vector3.ZERO
		cam.rotation = Vector3.ZERO
		cam.position = Vector3(yaw * radius, pitch * radius, away)
		cam.near = away * 0.05
		cam.far = away + radius * 0.5
		return
	rotation = Vector3(-pitch, yaw, heading)
	var angle := lean()
	var at := Vector3(0.0, -sin(angle) * away, _pivot + cos(angle) * away)
	# Uma serra embaixo da câmera a ergue só o necessário; ela continua olhando para o mesmo ponto.
	var lowest := _ground_at(basis * at) + away * CLEARANCE
	if at.length() < lowest:
		at = at.normalized() * lowest
	cam.position = at
	cam.rotation = Vector3(atan2(-at.y, at.z - _pivot), 0.0, 0.0)
	cam.near = away * 0.05
	cam.far = dist + radius * 1.5


func handle_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and mb.pressed:
			# O zoom age na altura acima do chão, não na distância ao centro: perto da superfície ainda aproxima.
			var step := pow(WHEEL_FACTOR, zoom_speed)
			target_dist = radius + (target_dist - radius) * (step if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else 1.0 / step)
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			# Só é clique no mapa se o aperto também chegou aqui: um botão da UI que se refaz ao ser clicado deixa o soltar passar.
			var pressed_here := _dragging
			_dragging = mb.pressed
			orbiting = mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and not flat
			if mb.pressed:
				_drag_moved = 0.0
			elif pressed_here and _drag_moved < 4.0 and mb.button_index == MOUSE_BUTTON_LEFT:
				clicked.emit(mb.position)
	elif e is InputEventMouseMotion and _dragging:
		var mm := e as InputEventMouseMotion
		_drag_moved += mm.relative.length()
		if orbiting:  # puxar para baixo mostra de cima; para o lado, o chão mais perto vai junto com o mouse
			heading_to = wrapf(heading_to - mm.relative.x * TURN_SENSITIVITY * orbit_speed, -PI, PI)
			tilt_to = clampf(minf(tilt_to, _flattest()) - mm.relative.y * TURN_SENSITIVITY * orbit_speed, 0.0, _flattest())
			return
		# Um pixel arrastado = um pixel do chão no centro da tela, na esfera e no plano.
		var per_px := 2.0 * (dist - radius) * tan(deg_to_rad(FOV) / 2.0) / maxf(cam.get_viewport().get_visible_rect().size.y, 1.0) / radius * orbit_speed
		if flat:
			yaw = clampf(yaw - mm.relative.x * per_px, -PI, PI)
			pitch = clampf(pitch + mm.relative.y * per_px, -PI / 2.0, PI / 2.0)
			return
		var drag := Vector2(mm.relative.x, mm.relative.y / maxf(cos(lean()), 0.3)).rotated(-heading)
		yaw = wrapf(yaw - drag.x * per_px / maxf(cos(pitch), 0.2), -PI, PI)  # perto do polo os meridianos se juntam
		pitch = clampf(pitch + drag.y * per_px, -1.5, 1.5)
