extends PanelContainer
## A janela Cidades: a tabela das cidades do mundo, com busca, filtros de país e de cultura, totais e médias. Só mostra e pede: quem lê o
## mundo é o cities_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")
const DataTable = preload("res://scripts/ui/data_table.gd")
const LayerPanel = preload("res://scripts/ui/layer_panel.gd")

signal map_requested(place_id: int)
signal edit_requested(place_id: int)
signal delete_requested(place_id: int)
signal new_requested
signal tutorial_requested  # o botão "?" da barra da janela

const NOBODY := "—"  # sem país, ou sem cultura pintada ali

var table: DataTable
var query: LineEdit
var filter_country: OptionButton
var filter_culture: OptionButton
var totals: Label
var new_button: Button
var _rows: Array = []


func _init() -> void:
	visible = false
	add_theme_stylebox_override("panel", UiKit.panel_style())
	custom_minimum_size = Vector2(520, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	table = DataTable.new([
		{"key": "name", "title": "Cidade", "text": func(r): return ("★ " if r.capital else "") + r.name},
		{"key": "country", "title": "País", "width": 110, "text": func(r): return _or_nobody(r.country)},
		{"key": "culture", "title": "Cultura", "width": 110, "text": func(r): return _or_nobody(r.culture)},
		{"key": "population", "title": "População", "width": 100, "number": true, "text": func(r): return _number(r.population)},
		{"key": "workers", "title": "Trabalhadores", "width": 122, "number": true, "text": func(r): return _number(r.workers)},
	], [{"key": "map", "icon": "place", "tip": "Ver no mapa"}, {"key": "edit", "icon": "border", "tip": "Editar: nome, trabalhadores e produção"},
		{"key": "delete", "icon": "trash", "tip": "Excluir (Ctrl+Z desfaz)"}], "population", true)
	table.row_action.connect(func(id: int, key: String) -> void:
		{"map": map_requested, "edit": edit_requested, "delete": delete_requested}[key].emit(id))
	box.add_child(table)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	query = LineEdit.new()
	query.placeholder_text = "Buscar cidade"
	query.accessibility_name = "Buscar na tabela de cidades"
	query.clear_button_enabled = true
	query.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	query.text_changed.connect(func(_t: String) -> void: _show())
	row.add_child(query)
	filter_country = _filter(row, "Filtrar por país")
	filter_culture = _filter(row, "Filtrar por cultura")
	totals = Label.new()
	totals.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(totals)
	new_button = Button.new()
	new_button.text = "Nova cidade"
	new_button.icon = UiIcons.get_icon("plus", 16)
	new_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	new_button.tooltip_text = "Escolha no globo onde ela fica"
	new_button.pressed.connect(func() -> void: new_requested.emit())
	box.add_child(new_button)


## rows: [{id (do lugar), name, capital, country_id, country, culture_id, culture, population, workers, color}]; null = não se sabe.
func show_cities(rows: Array) -> void:
	_rows = rows
	_fill(filter_country, "Todos os países", "country")
	_fill(filter_culture, "Todas as culturas", "culture")
	_show()


## Deixa só as cidades de um país, sem os outros filtros. Um país sem nenhuma mostra a tabela vazia.
func show_only(country_id: int, country: String) -> void:
	query.text = ""
	filter_culture.select(0)
	_choose(filter_country, country_id, country)
	_show()


func _filter(row: HBoxContainer, tip: String) -> OptionButton:
	var o := OptionButton.new()
	o.accessibility_name = tip
	o.tooltip_text = tip
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = 176
	o.item_selected.connect(func(_i: int) -> void: _show())
	row.add_child(o)
	o.add_item("")
	o.set_item_metadata(0, -1)
	return o


## As opções são as que existem na tabela; a escolhida continua, mesmo que a última cidade dela tenha saído.
func _fill(o: OptionButton, all: String, key: String) -> void:
	var keep: int = o.get_item_metadata(maxi(o.selected, 0))
	var keep_name := o.get_item_text(maxi(o.selected, 0))
	var names := {}
	for r in _rows:
		names[int(r[key + "_id"])] = _or_nobody(r[key])
	var ids := names.keys()
	ids.sort_custom(func(a, b): return names[a].naturalnocasecmp_to(names[b]) < 0)
	o.clear()
	o.add_item(all)
	o.set_item_metadata(0, -1)
	for id in ids:
		o.add_item("Sem país" if id == 0 and key == "country" else "Sem cultura" if id == 0 else names[id])
		o.set_item_metadata(o.item_count - 1, id)
	_choose(o, keep, keep_name)


func _choose(o: OptionButton, id: int, text: String) -> void:
	if _index_of(o, id) == -1:
		o.add_item(text)
		o.set_item_metadata(o.item_count - 1, id)
	o.select(_index_of(o, id))


func _index_of(o: OptionButton, id: int) -> int:
	for i in o.item_count:
		if o.get_item_metadata(i) == id:
			return i
	return -1


func _show() -> void:
	var text := query.text.strip_edges()
	var country: int = filter_country.get_item_metadata(filter_country.selected)
	var culture: int = filter_culture.get_item_metadata(filter_culture.selected)
	var shown := _rows.filter(func(r): return (text == "" or r.name.containsn(text)) and (country == -1 or r.country_id == country) and (culture == -1 or r.culture_id == culture))
	table.show_rows(shown)
	if _rows.is_empty():
		totals.text = "Nenhuma cidade ainda."
		return
	var counted := shown.filter(func(r): return r.population != null)
	var people: float = counted.reduce(func(acc, r): return acc + r.population, 0.0)
	var workers: float = shown.reduce(func(acc, r): return acc + (r.workers if r.workers != null else 0.0), 0.0)
	totals.text = "Cidades: %d de %d  ·  População: %s  ·  Média: %s  ·  Trabalhadores: %s" % [shown.size(), _rows.size(), _number(people),
		_number(people / counted.size() if not counted.is_empty() else null), _number(workers)]


static func _or_nobody(v) -> String:
	return NOBODY if v == null else v


static func _number(v) -> String:
	return "—" if v == null else LayerPanel._thousands(roundi(v))
