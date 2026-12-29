extends RefCounted
## Recursos na tela: liga o painel ao Registry. A área de uma ocorrência é pintada como os países (TerritoryEditor), numa camada por
## recurso, e o mapa mostra a do recurso escolhido; os pontos têm uma camada de rótulos. Toda gravação vira um comando na pilha de
## desfazer; a pilha avisa quando muda (inclusive ao desfazer) e o painel e o globo são relidos. Main roteia o clique no globo (click).

const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const ResourcePanel = preload("res://scripts/ui/resource_panel.gd")
const TerritoryEditor = preload("res://scripts/app/territory_editor.gd")
const Calendar = preload("res://scripts/world/calendar.gd")


const Batch = preload("res://scripts/edit/command_stack.gd").Batch  # vários comandos que são um só para o autor
const ResourcePlanScript = preload("res://scripts/world/ResourcePlan.cs")
const TerritoryScript = preload("res://scripts/world/Territory.cs")
const EvronMaps = preload("res://scripts/data/evron_maps.gd")
const PlanetWriter = preload("res://scripts/world/planet_writer.gd")

const REC_LIMIT := 400  # lugares no modo Recursos, os maiores primeiro: cada um é um nome na tela

signal rec_changed(on: bool)    # o modo de mapa Rec ligou ou desligou (a barra de modos e a legenda acompanham)
signal rec_drawn                # o Rec foi redesenhado: a legenda relê rec_entries e rec_hidden

var rec := false                # o modo de mapa Rec: todos os recursos juntos, cada um na sua cor
var rec_hidden := {}            # tipo -> true: desligado na legenda do modo Recursos
var rec_entries: Array = []     # o que a legenda mostra: [{id, name, rgb, category, count}]
var _rec_layers: Array = []     # [tipo, camada] das áreas desenhadas no modo Recursos, na ordem das cores
var _drawing_rec := false
var _rec_places: Array = []     # os lugares desenhados no modo Recursos: é neles que o clique acerta
var _all_places: Array = []     # Registry.Occurrences(0), relido só quando algo muda: um planeta tem milhares
var _all_stamp := ""
var hub
var panel: ResourcePanel
var layer                       # PlaceLayer dos pontos e dos nomes das áreas
var commands                    # CommandStack
var territories: TerritoryEditor
var generator                   # o generator_controller (prévia e aplicar), se ligado
var navigate := Callable()      # sai do pincel ou da pintura antes de esperar um clique
var focus_map := Callable()     # func(direção, zoom)
var clock                       # WorldClock: o estoque de um bem fabricado é o da data na tela
var terrain                     # o relevo: onde cada ponto cai, para o filtro por país
var type_id := 0
var occurrence_id := 0
var _waiting := ""              # "" | "place" | "move": o que o próximo clique no globo faz
var _back_level := "pais"       # o mapa que volta quando o recurso sai da tela
var _centers_key := ""
var _centers := {}              # área -> [direção, km², raio equivalente]
var _key := 0
var every_country := false       # com um país selecionado, o autor pediu para ver o mundo todo
var _country := 0               # o país que filtra o painel (0 = nenhum)
var _inside_key := ""
var _inside := {}                # {occurrences: {id: true}, goods: {bem: true}, count e reserve: {recurso: total}} do país


