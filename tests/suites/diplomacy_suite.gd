extends "res://tests/test_suite.gd"
## Diplomacia e crônica. Sem cena: uma situação por par de países em cada instante, mudar e voltar atrás com data, os tipos, a crônica com
## filtros, tudo o que acontece ao excluir ou dividir um país, desfazer, reabrir e abrir um mundo de antes desta mudança.
## Com a cena: o mapa por relação e o cartão da ficha (a janela da crônica tem a suíte dela). Avança o relógio.
## As linhas "ERROR" das recusas são esperadas: o C# registra a exceção e o teste confere que nada foi gravado.

const FOREVER := 9223372036854775807
const ALWAYS := -9223372036854775807 - 1

var r


func run() -> void:
	r = load("res://scripts/world/Registry.cs").new()
	r.Open(":memory:")
	_relations()
	if not failed:
		_types()
	if not failed:
		_chronicle()
	if not failed:
		_dependents()
	r.Close()
	if not failed:
		_old_world()
	if not failed and main != null:
		await _with_scene()


## A situação entre a e b em t, do lado de a: o código, ou "" se neutra.
func _status(a: int, b: int, t: int) -> String:
	for d in r.Diplomacy(a, t):
		if d.other_id == b:
			return d.type
	return ""


## O histórico entre a e b como texto: "aliado 100..200 | inimigo 200..".
func _history(a: int, b: int) -> String:
	var parts := []
	for d in r.DiplomacyBetween(a, b):
		parts.append("%s %d..%s" % [d.type.trim_prefix("dip."), d.from, "" if d.to == FOREVER else str(d.to)])
	return " | ".join(parts)


func _relations() -> void:
	var a: int = r.Create("pais", "Aren")
	var b: int = r.Create("pais", "Belmar")
	var c: int = r.Create("pais", "Corvália")
	if r.Diplomacy(a, 0).size() != 0 or r.DiplomacyTypes().size() != 7:
		return fail("sem registro todos são neutros, e os sete tipos vêm de fábrica")

	r.SetDiplomacy(a, b, "dip.aliado", 100)
	if _status(a, b, 99) != "" or _status(a, b, 100) != "dip.aliado" or _status(b, a, 100) != "dip.aliado":
		return fail("a aliança vale dos dois lados a partir da data, e não antes")
	r.SetDiplomacy(b, a, "dip.inimigo", 200)  # escrita do outro lado: é o mesmo par
	if _history(a, b) != "aliado 100..200 | inimigo 200..":
		return fail("mudar pelo outro lado encerra a anterior: " + _history(a, b))
	r.SetDiplomacy(a, b, "dip.rival", 200)  # no mesmo instante: corrige
	if _history(a, b) != "aliado 100..200 | rival 200..":
		return fail("mudar no mesmo instante corrige a que começava ali: " + _history(a, b))
	r.SetDiplomacy(a, b, "dip.aliado", 200)
	if _history(a, b) != "aliado 100..":
		return fail("voltar no mesmo instante continua a anterior: " + _history(a, b))
	r.SetDiplomacy(a, b, "", 300)
	if _status(a, b, 299) != "dip.aliado" or _status(a, b, 300) != "":
		return fail("voltar a neutro encerra a relação")
	r.SetDiplomacy(a, b, "dip.suspeita", 50)
	r.SetDiplomacy(a, b, "dip.inimigo", 150)
	if _history(a, b) != "suspeita 50..100 | aliado 100..150 | inimigo 150..300":
		return fail("uma mudança no passado vai até a próxima já registrada: " + _history(a, b))
	r.SetDiplomacy(a, b, "", 50)
	if _history(a, b) != "aliado 100..150 | inimigo 150..300":
		return fail("neutro no instante em que começou tira o registro: " + _history(a, b))
	ok("relações: mudar, corrigir, encerrar e inserir no passado, por qualquer um dos dois lados")

	r.SetDiplomacy(a, c, "dip.vassalo", 100)
	var mine = r.Diplomacy(a, 100).filter(func(d): return d.other_id == c)[0]
	var theirs = r.Diplomacy(c, 100)[0]
	if mine.label != "Vassalo de" or theirs.label != "Suserano de" or mine.rgb == theirs.rgb:
		return fail("a vassalagem tem um nome e uma cor de cada lado: %s / %s" % [mine, theirs])
	r.SetDiplomacy(c, a, "dip.vassalo", 200)
	if r.Diplomacy(a, 200).filter(func(d): return d.other_id == c)[0].label != "Suserano de" or r.DiplomacyBetween(a, c).size() != 2:
		return fail("inverter a vassalagem é uma mudança")
	if r.Link(c, a, "dip.aliado") != null or r.LinkDuring(a, c, "dip.aliado", 150, 160) != null or r.DiplomacyBetween(a, c).size() != 2:
		return fail("um par não pode ter duas situações no mesmo período")
	r.SetDiplomacy(a, a, "dip.aliado", 0)
	r.SetDiplomacy(a, r.Create("cultura", "Povo"), "dip.aliado", 0)
	r.SetDiplomacy(a, b, "idioma_oficial", 0)
	if r.DiplomacyBetween(a, b).size() != 2 or r.Diplomacy(a, 0).size() != 0:
		return fail("a relação é entre dois países diferentes e de um tipo diplomático")
	ok("relações: mão única com nome e cor de cada lado; o par nunca tem duas situações")

	# A ficha mostra a diplomacia no seu próprio cartão, não na lista de vínculos.
	if not r.Sheet(a, 250).links.is_empty() or r.LinkTypesFor("pais").any(func(t): return t.code.begins_with("dip.")):
		return fail("os tipos diplomáticos não entram nos vínculos comuns")

	r.BeginRecord()
	r.SetDiplomacy(a, b, "dip.vassalo", 120)
	var edit = r.EndRecord()
	if _history(a, b) != "aliado 100..120 | vassalo 120..150 | inimigo 150..300":
		return fail("a mudança a desfazer: " + _history(a, b))
	edit.Undo()
	if _history(a, b) != "aliado 100..150 | inimigo 150..300":
		return fail("desfazer: " + _history(a, b))
	edit.Redo()
	if _history(a, b) != "aliado 100..120 | vassalo 120..150 | inimigo 150..300":
		return fail("refazer: " + _history(a, b))
	ok("relações: fora da lista de vínculos comuns; desfazer e refazer")


