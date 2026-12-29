extends RefCounted
## A economia na tela e no tempo. É um módulo do relógio (step_seconds e on_step): na virada de cada mês do calendário, processa o mês que
## terminou, produção e população juntas (Registry.RunWorldMonth, pelo DemographyController). Também liga o painel dos povoados ao Registry. Quem calcula e grava é o Registry.

const Calendar = preload("res://scripts/world/calendar.gd")
const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const TerritoryEditor = preload("res://scripts/app/territory_editor.gd")

const MAX_ROUTES := 60  # na lista, só as maiores rotas: com milhares de cidades o mapa viraria um novelo

signal changed  # os povoados foram relidos: alguma cidade pode ter nascido, mudado ou sumido
signal month_processed(end: int)

var hub
var panel
var layer                 # PlaceLayer dos povoados
var terrain
var territories           # as camadas pintadas dos recursos (para achar as áreas ao alcance)
var clock
var navigate := Callable()  # sai do pincel ou da pintura antes de esperar um clique
var focus_map := Callable()
var demography = null      # o DemographyController (recalcular); Main liga
var create_good := Callable()  # func(nome) -> id: o resource_controller cria o bem (Manufatura), com desfazer
var settlement_id := 0
var _profile_open := 0         # o perfil aberto no catálogo
var _outside := {}             # os bens dos perfis do povoado aberto que ficaram de fora: {bem: motivo}
var _queued := false               # há um refresh_soon marcado
var _waiting := ""        # "" | "create" | "move"
var pending_dir := Vector3.ZERO  # o ponto marcado para a cidade nova (ZERO = nenhum): o Main desenha o marcador


