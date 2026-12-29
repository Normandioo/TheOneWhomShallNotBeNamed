extends RefCounted
## Gera um planeta e grava o mundo na pasta: a mesma gravação para o comando (tools/gerar_planeta.gd) e para a tela
## (planet_dialog.gd, numa thread).

const Maps = preload("res://scripts/data/evron_maps.gd")
const CANCELLED := "cancelado"
const MINERALS := "minerais.pendente"  # as jazidas de um planeta novo: a primeira abertura as grava no banco e apaga o arquivo
const DEFAULTS := {"terra": 38.0, "placas": 20, "relevo": 1.0, "temperatura": 0.0, "umidade": 1.0, "inclinacao": 23.5}

var generator: RefCounted = load("res://scripts/world/PlanetGenerator.cs").new()
var stage := ""    # o que está sendo feito (a tela mostra)
var summary := ""  # o resultado do último make
var folder := ""   # a pasta gravada pelo último make
var satellite := true  # montar o satélite dentro do make (a tela desliga e monta depois, com o planeta já aberto)


func cancel() -> void:
	generator.Cancelled = true


## Temperatura, chuva e Köppen de um mundo já gravado. O Clima.png vai por último: é ele que diz que o clima está completo.
## Os controles vêm do pedido (mundo novo) ou do mundo.json: refazer só o clima não pode zerá-los.
func climate(folder: String, knobs := {}) -> String:
	if knobs.is_empty():
		var saved = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(Maps.WORLD_FILE)))
		knobs = saved.get("origem", {}) if saved is Dictionary else {}
	var water := Image.load_from_file(folder.path_join("Waterbodies.png"))
	var height := FileAccess.get_file_as_bytes(folder.path_join(Maps.HEIGHT_FILE))
	if water == null or height.is_empty():
		return "faltam a altitude ou os lagos em " + folder
	water.convert(Image.FORMAT_RGB8)
	stage = "Clima"
	var climate_maker: RefCounted = load("res://scripts/world/PlanetClimate.cs").new()
	climate_maker.Warm = knobs.get("temperatura", 0.0)
	climate_maker.Wet = knobs.get("umidade", 1.0)
	climate_maker.Tilt = knobs.get("inclinacao", 23.5)
	var made: Dictionary = climate_maker.Generate(height, water.get_data())
	var size := water.get_size()
	for key in ["jan", "jul"]:
		var file := FileAccess.open(folder.path_join(Maps.TEMPERATURE_FILES[key].replace("4096x2048", "%dx%d" % [size.x, size.y])), FileAccess.WRITE)
		if file == null or not file.store_buffer(made["temp_" + key]):
			return "não consegui gravar a temperatura em " + folder
		file.close()
	var images := {}
	for map in [["Temperatura Janeiro.png", "t_jan"], ["Temperatura Julho.png", "t_jul"], ["Average Rainfall.png", "rain"],
			["January Rainfall.png", "rain_jan"], ["July Rainfall.png", "rain_jul"], ["Ventos.png", "winds"], ["Oceano.png", "ocean"],
			["ITCZ.png", "itcz"], ["STHZ.png", "sthz"], ["polar front.png", "polar"], ["Continentalism.png", "continental"],
			["Rain shadows.png", "shadow"], ["Umidade Média.png", "hum"], ["Umidade Janeiro.png", "hum_jan"], ["Umidade Julho.png", "hum_jul"]]:
		images[map[0]] = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, made[map[1]])
	var grid := mini(512, size.x)
	for map in [["Ventos vetores.png", "winds_vec", 12, Image.FORMAT_RGB8], ["Oceano vetores.png", "ocean_vec", 1, Image.FORMAT_RGB8],
			["Chuva mensal.png", "rain_months", 12, Image.FORMAT_RGB8], ["Gelo mensal.png", "ice_months", 12, Image.FORMAT_L8]]:
		images[map[0]] = Image.create_from_data(grid, grid / 2 * map[2], false, map[3], made[map[1]])
	var koppen := {"Clima.png": Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, made.koppen)}
	for group in [images, koppen]:
		var problem := _save_images(folder, group)
		if problem != "":
			return problem
	if generator.Cancelled:
		return CANCELLED
	return _geology(folder, knobs, size, height, water.get_data(), made.koppen, made.rain)