func _types() -> void:
	var a: int = r.Find("Aren")[0]
	var c: int = r.Find("Corvália")[0]
	var pact: String = r.SaveDiplomacyType("", "Pacto de não agressão", "", 0x112233, 0)
	var tribute: String = r.SaveDiplomacyType("", "Tributário de", "Recebe tributo de", 0x445566, 0x778899)
	r.SaveDiplomacyType(pact, "Pacto", "", 0x010203, 0)
	var by_code := {}
	for t in r.DiplomacyTypes():
		by_code[t.code] = t
	if by_code.size() != 9 or by_code[pact].label != "Pacto" or by_code[pact].in_label != "Pacto" or by_code[pact].rgb != 0x010203 or not by_code[pact].mutual \
			or by_code[tribute].mutual or by_code[tribute].in_rgb != 0x778899 or by_code["dip.vassalo"].used != 3:
		return fail("criar e mudar tipos: %s" % [by_code])
	if r.SaveDiplomacyType("", "aliado", "", 0, 0) != null or r.SaveDiplomacyType("", "Outro", "", -1, 0) != null or r.DiplomacyTypes().size() != 9:
		return fail("nome repetido e cor inválida são recusados")
	r.DeleteDiplomacyType("dip.vassalo")
	r.DeleteDiplomacyType(tribute)
	if r.DiplomacyTypes().size() != 8 or _status(a, c, 150) != "dip.vassalo":
		return fail("só o tipo sem uso se apaga")
	ok("tipos de relação: criar de mão dupla e única, mudar nome e cor, apagar só o que ninguém usa")


func _event(title: String, kind: String, from: int, to: int, countries: Array) -> Dictionary:
	return {id = 0, title = title, kind = kind, from = from, to = to, text = "", countries = countries}


## Os títulos da crônica com esses filtros, do mais novo ao mais antigo.
func _titles(country := 0, kind := "", from := ALWAYS, to := FOREVER) -> Array:
	return r.Chronicle(country, kind, from, to, 100).map(func(e): return e.title)


