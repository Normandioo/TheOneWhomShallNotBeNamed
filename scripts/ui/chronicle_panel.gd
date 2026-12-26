extends PanelContainer
## A janela da Crônica: a tabela dos acontecimentos do mundo, com busca e filtros (país, tipo e anos), e o formulário de um acontecimento.
## Clicar numa linha mostra embaixo o texto, os países e os botões de ir à data e ver no mapa. Só mostra e pede: quem lê e grava é o
## chronicle_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const DataTable = preload("res://scripts/ui/data_table.gd")
const Calendar = preload("res://scripts/world/calendar.gd")
const DateField = preload("res://scripts/ui/date_field.gd")
const EntityPicker = preload("res://scripts/ui/entity_picker.gd")
const DivisionNamePicker = preload("res://scripts/ui/division_name_picker.gd")

signal filters_changed
signal new_requested
signal edit_requested(id: int)
signal date_requested(t: int)
signal map_requested(lat: float, lon: float)
signal country_requested(id: int)           # abrir a ficha de um país citado
signal save_requested(event: Dictionary)    # no formato de Registry.SaveEvent; já com datas que valem
signal delete_requested(id: int)
signal place_requested                      # o próximo clique no globo é o lugar
signal cancel_requested                     # Esc com um clique esperado
signal tutorial_requested  # o botão "?" da barra da janela

const WIDTH := 340
const LIMIT := 1000  # shortcut: linhas lidas do banco, o resto se acha pelos filtros; numa crônica maior, levar a busca por texto ao banco
const ALWAYS := -9223372036854775807 - 1
const FOREVER := 9223372036854775807
const KINDS := ["Guerra", "Batalha", "Tratado", "Aliança", "Casamento", "Coroação", "Revolta", "Fundação", "Descoberta", "Catástrofe"]
const NO_KIND := "Sem tipo"
const MAX_YEAR := 1000000  # o mesmo limite do campo de data

var waiting := false
var message: Label
var list_box: VBoxContainer
var new_button: Button
var filter_country: EntityPicker
var filter_chip: Button           # o país filtrado: clicar tira o filtro
var filter_kind: OptionButton
var filter_from: LineEdit
var filter_to: LineEdit
var query: LineEdit               # no título, no texto e nos países
var table: DataTable
var detail_box: VBoxContainer     # o que está escrito na linha escolhida
var details := {}                 # os botões dela: date, map (se há lugar), edit
var totals: Label
var empty_list: Label
var form_box: VBoxContainer
var form_title: Label
var edit_title: LineEdit
var edit_kind: DivisionNamePicker
var form_chips: HFlowContainer    # os países do acontecimento: clicar tira
var form_country: EntityPicker
var edit_from: DateField
var edit_end: OptionButton        # um momento só | até… | ainda em curso
var edit_to: DateField
var edit_text: TextEdit
var place_label: Label
var place_button: Button
var clear_place: Button
var save_button: Button
var cancel_button: Button
var delete_button: Button
var _country := 0                 # o país do filtro
var _bad_year := false            # um ano do filtro não é um número
var _kind_slot: HBoxContainer
var _form := {}                   # o acontecimento no formulário (id, countries, lat e lon; o resto está nos controles)
var _events: Array = []           # os lidos com os filtros, antes da busca por texto
var _open := 0                    # a linha escolhida
var _detail_card: PanelContainer
var _scroll: ScrollContainer


func _init() -> void:
	visible = false
	add_theme_stylebox_override("panel", UiKit.panel_style())
	custom_minimum_size = Vector2(WIDTH, 0)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	var box := _column(_scroll, 10)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	message = _note(box, "")
	message.add_theme_color_override("font_color", UiKit.WARN_INK)
	message.hide()
	_build_list(box)
	_build_form(box)
	show_list()


func show_message(text: String) -> void:
	message.text = text
	message.visible = text != ""


# --- a lista -----------------------------------------------------------------------------------------------------

