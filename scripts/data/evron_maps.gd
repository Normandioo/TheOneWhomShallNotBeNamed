## Os mapas de Evron em data/evron/ (importados de mapas.zip por tools/import_maps.py). Só lê arquivos.
## A pasta tem .gdignore: o Godot não importa as imagens, elas são lidas em tempo de execução e ficam sem perda.


const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const DIR := "res://data/evron/"
const HEIGHT_FILE := "height_4096x2048.f32"
const HEIGHT_SIZE := Vector2i(4096, 2048)
# Temperatura média de janeiro e julho em °C (tools/build_temperature.py): mesma grade da altitude, NaN = sem dado,
# -20,0 = "-20 °C ou menos" (a escala do Gleba satura ali).
const TEMPERATURE_FILES := {"jan": "temperature_jan_4096x2048.f32", "jul": "temperature_jul_4096x2048.f32"}
const RIVERS_FILE := "rivers_8192x4096.rgh"  # tools/build_rivers.py
const RIVERS_SIZE := Vector2i(8192, 4096)


# Os outros mundos: user://mundos/<pasta>/ com os mapas, o banco, o relógio e o mundo.json (tools/importar_planeta.py).
const WORLDS := "user://mundos/"
const WORLD_FILE := "mundo.json"
static var world := ""     # a pasta do mundo aberto; "" = Evron
static var world_id := ""  # o SHA-256 da altitude de base dele; "" = Evron


## Escolhe de qual mundo os mapas são lidos ("" = Evron). Devolve "" ou por que não dá para abrir; nesse caso fica no Evron.
static func open_world(folder: String) -> String:
	world = ""
	world_id = ""
	if folder == "":
		return ""
	var info := world_info(folder)
	if info.is_empty():
		return "a pasta %s não tem um %s válido" % [folder, WORLD_FILE]
	var height := WORLDS.path_join(folder).path_join(HEIGHT_FILE)
	var file := FileAccess.open(height, FileAccess.READ)
	if file == null or file.get_length() != HEIGHT_SIZE.x * HEIGHT_SIZE.y * 4:
		return "a altitude de %s falta ou tem o tamanho errado" % info.nome
	file.close()
	# As edições do banco são blocos por cima desta base: sobre outra altitude elas não fariam sentido.
	if FileAccess.get_sha256(height) != info.id:
		return "a altitude de %s mudou desde que o mundo foi criado" % info.nome
	world = folder
	world_id = info.id
	return ""


## O mundo.json de uma pasta: {nome, id, origem...}, ou {} se não é um mundo.
static func world_info(folder: String) -> Dictionary:
	var path := WORLDS.path_join(folder).path_join(WORLD_FILE)
	if not folder.is_valid_filename() or folder in [".", ".."] or not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {}
	var info: Dictionary = json.data
	return info if info.get("formato") == 1 and info.get("nome") is String and info.get("id") is String and info.id != "" else {}


## As pastas dos outros mundos (sem o Evron).
static func worlds() -> Array:
	return Array(DirAccess.get_directories_at(WORLDS)).filter(func(f): return not ".parcial-" in f and not world_info(f).is_empty()) if DirAccess.dir_exists_absolute(WORLDS) else []


## O mundo aberto tem o que esta camada de MapLayers mostra? O Evron tem todas; se faltar um arquivo dele, o erro diz o que rodar.
static func has_layer(layer: Dictionary) -> bool:
	if world == "":
		return not layer.get("only_worlds", false)  # mapas que só os planetas gerados têm
	if layer.get("skip_worlds", false):
		return false
	match layer["kind"]:
		"altitude", "political":
			return true
		"season":
			return TEMPERATURE_FILES.values().all(func(f): return FileAccess.file_exists(directory() + f))
		"tiles":
			return FileAccess.file_exists(directory() + "tiles/" + layer["tiles"] + "/manifest.json") and FileAccess.file_exists(directory() + layer["file"])
	return FileAccess.file_exists(directory() + layer["file"]) or (layer.has("fallback") and FileAccess.file_exists(directory() + layer["fallback"]))


static func directory() -> String:
	if world != "":
		return ProjectSettings.globalize_path(WORLDS).path_join(world) + "/"
	if OS.has_feature("template"):
		return OS.get_executable_path().get_base_dir().path_join("data/evron") + "/"
	return DIR


## Os mapas foram importados? (sem eles o globo não tem o que mostrar)
static func available() -> bool:
	return FileAccess.file_exists(directory() + HEIGHT_FILE)


## Altitude em metros (FORMAT_RF), calibrada na importação: de -13.500 m a +9.103,4 m, mar em 0 m.
static func load_height() -> Image:
	var bytes := FileAccess.get_file_as_bytes(directory() + HEIGHT_FILE)
	return Image.create_from_data(HEIGHT_SIZE.x, HEIGHT_SIZE.y, false, Image.FORMAT_RF, bytes)


## Rios (tools/build_rivers.py): vetor em km (leste, norte) até a linha central do rio mais próximo (FORMAT_RGH),
## ou null se o arquivo não existe. A largura de cada rio está em rivers_width.png (load_layer).
static func load_rivers() -> Image:
	if not FileAccess.file_exists(directory() + RIVERS_FILE):
		return null
	var bytes := FileAccess.get_file_as_bytes(directory() + RIVERS_FILE)
	return Image.create_from_data(RIVERS_SIZE.x, RIVERS_SIZE.y, false, Image.FORMAT_RGH, bytes)


## Os dois mapas de temperatura (FORMAT_RF, °C) ou {} se não foram gerados (rode tools/import_maps.py).
static func load_temperature() -> Dictionary:
	var out := {}
	for key in TEMPERATURE_FILES:
		if not FileAccess.file_exists(directory() + TEMPERATURE_FILES[key]):
			return {}
		var bytes := FileAccess.get_file_as_bytes(directory() + TEMPERATURE_FILES[key])
		out[key] = Image.create_from_data(HEIGHT_SIZE.x, HEIGHT_SIZE.y, false, Image.FORMAT_RF, bytes)
	return out


## Uma camada PNG de data/evron/ (por exemplo "Satelite.png"), ou null se o arquivo não existe.
static func load_layer(file: String) -> Image:
	if world != "" and not FileAccess.file_exists(directory() + file):
		return null  # um planeta novo pode não ter todos os mapas
	return Image.load_from_file(ProjectSettings.globalize_path(directory() + file))


## Índice espacial e trechos dos rios em texels RGBA float32 (tools/build_indexed_rivers.py).
static func load_satellite_rivers() -> Image:
	var file := FileAccess.open(directory() + "rivers_indexed.rgbaf", FileAccess.READ)
	if file == null:
		return null
	var magic := file.get_32()
	var rows := file.get_32()
	const WIDTH := 1024
	if magic != 0x32525645 or rows < 512 or rows > 8192 or file.get_length() != 8 + WIDTH * rows * 16:
		push_warning("Índice dos rios inválido. Gere os dados com tools/build_indexed_rivers.py.")
		return null
	return Image.create_from_data(WIDTH, rows, false, Image.FORMAT_RGBAF, file.get_buffer(WIDTH * rows * 16))
