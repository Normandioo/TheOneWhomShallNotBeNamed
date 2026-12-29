extends VBoxContainer
## O resumo da ficha: uma linha por assunto ("Território · 913 mil km² · 4 divisões"). A seta abre alguns fatos curtos ali mesmo; o botão no
## fim da linha abre a janela do assunto, onde se vê a lista inteira e se edita. Só mostra e pede.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")
const LayerPanel = preload("res://scripts/ui/layer_panel.gd")
const Calendar = preload("res://scripts/world/calendar.gd")

signal opened(target: String)  # uma página da ficha, ou CITIES e CHRONICLE (as tabelas do mundo, já filtradas neste país)
signal entity_opened(id: int)

const CITIES := "Cidades"
const CHRONICLE := "Crônica"
const COVERED := ["pais", "provincia", "municipio"]
const FACTS := 5  # quantas linhas de uma lista cabem no resumo; o resto está na janela
const CATEGORY_LABEL := {"cultura": "Cultura", "etnia": "Etnia", "raca": "Raça", "religiao": "Religião", "idioma": "Idioma"}

var lines := {}          # assunto -> {fold, summary, open, facts, values}
var _unfolded := {}      # assunto -> aberto: continua ao trocar de cadastro
var _sheet := {}
var _geo := {}
var _calendars := {}
var _cities: Array = []
var _events: Array = []
var _queued := false


func _init() -> void:
	add_theme_constant_override("separation", 0)


func show_sheet(sheet: Dictionary, geo: Dictionary, calendars: Dictionary) -> void:
	if int(sheet.id) != int(_sheet.get("id", 0)):
		_cities = []
		_events = []
	_sheet = sheet
	_geo = geo
	_calendars = calendars
	_draw_lines()


## As cidades deste país, no formato do cities_controller.
func show_cities(rows: Array) -> void:
	_cities = rows
	_soon()


## Os acontecimentos deste país (Registry.Chronicle), do mais novo ao mais antigo.
func show_events(events: Array) -> void:
	_events = events
	_soon()


## O relógio andou: só as datas da linha Calendários mudam. texts: id do uso -> texto.
func show_calendar_dates(texts: Dictionary) -> void:
	var uses: Array = _calendars.get("uses", [])
	for i in uses.size():
		if texts.has(int(uses[i].use_id)) and lines.has("Calendários"):
			uses[i].text = texts[int(uses[i].use_id)]
			lines["Calendários"].values[i].text = uses[i].text


## As cidades e a crônica chegam logo depois da ficha: um desenho só.
func _soon() -> void:
	if not _queued:
		_queued = true
		_draw_lines.call_deferred()


func _draw_lines() -> void:
	_queued = false
	if _sheet.is_empty():
		return
	for c in get_children():
		remove_child(c)
		c.queue_free()
	lines.clear()
	var kind := String(_sheet.kind)
	_identity()
	if _geo.has("territory") or kind in COVERED:
		_territory()
	elif not _geo.is_empty():
		var places: int = _sheet.presences.size()
		_line("Lugares", _count(places, "lugar", "lugares"), "Lugares", "place", [])
	if kind in COVERED:
		_people()
	if not _geo.is_empty():
		_population()
	if kind == "pais":
		_city_line()
		_money()
	_relations()
	if kind == "pais":
		_chronicle()
	if not _calendars.is_empty():
		_line("Calendários", _count(_calendars.uses.size(), "em uso", "em uso"), "Calendários", "calendar",
			_calendars.uses.map(func(u): return [String(u.name), String(u.text)]))


# --- os assuntos ------------------------------------------------------------------------------------------------------

