extends "res://tests/test_suite.gd"
## O alto da tela e as janelas soltas: o menu, a ficha em resumo com uma janela por página, várias janelas abertas, números e avisos.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const MapLayers = preload("res://scripts/ui/map_layers.gd")


func run() -> void:
	var hub = main.domains
	var reg = hub.registry
	var sheet = hub.sheet
	var windows = main.windows
	var top = main.top_hud
	await frames(3)
	windows.press_page("ficha")
	if windows.window_open() or top.window_buttons.values().any(func(b): return b.disabled or b.text == ""):
		return fail("sem seleção o mapa abre livre, sem ficha para abrir, e o menu do mundo tem todos os nomes")
	ok("sem seleção: nenhuma janela, e o menu do mundo inteiro ligado")

	var aren: int = reg.Create("pais", "Aren")
	var province: int = reg.Create("provincia", "Alta Aren")
	reg.Link(province, aren, "provincia_de")
	hub.open(aren)
	await frames(2)
	var summary := func(line: String) -> String: return sheet.overview.lines[line].fold.tooltip_text
	if not sheet.visible or windows.bars["sheet"]._title.text != "Aren":
		return fail("abrir um país mostra a ficha com o nome dele: %s" % windows.bars["sheet"]._title.text)
	if summary.call("População") != "sem total" or not summary.call("Território").contains("1 divisão"):
		return fail("os números da ficha: %s, %s" % [summary.call("População"), summary.call("Território")])
	var warnings := func() -> Array: return windows.alerts.get_children().map(func(b): return b.text)
	for text in ["1 divisão sem território", "Sem população total", "Sem território pintado"]:
		if not warnings.call().has(text):
			return fail("os avisos do país: %s" % [warnings.call()])
	ok("a ficha mostra o país, os números e os avisos")

	sheet.overview.lines["População"].open.pressed.emit()
	if not sheet.visible or sheet.active_page() != "População" or not windows.bars["sheet_População"]._title.text.begins_with("Aren"):
		return fail("o botão da linha abre a janela População, com o país no título: %s" % sheet.active_page())
	sheet.total_set.emit("5000")
	await frames(2)
	if summary.call("População") == "sem total" or warnings.call().has("Sem população total"):
		return fail("definir o total atualiza a ficha e tira o aviso")
	windows.press_page("populacao")
	if sheet.is_page_open("População") or not sheet.visible or hub.current() != aren:
		return fail("apertar de novo fecha só a janela da página")
	sheet.show_page("Povo")
	windows.bars["sheet"].close_requested.emit()
	if windows.window_open() or hub.current() != 0:
		return fail("fechar a ficha leva as janelas dela e tira a seleção")
	hub.set_time(hub.shown_t + 86400)  # o relógio andou
	hub.refresh_sheet()
	if sheet.visible:
		return fail("o relógio não pode reabrir a ficha fechada")
	ok("cada linha abre e fecha a janela dela; fechar a ficha tira a seleção")

	hub.open(aren)
	sheet.show_page("Povo")
	hub.open(province)
	if not sheet.visible or not sheet.is_page_open("Povo"):
		return fail("a janela aberta continua ao trocar de cadastro")
	sheet.set_page_open(false, "Povo")
	var search = main._dock["search"]
	var resources = main._dock["resources"]
	top.window_buttons["resources"].pressed.emit()
	windows.toggle("search")
	await frames(2)
	if not resources.visible or not sheet.visible or not search.visible:
		return fail("Recursos, a Lista geral e a ficha ficam abertos juntos")
	if not top.window_buttons["resources"].button_pressed or not top.window_buttons["search"].button_pressed or top.window_buttons["countries"].button_pressed:
		return fail("o menu marca todas as janelas abertas, e só elas")
	ok("várias janelas abertas ao mesmo tempo")
	await _windows(windows, sheet, search, resources, aren)
	if failed:
		return

	windows.close_window()
	hub.deselect()
	await frames(2)
	if windows.window_open() or hub.current() != 0 or windows.alerts.is_visible_in_tree():
		return fail("tirar a seleção volta ao mundo")
	var faith: int = reg.Create("religiao", "Via do Sol")
	hub.open(faith)
	await frames(2)
	if sheet.has_page("Povo") or not sheet.has_page("Governo") or not sheet.overview.lines.has("Relações") or sheet.overview.lines.has("Povo"):
		return fail("numa religião não há Culturas, e há Relações")
	ok("tirar a seleção; cadastros sem hierarquia têm Relações")

	# O menu abre e fecha a fileira das janelas; as abertas continuam onde estão.
	hub.open(aren)
	await frames(4)
	var window_y: float = sheet.position.y
	top.toggle_button.button_pressed = true
	await frames(3)
	if top.minimized or not top.window_buttons["search"].is_visible_in_tree():
		return fail("o botão Menu abre a fileira")
	top.toggle_button.button_pressed = false
	await frames(3)
	if not top.minimized or top.window_buttons["search"].is_visible_in_tree() or not sheet.visible or absf(sheet.position.y - window_y) > 1.0:
		return fail("o botão Menu fecha a fileira e não mexe nas janelas")
	ok("o menu abre e fecha, e as janelas ficam")

	# Pintar sem nada selecionado: primeiro o tipo; o mapa passa a mostrar esse tipo; o nome vem depois do desenho.
	hub.deselect()
	var terr = main.territories
	var card = main._dock["region_card"]
	var tapestry: int = reg.Create("cultura", "Tapeceiros")
	main.set_layer(0)  # começa no satélite: pintar leva ao mapa político do tipo
	main._start_territory()
	await frames(4)
	if not card.visible or not card.choosing or terr.drafting or terr.painting_territory or card._form.visible:
		return fail("sem seleção, antes de pintar vem só a pergunta do tipo")
	card._chips["cultura"].pressed.emit()
	await frames(4)
	if card.visible or not terr.drafting or terr.shown_kind() != "cultura" or MapLayers.LAYERS[main.layer]["kind"] != "political":
		return fail("escolhido o tipo, o pincel começa no mapa dele: %s, camada %d" % [terr.shown_kind(), main.layer])
	if terr._composed().size() != 2 or terr._composed()[1] != terr.layer("cultura") or main.mode_rail._level != "cultura":
		return fail("o mapa do rascunho de cultura mostra as culturas, e o painel de modos marca Cultura")
	terr.territory_radius = 400.0
	terr.territory_begin(EvronGeo.dir(10, 10))
	terr.territory_end()
	terr.stop_painting()
	await frames(4)
	if not card.visible or card.choosing or card._kind != "cultura" or card._title.text != "Nova cultura" or card._chip_row.visible:
		return fail("depois do desenho o cartão pede o nome, já com o tipo escolhido: %s" % card._title.text)
	card._change.pressed.emit()
	card._chips["religiao"].pressed.emit()
	if terr.shown_kind() != "religiao" or card._title.text != "Nova religião" or terr._composed()[1] != terr.layer("religiao"):
		return fail("trocar o tipo no cartão troca o mapa junto")
	card.discard_requested.emit()
	if terr.drafting or card.visible or reg.Count("religiao") != 1:
		return fail("descartar não cria nada")
	main._start_territory()
	card._discard.pressed.emit()  # Cancelar, na pergunta
	if card.visible or terr.drafting:
		return fail("cancelar a pergunta não começa pintura")
	ok("pintar sem seleção: o tipo vem antes, o mapa mostra esse tipo, o nome vem depois; dá para trocar e cancelar")

	# Pintando uma província, cada província aparece na própria cor (e não na do país); ao terminar, volta.
	var pal: Array = []
	var keep := func(entries: Array) -> void: pal.assign(entries)
	terr.palette_changed.connect(keep)
	var rgb_of := func(id: int) -> int:
		for e in pal:
			if int(e.id) == id:
				return int(e.rgb)
		return -1
	hub.open(province)
	terr.start_painting(province)
	if rgb_of.call(province) != int(reg.EntityColor(province)) or rgb_of.call(aren) == int(reg.EntityColor(aren)):
		return fail("pintando uma província, ela fica na própria cor e o país em cinza")
	terr.stop_painting()
	if rgb_of.call(province) != int(reg.EntityColor(aren)):
		return fail("terminada a pintura, a província volta à cor do país")
	terr.start_draft("provincia")
	if rgb_of.call(province) != int(reg.EntityColor(province)):
		return fail("no rascunho de província as que existem aparecem na própria cor")
	terr.discard_draft()
	terr.palette_changed.disconnect(keep)
	ok("pintando província, as divisões se distinguem")

	# Um aviso do relógio no mesmo quadro em que a tela se arruma: o bloco do alto volta ao tamanho do que mostra.
	main.time_bar.show_message("Marco: um aviso comprido o bastante para ocupar duas linhas do bloco do alto da tela")
	main._layout()
	await frames(10)
	var world: Control = main.tool_panel.world_block
	if not world.size.is_equal_approx(world.get_combined_minimum_size()) or world.size.y > 200.0:
		return fail("o bloco do alto ficou esticado: %s, pede %s" % [world.size, world.get_combined_minimum_size()])
	main.time_bar.show_message("")
	await frames(3)
	ok("um aviso do relógio não estica o bloco do alto")

	# Em 1280 × 720 nada do alto, dos modos ou da barra de ferramentas sai da tela nem se sobrepõe.
	var before: Vector2i = tree.root.size
	tree.root.size = Vector2i(1280, 720)
	hub.open(aren)
	main.mode_rail.show()
	top.set_minimized(false)
	await frames(10)
	var screen := Rect2(Vector2.ZERO, main.hud.size)
	var pieces := {"alto": main.top_hud, "tempo": main.tool_panel.world_block, "modos": main.mode_rail, "ferramentas": main.tool_panel, "janela": sheet}
	for name in pieces:
		if not screen.grow(1.0).encloses(pieces[name].get_global_rect()):
			return fail("em 1280×720 %s sai da tela: %s" % [name, pieces[name].get_global_rect()])
	for pair in [["alto", "tempo"], ["janela", "modos"], ["janela", "alto"], ["ferramentas", "modos"], ["ferramentas", "janela"]]:
		if pieces[pair[0]].get_global_rect().intersects(pieces[pair[1]].get_global_rect()):
			return fail("em 1280×720 %s e %s se sobrepõem" % pair)
	main.territories.start_painting(aren)
	await frames(6)
	if not screen.grow(1.0).encloses(main.territories.territory_panel.get_global_rect()) or main.tool_panel.visible:
		return fail("a barra de pintar cabe na tela e toma o lugar das ferramentas: %s" % main.territories.territory_panel.get_global_rect())
	main.territories.stop_painting()
	tree.root.size = before
	ok("1280 × 720: o alto, a janela, os modos e as barras cabem sem se sobrepor")

	# Um soltar que escapa da UI (sem o aperto no mapa) não é clique no mapa; apertar e soltar no mapa é.
	var clicks := [0]
	var count := func(_dir: Vector3) -> void: clicks[0] += 1
	main.globe.surface_clicked.connect(count)
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.position = Vector2(5, 5)
	main.globe.handle_input(button)
	if clicks[0] != 0:
		return fail("o soltar sem o aperto não pode contar como clique no mapa")
	button.pressed = true
	main.globe.handle_input(button)
	button.pressed = false
	main.globe.handle_input(button)
	if clicks[0] != 1:
		return fail("apertar e soltar no mapa é um clique: %d" % clicks[0])
	main.globe.surface_clicked.disconnect(count)
	ok("o clique da UI não vaza para o mapa")