func setup(domain_hub, resource_panel, place_layer, command_stack, territory_editor) -> void:
	hub = domain_hub
	panel = resource_panel
	layer = place_layer
	commands = command_stack
	territories = territory_editor
	if not hub.usable:
		return
	commands.changed.connect(func() -> void:
		_all_stamp = ""
		refresh())
	panel.minerals_requested.connect(add_minerals)
	# Outro país selecionado (ou nenhum) muda o que o painel mostra.
	hub.sheet_loaded.connect(func(_sheet: Dictionary, _geo: Dictionary) -> void: _selection_changed.call_deferred())
	hub.selection_cleared.connect(func() -> void: _selection_changed.call_deferred())
	panel.every_country_toggled.connect(func(on: bool) -> void:
		every_country = on
		refresh())
	# Outro mapa na tela (outro nível, ou a prévia de uma geração) encerra o Rec.
	territories.territory_level_shown.connect(func(_level: String, _layer) -> void:
		if rec:
			set_rec(false))
	territories.preview_image.connect(func(img) -> void:
		if rec and not _drawing_rec and img != null:
			rec = false
			rec_changed.emit(false))
	territories.resource_owner_picked.connect(func(id: int) -> void:
		occurrence_id = id
		_fix_edited()
		refresh())
	panel.fixed_toggled.connect(func(on: bool) -> void:
		_apply("fixar ocorrência" if on else "liberar ocorrência", hub.registry.SetFixed(occurrence_id, on)))
	panel.query_changed.connect(refresh)
	panel.type_chosen.connect(func(id: int) -> void:
		leave_painting()
		cancel_click()
		type_id = id
		occurrence_id = 0
		show_map()
		refresh())
	panel.occurrence_chosen.connect(func(id: int) -> void:
		leave_painting()
		cancel_click()
		occurrence_id = id
		refresh())
	panel.create_requested.connect(create_type)
	panel.lookup = func(text: String) -> Array:
		var found = hub.registry.Search(text, "", "", 0, hub.shown_t)
		return found if found != null else []
	panel.details_saved.connect(_save_details)
	panel.knowledge_added.connect(func(entity: int, from_year: String, to_year: String, estimate: String, note: String) -> void:
		var period := _period(from_year, to_year)
		var value: float = hub.parse_number(estimate) if estimate.strip_edges() != "" else NAN
		if period.is_empty() or (estimate.strip_edges() != "" and (is_nan(value) or value < 0.0)):
			panel.show_message("Confira os anos (o primeiro antes do segundo) e a estimativa (um número, zero ou mais).")
			return
		hub.registry.AddKnowledge(occurrence_id, entity, period.from, period.to, value, note)
		refresh())
	panel.knowledge_removed.connect(func(id: int) -> void:
		hub.registry.DeleteKnowledge(id)
		refresh())
	panel.right_added.connect(func(entity: int, kind: String, from_year: String, to_year: String, note: String) -> void:
		var period := _period(from_year, to_year)
		if period.is_empty():
			panel.show_message("Confira os anos: o primeiro tem de vir antes do segundo.")
			return
		hub.registry.AddRight(occurrence_id, entity, kind, period.from, period.to, note)
		refresh())
	panel.right_removed.connect(func(id: int) -> void:
		hub.registry.DeleteRight(id)
		refresh())
	panel.back_requested.connect(func() -> void:
		leave_painting()
		cancel_click()
		if generator != null:
			generator.close()
		type_id = 0
		occurrence_id = 0
		show_map()
		refresh())
	panel.type_saved.connect(func(n: String, description: String, category: String, unit: String, color: Color) -> void:
		var rate: float = hub.parse_number(panel.type_per_person.text)
		if is_nan(rate) or rate <= 0.0:
			panel.show_message("Cada pessoa produz uma quantidade maior que zero por mês.")
			return
		var renewable: bool = panel.type_renewable.button_pressed
		var edited = hub.registry.SetResourceType(type_id, n, description, category, unit, color.to_rgba32() >> 8)
		if edited == null:
			_apply("editar recurso", null, "O recurso precisa de um nome.")
			return
		var steps: Array = [edited]
		var production = hub.registry.SetGoodProduction(type_id, rate, renewable)
		if production != null:
			steps.append(production)
		push_batch("editar recurso", steps))
	panel.type_delete_requested.connect(func() -> void:
		leave_painting()
		_apply("excluir recurso", hub.registry.DeleteResourceType(type_id), "Exclua antes as ocorrências deste recurso.")
		show_map())
	panel.area_requested.connect(new_area)
	panel.paint_requested.connect(paint)
	panel.point_requested.connect(func() -> void: _wait("place", "Clique no globo para colocar o ponto (Esc cancela)."))
	panel.move_requested.connect(func() -> void: _wait("move", "Clique no novo lugar do ponto (Esc cancela)."))
	panel.cancel_requested.connect(cancel_click)
	panel.occurrence_saved.connect(func(n: String, note: String) -> void:
		_apply("editar ocorrência", hub.registry.SetOccurrenceText(occurrence_id, n, note)))
	panel.reserve_saved.connect(func(text: String) -> void:
		var value: float = hub.parse_number(text) if text.strip_edges() != "" else NAN
		if text.strip_edges() != "" and (is_nan(value) or value < 0.0):
			panel.show_message("Informe um número, zero ou mais (vazio = desconhecido).")
			return
		_apply("definir o tamanho do lugar", hub.registry.SetOccurrenceReserve(occurrence_id, value) if panel._limited
			else hub.registry.SetOccurrenceWorkers(occurrence_id, value)))
	panel.duplicate_requested.connect(func() -> void:
		var cmd = hub.registry.DuplicatePoint(occurrence_id)
		if cmd != null:
			occurrence_id = cmd.Id
		_apply("duplicar ponto", cmd))
	panel.delete_requested.connect(delete_occurrence)
	panel.focus_requested.connect(focus)


