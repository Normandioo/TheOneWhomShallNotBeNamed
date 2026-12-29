extends PanelContainer
## O painel da Economia, em telas. A LISTA: todas as cidades (gente ocupada e o último mês), a % padrão do mundo que trabalha, os
## perfis, os totais por país e a demografia. Toda cidade já tem economia. NOVA CIDADE: nome e ponto no mapa. A CIDADE numa página só:
## a gente, os perfis, o que faz (um cartão por bem), o estoque e, recolhidos, os detalhes. PRODUZIR UM BEM (a exceção à mão): o que dá
## para produzir aqui e o que falta. Os PERFIS: bens com peso, e a tela de aplicar a muitas cidades. Só mostra e pede: quem grava é o
## production_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")

signal settlement_chosen(id: int)
signal back_requested
signal new_requested                                 # abrir a tela da cidade nova
signal world_share_set(pct: float)                   # a % padrão do mundo que trabalha
signal follow_world_requested                        # a cidade aberta volta a seguir a % do mundo
signal create_requested                              # lugar novo: os cliques no globo marcam (e movem) o ponto
signal create_confirmed(name: String, workers: int)  # cria a cidade (e a economia) no ponto marcado
signal picker_requested                              # a tela de produzir um bem à mão
signal totals_requested
signal demography_requested
signal demography_param_set(key: String, value: float)
signal demography_recompute_requested(from: int)       # refazer a demografia desde o começo desse mês
signal good_create_requested(name: String)           # um bem fabricado novo, para entrar no perfil aberto
signal activity_added(good_id: int, workers: int)
signal activity_workers_set(id: int, workers: int)
signal activity_removed(id: int)
signal stock_changed(good_id: int, qty: float, note: String)  # qty < 0 tira
signal settlement_saved(name: String, workers: int, reach_km: float)
signal share_set(pct: float)                         # a parte da população que trabalha (NaN = os trabalhadores foram digitados)
signal move_requested
signal focus_requested
signal cancel_requested
signal tutorial_requested  # o botão "?" da barra da janela
signal profiles_requested                            # o catálogo de perfis
signal profile_created(name: String)
signal profile_renamed(id: int, name: String)
signal profile_deleted(id: int)
signal profile_good_set(profile_id: int, good_id: int, weight: float)  # 0 = tira o bem do perfil
signal apply_requested(profile_id: int)              # a tela de aplicar a muitos povoados
signal apply_confirmed(profile_id: int, settlements: Array)  # as cidades marcadas (os ids da economia delas)
signal settlement_profile_set(profile_id: int, weight: float)  # no povoado aberto (0 = tira)

const WIDTH := 340
const MENU_FOCUS := 0
const MENU_MOVE := 1
const LIST_LIMIT := 80   # a lista mostra até aqui; a busca acha o resto

var title: Label
var back_button: Button
var menu_button: MenuButton      # ⋯ do povoado: ver no mapa, mover, excluir
var message: Label
var list_box: VBoxContainer      # a lista dos povoados
var settlements: VBoxContainer   # um cartão por cidade
var list_search: LineEdit
var world_pct: SpinBox
var _rows: Array = []
var _selected := 0
var empty_list: Label
var new_button: Button
var totals_button: Button
var new_box: VBoxContainer       # o povoado novo
var new_name: LineEdit
var new_workers: SpinBox
var place_button: Button         # "Escolher no mapa" (lugar novo)
var confirm_button: Button       # "Criar cidade aqui", com o ponto marcado
var place_box: VBoxContainer     # o povoado, numa página só
var workers_line: Label
var workers_bar: ProgressBar
var cards: VBoxContainer         # um cartão por atividade
var empty_activities: Label
var create_activity: Button      # "＋ Nova atividade"
var results_box: VBoxContainer   # o resultado de cada atividade no último mês (um rótulo por cartão)
var stock_title: Label
var stock: VBoxContainer
var empty_stock: Label
var trade: VBoxContainer         # as trocas do mês da cidade aberta (e, na lista, o que são as linhas do mapa)
var trade_hint: Label
var stock_good: OptionButton
var stock_qty: LineEdit
var stock_note: LineEdit
var edit_name: LineEdit
var edit_world: CheckBox          # segue a % padrão do mundo
var edit_pct: SpinBox
var edit_workers: SpinBox
var edit_reach: SpinBox
var picker_box: VBoxContainer    # a nova atividade
var picker_line: Label
var picker_search: LineEdit
var picker_ready: VBoxContainer
var picker_blocked: VBoxContainer
var new_good: LineEdit              # criar um bem fabricado ali mesmo, no perfil
var totals_box: VBoxContainer
var totals: Label
var demography_box: VBoxContainer  # a demografia: as cidades, o desatualizado e os parâmetros
var demography_cities: VBoxContainer
var demography_stale: Label
var demography_recompute: Button
var demography_params: VBoxContainer
var _demography_from := 0
var _param_inputs := {}            # chave -> SpinBox (ou OptionButton, no bem de comida)
var waiting := false
var _goods: Array = []             # {id, name, unit, per_person, made}
var _place := {}                   # o povoado aberto (uma linha de Settlements)
var _acts: Array = []
var _blocks := {}                  # bem -> motivo ("" = dá)
var _sync := false
var profiles_button: Button
var profiles_box: VBoxContainer    # o catálogo de perfis
var profile_chips: HFlowContainer
var new_profile: LineEdit
var profile_editor: VBoxContainer  # o perfil aberto
var profile_name: LineEdit
var profile_goods: VBoxContainer
var profile_add: OptionButton
var _profiles: Array = []          # Registry.Profiles
var profile_id := 0                # o perfil aberto no catálogo
var apply_box: VBoxContainer       # aplicar a muitos povoados
var apply_country: OptionButton
var apply_rows: VBoxContainer
var apply_button: Button
var _preview: Array = []           # Registry.ProfilePreview
var place_profiles: VBoxContainer  # os perfis do povoado aberto
var place_profile_add: OptionButton
var manage_profiles: Button
var place_outside: Label           # os bens dos perfis que ficaram de fora, e por quê


