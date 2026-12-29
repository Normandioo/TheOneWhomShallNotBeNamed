extends SceneTree
## Gera planetas (PlanetGenerator.cs) como mundos separados do Evron, em user://mundos/. Não toca em data/evron/.
## Rodar:  godot --headless --path . -s tools/gerar_planeta.gd -- --sementes 1,2,3 [--terra 38] [--placas 20] [--relevo 1] [--temperatura 0] [--umidade 1] [--inclinacao 23.5] [--satelite 0] [--largura 4096] [--saida pasta]
## Só refazer o clima de um mundo já gravado:  ... -- --clima <pasta do mundo>
## Com largura menor que 4096 não grava o mundo.json (é prévia: o Evron não abre).

const Maps = preload("res://scripts/data/evron_maps.gd")
const Writer = preload("res://scripts/world/planet_writer.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var option := {"sementes": "1", "terra": "38", "placas": "20", "relevo": "1", "temperatura": "0", "umidade": "1", "inclinacao": "23.5", "clima": "", "satelite": "1", "largura": str(Maps.HEIGHT_SIZE.x), "saida": Maps.WORLDS}
	for i in range(0, args.size() - 1, 2):
		option[args[i].trim_prefix("--")] = args[i + 1]
	var warm := String(option.temperatura).to_float()
	var wet := String(option.umidade).to_float()
	var tilt := String(option.inclinacao).to_float()
	if absf(warm) > 15.0 or wet < 0.3 or wet > 2.0 or tilt < 0.0 or tilt > 45.0:
		push_error("fora da faixa: temperatura −15..15, umidade 0,3..2, inclinacao 0..45")
		quit(1)
		return
	var writer := Writer.new()
	writer.satellite = option.satelite != "0"
	if option.clima != "":
		var problem := writer.climate(option.clima)
		if problem != "":
			push_error(problem)
		quit(0 if problem == "" else 1)
		return
	for text in String(option.sementes).split(","):
		var options := {"terra": String(option.terra).to_float(), "placas": String(option.placas).to_int(),
			"relevo": String(option.relevo).to_float(), "temperatura": warm, "umidade": wet, "inclinacao": tilt}
		var existing := String(option.saida).path_join(Writer.folder_name(text.to_int(), options, writer.generator.Version))
		if DirAccess.dir_exists_absolute(existing):
			print("já existe, mantido: ", existing)
			continue
		var why := writer.make(text.to_int(), options, String(option.largura).to_int(), option.saida)
		if why != "":
			push_error(why)
			quit(1)
			return
		print(writer.summary)
	quit()
