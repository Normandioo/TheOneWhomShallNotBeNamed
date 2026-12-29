extends "res://tests/test_suite.gd"
## O globo na tela: camadas e legenda, a entrada do mouse pelo caminho de verdade, o clique que acerta lat/lon
## e a leitura do cursor. Salva capturas das camadas principais.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const MapLayers = preload("res://scripts/ui/map_layers.gd")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")

var CENTER := Vector2.ZERO  # o centro da janela (a de referência é 1920 × 1080): definido em run()


func run() -> void:
	CENTER = tree.root.get_visible_rect().size * 0.5
	var cam = main.globe.camera
	cam.look_at_dir(EvronGeo.dir(20.0, 0.0), 3.0)
	await save("1_satelite")
	cam.look_at_dir(EvronGeo.dir(-24.0, -118.0), 1.35)  # rio grande atravessando um deserto
	await save("1_satelite_rio")

	# Cor natural (natural.png, 8K com mipmaps): longe, média distância e perto (detalhe procedural do shader).
	for i in MapLayers.LAYERS.size():
		if MapLayers.LAYERS[i]["kind"] == "natural":
			main.set_layer(i)
	var tex: Texture2D = main.material.material.get_shader_parameter("layer_linear")
	var base_width := 4096 if main.globe.tiles.name_id == "natural" else 8192
	if main.material.layer_file != "natural.png" or tex.get_width() != base_width or not tex.get_image().has_mipmaps():
		return fail("a cor natural deveria estar em %d px com mipmaps: %s %d" % [base_width, main.material.layer_file, tex.get_width()])
	cam.look_at_dir(EvronGeo.dir(20.0, 0.0), 3.0)
	await save("1_natural")
	cam.look_at_dir(EvronGeo.dir(-24.0, -118.0), 1.35)
	await save("1_natural_rio")
	cam.look_at_dir(EvronGeo.dir(80.0, 0.0), 2.2)  # gelo marinho: borda irregular, não um círculo
	await save("1_natural_polo")
	cam.look_at_dir(EvronGeo.dir(-12.5, -123.5), 1.04)  # cordilheira de ~8 km
	await save("1_natural_perto")
	cam.look_at_dir(EvronGeo.dir(-12.5, -123.5), 1.004)
	await save("1_natural_rente")
	if not main.material.material.get_shader_parameter("rivers_on"):
		return fail("os rios (tools/build_rivers.py) deveriam estar carregados na cor natural")
	cam.look_at_dir(EvronGeo.dir(-26.17, -117.22), 1.03)  # o rio grande do deserto: ~2,8 km de largura
	await save("1_natural_rio_perto")
	cam.look_at_dir(EvronGeo.dir(-26.17, -117.22), 1.003)
	await save("1_natural_rio_rente")
	ok("cor natural em 8K com mipmaps, rios com largura em metros")

	# Trocar de camada muda o material e a legenda.
	for want in ["Altitude (calibrada)", "Temperatura — janeiro", "Biomas"]:
		var i := _layer_index(want)
		main.set_layer(i)
		if main.legend._title.text != MapLayers.LAYERS[i]["title"]:
			return fail("a legenda deveria mostrar %s" % MapLayers.LAYERS[i]["title"])
		await save("2_" + want.get_slice(" ", 0).to_lower())
	if main.material.layer_file != "BiomasGleba.png":
		return fail("o material deveria estar com BiomasGleba.png, está com %s" % main.material.layer_file)
	ok("camadas: altitude, temperatura e biomas, com legenda")

	# As opções das sobreposições: a legenda liga e desliga; "Rios em destaque" liga o global do shader e solta os rios ao desligar.
	var panel = main.domains.presence_panel
	main.mode_rail.show()  # a legenda acompanha a janela Mapas
	panel.legend_check.button_pressed = false
	if main.legend.visible:
		return fail("com a opção desligada a legenda deveria sumir")
	panel.legend_check.button_pressed = true
	if not main.legend.visible:
		return fail("com a opção ligada a legenda deveria voltar")
	if FileAccess.file_exists(EvronMaps.directory() + "rivers_indexed.rgbaf"):
		panel.rivers_check.button_pressed = true
		if not main.material._river_highlight or main.material._satellite_river_atlas == null:
			return fail("Rios em destaque deveria carregar os rios")
		panel.rivers_check.button_pressed = false
		if main.material._river_highlight or main.material._satellite_river_atlas != null:
			return fail("desligar Rios em destaque deveria soltar os rios")
	ok("sobreposições: legenda do mapa e rios em destaque ligam e desligam")

	# Roda do mouse aproxima e afasta; arrastar gira sem fixar ponto.
	var d0: float = cam.target_dist
	await send(wheel(MOUSE_BUTTON_WHEEL_UP))
	if cam.target_dist >= d0:
		return fail("a roda para cima deveria aproximar")
	await send(wheel(MOUSE_BUTTON_WHEEL_DOWN))
	main.select(Vector3.ZERO)
	var yaw0: float = cam.yaw
	await send(button(MOUSE_BUTTON_LEFT, true, CENTER))
	await send(motion(CENTER + Vector2(60, 0), Vector2(60, 0)))
	await send(button(MOUSE_BUTTON_LEFT, false, CENTER + Vector2(60, 0)))
	if cam.yaw == yaw0 or main.selected_dir != Vector3.ZERO:
		return fail("arrastar deveria girar a câmera sem fixar um ponto")
	ok("mouse: roda aproxima e afasta, arrastar gira")

	# O clique no centro cai no ponto que a câmera olha, inclusive perto do limite de longitude e do polo.
	for ref in [[20.0, 0.0], [-35.0, 179.5], [70.0, -120.0]]:
		cam.look_at_dir(EvronGeo.dir(ref[0], ref[1]), 2.0)
		await frames(2)
		await send(button(MOUSE_BUTTON_LEFT, true, CENTER))
		await send(button(MOUSE_BUTTON_LEFT, false, CENTER))
		var ll := EvronGeo.lat_lon(main.selected_dir)
		if absf(ll.x - ref[0]) > 0.3 or absf(wrapf(ll.y - ref[1], -180.0, 180.0)) > 0.3:
			return fail("clique no centro olhando %s deveria dar o mesmo ponto, deu %s" % [ref, ll])
	ok("o clique acerta lat/lon (inclusive em 179,5° e a 70°N)")

	# Cursor: passar o mouse mostra lat/lon e altitude; fora do planeta avisa.
	cam.look_at_dir(EvronGeo.dir(20.0, 0.0), 3.0)
	await frames(2)
	await send(motion(CENTER, Vector2(1, 0)))
	var text: String = main.status_bar._cursor.text
	if not text.contains("Lat 20,") or not text.contains("Altitude"):
		return fail("o cursor no centro deveria mostrar lat 20° e a altitude: %s" % text)
	await send(motion(Vector2(tree.root.size.x - 8.0, tree.root.size.y * 0.45), Vector2(1, 0)))  # fora do planeta e dos painéis (o bloco do tempo ocupa o canto de cima)
	if main.status_bar._cursor.text != "Fora do planeta.":
		return fail("o canto da tela está fora do planeta: %s" % main.status_bar._cursor.text)
	ok("cursor: lat/lon e altitude sob o mouse")

	if not await test_camera() or not test_relief_bed() or not test_relief_chunks():
		return

	# De perto: a câmera chega a poucos km do chão sem atravessar o planeta.
	main.set_layer(0)
	cam.look_at_dir(EvronGeo.dir(10.0, 30.0), 1.01)
	await save("3_perto")
	if main.globe.camera_altitude_km() > 100.0:
		return fail("a 1,01 raio a câmera deveria estar a ~64 km do chão")
	ok("vista de perto a %.0f km do chão" % main.globe.camera_altitude_km())


