extends "res://tests/test_suite.gd"
## O mundo como pasta portátil (Evron.world): exportar, conferir, recusar uma pasta alterada e importar em outro lugar (aceite 12).
## Também a ferramenta de unir territórios. As linhas "ERROR" de recusas são esperadas.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")


func run() -> void:
	var base := out_dir.path_join("world_file_suite_" + str(Time.get_ticks_usec()))
	var world := base.path_join("Teste.world")
	var src := base.path_join("origem.db")
	var dst := base.path_join("destino.db")
	var clock := base.path_join("relogio.json")
	DirAccess.make_dir_recursive_absolute(base)
	for f in [src, dst, dst + ".antes-importacao", clock, world.path_join("world.sqlite"), world.path_join("manifest.json"), world.path_join("clock.json")]:
		DirAccess.remove_absolute(f)
	var f := FileAccess.open(clock, FileAccess.WRITE)
	f.store_string("{\"t\": 42}")
	f.close()

	var terrain = load("res://scripts/world/Terrain.cs").new()
	terrain.Setup(Image.create(258, 129, false, Image.FORMAT_RF))
	var layer = load("res://scripts/world/Territory.cs").new()
	layer.Setup(terrain)
	var reg = load("res://scripts/world/Registry.cs").new()
	reg.Open(src)
	var a: int = reg.Create("pais", "Aren")
	var b: int = reg.Create("pais", "Dravia")
	layer.Begin()
	layer.Dab(EvronGeo.dir(0, 0), 1500, a, false, -1)
	layer.End()
	layer.Begin()
	layer.Dab(EvronGeo.dir(0, 40), 900, b, false, -1)
	layer.End()

	# Unir: o território de Dravia passa para Aren; desfazer volta.
	var before_b: int = layer.Pixels(b)
	var merged = layer.ReplaceOwner(b, a)
	if merged == null or layer.Pixels(b) != 0 or layer.Pixels(a) == 0:
		return fail("unir passa todo o território de um para o outro")
	merged.Undo()
	if layer.Pixels(b) != before_b:
		return fail("desfazer a união volta o território")
	ok("unir territórios e desfazer")

	# O último pixel verifica também um bloco parcial na borda da grade.
	var edited_pixel: int = terrain.Size.x * terrain.Size.y - 1
	terrain.SetH(edited_pixel, 123.5)
	terrain.SetRiver(edited_pixel, 0.5)
	if not reg.SaveTerrain(terrain, 0):
		return fail("salvar relevo e rios no banco da origem")
	reg.SaveTerritory(layer)
	var why: String = reg.ExportWorld(world, clock, "")
	if why != "" or not FileAccess.file_exists(world.path_join("manifest.json")) or FileAccess.file_exists(world.path_join("world.sqlite.tmp")):
		return fail("exportar cria a pasta com banco, relógio e manifesto: " + why)
	var first_manifest := FileAccess.get_file_as_bytes(world.path_join("manifest.json"))
	if reg.ExportWorld(world, "", "") == "" or FileAccess.get_file_as_bytes(world.path_join("manifest.json")) != first_manifest:
		return fail("uma segunda exportação no mesmo caminho deve preservar a primeira")
	reg.Close()
	if reg.CheckWorld(world) != "":
		return fail("a pasta exportada confere: " + reg.CheckWorld(world))
	ok("exportar: world.sqlite, clock.json e manifest.json com hashes")

	# Um mundo só entra sobre o planeta em que foi feito, nos dois sentidos.
	reg.WorldBase = "outro-planeta"
	if reg.CheckWorld(world) == "" or reg.ImportWorld(world, dst, "") == "" or FileAccess.file_exists(dst):
		return fail("o mundo de Evron não pode ser importado em outro planeta")
	var foreign := base.path_join("Outro.world")
	reg.Open(src)
	if reg.ExportWorld(foreign, "", "") != "" or reg.CheckWorld(foreign) != "":
		return fail("o mundo de outro planeta confere no próprio planeta")
	reg.Close()
	reg.WorldBase = ""
	if reg.CheckWorld(foreign) == "":
		return fail("o mundo de outro planeta não pode ser importado no Evron")
	ok("importar sobre outro planeta é recusado")

	# Uma pasta alterada é recusada antes de mexer em qualquer coisa.
	var g := FileAccess.open(world.path_join("clock.json"), FileAccess.WRITE)
	g.store_string("{\"t\": 99}")
	g.close()
	if reg.CheckWorld(world) == "" or reg.ImportWorld(world, dst, "") == "" or FileAccess.file_exists(dst):
		return fail("clock.json alterado: a pasta é recusada e nada é importado")
	var h := FileAccess.open(world.path_join("clock.json"), FileAccess.WRITE)
	h.store_string("{\"t\": 42}")
	h.close()
	if reg.CheckWorld(base) == "":
		return fail("pasta sem manifesto é recusada")
	ok("pasta alterada ou sem manifesto é recusada sem importar nada")

	# Um planeta vai com os mapas e entra como mundo novo, sem o banco nem arquivos estranhos da pasta.
	var maps := base.path_join("planeta")
	DirAccess.make_dir_recursive_absolute(maps)
	for file in [["height_4096x2048.f32", "altitude"], ["mundo.json", "{}"], ["Clima.png", "png"], ["evron_world.db", "banco"], ["nota.txt", "x"]]:
		var out := FileAccess.open(maps.path_join(file[0]), FileAccess.WRITE)
		out.store_string(file[1])
		out.close()
	reg.WorldBase = FileAccess.get_sha256(maps.path_join("height_4096x2048.f32"))
	reg.Open(src)
	var planet := base.path_join("Planeta.world")
	if reg.ExportWorld(planet, "", maps) != "" or not reg.IsPlanetWorld(planet) or FileAccess.file_exists(planet.path_join("maps/nota.txt")) \
			or FileAccess.file_exists(planet.path_join("maps/evron_world.db")):
		return fail("exportar o planeta leva os mapas e só eles")
	reg.Close()
	reg.WorldBase = ""  # quem importa está em outro planeta
	var worlds := base.path_join("mundos")
	var first: Dictionary = reg.ImportPlanet(planet, worlds)
	var second: Dictionary = reg.ImportPlanet(planet, worlds)
	if not first.has("folder") or not second.has("folder") or first.folder == second.folder \
			or not FileAccess.file_exists(worlds.path_join(first.folder).path_join("evron_world.db")) \
			or FileAccess.get_file_as_string(worlds.path_join(second.folder).path_join("Clima.png")) != "png":
		return fail("importar o planeta cria um mundo novo a cada vez")
	var broken := FileAccess.open(planet.path_join("maps/Clima.png"), FileAccess.WRITE)
	broken.store_string("outro")
	broken.close()
	if not reg.ImportPlanet(planet, worlds).has("why") or DirAccess.get_directories_at(worlds).size() != 2:
		return fail("um mapa alterado é recusado sem deixar pasta")
	ok("planeta exportado com os mapas e importado como mundo novo")

	# Importar em outro lugar: o banco anterior fica guardado, o mundo volta igual.
	var other = load("res://scripts/world/Registry.cs").new()
	other.Open(dst)
	other.Create("pais", "Mundo que será trocado")
	other.Close()
	var dst_clock := base.path_join("relogio_destino.json")
	DirAccess.remove_absolute(dst_clock)
	var old_db := FileAccess.get_file_as_bytes(dst)
	if other.ImportWorld(world, dst, base) == "" or FileAccess.get_file_as_bytes(dst) != old_db:
		return fail("falha ao preparar o relógio não pode substituir o banco")
	if other.ImportWorld(world, dst, dst_clock) != "" or not FileAccess.file_exists(dst + ".antes-importacao"):
		return fail("importar troca o banco e guarda o anterior")
	if FileAccess.get_file_as_string(dst_clock) != "{\"t\": 42}":
		return fail("importar traz o relógio")
	other.Open(dst)
	var back = load("res://scripts/world/Territory.cs").new()
	back.Setup(terrain)
	if other.Name(a) != "Aren" or not other.LoadTerritory(back) or back.Pack() != layer.Pack():
		return fail("o mundo importado tem os cadastros e o território")
	var recovered = load("res://scripts/world/Terrain.cs").new()
	recovered.Setup(Image.create(terrain.Size.x, terrain.Size.y, false, Image.FORMAT_RF))
	if not other.LoadTerrain(recovered) or recovered.GetH(edited_pixel) != 123.5 or recovered.GetRiver(edited_pixel) != terrain.GetRiver(edited_pixel) or recovered.GetH(0) != 0.0:
		return fail("o mundo importado deve restaurar a altitude e os rios editados")
	var no_clock := base.path_join("sem-relogio.world")
	if other.ExportWorld(no_clock, "", "") != "":
		return fail("exportar um mundo sem relógio deve funcionar")
	other.Close()
	var unexpected := no_clock.path_join("clock.json")
	var unlisted := FileAccess.open(unexpected, FileAccess.WRITE)
	unlisted.store_string("{}")
	unlisted.close()
	if other.CheckWorld(no_clock) == "" or other.ImportWorld(no_clock, dst, dst_clock) == "":
		return fail("um relógio fora do manifesto deve ser recusado")
	DirAccess.remove_absolute(unexpected)
	DirAccess.copy_absolute(dst_clock, dst_clock + ".bak")
	if other.ImportWorld(no_clock, dst, dst_clock) != "" or FileAccess.file_exists(dst_clock) or FileAccess.file_exists(dst_clock + ".bak"):
		return fail("importar sem relógio não pode herdar o relógio ou o fallback do mundo anterior")
	ok("importar: cadastros, território e relógio iguais; o mundo anterior fica como .antes-importacao")
