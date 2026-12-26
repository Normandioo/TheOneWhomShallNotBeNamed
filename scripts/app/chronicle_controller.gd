extends RefCounted
## A crônica: liga a janela (chronicle_panel) ao Registry. Lê a lista com os filtros, grava e apaga pelo hub (com desfazer), leva à data e
## ao lugar de um acontecimento e espera o clique no globo que escolhe o lugar. Um rascunho (open_draft) só vai ao banco quando o usuário grava.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")

var navigate := Callable()   # larga a ferramenta em uso (o clique no globo volta a ser de navegar)
var focus_map := Callable()  # func(direção, zoom): leva a câmera a um ponto
var hub
var panel
var clock
var _waiting := false


func setup(domain_hub, chronicle_panel, world_clock) -> void:
	hub = domain_hub
	panel = chronicle_panel
	clock = world_clock
	if not hub.usable:
		return
	for picker in [panel.filter_country, panel.form_country]:
		picker.lookup = hub.sheet.lookup
	panel.filters_changed.connect(refresh)
	panel.new_requested.connect(func() -> void:
		open_draft({"title": "", "kind": "", "from": hub.shown_t, "to": hub.shown_t, "text": "", "countries": []}))
	panel.edit_requested.connect(func(id: int) -> void:
		var e: Dictionary = hub.registry.Event(id)
		if not e.is_empty():
			panel.show_form(e, Array(hub.registry.EventKinds())))
	panel.save_requested.connect(_save)
	panel.delete_requested.connect(func(id: int) -> void:
		hub.record("Apagar da crônica", func(): return hub.registry.DeleteEvent(id), 0)
		panel.show_list()
		refresh())
	panel.date_requested.connect(func(t: int) -> void:
		if t == clock.now:
			clock.exit_view()
		else:
			clock.enter_view(t))
	panel.map_requested.connect(func(lat: float, lon: float) -> void:
		if focus_map.is_valid():
			focus_map.call(EvronGeo.dir(lat, lon), 1.0 + 2.5 * 150.0 / EvronGeo.RADIUS_KM))
	panel.country_requested.connect(hub.open)
	panel.place_requested.connect(func() -> void:
		if navigate.is_valid():
			navigate.call()
		_waiting = true
		panel.waiting = true
		panel.show_message("Clique no globo onde aconteceu (Esc cancela)."))
	panel.cancel_requested.connect(cancel_click)
	if hub.commands != null:
		hub.commands.applied.connect(func(_cmd: Object) -> void: refresh())
		hub.commands.changed.connect(_show_in_sheet)
	hub.sheet_loaded.connect(func(_sheet: Dictionary, _geo: Dictionary) -> void: _show_in_sheet())


func set_open(open: bool) -> void:
	if not hub.usable or panel.visible == open:
		return
	if open and navigate.is_valid():
		navigate.call()
	if not open:
		cancel_click()
	panel.visible = open
	refresh()


## Abre a lista só com os acontecimentos de um país.
func open_for(country_id: int) -> void:
	set_open(true)
	panel.show_list()
	panel._filter_country(country_id, hub.registry.Name(country_id))


## A linha Crônica da ficha de um país.
func _show_in_sheet() -> void:
	var id: int = hub.current()
	if hub.usable and id != 0 and String(hub.registry.Kind(id)) == "pais":
		hub.sheet.overview.show_events(hub.registry.Chronicle(id, "", panel.ALWAYS, panel.FOREVER, panel.LIMIT))


## Relê a lista com os filtros (mesmo com o formulário na frente dela, que não muda).
func refresh() -> void:
	if not hub.usable or not panel.visible:
		return
	panel.show_kinds(Array(hub.registry.EventKinds()))
	var f: Dictionary = panel.filters()
	panel.show_events(hub.registry.Chronicle(f.country, f.kind, f.from, f.to, panel.LIMIT + 1))


## Abre a janela com o formulário preenchido e ainda não gravado: {title, kind, from, to, text, countries: [{id, name}]}.
func open_draft(draft: Dictionary) -> void:
	if not hub.usable:
		return
	cancel_click()
	panel.show_form(draft, Array(hub.registry.EventKinds()))
	set_open(true)


func _save(e: Dictionary) -> void:
	var id = hub.record("Mudar a crônica" if e.id != 0 else "Anotar na crônica", func(): return hub.registry.SaveEvent(e), 0)
	if id == null:  # o C# recusou: o formulário fica como está
		panel.show_message("Não deu para gravar: um dos países ou o próprio acontecimento pode ter sido apagado.")
		return
	panel.show_list()
	refresh()
	panel.open_event(int(id))


## Um clique no globo em n. true = era da crônica (o lugar do acontecimento).
func click(n: Vector3) -> bool:
	if not _waiting or not panel.visible or n == Vector3.ZERO:
		return false
	var ll := EvronGeo.lat_lon(n)
	cancel_click()
	panel.set_place(ll.x, ll.y)
	return true


func cancel_click() -> void:
	if _waiting:
		_waiting = false
		panel.waiting = false
		panel.show_message("")