func _layer_index(menu: String) -> int:
	for i in MapLayers.LAYERS.size():
		if MapLayers.LAYERS[i]["menu"] == menu:
			return i
	return -1


## O chão do centro acompanha o arraste; o botão direito gira em volta do ponto do centro, que não sai do lugar, com a cena seguindo
## o mouse; a rosa volta ao norte; e a câmera desce até perto do chão sem entrar nele.
func test_camera() -> bool:
	var globe = main.globe
	var cam = globe.camera
	var center: Vector2 = tree.root.get_visible_rect().size / 2.0
	var top := Vector3.ZERO  # o ponto mais alto: o caso mais difícil
	for lat in range(-60, 61, 3):
		for lon in range(-180, 180, 3):
			var d := EvronGeo.dir(lat, lon)
			if top == Vector3.ZERO or globe.height_at.call(d) > globe.height_at.call(top):
				top = d
	for index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
		cam.look_at_dir(top, 1.3)
		cam.handle_input(button(index, true, center))
		cam.handle_input(motion(center + Vector2(40, 30), Vector2(40, 30)))
		cam.advance(0.0)
		cam.handle_input(button(index, false, center + Vector2(40, 30)))
		var off: float = cam.cam.unproject_position(top * cam.radius).distance_to(center + Vector2(40, 30))
		if off > 3.0:
			fail("o chão do centro deveria acompanhar o arraste: ficou a %.1f px" % off)
			return false
	globe.set_relief(15.0)
	cam.look_at_dir(top, 1.2)
	var near: Vector3 = globe.pick(center + Vector2(0, 120))  # um ponto entre a câmera e o centro
	var before: float = cam.lean()
	cam.handle_input(button(MOUSE_BUTTON_RIGHT, true, center))
	cam.handle_input(motion(center + Vector2(60, -40), Vector2(60, -40)))
	cam.handle_input(button(MOUSE_BUTTON_RIGHT, false, center + Vector2(60, -40)))
	cam.snap()
	if cam.cam.unproject_position(top * cam._ground_at(top)).distance_to(center) > 2.0:
		fail("girar a vista não deveria tirar o ponto do centro")
		return false
	if cam.cam.unproject_position(near * cam._ground_at(near)).x <= center.x + 5.0 or cam.lean() <= before:
		fail("a cena deveria acompanhar o mouse: para a direita, o chão mais perto vai para a direita; para cima, a vista se deita")
		return false
	# Girada, o chão ainda acompanha o arraste, e o zoom não muda o ângulo.
	cam.handle_input(button(MOUSE_BUTTON_LEFT, true, center))
	cam.handle_input(motion(center + Vector2(30, 0), Vector2(30, 0)))
	cam.handle_input(button(MOUSE_BUTTON_LEFT, false, center + Vector2(30, 0)))
	cam.advance(0.0)
	var moved: Vector2 = cam.cam.unproject_position(top * cam._ground_at(top)) - center
	if moved.x < 20.0 or absf(moved.y) > 12.0:
		fail("com a vista girada o arraste deveria seguir o mouse: %s" % moved)
		return false
	var angle: float = cam.lean()
	cam.look_at_dir(top, 1.0)
	if not is_equal_approx(cam.lean(), angle) or globe.camera_altitude_km() > 20.0:
		fail("aproximar deveria manter o ângulo e chegar perto do chão: %.0f km" % globe.camera_altitude_km())
		return false
	# A rosa dos ventos: a letra põe aquele lado em cima, o centro volta ao norte.
	var rose = main.compass
	rose._gui_input(button(MOUSE_BUTTON_LEFT, true, rose.size / 2.0 + rose._place(PI / 2.0, rose.RING)))
	cam.snap()
	if absf(wrapf(cam.heading + PI / 2.0, -PI, PI)) > 0.01:
		fail("clicar no L deveria pôr o leste em cima")
		return false
	rose._gui_input(button(MOUSE_BUTTON_LEFT, true, rose.size / 2.0))
	cam.snap()
	if cam.heading != 0.0 or cam.lean() != 0.0:
		fail("o centro da rosa deveria voltar ao norte, olhando de cima")
		return false
	cam.tilt_to = cam.FLATTEST
	for i in 200:  # rente ao chão, andando em volta do pico: nunca dentro da terra
		cam.look_at_dir(top.rotated(top.cross(Vector3.UP).normalized(), i * 0.0005).rotated(top, i * 0.4), 1.0)
		var at: Vector3 = cam.cam.global_position
		if at.length() <= cam.radius * globe._lift(at):
			fail("a câmera entrou no chão")
			return false
	globe.set_relief(0.0)
	ok("câmera: o chão acompanha o arraste, a vista gira em volta do centro e não entra na serra")
	return true