func setup(domain_hub, settlement_panel, settlement_layer, world_terrain, territory_editor, world_clock) -> void:
	hub = domain_hub
	panel = settlement_panel
	layer = settlement_layer
	terrain = world_terrain
	territories = territory_editor
	clock = world_clock
	if not hub.usable:
		return
	clock.register(self)
	panel.settlement_chosen.connect(func(id: int) -> void:
		cancel_click()
		settlement_id = id
		_redistribute()  # o que dá para fazer pode ter mudado desde o mês (um recurso novo, uma mina que acabou)
		panel.show_screen("povoado")
		refresh())
	# ‹ volta um passo: de produzir um bem, para o povoado; de aplicar, para os perfis; do resto, para a lista.
	panel.back_requested.connect(func() -> void:
		cancel_click()
		panel.show_message("")
		var screen: String = panel.current_screen()
		if screen in ["atividade", "perfis"] and settlement_id != 0:  # perfis abertos pela cidade voltam para ela
			panel.show_screen("povoado")
		elif screen == "aplicar":
			panel.show_screen("perfis")
		else:
			settlement_id = 0
			panel.show_screen("lista")
		refresh())
	panel.new_requested.connect(func() -> void:
		cancel_click()
		panel.show_screen("novo")
		refresh())
	panel.totals_requested.connect(func() -> void:
		panel.show_screen("totais")
		refresh())
	panel.demography_requested.connect(func() -> void:
		panel.show_screen("demografia")
		refresh())
	panel.demography_param_set.connect(func(key: String, value: float) -> void:
		hub.record("Mudar parâmetro da demografia", func(): hub.registry.SetDemographyParam(key, value))
		refresh())
	panel.demography_recompute_requested.connect(func(from: int) -> void:
		if demography != null:
			var n: int = demography.recompute(from)
			panel.show_message("Recalculados %d meses desde %s." % [n, Calendar.format(from, false)])
		refresh())
	panel.picker_requested.connect(func() -> void:
		panel.show_screen("atividade")
		refresh())
	panel.world_share_set.connect(func(pct: float) -> void:
		hub.registry.SetWorldWorkShare(pct)
		hub.registry.SyncCityEconomies(clock.now)
		hub.registry.DistributeAll(clock.shown(), terrain, layers(), demography.biomes())
		refresh.call_deferred())
	panel.follow_world_requested.connect(func() -> void:
		hub.registry.FollowWorldShare(settlement_id)
		hub.registry.SyncCityEconomies(clock.now)
		_redistribute()
		refresh())
	panel.create_requested.connect(func() -> void:
		_wait("create", "Clique no globo onde fica a cidade. Clique de novo para mover o marcador; Esc cancela."))
	panel.create_confirmed.connect(_create_at_pin)
	panel.move_requested.connect(func() -> void: _wait("move", "Clique no novo lugar da cidade (Esc cancela)."))
	panel.cancel_requested.connect(cancel_click)
	panel.good_create_requested.connect(func(good_name: String) -> void:
		var made: int = create_good.call(good_name) if create_good.is_valid() else 0
		if made == 0:
			panel.show_message("Dê um nome ao produto novo.")
			return
		panel.new_good.text = ""
		if _profile_open != 0:
			hub.registry.SetProfileGood(_profile_open, made, 1.0)
			_redistribute_all()
		refresh()
		panel.show_message("Produto criado e posto na atividade econômica. A unidade e quanto cada pessoa produz se escolhem no painel Recursos, em Editar."))
	panel.activity_added.connect(func(good: int, workers: int) -> void:
		if _do(func(): return hub.registry.AddActivity(settlement_id, good, workers), _free_text()):
			_redistribute()
			if panel.current_screen() == "atividade":
				panel.show_screen("povoado")  # posta a atividade, volta para o povoado ver o cartão dela
			refresh())
	panel.activity_workers_set.connect(func(id: int, workers: int) -> void:
		_do(func(): hub.registry.SetActivityWorkers(id, workers), _free_text())
		_redistribute())
	panel.share_set.connect(func(pct: float) -> void:
		hub.registry.SetSettlementShare(settlement_id, pct)
		hub.registry.SyncCityEconomies(clock.now)
		_redistribute()
		refresh())
	# --- perfis ---
	panel.profiles_requested.connect(func() -> void:
		panel.show_screen("perfis")
		refresh())
	panel.profile_created.connect(func(profile_name: String) -> void:
		if profile_name.strip_edges() == "":
			panel.show_message("Dê um nome à atividade econômica.")
			return
		var made = hub.registry.CreateProfile(profile_name)
		panel.new_profile.text = ""
		panel.show_message("")
		_profile_open = int(made) if made != null else 0
		refresh())
	panel.profile_renamed.connect(func(id: int, profile_name: String) -> void:
		_do(func(): hub.registry.RenameProfile(id, profile_name), "A atividade econômica precisa de um nome."))
	panel.profile_deleted.connect(func(id: int) -> void:
		hub.registry.DeleteProfile(id)
		_profile_open = 0
		refresh())
	panel.profile_good_set.connect(func(profile: int, good: int, weight: float) -> void:
		hub.registry.SetProfileGood(profile, good, weight)
		_profile_open = profile
		_redistribute_all()
		refresh())
	panel.apply_requested.connect(func(profile: int) -> void:
		_profile_open = profile
		panel.show_screen("aplicar")
		refresh())
	panel.apply_confirmed.connect(_apply_profile)
	panel.settlement_profile_set.connect(func(profile: int, weight: float) -> void:
		hub.registry.SetSettlementProfile(settlement_id, profile, weight)
		_redistribute()
		refresh())
	panel.activity_removed.connect(func(id: int) -> void:
		_do(func(): hub.registry.DeleteActivity(id), "")
		_redistribute())
	panel.stock_changed.connect(func(good: int, qty: float, note: String) -> void:
		_do(func(): hub.registry.Intervene(settlement_id, good, qty, clock.now, note), "O estoque não tem tudo isso para tirar."))
	panel.settlement_saved.connect(func(n: String, workers: int, reach: float) -> void:
		_do(func(): hub.registry.SetSettlement(settlement_id, n, workers, reach), "A cidade precisa de um nome.")
		_redistribute())
	panel.focus_requested.connect(func() -> void:
		var s := _settlement()
		if not s.is_empty() and focus_map.is_valid():
			focus_map.call(EvronGeo.dir(s.lat, s.lon), 1.0 + 2.5 * 150.0 / EvronGeo.RADIUS_KM))