func _build_list(box: VBoxContainer) -> void:
	list_box = _column(box, 6)
	list_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table = DataTable.new([
		{"key": "from", "title": "Início", "width": 104, "text": func(e): return Calendar.short(int(e.from))},
		{"key": "to", "title": "Fim", "width": 104, "text": _end_text},
		{"key": "title", "title": "Acontecimento", "text": func(e): return e.title},
		{"key": "kind", "title": "Tipo", "width": 100, "text": func(e): return e.kind},
	], [{"key": "edit", "icon": "border", "tip": "Editar"}, {"key": "delete", "icon": "trash", "tip": "Apagar (Ctrl+Z desfaz)"}], "from", true)
	table.row_selected.connect(_show_detail)
	table.row_action.connect(func(id: int, key: String) -> void: edit_requested.emit(id) if key == "edit" else delete_requested.emit(id))
	list_box.add_child(table)
	_detail_card = PanelContainer.new()
	_detail_card.add_theme_stylebox_override("panel", UiKit.card_style())
	list_box.add_child(_detail_card)
	detail_box = _column(_detail_card, 6)
	empty_list = _note(list_box, "")
	totals = _note(list_box, "")
	filter_country = EntityPicker.new("Filtrar por país", "pais")
	filter_country.picked.connect(func(id: int) -> void: _filter_country(id, filter_country.picked_name))
	list_box.add_child(filter_country)
	filter_chip = _button(list_box, "", func() -> void: _filter_country(0, ""))
	filter_chip.tooltip_text = "Tirar o filtro de país"
	filter_chip.clip_text = true
	filter_chip.hide()
	var row := _row(list_box)
	query = LineEdit.new()
	query.placeholder_text = "Buscar"
	query.accessibility_name = "Buscar na crônica"
	query.tooltip_text = "No título, no texto e nos países"
	query.clear_button_enabled = true
	query.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	query.text_changed.connect(func(_t: String) -> void: _show_rows())
	row.add_child(query)
	filter_kind = OptionButton.new()
	filter_kind.accessibility_name = "Filtrar por tipo"
	filter_kind.fit_to_longest_item = false
	filter_kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter_kind.item_selected.connect(func(_i: int) -> void: filters_changed.emit())
	row.add_child(filter_kind)
	filter_from = _year(row, "do ano")
	filter_to = _year(row, "ao ano")
	show_kinds([])
	new_button = _button(list_box, "＋ Novo acontecimento", func() -> void: new_requested.emit())
	new_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UiKit.primary(new_button)


