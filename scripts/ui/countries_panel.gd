extends PanelContainer
## A janela Países: uma tabela com a cor, o nome, a capital, a área, a população e as divisões de cada um, com busca e totais.
## Só mostra e pede: quem lê o mundo é o countries_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const DataTable = preload("res://scripts/ui/data_table.gd")
const LayerPanel = preload("res://scripts/ui/layer_panel.gd")

signal country_selected(id: int)
signal map_requested(id: int)

var table: DataTable
var query: LineEdit
var totals: Label
var _rows: Array = []


func _init() -> void:
	visible = false
	add_theme_stylebox_override("panel", UiKit.panel_style())
	custom_minimum_size = Vector2(420, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	table = DataTable.new([
		{"key": "name", "title": "País", "text": func(r): return r.name},
		{"key": "capital", "title": "Capital", "width": 130, "text": func(r): return r.capital if r.capital != null else "—"},
		{"key": "area", "title": "Área (km²)", "width": 110, "number": true, "text": func(r): return _number(r.area)},
		{"key": "population", "title": "População", "width": 110, "number": true, "text": func(r): return _number(r.population)},
		{"key": "divisions", "title": "Divisões", "width": 84, "number": true, "text": func(r): return str(r.divisions)},
	], [{"key": "map", "icon": "place", "tip": "Ver no mapa"}], "name")
	table.row_selected.connect(func(id: int) -> void: country_selected.emit(id))
	table.row_action.connect(func(id: int, _key: String) -> void: map_requested.emit(id))
	box.add_child(table)
	var row := HBoxContainer.new()
	box.add_child(row)
	var caption := Label.new()
	caption.text = "Buscar"
	row.add_child(caption)
	query = LineEdit.new()
	query.placeholder_text = "país ou capital"
	query.accessibility_name = "Buscar na tabela de países"
	query.clear_button_enabled = true
	query.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	query.text_changed.connect(func(_t: String) -> void: _show())
	row.add_child(query)
	totals = Label.new()
	totals.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(totals)


## rows: [{id, name, color, capital, area, population, divisions}]; null = não se sabe.
func show_countries(rows: Array) -> void:
	_rows = rows
	_show()


func _show() -> void:
	var text := query.text.strip_edges()
	var shown := _rows.filter(func(r): return text == "" or r.name.containsn(text) or (r.capital != null and r.capital.containsn(text)))
	table.show_rows(shown)
	if _rows.is_empty():
		totals.text = "Nenhum país ainda. Pinte um no mapa (tecla T)."
		return
	var sum := func(key: String) -> float: return shown.reduce(func(acc, r): return acc + (r[key] if r[key] != null else 0.0), 0.0)
	totals.text = "Países: %d de %d  ·  Área: %s km²  ·  População: %s" % [shown.size(), _rows.size(), _number(sum.call("area")), _number(sum.call("population"))]


static func _number(v) -> String:
	return "—" if v == null else LayerPanel._thousands(roundi(v))
