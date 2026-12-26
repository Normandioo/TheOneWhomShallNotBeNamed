extends "res://tests/test_suite.gd"
## A janela da Crônica, sem a cena principal, pelos próprios controles: escrever, filtrar, ir à data e ao lugar, editar, apagar e desfazer,
## escolher o lugar com um clique e o rascunho que só grava quando o usuário confirma. As linhas "ERROR" das recusas são esperadas.

const SearchPanel = preload("res://scripts/ui/search_panel.gd")
const SheetPanel = preload("res://scripts/ui/sheet_panel.gd")
const DomainHub = preload("res://scripts/app/domain_hub.gd")
const CommandStack = preload("res://scripts/edit/command_stack.gd")
const WorldClock = preload("res://scripts/world/world_clock.gd")
const Calendar = preload("res://scripts/world/calendar.gd")
const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const ChroniclePanel = preload("res://scripts/ui/chronicle_panel.gd")
const ChronicleController = preload("res://scripts/app/chronicle_controller.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

var hub: DomainHub
var clock := WorldClock.new()
var stack := CommandStack.new()
var panel: ChroniclePanel
var chronicle := ChronicleController.new()
var focused: Array = []
var aren := 0
var belmar := 0


func run() -> void:
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.theme = UiKit.map_theme()
	tree.root.add_child(host)
	var search := SearchPanel.new()
	var sheet := SheetPanel.new()
	panel = ChroniclePanel.new()
	for p in [search, sheet, panel]:
		host.add_child(p)
	hub = DomainHub.new()
	hub.setup(":memory:", search, sheet)
	hub.bind_commands(stack)
	clock.advance_to(Calendar.to_seconds(100, 3, 10, 12))
	hub.set_time(clock.shown())
	chronicle.focus_map = func(dir: Vector3, _zoom: float) -> void: focused.append(dir)
	chronicle.setup(hub, panel, clock)
	aren = hub.registry.Create("pais", "Aren")
	belmar = hub.registry.Create("pais", "Belmar")
	panel.position = Vector2(0, 0)
	panel.size = Vector2(620, 640)
	for step in [_write, _filters, _travel, _change, _draft, _limits]:
		await step.call()
		if failed:
			break
	host.queue_free()
	hub.close()
	await frames(2)


## Os títulos na tabela, na ordem da tela.
func _titles() -> Array:
	return panel.table.ids().map(func(id): return hub.registry.Event(id).title)


## Clica na linha com este título.
func _open_row(title: String) -> void:
	panel.table.deselect_all()
	panel.table._items[panel.table.ids()[_titles().find(title)]].select(0)
	await frames(2)


func _stored() -> int:
	return hub.registry.Chronicle(0, "", ChroniclePanel.ALWAYS, ChroniclePanel.FOREVER, 1000).size()


func _set_date(field, day: int, month: int, year: int) -> void:
	field.day.value = day
	field.month.select(month - 1)
	field.year.value = year
	await frames(2)


func _choose_end(i: int) -> void:
	panel.edit_end.select(i)
	panel.edit_end.item_selected.emit(i)


## Escolhe um país digitando no seletor, como na tela.
func _pick(picker, text: String) -> void:
	picker._edit.text = text
	picker._edit.text_changed.emit(text)
	picker._list.item_selected.emit(0)
	await frames(2)


func _write() -> void:
	chronicle.set_open(true)
	await frames(2)
	if not panel.visible or not panel.empty_list.visible or panel.form_box.visible:
		return fail("a janela abre na lista, que explica o que é a crônica")
	panel.new_button.pressed.emit()
	await frames(2)  # os números do campo de data chegam à tela no quadro seguinte
	if not panel.form_box.visible or panel.delete_button.visible or panel.edit_from.value() != clock.now:
		return fail("o acontecimento novo começa na data mostrada")
	panel.save_button.pressed.emit()
	if _stored() != 0 or not panel.message.visible:
		return fail("sem título não grava, e avisa")
	panel.edit_title.text = "Guerra do Sal"
	panel.edit_kind.menu.select(1)  # Guerra
	panel.edit_kind.menu.item_selected.emit(1)
	await _pick(panel.form_country, "Aren")
	await _pick(panel.form_country, "Belmar")
	await _pick(panel.form_country, "Aren")  # já está: a busca não o mostra de novo
	await _set_date(panel.edit_from, 31, 2, 90)
	panel.save_button.pressed.emit()
	if _stored() != 0 or not panel.message.text.contains("Fevereiro"):
		return fail("31 de fevereiro não existe: avisa e não grava (%s)" % panel.message.text)
	await _set_date(panel.edit_from, 5, 2, 90)
	_choose_end(1)
	await _set_date(panel.edit_to, 4, 2, 90)
	panel.save_button.pressed.emit()
	if _stored() != 0 or not panel.message.text.contains("fim"):
		return fail("o fim antes do começo é recusado com aviso")
	await _set_date(panel.edit_to, 20, 8, 92)
	panel.edit_text.text = "Começou nas salinas."
	panel.save_button.pressed.emit()
	await frames(2)
	if _stored() != 1 or panel.form_box.visible or _titles() != ["Guerra do Sal"]:
		return fail("gravar volta para a lista: %s" % [_titles()])
	var e = hub.registry.Event(1)
	if e.kind != "Guerra" or e.from != Calendar.to_seconds(90, 2, 5) or e.to != Calendar.to_seconds(92, 8, 21) - 1 or e.text != "Começou nas salinas." \
			or e.countries.map(func(c): return c.id) != [aren, belmar] or e.has("lat"):
		return fail("o que foi escrito é o que foi gravado: %s" % [e])
	if not panel.details.has("edit") or panel.details.has("map"):
		return fail("o que acabou de ser gravado fica aberto; sem lugar, sem \"Ver no mapa\"")
	ok("escrever: título, tipo, países, datas e texto; data que não existe e fim antes do começo são recusados com aviso")


## Escreve um acontecimento de um momento só, com o tipo digitado em "Outro…".
func _quick(title: String, kind: String, year: int, country: String) -> void:
	panel.new_button.pressed.emit()
	panel.edit_title.text = title
	panel.edit_kind.menu.item_selected.emit(panel.edit_kind.menu.item_count - 1)
	panel.edit_kind.edit.text = kind
	if country != "":
		await _pick(panel.form_country, country)
	await _set_date(panel.edit_from, 1, 1, year)
	panel.save_button.pressed.emit()
	await frames(2)


func _filters() -> void:
	await _quick("Tratado do Porto", "Tratado", 92, "Belmar")
	await _quick("Cometa", "Presságio", 95, "")
	if _titles() != ["Cometa", "Tratado do Porto", "Guerra do Sal"]:
		return fail("do mais novo ao mais antigo: %s" % [_titles()])
	await _pick(panel.filter_country, "Belmar")
	if _titles() != ["Tratado do Porto", "Guerra do Sal"] or not panel.filter_chip.visible or panel.filter_country.visible:
		return fail("filtrar por país: %s" % [_titles()])
	var menu := panel.filter_kind
	var kinds := range(menu.item_count).map(func(i): return menu.get_item_text(i))
	if kinds != ["Todos os tipos", "Guerra", "Presságio", "Tratado"]:
		return fail("o menu traz os tipos já usados: %s" % [kinds])
	menu.select(1)
	menu.item_selected.emit(1)
	if _titles() != ["Guerra do Sal"] or menu.get_item_text(menu.selected) != "Guerra":
		return fail("país e tipo juntos: %s" % [_titles()])
	menu.select(0)
	menu.item_selected.emit(0)
	panel.filter_chip.pressed.emit()
	for case in [["93", "", ["Cometa"]], ["", "91", ["Guerra do Sal"]], ["92", "92", ["Tratado do Porto", "Guerra do Sal"]], ["", "", ["Cometa", "Tratado do Porto", "Guerra do Sal"]],
			["200", "", []], ["9x", "", ["Cometa", "Tratado do Porto", "Guerra do Sal"]]]:
		panel.filter_from.text = case[0]
		panel.filter_to.text = case[1]
		panel.filter_from.text_changed.emit(case[0])
		if _titles() != case[2]:
			return fail("do ano \"%s\" ao ano \"%s\": %s" % [case[0], case[1], _titles()])
	if not panel.empty_list.text.contains("número"):
		return fail("um ano mal escrito não filtra, e avisa")
	panel.filter_from.text = ""
	panel.filter_from.text_changed.emit("")
	for case in [["SALINAS", ["Guerra do Sal"]], ["belm", ["Tratado do Porto", "Guerra do Sal"]], ["nada disso", []], ["", ["Cometa", "Tratado do Porto", "Guerra do Sal"]]]:
		panel.query.text = case[0]
		panel.query.text_changed.emit(case[0])
		if _titles() != case[1]:
			return fail("buscar \"%s\" no título, no texto e nos países: %s" % [case[0], _titles()])
	for case in [["title", ["Cometa", "Guerra do Sal", "Tratado do Porto"]], ["title", ["Tratado do Porto", "Guerra do Sal", "Cometa"]],
			["from", ["Guerra do Sal", "Tratado do Porto", "Cometa"]], ["from", ["Cometa", "Tratado do Porto", "Guerra do Sal"]]]:
		panel.table.column_title_clicked.emit(2 if case[0] == "title" else 0, MOUSE_BUTTON_LEFT)
		if _titles() != case[1]:
			return fail("clicar no título da coluna ordena, e de novo inverte: %s" % [_titles()])
	ok("filtros: texto, país, tipo e anos, sozinhos e juntos; um acontecimento comprido aparece em todo ano que tocou; ordenar pela coluna")


func _travel() -> void:
	await _open_row("Guerra do Sal")
	panel.details.date.pressed.emit()
	if not clock.viewing or clock.shown() != Calendar.to_seconds(90, 2, 5):
		return fail("ir à data consulta o começo do acontecimento")
	panel.details.edit.pressed.emit()
	await frames(2)
	panel.place_button.pressed.emit()
	if not panel.waiting or not panel.message.visible:
		return fail("escolher no globo espera um clique")
	chronicle.cancel_click()
	if panel.waiting or panel.message.visible or chronicle.click(EvronGeo.dir(1.0, 1.0)):
		return fail("cancelado, o clique no globo não é mais da crônica")
	panel.place_button.grab_focus()  # como no clique de verdade
	panel.place_button.pressed.emit()
	await send(key(KEY_ESCAPE))
	if panel.waiting:
		return fail("Esc cancela a escolha do lugar")
	panel.place_button.pressed.emit()
	if chronicle.click(Vector3.ZERO) or not chronicle.click(EvronGeo.dir(-12.5, 33.25)) or panel.waiting or not panel.place_label.text.contains("12,50° S"):
		return fail("o clique no globo é o lugar: %s" % panel.place_label.text)
	panel.save_button.pressed.emit()
	await frames(2)
	panel.details.map.pressed.emit()
	if focused.size() != 1 or focused[0].angle_to(EvronGeo.dir(-12.5, 33.25)) > 0.001:
		return fail("ver no mapa leva a câmera ao lugar")

	panel.new_button.pressed.emit()
	panel.edit_title.text = "Coroação"
	panel.edit_from.set_value(clock.now)
	await frames(2)
	panel.save_button.pressed.emit()
	await frames(2)
	panel.details.date.pressed.emit()
	if clock.viewing:
		return fail("a data de agora é o presente, não uma consulta")
	await _open_row("Tratado do Porto")
	var country: Button = null
	for b in panel.detail_box.find_children("*", "Button", true, false):
		if b.text == "Belmar":
			country = b
	country.pressed.emit()
	if hub.current() != belmar:
		return fail("o país do acontecimento abre a ficha dele")
	ok("ir à data (e voltar ao presente), ver no mapa, escolher o lugar com um clique, Esc cancela, abrir o país")


func _change() -> void:
	var lat: float = hub.registry.Event(1).lat
	await _open_row("Guerra do Sal")
	panel.details.edit.pressed.emit()
	await frames(2)
	if panel.edit_end.selected != 1 or not panel.edit_to.visible or panel.form_chips.get_child_count() != 2 or panel.edit_kind._current != "Guerra":
		return fail("o formulário abre com o que está gravado")
	panel.edit_title.text = "Guerra das Salinas"
	panel.form_chips.get_child(1).pressed.emit()  # tira Belmar
	panel.clear_place.pressed.emit()
	_choose_end(2)
	panel.save_button.pressed.emit()
	await frames(2)
	var e = hub.registry.Event(1)
	if e.title != "Guerra das Salinas" or e.countries.size() != 1 or e.has("lat") or e.to != ChroniclePanel.FOREVER or e.from != Calendar.to_seconds(90, 2, 5):
		return fail("editar: %s" % [e])
	stack.undo()
	await frames(2)
	e = hub.registry.Event(1)
	if not "Guerra do Sal" in _titles() or e.get("lat") != lat or e.countries.size() != 2 or hub.current() != belmar:
		return fail("desfazer relê a lista e não troca a ficha aberta: %s" % [_titles()])

	panel.details.edit.pressed.emit()
	panel.delete_button.pressed.emit()
	await frames(2)
	if "Guerra do Sal" in _titles() or panel.form_box.visible or _stored() != 3:
		return fail("apagar volta para a lista: %s" % [_titles()])
	stack.undo()
	if not "Guerra do Sal" in _titles():
		return fail("desfazer devolve o apagado")
	stack.redo()
	if "Guerra do Sal" in _titles():
		return fail("refazer apaga de novo")
	stack.undo()

	# Apagado por baixo do formulário (Ctrl+Z com ele aberto): a gravação é recusada, com aviso, e o texto continua na tela.
	await _open_row("Cometa")
	panel.details.edit.pressed.emit()
	await frames(2)
	panel.edit_text.text = "Uma luz verde."
	hub.registry.DeleteEvent(3)
	panel.save_button.pressed.emit()
	if not panel.form_box.visible or not panel.message.visible or panel.edit_text.text != "Uma luz verde.":
		return fail("a recusa do banco vira aviso e não perde o formulário")
	panel.cancel_button.pressed.emit()
	ok("editar, tirar país e lugar, apagar; desfazer e refazer atualizam a lista; a recusa vira aviso")


func _draft() -> void:
	chronicle.set_open(false)
	var before := _stored()
	var t := clock.now
	var draft := {"title": "Aren e Belmar viram aliados", "kind": "Aliança", "from": t, "to": t, "text": "", "countries": [{"id": aren, "name": "Aren"}, {"id": belmar, "name": "Belmar"}]}
	chronicle.open_draft(draft)
	await frames(2)
	if not panel.visible or not panel.form_box.visible or panel.edit_title.text != draft.title or panel.edit_kind._current != "Aliança" or panel.form_chips.get_child_count() != 2:
		return fail("o rascunho abre a janela com o formulário preenchido")
	if _stored() != before:
		return fail("o rascunho não grava sozinho")
	panel.cancel_button.pressed.emit()
	if _stored() != before or panel.form_box.visible:
		return fail("cancelar o rascunho não grava nada")
	chronicle.open_draft(draft)
	await frames(2)
	panel.edit_title.text = "Pacto de Aren"
	panel.save_button.pressed.emit()
	await frames(2)
	if _stored() != before + 1 or _titles()[0] != "Pacto de Aren" or not stack.can_undo():
		return fail("confirmar o rascunho grava com o que foi mudado nele: %s" % [_titles()])
	ok("rascunho: preenchido, editável e só gravado quando confirmado")


## Muitos acontecimentos e textos compridos: a lista para no limite e a janela não alarga.
func _limits() -> void:
	for i in ChroniclePanel.LIMIT:
		hub.registry.SaveEvent({"id": 0, "title": "Censo %d" % i, "kind": "", "from": i, "to": i, "text": "", "countries": []})
	var long: int = hub.registry.Create("pais", "Sereníssima República das Sete Ilhas do Mar de Dentro e Além")
	hub.registry.SaveEvent({"id": 0, "title": "Um título muito comprido, desses que o mestre escreve quando ainda não sabe o que vai virar notícia",
		"kind": "", "from": clock.now + 1, "to": clock.now + 1, "text": "x".repeat(300), "countries": [long]})
	chronicle.refresh()
	await _open_row(_titles()[0])
	await frames(3)
	if panel.table.ids().size() != ChroniclePanel.LIMIT or not panel.empty_list.visible or not panel.empty_list.text.contains(str(ChroniclePanel.LIMIT)):
		return fail("a lista para em %d e avisa: %d" % [ChroniclePanel.LIMIT, panel.table.ids().size()])
	if panel.get_combined_minimum_size().x > 620:
		return fail("a lista alarga a janela: %d" % panel.get_combined_minimum_size().x)
	if DisplayServer.get_name() != "headless":
		await save("cronica_lista")
	panel.details.edit.pressed.emit()
	_choose_end(1)
	await frames(3)
	if panel._scroll.scroll_vertical != 0:
		return fail("o formulário abre do começo")
	if panel.get_combined_minimum_size().x > 620:
		return fail("o formulário alarga a janela: %d" % panel.get_combined_minimum_size().x)
	if DisplayServer.get_name() != "headless":
		await save("cronica_formulario")
	panel.cancel_button.pressed.emit()
	await frames(3)
	if not panel.list_box.visible or panel.form_box.visible:
		return fail("cancelar volta para a tabela")
	ok("a lista para em %d linhas e avisa; nomes e textos compridos cabem na largura da janela" % ChroniclePanel.LIMIT)
