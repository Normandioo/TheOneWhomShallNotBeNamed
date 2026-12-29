extends SceneTree
## As jazidas de um planeta já gerado, num arquivo à parte (não muda o mundo):
##   godot --headless --path . -s tools/gerar_jazidas.gd -- <pasta do mundo> <arquivo.json>

const Writer = preload("res://scripts/world/planet_writer.gd")


func _initialize() -> void:
	var why := _run(OS.get_cmdline_user_args())
	if why != "":
		push_error(why)
	quit(0 if why == "" else 1)


func _run(args: PackedStringArray) -> String:
	if args.size() != 2:
		return "uso: <pasta do mundo> <arquivo.json>"
	var orphans: String = load("res://scripts/world/PlanetGenerator.cs").new().CheckMinerals()
	if orphans != "":
		return "minerais sem jazida ou fora do catálogo: " + orphans
	var start := Time.get_ticks_msec()
	var first := Writer.minerals(args[0])
	if first[1] != "":
		return first[1]
	if first != Writer.minerals(args[0]):  # o mesmo mundo tem de dar as mesmas jazidas
		return "o gerador deu resultados diferentes"
	var out := FileAccess.open(args[1], FileAccess.WRITE)
	if out == null or not out.store_string(first[0]):
		return "não consegui gravar " + args[1]
	print("%d jazidas, %.1f s" % [JSON.parse_string(first[0]).size(), (Time.get_ticks_msec() - start) / 2000.0])
	return ""
