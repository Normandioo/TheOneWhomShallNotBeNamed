extends RefCounted
## As janelas soltas. Leva cada botão do menu à janela dele, arruma as janelas abertas (várias ao mesmo tempo) e põe na ficha os avisos do
## que falta no cadastro dela. Não guarda dado do mundo: lê o que o DomainHub releu.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")
const LayerPanel = preload("res://scripts/ui/layer_panel.gd")
const WindowBar = preload("res://scripts/ui/window_bar.gd")

signal layout_changed

## aviso do selecionado -> página da ficha
const PAGE := {"ficha": "Ficha", "governo": "Governo", "povo": "Povo", "populacao": "População", "territorio": "Território", "divisoes": "Subdivisões"}
const COVERED := ["pais", "provincia", "municipio"]
const GAP := 8.0  # entre as janelas, e entre elas e a borda da tela

var alerts := HFlowContainer.new()  # os avisos do selecionado, no começo da ficha
var layer := Control.new()         # as janelas, da de trás para a da frente (o Main a põe no HUD)
var bars := {}                     # chave da janela -> WindowBar
var _set_open := {}                # chave da janela -> func(open: bool)
var _top
var _hub
var _sheet
var _territories
var _shown := 0  # o cadastro da ficha; 0 = nenhum


## Um painel vira janela solta. set_open(open: bool): como ela se abre e se fecha (cada uma larga o que estava fazendo).
func add(key: String, panel: PanelContainer, title: String, size: Vector2, set_open: Callable) -> void:
	var bar := WindowBar.new(panel, title, size)
	bars[key] = bar
	_set_open[key] = set_open
	layer.add_child(panel)
	bar.close_requested.connect(set_open.bind(false))
	bar.changed.connect(func() -> void: layout_changed.emit())
	panel.visibility_changed.connect(_on_window.bind(bar))
	panel.minimum_size_changed.connect(func() -> void: layout_changed.emit.call_deferred())  # um texto que ainda não tem largura pede altura demais por um quadro


func setup(top_hud, hub, search, territories) -> void:
	_top = top_hud
	_hub = hub
	_sheet = hub.sheet
	_territories = territories
	alerts.add_theme_constant_override("h_separation", 6)
	alerts.add_theme_constant_override("v_separation", 6)
	_sheet.add_notices(alerts)
	_top.window_pressed.connect(press)
	_hub.sheet_loaded.connect(func(sheet: Dictionary, geo: Dictionary) -> void:
		var other: bool = _shown != int(sheet.id)
		_shown = int(sheet.id)
		bars["sheet"].set_title(String(sheet.name))
		for page in _sheet.PAGES:
			bars["sheet_" + page].set_title("%s · %s" % [sheet.name, _sheet.PAGES[page][0]])
		if other:  # reler o mesmo cadastro (o relógio andou) não puxa a ficha para a frente
			_sheet.move_to_front()
		_set_alerts(_warnings(sheet, geo, String(sheet.kind) in COVERED)))
	_hub.selection_cleared.connect(func() -> void:
		_shown = 0)
	search.entity_chosen.connect(func(_id: int) -> void: reveal("sheet"))
	_sheet.page_changed.connect(func(page: String) -> void: reveal("sheet_" + page))
	_mark()


## Um botão do menu.
func press(key: String) -> void:
	toggle(key)
	_mark()


## Abre a janela de uma página da ficha do selecionado; com ela já à vista, fecha.
func press_page(key: String) -> void:
	if _hub.current() == 0:
		return
	if _sheet.is_page_open(PAGE[key]):
		toggle("sheet_" + PAGE[key])
	else:
		_show_page(PAGE[key])


## O botão de uma janela: fechada, abre; minimizada ou atrás de outra, vem para a frente; à vista, fecha.
func toggle(key: String) -> void:
	var bar: WindowBar = bars[key]
	if bar.panel.visible and (bar.minimized or _covered(bar.panel)):
		reveal(key)
	else:
		_set_open[key].call(not bar.panel.visible)


func _covered(panel: Control) -> bool:
	return layer.get_children().slice(panel.get_index() + 1).any(func(other): return other.visible and other.get_rect().intersects(panel.get_rect()))


## Uma janela aberta volta a ficar inteira e na frente das outras.
func reveal(key: String) -> void:
	bars[key].set_minimized(false)
	bars[key].panel.move_to_front()
	layout_changed.emit()


## Há uma janela aberta?
func window_open() -> bool:
	return bars.values().any(func(bar): return bar.panel.visible)


## Fecha todas.
func close_window() -> void:
	for bar in bars.values():
		if bar.panel.visible:
			bar.close_requested.emit()


## Fecha só a da frente (Esc).
func close_top() -> void:
	for i in range(layer.get_child_count() - 1, -1, -1):
		var panel := layer.get_child(i)
		if panel.visible:
			for bar in bars.values():
				if bar.panel == panel:
					bar.close_requested.emit()
			return


# --- o lugar de cada janela -----------------------------------------------------------------------------------------