## Relevo 3D: um rio desenhado por cima de um morro. O chão sob ele tem de só descer, e o resto fica como está.
func test_relief_bed() -> bool:
	const CELLS := 1024 * 512
	var heights := Image.create(64, 32, false, Image.FORMAT_RF)
	for y in 32:
		for x in 64:
			heights.set_pixel(x, y, Color(500.0 - 10.0 * absf(x - 20) if x < 30 else -100.0, 0, 0))  # o pico em x = 20; mar de x = 30 em diante
	var water := Image.create(64, 32, false, Image.FORMAT_RGB8)
	var atlas := PackedFloat32Array()
	atlas.resize(4 * CELLS)
	for x in range(10, 30):
		atlas.append_array([(x + 0.5) / 64.0, 16.5 / 32.0, 1.0 / 64.0, 0.0, 1.0, 1.0, 0.0, 0.0])
	var file := PackedByteArray()
	file.resize(8)
	file.append_array(atlas.to_byte_array())
	var bed = load("res://scripts/view/ReliefBed.cs").new()
	bed.Build(heights, file, water)
	var last := INF
	for x in range(10, 30):
		var ground: float = heights.get_pixel(x, 16).r + bed.At(x, 16)
		if ground > last + 0.01:
			fail("o chão sob o rio sobe em x = %d: %.1f m depois de %.1f m" % [x, ground, last])
			return false
		last = ground
	if absf(bed.At(20, 4)) > 0.01:
		fail("o relevo longe do rio não deveria mudar")
		return false
	if heights.get_pixel(29, 4).r + bed.At(29, 4) > 40.01 or absf(bed.At(28, 4)) > 0.01:
		fail("só a terra encostada no mar deveria descer até quase o nível dele")
		return false
	ok("o chão sob os rios só desce no relevo 3D e a terra na beira do mar fica baixa")
	return true


