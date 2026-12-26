extends "res://tests/test_suite.gd"
## A janela Países: o que a tabela mostra na data, ordenar, buscar, os totais, abrir a ficha pela linha e ver no mapa.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")


func run() -> void:
	var hub = main.domains
	var reg = hub.registry
	var panel = main._dock["countries"]
	var table = panel.table
	await frames(3)
	main.windows.press("countries")
	await frames(2)
	if not panel.visible or not table.ids().is_empty() or not panel.totals.text.contains("Nenhum"):
		return fail("sem países a janela abre e diz o que fazer: %s" % panel.totals.text)

	var small: int = reg.Create("pais", "Belmar")
	var big: int = reg.Create("pais", "Aren")
	var bare: int = reg.Create("pais", "Zunar")
	reg.Link(reg.Create("provincia", "Alta Aren"), big, "provincia_de")
	reg.AddPresence(big, reg.AddPlace("Porto Claro", "assentamento", 0.0, 0.0, 0.0, ""), "capital", "media")
	reg.SetTotal(big, 0, 500.0)
	reg.SetTotal(small, 0, 90000.0)
	for paint in [[big, 0.0, 900.0], [small, 40.0, 300.0]]:
		main.territory.Begin()
		main.territory.Dab(EvronGeo.dir(0, paint[1]), paint[2], paint[0], false, -1)
		main.territory.End()
	hub.refresh_search()  # como depois de criar um cadastro na tela
	await frames(2)
	if table.ids() != [big, small, bare]:
		return fail("a tabela se relê quando os cadastros mudam, em ordem de nome: %s" % [table.ids()])
	var first: TreeItem = table._items[big]
	if first.get_text(1) != "Porto Claro" or first.get_text(3) != "500" or first.get_text(4) != "1" or first.get_text(2) == "—" \
			or table._items[bare].get_text(1) != "—" or table._items[bare].get_text(2) != "—" or table._items[bare].get_text(3) != "—":
		return fail("capital, área, população e divisões; o que não se sabe é um traço: %s" % [range(5).map(func(i): return first.get_text(i))])
	for case in [[3, [small, big, bare]], [3, [big, small, bare]], [2, [big, small, bare]], [0, [big, small, bare]]]:
		table.column_title_clicked.emit(case[0], MOUSE_BUTTON_LEFT)
		if table.ids() != case[1]:
			return fail("ordenar pela coluna %d: %s; quem não tem o número fica sempre no fim" % [case[0], table.ids()])
	panel.query.text = "claro"
	panel.query.text_changed.emit("claro")
	if table.ids() != [big] or not panel.totals.text.contains("1 de 3") or not panel.totals.text.contains("500"):
		return fail("buscar pela capital, com os totais do que está à vista: %s, %s" % [table.ids(), panel.totals.text])
	panel.query.text = ""
	panel.query.text_changed.emit("")
	ok("a tabela: colunas, traço para o que não se sabe, ordenar, buscar e totais")

	table._items[small].select(0)
	await frames(3)
	if hub.current() != small or not hub.sheet.visible or not panel.visible:
		return fail("clicar na linha abre a ficha, com a tabela ainda aberta")
	hub.open(big)
	if int(table.get_selected().get_metadata(0)) != big:
		return fail("selecionar o país em outro lugar marca a linha dele")
	var seen: Array = []
	hub.focus_map = func(dir: Vector3, _zoom: float) -> void: seen.append(dir)
	table.button_clicked.emit(table._items[small], 5, 0, MOUSE_BUTTON_LEFT)
	await frames(2)
	if seen.size() != 1 or seen[0].angle_to(EvronGeo.dir(0, 40)) > 0.05 or hub.current() != big:
		return fail("ver no mapa leva a câmera ao território, sem trocar a ficha: %s" % [seen])
	ok("a linha abre a ficha, a seleção marca a linha, ver no mapa leva ao território")