func _chronicle() -> void:
	var a: int = r.Find("Aren")[0]
	var b: int = r.Find("Belmar")[0]
	r.RenameAt(b, "República de Belmar", 1000)
	var war := _event("Guerra do Sal", "Guerra", 200, 400, [a, b])
	war.text = "Começou por causa das salinas."
	war.lat = -12.5
	war.lon = 33.25
	war.id = r.SaveEvent(war)
	var treaty: int = r.SaveEvent(_event("Tratado do Porto", "Tratado", 400, 400, [b]))
	r.SaveEvent(_event("Seca no sul", "Catástrofe", 2000, FOREVER, []))
	var got = r.Event(war.id)
	if got.title != "Guerra do Sal" or got.lat != -12.5 or got.lon != 33.25 or got.text != war.text or got.countries.map(func(c): return c.name) != ["Aren", "Belmar"]:
		return fail("o acontecimento volta inteiro, com o nome que o país tinha na época: %s" % [got])
	if r.Event(treaty).has("lat"):
		return fail("sem lugar, não há ponto")
	if _titles() != ["Seca no sul", "Tratado do Porto", "Guerra do Sal"]:
		return fail("a lista vai do mais novo ao mais antigo: %s" % [_titles()])
	if _titles(a) != ["Guerra do Sal"] or _titles(0, "tratado") != ["Tratado do Porto"] or _titles(b, "Guerra") != ["Guerra do Sal"]:
		return fail("filtros de país e tipo")
	if _titles(0, "", 300, 399) != ["Guerra do Sal"] or _titles(0, "", 400, 400).size() != 2 or _titles(0, "", 401, 1999) != [] \
			or _titles(0, "", 9000, 9999) != ["Seca no sul"]:
		return fail("o filtro de período pega o que toca o período, com o que ainda está em curso")
	if r.Chronicle(0, "", ALWAYS, FOREVER, 1).size() != 1 or Array(r.EventKinds()) != ["Catástrofe", "Guerra", "Tratado"]:
		return fail("limite e tipos usados")

	war.title = "Guerra das Salinas"
	war.countries = [a]
	war.erase("lat")
	war.erase("lon")
	if r.SaveEvent(war) != war.id or r.Event(war.id).title != "Guerra das Salinas" or r.Event(war.id).countries.size() != 1 or r.Event(war.id).has("lat"):
		return fail("mudar um acontecimento, tirar um país e o lugar: %s" % [r.Event(war.id)])
	var bad := _event("  ", "", 0, 0, [])
	var backwards := _event("Ao contrário", "", 10, 5, [])
	var not_country := _event("Sem país", "", 0, 0, [r.Find("Povo")[0]])
	for e in [bad, backwards, not_country]:
		r.SaveEvent(e)
	if _titles().size() != 3:
		return fail("título vazio, fim antes do começo e quem não é país são recusados")

	r.BeginRecord()
	r.DeleteEvent(war.id)
	var edit = r.EndRecord()
	if _titles().size() != 2:
		return fail("apagar um acontecimento")
	edit.Undo()
	if _titles(a) != ["Guerra das Salinas"]:
		return fail("desfazer devolve o acontecimento e os países dele")
	ok("crônica: gravar, mudar, filtrar por país, tipo e período, apagar e desfazer")


func _dependents() -> void:
	var a: int = r.Find("Aren")[0]
	var b: int = r.Find("Belmar")[0]
	var before := var_to_str([r.Diplomacy(b, 130), r.Chronicle(0, "", ALWAYS, FOREVER, 100), r.DiplomacyBetween(a, b)])
	r.BeginRecord()
	r.Delete(a)
	var edit = r.EndRecord()
	if _titles().size() != 3 or _titles(a) != [] or r.Diplomacy(b, 130).size() != 0:
		return fail("excluir um país leva as relações dele, mas o acontecimento fica")
	edit.Undo()
	if var_to_str([r.Diplomacy(b, 130), r.Chronicle(0, "", ALWAYS, FOREVER, 100), r.DiplomacyBetween(a, b)]) != before:
		return fail("desfazer a exclusão devolve as relações e a crônica")

	r.SetDiplomacy(a, b, "dip.aliado", 5000)
	r.Link(a, r.Create("idioma", "Arenês"), "idioma_oficial")
	var part: int = r.SplitCopy(a, "Aren do Norte")
	if r.Diplomacy(part, 5000).size() != 0 or r.Sheet(part, 5000).links.size() != 1:
		return fail("o país que sai de uma divisão leva o idioma, mas começa neutro com todos")
	var copy: int = r.Duplicate(a, true, "")
	if _status(copy, b, 5000) != "dip.aliado":
		return fail("duplicar com os vínculos leva as relações em aberto")
	r.DeleteKinds(PackedStringArray(["pais"]), false)
	if _titles().size() != 3 or r.Count("pais") != 0:
		return fail("apagar todos os países mantém a crônica")
	ok("excluir, dividir e duplicar um país: as relações vão ou ficam como devem, a crônica continua")