func _year(row: HBoxContainer, hint: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.accessibility_name = "Filtrar: " + hint
	e.tooltip_text = "Só o que tocou esses anos (vazio = sem limite)"
	e.max_length = 8
	e.custom_minimum_size.x = 74
	e.text_changed.connect(func(_t: String) -> void: filters_changed.emit())
	row.add_child(e)
	return e


func _filter_country(id: int, country: String) -> void:
	_country = id
	filter_chip.text = country + "  ✕"
	filter_chip.visible = id != 0
	filter_country.visible = id == 0
	filters_changed.emit()


## Os tipos já usados, no menu do filtro. O escolhido continua, a não ser que tenha deixado de existir.
func show_kinds(kinds: Array) -> void:
	var keep := filter_kind.get_item_text(filter_kind.selected) if filter_kind.selected > 0 else ""
	filter_kind.clear()
	filter_kind.add_item("Todos os tipos")
	for k in kinds:
		filter_kind.add_item(k)
	filter_kind.select(maxi(kinds.find(keep) + 1, 0))


## O que os filtros pedem: {country, kind, from, to}, com o ano final inteiro. Um ano mal escrito não limita nada, e o aviso diz.
func filters() -> Dictionary:
	var out := {"country": _country, "kind": filter_kind.get_item_text(filter_kind.selected) if filter_kind.selected > 0 else "", "from": ALWAYS, "to": FOREVER}
	_bad_year = false
	for pair in [[filter_from, "from"], [filter_to, "to"]]:
		var text: String = pair[0].text.strip_edges()
		if text.is_valid_int() and absi(int(text)) <= MAX_YEAR:
			out[pair[1]] = Calendar.to_seconds(int(text), 1, 1) if pair[1] == "from" else Calendar.to_seconds(int(text) + 1, 1, 1) - 1
		elif text != "":
			_bad_year = true
	return out


## events: Registry.Chronicle com os filtros aplicados; pode vir uma linha a mais que LIMIT, para avisar que há mais.
func show_events(events: Array) -> void:
	_events = events
	_show_rows()


## As linhas lidas que têm o texto da busca, e os avisos de lista vazia, cortada ou de ano mal escrito.
func _show_rows() -> void:
	var text := query.text.strip_edges()
	var shown := _events.slice(0, LIMIT)
	if text != "":
		shown = shown.filter(func(e): return ([e.title, e.text] + e.countries.map(func(c): return c.name)).any(func(t): return t.containsn(text)))
	table.show_rows(shown)
	totals.text = "Acontecimentos: %d" % shown.size()
	totals.visible = not shown.is_empty()
	_show_detail(_open)
	var filtering := text != "" or _country != 0 or filter_kind.selected > 0 or filter_from.text != "" or filter_to.text != ""
	empty_list.visible = _bad_year or shown.is_empty() or _events.size() > LIMIT
	if _bad_year:
		empty_list.text = "O ano do filtro é um número, como 120."
	elif _events.size() > LIMIT:
		empty_list.text = "Só os %d mais novos foram lidos: use o tipo, o país e os anos para achar os outros." % LIMIT
	else:
		empty_list.text = "Nada com esses filtros." if filtering else "A crônica está vazia. Escreva o que aconteceu no mundo: guerras, tratados, fundações, catástrofes."


## O texto, os países e os botões da linha escolhida, embaixo da tabela. Uma linha que saiu da tabela não mostra nada.
func _show_detail(id: int) -> void:
	_open = id
	for child in detail_box.get_children():
		detail_box.remove_child(child)
		child.queue_free()
	details = {}
	var found := _events.filter(func(e): return int(e.id) == id and int(e.id) in table.ids())
	_detail_card.visible = not found.is_empty()
	if found.is_empty():
		return
	var e: Dictionary = found[0]
	var title := _note(detail_box, e.title)
	title.add_theme_font_override("font", UiKit.bold_font())
	title.add_theme_font_size_override("font_size", 15)
	var scroll := ScrollContainer.new()  # um texto comprido rola aqui, sem empurrar a tabela
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 19.0 * clampi(ceili(e.text.length() / 70.0) + e.text.count("\n"), 1, 4)
	detail_box.add_child(scroll)
	_note(scroll, e.text if e.text != "" else "Sem texto.").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var actions := HFlowContainer.new()
	detail_box.add_child(actions)
	details.date = _button(actions, "Ir à data", func() -> void: date_requested.emit(int(e.from)))
	details.date.tooltip_text = "Mostrar o mundo em %s" % Calendar.format(int(e.from))
	if e.has("lat"):
		details.map = _button(actions, "Ver no mapa", func() -> void: map_requested.emit(e.lat, e.lon))
		details.map.tooltip_text = place_text(e.lat, e.lon)
	details.edit = _button(actions, "Editar", func() -> void: edit_requested.emit(int(e.id)))
	for c in e.countries:
		_button(actions, _short(c.name), func() -> void: country_requested.emit(int(c.id))).tooltip_text = "Abrir a ficha de %s" % c.name


## A tabela passa a mostrar esta linha escolhida.
func open_event(id: int) -> void:
	table.select_id(id)
	_show_detail(id)


static func _end_text(e: Dictionary) -> String:
	if int(e.to) == FOREVER:
		return "em curso"
	var to := Calendar.short(int(e.to))
	return "" if to == Calendar.short(int(e.from)) else to


static func place_text(lat: float, lon: float) -> String:
	return ("Lat %.2f° %s · lon %.2f° %s" % [absf(lat), "N" if lat >= 0.0 else "S", absf(lon), "L" if lon >= 0.0 else "O"]).replace(".", ",")


# --- o formulário ------------------------------------------------------------------------------------------------

func _build_form(box: VBoxContainer) -> void:
	form_box = _column(box, 8)
	form_title = _heading(form_box, "")
	edit_title = LineEdit.new()
	edit_title.placeholder_text = "Título (ex.: Guerra do Sal)"
	edit_title.accessibility_name = "Título"
	form_box.add_child(edit_title)
	_kind_slot = _row(form_box)
	_caption(_kind_slot, "Tipo")
	_caption(form_box, "Países envolvidos")
	form_chips = HFlowContainer.new()
	form_box.add_child(form_chips)
	form_country = EntityPicker.new("acrescentar um país", "pais")
	form_country.picked.connect(func(id: int) -> void:
		_form.countries.append({"id": id, "name": form_country.picked_name})
		_show_countries())
	form_box.add_child(form_country)
	var start := _row(form_box)
	_caption(start, "Começo")
	edit_from = DateField.new()
	edit_from.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start.add_child(edit_from)
	var end := _row(form_box)
	_caption(end, "Fim")
	edit_end = OptionButton.new()
	edit_end.accessibility_name = "Fim"
	edit_end.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for option in ["Um momento só", "Até…", "Ainda em curso"]:
		edit_end.add_item(option)
	end.add_child(edit_end)
	edit_to = DateField.new()
	form_box.add_child(edit_to)
	edit_end.item_selected.connect(func(i: int) -> void:
		if i == 1 and edit_from.value() != Calendar.INVALID:
			edit_to.set_value(edit_from.value())
		edit_to.visible = i == 1)
	edit_text = TextEdit.new()
	edit_text.placeholder_text = "O que aconteceu"
	edit_text.accessibility_name = "Texto"
	edit_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	edit_text.custom_minimum_size.y = 110
	form_box.add_child(edit_text)
	place_label = _note(form_box, "")
	var place := HFlowContainer.new()
	form_box.add_child(place)
	place_button = _button(place, "Escolher no globo", func() -> void: place_requested.emit())
	clear_place = _button(place, "Tirar o lugar", func() -> void:
		_form.erase("lat")
		_form.erase("lon")
		_show_place())
	var actions := HFlowContainer.new()
	form_box.add_child(actions)
	save_button = _button(actions, "Gravar", _save)
	UiKit.primary(save_button)
	cancel_button = _button(actions, "Cancelar", show_list)
	delete_button = _button(actions, "Apagar", func() -> void: delete_requested.emit(int(_form.id)))
	delete_button.tooltip_text = "Tirar da crônica (Ctrl+Z desfaz)"


## Mostra o formulário com o acontecimento e (o formato de Registry.Event; id 0 = ainda não gravado). used: os tipos já escritos.
func show_form(e: Dictionary, used: Array) -> void:
	_form = e.duplicate(true)
	_form.id = int(e.get("id", 0))
	form_title.text = "Novo acontecimento" if _form.id == 0 else "Editar acontecimento"
	edit_title.text = e.title
	if edit_kind != null:
		_kind_slot.remove_child(edit_kind)
		edit_kind.queue_free()
	var kinds := [NO_KIND] + KINDS
	for k in used:
		if not k in kinds:
			kinds.append(k)
	edit_kind = DivisionNamePicker.new(e.kind if e.kind != "" else NO_KIND, kinds, "Tipo do acontecimento")
	edit_kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kind_slot.add_child(edit_kind)
	edit_from.set_value(int(e.from))
	edit_end.select(2 if int(e.to) == FOREVER else 0 if int(e.to) == int(e.from) else 1)
	edit_to.visible = edit_end.selected == 1
	if edit_to.visible:
		edit_to.set_value(int(e.to))
	edit_text.text = e.text
	delete_button.visible = _form.id != 0
	_show_countries()
	_show_place()
	show_message("")
	list_box.hide()
	form_box.show()
	_scroll.scroll_vertical = 0
	edit_title.grab_focus.call_deferred()


func show_list() -> void:
	if waiting:
		cancel_requested.emit()
	show_message("")
	form_box.hide()
	list_box.show()


func set_place(lat: float, lon: float) -> void:
	_form.lat = lat
	_form.lon = lon
	_show_place()


func _show_place() -> void:
	place_label.text = "Lugar: " + place_text(_form.lat, _form.lon) if _form.has("lat") else "Sem lugar no mapa."
	clear_place.visible = _form.has("lat")


func _show_countries() -> void:
	for child in form_chips.get_children():
		form_chips.remove_child(child)
		child.queue_free()
	form_country.exclude = _form.countries.map(func(c): return int(c.id))
	for c in _form.countries:
		_button(form_chips, "%s  ✕" % _short(c.name), func() -> void:
			_form.countries = _form.countries.filter(func(x): return int(x.id) != int(c.id))
			_show_countries()).tooltip_text = "Tirar %s" % c.name


## Confere o que foi escrito e pede para gravar. O que está errado vira aviso, e nada se perde do formulário.
func _save() -> void:
	var problem := "Dê um título ao acontecimento." if edit_title.text.strip_edges() == "" else edit_from.problem()
	if problem == "" and edit_end.selected == 1:
		problem = edit_to.problem()
	var from := edit_from.value()
	var to: int = from
	if edit_end.selected == 2:
		to = FOREVER
	elif edit_end.selected == 1:
		to = (Calendar.floordiv(edit_to.value(), Calendar.DAY) + 1) * Calendar.DAY - 1  # o último dia entra inteiro
	if problem == "" and to < from:
		problem = "O fim é antes do começo."
	if problem != "":
		show_message(problem)
		return
	var kind := (edit_kind.edit.text if edit_kind.edit.visible else edit_kind._current).strip_edges()
	var e := {"id": _form.id, "title": edit_title.text, "kind": "" if kind == NO_KIND else kind, "from": from, "to": to, "text": edit_text.text,
		"countries": _form.countries.map(func(c): return int(c.id))}
	if _form.has("lat"):
		e.lat = _form.lat
		e.lon = _form.lon
	save_requested.emit(e)


func _unhandled_key_input(e: InputEvent) -> void:
	if visible and waiting and e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		cancel_requested.emit()
		get_viewport().set_input_as_handled()


## Um botão numa linha que quebra não encolhe: um nome comprido alargaria a janela (a dica traz o nome inteiro).
static func _short(text: String) -> String:
	return text if text.length() <= 36 else text.left(35) + "…"


func _column(parent: Control, separation: int) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", separation)
	parent.add_child(v)
	return v


func _row(parent: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	parent.add_child(h)
	return h


func _heading(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	UiKit.style_heading(l)
	parent.add_child(l)
	return l


func _caption(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 64
	parent.add_child(l)


func _note(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 14)
	parent.add_child(l)
	return l


func _button(parent: Control, text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b
