extends VBoxContainer
## O conteúdo do cartão "Diplomacia" na ficha de um país: com quem ele tem uma relação na data mostrada e, aberta uma delas (ou outro país
## escolhido na busca), o formulário que a muda a partir de uma data e o histórico entre os dois. Só mostra e pede.

const DateField = preload("res://scripts/ui/date_field.gd")
const EntityPicker = preload("res://scripts/ui/entity_picker.gd")
const DiplomacyLegend = preload("res://scripts/ui/diplomacy_legend.gd")
const Calendar = preload("res://scripts/world/calendar.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const ALWAYS := -9223372036854775807 - 1
const FOREVER := 9223372036854775807

signal pair_opened(other: int)  # 0 = fechar
signal relation_set(other: int, type: String, outgoing: bool, t: int)  # type "" = neutro; outgoing: este país é a origem (é vassalo de...)
signal history_removed(relation_id: int)
signal note_requested
signal entity_opened(id: int)

var picker: EntityPicker
var situation: OptionButton  # metadados: {type, outgoing}
var date: DateField
var apply: Button
var note_button: Button      # "Anotar na crônica…", depois de uma mudança
var message: Label


## me: o país da ficha; rows: as relações dele (Registry.Diplomacy); other: o par aberto (0 = nenhum); info: {types, t, name, history, can_note}
## desse par (can_note: a última mudança feita foi dele, e dá para anotá-la na crônica).
func _init(me: int, rows: Array, info: Dictionary, other: int, lookup: Callable) -> void:
	add_theme_constant_override("separation", 6)
	if rows.is_empty():
		_text(self, "Neutro com todos os países.", 0.8)
	var open_row := false
	for r in rows:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		add_child(row)
		row.add_child(DiplomacyLegend.swatch(int(r.rgb)))
		_text(row, r.label)
		var open := Button.new()
		open.text = r.other_name
		open.flat = true
		open.clip_text = true
		open.alignment = HORIZONTAL_ALIGNMENT_LEFT
		open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		open.tooltip_text = "Mudar ou encerrar esta relação, e ver o histórico"
		var id := int(r.other_id)
		open.pressed.connect(func() -> void: pair_opened.emit(0 if id == other else id))
		row.add_child(open)
		var since := _text(row, "sempre" if r.from == ALWAYS else "desde o ano %d" % Calendar.from_seconds(int(r.from)).year, 0.7)
		since.tooltip_text = _period(r)
		since.mouse_filter = Control.MOUSE_FILTER_STOP
		if id == other:
			open_row = true
			_editor(rows, info, other)
	picker = EntityPicker.new("＋ relação com outro país…", "pais", lookup, [me])
	picker.picked.connect(func(id: int) -> void: pair_opened.emit(id))
	add_child(picker)
	if other != 0 and not open_row:
		_editor(rows, info, other)


func _editor(rows: Array, info: Dictionary, other: int) -> void:
	add_child(HSeparator.new())
	var head := HBoxContainer.new()
	add_child(head)
	var title := _text(head, "Com %s" % info.name)
	title.clip_text = true
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(head, "Abrir ficha", func() -> void: entity_opened.emit(other))
	_button(head, "✕", func() -> void: pair_opened.emit(0)).tooltip_text = "Fechar"

	situation = OptionButton.new()
	situation.accessibility_name = "Relação"
	situation.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_option("Neutro", "", true)
	for t in info.types:
		_option(t.label, t.code, true)
		if not t.mutual:
			_option(t.in_label, t.code, false)
	for r in rows:
		if int(r.other_id) == other:
			for i in situation.item_count:
				var m: Dictionary = situation.get_item_metadata(i)
				if m.type == r.type and (m.outgoing == r.outgoing or info.types.any(func(t): return t.code == r.type and t.mutual)):
					situation.select(i)
					break
	_row("Relação", situation)
	date = DateField.new(int(info.t))
	date.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_row("A partir de", date)
	var actions := HBoxContainer.new()
	add_child(actions)
	apply = _button(actions, "Mudar relação", func() -> void:
		if date.problem() != "":
			_say(date.problem())
			return
		var m: Dictionary = situation.get_selected_metadata()
		relation_set.emit(other, m.type, m.outgoing, date.value()))
	note_button = _button(actions, "Anotar na crônica…", func() -> void: note_requested.emit())
	note_button.tooltip_text = "Escrever esta mudança na crônica (abre um texto pronto para você revisar)"
	note_button.visible = info.can_note
	message = _text(self, "", 1.0)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.add_theme_color_override("font_color", UiKit.WARN_INK)
	message.hide()

	if info.history.is_empty():
		_text(self, "Sempre foram neutros.", 0.7)
	for h in info.history:
		var row := HBoxContainer.new()
		add_child(row)
		row.add_child(DiplomacyLegend.swatch(int(h.rgb)))
		var line := _text(row, "%s · %s" % [h.label, _period(h)], 0.85)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_button(row, "✕", func() -> void: history_removed.emit(int(h.id))).tooltip_text = "Tirar este período do histórico (escrito por engano)"
	add_child(HSeparator.new())


func _say(text: String) -> void:
	message.text = text
	message.show()


func _option(label: String, type: String, outgoing: bool) -> void:
	situation.add_item(label)
	situation.set_item_metadata(situation.item_count - 1, {"type": type, "outgoing": outgoing})


static func _period(r: Dictionary) -> String:
	if r.from == ALWAYS:
		return "desde sempre" if r.to == FOREVER else "até " + Calendar.format(int(r.to), false)
	var from := Calendar.format(int(r.from), false)
	return "desde " + from if r.to == FOREVER else "de %s a %s" % [from, Calendar.format(int(r.to), false)]


func _row(label: String, control: Control) -> void:
	var row := HBoxContainer.new()
	add_child(row)
	_text(row, label, 0.8).custom_minimum_size.x = 76
	row.add_child(control)


func _text(box: Container, text: String, alpha := 1.0) -> Label:
	var l := Label.new()
	l.text = text
	l.modulate.a = alpha
	box.add_child(l)
	return l


func _button(box: Container, text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	box.add_child(b)
	return b