func set_open(open: bool) -> void:
	if not hub.usable or panel.visible == open:
		return
	if open and navigate.is_valid():
		navigate.call()
	if not open:
		cancel_click()
	panel.visible = open
	refresh()


# --- o relógio ---------------------------------------------------------------------------------------------------

func step_seconds() -> int:
	return Calendar.DAY


## Na meia-noite do dia 1 de cada mês, o mês que terminou é processado (uma vez só: o Registry lembra os meses feitos).
func on_step(t: int) -> void:
	if not hub.usable:
		return
	var d := Calendar.from_seconds(t)
	if d.day != 1 or d.hour != 0 or d.minute != 0 or d.second != 0:
		return
	if demography.run_month(Calendar.add_months(t, -1), t):
		month_processed.emit(t)
		demography.month_processed.emit(t)  # também relê esta tela


## As camadas pintadas dos bens extraídos: {bem: camada}, para achar as áreas ao alcance.
func layers() -> Dictionary:
	var maps := {}
	for good in hub.registry.ExtractedGoods():
		var map = territories.layer(TerritoryEditor.RESOURCE + str(good)) if territories != null else null
		if map != null:
			maps[good] = map
	return maps


# --- tela --------------------------------------------------------------------------------------------------------

func refresh() -> void:
	if hub == null or not hub.usable:
		return
	changed.emit()
	var shown: int = clock.shown()
	if panel.visible:
		hub.registry.SyncCityEconomies(clock.now)  # toda cidade tem economia
	var rows: Array = hub.registry.SettlementsAt(shown)
	if not rows.any(func(s): return int(s.id) == settlement_id) and settlement_id != 0:
		settlement_id = 0
		panel.show_screen("lista")
	if panel.visible:
		var goods: Array = hub.registry.ResourceTypes("").map(func(t): return {"id": int(t.id), "name": t.name, "unit": t.unit,
			"per_person": float(t.per_person), "made": t.category == "manufatura"})
		panel.show_catalog(goods)
		var screen: String = panel.current_screen()
		if screen == "lista":
			for s in rows:
				# shortcut: só pede as atividades de quem tem gente nelas (há mundos com centenas de cidades)
				s.merge(_status(hub.registry.Activities(int(s.id)) if int(s.assigned) > 0 else []))
			panel.show_world_share(hub.registry.WorldWorkShare())
			panel.show_settlements(rows, settlement_id)
		elif screen == "perfis":
			panel.show_profiles(hub.registry.Profiles(), _profile_open)
			_profile_open = panel.profile_id
		elif screen == "aplicar":
			panel.show_apply(hub.registry.ProfilePreview(_profile_open, shown, terrain, layers()))
		elif settlement_id != 0 and screen in ["povoado", "atividade"]:
			var place := _settlement(rows)
			var acts: Array = hub.registry.Activities(settlement_id)
			var by_hand := 0
			for a in acts:
				if int(a.profile_id) == 0:
					by_hand += int(a.workers)
			place["by_hand"] = by_hand
			panel.show_world_share(hub.registry.WorldWorkShare())
			panel.show_place(place, acts, hub.registry.StockAt(settlement_id, shown), Calendar.format(shown, false))
			panel.show_place_profiles(hub.registry.SettlementProfiles(settlement_id), hub.registry.Profiles(), _outside)
			if screen == "atividade":
				panel.show_picker(hub.registry.GoodBlocks(settlement_id, shown, terrain, layers()))
		elif screen == "totais":
			var countries = territories.layer("pais") if territories != null else null
			if countries != null:
				panel.show_totals(hub.registry.StockByCountry(countries, terrain, shown))
		elif screen == "demografia":
			var cities: Array = hub.registry.Cities(shown)
			for c in cities:
				c["last"] = hub.registry.DemographyLast(int(c.place_id), shown)
			panel.show_demography(cities, hub.registry.DemographyParams(), hub.registry.DemographyStale())
	# As rotas do último mês: as da cidade aberta, ou as maiores do mundo na lista.
	var routes: Array = []
	if panel.visible and settlement_id != 0:
		routes = hub.registry.TradeRoutes(shown, int(_settlement(rows).get("place_id", 0)), 0)
	elif panel.visible and panel.current_screen() == "lista":
		routes = hub.registry.TradeRoutes(shown, 0, MAX_ROUTES)
	panel.show_trade(routes, settlement_id)
	layer.show_routes(routes)
	layer.show_items([] if not panel.visible else rows.map(func(s): return {"place_id": int(s.id), "lat": s.lat, "lon": s.lon,
		"radius_km": 0.0, "color": Color.WHITE if int(s.id) == settlement_id else Color(0.95, 0.85, 0.65), "label": "⌂ " + s.name}))