func set_open(open: bool) -> void:
	if not hub.usable or panel.visible == open:
		return
	if open and navigate.is_valid():
		navigate.call()
	if not open:
		leave_painting()
		cancel_click()
		if generator != null:
			generator.close()
	panel.visible = open
	show_map()
	refresh()


func create_type(type_name: String, category := "") -> void:
	leave_painting()
	var made := create_good(type_name, category, panel.chosen_unit())
	if made == 0:
		_apply("criar recurso", null, "Dê um nome ao recurso.")
		return
	type_id = made
	occurrence_id = 0
	panel.new_name.text = ""
	panel.query.text = ""
	panel.new_toggle.button_pressed = false
	show_map()
	refresh()  # o push dentro de create_good redesenhou antes de o recurso novo virar o escolhido


## Cria o tipo já na categoria e na unidade, num desfazer só, sem mexer na tela (o perfil também cria bens por aqui). 0 = recusado.
func create_good(type_name: String, category := "manufatura", unit := "") -> int:
	var cmd = hub.registry.CreateResourceType(type_name)
	if cmd == null:
		return 0
	var steps: Array = [cmd]
	if category != "" or unit != "":
		var t: Dictionary = hub.registry.ResourceTypes("").filter(func(x): return int(x.id) == cmd.Id)[0]
		var categorized = hub.registry.SetResourceType(cmd.Id, t.name, "", category, unit, int(t.rgb))
		if categorized != null:
			steps.append(categorized)
	push_batch("criar recurso", steps)
	return cmd.Id


## Uma área nova do recurso escolhido, já no modo pintar.
func new_area() -> void:
	if type_id == 0:
		return
	leave_painting()
	cancel_click()
	var cmd = hub.registry.AddArea(type_id)
	if cmd != null:
		occurrence_id = cmd.Id
	_apply("criar área de recurso", cmd)
	if cmd != null:
		paint()


## Pinta (ou continua pintando) a área escolhida.
func paint() -> void:
	var o := _occurrence()
	if o.is_empty() or o.kind != "area":
		return
	cancel_click()
	if navigate.is_valid():
		navigate.call()
	show_map()
	_fix_edited()
	territories.start_resource(level(), occurrence_id)


## Excluir leva junto a pintura da área, num comando só.
func delete_occurrence() -> void:
	var o := _occurrence()
	if o.is_empty():
		return
	leave_painting()
	cancel_click()
	var painted = null
	if o.kind == "area":
		var map = territories.layer(level())
		painted = map.ClearOwner(occurrence_id) if map != null else null
	var suppressed = hub.registry.SuppressOccurrence(occurrence_id) if o.origin == "gerada" else null  # não volta na próxima geração
	var removed = hub.registry.DeleteOccurrence(occurrence_id)
	if removed == null:
		if suppressed != null:
			suppressed.Undo()
		if painted != null:
			painted.Undo()
		_apply("excluir ocorrência", null)
		return
	var steps: Array = []
	if suppressed != null:
		steps.append(suppressed)
	if painted != null:
		steps.append(painted)
	steps.append(removed)
	push_batch("excluir ocorrência", steps)


func focus() -> void:
	var o := _occurrence()
	if o.is_empty() or not focus_map.is_valid():
		return
	if o.kind == "ponto":
		focus_map.call(EvronGeo.dir(o.lat, o.lon), 1.0 + maxf(5.0 * _radius_km(o), 375.0) / EvronGeo.RADIUS_KM)
	elif _centers.has(occurrence_id):
		var c: Array = _centers[occurrence_id]
		focus_map.call(c[0], 1.0 + 2.5 * maxf(sqrt(c[1] / PI), 150.0) / EvronGeo.RADIUS_KM)
	else:
		panel.show_message("Essa área ainda não foi pintada.")


## O raio do círculo com a área do lugar (0 = é só um ponto).
static func _radius_km(o: Dictionary) -> float:
	return sqrt(float(o.area_km2) / PI)