## Biomas, rochas, solos e o resto da fase 4, da altitude e do clima que o mundo já tem.
func _geology(folder: String, origin: Dictionary, size: Vector2i, height: PackedByteArray, water: PackedByteArray, koppen: PackedByteArray, rain: PackedByteArray) -> String:
	if not origin.has("semente"):
		return ""  # mundo importado de fora: sem placas para derivar as rochas
	stage = "Rochas, biomas e solos"
	var made: Dictionary = generator.Geology(int(origin.semente), int(origin.placas), float(origin.relevo), height, koppen, rain, water,
			int(origin.get("gerador", generator.Version)) >= 5)  # mundo mais antigo não tem as serras de sub-placa no relevo
	if made.is_empty():
		return "o gerador não devolveu as rochas e os biomas de " + folder
	var images := {}
	for file in made:
		images[file] = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, made[file])
	return _save_images(folder, images)


## As jazidas de um planeta gerado (JSON de PlanetGenerator.Deposits), lidas dos arquivos dele. Devolve [json, ""] ou ["", por que não deu].
static func minerals(folder: String) -> Array:
	var info = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(Maps.WORLD_FILE)))
	if not info is Dictionary or not info.get("origem", {}).has("semente"):
		return ["", "não é um planeta gerado"]
	var files := ["Clima.png", "Waterflow.png", "Waterbodies.png", "Vulcanismo.png", "Provincias geologicas.png", "Bedrock.png",
		"Soil Richness.png", "Soil Depth.png", "Soil Permeability.png"]
	var maps := []
	maps.resize(files.size())
	var group := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var image := Image.load_from_file(folder.path_join(files[i]))
		if image != null:
			image.convert(Image.FORMAT_RGB8)
			maps[i] = image.get_data(), files.size(), -1, true)
	WorkerThreadPool.wait_for_group_task_completion(group)
	for i in files.size():
		if maps[i] == null:
			return ["", "falta o mapa " + files[i]]
	var o: Dictionary = info.origem
	var made = load("res://scripts/world/PlanetGenerator.cs").new().Deposits(int(o.semente), float(o.terra), int(o.placas), float(o.relevo),
		FileAccess.get_file_as_bytes(folder.path_join(Maps.HEIGHT_FILE)), maps[0], maps[1], maps[2], maps[3], maps[4], maps[5], maps[6], maps[7], maps[8], int(o.gerador) >= 5)
	return [made, ""] if made is String else ["", "o gerador de jazidas falhou (veja o log)"]


## Grava as imagens (arquivo -> Image) ao mesmo tempo: comprimir um PNG de 4K leva perto de um segundo.
func _save_images(folder: String, images: Dictionary) -> String:
	var files := images.keys()
	var results := []
	results.resize(files.size())
	var png: RefCounted = load("res://scripts/world/PlanetSatellite.cs").new()  # bem mais rápido que o save_png
	var group := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var image: Image = images[files[i]]
		var channels := 1 if image.get_format() == Image.FORMAT_L8 else 3
		results[i] = png.TrySavePng(folder.path_join(files[i]), image.get_data(), image.get_width(), image.get_height(), channels),
		files.size(), -1, true)  # prioridade alta: a baixa usa só parte dos núcleos
	WorkerThreadPool.wait_for_group_task_completion(group)
	for i in files.size():
		if not results[i]:
			return "não consegui gravar %s em %s" % [files[i], folder]
	return ""


## O nome da pasta de um planeta: outra versão ou outro clima, outro mundo.
static func folder_name(seed_value: int, options: Dictionary, version: int) -> String:
	var knobs := [float(options.temperatura), float(options.umidade), float(options.inclinacao)]
	return "semente-%d-v%d%s" % [seed_value, version, "" if knobs == [0.0, 1.0, 23.5] else "-t%+g-u%g-i%g" % knobs]


## options: as chaves de DEFAULTS. name: o nome do mundo. Devolve "" (pasta em folder), CANCELLED ou o que deu errado;
## nos dois últimos casos não sobra nada na pasta de saída.
func make(seed_value: int, options: Dictionary, width: int, output: String, name := "") -> String:
	var version: int = generator.Version
	var base := output.path_join(folder_name(seed_value, options, version))
	folder = base
	var n := 2
	while DirAccess.dir_exists_absolute(folder):  # outros parâmetros com a mesma semente: nunca por cima de um mundo
		folder = "%s-%d" % [base, n]
		n += 1
	var partial := "%s.parcial-%d" % [folder, OS.get_process_id()]
	generator.Warm = options.temperatura
	generator.Wet = options.umidade
	generator.Tilt = options.inclinacao
	generator.LowPriority(true)
	var why := _write(seed_value, options, width, partial, name if name != "" else "Semente %d" % seed_value, version)
	if why == "" and satellite and width == Maps.HEIGHT_SIZE.x:
		why = _satellite(partial)
	if why == "" and generator.Cancelled:
		why = CANCELLED
	if why == "" and DirAccess.rename_absolute(partial, folder) != OK:
		why = "não consegui renomear " + partial
	if why != "":
		remove(partial)
	generator.Release()
	generator.LowPriority(false)
	return why


