extends SceneTree
## Abre o Evron num mundo inventado, só na memória, para experimentar as janelas soltas: não lê nem grava o mundo, o salvamento ou as opções
## do usuário, e tudo some ao fechar. Uso: godot --path . -s tests/demo_janelas.gd

const COUNTRIES := [["Aren", "Porto Claro", 4820000], ["Belmar", "Sal-Rei", 2150000], ["Cordália", "Três Fontes", 910000], ["Dravena", "Alto Dravo", 6400000],
	["Eskar", "Eskarim", 380000], ["Fjorland", "Ponta Fria", 1275000], ["Galdur", "Forja Velha", 3300000], ["Hesper", "Vila do Poente", 0]]


func _initialize() -> void:
	_open.call_deferred()


func _open() -> void:
	root.mode = Window.MODE_MAXIMIZED
	var main := new_main()
	root.add_child(main)
	await process_frame
	seed_world(main)


## A cena principal sem nenhum arquivo do usuário, no ano 312.
static func new_main() -> Node:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.domains_db = ":memory:"
	main.save_path = ""
	main.options_path = ""
	main.backup_dir = OS.get_temp_dir().path_join("evron_demo_copias")
	main.clock.now = main.Calendar.to_seconds(312, 3, 12)
	return main


## Oito países com território, capital, população, divisões, cidades, povos e relações, e uma crônica de uns cem anos.
static func seed_world(main: Node) -> void:
	var reg = main.domains.registry
	var at: int = main.clock.now
	var ids: Array = []
	var lats := PackedFloat64Array()
	var lons := PackedFloat64Array()
	for c in COUNTRIES:
		var spot := _land(main, ids.size())
		ids.append(int(reg.Create("pais", c[0])))
		lats.append(spot.x)
		lons.append(spot.y)
		reg.AddPresence(ids[-1], reg.AddPlace(c[1], "assentamento", spot.x, spot.y, 0.0, ""), "capital", "alta")
		if c[2] > 0:
			reg.SetTotal(ids[-1], at, float(c[2]))
	main.territory.Grow(PackedInt32Array(ids), lats, lons, 0, 1600.0)
	main.territories.refresh_palette()
	_fill_world(main, ids, at)
	reg.SetWorldWorkShare(40.0)
	var day := 86400
	var year := 365 * day
	for e in [["Guerra do Sal", "Guerra", 96, 91, [0, 1], "Começou nas salinas da costa, quando Belmar dobrou a taxa do porto."], ["Tratado de Porto Claro", "Tratado", 91, 91, [0, 1], "As salinas ficam com Aren; Belmar guarda o farol."],
			["Coroação de Ilda II", "Coroação", 84, 84, [3], ""], ["Revolta dos Forjadores", "Revolta", 77, 75, [6], "Três invernos de fornos apagados."], ["Aliança do Norte", "Aliança", 70, -1, [5, 6, 3], "Vale até hoje."],
			["Fundação de Eskarim", "Fundação", 63, 63, [4], ""], ["Grande Seca", "Catástrofe", 52, 47, [2, 7], "Os poços de Três Fontes secaram no segundo ano."], ["Cerco de Alto Dravo", "Batalha", 40, 40, [3, 6], ""],
			["Casamento de Bran e Oda", "Casamento", 33, 33, [0, 2], ""], ["Guerra das Duas Pontas", "Guerra", 21, 18, [5, 7], "Ninguém ganhou."], ["Descoberta do Estreito", "Descoberta", 12, 12, [1], ""], ["Bloqueio de Hesper", "Guerra", 3, -1, [1, 7], "Os navios de Belmar fecham a baía."]]:
		var from: int = at - e[2] * year
		reg.SaveEvent({"id": 0, "title": e[0], "kind": e[1], "from": from, "to": 9223372036854775807 if e[3] < 0 else from if e[3] == e[2] else at - e[3] * year + 200 * day,
			"text": e[5], "countries": e[4].map(func(i): return ids[i])})
	main.domains.refresh_search()
	main.set_layer(main.MapLayers.LAYERS.find_custom(func(l): return l.kind == "political"))
	main.globe.focus(main.EvronGeo.dir(lats[0], lons[0]), 2.2)