func cancel_click() -> void:
	if _waiting != "":
		_waiting = ""
		panel.waiting = false
		panel.show_message("")


## Um clique no globo em n. true = era dos recursos (colocar, mover ou escolher o que está na tela).
## Liga ou desliga o modo de mapa Rec. Ligado, a camada política mostra as áreas de todos os recursos visíveis (uma cor por recurso) e
## os pontos deles aparecem no globo; um clique num deles abre o recurso no painel.
func set_rec(on: bool) -> void:
	if hub == null or not hub.usable or rec == on:
		return
	rec = on
	if on:
		_draw_rec()
	else:
		_rec_layers = []
		territories.end_preview()
	rec_changed.emit(on)
	refresh()


## Mostra ou esconde um recurso no modo Recursos (a legenda).
func set_rec_visible(id: int, shown: bool) -> void:
	if shown:
		rec_hidden.erase(id)
	else:
		rec_hidden[id] = true
	if rec:
		refresh()


func set_all_rec_visible(shown: bool) -> void:
	rec_hidden.clear()
	if not shown:
		for t in rec_entries:
			rec_hidden[int(t.id)] = true
	if rec:
		refresh()


func _places() -> Array:
	var stamp: String = hub.registry.OccurrenceStamp()
	if stamp != _all_stamp:
		_all_stamp = stamp
		_all_places = hub.registry.Occurrences(0)
	return _all_places


## O que o modo Recursos desenha: os pontos dos recursos ligados, uma vez por jazida (com todos os minerais dela), os do autor antes e os
## maiores primeiro.
func _rec_shown() -> Array:
	var sites := {}
	for o in _places():
		if o.kind != "ponto" or rec_hidden.has(int(o.type_id)):
			continue
		var key = int(o.id) if o.deposit == "" else [o.lat, o.lon, o.deposit]
		if sites.has(key):
			sites[key].type += ", " + o.type
		else:
			sites[key] = o.duplicate()
	var ranked := [[], [], [], [], [], []]
	for o in sites.values():
		ranked[5 if o.deposit == "" else ResourcePanel.SIZES.find(o.size)].append(o)
	ranked.reverse()
	return ranked.reduce(func(all, some): return all + some, []).slice(0, REC_LIMIT)


## Os recursos do planeta (minerais, lavouras, criações…), uma vez só, num desfazer só. Onde o autor afundou a terra não entra nada.
func add_minerals() -> void:
	if not can_add_minerals():
		return
	panel.minerals_button.disabled = true
	panel.show_message("Procurando os recursos do planeta…")
	await panel.get_tree().process_frame
	await panel.get_tree().process_frame  # o aviso aparece antes da conta
	panel.minerals_button.disabled = false
	var made := PlanetWriter.minerals(EvronMaps.directory().trim_suffix("/"))
	var why: String = made[1]
	if why == "":
		var sites: Array = JSON.parse_string(made[0]).filter(func(s): return s.mar or terrain.HeightAt(EvronGeo.dir(s.lat, s.lon)) >= 0.0)
		hub.registry.BeginRecord()
		var result = hub.registry.ImportMinerals(JSON.stringify(sites))
		var edit = hub.registry.EndRecord()
		why = result if result is String else "veja o log"
		if edit != null:
			commands.push("pôr os recursos do planeta", edit)
	panel.show_message("" if why == "" else "Não deu para pôr os recursos: %s." % why)


## Um planeta novo chega com as jazidas num arquivo: a primeira abertura as grava, e só ela.
func receive_minerals() -> void:
	var path := EvronMaps.directory() + PlanetWriter.MINERALS
	if EvronMaps.world == "" or not hub.usable or not FileAccess.file_exists(path):
		return
	if not hub.registry.HasMinerals() and hub.registry.ImportMinerals(FileAccess.get_file_as_string(path)) != "":
		push_warning("Os recursos do planeta não entraram; o botão da janela Recursos tenta de novo.")
	DirAccess.remove_absolute(path)


func can_add_minerals() -> bool:
	return EvronMaps.world != "" and EvronMaps.world_info(EvronMaps.world).get("origem", {}).has("semente") and not hub.registry.HasMinerals()