## Um mundo da versão anterior, em que o usuário já tinha criado um vínculo chamado "Aliado": abre, guarda o vínculo e ganha a diplomacia.
## Depois grava, fecha e reabre.
func _old_world() -> void:
	var path := out_dir.path_join("diplomacia_%d.db" % Time.get_ticks_usec())
	r.OpenAtVersion(path, 31)
	var a: int = r.Create("pais", "Aren")
	var b: int = r.Create("pais", "Belmar")
	var custom: String = r.CreateRelationType("Aliado", "Aliado", "pais", "pais")
	r.Link(a, b, custom)
	r.Close()
	r.Open(path)
	if custom != "aliado" or r.Sheet(a, 0).links.size() != 1 or r.Diplomacy(a, 0).size() != 0:
		return fail("o vínculo que o usuário tinha criado continua como era")
	r.SetDiplomacy(a, b, "dip.inimigo", 100)
	r.SaveEvent(_event("Guerra do Sal", "Guerra", 100, FOREVER, [a, b]))
	r.Close()
	r.Open(path)
	if _status(a, b, 100) != "dip.inimigo" or _titles(b) != ["Guerra do Sal"]:
		return fail("as relações e a crônica continuam depois de fechar e reabrir")
	r.Close()
	ok("um mundo de antes abre sem perder nada; relações e crônica continuam depois de reabrir")


# --- com a cena ----------------------------------------------------------------------------------------------------

const Geo = preload("res://scripts/data/evron_geo.gd")
const DiplomacyController = preload("res://scripts/app/diplomacy_controller.gd")
const DAY := 86400

var palette := {}  # o que o editor territorial mandou ao mapa: dono -> cor


## Um ponto com terra firme dele até 24 graus a leste, onde cabem os cinco países lado a lado.
func _land() -> Vector2:
	for lat in range(-60, 61, 3):
		for lon in range(-180, 150, 3):
			if range(0, 25, 3).all(func(d): return main.terrain.HeightAt(Geo.dir(lat, lon + d)) > 50.0):
				return Vector2(lat, lon)
	return Vector2.ZERO


## Pinta um disco do país no ponto.
func _paint(id: int, lat: float, lon: float) -> void:
	var t = main.territories
	t.start_painting(id)
	t.territory_radius = 330.0
	t.territory_begin(Geo.dir(lat, lon))
	t.territory_end()
	t.stop_painting()