## Põe as janelas no espaço livre (area). A que o usuário não mexeu fica no lugar que ganhou ao abrir; a que
## ele arrastou só é impedida de sumir pela borda. taken: o que elas não devem cobrir ao abrir (o tempo).
func arrange(area: Rect2, taken: Array) -> void:
	for bar: WindowBar in bars.values():
		if not bar.panel.visible:
			continue
		if not bar.moved:
			if bar.slot.x < 0.0:
				bar.slot = _free_slot(bar, area, taken)
			bar.panel.position = area.position + bar.slot
		if not bar.minimized:
			if not bar.stretched and bar.panel.has_method("fit_height"):  # a ficha tem a altura do que mostra
				bar.wanted.y = bar.panel.fit_height()
			bar.panel.size = Vector2(bar.wanted.x, minf(bar.wanted.y, area.size.y - GAP - (0.0 if bar.moved else bar.slot.y)))
		var hold := 90.0  # o pedaço da barra que sempre fica ao alcance do mouse
		bar.panel.position = bar.panel.position.clamp(Vector2(hold - bar.panel.size.x, 0.0), Vector2(layer.size.x - hold, area.end.y - bar.size.y))


## O primeiro lugar livre, da esquerda para a direita e depois de cima para baixo; sem lugar, em escada por cima das outras, ao lado da primeira.
func _free_slot(bar: WindowBar, area: Rect2, taken: Array) -> Vector2:
	var others: Array = _open_rects(bar)
	var columns := [GAP]
	var rows := [0.0]
	for r: Rect2 in others:
		columns.append(r.end.x + GAP)
	for r: Rect2 in others + taken:
		rows.append(maxf(r.end.y + GAP - area.position.y, 0.0))
	columns.sort()
	rows.sort()
	for y: float in rows:
		for x: float in columns:
			var here := Rect2(area.position + Vector2(x, y), Vector2(bar.wanted.x, minf(bar.wanted.y, area.size.y - GAP)))
			if here.end.x <= area.end.x and here.end.y <= area.end.y and not (others + taken).any(func(r): return here.intersects(r)):
				return Vector2(x, y)
	var side: float = columns[1] if columns.size() > 1 and columns[1] + bar.wanted.x <= area.size.x else GAP
	return Vector2(side, 0.0) + Vector2(1, 1) * 34.0 * others.size()


func _open_rects(except: WindowBar = null) -> Array:
	return bars.values().filter(func(bar): return bar != except and bar.panel.visible and (bar.moved or bar.slot.x >= 0.0)).map(func(bar): return bar.panel.get_rect())


## Até onde as janelas encostadas na esquerda ocupam a faixa de y0 a y1: a legenda e o ponto fixado ficam ao lado delas. Quando elas
## passam da metade da tela, 0: ficam por cima.
func left_edge(y0: float, y1: float) -> float:
	var edge := 0.0
	var rects := _open_rects()
	rects.sort_custom(func(a, b): return a.position.x < b.position.x)
	for r: Rect2 in rects:
		if r.position.x <= edge + GAP * 2.0 and r.end.y > y0 and r.position.y < y1:
			edge = maxf(edge, r.end.x)
	return edge if edge <= layer.size.x * 0.5 else 0.0


func _show_page(page: String) -> void:
	_sheet.show_page(page)
	if _sheet.current_id() != _hub.current():
		_hub.refresh_sheet()


## Uma janela abriu (vem para a frente, num lugar livre) ou fechou.
func _on_window(bar: WindowBar) -> void:
	if bar.panel.visible:
		bar.panel.move_to_front()
	else:
		bar.set_minimized(false)
		bar.slot = Vector2(-1, -1)
	if _top != null:
		_mark()
	layout_changed.emit()


func _mark() -> void:
	_top.set_active(bars.keys().filter(func(key): return bars[key].panel.visible))


# --- os avisos do selecionado, dentro da ficha ------------------------------------------------------------------------

## O que falta no selecionado: [{text, key, count}].
func _warnings(sheet: Dictionary, geo: Dictionary, covered: bool) -> Array:
	var out: Array = []
	if not covered:
		return out
	if geo.has("territory") and float(geo.territory.get("area_km2", 0.0)) <= 0.0:
		out.append({"key": "territorio", "count": 0, "text": "Sem território pintado"})
	var provinces = _territories.layer("provincia") if _territories != null else null
	if String(sheet.kind) == "pais" and provinces != null:
		var empty: int = geo.get("division", []).filter(func(d): return String(d.kind) == "provincia" and int(d.id) <= 65535 and provinces.AreaKm2(int(d.id)) <= 0.0).size()
		if empty > 0:
			out.append({"key": "divisoes", "count": empty, "text": "%d %s sem território" % [empty, "divisão" if empty == 1 else "divisões"]})
	var pop: Dictionary = sheet.population
	if not pop.has_total:
		out.append({"key": "populacao", "count": 0, "text": "Sem população total"})
	elif pop.outside < 0.0:
		out.append({"key": "populacao", "count": 0, "text": "As cidades passam do total em %s" % _thousands(-pop.outside)})
	return out


func _set_alerts(list: Array) -> void:
	for c in alerts.get_children():
		alerts.remove_child(c)
		c.queue_free()
	for a in list:
		var b := Button.new()
		b.icon = UiIcons.get_icon("warning", 18)
		b.text = a.text
		b.add_theme_font_size_override("font_size", 14)
		b.tooltip_text = a.text
		for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
			b.add_theme_color_override(state, UiKit.WARN_INK)
		var key: String = a.key
		b.pressed.connect(func() -> void: _show_page(PAGE[key]))
		alerts.add_child(b)
	alerts.get_parent().visible = not list.is_empty()


static func _thousands(v: float) -> String:
	return LayerPanel._thousands(roundi(v))