func _init() -> void:
	visible = false
	add_theme_stylebox_override("panel", UiKit.panel_style())
	custom_minimum_size = Vector2(WIDTH, 0)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var box := _column(scroll)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 10)
	var head := _row(box)
	back_button = _button(head, "‹", func() -> void: back_requested.emit())
	back_button.tooltip_text = "Voltar"
	var icon := TextureRect.new()
	icon.texture = UiIcons.get_icon("economy", 20)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon.modulate = UiKit.tone(UiKit.ICON_COLOR["economy"])
	head.add_child(icon)
	title = _heading(head, "")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	menu_button = MenuButton.new()
	menu_button.icon = UiIcons.get_icon("more", 18)
	menu_button.tooltip_text = "Mais: ver no mapa e mover a cidade"
	menu_button.accessibility_name = "Mais ações da cidade"
	menu_button.flat = false
	menu_button.get_popup().add_item("Ver no mapa", MENU_FOCUS)
	menu_button.get_popup().add_item("Mover para outro ponto", MENU_MOVE)
	menu_button.get_popup().id_pressed.connect(_on_menu)
	head.add_child(menu_button)
	message = _note(box, "")
	message.add_theme_color_override("font_color", UiKit.WARN_INK)
	message.hide()
	_build_list(box)
	_build_new(box)
	_build_place(box)
	_build_picker(box)
	_build_totals(box)
	_build_demography(box)
	_build_profiles(box)
	_build_apply(box)
	show_screen("lista")


func _on_menu(id: int) -> void:
	if id == MENU_FOCUS:
		focus_requested.emit()
	elif id == MENU_MOVE:
		move_requested.emit()


# --- a lista -----------------------------------------------------------------------------------------------------

func _build_list(box: VBoxContainer) -> void:
	list_box = _column(box)
	list_box.add_theme_constant_override("separation", 8)
	_note(list_box, "A cada mês do calendário, a gente de cada cidade produz o que as atividades econômicas dela dizem, com os recursos ao alcance.").modulate = Color(1, 1, 1, 0.7)
	var share := _row(list_box)
	_label(share, "Parte da população que trabalha").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	world_pct = _spin(share, 0, 100, 1, "Parte da população que trabalha nas cidades sem escolha própria, em %")
	world_pct.suffix = "%"
	world_pct.tooltip_text = "Vale para toda cidade com população que não tenha uma % ou um número próprio (em Detalhes)"
	world_pct.value_changed.connect(func(v: float) -> void:
		if not _sync:
			world_share_set.emit(v))
	new_button = _button(list_box, "＋ Nova cidade", func() -> void: new_requested.emit())
	UiKit.primary(new_button)
	new_button.custom_minimum_size.y = 40
	_section(list_box, "Cidades · último mês")
	list_search = _edit(list_box, "Buscar cidade")
	list_search.right_icon = UiIcons.get_icon("search", 16)
	list_search.text_changed.connect(func(_t: String) -> void: _show_rows())
	trade_hint = _note(list_box, "As linhas no mapa são a comida que uma cidade vendeu para outra no mês; a seta aponta quem comprou.")
	settlements = _column(list_box)
	empty_list = _note(list_box, "")
	list_box.add_child(HSeparator.new())
	profiles_button = _button(list_box, "Atividades econômicas", func() -> void: profiles_requested.emit())
	profiles_button.icon = UiIcons.get_icon("organization", 16)
	profiles_button.tooltip_text = "Crie atividades (Mineração, Pastoreio…) e aplique a muitas cidades de uma vez"
	var foot := _column(list_box)  # um por linha: os nomes não cabem lado a lado
	totals_button = _button(foot, "Estoques por país", func() -> void: totals_requested.emit())
	totals_button.icon = UiIcons.get_icon("population", 16)
	totals_button.tooltip_text = "O estoque de cada país: a soma das cidades dentro dele"
	var demography_button := _button(foot, "Crescimento da população", func() -> void: demography_requested.emit())
	demography_button.icon = UiIcons.get_icon("population", 16)
	demography_button.tooltip_text = "Como a população das cidades muda a cada mês, e por quê"
	for button in [totals_button, demography_button]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL


## rows: SettlementsAt, cada uma com "status" ("ok" | "warn" | "stop" | "") e "summary" (o último mês em palavras). As cidades com
## perfil ou produção vêm primeiro.
func show_settlements(rows: Array, selected: int) -> void:
	_rows = rows.duplicate()
	_rows.sort_custom(func(x, y):
		var bx := int(x.get("profiles", 0)) > 0 or int(x.assigned) > 0
		var by := int(y.get("profiles", 0)) > 0 or int(y.assigned) > 0
		if bx != by:
			return bx
		return String(x.name).naturalnocasecmp_to(String(y.name)) < 0)
	_selected = selected
	_show_rows()


## % padrão do mundo (Registry.WorldWorkShare).
func show_world_share(pct: float) -> void:
	if not world_pct.get_line_edit().has_focus():
		_sync = true
		world_pct.value = pct
		_sync = false


func _show_rows() -> void:
	for child in settlements.get_children():
		settlements.remove_child(child)
		child.queue_free()
	var wanted := list_search.text.strip_edges().to_lower()
	var found := _rows.filter(func(x): return wanted == "" or String(x.name).to_lower().contains(wanted))
	var selected := _selected
	var rows: Array = found.slice(0, LIST_LIMIT)
	for s in rows:
		var card := _button(settlements, "", func() -> void: settlement_chosen.emit(int(s.id)))
		card.set_meta("id", int(s.id))
		card.custom_minimum_size.y = 66
		card.tooltip_text = "Abrir %s" % s.name
		card.accessibility_name = "%s, %d de %d pessoas trabalhando. %s" % [s.name, s.assigned, s.workers, s.get("summary", "")]
		if int(s.id) == selected:
			card.add_theme_stylebox_override("normal", UiKit.active_style())
		var body := VBoxContainer.new()
		body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		body.offset_left = 10
		body.offset_right = -10
		body.offset_top = 6
		body.offset_bottom = -6
		body.add_theme_constant_override("separation", 3)
		card.add_child(body)
		var top := HBoxContainer.new()
		body.add_child(top)
		var house := TextureRect.new()
		house.texture = UiIcons.get_icon("house", 16)
		house.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		house.modulate = UiKit.ACCENT
		top.add_child(house)
		var name_label := Label.new()
		name_label.text = s.name
		name_label.clip_text = true
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_label)
		var people := Label.new()
		people.text = "%d de %d pessoas" % [s.assigned, s.workers]
		people.add_theme_font_size_override("font_size", 14)
		people.modulate.a = 0.7
		top.add_child(people)
		body.add_child(_bar(int(s.assigned), int(s.workers)))
		var line := Label.new()
		line.text = String(s.get("summary", ""))
		line.clip_text = true
		line.add_theme_font_size_override("font_size", 14)
		line.add_theme_color_override("font_color", {"ok": UiKit.OK_INK, "warn": UiKit.WARN_INK, "stop": UiKit.STOP_INK}.get(s.get("status", ""), UiKit.MUTED))
		body.add_child(line)
		for node in [body, top, house, name_label, people, line] + body.get_children():
			node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	empty_list.visible = rows.is_empty() or found.size() > rows.size()
	if _rows.is_empty():
		empty_list.text = "Nenhuma cidade ainda. Crie uma aqui em ＋ Nova cidade, ou na ficha de um país (População)."
	elif rows.is_empty():
		empty_list.text = "Nenhuma cidade com esse nome."
	else:
		empty_list.text = "Mostrando %d de %d cidades: use a busca." % [rows.size(), found.size()]