func _draw_rec() -> void:
	var areas := {}
	for id in hub.registry.ExtractedGoods():
		areas[int(id)] = true
	rec_entries = []
	_rec_layers = []
	var layers: Array[TerritoryScript] = []
	var colors: Array = []
	var plan = ResourcePlanScript.new()  # os métodos dele são estáticos, mas o GDScript os chama por uma instância
	for t in hub.registry.ResourceTypes(""):
		if int(t.count) == 0:
			continue  # fora do mapa (os fabricados ficam nos povoados)
		rec_entries.append(t)
		if rec_hidden.has(int(t.id)) or not areas.has(int(t.id)):
			continue
		# shortcut: cada camada aberta fica na memória (ver TerritoryEditor.layer); com muitos recursos em área, pesa.
		var area_layer = territories.layer(TerritoryEditor.RESOURCE + str(t.id))
		if area_layer == null:
			continue
		var owner: int = plan.LayerOwner(layers.size())
		layers.append(area_layer)
		_rec_layers.append([int(t.id), area_layer])
		colors.append({"id": owner, "rgb": int(t.rgb), "top": owner})
	_drawing_rec = true
	territories.show_preview(plan.LayersImage(territories.territory.Size, layers), colors)
	_drawing_rec = false
	rec_drawn.emit()


## O clique no modo Recursos: um ponto perto ou a área sob o clique abre o recurso (e o lugar) no painel. true = era de um recurso.
func _rec_click(n: Vector3, tolerance_km: float) -> bool:
	var picked_type := 0
	var picked := 0
	var nearest := INF
	for o in _rec_places:
		var km := EvronGeo.distance_km(n, EvronGeo.dir(o.lat, o.lon))
		if km < nearest and km <= maxf(tolerance_km, _radius_km(o)):
			nearest = km
			picked_type = int(o.type_id)
			picked = int(o.id)
	if picked == 0:
		for pair in _rec_layers:
			var owner: int = pair[1].OwnerAt(n)
			if owner != 0:
				picked_type = pair[0]
				picked = owner
	if picked == 0:
		return false
	set_rec(false)
	set_open(true)
	type_id = picked_type
	occurrence_id = picked
	show_map()
	refresh()
	return true


func click(n: Vector3, tolerance_km: float) -> bool:
	if rec and hub.usable and n != Vector3.ZERO and (not panel.visible or type_id == 0):
		return _rec_click(n, tolerance_km)
	if not hub.usable or not panel.visible or n == Vector3.ZERO:
		return false
	if generator != null and generator.active():
		generator.click(n, tolerance_km)
		return true  # na prévia o clique é só das sugestões
	if type_id == 0:
		return false
	var ll := EvronGeo.lat_lon(n)
	if _waiting == "place":
		cancel_click()
		var cmd = hub.registry.AddPoint(type_id, ll.x, ll.y)
		if cmd != null:
			occurrence_id = cmd.Id
		_apply("colocar ponto", cmd)
		return true
	if _waiting == "move":
		cancel_click()
		_apply("mover ponto", hub.registry.MovePoint(occurrence_id, ll.x, ll.y))
		return true
	var hits: PackedInt64Array = hub.registry.PointsAt(type_id, ll.x, ll.y, tolerance_km)
	if hits.is_empty():  # longe dos centros: a jazida em cuja área o clique caiu
		for o in hub.registry.Occurrences(type_id):
			if o.deposit != "" and EvronGeo.distance_km(n, EvronGeo.dir(o.lat, o.lon)) <= _radius_km(o):
				hits.append(int(o.id))
	var picked := 0
	if not hits.is_empty():
		# Cliques repetidos no mesmo lugar passam por todos os pontos que se sobrepõem.
		picked = hits[(hits.find(occurrence_id) + 1) % hits.size()]
	elif territories.territory_level == level():
		var owner: int = territories.territory.OwnerAt(n)
		if owner != 0 and hub.registry.OccurrenceType(owner) == type_id:
			picked = owner
	if picked == 0:
		return false
	occurrence_id = picked
	refresh()
	return true


func _selection_changed() -> void:
	if panel.visible and _selected_country() != _country:
		every_country = false
		refresh()


## O país selecionado (0 = nenhum, ou o selecionado não é um país).
func _selected_country() -> int:
	var id: int = hub.current()
	return id if id != 0 and hub.registry.Kind(id) == "pais" else 0


