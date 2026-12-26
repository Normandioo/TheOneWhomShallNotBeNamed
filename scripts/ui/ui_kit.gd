## Peças comuns da interface: o estilo dos painéis e os nomes dos tipos de cadastro.

const KINDS := ["cultura", "pais", "raca", "etnia", "idioma", "religiao", "provincia", "municipio"]  # novos tipos no fim: o menu "Novo" usa o índice
const KIND_LABEL := {"cultura": "Cultura", "pais": "País", "provincia": "Subdivisão (1º nível)", "municipio": "Subdivisão (2º nível)", "raca": "Raça", "etnia": "Etnia", "idioma": "Idioma", "religiao": "Religião"}


## As camadas do mapa de presenças (uma por tipo de entidade): chave -> cor e nome.
const LAYERS := ["politica", "cultural", "etnica", "linguistica", "religiosa", "racial"]
const LAYER_COLOR := {
	"politica": Color(0.95, 0.45, 0.30), "cultural": Color(0.95, 0.80, 0.30), "etnica": Color(0.45, 0.85, 0.50),
	"linguistica": Color(0.40, 0.80, 0.95), "religiosa": Color(0.75, 0.55, 0.95), "racial": Color(0.95, 0.50, 0.75),
}
const LAYER_LABEL := {
	"politica": "Fronteira política", "cultural": "Presença cultural", "etnica": "Distribuição étnica",
	"linguistica": "Área linguística", "religiosa": "Presença religiosa", "racial": "Habitat de raça",
}
const ROLE_LABEL := {
	"capital": "Capital", "sede": "Sede", "origem": "Origem", "presenca": "Presença", "centro_cultural": "Centro cultural",
	"lugar_sagrado": "Lugar sagrado", "territorio": "Território", "reivindicacao": "Reivindicação", "outro": "Outro",
}
const PLACE_KIND_LABEL := {"assentamento": "Assentamento", "regiao": "Região", "local_sagrado": "Local sagrado", "natural": "Natural", "outro": "Outro"}
const CERTAINTY_LABEL := {"alta": "alta", "media": "média", "baixa": "baixa", "desconhecida": "desconhecida"}


static func role_label(role: String) -> String:
	return ROLE_LABEL.get(role, role)


## Os tipos criados pelo usuário (Registry.EntityTypes, os que não são de fábrica): o DomainHub os põe aqui ao abrir e ao criar.
static var custom_kinds: Array = []
static var custom_labels := {}


static func set_types(types: Array) -> void:
	custom_kinds = []
	custom_labels = {}
	for t in types:
		if not t.builtin:
			custom_kinds.append(String(t.code))
			custom_labels[String(t.code)] = String(t.label)


## As camadas do mapa de presenças vindas do banco (Registry.MapLayers): as de fábrica e as criadas pelo usuário. Começam com as de fábrica.
static var layer_list: Array = LAYERS.duplicate()
static var layer_color: Dictionary = LAYER_COLOR.duplicate()
static var layer_label: Dictionary = LAYER_LABEL.duplicate()