func _identity() -> void:
	var facts: Array = []
	if String(_sheet.summary).strip_edges() != "":
		facts.append(["Resumo", String(_sheet.summary).strip_edges()])
	for f in _sheet.fields:
		if f.state == "known" and String(f.value) != "" and facts.size() < FACTS:
			var value := String(f.value)
			facts.append([String(f.label), {"true": "Sim", "false": "Não"}.get(value, value + (" " + String(f.unit) if f.unit != "" else ""))])
	if not _sheet.tags.is_empty():
		facts.append(["Etiquetas", ", ".join(PackedStringArray(_sheet.tags))])
	var known: int = _sheet.fields.filter(func(f): return f.state != "unfilled").size()
	_line("Dados", UiKit.entry_label(String(_sheet.kind), String(_sheet.get("label", ""))) + "  ·  " + _count(known, "campo preenchido", "campos preenchidos"), "Ficha", "file", facts)


func _territory() -> void:
	var area := float(_geo.get("territory", {}).get("area_km2", 0.0))
	var total := 0
	for d in _geo.get("division", []):
		total += 1 + d.children.size()
	var parts := ["%s km²" % short(area) if area > 0.0 else "sem área pintada"]
	var facts: Array = [["Área", "%s km²" % _full(area) if area > 0.0 else "—"]]
	if String(_sheet.kind) in ["pais", "provincia"]:
		parts.append(_count(total, "divisão", "divisões"))
		facts.append(["Subdivisões", _count(total, "divisão", "divisões"), "Subdivisões"])
	facts.append(["Lugares", _count(_sheet.presences.size(), "lugar", "lugares"), "Lugares"])
	for p in _sheet.presences:
		if p.role == "capital":
			facts.append(["Capital", String(p.place)])
			break
	_line("Território", "  ·  ".join(parts), "Território", "area", facts)


func _people() -> void:
	var facts: Array = []
	var first := ""
	for category in CATEGORY_LABEL:
		var rows: Array = _geo.get("composition", {}).get(category, [])
		if rows.is_empty():
			continue
		var text := "%s %d%%" % [rows[0].name, roundi(float(rows[0].share) * 100.0)]
		if first == "":
			first = text
		facts.append([CATEGORY_LABEL[category], text + ("  (+%d)" % (rows.size() - 1) if rows.size() > 1 else "")])
	_line("Povo", first if first != "" else "nada pintado ainda", "Povo", "culture", facts)


func _population() -> void:
	var pop: Dictionary = _sheet.population
	var facts: Array = []
	if pop.has_total:
		facts.append(["Total", _full(pop.total)])
		facts.append(["Fora das cidades" if pop.outside >= 0.0 else "Passam do total", _full(absf(pop.outside))])
	_line("População", short(pop.total) if pop.has_total else "sem total", "População", "population", facts)


func _city_line() -> void:
	var biggest := _cities.filter(func(c): return c.population != null)
	biggest.sort_custom(func(a, b): return a.population > b.population)
	_line(CITIES, _count(_cities.size(), "cidade", "cidades"), CITIES, "economy",
		biggest.slice(0, FACTS).map(func(c): return [String(c.name), _full(c.population)]))


func _money() -> void:
	var money: Dictionary = _sheet.get("money", {})
	if money.is_empty():
		return
	var facts: Array = []
	if money.uses != "":
		facts.append(["Imposto sobre vendas", ("%s%%" % money.tax).replace(".0%", "%").replace(".", ",")])
		facts.append(["Vendas no mês", _full(money.made)])
	for p in money.purses:
		facts.append(["Cofre do país", "%s %s" % [_full(p.treasury), p.name]])
	_line("Moeda", String(money.uses) if money.uses != "" else "sem moeda", "Governo", "economy", facts)


func _relations() -> void:
	if String(_sheet.kind) != "pais":
		_line("Relações", _count(_sheet.links.size(), "vínculo", "vínculos"), "Governo", "government", [])
		return
	var counts := {}
	for r in _sheet.diplomacy:
		counts[String(r.label)] = counts.get(String(r.label), 0) + 1
	var parts := counts.keys().map(func(k): return "%s: %d" % [k, counts[k]])
	_line("Diplomacia", "  ·  ".join(parts) if not parts.is_empty() else "neutro com todos", "Governo", "government",
		_sheet.diplomacy.slice(0, FACTS).map(func(r): return [String(r.label), String(r.other_name), int(r.other_id)]))