## O que está dentro do país: refeito só quando o país, as pinturas, as ocorrências ou os povoados mudam.
func _inside_of(country: int) -> Dictionary:
	var countries = territories.layer("pais")
	var layers := {}
	var versions: Array = [country, countries.Version]
	for good in hub.registry.ExtractedGoods():
		var area_layer = territories.layer(TerritoryEditor.RESOURCE + str(good))
		if area_layer != null:
			layers[good] = area_layer
			versions.append(area_layer.Version)
	versions.append(hub.registry.OccurrenceStamp())
	var activities: Array = []
	for place in hub.registry.Settlements():
		activities.append([place.id, place.lat, place.lon, hub.registry.Activities(int(place.id)).size(), hub.registry.Stock(int(place.id)).size()])
	versions.append(activities.hash())
	var key := var_to_str(versions)
	if key != _inside_key:
		_inside_key = key
		var found: Dictionary = hub.registry.CountryResources(country, countries, terrain, layers)
		_inside = {"occurrences": {}, "goods": {}}
		for kind in _inside:
			for id in found[kind]:
				_inside[kind][int(id)] = true
		_inside["count"] = {}
		_inside["reserve"] = {}
		_inside["workers"] = {}
		_inside["area"] = {}
		for o in _places():
			if _inside.occurrences.has(int(o.id)):
				var type := int(o.type_id)
				_inside.count[type] = _inside.count.get(type, 0) + 1
				_inside.area[type] = _inside.area.get(type, 0.0) + o.area_km2
				if not is_nan(o.reserve):
					_inside.reserve[type] = _inside.reserve.get(type, 0.0) + o.reserve
				if not is_nan(o.workers):
					_inside.workers[type] = _inside.workers.get(type, 0.0) + o.workers
	return _inside


## Relê o catálogo (o que desfazer também muda) e redesenha o globo se os pontos ou os nomes das áreas mudaram.
func refresh() -> void:
	if hub == null or not hub.usable:
		return
	var shown: Array = []
	if panel.visible:
		var current := {}
		for t in hub.registry.ResourceTypes(""):
			if int(t.id) == type_id:
				current = t
		if current.is_empty():
			type_id = 0
		var mine: Array = hub.registry.Occurrences(type_id) if type_id != 0 else []
		if mine.filter(func(o): return int(o.id) == occurrence_id).is_empty():
			occurrence_id = 0
		_country = _selected_country()
		var inside := _inside_of(_country) if _country != 0 and not every_country else {}
		if not inside.is_empty():
			# O lugar escolhido fica na lista mesmo fora do país: uma área nova ainda não tem pintura.
			mine = mine.filter(func(o): return inside.occurrences.has(int(o.id)) or int(o.id) == occurrence_id)
		_measure(mine)
		_find_countries(mine)
		panel.minerals_button.visible = can_add_minerals()
		var rows: Array = hub.registry.ResourceTypes(panel.query.text)
		var areas: Dictionary = hub.registry.DepositAreas()
		var uses := {}  # bem -> os perfis que o produzem: o estado de um fabricado na lista e a aba Produção dele
		for profile in hub.registry.Profiles():
			for x in profile.goods:
				uses.get_or_add(int(x.good_id), []).append(String(profile.name))
		for t in rows:
			t["profiles"] = uses.get(int(t.id), []).size()
			t["area_km2"] = areas.get(int(t.id), 0.0)
		if not inside.is_empty():
			rows = rows.filter(func(t): return inside.count.has(int(t.id)) or inside.goods.has(int(t.id)))
			for t in rows:
				t["count"] = inside.count.get(int(t.id), 0)
				t["reserve"] = inside.reserve.get(int(t.id), NAN)
				t["workers"] = inside.workers.get(int(t.id), NAN)
				t["area_km2"] = inside.area.get(int(t.id), 0.0)
				t["made_here"] = inside.goods.has(int(t.id))
		panel.show_country("" if _country == 0 else String(hub.registry.Name(_country)), every_country)
		panel.show_types(rows, type_id)
		panel.show_type(current)
		panel.show_occurrences(mine, occurrence_id)
		panel.show_occurrence(_occurrence())
		if panel._made:
			var t: int = clock.shown() if clock != null else 9223372036854775807
			panel.show_made(uses.get(type_id, []),
				hub.registry.GoodMakers(type_id, t), current.unit)
		shown = mine.duplicate()
		shown.sort_custom(func(a, b): return ResourcePanel.SIZES.find(a.size) > ResourcePanel.SIZES.find(b.size))  # o nome dos maiores tem preferência
		if generator != null:
			generator.show_type(type_id)
			if generator.active():  # na prévia, as geradas que vão sair somem
				shown = mine.filter(func(o): return o.origin != "gerada" or o.fixed)
	var rec_view: bool = rec and (not panel.visible or type_id == 0)
	var renewables := {}
	if rec_view:
		_draw_rec()  # desfazer e refazer também mudam as áreas
		_rec_places = _rec_shown()
		shown = _rec_places
		for t in rec_entries:
			if t.renewable:
				renewables[int(t.id)] = true
	if TerritoryEditor.is_resource(territories.territory_level):
		# Desfazer a criação da área que está sendo pintada encerra a pintura.
		if territories.painting_territory and hub.registry.OccurrenceType(territories.territory_owner) == 0:
			territories.stop_painting()
		territories.refresh_palette()
	var items: Array = []
	for o in shown:
		var at: Vector2
		if o.kind == "ponto":
			at = Vector2(o.lat, o.lon)
		elif _centers.has(int(o.id)):
			at = EvronGeo.lat_lon(_centers[int(o.id)][0])
		else:
			continue
		var title: String = o.type if o.name == "" else "%s · %s" % [o.name, o.type]
		if rec_view and o.deposit != "":
			title = "%s: %s" % [o.deposit, o.type] if o.deposit != o.type else o.type
		elif rec_view:  # no modo Recursos, quanta gente cabe vai junto do nome (sem isso, ninguém extrai)
			title += " · " + ("renovável" if renewables.has(int(o.type_id)) else "sem tamanho" if is_nan(o.workers) else ResourcePanel.fits(o.workers))
		var color := ResourcePanel._color(o.rgb)
		items.append({"place_id": o.id, "lat": at.x, "lon": at.y, "radius_km": 0.0,
			"color": Color.WHITE if int(o.id) == occurrence_id else color, "label": ("◆ " if o.kind == "ponto" else "") + title})
		if o.deposit != "" and terrain != null:
			items[-1]["fill"] = color
			items[-1]["outline"] = terrain.Outline(EvronGeo.dir(o.lat, o.lon), o.area_km2)
	if panel.visible and generator != null:
		if generator.review.active():
			items = []  # na avaliação às cegas, o que já existe revelaria quais lugares vêm da regra
		items.append_array(generator.labels())
	var key: int = items.hash()
	if key != _key:
		_key = key
		layer.show_items(items)