## Relê a tela uma vez só no fim do quadro: um avanço de vários meses processa todos de uma vez.
func refresh_soon() -> void:
	if not _queued:
		_queued = true
		(func() -> void:
			_queued = false
			refresh()).call_deferred()


## Refaz a gente dos perfis do povoado aberto (depois de qualquer mudança nele) e guarda o que ficou de fora, para a tela.
func _redistribute() -> void:
	if settlement_id == 0:
		return
	var outside = hub.registry.DistributeWorkers(settlement_id, clock.shown(), terrain, layers(), demography.biomes())
	_outside = outside if outside != null else {}


## Um perfil mudou: todos os povoados que o usam se refazem.
func _redistribute_all() -> void:
	hub.registry.DistributeAll(clock.shown(), terrain, layers(), demography.biomes())
	_redistribute()


## Abre a economia de uma cidade (o lugar): é o botão Economia da ficha e o clique na cidade no globo.
func open_city(place_id: int) -> bool:
	if not hub.usable:
		return false
	hub.registry.SyncCityEconomies(clock.now)
	for s in hub.registry.Settlements():
		if int(s.place_id) == place_id:
			cancel_click()
			settlement_id = int(s.id)
			set_open(true)
			_redistribute()
			panel.show_screen("povoado")
			refresh()
			return true
	return false


## O clique no globo a até tolerance_km de uma cidade abre a economia dela. true = era uma cidade.
func open_at(n: Vector3, tolerance_km: float) -> bool:
	if not hub.usable or n == Vector3.ZERO:
		return false
	var best := 0
	var near := tolerance_km
	for c in hub.registry.Cities(clock.now):
		var place: Dictionary = hub.registry.Place(int(c.place_id))
		var km := n.angle_to(EvronGeo.dir(place.lat, place.lon)) * EvronGeo.RADIUS_KM
		if km <= near:
			near = km
			best = int(c.place_id)
	return best != 0 and open_city(best)


## Aplica o perfil às cidades marcadas.
func _apply_profile(profile: int, settlements: Array) -> void:
	for s in settlements:
		var current: Array = Array(hub.registry.SettlementProfiles(int(s))).filter(func(p): return int(p.profile_id) == profile)
		hub.registry.SetSettlementProfile(int(s), profile, float(current[0].weight) if not current.is_empty() else 1.0)
	hub.registry.DistributeAll(clock.shown(), terrain, layers(), demography.biomes())
	panel.show_screen("perfis")
	refresh()
	panel.show_message("%s: aplicada a %d %s." % [panel._profile(profile).get("name", "Atividade econômica"), settlements.size(), "cidade" if settlements.size() == 1 else "cidades"])