func settlement_rows() -> Array:
	return settlements.get_children()


func _bar(value: int, total: int) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = maxi(total, 1)
	bar.value = clampi(value, 0, maxi(total, 1))
	bar.custom_minimum_size.y = 6
	var fill := StyleBoxFlat.new()
	fill.bg_color = UiKit.WINDOW_BAR
	fill.set_corner_radius_all(3)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(UiKit.INK, 0.15)
	back.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("fill", fill)
	bar.add_theme_stylebox_override("background", back)
	return bar


# --- o povoado novo ----------------------------------------------------------------------------------------------

func _build_new(box: VBoxContainer) -> void:
	new_box = _column(box)
	new_box.add_theme_constant_override("separation", 8)
	_note(new_box, "Marque o lugar no globo, ajuste se precisar e confirme. A cidade já nasce com economia; para ligá-la a um país, use a ficha dele.").modulate = Color(1, 1, 1, 0.7)
	new_name = _edit(new_box, "Nome da cidade nova")
	var row := _row(new_box)
	_label(row, "Pessoas que trabalham").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_workers = _spin(row, 0, 100000000, 1, "Trabalhadores")
	place_button = _button(new_box, "Escolher no mapa", func() -> void: create_requested.emit())
	confirm_button = _button(new_box, "Criar cidade aqui", func() -> void: create_confirmed.emit(new_name.text, int(new_workers.value)))
	confirm_button.hide()
	for b in [place_button, confirm_button]:
		UiKit.primary(b)
		b.custom_minimum_size.y = 40


## Com um ponto marcado no globo, aparece o botão que cria ali.
func show_picked(on: bool) -> void:
	confirm_button.visible = on
	place_button.visible = not on


# --- o povoado ---------------------------------------------------------------------------------------------------

func _build_place(box: VBoxContainer) -> void:
	place_box = _column(box)
	place_box.add_theme_constant_override("separation", 8)
	workers_line = _label(place_box, "")
	workers_bar = _bar(0, 1)
	place_box.add_child(workers_bar)

	_section(place_box, "Atividades econômicas")
	place_profiles = _column(place_box)
	place_profiles.add_theme_constant_override("separation", 2)
	var add_profile := _row(place_box)
	place_profile_add = OptionButton.new()
	place_profile_add.fit_to_longest_item = false
	place_profile_add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	place_profile_add.accessibility_name = "Atividade econômica para aplicar"
	add_profile.add_child(place_profile_add)
	_button(add_profile, "＋ Atividade", func() -> void:
		var free := _profiles.filter(func(p): return not _applied_ids().has(int(p.id)))
		if place_profile_add.selected >= 0 and place_profile_add.selected < free.size():
			settlement_profile_set.emit(int(free[place_profile_add.selected].id), 1.0)).tooltip_text = "A cidade passa a fazer também o que a atividade faz (se der ali)"
	manage_profiles = _button(place_box, "Criar ou editar atividades…", func() -> void: profiles_requested.emit())
	manage_profiles.tooltip_text = "Abre as atividades econômicas; ‹ volta para esta cidade"
	place_outside = _note(place_box, "")
	place_outside.add_theme_color_override("font_color", UiKit.WARN_INK)

	_section(place_box, "Produção")
	empty_activities = _note(place_box, "Nada ainda. Aplique uma atividade econômica acima.")
	cards = _column(place_box)
	cards.add_theme_constant_override("separation", 6)
	results_box = cards  # cada cartão traz o resultado do mês (os testes leem por aqui)
	create_activity = _button(place_box, "＋ Produção manual", func() -> void: picker_requested.emit())
	create_activity.tooltip_text = "A exceção: pôr um número de pessoas num produto só nesta cidade. Elas vêm antes das atividades econômicas."

	_section(place_box, "Estoque")
	stock_title = _label(place_box, "")
	stock_title.add_theme_font_size_override("font_size", 14)
	stock_title.modulate.a = 0.7
	empty_stock = _note(place_box, "O estoque está vazio.")
	stock = _column(place_box)
	trade = _column(place_box)
	stock.add_theme_constant_override("separation", 0)
	var move := _fold(place_box, "± Pôr ou tirar do estoque")
	_note(move, "Fica no histórico da cidade. Para corrigir, faça o contrário.").modulate = Color(1, 1, 1, 0.7)
	stock_good = OptionButton.new()
	stock_good.fit_to_longest_item = false
	stock_good.accessibility_name = "Produto"
	move.add_child(stock_good)
	stock_qty = _edit(move, "Quantidade")
	stock_note = _edit(move, "Motivo (opcional)")
	var moves := _row(move)
	_button(moves, "Pôr no estoque", func() -> void: _stock(1.0))
	_button(moves, "Tirar do estoque", func() -> void: _stock(-1.0))

	var edit := _fold(place_box, "Nome, trabalhadores e distância")
	_label(edit, "Nome")
	edit_name = _edit(edit, "Nome da cidade")
	edit_world = CheckBox.new()
	edit_world.toggled.connect(func(_on: bool) -> void: _sync_edit_workers(true))
	edit.add_child(edit_world)
	var share := _row(edit)
	edit_pct = _spin(share, 0, 100, 1, "Parte da população que trabalha, em %")
	edit_pct.suffix = "%"
	var of := _label(share, "")
	of.add_theme_font_size_override("font_size", 14)
	edit_pct.set_meta("of", of)
	edit_workers = _spin(share, 0, 100000000, 1, "Trabalhadores")
	_label(share, "pessoas")
	edit_pct.value_changed.connect(func(_v: float) -> void: _sync_edit_workers(true))
	edit_workers.value_changed.connect(func(_v: float) -> void: _sync_edit_workers(false))
	var r := _row(edit)
	_label(r, "Busca recursos até (km)").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit_reach = _spin(r, 0, 1000, 1, "Busca recursos até, em km")
	edit_reach.tooltip_text = "Até onde a cidade vai buscar um recurso"
	_button(edit, "Salvar", func() -> void:
		settlement_saved.emit(edit_name.text, int(edit_workers.value), edit_reach.value)
		if edit_world.button_pressed and _place_population():
			follow_world_requested.emit()
		else:
			share_set.emit(edit_pct.value if _place_population() else NAN))


