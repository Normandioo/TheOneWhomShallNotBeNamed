extends Tree
## A tabela das janelas (Crônica, Países): clicar no título de uma coluna ordena por ela; cada linha pode ter um quadradinho de cor e botões
## no fim. Só mostra e avisa; os avisos são adiados, porque quem reage costuma refazer a tabela (dentro do clique, o Tree cai no Linux).

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")

signal row_selected(id: int)
signal row_action(id: int, key: String)

const STRIPE := Color(0.55, 0.42, 0.48, 0.13)
const SWATCH := 12

var _columns: Array  # {key, title, width (0 = estica), number (alinhado à direita; começa do maior), text: func(linha) -> String}
var _actions: Array  # {key, icon, tip}: os botões no fim de cada linha
var _rows: Array = []  # {id, color (se houver), e o valor cru de cada coluna em `key`: é ele que ordena; null fica no fim}
var _items := {}     # id -> TreeItem
var _selected := 0
var _sort_key := ""
var _descending := false
var _silent := false
static var _square: ImageTexture


func _init(columns: Array, actions: Array, sort_key: String, descending := false) -> void:
	_columns = columns
	_actions = actions
	_sort_key = sort_key
	_descending = descending
	hide_root = true
	select_mode = Tree.SELECT_ROW
	column_titles_visible = true
	add_theme_constant_override("item_margin", 0)  # sem o recuo de árvore: o texto começa embaixo do título da coluna
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size.y = 150
	self.columns = columns.size() + (0 if actions.is_empty() else 1)
	for i in self.columns:
		var fixed: float = columns[i].get("width", 0) if i < columns.size() else actions.size() * 26 + 6
		set_column_expand(i, fixed == 0)
		set_column_custom_minimum_width(i, int(fixed) if fixed > 0 else 90)
		set_column_clip_content(i, true)
		set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_RIGHT if i < columns.size() and columns[i].get("number", false) else HORIZONTAL_ALIGNMENT_LEFT)
	_show_titles()
	column_title_clicked.connect(func(i: int, mouse: int) -> void:
		if mouse == MOUSE_BUTTON_LEFT and i < _columns.size():
			sort_by(_columns[i].key))
	item_selected.connect(func() -> void:
		if not _silent and get_selected() != null:
			_selected = int(get_selected().get_metadata(0))
			row_selected.emit.call_deferred(_selected))
	button_clicked.connect(func(item: TreeItem, _column: int, button: int, _mouse: int) -> void:
		row_action.emit.call_deferred(int(item.get_metadata(0)), String(_actions[button].key)))


## Ordena pela coluna; a mesma coluna de novo inverte. Os números começam do maior.
func sort_by(key: String) -> void:
	if key == _sort_key:
		_descending = not _descending
	else:
		_sort_key = key
		_descending = _columns.any(func(c): return c.key == key and c.get("number", false))
	_show_titles()
	_draw_rows()


func show_rows(rows: Array) -> void:
	_rows = rows
	_draw_rows()


## Marca a linha e rola até ela, sem avisar (0 = nenhuma).
func select_id(id: int) -> void:
	if id == _selected and (id == 0 or (get_selected() != null and int(get_selected().get_metadata(0)) == id)):
		return  # já está: rolar de novo tiraria a tabela de onde o usuário a deixou
	_selected = id
	_silent = true
	deselect_all()
	if _items.has(id):
		_items[id].select(0)
		scroll_to_item(_items[id])
	_silent = false


## Troca o título de uma coluna.
func set_title(key: String, title: String) -> void:
	for c in _columns:
		if c.key == key:
			c.title = title
	_show_titles()


## Os ids na ordem da tela.
func ids() -> Array:
	return _items.keys()


func _show_titles() -> void:
	for i in _columns.size():
		var c: Dictionary = _columns[i]
		set_column_title(i, c.title + ((" ▾" if _descending else " ▴") if c.key == _sort_key else ""))


func _draw_rows() -> void:
	var order := range(_rows.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var x = _rows[a].get(_sort_key)
		var y = _rows[b].get(_sort_key)
		if x == null or y == null:
			return a < b if x == null and y == null else x != null
		if x is String:
			var c: int = x.naturalnocasecmp_to(y)
			return a < b if c == 0 else (c > 0) == _descending
		return a < b if x == y else (x > y) == _descending)
	_silent = true
	clear()
	_items.clear()
	var root := create_item()
	for n in order.size():
		var row: Dictionary = _rows[order[n]]
		var item := create_item(root)
		item.set_metadata(0, int(row.id))
		_items[int(row.id)] = item
		for i in _columns.size():
			var text: String = _columns[i].text.call(row)
			item.set_text(i, text)
			item.set_tooltip_text(i, text)
			if _columns[i].get("number", false):
				item.set_text_alignment(i, HORIZONTAL_ALIGNMENT_RIGHT)
		if row.has("color"):
			item.set_icon(0, _swatch())
			item.set_icon_modulate(0, row.color)
		for i in _actions.size():
			item.add_button(columns - 1, UiIcons.get_icon(_actions[i].icon, 16), i, false, _actions[i].tip)
			item.set_button_color(columns - 1, i, UiKit.INK)
		if n % 2 == 1:
			for i in columns:
				item.set_custom_bg_color(i, STRIPE)
	if _items.has(_selected):
		_items[_selected].select(0)
	_silent = false


static func _swatch() -> ImageTexture:
	if _square == null:
		var image := Image.create(SWATCH, SWATCH, false, Image.FORMAT_RGBA8)
		image.fill(Color(0.35, 0.35, 0.35))
		image.fill_rect(Rect2i(1, 1, SWATCH - 2, SWATCH - 2), Color.WHITE)
		_square = ImageTexture.create_from_image(image)
	return _square