## As janelas soltas: abrem lado a lado, ficam onde o usuário as deixou, minimizam sem fechar, vêm para a frente e o Esc fecha uma por vez.
func _windows(windows, sheet, search, resources, aren: int) -> void:
	var before: Vector2i = tree.root.size
	tree.root.size = Vector2i(1920, 1080)
	windows.close_window()
	main.domains.open(aren)
	windows.press("resources")
	windows.toggle("search")
	await frames(4)
	var open := [sheet, resources, search]
	for i in open.size():
		if not Rect2(Vector2.ZERO, main.hud.size).encloses(open[i].get_global_rect()):
			return fail("a janela %d abre fora da tela: %s" % [i, open[i].get_global_rect()])
		for j in i:
			if open[i].get_global_rect().intersects(open[j].get_global_rect()):
				return fail("com espaço livre as janelas abrem lado a lado: %s e %s" % [open[i].get_global_rect(), open[j].get_global_rect()])

	# Um conteúdo que pede altura demais por um instante (o texto antes de ter largura) não deixa a janela esticada.
	var tall: Vector2 = resources.size
	resources.custom_minimum_size.y = 900.0
	main._layout()
	await frames(3)
	resources.custom_minimum_size.y = 0.0
	await frames(3)
	if not resources.size.is_equal_approx(tall):
		return fail("a janela volta à altura dela: %s, era %s" % [resources.size, tall])

	# Arrastar pela barra de título, com o mouse de verdade; a tela se arrumar de novo não a devolve.
	var bar = windows.bars["sheet"]
	var from: Vector2 = bar.global_position + Vector2(40, 12)
	var was: Vector2 = sheet.position
	await send(button(MOUSE_BUTTON_LEFT, true, from))
	await send(motion(from + Vector2(300, 90), Vector2(300, 90)))
	await send(button(MOUSE_BUTTON_LEFT, false, from + Vector2(300, 90)))
	main._layout()
	if not sheet.position.is_equal_approx(was + Vector2(300, 90)) or sheet.get_index() != windows.layer.get_child_count() - 1:
		return fail("a janela fica onde foi solta, na frente das outras: %s, era %s" % [sheet.position, was])
	if resources.position.x < sheet.size.x:
		return fail("arrastar uma janela não tira as outras do lugar: %s" % resources.position)
	await send(motion(from, Vector2(-500, 0)))
	if not sheet.position.is_equal_approx(was + Vector2(300, 90)):
		return fail("solto o botão, a janela não segue o mouse")

	# Atrás de outra: o botão a traz para a frente em vez de fechá-la.
	windows.press("resources")
	if not resources.visible or resources.get_index() != windows.layer.get_child_count() - 1:
		return fail("o botão de uma janela coberta a traz para a frente")
	windows.press("resources")
	if resources.visible:
		return fail("à vista, o botão a fecha")

	bar.set_minimized(true)
	await frames(3)
	if not sheet.visible or sheet.size.y > 50.0 or sheet._scroll.is_visible_in_tree():
		return fail("minimizada, sobra a barra e a janela continua aberta: %s" % sheet.size)
	windows.toggle("sheet")
	await frames(2)
	if bar.minimized or sheet.size.y < 300.0 or not sheet._scroll.is_visible_in_tree():
		return fail("pedida de novo, a minimizada abre inteira: %s" % sheet.size)
	bar.reset()
	await frames(2)
	if sheet.position.x > 20.0:
		return fail("devolver ao lugar: %s" % sheet.position)

	await send(key(KEY_ESCAPE))
	if sheet.visible or not search.visible:
		return fail("Esc fecha só a janela da frente")
	await send(key(KEY_ESCAPE))
	if windows.window_open():
		return fail("Esc de novo fecha a outra")
	tree.root.size = before
	await frames(3)
	ok("janelas soltas: lado a lado, arrastar, vir para a frente, minimizar, devolver ao lugar e Esc")