func _place_population() -> bool:
	return not _place.is_empty() and not is_nan(float(_place.get("population", NAN)))


func _sync_edit_workers(from_pct: bool) -> void:
	if _sync:
		return
	_sync = true
	var of: Label = edit_pct.get_meta("of")
	var known := _place_population()
	var follows := known and edit_world.button_pressed
	edit_world.disabled = not known
	edit_world.text = "Usar a %% padrão do mundo (%s%%)" % _number(world_pct.value)
	edit_pct.editable = known and not follows
	edit_workers.editable = not follows
	if follows:
		edit_pct.value = world_pct.value
		from_pct = true
	of.text = "de %s hab. =" % _number(_place.population) if known else "(a cidade não tem população)"
	if known:
		var pop := float(_place.population)
		if from_pct:
			edit_workers.value = roundi(pop * edit_pct.value / 100.0)
		elif pop > 0.0:
			edit_pct.value = clampf(edit_workers.value * 100.0 / pop, 0.0, 100.0)
	_sync = false


## O povoado aberto: s = uma linha de Settlements; acts = Activities; items = o estoque na data.
func show_place(s: Dictionary, acts: Array, items: Array, date := "") -> void:
	var fresh := _place.is_empty() or int(_place.id) != int(s.id)
	_place = s
	_acts = acts
	title.text = String(s.name)
	stock_title.text = "em " + date if date != "" else ""
	var free: int = int(s.workers) - int(s.assigned)
	workers_line.text = "%d pessoas · %d trabalhando · %d sem ocupação" % [s.workers, s.assigned, maxi(free, 0)]
	if free < 0:
		workers_line.text += "\nHá %d pessoas a mais nas produções: as de baixo ficam sem gente." % -free
	workers_bar.max_value = maxi(int(s.workers), 1)
	workers_bar.value = clampi(int(s.assigned), 0, maxi(int(s.workers), 1))
	if fresh:
		_sync = true
		edit_name.text = s.name
		edit_workers.value = s.workers
		edit_reach.value = s.reach_km
		edit_world.set_pressed_no_signal(bool(s.get("follows_world", false)))
		edit_pct.value = 0.0 if is_nan(float(s.get("work_pct", NAN))) else float(s.work_pct)
		_sync = false
		_sync_edit_workers(false)
	for child in cards.get_children():
		cards.remove_child(child)
		child.queue_free()
	for a in acts:
		_activity_card(a)
	empty_activities.visible = acts.is_empty()
	for child in stock.get_children():
		stock.remove_child(child)
		child.queue_free()
	for item in items:
		var line := _label(stock, "%s: %s%s" % [item.name, _number(item.qty), " " + item.unit if item.unit != "" else ""])
		line.add_theme_font_size_override("font_size", 14)
	empty_stock.visible = items.is_empty()


## routes: Registry.TradeRoutes (as da cidade aberta, ou as maiores do mundo na lista).
func show_trade(routes: Array, settlement: int) -> void:
	trade_hint.visible = not routes.is_empty()
	for child in trade.get_children():
		trade.remove_child(child)
		child.queue_free()
	if settlement == 0 or routes.is_empty():
		return
	_section(trade, "Trocas do mês")
	for it in routes.slice(0, 12):
		var sells: bool = int(it.from_id) == settlement
		var text := ("Vendeu para %s comida para %s pessoas" if sells else "Comprou de %s comida para %s pessoas") % [it.to if sells else it.from, _number(roundf(it.food))]
		if it.goods != "":
			text += (" e recebeu %s" if sells else " e pagou com %s") % it.goods
		_note(trade, text)
	if routes.size() > 12:
		_note(trade, "e mais %d trocas menores" % (routes.size() - 12))


var _applied: Array = []  # SettlementProfiles do povoado aberto


func _applied_ids() -> Array:
	return _applied.map(func(p): return int(p.profile_id))


## Os perfis do povoado aberto (SettlementProfiles), o catálogo (Profiles) e os bens deles que ficaram de fora ({bem: motivo}).
func show_place_profiles(applied: Array, catalog: Array, outside: Dictionary) -> void:
	_applied = applied
	_profiles = catalog
	for child in place_profiles.get_children():
		place_profiles.remove_child(child)
		child.queue_free()
	for p in applied:
		var row := _row(place_profiles)
		var name_label := _label(row, p.name)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.clip_text = true
		var weight := int(p.weight)
		var minus := _button(row, "−", func() -> void: settlement_profile_set.emit(int(p.profile_id), maxi(weight - 1, 1)))
		minus.accessibility_name = "Diminuir a proporção de %s" % p.name
		var pct := _label(row, "%d%%" % roundi(100.0 * float(p.share)))
		pct.custom_minimum_size.x = 42
		pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pct.tooltip_text = "Proporção %d entre as atividades da cidade" % weight
		var plus := _button(row, "+", func() -> void: settlement_profile_set.emit(int(p.profile_id), weight + 1))
		plus.accessibility_name = "Aumentar a proporção de %s" % p.name
		var remove := _button(row, "✕", func() -> void: settlement_profile_set.emit(int(p.profile_id), 0.0))
		remove.flat = true
		remove.tooltip_text = "Tirar a atividade desta cidade"
	if applied.is_empty():
		_note(place_profiles, "Nenhuma atividade. Com uma, a gente que sobra das produções à mão se reparte sozinha todo mês.").modulate = Color(1, 1, 1, 0.65)
	var free := catalog.filter(func(p): return not _applied_ids().has(int(p.id)))
	_fill(place_profile_add, free.map(func(p): return String(p.name)), false)
	place_profile_add.disabled = free.is_empty()
	var names := {}
	for g in _goods:
		names[int(g.id)] = String(g.name)
	var lines: Array[String] = []
	for id in outside:
		lines.append("%s fica de fora: %s." % [names.get(int(id), "Um produto"), String(outside[id]).to_lower().trim_suffix(".")])
	for p in applied:
		var info: Dictionary = _profile(int(p.profile_id))
		if info.get("goods", []).is_empty():
			lines.append("A atividade %s não tem nenhum produto: ponha produtos nela em Criar ou editar atividades." % p.name)
	if int(_place.get("workers", 0)) == 0:
		lines.append("Ninguém trabalha aqui: defina a % padrão na lista da Economia ou um número em Detalhes.")
	place_outside.text = "\n".join(lines)
	place_outside.visible = not lines.is_empty()