## Os pedaços do relevo 3D: cobrem o planeta uma vez só, e a serra fica mais fina que o mar.
func test_relief_chunks() -> bool:
	var heights := Image.create(1024, 512, false, Image.FORMAT_RF)
	heights.fill(Color(-100.0, 0, 0))
	for y in range(200, 300):
		for x in range(500, 600):
			heights.set_pixel(x, y, Color(3000.0 if (x / 3 + y / 3) % 2 == 0 else 100.0, 0, 0))
	var chunks = load("res://scripts/view/ReliefChunks.cs").new()
	chunks.Setup(ShaderMaterial.new(), 6.371, PackedByteArray(), null)
	chunks.SetHeights(heights)
	var chosen: Array = chunks.ChooseAll(Vector3(0, 0, 7.0), 15.0)
	chunks.free()
	var seen := {}
	var finest_land := 99
	var coarsest := 0
	for v: Vector3 in chosen:
		var c := Vector3i(v)
		for j in range(c.y / 16, c.y / 16 + c.z):
			for i in range(c.x / 16, c.x / 16 + c.z):
				if seen.has(Vector2i(i, j)):
					fail("dois pedaços do relevo cobrem o mesmo lugar")
					return false
				seen[Vector2i(i, j)] = true
		if c.x >= 500 and c.x < 600 and c.y >= 200 and c.y < 300:
			finest_land = mini(finest_land, c.z)
		coarsest = maxi(coarsest, c.z)
	if seen.size() != 64 * 32:
		fail("os pedaços do relevo deixam buraco: %d de %d" % [seen.size(), 64 * 32])
		return false
	if finest_land != 1 or coarsest != 2:
		fail("a serra devia ficar fina (passo %d) e o mar grosso (passo %d)" % [finest_land, coarsest])
		return false
	ok("o relevo 3D cobre o planeta uma vez, com a serra mais fina que o mar")
	return true
