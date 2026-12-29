extends RefCounted
## O mês do mundo, produção e população juntas (Registry.RunWorldMonth): o ProductionController, que é o módulo do relógio, o chama na virada
## de cada mês. Recalcular apaga do mês escolhido em diante o que o cálculo gerou e refaz até o presente, com a mesma semente. Quem calcula e
## grava é o Registry; a tela é a da Economia (settlement_panel.gd).

const Calendar = preload("res://scripts/world/calendar.gd")
const NAME := "demografia"
const VERSION := 2  # Registry.DemographyModel = demografia-2: mudar os dois juntos

signal month_processed(end: int)

var hub
var terrain
var territories
var clock
var layers := Callable()  # as camadas pintadas dos bens: {bem: camada}


func setup(domain_hub, world_terrain, territory_editor, world_clock, good_layers: Callable) -> void:
	hub = domain_hub
	terrain = world_terrain
	territories = territory_editor
	clock = world_clock
	layers = good_layers


## A camada dos biomas, que diz o que a terra dá (null = sem mapa de biomas).
func biomes():
	return territories.layer("bioma") if territories != null else null


## Uma vez só: o Registry lembra os meses feitos. true = calculou agora.
func run_month(start: int, end: int) -> bool:
	var done = hub.registry.RunWorldMonth(start, end, clock.derived_seed(NAME), terrain, layers.call(), biomes(),
		territories.layer("pais") if territories != null else null)
	return done != null and done.ran


## Refaz do mês que começa em `from` (dia 1, 00:00) até o último mês completo antes do presente. Os meses de antes deste sistema ficam como
## estão. Devolve quantos meses calculou.
func recompute(from: int) -> int:
	if not hub.usable:
		return 0
	var start := maxi(from, hub.registry.WorldFirstMonth())
	if start >= clock.now:
		return 0
	hub.registry.ResetWorld(start)
	var n := 0
	while true:
		var end := Calendar.add_months(start, 1)
		if end > clock.now:
			break
		if run_month(start, end):
			n += 1
		start = end
	if n > 0:
		month_processed.emit(start)
	return n