## Um cartão por bem produzido. O de um perfil mostra o perfil e quantas pessoas a distribuição deu; o posto à mão tem − pessoas + e ✕.
func _activity_card(a: Dictionary) -> void:
	var by_hand := int(a.get("profile_id", 0)) == 0
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UiKit.card_style())
	card.set_meta("activity", int(a.id))
	cards.add_child(card)
	var body := _column(card)
	body.add_theme_constant_override("separation", 2)
	var top := _row(body)
	var name_label := Label.new()
	name_label.text = a.good
	name_label.clip_text = true
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(name_label)
	if by_hand:
		var minus := _button(top, "−", func() -> void: activity_workers_set.emit(int(a.id), maxi(int(a.workers) - 1, 0)))
		minus.accessibility_name = "Menos pessoas em %s" % a.good
		var count := LineEdit.new()
		count.text = str(a.workers)
		count.custom_minimum_size.x = 52
		count.alignment = HORIZONTAL_ALIGNMENT_CENTER
		count.accessibility_name = "Pessoas em %s" % a.good
		count.text_submitted.connect(func(t: String) -> void:
			var n := _parse(t)
			if not is_nan(n):
				activity_workers_set.emit(int(a.id), maxi(roundi(n), 0)))
		top.add_child(count)
		var plus := _button(top, "+", func() -> void: activity_workers_set.emit(int(a.id), int(a.workers) + 1))
		plus.accessibility_name = "Mais pessoas em %s" % a.good
		var remove := _button(top, "✕", func() -> void: activity_removed.emit(int(a.id)))
		remove.flat = true
		remove.tooltip_text = "Parar de produzir à mão"
	else:
		var tag := _label(top, a.profile)
		tag.add_theme_font_size_override("font_size", 14)
		tag.add_theme_color_override("font_color", UiKit.ACCENT)
		tag.tooltip_text = "Vem da atividade %s: a gente se reparte sozinha todo mês" % a.profile
		var count := _label(top, str(a.workers))
		count.custom_minimum_size.x = 44
		count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var rate := Label.new()
	rate.text = "%scada pessoa: %s por mês" % ["à mão · " if by_hand else "", _amount(float(a.per_person), String(a.unit))]
	rate.add_theme_font_size_override("font_size", 14)
	rate.modulate.a = 0.65
	body.add_child(rate)
	var last := Label.new()
	var note := String(a.last)
	last.text = ("%s: %s" % [a.good, note]) if note != "" else "%s: ainda não houve mês processado" % a.good
	last.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	last.custom_minimum_size.x = WIDTH - 60
	last.add_theme_font_size_override("font_size", 14)
	last.add_theme_color_override("font_color", _note_color(note))
	body.add_child(last)


static func _amount(qty: float, unit: String) -> String:
	return _number(qty) + (" " + unit if unit != "" else "")


## A cor do resultado do mês: parou = vermelho, limitado = amarelo, produziu = verde.
static func _note_color(note: String) -> Color:
	if note.begins_with("parou"):
		return UiKit.STOP_INK
	if note.contains("limitado") or note.contains("(só ") or note.begins_with("só "):
		return UiKit.WARN_INK
	if note.begins_with("+"):
		return UiKit.OK_INK
	return UiKit.MUTED


## Os cartões de atividade, na ordem.
func activity_cards() -> Array:
	return cards.get_children()


# --- produzir um bem à mão ---------------------------------------------------------------------------------------

func _build_picker(box: VBoxContainer) -> void:
	picker_box = _column(box)
	picker_box.add_theme_constant_override("separation", 8)
	picker_line = _label(picker_box, "")
	picker_line.add_theme_font_size_override("font_size", 14)
	picker_line.modulate.a = 0.7
	picker_search = _edit(picker_box, "Buscar produto")
	picker_search.right_icon = UiIcons.get_icon("search", 16)
	picker_search.text_changed.connect(func(_t: String) -> void: _show_picker())
	_section(picker_box, "Dá para produzir aqui")
	picker_ready = _column(picker_box)
	_section(picker_box, "Falta algo")
	picker_blocked = _column(picker_box)


## blocks: Registry.GoodBlocks do povoado aberto (bem -> motivo; "" = dá para produzir).
func show_picker(blocks: Dictionary) -> void:
	_blocks = blocks
	var free: int = int(_place.get("workers", 0)) - int(_place.get("assigned", 0))
	picker_line.text = "em %s · %d %s" % [_place.get("name", ""), maxi(free, 0), "pessoa sem ocupação" if free == 1 else "pessoas sem ocupação"]
	_show_picker()


func _show_picker() -> void:
	for box in [picker_ready, picker_blocked]:
		for child in box.get_children():
			box.remove_child(child)
			child.queue_free()
	var wanted := picker_search.text.strip_edges().to_lower()
	# A gente dos perfis também conta como livre: a atividade à mão passa na frente deles.
	var free: int = maxi(int(_place.get("workers", 0)) - int(_place.get("by_hand", 0)), 0)
	for g in _goods:
		if wanted != "" and not String(g.name).to_lower().contains(wanted):
			continue
		var why: String = _blocks.get(int(g.id), "")
		var row := PanelContainer.new()
		row.add_theme_stylebox_override("panel", UiKit.card_style())
		row.set_meta("good", int(g.id))
		(picker_ready if why == "" else picker_blocked).add_child(row)
		var line := HBoxContainer.new()
		row.add_child(line)
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.add_theme_constant_override("separation", 0)
		line.add_child(texts)
		var name_label := _label(texts, g.name)
		name_label.clip_text = true
		var detail := Label.new()
		detail.text = "cada pessoa: %s por mês" % _amount(float(g.per_person), String(g.unit)) if why == "" else why
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.custom_minimum_size.x = WIDTH - 110
		detail.add_theme_font_size_override("font_size", 14)
		if why == "":
			detail.modulate.a = 0.65
		else:
			detail.add_theme_color_override("font_color", UiKit.WARN_INK)
			name_label.modulate.a = 0.75
		texts.add_child(detail)
		if why == "":
			var add := _button(line, "＋", func() -> void: activity_added.emit(int(g.id), free))
			add.custom_minimum_size = Vector2(36, 36)
			add.tooltip_text = "Pôr %d pessoas em %s (mude depois com − e +)" % [free, g.name]
	if picker_ready.get_child_count() == 0:
		_note(picker_ready, "Nenhum produto. Crie produtos no painel Recursos." if _goods.is_empty() else "Nada aqui.").modulate = Color(1, 1, 1, 0.7)
	if picker_blocked.get_child_count() == 0:
		_note(picker_blocked, "Nada.").modulate = Color(1, 1, 1, 0.7)