static func set_layers(layers: Array) -> void:
	layer_list = []
	for l in layers:
		var code := String(l.code)
		layer_list.append(code)
		layer_label[code] = String(l.label)
		if not LAYER_COLOR.has(code):
			var rgb := int(l.rgb)
			layer_color[code] = Color8((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255)


## Todos os tipos de entidade: os de fábrica e depois os criados.
static func all_kinds() -> Array:
	return KINDS + custom_kinds


## Um número para mostrar: inteiro sem casas, senão com até 2 casas; NaN = "—".
static func number_text(v: float) -> String:
	if is_nan(v):
		return "—"
	return str(int(v)) if v == floorf(v) and absf(v) < 1e15 else str(snappedf(v, 0.01))


static func kind_label(kind: String) -> String:
	return KIND_LABEL.get(kind, custom_labels.get(kind, kind))


## Os dois níveis são um tipo só para quem usa: "Subdivisão".
static func short_label(kind: String) -> String:
	return "Subdivisão" if kind in ["provincia", "municipio"] else kind_label(kind)


## Como mostrar o tipo de um cadastro: o nome da divisão ("Estado", "Condado"...) quando há um (label); senão o do tipo.
static func entry_label(kind: String, label: String) -> String:
	return label if label != "" else kind_label(kind)



# As cores da interface: fundo claro, letra escura e o malva das barras de título (a ideia das janelas do Azgaar).
static var INK := Color("#2b2127")        # o texto
static var MUTED := Color("#6a5c63")      # o texto de apoio
static var WARN_INK := Color("#9c3d12")   # um aviso
static var OK_INK := Color("#3d6b2c")     # está certo, foi feito
static var PAST_INK := Color("#1b65ac")  # o que é de outra data (consultando o passado)
static var ACCENT := Color("#6f4a5a")     # títulos e destaque
static var FOCUS := Color("#a83a63")      # o contorno do foco do teclado
const WINDOW_BAR := Color("#8a6474") # a barra de título das janelas e as bordas
static var PANEL := Color("#f7f3f2")      # o fundo dos painéis
static var BAR := Color("#e9e1e3")        # o fundo das barras fixas e dos botões
static var ACTIVE := Color("#d8bcc8")     # o botão ligado e a linha escolhida
static var LINE := Color("#b3a3aa")
static var FIELD := Color("#fffdfc")      # onde se escreve
static var STOP_INK := Color("#a32a2a")   # está parado, falta algo
static var CARD := Color("#ece5e7")       # o fundo de uma seção
static var HOVER := Color("#dccfd4")
static var OFF := Color("#f0ebec")        # o botão desligado
static var OFF_LINE := Color("#d8cdd1")
static var SELECTION := Color("#d9bcc8")  # o texto selecionado
static var HEADING := Color("#e3d6da")    # o cabeçalho das tabelas

## As mesmas cores no modo noturno. WINDOW_BAR serve aos dois.
const NIGHT := {
	"INK": Color("#ece4e7"), "MUTED": Color("#b3a5ac"), "WARN_INK": Color("#f0a070"), "OK_INK": Color("#93cc80"), "PAST_INK": Color("#86bdf0"),
	"STOP_INK": Color("#f08a80"), "ACCENT": Color("#dcb0c1"), "FOCUS": Color("#f07fa6"), "PANEL": Color("#262024"), "BAR": Color("#352c31"),
	"ACTIVE": Color("#5f4552"), "LINE": Color("#63565e"), "FIELD": Color("#1b1619"), "CARD": Color("#2f272b"), "HOVER": Color("#463a41"),
	"OFF": Color("#2a2428"), "OFF_LINE": Color("#3e343a"), "SELECTION": Color("#6b4a5a"), "HEADING": Color("#3d3238"),
}
## Os títulos dos nós do editor de regras: de dia -> de noite.
const NIGHT_NODES := {Color("#c9dcea"): Color("#2f4a5f"), Color("#ecd0d6"): Color("#5f3b46"), Color("#cde4cd"): Color("#35543a")}

static var night := false
static var _to_night := {}  # cor de dia (rgb) -> a de noite
static var _to_day := {}


## Troca a paleta e recolore, a partir de root, o que já está na tela. O que for criado depois já nasce com as cores novas.
static func set_night(on: bool, root: Node) -> void:
	if on == night:
		return
	if _to_night.is_empty():
		_pair_colors()
	night = on
	var kit := load("res://scripts/ui/ui_kit.gd") as GDScript
	for key in NIGHT:
		kit.set(key, _swap(kit.get(key)))
	if _shared != null:
		_shared.merge_with(map_theme())
	_repaint(root, {})


static func _pair_colors() -> void:
	var kit := load("res://scripts/ui/ui_kit.gd") as GDScript
	var pairs := NIGHT_NODES.duplicate()
	for key in NIGHT:
		pairs[kit.get(key)] = NIGHT[key]
	for color: Color in ICON_COLOR.values():
		var bright := Color.from_ok_hsl(color.ok_hsl_h, color.ok_hsl_s * 0.8, 0.45 + color.ok_hsl_l * 0.6)
		pairs[color] = bright
		pairs[color.darkened(0.2)] = bright.lightened(0.25)  # com o mouse em cima
	for color: Color in pairs:
		_to_night[color.to_html(false)] = pairs[color]
		_to_day[pairs[color].to_html(false)] = color


## A cor do modo ligado agora, a partir da que estava valendo. Uma cor de fora da paleta (a de um país) fica como está.
static func _swap(color: Color) -> Color:
	return Color((_to_night if night else _to_day).get(color.to_html(false), color), color.a)


## Uma cor fixa de dia (um ícone, um nó de regra), no modo ligado agora.
static func tone(color: Color) -> Color:
	return _swap(color) if night else color


static func _repaint(node: Node, done: Dictionary) -> void:
	if node is CanvasItem:
		node.modulate = _swap(node.modulate)
		node.queue_redraw()
	if node is Control or node is Window:
		for p in node.get_property_list():
			if p.name.begins_with("theme_override_colors/"):
				var color = node.get(p.name)
				if color != null:
					node.set(p.name, _swap(color))
			elif p.name.begins_with("theme_override_styles/"):
				var style = node.get(p.name)
				if style is StyleBoxFlat and not done.has(style):  # o mesmo estilo pode servir a vários botões
					done[style] = true
					style.bg_color = _swap(style.bg_color)
					style.border_color = _swap(style.border_color)
	if node is ColorRect:  # as linhas finas entre as seções
		node.color = _swap(node.color)
	if node is GraphNode:
		for i in node.get_child_count():
			node.set_slot_color_left(i, _swap(node.get_slot_color_left(i)))
			node.set_slot_color_right(i, _swap(node.get_slot_color_right(i)))
	if node is Tree and node.get_root() != null:
		var item: TreeItem = node.get_root()
		while item != null:
			for column in node.columns:
				if item.get_custom_color(column) != Color.BLACK:  # preto: sem cor própria
					item.set_custom_color(column, _swap(item.get_custom_color(column)))
				for i in item.get_button_count(column):
					item.set_button_color(column, i, _swap(item.get_button_color(column, i)))
			item = item.get_next_in_tree()
	for child in node.get_children():
		_repaint(child, done)

const UiIcons = preload("res://scripts/ui/ui_icons.gd")
const FONT_TEXT := preload("res://assets/fonts/SourceSans3.ttf")
const FONT_HEADING := preload("res://assets/fonts/Cinzel.ttf")


static func _surface(fill: Color, border: Color, horizontal: int, vertical: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = horizontal
	sb.content_margin_right = horizontal
	sb.content_margin_top = vertical
	sb.content_margin_bottom = vertical
	return sb


## O cartão de uma seção (Pertence a, Divisões, Povo e cultura): um bloco um pouco mais escuro que o painel, sem moldura.
static func card_style() -> StyleBoxFlat:
	var card := _surface(CARD, CARD, 12, 10)
	card.set_border_width_all(0)
	return card


## Um painel solto (menus, legendas, cartões sobre o mapa): a mesma faixa malva das janelas, fina, em cima.
static func panel_style() -> StyleBoxFlat:
	var panel := _surface(PANEL, WINDOW_BAR, 12, 10)
	panel.border_width_top = 4
	panel.set_corner_radius_all(0)
	return _shadowed(panel)


static func _shadowed(style: StyleBoxFlat) -> StyleBoxFlat:
	style.shadow_color = Color(0, 0, 0, 0.45)
	style.shadow_size = 7
	style.shadow_offset = Vector2(0, 2)
	return style


## As janelas soltas (ideia das do Azgaar): cantos retos, borda e barra de título malva, com o título em branco.
static func window_style() -> StyleBoxFlat:
	var s := _surface(PANEL, WINDOW_BAR, 1, 1)
	s.set_corner_radius_all(0)
	return _shadowed(s)


## A cor que o usuário escolheu, escurecida quando sumiria no fundo claro (um ícone branco, um amarelo pálido) e clareada no escuro.
static func on_light(color: Color) -> Color:
	if night:
		return color.lightened(0.45) if color.srgb_to_linear().get_luminance() < 0.18 else color
	return color.darkened(0.45) if color.srgb_to_linear().get_luminance() > 0.35 else color


## O botão principal de uma janela (um por tela).
static func primary(button: Button) -> void:
	for state in ["normal", "hover", "pressed"]:
		button.add_theme_stylebox_override(state, _surface(WINDOW_BAR if state == "normal" else WINDOW_BAR.darkened(0.15), WINDOW_BAR.darkened(0.25), 10, 5))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		button.add_theme_color_override(state, Color.WHITE)


## Em janela estreita os botões de uma barra perdem o desenho, nunca o nome.
static func compact_buttons(bar: Control, compact: bool) -> void:
	for b in bar.find_children("*", "Button", true, false):
		if b.text == "":
			continue
		if not b.has_meta("icon"):
			b.set_meta("icon", b.icon)
		b.icon = null if compact else b.get_meta("icon")
		b.add_theme_font_size_override("font_size", 14 if compact else 16)


static func window_bar_style() -> StyleBoxFlat:
	var s := _surface(WINDOW_BAR, WINDOW_BAR, 10, 4)
	s.content_margin_right = 5
	s.set_corner_radius_all(0)
	return s


static func window_button_style(hovered: bool) -> StyleBoxFlat:
	var s := _surface(Color(1, 1, 1, 0.22 if hovered else 0.05), Color(1, 1, 1, 0.55), 4, 2)
	s.set_corner_radius_all(0)
	return s


## Um painel acoplado à borda da janela (o Índice, a ficha, a coluna de modos): reto, só com a divisória do lado de dentro.
## side: SIDE_LEFT ou SIDE_RIGHT = o lado em que a divisória aparece.
static func dock_style(side: int, horizontal := 12, vertical := 10) -> StyleBoxFlat:
	var dock := _surface(PANEL, LINE, horizontal, vertical)
	dock.set_border_width_all(0)
	dock.set_border_width(side as Side, 1)
	dock.set_corner_radius_all(0)
	return dock


## O cabeçalho da ficha: a cor do cadastro bem clareada, para o texto escuro se ler sobre qualquer uma, com a cor cheia embaixo.
static func banner_style(base: Color) -> StyleBoxFlat:
	var banner := _surface(base.lerp(PANEL, 0.65), base, 12, 8)
	banner.set_border_width_all(0)
	banner.border_width_bottom = 4
	banner.set_corner_radius_all(0)
	return banner


## O botão ligado (modo ativo): fundo e borda de destaque.
static func active_style() -> StyleBoxFlat:
	var on := _surface(ACTIVE, WINDOW_BAR, 8, 4)
	on.set_border_width_all(2)
	return on


## Uma aba (TabContainer): plana, estreita, com a linha de destaque embaixo na escolhida. Estreita para caber oito ícones nos 280 px do Índice.
static func tab_style(selected: bool, hovered := false) -> StyleBoxFlat:
	var tab := _surface(BAR if hovered else Color.TRANSPARENT, ACCENT if selected else Color.TRANSPARENT, 5, 4)
	tab.set_border_width_all(0)
	tab.border_width_bottom = 2
	tab.set_corner_radius_all(0)
	return tab


## A cor de cada ícone, por assunto: o mesmo assunto tem a mesma cor no alto, nos modos de mapa e nos Registros (cultura, etnia, raça,
## religião e idioma repetem as das barras da página Povo). O ícone é desenhado em branco e tingido pelo botão.
## Tons escuros: todos passam de 4,5 de contraste sobre o fundo dos botões.
const ICON_COLOR := {
	"culture": Color("#346e5e"), "ethnicity": Color("#aa432d"), "race": Color("#5f691f"), "religion": Color("#815d13"), "language": Color("#4162a8"),
	"file": Color("#716339"), "government": Color("#825d13"), "people": Color("#a74332"), "population": Color("#346d40"), "border": Color("#176d7d"),
	"resources": Color("#774cba"), "economy": Color("#965117"), "calendar": Color("#3563a9"), "area": Color("#176d7d"),
	"politics": Color("#bb2f1f"), "satellite": Color("#1b65ac"), "relief": Color("#825a27"), "climate": Color("#ae3e1a"), "ecology": Color("#34701c"),
	"soils": Color("#93541a"), "hydrology": Color("#166994"), "geology": Color("#6d5993"), "organization": Color("#736111"),
	"diplomacy": Color("#346d40"), "chronicle": Color("#716339"),
	"gear": Color("#825d13"), "help": Color("#346d40"),
	"world": Color("#1b65ac"), "navigate": Color("#716339"), "territory": Color("#176d7d"), "overlays": Color("#774cba"),
}


## Tinge o ícone do botão com a cor do assunto (desligado: a mesma cor, apagada). Um ícone sem cor própria fica como o tema manda.
static func tint_icon(button: Button, icon_name: String) -> void:
	if not ICON_COLOR.has(icon_name):
		return
	var color: Color = ICON_COLOR[icon_name]
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
		button.add_theme_color_override(state, tone(color.darkened(0.2) if state.contains("hover") else color))
	button.add_theme_color_override("icon_disabled_color", Color(MUTED, 0.45))


## As barras fixas da tela (o alto, o tempo, os mapas, as ferramentas).
static func bar_style(horizontal := 8, vertical := 6) -> StyleBoxFlat:
	var bar := _surface(PANEL, WINDOW_BAR, horizontal, vertical)
	bar.set_corner_radius_all(0)
	return _shadowed(bar)


## Um mostrador (a data, um número do selecionado).
static func inset_style(hovered := false) -> StyleBoxFlat:
	return _surface(ACTIVE if hovered else FIELD, LINE, 9, 3)


## A fonte dos nomes escritos no mapa (Cinzel, variável) no peso pedido.
static func heading_font(weight := 600) -> Font:
	var font := FontVariation.new()
	font.base_font = FONT_HEADING
	font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("weight"): weight}
	return font


## A fonte dos textos em negrito (Source Sans 3, variável).
static func bold_font() -> Font:
	var font := FontVariation.new()
	font.base_font = FONT_TEXT
	font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("weight"): 700}
	return font


