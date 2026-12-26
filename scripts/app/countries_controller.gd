extends RefCounted
## A tabela de Países: lê o mundo na data mostrada e a relê quando algo muda. Clicar numa linha abre a ficha; selecionar no mapa marca a linha.

var hub
var panel
var territories
var _queued := false


func setup(domain_hub, countries_panel, territory_editor, clock, demography) -> void:
	hub = domain_hub
	panel = countries_panel
	territories = territory_editor
	if not hub.usable:
		return
	panel.country_selected.connect(func(id: int) -> void:
		if id != hub.current():
			hub.open(id))
	panel.map_requested.connect(_focus)
	hub.commands.applied.connect(func(_cmd: Object) -> void: _soon())
	hub.search.summary_changed.connect(func(_text: String) -> void: _soon())  # um cadastro criado, renomeado ou apagado
	hub.sheet_loaded.connect(func(sheet: Dictionary, _geo: Dictionary) -> void: panel.table.select_id(int(sheet.id)))
	hub.selection_cleared.connect(func() -> void: panel.table.select_id(0))
	clock.state_changed.connect(_soon)
	demography.month_processed.connect(func(_end: int) -> void: _soon())


func set_open(open: bool) -> void:
	if not hub.usable or panel.visible == open:
		return
	panel.visible = open
	refresh()
	panel.table.select_id(hub.current())


## Uma mudança costuma dar vários avisos no mesmo quadro: a tabela é relida uma vez só.
func _soon() -> void:
	if panel.visible and not _queued:
		_queued = true
		refresh.call_deferred()


func refresh() -> void:
	_queued = false
	if panel.visible:
		panel.show_countries(rows())


## [{id, name, color, capital, area, population, divisions}] na data mostrada; null = não foi escrito (ou não foi pintado).
func rows() -> Array:
	var out: Array = []
	var outline: Array = Array(hub.registry.Outline(hub.shown_t))
	var divisions := {}
	for r in outline:
		if int(r.parent) != 0:
			divisions[int(r.parent)] = divisions.get(int(r.parent), 0) + 1
	var capitals := {}
	for p in hub.registry.MapItems(["politica"], 0, hub.shown_t):
		if p.role == "capital" and not capitals.has(int(p.entity_id)):
			capitals[int(p.entity_id)] = String(p.place)
	var map = territories.layer("pais")
	for r in outline:
		if r.kind != "pais":
			continue
		var id := int(r.id)
		var area: float = map.AreaKm2(id) if map != null and id <= 65535 else 0.0
		var pop: Dictionary = hub.registry.PopulationOf(id, hub.shown_t)
		out.append({"id": id, "name": String(r.name), "color": Color.hex(int(hub.registry.EntityColor(id)) << 8 | 0xFF), "capital": capitals.get(id),
			"area": area if area > 0.0 else null, "population": float(pop.total) if pop.has_total else null, "divisions": divisions.get(id, 0)})
	return out


## A câmera vai ao território; quem não tem, ao lugar da capital.
func _focus(id: int) -> void:
	if not hub.focus_area(id):
		for p in hub.registry.PresencesOf(id, hub.shown_t):
			if p.role == "capital":
				hub.focus_place(int(p.place_id))
				return