## As linhas da nova atividade: [prontas, com falta].
func picker_rows() -> Array:
	return [picker_ready.get_children().filter(func(c): return c is PanelContainer),
		picker_blocked.get_children().filter(func(c): return c is PanelContainer)]


# --- os totais ---------------------------------------------------------------------------------------------------

func _build_totals(box: VBoxContainer) -> void:
	totals_box = _column(box)
	_note(totals_box, "É a soma das cidades que ficam dentro de cada país pintado, na data do relógio. Não é um estoque à parte.").modulate = Color(1, 1, 1, 0.7)
	totals = _note(totals_box, "")


## Os totais de estoque por país (Registry.StockByCountry), um país por bloco.
func show_totals(rows: Array) -> void:
	var by := {}
	var order: Array = []
	for r in rows:
		var key := String(r.country) if String(r.country) != "" else "Fora de país"
		if not by.has(key):
			by[key] = []
			order.append(key)
		by[key].append("   %s: %s%s" % [r.name, _number(r.qty), " " + r.unit if r.unit != "" else ""])
	var lines: Array[String] = []
	for key in order:
		lines.append(key)
		lines.append_array(by[key])
	totals.text = "Nenhum estoque ainda." if lines.is_empty() else "\n".join(lines)


# --- a demografia ------------------------------------------------------------------------------------------------

func _build_demography(box: VBoxContainer) -> void:
	demography_box = _column(box)
	_note(demography_box, "A cada mês do calendário, cada cidade com população em número cresce ou encolhe: nascimentos, mortes "
		+ "e fome. Ela planta sozinha na terra em volta, e o bioma diz quanto dá: quando falta terra, falta comida. Um número que você der na ficha "
		+ "prevalece sobre o do modelo.").modulate = Color(1, 1, 1, 0.7)
	demography_stale = _note(demography_box, "")
	demography_stale.add_theme_color_override("font_color", UiKit.WARN_INK)
	demography_recompute = _button(demography_box, "Recalcular desde então", func() -> void: demography_recompute_requested.emit(_demography_from))
	demography_recompute.tooltip_text = "Apaga o que o modelo calculou desse mês em diante e refaz até o presente, com a mesma semente"
	_section(demography_box, "Cidades · último mês")
	demography_cities = _column(demography_box)
	demography_params = _fold(demography_box, "Parâmetros do modelo")


## cities: {name, population (NaN = sem número), last ({} = sem mês calculado; senão uma linha de DemographyHistory)}; params:
## DemographyParams; stale: DemographyStale.
func show_demography(cities: Array, params: Array, stale: Array) -> void:
	demography_stale.visible = not stale.is_empty()
	demography_recompute.visible = not stale.is_empty()
	if not stale.is_empty():
		_demography_from = stale.map(func(s): return int(s.month_start)).min()
		demography_stale.text = "⚠ Desatualizado: " + "; ".join(stale.map(func(s): return "%s (%s)" % [s.name, s.why]))
	for child in demography_cities.get_children():
		demography_cities.remove_child(child)
		child.queue_free()
	var counted := cities.filter(func(c): return not is_nan(c.population))
	if counted.is_empty():
		_note(demography_cities, "Nenhuma cidade com população em número. Dê a população na ficha do país (Lugares, ✎).")
	for c in counted:
		var card := _column(demography_cities)
		var last: Dictionary = c.last
		var change := ""
		if not last.is_empty():
			var d: float = last.after - last.before
			change = "  (%s%s no último mês%s)" % ["+" if d >= 0 else "−", _number(absf(d)), ", fixado" if last.status == "fixado" else ""]
		_label(card, "%s — %s pessoas%s" % [c.name, _number(c.population), change])
		if not last.is_empty():
			var why := _note(card, last.note)
			why.modulate = Color(1, 1, 1, 0.7)
			why.hide()
			var toggle := _button(card, "Por quê?", func() -> void: why.visible = not why.visible)
			toggle.flat = true
			toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if _param_inputs.is_empty():
		for p in params:
			var row := _row(demography_params)
			var caption := _label(row, "%s (%s)" % [p.label, p.unit])
			caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var key: String = p.key
			if key == "comida_bem":
				var menu := OptionButton.new()
				menu.accessibility_name = p.label
				row.add_child(menu)
				menu.item_selected.connect(func(i: int) -> void: demography_param_set.emit(key, float(menu.get_item_id(i))))
				_param_inputs[key] = menu
			else:
				var spin := _spin(row, 0.0, 100000.0, 0.01, p.label)
				spin.value_changed.connect(func(v: float) -> void: demography_param_set.emit(key, v))
				_param_inputs[key] = spin
	for p in params:
		var input = _param_inputs.get(p.key)
		if input is SpinBox:
			input.set_value_no_signal(float(p.value))
		elif input is OptionButton:
			input.clear()
			input.add_item("Nenhum", 0)
			for g in _goods:
				input.add_item(_good_label(g), int(g.id))
			input.select(maxi(0, input.get_item_index(int(p.value))))


## As linhas das cidades (para os testes e o tutorial).
func demography_rows() -> Array:
	return demography_cities.get_children()


# --- os perfis ---------------------------------------------------------------------------------------------------

