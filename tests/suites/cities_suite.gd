extends "res://tests/test_suite.gd"
## A janela Cidades: o que a tabela mostra, os filtros, os totais, abrir pela ficha de um país (também sem cidade nenhuma) e excluir com desfazer.


func run() -> void:
	var hub = main.domains
	var reg = hub.registry
	var panel = main.cities.panel
	var table = panel.table
	await frames(3)
	var aren: int = reg.Create("pais", "Aren")
	var belmar: int = reg.Create("pais", "Belmar")
	var bare: int = reg.Create("pais", "Vazio")
	var t: int = main.clock.now
	var ids := {}
	for c in [["Porto Claro", aren, "capital", 50000.0], ["Gorgais", aren, "presenca", 20000.0], ["Sal-Rei", belmar, "capital", 30000.0], ["Ruína", belmar, "presenca", 0.0]]:
		ids[c[0]] = int(reg.AddPlace(c[0], "assentamento", 5.0 * ids.size(), 10.0, 0.0, ""))
		reg.AddPresence(c[1], ids[c[0]], c[2], "alta")
		if c[3] > 0.0:
			reg.AddEstimate(c[1], ids[c[0]], t, c[3], c[3], "alta", "")
	reg.SetWorldWorkShare(40.0)
	main.windows.press("cities")
	await frames(3)
	if table.ids() != [ids["Porto Claro"], ids["Sal-Rei"], ids["Gorgais"], ids["Ruína"]]:
		return fail("a maior vem primeiro, e a sem população fica no fim: %s" % [table.ids()])
	var first: TreeItem = table._items[ids["Porto Claro"]]
	if not first.get_text(0).contains("★") or first.get_text(1) != "Aren" or first.get_text(3) != "50.000" or first.get_text(4) != "20.000" \
			or table._items[ids["Ruína"]].get_text(3) != "—":
		return fail("capital, país, população e trabalhadores: %s" % [range(5).map(func(i): return first.get_text(i))])
	if not panel.totals.text.contains("4 de 4") or not panel.totals.text.contains("100.000"):
		return fail("os totais: %s" % panel.totals.text)
	panel.query.text = "gor"
	panel.query.text_changed.emit("gor")
	if table.ids() != [ids["Gorgais"]]:
		return fail("a busca pelo nome: %s" % [table.ids()])
	ok("a tabela: colunas, ordem, busca e totais")

	# Pela ficha: só as do país; num país sem cidade a tabela fica vazia, e não com o mundo inteiro.
	hub.open(belmar)
	await frames(3)
	hub.sheet.overview.lines["Cidades"].open.pressed.emit()
	await frames(3)
	if table.ids() != [ids["Sal-Rei"], ids["Ruína"]] or panel.filter_country.text != "Belmar" or panel.query.text != "":
		return fail("pela ficha vêm só as do país: %s, %s" % [table.ids(), panel.filter_country.text])
	hub.open(bare)
	await frames(3)
	hub.sheet.overview.lines["Cidades"].open.pressed.emit()
	await frames(3)
	if not table.ids().is_empty() or not panel.totals.text.contains("0 de 4"):
		return fail("país sem cidade: tabela vazia: %s, %s" % [table.ids(), panel.totals.text])
	ok("pela ficha: só as cidades do país, e nenhuma num país sem cidades")

	main.cities.open_for(aren)
	await frames(3)
	table.button_clicked.emit(table._items[ids["Gorgais"]], 4, 2, MOUSE_BUTTON_LEFT)
	await frames(4)
	if table.ids() != [ids["Porto Claro"]] or reg.PresencesOf(aren, t).size() != 1:
		return fail("excluir tira a cidade da tabela e do mundo: %s" % [table.ids()])
	main.undo()
	await frames(4)
	if table.ids() != [ids["Porto Claro"], ids["Gorgais"]]:
		return fail("desfazer devolve a cidade à tabela: %s" % [table.ids()])
	ok("excluir e desfazer")