## Como foi o último mês do povoado, pelas notas das atividades: {status: "ok" | "warn" | "stop" | "", summary}. Um problema vale mais
## que o que foi feito: o autor precisa ver primeiro o que parou.
static func _status(acts: Array) -> Dictionary:
	var made: Array[String] = []
	var warn := ""
	var stop := ""
	for a in acts:
		var note: String = a.last
		if note.begins_with("parou") and stop == "":
			stop = "✕ %s parou: %s" % [a.good, note.trim_prefix("parou: ")]
		elif (note.contains("(limitado") or note.contains("(só ") or note.begins_with("limitado") or note.begins_with("só ")) and warn == "":
			warn = "⚠ %s limitado: %s" % [a.good, note.get_slice("(", 1).trim_suffix(")").trim_prefix("limitado: ") if note.contains("(") else note]
		if note.begins_with("+"):
			made.append(note.get_slice(" (", 0))
	if stop != "":
		return {"status": "stop", "summary": stop}
	if warn != "":
		return {"status": "warn", "summary": warn}
	if not made.is_empty():
		return {"status": "ok", "summary": "✓ " + " · ".join(made)}
	return {"status": "", "summary": "Sem produção." if acts.is_empty() else "Ainda não houve mês processado."}


func cancel_click() -> void:
	if _waiting != "":
		_waiting = ""
		pending_dir = Vector3.ZERO
		panel.show_picked(false)
		panel.waiting = false
		panel.show_message("")


## Um clique no globo em n. true = era dos povoados.
func click(n: Vector3) -> bool:
	if not hub.usable or not panel.visible or _waiting == "" or n == Vector3.ZERO:
		return false
	if _waiting == "create":  # só marca (ou move) o ponto: quem cria é o botão
		pending_dir = n
		panel.show_picked(true)
		panel.show_message("Marcado. Clique em outro ponto para mover, ou em Criar cidade aqui.")
		return true
	var ll := EvronGeo.lat_lon(n)
	cancel_click()
	_do(func(): hub.registry.MoveSettlement(settlement_id, ll.x, ll.y), "")
	refresh()
	return true


## Cria a cidade e a economia dela no ponto marcado.
func _create_at_pin(city_name: String, workers: int) -> void:
	if pending_dir == Vector3.ZERO:
		return
	if city_name.strip_edges() == "":
		panel.show_message("Dê um nome à cidade nova.")
		return
	var ll := EvronGeo.lat_lon(pending_dir)
	var made = hub.registry.CreateSettlement(city_name, ll.x, ll.y, workers)
	if made == null:
		panel.show_message("Não deu para criar a cidade (veja o log).")
		return
	cancel_click()
	settlement_id = int(made)
	panel.new_name.text = ""
	panel.show_screen("povoado")
	refresh()


## Roda uma gravação do Registry. O C# recusa com exceção, que no GDScript vira só um erro no log: o sucesso é o banco ter mudado.
func _do(action: Callable, refusal: String) -> bool:
	var before := _fingerprint()
	action.call()
	var ok := before != _fingerprint()
	panel.show_message("" if ok or refusal == "" else refusal)
	refresh()
	return ok


func _fingerprint() -> String:
	var rows: Array = [hub.registry.Settlements(), hub.registry.Profiles()]
	if settlement_id != 0:
		rows.append_array([hub.registry.Activities(settlement_id), hub.registry.Stock(settlement_id)])
	return var_to_str(rows)


func _free_text() -> String:
	return "Não há pessoas sem ocupação para isso: diminua outra produção ou aumente os trabalhadores da cidade em Detalhes."


func _settlement(rows: Array = []) -> Dictionary:
	for s in rows if not rows.is_empty() else hub.registry.Settlements():
		if int(s.id) == settlement_id:
			return s
	return {}


func _wait(what: String, text: String) -> void:
	if navigate.is_valid():
		navigate.call()
	_waiting = what
	panel.waiting = true
	panel.show_message(text)
