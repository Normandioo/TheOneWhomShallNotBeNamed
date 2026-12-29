extends VBoxContainer
## O cartão "Moeda e impostos" da ficha de um país: a moeda, o imposto sobre as vendas, os cofres e o ajuste do autor. Só mostra e pede.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const LayerPanel = preload("res://scripts/ui/layer_panel.gd")

signal policy_set(mode: String, currency: int, new_name: String, tax: float, share: float, for_world: bool)
signal treasury_adjusted(currency: int, amount: String, direction: float, note: String)

const NEW := -1
const WORLD := -2
const NONE := -3

var choice: OptionButton
var new_name: LineEdit
var tax: SpinBox
var share: SpinBox
var save: Button
var as_world: Button
var amount: LineEdit
var note: LineEdit
var purse: OptionButton
var give: Button
var take: Button
var message: Label


## money: Registry.CountryMoney; currencies: Registry.Currencies.
func _init(money: Dictionary, currencies: Array) -> void:
	add_theme_constant_override("separation", 6)
	choice = OptionButton.new()
	choice.add_item("Padrão do mundo (%s)" % (money.world if money.world != "" else "sem moeda"), 0)
	choice.set_item_metadata(0, WORLD)
	choice.add_item("Sem moeda")
	choice.set_item_metadata(1, NONE)
	for c in currencies:
		choice.add_item(String(c.name))
		choice.set_item_metadata(choice.item_count - 1, int(c.id))
	choice.add_item("Nova moeda…")
	choice.set_item_metadata(choice.item_count - 1, NEW)
	var now: int = {"padrao": WORLD, "sem": NONE}.get(money.mode, int(money.currency_id))
	for i in choice.item_count:
		if choice.get_item_metadata(i) == now:
			choice.select(i)
	_row("Moeda", choice)
	new_name = LineEdit.new()
	new_name.placeholder_text = "nome da moeda"
	_row("Nome", new_name)
	tax = _percent(money.tax, "A parte de cada venda de comida que a elite recolhe")
	_row("Imposto sobre vendas", tax)
	share = _percent(money.share, "Do que é recolhido, quanto vai para o cofre do país; o resto fica no cofre da cidade")
	_row("Vai para o país", share)
	var buttons := HBoxContainer.new()
	add_child(buttons)
	save = _button(buttons, "Salvar", _save.bind(false))
	UiKit.primary(save)
	as_world = _button(buttons, "Usar como padrão do mundo", _save.bind(true))
	as_world.tooltip_text = "Vale para todo país que não escolheu a sua moeda"
	_note("Vale a partir do primeiro mês que começar depois da data mostrada. Os meses de antes não mudam.")
	choice.item_selected.connect(func(_i: int) -> void: _sync())
	_sync()

	add_child(HSeparator.new())
	if money.made > 0.0:
		_note("No último mês, as vendas geraram %s de %s, e %s viraram imposto." % [_money(money.made), money.uses if money.uses != "" else "moeda", _money(money.taxed)])
	elif money.uses != "":
		_note("Nenhuma venda de comida no último mês.")
	for p in money.purses:
		_note("%s · cofre do país: %s%s · cofres das cidades: %s · com os comerciantes: %s" % [p.name, _money(p.treasury), " (dívida)" if p.treasury < 0.0 else "",
			_money(p.cities), _money(p.merchants)])
	if currencies.is_empty():
		return
	var adjust := HBoxContainer.new()
	add_child(adjust)
	amount = LineEdit.new()
	amount.placeholder_text = "quantia"
	amount.custom_minimum_size.x = 90
	adjust.add_child(amount)
	purse = OptionButton.new()
	for c in currencies:
		purse.add_item(String(c.name), int(c.id))
		if int(c.id) == int(money.currency_id):
			purse.select(purse.item_count - 1)
	adjust.add_child(purse)
	give = _button(adjust, "Pôr no cofre", _adjust.bind(1.0))
	take = _button(adjust, "Tirar", _adjust.bind(-1.0))
	note = LineEdit.new()
	note.placeholder_text = "motivo (opcional)"
	add_child(note)
	message = _note("")
	message.visible = false


func show_message(text: String) -> void:
	message.text = text
	message.visible = text != ""


func _sync() -> void:
	var picked: int = choice.get_selected_metadata()
	new_name.get_parent().visible = picked == NEW
	for field in [tax, share]:
		field.editable = picked >= NEW
	as_world.disabled = picked == WORLD


func _save(for_world: bool) -> void:
	var picked: int = choice.get_selected_metadata()
	if picked == NEW and new_name.text.strip_edges() == "":
		show_message("Dê um nome à moeda nova.")
		return
	policy_set.emit("padrao" if picked == WORLD else "sem" if picked == NONE else "moeda", maxi(picked, 0), new_name.text.strip_edges() if picked == NEW else "",
		tax.value, share.value, for_world)


func _adjust(direction: float) -> void:
	treasury_adjusted.emit(purse.get_selected_id(), amount.text, direction, note.text.strip_edges())


func _percent(value: float, tip: String) -> SpinBox:
	var box := SpinBox.new()
	box.max_value = 100.0
	box.step = 0.5
	box.suffix = "%"
	box.value = value
	box.tooltip_text = tip
	return box


func _row(text: String, control: Control) -> void:
	var row := HBoxContainer.new()
	add_child(row)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size.x = 160
	label.modulate = Color(1, 1, 1, 0.7)
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)


func _button(parent: Control, text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.modulate = Color(1, 1, 1, 0.8)
	add_child(l)
	return l


static func _money(v: float) -> String:
	return ("-" if v < -0.5 else "") + LayerPanel._thousands(absi(roundi(v)))