static func style_heading(label: Label) -> void:
	label.add_theme_font_override("font", bold_font())
	label.add_theme_color_override("font_color", ACCENT)


static var _shared: Theme


## O tema do jogo, uma vez só. As janelas (AcceptDialog, FileDialog…) ficam sob nós comuns, que cortam a herança do tema: cada uma pede este.
static func shared_theme() -> Theme:
	if _shared == null:
		_shared = map_theme()
	return _shared


## Dá o tema do jogo a uma janela e a devolve.
static func themed(window: Window) -> Window:
	window.theme = shared_theme()
	return window


## O título de um nó do editor de regras, na cor do tipo dele (entrada, cálculo ou resultado).
static func node_title_style(color: Color, selected := false) -> StyleBoxFlat:
	var title := _surface(tone(color), ACCENT if selected else LINE, 8, 4)
	title.set_corner_radius_all(0)
	title.corner_radius_top_left = 4
	title.corner_radius_top_right = 4
	return title


## Um trilho, um pegador ou uma barra de progresso.
static func _rounded(color: Color, radius: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(radius)
	return s


static func map_theme() -> Theme:
	var theme := ThemeDB.get_default_theme().duplicate() as Theme
	theme.default_font = FONT_TEXT
	theme.default_font_size = 14
	var normal := _surface(BAR, LINE, 8, 4)
	var hover := _surface(HOVER, WINDOW_BAR, 8, 4)
	var pressed := active_style()
	var focus := _surface(Color.TRANSPARENT, FOCUS, 8, 4)
	focus.draw_center = false
	focus.set_border_width_all(2)
	var off := Color(INK, 0.5)
	for kind in ["Button", "OptionButton", "MenuButton"]:
		theme.set_stylebox("normal", kind, normal)
		theme.set_stylebox("hover", kind, hover)
		theme.set_stylebox("pressed", kind, pressed)
		theme.set_stylebox("hover_pressed", kind, pressed)
		theme.set_stylebox("disabled", kind, _surface(OFF, OFF_LINE, 8, 4))
		theme.set_stylebox("focus", kind, focus)
	for kind in ["Button", "OptionButton", "MenuButton", "CheckBox", "CheckButton"]:
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color",
				"icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
			theme.set_color(state, kind, INK)
		theme.set_color("font_disabled_color", kind, off)
		theme.set_color("icon_disabled_color", kind, off)
	for kind in ["OptionButton", "MenuButton"]:
		theme.set_constant("modulate_arrow", kind, 1)
	# As caixas de marcar de fábrica são cinza-claro, feitas para fundo escuro.
	for item in [["checked", "box_on"], ["unchecked", "box_off"], ["checked_disabled", "box_on"], ["unchecked_disabled", "box_off"]]:
		theme.set_icon(item[0], "CheckBox", UiIcons.get_icon(item[1], 20))
	theme.set_color("checkbox_checked_color", "CheckBox", ACCENT)
	theme.set_color("checkbox_unchecked_color", "CheckBox", ACCENT)
	theme.set_color("button_checked_color", "CheckButton", ACCENT)
	theme.set_color("button_unchecked_color", "CheckButton", MUTED)
	theme.set_color("font_color", "Label", INK)
	theme.set_stylebox("panel", "PopupMenu", panel_style())
	theme.set_stylebox("hover", "PopupMenu", hover)
	for state in ["font_color", "font_hover_color", "font_accelerator_color", "font_separator_color"]:
		theme.set_color(state, "PopupMenu", INK)
	theme.set_color("font_disabled_color", "PopupMenu", off)
	for kind in ["HSeparator", "PopupMenu"]:
		var rule := StyleBoxLine.new()
		rule.color = LINE
		theme.set_stylebox("separator", kind, rule)
	for kind in ["LineEdit", "TextEdit", "ItemList", "Tree"]:
		theme.set_stylebox("panel" if kind in ["ItemList", "Tree"] else "normal", kind, _surface(FIELD, LINE, 6, 4))
		for state in ["font_color", "font_selected_color", "font_hovered_color", "font_hovered_selected_color"]:
			theme.set_color(state, kind, INK)
	for kind in ["LineEdit", "TextEdit"]:
		theme.set_stylebox("focus", kind, focus)
		theme.set_stylebox("read_only", kind, _surface(BAR, LINE, 6, 4))
		theme.set_color("font_placeholder_color", kind, Color(INK, 0.68))
		theme.set_color("font_uneditable_color", kind, MUTED)
		theme.set_color("font_readonly_color", kind, MUTED)
		theme.set_color("caret_color", kind, INK)
		theme.set_color("selection_color", kind, SELECTION)
		theme.set_color("clear_button_color", kind, INK)
	# O tema de fábrica não registra este parentesco: sem ele os campos de número saíam em Source Sans ExtraLight, finos demais.
	theme.set_type_variation("SpinBoxInnerLineEdit", "LineEdit")
	for way in ["up", "down"]:
		for state in ["", "_hover", "_pressed"]:
			theme.set_color("%s%s_icon_modulate" % [way, state], "SpinBox", INK)
		theme.set_color("%s_disabled_icon_modulate" % way, "SpinBox", off)
	for kind in ["ItemList", "Tree"]:
		for state in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
			theme.set_stylebox(state, kind, _surface(ACTIVE, WINDOW_BAR, 4, 2))
		theme.set_stylebox("hovered", kind, _surface(BAR, BAR, 4, 2))
	for kind in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", kind, _rounded(Color(INK, 0.08), 4))
		theme.set_stylebox("grabber", kind, _rounded(Color(INK, 0.4), 4))
		for state in ["grabber_highlight", "grabber_pressed"]:
			theme.set_stylebox(state, kind, _rounded(ACCENT, 4))
	theme.set_stylebox("slider", "HSlider", _rounded(Color(INK, 0.22), 2))
	for state in ["grabber_area", "grabber_area_highlight"]:
		theme.set_stylebox(state, "HSlider", _rounded(WINDOW_BAR, 2))
	for state in ["grabber", "grabber_highlight"]:
		theme.set_icon(state, "HSlider", UiIcons.get_icon("knob", 20, "#" + ACCENT.to_html(false)))
	theme.set_stylebox("background", "ProgressBar", _rounded(Color(INK, 0.15), 5))
	theme.set_stylebox("fill", "ProgressBar", _rounded(WINDOW_BAR, 5))
	var heading := _surface(HEADING, HEADING, 6, 4)
	heading.set_corner_radius_all(0)
	for state in ["title_button_normal", "title_button_hover", "title_button_pressed"]:
		theme.set_stylebox(state, "Tree", heading)
	theme.set_color("title_button_color", "Tree", INK)
	theme.set_font("title_button_font", "Tree", bold_font())
	theme.set_constant("draw_guides", "Tree", 0)
	# As setas da árvore e as marcas dos menus de fábrica também são cinza-claro, e estes controles não as tingem.
	var ink := "#" + INK.to_html(false)
	theme.set_icon("arrow", "Tree", UiIcons.get_icon("chevron_down", 14, ink))
	theme.set_icon("arrow_collapsed", "Tree", UiIcons.get_icon("chevron_right", 14, ink))
	theme.set_icon("submenu", "PopupMenu", UiIcons.get_icon("chevron_right", 14, ink))
	for item in [["checked", "box_on"], ["unchecked", "box_off"], ["radio_checked", "radio_on"], ["radio_unchecked", "radio_off"]]:
		theme.set_icon(item[0], "PopupMenu", UiIcons.get_icon(item[1], 16, ink))
	# Janelas de verdade (Regras, Tipos, calendários, diálogos): a borda de cima, larga, faz a barra de título malva.
	var frame := _surface(PANEL, WINDOW_BAR, 0, 0)
	frame.set_border_width_all(2)
	frame.border_width_top = 34
	frame.set_corner_radius_all(0)
	frame.expand_margin_top = 34
	for state in ["embedded_border", "embedded_unfocused_border"]:
		theme.set_stylebox(state, "Window", frame)
	theme.set_constant("title_height", "Window", 34)
	theme.set_color("title_color", "Window", Color.WHITE)
	for kind in ["Window", "AcceptDialog", "ConfirmationDialog", "FileDialog"]:  # só em "Window" a letra não chega aos diálogos
		theme.set_font("title_font", kind, bold_font())
		theme.set_font_size("title_font_size", kind, 16)
	theme.set_icon("close", "Window", UiIcons.get_icon("close", 16))
	theme.set_icon("close_pressed", "Window", UiIcons.get_icon("close", 16))
	theme.set_constant("close_h_offset", "Window", 24)
	theme.set_constant("close_v_offset", "Window", 24)
	var body := _surface(PANEL, PANEL, 14, 12)
	body.set_border_width_all(0)
	body.set_corner_radius_all(0)
	theme.set_stylebox("panel", "AcceptDialog", body)
	theme.set_stylebox("panel", "PanelContainer", _surface(PANEL, LINE, 8, 6))
	theme.set_stylebox("panel", "Panel", _surface(PANEL, LINE, 0, 0))
	# Editor de nós: quadro quadriculado; cada nó um cartão com o título colorido.
	theme.set_stylebox("panel", "GraphEdit", _surface(FIELD, LINE, 0, 0))
	theme.set_stylebox("menu_panel", "GraphEdit", _surface(BAR, LINE, 4, 2))
	for item in [["zoom_out", "minus"], ["zoom_reset", "search"], ["zoom_in", "plus"]]:  # os de fábrica são discos brancos
		theme.set_icon(item[0], "GraphEdit", UiIcons.get_icon(item[1], 16))
	theme.set_stylebox("pressed", "FlatButton", pressed)
	theme.set_stylebox("node", "GraphEditMinimap", _surface(WINDOW_BAR, WINDOW_BAR, 0, 0))
	theme.set_stylebox("panel", "GraphEditMinimap", _surface(Color(BAR, 0.85), LINE, 0, 0))
	theme.set_color("grid_major", "GraphEdit", Color(INK, 0.12))
	theme.set_color("grid_minor", "GraphEdit", Color(INK, 0.05))
	theme.set_color("selection_fill", "GraphEdit", Color(WINDOW_BAR, 0.2))
	theme.set_color("selection_stroke", "GraphEdit", ACCENT)
	var card := _surface(PANEL, LINE, 8, 6)
	card.set_corner_radius_all(0)
	card.corner_radius_bottom_left = 4
	card.corner_radius_bottom_right = 4
	var card_selected := card.duplicate() as StyleBoxFlat
	card_selected.border_color = ACCENT
	theme.set_stylebox("panel", "GraphNode", card)
	theme.set_stylebox("panel_selected", "GraphNode", card_selected)
	theme.set_stylebox("titlebar", "GraphNode", node_title_style(BAR))
	theme.set_stylebox("titlebar_selected", "GraphNode", node_title_style(BAR, true))
	theme.set_color("font_color", "GraphNodeTitleLabel", INK)
	theme.set_font("font", "GraphNodeTitleLabel", bold_font())
	theme.set_color("font_shadow_color", "GraphNodeTitleLabel", Color.TRANSPARENT)
	theme.set_stylebox("tab_selected", "TabContainer", tab_style(true))
	theme.set_stylebox("tab_unselected", "TabContainer", tab_style(false))
	theme.set_stylebox("tab_hovered", "TabContainer", tab_style(false, true))
	theme.set_stylebox("tab_focus", "TabContainer", tab_style(true))
	theme.set_stylebox("panel", "TabContainer", StyleBoxEmpty.new())
	for state in ["font_selected_color", "font_unselected_color", "font_hovered_color"]:
		theme.set_color(state, "TabContainer", INK)
	theme.set_constant("h_separation", "TabContainer", 2)
	return theme