func _build_profiles(box: VBoxContainer) -> void:
	profiles_box = _column(box)
	profiles_box.add_theme_constant_override("separation", 8)
	_note(profiles_box, "Uma atividade econômica diz o que um tipo de lugar costuma produzir. Cada cidade recebe várias e produz só o que dá ali; a gente se reparte sozinha todo mês.").modulate = Color(1, 1, 1, 0.7)
	profile_chips = HFlowContainer.new()
	profiles_box.add_child(profile_chips)
	var make := _row(profiles_box)
	new_profile = _edit(make, "Nome da atividade nova (ex.: Mineração)")
	new_profile.text_submitted.connect(func(t: String) -> void: profile_created.emit(t))
	_button(make, "Criar", func() -> void: profile_created.emit(new_profile.text))
	profile_editor = _column(profiles_box)
	profile_editor.add_theme_constant_override("separation", 6)
	profile_name = _edit(profile_editor, "Nome da atividade econômica")
	profile_name.accessibility_name = "Nome da atividade econômica"
	profile_name.text_submitted.connect(func(t: String) -> void: profile_renamed.emit(profile_id, t))
	profile_name.focus_exited.connect(func() -> void:
		var p := _profile(profile_id)
		if not p.is_empty() and profile_name.text.strip_edges() != "" and profile_name.text != String(p.name):
			profile_renamed.emit(profile_id, profile_name.text))
	_section(profile_editor, "Produtos e proporção")
	profile_goods = _column(profile_editor)
	profile_goods.add_theme_constant_override("separation", 2)
	var add := _row(profile_editor)
	profile_add = OptionButton.new()
	profile_add.fit_to_longest_item = false
	profile_add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile_add.accessibility_name = "Produto para a atividade"
	add.add_child(profile_add)
	_button(add, "＋ produto", func() -> void:
		var free := _free_goods()
		if profile_add.selected >= 0 and profile_add.selected < free.size():
			profile_good_set.emit(profile_id, int(free[profile_add.selected].id), 1.0))
	var fresh := _row(profile_editor)
	new_good = _edit(fresh, "ou um produto fabricado novo (ex.: Espada)")
	new_good.text_submitted.connect(func(t: String) -> void: good_create_requested.emit(t))
	_button(fresh, "Criar", func() -> void: good_create_requested.emit(new_good.text)).tooltip_text = \
		"Entra nos Recursos como Manufatura, sem lugar no mapa, e já nesta atividade"
	_note(profile_editor, "Proporção 2 = o dobro de gente que proporção 1, entre os produtos que dá para produzir na cidade. Quanto cada pessoa produz se define no painel Recursos, em Editar.").modulate = Color(1, 1, 1, 0.65)
	var apply := _button(profile_editor, "Aplicar a cidades…", func() -> void: apply_requested.emit(profile_id))
	UiKit.primary(apply)
	apply.custom_minimum_size.y = 40
	_button(profile_editor, "Excluir atividade", func() -> void: profile_deleted.emit(profile_id)).tooltip_text = \
		"Sai do catálogo e de todas as cidades; o que ele pôs para fazer sai junto"


func _profile(id: int) -> Dictionary:
	for p in _profiles:
		if int(p.id) == id:
			return p
	return {}


func _free_goods() -> Array:
	var used: Array = _profile(profile_id).get("goods", []).map(func(x): return int(x.good_id))
	return _goods.filter(func(g): return not used.has(int(g.id)))


## O catálogo (Registry.Profiles), com o perfil aberto (0 = nenhum).
func show_profiles(rows: Array, open_id: int) -> void:
	_profiles = rows
	if _profile(open_id).is_empty():
		open_id = int(rows[0].id) if not rows.is_empty() else 0
	var changed := open_id != profile_id
	profile_id = open_id
	for child in profile_chips.get_children():
		profile_chips.remove_child(child)
		child.queue_free()
	for p in rows:
		var chip := _button(profile_chips, "%s · %d" % [p.name, p.users], func() -> void: show_profiles(_profiles, int(p.id)))
		chip.tooltip_text = "%s: usado por %d %s" % [p.name, p.users, "cidade" if int(p.users) == 1 else "cidades"]
		chip.set_meta("profile_id", int(p.id))
		if int(p.id) == profile_id:
			chip.add_theme_stylebox_override("normal", UiKit.active_style())
	profile_editor.visible = profile_id != 0
	if profile_id == 0:
		return
	var p := _profile(profile_id)
	if changed or not profile_name.has_focus():
		profile_name.text = p.name
	for child in profile_goods.get_children():
		profile_goods.remove_child(child)
		child.queue_free()
	for x in p.goods:
		var row := _row(profile_goods)
		var name_label := _label(row, x.name)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.clip_text = true
		var weight := int(x.weight)
		_button(row, "−", func() -> void: profile_good_set.emit(profile_id, int(x.good_id), maxi(weight - 1, 1))).accessibility_name = "Diminuir a proporção de %s" % x.name
		var w := _label(row, str(weight))
		w.custom_minimum_size.x = 24
		w.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_button(row, "+", func() -> void: profile_good_set.emit(profile_id, int(x.good_id), weight + 1)).accessibility_name = "Aumentar a proporção de %s" % x.name
		var remove := _button(row, "✕", func() -> void: profile_good_set.emit(profile_id, int(x.good_id), 0.0))
		remove.flat = true
		remove.tooltip_text = "Tirar o produto da atividade"
	if p.goods.is_empty():
		_note(profile_goods, "Nenhum produto ainda.").modulate = Color(1, 1, 1, 0.65)
	_fill(profile_add, _free_goods().map(func(g): return _good_label(g)), false)


func profile_chips_list() -> Array:
	return profile_chips.get_children()


# --- aplicar a muitos povoados -------------------------------------------------------------------------------------

func _build_apply(box: VBoxContainer) -> void:
	apply_box = _column(box)
	apply_box.add_theme_constant_override("separation", 8)
	_section(apply_box, "Onde")
	apply_country = OptionButton.new()
	apply_country.fit_to_longest_item = false
	apply_country.accessibility_name = "País"
	apply_country.item_selected.connect(func(_i: int) -> void: _show_apply())
	apply_box.add_child(apply_country)
	_section(apply_box, "O que vai acontecer")
	apply_rows = _column(apply_box)
	apply_rows.add_theme_constant_override("separation", 0)
	_note(apply_box, "Uma cidade sem nada possível pode receber a atividade mesmo assim: passa a produzir quando um recurso aparecer ao alcance.").modulate = Color(1, 1, 1, 0.65)
	apply_button = _button(apply_box, "Aplicar", func() -> void:
		var settlements: Array = []
		for check in apply_rows.get_children():
			if check is CheckBox and check.button_pressed and check.visible:
				settlements.append(int(check.get_meta("settlement_id")))
		if settlements.is_empty():
			show_message("Marque ao menos uma cidade.")
			return
		apply_confirmed.emit(profile_id, settlements))
	UiKit.primary(apply_button)
	apply_button.custom_minimum_size.y = 40


## O que o perfil faria em cada cidade (Registry.ProfilePreview).
func show_apply(rows: Array) -> void:
	_preview = rows
	var keep := apply_country.get_item_text(apply_country.selected) if apply_country.selected >= 0 else ""
	var countries: Array = []
	for c in rows:
		var country := String(c.country) if String(c.country) != "" else "Sem país"
		if not countries.has(country):
			countries.append(country)
	countries.sort()
	apply_country.clear()
	apply_country.add_item("Todas as cidades")
	for country in countries:
		apply_country.add_item("Cidades de %s" % country if country != "Sem país" else "Cidades sem país")
		apply_country.set_item_metadata(apply_country.item_count - 1, country)
	var at := 0
	for i in apply_country.item_count:
		if apply_country.get_item_text(i) == keep:
			at = i
	apply_country.select(at)
	_show_apply()


