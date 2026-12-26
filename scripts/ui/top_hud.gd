extends PanelContainer
## O canto do alto à esquerda: o botão Menu, que abre e fecha a fileira com um botão para cada janela, a busca, o menu Mundo e a ajuda.
## O jogo abre com ela fechada: na tela ficam só o tempo e as ferramentas. O que é de um país está na ficha dele, aberta pelo clique no
## território. Só mostra e pede: avisa por sinais; quem abre as janelas é o hud_controller.

const UiKit = preload("res://scripts/ui/ui_kit.gd")
const UiIcons = preload("res://scripts/ui/ui_icons.gd")

signal window_pressed(key: String)

## [chave da janela, nome, ícone, dica]
const WINDOWS := [
	["maps", "Mapas", "overlays", "O que o globo mostra: países, culturas, relevo, clima… e a legenda das cores"],
	["countries", "Países", "politics", "A tabela dos países: capital, área, população e divisões"],
	["cities", "Cidades", "population", "A tabela das cidades: país, cultura, população e trabalhadores, com filtros"],
	["chronicle", "Crônica", "chronicle", "O que aconteceu no mundo: guerras, tratados, coroações… por data"],
	["resources", "Recursos", "resources", "Catálogo de recursos e ocorrências no mapa"],
	["settlements", "Economia", "economy", "Cidades: trabalhadores, atividades econômicas, produção e estoques"],
	["search", "Lista geral", "file", "Todos os cadastros do mundo, por tipo · O"],
]

var minimized := true      # a fileira está fechada
var window_buttons := {}   # chave -> Button
var menu: HBoxContainer    # o Main encaixa no fim dele a busca, o menu Mundo e a ajuda
var toggle_button: Button
var _compact := false


func _init() -> void:
	add_theme_stylebox_override("panel", UiKit.bar_style(5, 5))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	add_child(row)
	toggle_button = Button.new()
	toggle_button.text = "Menu"
	toggle_button.icon = UiIcons.get_icon("menu", 18)
	toggle_button.toggle_mode = true
	toggle_button.custom_minimum_size.y = 36
	toggle_button.tooltip_text = "Abrir ou fechar o menu das janelas"
	toggle_button.toggled.connect(func(open: bool) -> void: set_minimized(not open))
	row.add_child(toggle_button)
	menu = HBoxContainer.new()
	menu.add_theme_constant_override("separation", 4)
	menu.visible = false
	row.add_child(menu)
	menu.add_child(VSeparator.new())
	for spec in WINDOWS:
		var b := Button.new()
		b.text = spec[1]
		b.icon = UiIcons.get_icon(spec[2], 18)
		UiKit.tint_icon(b, spec[2])
		b.toggle_mode = true
		b.custom_minimum_size.y = 36
		b.tooltip_text = "%s: %s" % [spec[1], spec[3]]
		var key: String = spec[0]
		b.pressed.connect(func() -> void: window_pressed.emit(key))
		menu.add_child(b)
		window_buttons[key] = b
	menu.add_child(VSeparator.new())


## Fecha a fileira (ou a abre). As janelas abertas continuam.
func set_minimized(on: bool) -> void:
	minimized = on
	menu.visible = not on
	toggle_button.set_pressed_no_signal(not on)
	reset_size.call_deferred()


func set_compact(compact: bool) -> void:
	if compact != _compact:
		_compact = compact
		UiKit.compact_buttons(menu, compact)


## Marca as janelas abertas, sem repetir o evento.
func set_active(keys: Array) -> void:
	for k in window_buttons:
		window_buttons[k].set_pressed_no_signal(k in keys)