## O país de cada lugar, pelo território pintado embaixo dele (null = ninguém).
func _find_countries(mine: Array) -> void:
	var countries = territories.layer("pais")
	var names := {0: null}
	for o in mine:
		var owner := 0
		if countries != null and (o.kind == "ponto" or _centers.has(int(o.id))):
			owner = int(countries.OwnerAt(EvronGeo.dir(o.lat, o.lon) if o.kind == "ponto" else _centers[int(o.id)][0]))
		if not names.has(owner):
			names[owner] = String(hub.registry.Name(owner))
		o["country"] = names[owner]


## Põe em cada área o tamanho pintado e acha os centros (a varredura do mapa só se repete quando a camada muda).
func _measure(mine: Array) -> void:
	_centers = _centers if _centers_key != "" else {}
	var has_area := mine.any(func(o): return o.kind == "area")
	var map = territories.layer(level()) if has_area else null
	if map == null:
		_centers = {}
		_centers_key = ""
	else:
		var key := "%s:%d" % [level(), map.Version]
		if key != _centers_key and not territories.territory_stroking:
			_centers_key = key
			_centers = map.Centroids()
	for o in mine:
		if o.kind == "area":
			o["area_km2"] = map.AreaKm2(int(o.id)) if map != null else 0.0


## O mapa mostra a camada do recurso escolhido enquanto o painel está aberto; depois volta ao que estava.
func show_map() -> void:
	var current: String = territories.territory_level
	if territories.painting_territory or territories.drafting:
		return
	# Abrir a camada de um recurso ocupa ~16 MB até fechar o mundo: os minerais do planeta são só pontos e não precisam dela.
	if panel.visible and type_id != 0 and not _only_points():
		if not TerritoryEditor.is_resource(current):
			_back_level = current
		territories.show_level(level())
	elif TerritoryEditor.is_resource(current):
		territories.show_level(_back_level)