func _chronicle() -> void:
	_line(CHRONICLE, _count(_events.size(), "acontecimento", "acontecimentos"), CHRONICLE, "chronicle",
		_events.slice(0, FACTS).map(func(e): return [Calendar.short(int(e.from)), String(e.title)]))


# --- as peças ---------------------------------------------------------------------------------------------------------

## facts: [nome, valor, alvo]; o alvo (se houver) faz do valor um botão: um texto abre a janela, um número abre a ficha desse cadastro.
func _line(title: String, summary: String, target: String, icon: String, facts: Array) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	add_child(row)
	var fold := Button.new()
	fold.flat = true
	fold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fold.custom_minimum_size.y = 32
	fold.disabled = facts.is_empty()
	fold.accessibility_name = "%s: %s" % [title, summary]
	fold.tooltip_text = summary
	row.add_child(fold)
	var inside := HBoxContainer.new()  # o nome em negrito e o resumo, dentro do mesmo botão
	inside.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inside.add_theme_constant_override("separation", 6)
	inside.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fold.add_child(inside)
	var arrow := TextureRect.new()
	arrow.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	arrow.custom_minimum_size.x = 16
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.modulate = Color(UiKit.ACCENT, 0.0 if facts.is_empty() else 1.0)
	inside.add_child(arrow)
	var name_label := _text(inside, title)
	name_label.add_theme_font_override("font", UiKit.bold_font())
	var summary_label := _text(inside, summary)
	summary_label.add_theme_color_override("font_color", UiKit.MUTED)
	summary_label.clip_text = true
	summary_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	summary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var open := Button.new()
	open.icon = UiIcons.get_icon(icon, 18)
	UiKit.tint_icon(open, icon)
	open.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	open.custom_minimum_size = Vector2(34, 28)
	open.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	open.tooltip_text = "Abrir a janela %s" % title
	open.accessibility_name = open.tooltip_text
	open.pressed.connect(func() -> void: opened.emit(target))
	row.add_child(open)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_bottom", 6)
	add_child(margin)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 2)
	margin.add_child(grid)
	var values: Array = []
	for fact in facts:
		var caption := _text(grid, fact[0])
		caption.add_theme_color_override("font_color", UiKit.MUTED)
		caption.custom_minimum_size.x = 118
		caption.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		if fact.size() > 2:
			var link := LinkButton.new()
			link.text = fact[1]
			link.tooltip_text = "Abrir a ficha" if fact[2] is int else "Abrir a janela %s" % fact[2]
			for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
				link.add_theme_color_override(state, UiKit.ACCENT)
			var to = fact[2]
			link.pressed.connect(func() -> void:
				if to is int:
					entity_opened.emit(to)
				else:
					opened.emit(to))
			grid.add_child(link)
		else:
			var value := _text(grid, fact[1])
			value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			values.append(value)
	var show_facts := func(on: bool) -> void:
		margin.visible = on
		arrow.texture = UiIcons.get_icon("chevron_down" if on else "chevron_right", 14)
	show_facts.call(_unfolded.get(title, false) and not facts.is_empty())
	fold.pressed.connect(func() -> void:
		_unfolded[title] = not margin.visible
		show_facts.call(not margin.visible))
	var rule := ColorRect.new()
	rule.color = Color(UiKit.INK, 0.1)
	rule.custom_minimum_size.y = 1
	add_child(rule)
	lines[title] = {"fold": fold, "summary": summary_label, "open": open, "facts": margin, "values": values}


func _text(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


static func _count(n: int, one: String, many: String) -> String:
	return "%d %s" % [n, one if n == 1 else many]


static func _full(v: float) -> String:
	return LayerPanel._thousands(roundi(v))


## 4.820.000 -> "4,8 mi"; 913.204 -> "913 mil"; abaixo de dez mil, o número inteiro.
static func short(v: float) -> String:
	if v >= 999500.0:
		return ("%.1f mi" % (v / 1000000.0)).replace(".0 ", " ").replace(".", ",")
	return "%d mil" % roundi(v / 1000.0) if v >= 10000.0 else _full(v)
