extends HBoxContainer
## Uma data do calendário universal: dia, mês e ano. Só escolhe; quem usa lê `value()` (Calendar.INVALID se o dia não existe no mês) e a
## dá por `set_value`. A hora de uma data que não foi mexida é conservada, para "agora" continuar sendo agora.

const Calendar = preload("res://scripts/world/calendar.gd")

var day: SpinBox
var month: OptionButton
var year: SpinBox
var _given := 0  # o instante recebido: vale inteiro (com a hora) enquanto dia, mês e ano forem os dele


func _init(t := 0) -> void:
	add_theme_constant_override("separation", 4)
	day = _spin("Dia", 1, 31, 62)
	add_child(day)
	month = OptionButton.new()
	month.accessibility_name = "Mês"
	month.tooltip_text = "Mês"
	month.fit_to_longest_item = false
	month.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for m in Calendar.MONTH_NAMES:
		month.add_item(m)
	add_child(month)
	year = _spin("Ano", -1000000, 1000000, 96)
	add_child(year)
	set_value(t)


func set_value(t: int) -> void:
	_given = t
	var d := Calendar.from_seconds(t)
	day.value = d.day
	month.select(d.month - 1)
	year.value = d.year


func value() -> int:
	for s: SpinBox in [day, year]:
		if s.get_line_edit().has_focus():  # só o que está sendo digitado: o texto do SpinBox acompanha `value` um quadro depois
			s.apply()
	var d := Calendar.from_seconds(_given)
	if int(day.value) == d.day and month.selected == d.month - 1 and int(year.value) == d.year:
		return _given
	return Calendar.to_seconds(int(year.value), month.selected + 1, int(day.value))


## Por que a data não vale; "" se vale.
func problem() -> String:
	return "" if value() != Calendar.INVALID else "%s não tem %d dias." % [Calendar.MONTH_NAMES[month.selected].capitalize(), int(day.value)]


func _spin(label: String, lo: int, hi: int, width: int) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.accessibility_name = label
	s.tooltip_text = label
	s.custom_minimum_size.x = width
	s.select_all_on_focus = true  # digitar substitui o número
	return s