func _only_points() -> bool:
	return hub.registry.IsMineral(type_id) and not Array(hub.registry.ExtractedGoods()).has(type_id)


## Sai da pintura de uma área (a de um país, em andamento, não é assunto dos recursos).
func leave_painting() -> void:
	if territories.painting_territory and TerritoryEditor.is_resource(territories.territory_level):
		territories.stop_painting()


func level() -> String:
	return TerritoryEditor.RESOURCE + str(type_id)


func _save_details(d: Dictionary) -> void:
	var numbers := {}
	for key in ["grade", "depth", "renewal"]:
		numbers[key] = hub.parse_number(d[key]) if String(d[key]).strip_edges() != "" else NAN
		if String(d[key]).strip_edges() != "" and (is_nan(numbers[key]) or numbers[key] < 0.0):
			panel.show_message("Teor, profundidade e renovação são números, zero ou mais (vazio = não informado).")
			return
	var period := _period(d.from, d.to)
	if period.is_empty():
		panel.show_message("Confira os anos: o primeiro tem de vir antes do segundo.")
		return
	_apply("detalhes da ocorrência", hub.registry.SetOccurrenceDetails(occurrence_id, numbers.grade, numbers.depth, d.access, numbers.renewal,
		d.policy, period.from, period.to), "O teor vai de 0 a 100%.")


## Anos de texto -> {from, to} em segundos (vazio = sempre); {} se não vale.
func _period(from_year: String, to_year: String) -> Dictionary:
	var out := {"from": hub.ALWAYS, "to": hub.FOREVER}
	for pair in [["from", from_year], ["to", to_year]]:
		var text := String(pair[1]).strip_edges()
		if text == "":
			continue
		if not text.is_valid_int():
			return {}
		out[pair[0]] = Calendar.to_seconds(int(text), 1, 1)
	return out if out.from < out.to else {}


static func _year_text(t: int) -> String:
	if t == -9223372036854775807 - 1 or t == 9223372036854775807:
		return ""
	return str(Calendar.from_seconds(t).year)


func _with_period(row: Dictionary) -> Dictionary:
	var from := _year_text(row.from)
	var to := _year_text(row.to)
	row["period"] = "sempre" if from == "" and to == "" else ("desde o ano %s" % from if to == "" else ("até o ano %s" % to if from == "" else "anos %s a %s" % [from, to]))
	return row


## Comandos já aplicados que valem um desfazer só.
func push_batch(action: String, steps: Array) -> void:
	panel.show_message("")
	commands.push(action, Batch.new(steps))


## Pintar uma sugestão gerada a torna decisão do autor: fica fixada.
func _fix_edited() -> void:
	var o := _occurrence()
	if not o.is_empty() and o.origin == "gerada" and not o.fixed:
		_apply("fixar sugestão editada", hub.registry.SetFixed(occurrence_id, true))


func _occurrence() -> Dictionary:
	if occurrence_id != 0 and type_id != 0:
		for o in hub.registry.Occurrences(type_id):
			if int(o.id) == occurrence_id:
				o["reserve_info"] = hub.registry.OccurrenceReserve(occurrence_id)
				o["details"] = hub.registry.OccurrenceDetails(occurrence_id)
				o["from_year"] = _year_text(o.details.valid_from)
				o["to_year"] = _year_text(o.details.valid_to)
				o["knowledge"] = Array(hub.registry.Knowledge(occurrence_id)).map(func(k): return _with_period(k))
				o["rights"] = Array(hub.registry.Rights(occurrence_id)).map(func(r): return _with_period(r))
				var countries = territories.layer("pais")
				var map = territories.layer(level()) if o.kind == "area" else null
				o["shares"] = hub.registry.OccurrenceShares(occurrence_id, map, countries) if map != null and countries != null else []
				return o
	return {}


func _wait(what: String, text: String) -> void:
	if type_id == 0:
		return
	if navigate.is_valid():
		navigate.call()
	show_map()
	_waiting = what
	panel.waiting = true
	panel.show_message(text)


## cmd == null: o C# recusou (o motivo vai para o log); a tela volta ao que está gravado.
func _apply(action: String, cmd, refusal := "Não deu para fazer isso (veja o log).") -> void:
	if cmd == null:
		panel.show_message(refusal)
		refresh()
		return
	panel.show_message("")
	commands.push(action, cmd)  # push avisa changed, que chama refresh
