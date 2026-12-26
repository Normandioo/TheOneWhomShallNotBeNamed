extends RefCounted
## A demografia no tempo (E4). É um módulo do relógio: na virada de cada mês do calendário, depois da produção (registra-se depois dela),
## calcula o mês que terminou (Registry.RunDemography). Recalcular apaga do mês escolhido em diante o que o modelo gerou e refaz até o
## presente, com a mesma semente. Quem calcula e grava é o Registry; a tela é a DemographyPanel.

const Calendar = preload("res://scripts/world/calendar.gd")
const NAME := "demografia"
const VERSION := 1  # Registry.DemographyModel = demografia-1: mudar os dois juntos

signal month_processed(end: int)

var hub
var territories
var clock


func setup(domain_hub, territory_editor, world_clock) -> void:
	hub = domain_hub
	territories = territory_editor
	clock = world_clock
	clock.register(self)


func step_seconds() -> int:
	return Calendar.DAY


## Na meia-noite do dia 1 de cada mês, o mês que terminou (uma vez só: o Registry lembra os meses feitos).
func on_step(t: int) -> void:
	if not hub.usable:
		return
	var d := Calendar.from_seconds(t)
	if d.day != 1 or d.hour != 0 or d.minute != 0 or d.second != 0:
		return
	if _run(Calendar.add_months(t, -1), t):
		month_processed.emit(t)


func _run(start: int, end: int) -> bool:
	var biomes = territories.layer("bioma") if territories != null else null
	var done = hub.registry.RunDemography(start, end, clock.derived_seed(NAME), biomes)
	return done != null and done.ran


## Refaz do mês que começa em `from` (dia 1, 00:00) até o último mês completo antes do presente. Devolve quantos meses calculou.
func recompute(from: int) -> int:
	if not hub.usable:
		return 0
	hub.registry.ResetDemography(from)
	var n := 0
	var start := from
	while true:
		var end := Calendar.add_months(start, 1)
		if end > clock.now:
			break
		if _run(start, end):
			n += 1
		start = end
	if n > 0:
		month_processed.emit(start)
	return n