## Os satélites sendo montados: pasta do mundo -> PlanetSatellite. Estático: sobrevive à troca de cena.
static var satellites := {}
const PENDING := "satelite.pendente"  # na pasta até o satélite ficar pronto: fechar o programa no meio não o perde


## Começa a montar o satélite do mundo na pasta, sem esperar.
static func start_satellite(dir: String) -> void:
	FileAccess.open(dir.path_join(PENDING), FileAccess.WRITE)
	var job: RefCounted = load("res://scripts/world/PlanetSatellite.cs").new()
	job.Start(dir)
	satellites[dir] = job


## Os satélites que acabaram desde a última chamada: [[pasta, deu certo]].
static func finished_satellites() -> Array:
	var done := []
	for dir in satellites.keys():
		if satellites[dir].Done:
			done.append([dir, satellites[dir].Ok])
			DirAccess.remove_absolute(dir.path_join(PENDING))  # falhou também: não repetir a cada abertura
			satellites.erase(dir)
	return done


## O programa está fechando: parar e largar os arquivos (o que ficou pendente recomeça na próxima abertura).
static func cancel_satellites() -> void:
	for job in satellites.values():
		job.Cancel()
	satellites.clear()


## O satélite dentro do make (o comando em lote): espera acabar, e cancelar interrompe.
func _satellite(partial: String) -> String:
	stage = "Satélite"
	start_satellite(partial)
	while satellites.has(partial):
		if generator.Cancelled:
			satellites[partial].Cancel()
			satellites.erase(partial)
			return CANCELLED
		finished_satellites()
		OS.delay_msec(100)
	return ""


static func remove(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


func _write(seed_value: int, options: Dictionary, width: int, partial: String, name: String, version: int) -> String:
	var start := Time.get_ticks_msec()
	stage = "Relevo, erosão e rios"
	var made: Dictionary = generator.Generate(seed_value, options.terra, options.placas, options.relevo, width)
	if generator.Cancelled:
		return CANCELLED
	var bytes: PackedByteArray = made.get("height", PackedByteArray())
	if bytes.size() != width * width / 2 * 4:
		return "o gerador não devolveu a altitude (semente %d)" % seed_value
	# Monta ao lado e renomeia no fim: uma queda no meio não deixa um mundo pela metade.
	DirAccess.make_dir_recursive_absolute(partial)
	stage = "Gravando relevo e águas"
	var file := FileAccess.open(partial.path_join(Maps.HEIGHT_FILE), FileAccess.WRITE)
	if file == null or not file.store_buffer(bytes):
		return "não consegui gravar a altitude em " + partial
	file.close()
	var images := {}
	for map in [["Landmask.png", "land", Image.FORMAT_L8], ["Waterflow.png", "flow", Image.FORMAT_RGB8], ["Waterbodies.png", "water", Image.FORMAT_RGB8]]:
		images[map[0]] = Image.create_from_data(width, width / 2, false, map[2], made[map[1]])
	var problem := _save_images(partial, images)
	if problem != "":
		return problem
	var rivers := FileAccess.open(partial.path_join("rivers_indexed.rgbaf"), FileAccess.WRITE)
	if rivers == null or not rivers.store_buffer(made.rivers):
		return "não consegui gravar os rios em " + partial
	rivers.close()
	var origin := {"gerador": version, "semente": seed_value}
	origin.merge(options)
	var why := climate(partial, origin)
	if why != "":
		return why
	if width == Maps.HEIGHT_SIZE.x:
		var info := {"formato": 1, "nome": name, "id": FileAccess.get_sha256(partial.path_join(Maps.HEIGHT_FILE)),
			"origem": origin, "criado_em": int(Time.get_unix_time_from_system())}
		var json := FileAccess.open(partial.path_join(Maps.WORLD_FILE), FileAccess.WRITE)
		if json == null or not json.store_string(JSON.stringify(info, " ")):
			return "não consegui gravar o mundo.json em " + partial
		json.close()
		stage = "Minerais"
		var found := minerals(partial)
		if found[1] != "":
			return found[1]
		var pending := FileAccess.open(partial.path_join(MINERALS), FileAccess.WRITE)
		if pending == null or not pending.store_string(found[0]):
			return "não consegui gravar os minerais em " + partial
		pending.close()
	summary = "semente %d: %.1f s, área no mar/terra %.6f, subidas %d, Hack %.2f, lagos %d -> %s" % [seed_value, (Time.get_ticks_msec() - start) / 1000.0, made.balance, made.uphill, made.hack, made.lakes, folder]
	return ""