func _show_apply() -> void:
	for child in apply_rows.get_children():
		apply_rows.remove_child(child)
		child.queue_free()
	var wanted = apply_country.get_item_metadata(apply_country.selected) if apply_country.selected > 0 else null
	var count := 0
	for c in _preview:
		var country := String(c.country) if String(c.country) != "" else "Sem país"
		if (wanted != null and country != wanted) or int(c.settlement_id) == 0:
			continue
		var possible: Array = c.possible
		var check := CheckBox.new()
		check.text = "%s  ·  %s" % [c.name, ", ".join(possible) if not possible.is_empty() else "nada possível ali"]
		check.button_pressed = not possible.is_empty()
		check.clip_text = true
		check.set_meta("settlement_id", int(c.settlement_id))
		check.set_meta("place_id", int(c.place_id))
		if possible.is_empty():
			check.add_theme_color_override("font_color", UiKit.WARN_INK)
		check.toggled.connect(func(_on: bool) -> void: _count_apply())
		apply_rows.add_child(check)
		count += 1
	if count == 0:
		_note(apply_rows, "Nenhuma cidade aqui.").modulate = Color(1, 1, 1, 0.65)
	_count_apply()


func _count_apply() -> void:
	var n := apply_rows.get_children().filter(func(c): return c is CheckBox and c.button_pressed).size()
	apply_button.text = "Aplicar a %d %s" % [n, "cidade" if n == 1 else "cidades"]
	apply_button.disabled = n == 0


func apply_checks() -> Array:
	return apply_rows.get_children().filter(func(c): return c is CheckBox)


# --- telas -------------------------------------------------------------------------------------------------------

## "lista", "novo", "povoado", "atividade", "totais", "demografia", "perfis" ou "aplicar".
func show_screen(screen: String) -> void:
	list_box.visible = screen == "lista"
	new_box.visible = screen == "novo"
	place_box.visible = screen == "povoado"
	picker_box.visible = screen == "atividade"
	totals_box.visible = screen == "totais"
	demography_box.visible = screen == "demografia"
	profiles_box.visible = screen == "perfis"
	apply_box.visible = screen == "aplicar"
	title.get_parent().visible = screen != "lista"  # na lista, o nome já está na barra da janela
	menu_button.visible = screen == "povoado"
	match screen:
		"lista":
			_place = {}
		"novo":
			title.text = "Nova cidade"
			new_name.text = ""
			show_picked(false)
		"atividade":
			title.text = "Produção manual"
			picker_search.text = ""
		"totais":
			title.text = "Estoques por país"
		"demografia":
			title.text = "Crescimento da população"
		"perfis":
			title.text = "Atividades"
		"aplicar":
			title.text = "Aplicar %s" % String(_profile(profile_id).get("name", ""))


func current_screen() -> String:
	for pair in [[list_box, "lista"], [new_box, "novo"], [place_box, "povoado"], [picker_box, "atividade"], [totals_box, "totais"],
			[demography_box, "demografia"], [profiles_box, "perfis"], [apply_box, "aplicar"]]:
		if pair[0].visible:
			return pair[1]
	return ""


## Os bens (tipos de recurso), para os menus.
func show_catalog(goods: Array) -> void:
	_goods = goods
	_fill(stock_good, goods.map(func(g): return _good_label(g)), false)


func show_message(text: String) -> void:
	message.text = text
	message.visible = text != ""


func _stock(sign: float) -> void:
	var qty := _parse(stock_qty.text)
	if is_nan(qty) or qty <= 0.0:
		show_message("Informe uma quantidade maior que zero.")
		return
	if stock_good.selected < 0:
		show_message("Crie um produto no painel Recursos antes.")
		return
	stock_changed.emit(int(_goods[stock_good.selected].id), sign * qty, stock_note.text)


static func _good_label(g: Dictionary) -> String:
	return "%s%s" % [g.name, " (%s)" % g.unit if g.unit != "" else ""]


func _fill(menu: OptionButton, labels: Array, with_none: bool) -> void:
	var keep := menu.selected
	menu.clear()
	if with_none:
		menu.add_item("—")
	for l in labels:
		menu.add_item(l)
	menu.select(mini(keep, menu.item_count - 1) if keep >= 0 else (0 if menu.item_count > 0 else -1))


## Números como a ficha: "1.200" é 1200 e "1,5" é 1,5.
static func _parse(text: String) -> float:
	var t := text.strip_edges()
	if t == "":
		return NAN
	if "," in t:
		t = t.replace(".", "").replace(",", ".")
	elif RegEx.create_from_string("^\\d{1,3}(\\.\\d{3})+$").search(t) != null:
		t = t.replace(".", "")
	return float(t) if t.is_valid_float() else NAN


static func _number(v: float) -> String:
	var whole := roundi(v)
	if absf(v - whole) < 0.005:
		var s := str(absi(whole))
		var out := ""
		while s.length() > 3:
			out = "." + s.right(3) + out
			s = s.left(s.length() - 3)
		return ("-" if whole < 0 else "") + s + out
	return ("%.2f" % v).replace(".", ",")


func _unhandled_key_input(e: InputEvent) -> void:
	if visible and waiting and e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		cancel_requested.emit()
		get_viewport().set_input_as_handled()


func _section(parent: Control, text: String) -> Label:
	var l := _heading(parent, text)
	l.add_theme_font_size_override("font_size", 14)
	return l


## Uma parte que abre e fecha; devolve o corpo.
func _fold(parent: Control, label: String) -> VBoxContainer:
	var toggle := _button(parent, "▸ " + label, Callable())
	toggle.toggle_mode = true
	toggle.flat = true
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.clip_text = true
	toggle.tooltip_text = label
	var body := _column(parent)
	body.hide()
	toggle.toggled.connect(func(open: bool) -> void:
		body.visible = open
		toggle.text = ("▾ " if open else "▸ ") + label)
	return body


func _column(parent: Control) -> VBoxContainer:
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", 6)
	parent.add_child(b)
	return b


func _row(parent: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	parent.add_child(r)
	return r


func _heading(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	UiKit.style_heading(l)
	parent.add_child(l)
	return l


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _note(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(WIDTH - 40, 0)
	l.add_theme_font_size_override("font_size", 14)
	parent.add_child(l)
	return l


func _edit(parent: Control, hint: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.tooltip_text = hint
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(e)
	return e


func _spin(parent: Control, low: float, high: float, step: float, label: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = low
	s.max_value = high
	s.step = step
	s.accessibility_name = label
	parent.add_child(s)
	return s


func _button(parent: Control, text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	if on_press.is_valid():
		b.pressed.connect(on_press)
	parent.add_child(b)
	return b