func _with_scene() -> void:
	var hub = main.domains
	var reg = hub.registry
	var editor = main.territories
	var names := ["Aren", "Belmar", "Corvália", "Dravia", "Ermo"]
	var ids: Array = names.map(func(n): return reg.Create("pais", n))
	var land := _land()
	for i in ids.size():
		_paint(ids[i], land.x, land.y + 6.0 * i)
	var a: int = ids[0]
	editor.palette_changed.connect(func(entries: Array) -> void:
		palette = {}
		for e in entries:
			palette[int(e.id)] = int(e.rgb))
	var clock = main.clock
	var t1: int = clock.now
	hub.open(a)

	# O modo de mapa: sem relação nenhuma, todos neutros e o escolhido na cor dele.
	main.mode_rail.level_selected.emit("relacoes")
	await frames(2)
	if not editor.relations_view or not main.diplomacy_legend.visible or not main.mode_rail._title.text.ends_with("relações"):
		return fail("o botão Dip liga o mapa por relação, com a legenda")
	if palette.get(a) != DiplomacyController.CHOSEN or palette.get(ids[1]) != DiplomacyController.NEUTRAL or editor._highlighted != 0:
		return fail("sem registro os outros são neutros, e o destaque não apaga ninguém: %s" % [palette])

	# Mudar pelo cartão da ficha, com os controles de verdade.
	hub.sheet.show_page("Governo")
	for change in [[ids[1], "Aliado"], [ids[2], "Inimigo"], [ids[3], "Vassalo de"]]:
		hub.sheet.diplomacy_card.picker.picked.emit(change[0])
		_choose(hub.sheet.diplomacy_card.situation, change[1])
		hub.sheet.diplomacy_card.apply.pressed.emit()
	var colors := {}
	for t in reg.DiplomacyTypes():
		colors[t.code] = t
	if palette.get(ids[1]) != colors["dip.aliado"].rgb or palette.get(ids[2]) != colors["dip.inimigo"].rgb or palette.get(ids[3]) != colors["dip.vassalo"].rgb \
			or palette.get(ids[4]) != DiplomacyController.NEUTRAL:
		return fail("cada país na cor da relação dele: %s" % [palette])
	main.globe.focus(Geo.dir(land.x, land.y + 12.0), 1.8)
	await frames(60)
	await save("diplomacia_mapa")
	ok("mapa por relação: liga pelo botão, a ficha muda a relação e o mapa acompanha")

	# Outro país escolhido: as relações são as dele (Dravia é o suserano de Aren).
	hub.open(ids[3])
	if palette.get(ids[3]) != DiplomacyController.CHOSEN or palette.get(a) != colors["dip.vassalo"].in_rgb or palette.get(ids[1]) != DiplomacyController.NEUTRAL:
		return fail("outro país escolhido, outras cores: %s" % [palette])
	hub.deselect()
	if palette.values().any(func(c): return c != DiplomacyController.NEUTRAL):
		return fail("sem país escolhido, todos neutros: %s" % [palette])
	hub.open(a)
	hub.sheet.show_page("Governo")

	# Uma data depois a relação muda; na data passada, o mapa mostra a de antes.
	if not clock.advance_by(30 * DAY):
		return fail("avançar o relógio")
	hub.sheet.diplomacy_card.pair_opened.emit(ids[1])
	_choose(hub.sheet.diplomacy_card.situation, "Rival")
	hub.sheet.diplomacy_card.apply.pressed.emit()
	if palette.get(ids[1]) != colors["dip.rival"].rgb:
		return fail("a relação de agora: %s" % [palette])
	clock.enter_view(t1)
	if palette.get(ids[1]) != colors["dip.aliado"].rgb:
		return fail("na data passada vale a relação daquela data")
	clock.enter_view(t1 - DAY)
	if palette.get(ids[1]) != DiplomacyController.NEUTRAL:
		return fail("antes da primeira relação, neutro")
	clock.exit_view()
	if palette.get(ids[1]) != colors["dip.rival"].rgb:
		return fail("de volta ao presente")
	if not hub.sheet.diplomacy_card.note_button.visible:
		return fail("a mudança recém-feita pode ir para a crônica")
	main.undo()
	if palette.get(ids[1]) != colors["dip.aliado"].rgb or hub.sheet.diplomacy_card.note_button.visible:
		return fail("desfazer volta o mapa e tira a oferta de anotar a mudança")
	main.redo()
	if palette.get(ids[1]) != colors["dip.rival"].rgb:
		return fail("refazer")
	ok("mapa por relação: segue o país escolhido, a data mostrada, o desfazer e o refazer")

	# Uma data que não existe não grava nada.
	var card = hub.sheet.diplomacy_card
	_choose(card.situation, "Amigo")
	card.date.day.value = 31
	card.date.month.select(1)
	card.apply.pressed.emit()
	if reg.DiplomacyBetween(a, ids[1]).size() != 2 or not card.message.visible:
		return fail("31 de fevereiro é recusado com um aviso")

	# A mudança oferece uma linha na crônica, que só é gravada quando se confirma lá.
	if not card.note_button.visible:
		return fail("depois de mudar, a ficha oferece anotar na crônica")
	card.note_button.pressed.emit()
	await frames(2)
	if not main._dock["chronicle"].visible or not hub.sheet.visible or reg.Chronicle(0, "", ALWAYS, FOREVER, 10).size() != 0:
		return fail("a crônica abre com o rascunho, ao lado da ficha, sem gravar nada")
	var before: Vector2i = tree.root.size
	for size in [before, Vector2i(1280, 720)]:
		tree.root.size = size
		await frames(10)
		for other in [main.mode_rail, main.tool_panel, main.tool_panel.world_block]:
			if main.diplomacy_legend.get_global_rect().intersects(other.get_global_rect()):
				return fail("em %s a legenda não cobre os modos nem as barras: %s e %s" % [size, main.diplomacy_legend.get_global_rect(), other.get_global_rect()])
	tree.root.size = before
	await frames(10)
	await save("diplomacia_rascunho")
	ok("a mudança oferece uma linha na crônica, e só o usuário a grava")

	# O modo sai quando outra coisa toma o mapa.
	for way in ["cultura", "recursos", "subdivisoes"]:
		main.mode_rail.level_selected.emit("relacoes")
		main.mode_rail.level_selected.emit(way)
		if editor.relations_view or main.diplomacy_legend.visible:
			return fail("o mapa por relação deveria sair ao escolher " + way)
	main.mode_rail.level_selected.emit("relacoes")
	main.set_layer(0)
	if editor.relations_view:
		return fail("outro mapa escolhido tira o mapa por relação")
	main.mode_rail.level_selected.emit("relacoes")
	editor.start_painting(a)
	if editor.relations_view or main.diplomacy_legend.visible or palette.get(ids[1]) == colors["dip.rival"].rgb:
		return fail("pintar território volta às cores dos países")
	editor.stop_painting()
	main.mode_rail.level_selected.emit("pais")
	ok("mapa por relação: sai com outro modo, outra camada ou uma pintura")


func _choose(menu: OptionButton, label: String) -> void:
	for i in menu.item_count:
		if menu.get_item_text(i) == label:
			menu.select(i)
			return
	fail("não há a opção %s" % label)

