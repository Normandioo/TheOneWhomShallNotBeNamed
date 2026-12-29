extends ConfirmationDialog
## A janela "Criar planeta": os parâmetros do gerador, a prévia em baixa resolução e a criação com progresso e cancelar.
## O trabalho roda numa thread (planet_writer.gd); fechar a janela ou o programa cancela e não deixa pasta pela metade.

signal created(folder: String)

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Maps = preload("res://scripts/data/evron_maps.gd")
const Writer = preload("res://scripts/world/planet_writer.gd")
const PREVIEW_WIDTH := 512
const FIELDS := [  # chave, rótulo, mínimo, máximo, passo
	["semente", "Semente", 0, 999999, 1], ["terra", "Terra (%)", 5, 90, 1], ["placas", "Placas tectônicas", 2, 60, 1],
	["relevo", "Altura das serras", 0.2, 3, 0.1], ["temperatura", "Temperatura (°C a mais ou a menos)", -15, 15, 0.5],
	["umidade", "Umidade (1 = normal)", 0.3, 2, 0.1], ["inclinacao", "Inclinação do eixo (graus)", 0, 45, 0.5],
]

var _spins := {}
var _name := LineEdit.new()
var _fields := GridContainer.new()
var _image := TextureRect.new()
var _satellite := CheckBox.new()
var _status := Label.new()
var _bar := ProgressBar.new()
var _preview: Button
var _writer: RefCounted
var _thread: Thread
var _start := 0


func _init() -> void:
	UiKit.themed(self)
	title = "Criar planeta"
	ok_button_text = "Criar"
	cancel_button_text = "Fechar"
	dialog_hide_on_ok = false
	var box := VBoxContainer.new()
	add_child(box)
	_fields.columns = 2
	box.add_child(_fields)
	_row("Nome", _name)
	_name.placeholder_text = "Semente N"
	for f in FIELDS:
		var spin := SpinBox.new()
		spin.min_value = f[2]
		spin.max_value = f[3]
		spin.step = f[4]
		spin.value = Writer.DEFAULTS.get(f[0], randi_range(1, 9999))
		_spins[f[0]] = spin
		_row(f[1], spin)
	_satellite.text = "Montar o mapa satélite (chega menos de um minuto depois do planeta)"
	_satellite.button_pressed = true
	box.add_child(_satellite)
	_image.custom_minimum_size = Vector2(PREVIEW_WIDTH, PREVIEW_WIDTH / 2)
	_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(_image)
	_bar.max_value = 1.0
	_bar.visible = false
	box.add_child(_bar)
	_status.text = "Criar leva cerca de 2 minutos. A prévia mostra o formato das terras; serras, vales e rios ficam mais finos no planeta pronto."
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = PREVIEW_WIDTH
	box.add_child(_status)
	_preview = add_button("Prévia", true)
	_preview.pressed.connect(_run.bind(true))
	confirmed.connect(_run.bind(false))
	canceled.connect(_close)
	close_requested.connect(_close)


func _row(text: String, control: Control) -> void:
	var label := Label.new()
	label.text = text
	_fields.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fields.add_child(control)


func _run(preview: bool) -> void:
	if _thread != null:
		return
	var options := {}
	for key in Writer.DEFAULTS:
		options[key] = _spins[key].value
	options.placas = int(options.placas)
	_writer = Writer.new()
	_writer.satellite = false  # o planeta abre antes; o satélite é montado depois
	_busy(true)
	_start = Time.get_ticks_msec()
	_thread = Thread.new()
	_thread.start(_work.bind(preview, int(_spins.semente.value), options, _name.text.strip_edges()))


func _work(preview: bool, seed_value: int, options: Dictionary, world_name: String) -> Dictionary:
	if preview:
		return {"image": _draw_preview(seed_value, options)}
	var output := ProjectSettings.globalize_path(Maps.WORLDS)
	DirAccess.make_dir_recursive_absolute(output)
	return {"why": _writer.make(seed_value, options, Maps.HEIGHT_SIZE.x, output, world_name)}


func _draw_preview(seed_value: int, options: Dictionary) -> Image:
	_writer.stage = "Prévia"
	var made: Dictionary = _writer.generator.Generate(seed_value, options.terra, options.placas, options.relevo, PREVIEW_WIDTH)
	if not made.has("height"):
		return null
	var z: PackedFloat32Array = made.height.to_float32_array()
	var flow: PackedByteArray = made.flow
	var image := Image.create(PREVIEW_WIDTH, PREVIEW_WIDTH / 2, false, Image.FORMAT_RGB8)
	for i in z.size():
		var color: Color
		if z[i] < 0.0:
			color = Color(0.45, 0.65, 0.85).lerp(Color(0.12, 0.25, 0.45), clampf(-z[i] / 5000.0, 0.0, 1.0))
		elif flow[3 * i + 1] > 180 and flow[3 * i] != flow[3 * i + 2]:  # os rios maiores
			color = Color(0.25, 0.45, 0.75)
		else:
			color = Color(0.35, 0.55, 0.30).lerp(Color(0.75, 0.68, 0.45), clampf(z[i] / 1500.0, 0.0, 1.0)).lerp(Color(0.95, 0.95, 0.95), clampf((z[i] - 2500.0) / 3000.0, 0.0, 1.0))
		image.set_pixel(i % PREVIEW_WIDTH, i / PREVIEW_WIDTH, color)
	return image


func _process(_delta: float) -> void:
	if _thread == null:
		return
	if _thread.is_alive():
		var relief: bool = _writer.stage == "Relevo, erosão e rios" or _writer.stage == "Prévia"
		_bar.indeterminate = not relief  # só o relevo informa a fração feita
		if relief:
			_bar.value = _writer.generator.Progress
		_status.text = "Cancelando: termina a etapa atual…" if _writer.generator.Cancelled else "%s… %d s" % [_writer.stage, (Time.get_ticks_msec() - _start) / 1000]
		return
	var result: Dictionary = _thread.wait_to_finish()
	_thread = null
	_busy(false)
	if result.has("image"):
		if result.image != null:
			_image.texture = ImageTexture.create_from_image(result.image)
		_status.text = "Prévia pronta. Mude os valores e peça outra, ou crie o planeta."
	elif result.why == "":
		var folder: String = _writer.folder.get_file()
		if _satellite.button_pressed:
			Writer.start_satellite(_writer.folder)
		hide()
		queue_free()
		created.emit(folder)
	else:
		_status.text = "Criação cancelada: nada foi gravado." if result.why == Writer.CANCELLED else "Não deu para criar: " + result.why


func _busy(on: bool) -> void:
	_bar.visible = on
	_preview.disabled = on
	get_cancel_button().disabled = false
	get_ok_button().disabled = on
	cancel_button_text = "Cancelar" if on else "Fechar"
	for spin in _spins.values():
		spin.editable = not on
	_name.editable = not on
	_satellite.disabled = on


# "Cancelar" enquanto trabalha só cancela (a janela fica); parado, fecha.
func _close() -> void:
	if _thread == null:
		queue_free()
		return
	_writer.cancel()
	get_cancel_button().disabled = true
	show.call_deferred()


func _exit_tree() -> void:
	if _thread != null:  # trocar de cena ou fechar o programa: esperar a thread largar os arquivos
		_writer.cancel()
		_thread.wait_to_finish()
		_thread = null