## O que enche as tabelas: divisões pintadas, umas cem cidades, os povos e as relações entre os países.
static func _fill_world(main: Node, ids: Array, at: int) -> void:
	var reg = main.domains.registry
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var provinces = main.territories.layer("provincia")
	for i in ids.size():
		var mine: Array = []
		for k in i % 4 * 3 + 3:
			mine.append(int(reg.Create("provincia", _place_name(rng))))
			reg.Link(mine[-1], ids[i], "provincia_de")
			reg.SetTotal(mine[-1], at, float(rng.randi_range(20, 400) * 1000))
		provinces.Partition(main.territory, ids[i], PackedInt32Array(mine), i)
		var center: Vector3 = main.territory.Centroids()[ids[i]][0]
		if COUNTRIES[i][2] > 0:
			var capital := int(reg.PresencesOf(ids[i], at)[0].place_id)
			reg.AddEstimate(ids[i], capital, at, COUNTRIES[i][2] * 0.05, COUNTRIES[i][2] * 0.05, "alta", "")
		var made := 0
		for attempt in 4000:
			if made == i % 4 * 6 + 6:
				break
			var dir := (center + Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.3).normalized()
			if main.territory.OwnerAt(dir) != ids[i]:
				continue
			made += 1
			var ll: Vector2 = main.EvronGeo.lat_lon(dir)
			var place: int = reg.AddPlace(_place_name(rng), "assentamento", ll.x, ll.y, 0.0, "")
			reg.AddPresence(ids[i], place, "presenca", "media")
			var people := float(rng.randi_range(8, 900) * 100)
			reg.AddEstimate(ids[i], place, at, people, people, "alta", "")
	for kind in [["cultura", ["Arenesa", "Dravita", "Fjorda", "Salineira", "Galdurina"]], ["religiao", ["Culto do Farol", "Os Doze Fornos", "Fé da Maré"]], ["idioma", ["Arenês", "Dravo", "Fjordês"]]]:
		main.territories.layer(kind[0]).FillLand(PackedInt32Array(kind[1].map(func(n): return int(reg.Create(kind[0], n)))), 3)
	var codes: Array = reg.DiplomacyTypes().map(func(d): return d.code)
	for pair in [[0, 1, 0], [0, 2, 1], [0, 3, 2], [0, 4, 0], [0, 5, 3], [1, 2, 1], [3, 5, 0], [5, 6, 0], [6, 7, 2], [1, 7, 1]]:
		reg.SetDiplomacy(ids[pair[0]], ids[pair[1]], codes[pair[2] % codes.size()], at)


static func _place_name(rng: RandomNumberGenerator) -> String:
	var pick := func(list: Array) -> String: return list[rng.randi() % list.size()]
	return pick.call(["Al", "Bre", "Cor", "Dal", "Es", "Fen", "Gor", "Ira", "Lu", "Mor", "Nar", "Os", "Pal", "Ran", "Sol", "Tor", "Ul", "Var"]) \
		+ pick.call(["ba", "di", "ga", "le", "mi", "no", "ra", "se", "ta", "vi"]) + pick.call(["ar", "dor", "en", "is", "lha", "mar", "nte", "ra", "ria", "ssa", "th", "via"])


## Um lugar em terra firme, sempre os mesmos, longe dos já escolhidos: o i-ésimo.
static func _land(main: Node, i: int) -> Vector2:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var found: Array = []
	while found.size() <= i:
		var ll := Vector2(rng.randf_range(-50, 55), rng.randf_range(-180, 180))
		var dir: Vector3 = main.EvronGeo.dir(ll.x, ll.y)
		var height: float = main.terrain.HeightAt(dir)
		if height > 60.0 and height < 1200.0 and found.all(func(o): return o[0].angle_to(dir) > 0.16) and (found.is_empty() or found[0][0].angle_to(dir) < 0.75):
			found.append([dir, ll])
	return found[i][1]
