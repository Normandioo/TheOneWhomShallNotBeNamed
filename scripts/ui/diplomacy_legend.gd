extends PanelContainer
## A legenda do mapa por relação, acima dos modos de mapa: de quem são as relações, a cor de cada uma que está no mapa e com quantos
## países. Só mostra; quem dá os números é o diplomacy_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")

const WIDTH := 240

var title: Label
var rows: VBoxContainer
var note: Label
var _key := 0


func _init() -> void:
	visible = false
	custom_minimum_size = Vector2(WIDTH, 0)
	add_theme_stylebox_override("panel", UiKit.panel_style())
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	title = Label.new()
	UiKit.style_heading(title)
	title.add_theme_font_size_override("font_size", 13)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	rows = VBoxContainer.new()
	rows.add_theme_constant_override("separation", 2)
	box.add_child(rows)
	note = Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size.x = WIDTH - 24
	note.add_theme_font_size_override("font_size", 12)
	note.modulate.a = 0.7
	box.add_child(note)


## country: o nome do país escolhido ("" = nenhum); entries: [{label, rgb, count}] (count 0 = não se escreve quantos).
func show_relations(country: String, entries: Array) -> void:
	var key := [country, entries].hash()
	if key == _key:
		return
	_key = key
	title.text = "RELAÇÕES" if country == "" else "RELAÇÕES DE " + country.to_upper()
	note.text = "Clique num país para ver as relações dele." if country == "" else "Clique noutro país para ver as dele. As relações se mudam na ficha, em Relações."
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	for e in entries:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		rows.add_child(row)
		row.add_child(swatch(int(e.rgb)))
		var label := Label.new()
		label.text = String(e.label) if e.count == 0 else "%s · %d" % [e.label, e.count]
		label.clip_text = true
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)


## O quadradinho com a cor de uma relação (também no cartão da ficha), no tom que o mapa político lhe dá.
static func swatch(rgb: int) -> ColorRect:
	var s := ColorRect.new()
	s.color = _map_tone(Color.hex((rgb << 8) | 0xFF))
	s.custom_minimum_size = Vector2(14, 14)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return s


## A mesma conta de map_tone em shaders/globe.gdshader: sem ela a legenda não teria as cores que se veem no globo.
static func _map_tone(c: Color) -> Color:
	var l := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	var gain := lerpf(l, 0.55, 0.30) / maxf(l, 0.05)
	var tone := func(v: float) -> float: return clampf(lerpf(l, v, 1.35) * gain, 0.0, 1.0)
	return Color(tone.call(c.r), tone.call(c.g), tone.call(c.b))
