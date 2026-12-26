extends RefCounted
## A tabela de Cidades: lê as cidades na data mostrada e as relê quando algo muda. A ficha de um país conta as mesmas: a linha Cidades dela
## vem daqui.

const EvronGeo = preload("res://scripts/data/evron_geo.gd")

var hub
var panel
var territories
var clock
var _queued := false


func setup(domain_hub, cities_panel, territory_editor, world_clock, demography, production) -> void:
	clock = world_clock
	hub = domain_hub
	panel = cities_panel
	territories = territory_editor
	if not hub.usable:
		return
	panel.map_requested.connect(hub.focus_place)
	panel.delete_requested.connect(hub.remove_place)
	hub.commands.changed.connect(_soon)
	hub.search.summary_changed.connect(func(_text: String) -> void: _soon())  # um cadastro criado, renomeado ou apagado
	hub.sheet_loaded.connect(func(_sheet: Dictionary, _geo: Dictionary) -> void: _soon())
	clock.state_changed.connect(_soon)
	demography.month_processed.connect(func(_end: int) -> void: _soon())
	production.changed.connect(_soon)


func set_open(open: bool) -> void:
	if not hub.usable or panel.visible == open:
		return
	panel.visible = open
	refresh()


## Abre a tabela só com as cidades de um país.
func open_for(country_id: int) -> void:
	set_open(true)
	panel.show_only(country_id, hub.registry.Name(country_id))


## O país aberto na ficha (0 = nenhum ou outro tipo de cadastro).
func _country() -> int:
	var id: int = hub.current()
	return id if id != 0 and String(hub.registry.Kind(id)) == "pais" else 0


## Uma mudança costuma dar vários avisos no mesmo quadro: as cidades são relidas uma vez só.
func _soon() -> void:
	if not _queued and (panel.visible or _country() != 0):
		_queued = true
		refresh.call_deferred()


func refresh() -> void:
	_queued = false
	if not hub.usable:
		return  # o mundo fechou antes de chegar a vez
	var country := _country()
	if not panel.visible and country == 0:
		return
	if panel.visible:
		hub.registry.SyncCityEconomies(clock.now)  # toda cidade tem economia (os trabalhadores), como na janela Economia
	var all := rows()
	if panel.visible:
		panel.show_cities(all)
	if country != 0:
		hub.sheet.overview.show_cities(all.filter(func(r): return r.country_id == country))


## [{id (do lugar), name, capital, country_id, country, culture_id, culture, population, workers, color}] na data mostrada. O país é o da ficha a
## que a cidade está ligada; sem nenhuma, o dono do território embaixo dela. null = não se sabe.
func rows() -> Array:
	var t: int = hub.shown_t
	var linked := {}  # lugar -> a presença de um país nele (a de capital vale mais)
	for p in hub.registry.MapItems(["politica"], 0, t):
		if p.kind == "pais" and (not linked.has(int(p.place_id)) or p.role == "capital"):
			linked[int(p.place_id)] = p
	var economy := {}
	for s in hub.registry.SettlementsAt(t):
		economy[int(s.place_id)] = s
	var countries = territories.layer("pais")
	var cultures = territories.layer("cultura")
	var names := {0: null}
	var colors := {0: Color.GRAY}
	var out: Array = []
	for c in hub.registry.Cities(t):
		var id := int(c.place_id)
		var link = linked.get(id)
		var at: Dictionary = link if link != null else economy[id] if economy.has(id) else hub.registry.Place(id)
		var dir := EvronGeo.dir(at.lat, at.lon)
		var country: int = int(link.entity_id) if link != null else int(countries.OwnerAt(dir)) if countries != null else 0
		var culture: int = int(cultures.OwnerAt(dir)) if cultures != null else 0
		for e in [country, culture]:
			if not names.has(e):
				names[e] = String(hub.registry.Name(e))
				colors[e] = Color.hex(int(hub.registry.EntityColor(e)) << 8 | 0xFF)
		out.append({"id": id, "name": String(c.name), "capital": link != null and link.role == "capital", "country_id": country, "country": names[country],
			"culture_id": culture, "culture": names[culture], "color": colors[country],
			"population": null if is_nan(c.population) else float(c.population), "workers": float(economy[id].workers) if economy.has(id) else null})
	return out
