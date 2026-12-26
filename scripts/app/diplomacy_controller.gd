extends RefCounted
## As relações entre países na tela: o cartão da ficha, o mapa por relação e a legenda dele. Quem guarda é o Registry (RegistryChronicle.cs);
## quem pinta o mapa é o territory_editor, com as cores que este dá. Mudar uma relação oferece uma linha na crônica, que só é gravada se o
## usuário a confirmar lá.

signal view_changed                         # o mapa por relação ligou ou desligou: o Main marca o modo e põe a legenda no lugar
signal note_requested(draft: Dictionary)    # um rascunho para a crônica (chronicle_controller.open_draft)

const NEUTRAL := 0xB9B4A6  # sem registro
const CHOSEN := 0x9C46C0   # o país de quem são as relações

var hub
var territories
var legend
var _last := {}  # a última mudança: {me, other, label, before, t}, para a linha da crônica


func setup(domain_hub, territory_editor, map_legend) -> void:
	hub = domain_hub
	territories = territory_editor
	legend = map_legend
	if not hub.usable:
		return
	var sheet = hub.sheet
	sheet.diplomacy_info = func(other: int) -> Dictionary:
		var history: Array = hub.registry.DiplomacyBetween(hub.current(), other) if other != 0 else []
		return {"types": hub.registry.DiplomacyTypes(), "t": hub.shown_t, "name": hub.registry.Name(other) if other != 0 else "", "history": history,
			"can_note": other != 0 and _last.get("me", 0) == hub.current() and _last.get("other", 0) == other
				and _label_at(history, _last.t) == _last.label}  # desfeita, a mudança já não é assunto para a crônica
	sheet.relation_set.connect(_set_relation)
	sheet.relation_noted.connect(func() -> void:
		if not _last.is_empty():
			note_requested.emit(_draft()))
	hub.sheet_loaded.connect(func(_sheet: Dictionary, _geo: Dictionary) -> void: refresh())
	hub.selection_cleared.connect(refresh)


func _set_relation(other: int, type: String, outgoing: bool, t: int) -> void:
	var me: int = hub.current()
	var before = hub.registry.DiplomacyBetween(me, other)
	hub.record("Mudar relação com " + hub.registry.Name(other), func():
		hub.registry.SetDiplomacy(me if outgoing else other, other if outgoing else me, type, t))
	var after = hub.registry.DiplomacyBetween(me, other)
	if after != before:
		_last = {"me": me, "other": other, "t": t, "label": _label_at(after, t), "before": _label_at(before, t),
			"mutual": hub.registry.DiplomacyTypes().any(func(d): return d.code == type and d.mutual)}
	hub.reload()


func _label_at(rows: Array, t: int) -> String:
	for r in rows:
		if r.from <= t and t < r.to:
			return r.label
	return ""


## A linha oferecida à crônica depois de uma mudança: um texto pronto, para o usuário revisar.
func _draft() -> Dictionary:
	var me: String = hub.registry.Name(_last.me)
	var other: String = hub.registry.Name(_last.other)
	var title := "%s e %s: %s" % [me, other, _last.label.to_lower()]
	if _last.label == "":
		title = "%s e %s voltam a ser neutros" % [me, other]
	elif not _last.mutual:
		title = "%s, %s %s" % [me, _last.label.to_lower(), other]  # "Aren, vassalo de Belmar"
	return {"title": title, "kind": "Diplomacia", "from": _last.t, "to": _last.t, "text": "" if _last.before == "" else "Antes: %s." % _last.before.to_lower(),
		"countries": [{"id": _last.me, "name": me}, {"id": _last.other, "name": other}]}


# --- o mapa por relação --------------------------------------------------------------------------------------------

func set_on(on: bool) -> void:
	if hub == null or not hub.usable or on == territories.relations_view:
		return
	territories.set_relations_view(on, {0: NEUTRAL} if on else {})
	legend.visible = on
	refresh()
	view_changed.emit()


## O país de quem se veem as relações: o selecionado, ou o país da subdivisão selecionada; 0 = nenhum.
func _country() -> int:
	var id: int = hub.current()
	match String(hub.registry.Kind(id)) if id != 0 else "":
		"pais":
			return id
		"provincia", "municipio":
			return hub.registry.CountryOf(id)
	return 0


## Relê as relações do país selecionado na data mostrada (outra seleção, outra data, uma mudança). Com o relógio andando é chamado a cada
## quadro: só repinta se algo mudou.
func refresh() -> void:
	if hub == null or not hub.usable or not territories.relations_view:
		return
	var id := _country()
	var colors := {0: NEUTRAL}
	var entries: Array = []
	if id != 0:
		colors[id] = CHOSEN
		entries.append({"label": hub.registry.Name(id), "rgb": CHOSEN, "count": 0})
		var groups := {}  # o nome da relação -> a linha da legenda
		for r in hub.registry.Diplomacy(id, hub.shown_t):
			colors[int(r.other_id)] = int(r.rgb)
			if not groups.has(r.label):
				groups[r.label] = {"label": r.label, "rgb": int(r.rgb), "count": 0}
			groups[r.label].count += 1
		entries.append_array(groups.values())
	entries.append({"label": "Neutro (sem registro)", "rgb": NEUTRAL, "count": 0})
	if colors != territories.relation_colors:
		territories.set_relations_view(true, colors)
	legend.show_relations(hub.registry.Name(id) if id != 0 else "", entries)
