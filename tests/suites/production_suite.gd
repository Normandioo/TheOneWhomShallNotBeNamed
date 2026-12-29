extends "res://tests/test_suite.gd"
## Produção. Sem cena: a conversão de um mundo com receitas, as contas de um mês (pessoas × o que cada uma produz), o mês que não se
## repete, as jazidas que cansam e são divididas entre povoados, renovável e não renovável, o alcance, o histórico, as cidades e os perfis.
## Com a cena: os perfis pela tela, o calendário processando o mês e o bem fabricado no painel Recursos.
## As linhas "ERROR" das recusas são esperadas.

const Calendar = preload("res://scripts/world/calendar.gd")
const EvronGeo = preload("res://scripts/data/evron_geo.gd")
const Terrain = preload("res://scripts/world/Terrain.cs")
const Territory = preload("res://scripts/world/Territory.cs")

var r
var terrain: Terrain


func run() -> void:
	var height := Image.create(512, 256, false, Image.FORMAT_RF)
	height.fill(Color(100.0, 0, 0))
	terrain = Terrain.new()
	terrain.Setup(height)
	if not _test_migration():
		return
	var path := _fresh("production_suite.db")
	r.Open(path)

	var sal := _good("Sal", "kg", "mineral", 10.0)
	var carvao := _good("Carvão", "kg", "manufatura", 0.5)
	var point: int = r.AddPoint(sal, 0.0, 10.0).Id
	r.SetOccurrenceWorkers(point, 1e9)  # sobra lugar: cada um rende o cheio
	var vila: int = r.CreateSettlement("Vila do Sal", 0.0, 10.1, 40)  # ~11 km do sal
	r.AddActivity(vila, sal, 15)
	r.AddActivity(vila, sal, 5)  # o mesmo bem soma na mesma atividade
	r.AddActivity(vila, carvao, 20)
	if r.AddActivity(vila, sal, 1) != null or r.AddActivity(vila, 999, 0) != null or r.Activities(vila).size() != 2 or int(r.Activities(vila)[0].workers) != 20:
		return fail("um trabalhador não fica em dois bens, e o mesmo bem não vira duas atividades: %s" % [r.Activities(vila)])
	var start: int = Calendar.to_seconds(1, 1, 1)
	r.Intervene(vila, carvao, 100.0, start, "doação")
	r.Intervene(vila, carvao, -500.0, start, "")
	if _stock(vila, carvao) != 100.0:
		return fail("tirar mais do que há é recusado")
	ok("atividades à mão e intervenções conferidas; trabalhador não é posto duas vezes")

	var feb: int = Calendar.to_seconds(1, 2, 1)
	if not r.RunMonth(start, feb, terrain, {}).ran:
		return fail("janeiro deveria rodar")
	if not _near(_stock(vila, sal), 200.0) or not _near(_stock(vila, carvao), 110.0):
		return fail("janeiro: 20 pessoas × 10 de sal e 20 × 0,5 de carvão: %s" % [r.Stock(vila)])
	var notes: Array = r.Activities(vila).map(func(a): return a.last)
	if not notes[0].begins_with("+200 kg de Sal") or not notes[1].begins_with("+10 kg de Carvão"):
		return fail("as notas do mês: %s" % [notes])
	var before: String = var_to_str(r.Stock(vila))
	if r.RunMonth(start, feb, terrain, {}).ran or var_to_str(r.Stock(vila)) != before:
		return fail("o mesmo mês não pode rodar duas vezes")
	ok("janeiro: pessoas × produção do bem, e mês que não se repete")
	var makers: Array = r.GoodMakers(carvao, feb)
	if makers.size() != 1 or int(makers[0].settlement_id) != vila or int(makers[0].workers) != 20 or not _near(makers[0].qty, 110.0):
		return fail("quem faz o carvão: %s" % [makers])
	ok("bem fabricado: os povoados que o fazem e o saldo na data")

	var mar: int = Calendar.to_seconds(1, 3, 1)
	r.RunMonth(feb, mar, terrain, {})
	var reserve: Dictionary = r.OccurrenceReserve(point)
	if not _near(_stock(vila, sal), 400.0) or not _near(reserve.wear, 1.0) or not _near(reserve.extracted, 400.0):
		return fail("o que saiu fica contado na jazida: %s" % [reserve])
	ok("não renovável: a jazida guarda o que saiu dela")

	# Dois povoados numa jazida pequena: juntos tiram menos por pessoa, e cada um leva pela gente que pôs.
	var vizinha: int = r.CreateSettlement("Vila Vizinha", 0.0, 9.9, 30)
	r.AddActivity(vizinha, sal, 30)
	r.SetOccurrenceWorkers(point, 10.0)
	var apr: int = Calendar.to_seconds(1, 4, 1)
	r.RunMonth(mar, apr, terrain, {})
	var got_vila := _stock(vila, sal) - 400.0
	var got_vizinha := _stock(vizinha, sal)
	if got_vila + got_vizinha > 100.0 or got_vizinha <= 0.0 or not _near(got_vila / got_vizinha, 20.0 / 30.0):
		return fail("divisão proporcional: vila %.2f, vizinha %.2f" % [got_vila, got_vizinha])
	if not r.Activities(vizinha)[0].last.contains("gente demais para as jazidas de Sal"):
		return fail("a nota diz que há gente demais: %s" % r.Activities(vizinha)[0].last)
	var may: int = Calendar.to_seconds(1, 5, 1)
	r.RunMonth(apr, may, terrain, {})
	var later := _stock(vizinha, sal) - got_vizinha
	if later <= 0.0 or later >= got_vizinha:
		return fail("a jazida rende menos a cada mês, sem parar: %f depois de %f" % [later, got_vizinha])
	ok("jazida cheia: rende menos por pessoa, dividida pela gente de cada cidade, e cansa sem acabar")

	# Menos gente que a posta à mão: a primeira atividade fica com ela.
	r.SetSettlement(vila, "Vila do Sal", 25, 50.0)
	var jun: int = Calendar.to_seconds(1, 6, 1)
	r.RunMonth(may, jun, terrain, {})
	if not r.Activities(vila)[1].last.contains("só 5 de 20 pessoas"):
		return fail("falta gente para a de baixo: %s" % [r.Activities(vila)])
	r.SetSettlement(vila, "Vila do Sal", 40, 50.0)
	ok("com menos gente, a atividade de baixo fica com o que sobra")

	# Renovável (vegetação e animal): precisa estar ao alcance, não precisa de quantidade e nunca acaba.
	var lenha := _good("Lenha", "kg", "vegetal", 2.0)
	if not r.ResourceTypes("Lenha")[0].renewable or r.ResourceTypes("Sal")[0].renewable:
		return fail("pela categoria: vegetação se renova, mineral não")
	var mata: int = r.AddPoint(lenha, 20.0, -40.2).Id
	var aldeia: int = r.CreateSettlement("Aldeia", 20.0, -40.0, 30)
	var longe: int = r.CreateSettlement("Longe", -50.0, 120.0, 10)
	var sem: int = r.CreateSettlement("Sem número", 40.0, -100.0, 10)
	r.AddPoint(sal, 40.0, -100.1)
	r.AddActivity(aldeia, lenha, 30)
	r.AddActivity(longe, lenha, 10)
	r.AddActivity(sem, sal, 10)
	var area: int = r.AddArea(lenha).Id
	var layer := Territory.new()
	layer.Setup(terrain)
	layer.Begin()
	layer.Dab(EvronGeo.dir(30.0, 60.0), 300.0, area, false, -1)
	layer.End()
	var borda: int = r.CreateSettlement("Borda da mata", 30.0, 64.0, 10)
	r.AddActivity(borda, lenha, 10)
	if not Array(r.ExtractedGoods()).has(lenha):
		return fail("os bens com área pintada pedem a camada deles")
	r.SetSettlement(borda, "Borda da mata", 10, 10.0)
	var jul: int = Calendar.to_seconds(1, 7, 1)
	r.RunMonth(jun, jul, terrain, {lenha: layer})
	if not _near(_stock(aldeia, lenha), 60.0) or r.OccurrenceReserve(mata).extracted != 0.0:
		return fail("renovável sem quantidade produz e não gasta: %s" % [r.Activities(aldeia)])
	if not r.Activities(longe)[0].last.begins_with("parou: nenhuma ocorrência de Lenha a até 50 km"):
		return fail("sem ocorrência perto: %s" % [r.Activities(longe)])
	if not r.Activities(sem)[0].last.contains("quantas pessoas cabem"):
		return fail("não renovável sem quantidade: %s" % [r.Activities(sem)])
	if not r.Activities(borda)[0].last.begins_with("parou: nenhuma ocorrência"):
		return fail("área fora do alcance de 10 km: %s" % [r.Activities(borda)])
	r.SetSettlement(borda, "Borda da mata", 10, 300.0)
	var aug: int = Calendar.to_seconds(1, 8, 1)
	r.RunMonth(jul, aug, terrain, {lenha: layer})
	if not r.Activities(borda)[0].last.begins_with("+20 kg de Lenha"):
		return fail("área pintada ao alcance: %s" % [r.Activities(borda)])
	var edit = r.SetGoodProduction(lenha, 3.0, false)  # o autor decide que esta madeira acaba
	if r.ResourceTypes("Lenha")[0].renewable or not String(r.GoodBlocks(aldeia, aug, terrain, {})[lenha]).contains("quantas pessoas cabem"):
		return fail("marcado como não renovável, passa a pedir quanta gente cabe")
	edit.Undo()
	if not r.ResourceTypes("Lenha")[0].renewable or r.ResourceTypes("Lenha")[0].per_person != 2.0 or r.SetGoodProduction(lenha, 0.0, true) != null:
		return fail("desfazer a produção do bem; zero é recusado")
	ok("renovável e não renovável: alcance, quantidade, área fora e dentro, e a escolha do autor")

	# Histórico: o estoque é a soma das movimentações e nunca fica negativo; o que tem história não some.
	for s in r.Settlements():
		for item in r.Stock(int(s.id)):
			if item.qty < -1e-9:
				return fail("estoque negativo: %s %s" % [s.name, item])
	r.DeleteSettlement(vila)
	r.DeleteResourceType(carvao)
	if r.Settlements().size() != 6 or r.ResourceTypes("Carvão").size() != 1:
		return fail("o que tem história ou está em uso não pode ser excluído")
	var nada: int = r.CreateSettlement("Engano", 0.0, 0.0, 0)
	r.DeleteSettlement(nada)
	var final_state := _state()
	r.Close()
	r.Open(path)
	if _state() != final_state or not r.MonthDone(feb):
		return fail("reabrir conserva estoques, atividades e os meses feitos")
	r.Close()
	ok("histórico conservado; exclusões só sem uso; reabrir guarda tudo")
	if not _test_cities():
		return
	if not _test_veins():
		return
	if not _test_profiles():
		return
	if main != null:
		await _run_scene()


## Um mundo com receitas (versão 29): o perfil passa a listar os bens delas, a atividade aponta para o bem, as duas atividades do mesmo
## bem viram uma, o bem ganha a produção da primeira receita dele e o resultado do mês continua preso à atividade.
func _test_migration() -> bool:
	var path := _fresh("production_norecipes.db")
	r.OpenAtVersion(path, 29)
	r.Close()
	var raw = load("res://scripts/data/WorldDb.cs").new()
	raw.Open(path)
	for sql in [
			"insert into resource_type(id, name, rgb, category) values (1, 'Ferro', 1, 'mineral'), (2, 'Espada', 2, 'manufatura')",
			"insert into settlement(id, name, lat, lon, workers) values (7, 'Vila', 0, 0, 100)",
			"insert into recipe(id, name, kind, output_id, output_qty, labor_days) values (1, 'Extrair', 'extracao', 1, 10, 30), (2, 'Forjar', 'fabricacao', 2, 1, 60), (3, 'Catar', 'extracao', 1, 1, 30)",
			"insert into recipe_input(recipe_id, good_id, qty) values (2, 1, 2)",
			"insert into profile(id, name) values (1, 'Mineração')",
			"insert into profile_recipe(profile_id, recipe_id, weight) values (1, 1, 2), (1, 3, 1)",
			"insert into settlement_profile(settlement_id, profile_id, weight) values (7, 1, 1)",
			"insert into activity(id, settlement_id, recipe_id, workers, position) values (4, 7, 1, 10, 1), (5, 7, 3, 5, 2), (6, 7, 2, 8, 3)",
			"insert into production_run(id, month_start, month_end, engine) values (1, 0, 100, 'producao-2')",
			"insert into production_result(run_id, activity_id, settlement_id, cycles, produced, note) values (1, 4, 7, 1, 10, '+10 de Ferro')"]:
		raw.Execute(sql)
	raw.Close()
	r.Open(path)
	var acts: Array = r.Activities(7)
	var profiles: Array = r.Profiles()
	var types: Array = r.ResourceTypes("")
	if acts.size() != 2 or int(acts[0].id) != 4 or int(acts[0].workers) != 15 or acts[0].good != "Ferro" or acts[0].last != "+10 de Ferro" or acts[1].good != "Espada":
		return _no("as atividades viram bens, juntando as do mesmo: %s" % [acts])
	if profiles[0].goods.size() != 1 or profiles[0].goods[0].name != "Ferro" or profiles[0].goods[0].weight != 3.0 or profiles[0].users != 1:
		return _no("o perfil passa a listar os bens, somando os pesos: %s" % [profiles])
	var rate := {}
	for t in types:
		rate[t.name] = t.per_person
	if not _near(rate["Ferro"], 10.0) or not _near(rate["Espada"], 0.5):
		return _no("a produção por pessoa vem da primeira receita: %s" % [rate])
	if not FileAccess.file_exists(path + ".antes-v29"):
		return _no("antes de migrar fica uma cópia com as receitas")
	r.Close()
	ok("migração: receitas viram bens nos perfis e nas atividades, com a produção por pessoa")
	return true


## Com a cena: os perfis pela tela, o calendário processa o mês uma vez só, e o bem fabricado no painel Recursos.
func _run_scene() -> void:
	await frames(5)
	var prod = main.production
	var panel = prod.panel
	var reg = main.domains.registry
	var sal: int = reg.CreateResourceType("Sal").Id
	reg.SetResourceType(sal, "Sal", "", "mineral", "kg", 0xffffff)
	reg.SetGoodProduction(sal, 10.0, false)
	var point: int = reg.AddPoint(sal, 0.0, 10.0).Id
	reg.SetOccurrenceWorkers(point, 1e9)
	main.tool_panel.settlements_toggle.button_pressed = true
	await frames(2)
	if not panel.visible or not panel.list_box.visible or main.resources.panel.visible:
		return fail("o botão abre a lista dos povoados")

	# Um perfil pela tela, com um bem fabricado criado dentro dele.
	panel.profiles_button.pressed.emit()
	panel.profile_created.emit("Salinas")
	var salinas: int = int(reg.Profiles()[0].id)
	panel.profile_good_set.emit(salinas, sal, 2.0)
	if panel.current_screen() != "perfis" or panel.profile_id != salinas or panel.profile_goods.get_child_count() != 1:
		return fail("o perfil novo abre com o bem posto")
	panel.good_create_requested.emit("Espada")
	var espada: Array = Array(reg.ResourceTypes("Espada"))
	if espada.size() != 1 or espada[0].category != "manufatura" or reg.Profiles()[0].goods.size() != 2:
		return fail("criar o bem no perfil o põe nele: %s" % panel.message.text)
	var sword := int(espada[0].id)
	panel.profile_good_set.emit(salinas, sword, 0.0)
	panel.back_requested.emit()

	# Povoado num lugar novo: o próximo clique põe a cidade e a economia dela.
	panel.new_button.pressed.emit()
	if panel.current_screen() != "novo" or panel.title.text != "Nova cidade":
		return fail("＋ Nova cidade abre a tela da cidade nova")
	panel.new_name.text = "Vila do Sal"
	panel.new_workers.value = 40
	panel.place_button.pressed.emit()
	main.select(EvronGeo.dir(5.0, 15.0))
	await frames(2)
	if reg.Settlements().size() != 0 or not panel.confirm_button.visible or main.globe.pin.label_count != 1:
		return fail("o primeiro clique só marca o ponto")
	main.select(EvronGeo.dir(0.0, 10.1))  # outro clique move o marcador
	await frames(2)
	await save("cidade_marcador")
	panel.confirm_button.pressed.emit()
	await frames(2)
	if main.globe.pin.label_count != 0 or not _near(float(reg.Settlements()[0].lon), 10.1):
		return fail("confirmar cria no ponto movido e tira o marcador: %s" % [reg.Settlements()])
	if reg.Settlements().size() != 1 or not panel.place_box.visible or main.globe.settlements.label_count != 1 or int(reg.Settlements()[0].place_id) == 0:
		return fail("o clique no globo põe o povoado (e a cidade dele) e abre a tela dele")
	var village: int = prod.settlement_id
	panel.manage_profiles.pressed.emit()
	if panel.current_screen() != "perfis":
		return fail("o atalho da cidade abre os perfis")
	panel.back_requested.emit()
	if panel.current_screen() != "povoado" or prod.settlement_id != village:
		return fail("voltar dos perfis leva de novo à cidade")
	panel.settlement_profile_set.emit(salinas, 1.0)
	var acts: Array = reg.Activities(village)
	if acts.size() != 1 or int(acts[0].workers) != 40 or int(acts[0].profile_id) != salinas or panel.activity_cards().size() != 1:
		return fail("o perfil fica com a gente toda e vira um cartão: %s" % [acts])

	# Produzir um bem à mão: o que dá aqui e o que falta, com o motivo. A gente à mão vem antes do perfil.
	var ouro: int = reg.CreateResourceType("Ouro").Id
	panel.create_activity.pressed.emit()
	var picked: Array = panel.picker_rows()
	if panel.current_screen() != "atividade" or picked[0].size() != 2 or picked[1].size() != 1 \
			or not picked[1][0].find_children("*", "Label", true, false).any(func(l): return l.text.contains("Nenhuma ocorrência de Ouro")):
		return fail("a tela separa o que dá do que falta, com o motivo")
	reg.DeleteResourceType(ouro)
	panel.activity_added.emit(sword, 50)
	if not panel.message.text.begins_with("Não há pessoas sem ocupação"):
		return fail("mais pessoas que o povoado tem: aviso")
	panel.activity_added.emit(sword, 10)
	acts = reg.Activities(village)
	if panel.current_screen() != "povoado" or acts.size() != 2 or int(acts[0].workers) != 10 or int(acts[0].profile_id) != 0 or int(acts[1].workers) != 30:
		return fail("10 à mão, 30 ficam no perfil: %s" % [acts])

	main.clock.now = Calendar.to_seconds(1, 1, 15)
	main.clock.advance_months(1)  # passa por 1º de fevereiro: janeiro é processado
	await frames(2)  # a tela se relê no fim do quadro
	var shown_text: Array = panel.activity_cards()[1].find_children("*", "Label", true, false).map(func(l): return l.text)
	if not _near(_stock_of(reg, village, sal), 300.0) or not _near(_stock_of(reg, village, sword), 10.0) or not shown_text.any(func(t): return t.contains("+300 kg de Sal")):
		return fail("o calendário processa janeiro e o cartão mostra: %s %s" % [reg.Stock(village), shown_text])
	main.clock.now = Calendar.to_seconds(1, 1, 20)  # como se o relógio salvo fosse mais velho que o banco
	main.clock.advance_months(1)
	if not _near(_stock_of(reg, village, sal), 300.0):
		return fail("voltar o relógio e passar pelo mesmo mês não produz de novo")
	panel.stock_qty.text = "10,5"
	panel.stock_good.select(panel._goods.map(func(g): return int(g.id)).find(sal))
	panel._stock(-1.0)
	if not _near(_stock_of(reg, village, sal), 289.5):
		return fail("tirar do estoque pela tela: %s" % panel.message.text)
	main.globe.focus(EvronGeo.dir(0.0, 10.0), 1.6)
	await save("povoado_atividades")
	if not panel.stock_title.text.begins_with("em "):
		return fail("o estoque diz a data")
	panel.activity_removed.emit(int(reg.Activities(village)[0].id))
	if reg.Activities(village).size() != 1 or int(reg.Activities(village)[0].workers) != 40:
		return fail("tirar a atividade à mão devolve a gente ao perfil")

	# A lista diz como foi o último mês de cada povoado.
	panel.back_requested.emit()
	if panel.settlement_rows().size() != 1 or not panel.settlement_rows()[0].accessibility_name.contains("+300 kg de Sal"):
		return fail("a lista mostra o último mês: %s" % panel.settlement_rows()[0].accessibility_name)
	await save("economia_lista")

	# Economia numa cidade que já existe: a parte da população que trabalha sugere o número.
	var reino: int = reg.Create("pais", "Reino")
	var porto: int = reg.AddPlace("Porto", "assentamento", 2.0, 12.0, 0.0, "")
	reg.AddPresence(reino, porto, "presenca", "media")
	reg.AddEstimate(reino, porto, Calendar.to_seconds(1, 1, 1), 2400.0, 2400.0, "alta", "")
	panel.profiles_button.pressed.emit()
	panel.apply_requested.emit(salinas)
	var checks: Array = panel.apply_checks()
	var vila_check: Array = checks.filter(func(c): return int(c.get_meta("settlement_id")) == village)
	var porto_check: Array = checks.filter(func(c): return int(c.get_meta("place_id")) == porto)
	if panel.current_screen() != "aplicar" or vila_check.size() != 1 or not vila_check[0].button_pressed or not vila_check[0].text.contains("Sal") \
			or porto_check.size() != 1 or porto_check[0].button_pressed:
		return fail("a prévia marca onde dá e deixa de fora onde não dá: %s" % [checks.map(func(c): return c.text)])
	await save("perfis_aplicar")
	panel.apply_button.pressed.emit()
	if not panel.message.text.contains("aplicada a 1"):
		return fail("aplicar põe o perfil na cidade: %s" % panel.message.text)
	panel.back_requested.emit()

	# Toda cidade já tem economia: a % padrão do mundo vale para as que têm população; cada uma pode ter a sua, ou um número.
	var porto_economy := func() -> Dictionary: return Array(reg.Settlements()).filter(func(s): return int(s.place_id) == porto)[0]
	panel.world_pct.value = 25
	await frames(2)
	if int(porto_economy.call().workers) != 600 or not porto_economy.call().follows_world or panel.settlement_rows().size() != 2:
		return fail("25%% de 2.400 habitantes dá 600 pessoas na cidade, sem criar nada: %s" % [porto_economy.call()])
	panel.list_search.text = "por"
	panel.list_search.text_changed.emit("por")
	if panel.settlement_rows().size() != 1:
		return fail("a busca acha a cidade")
	await save("economia_cidades")
	panel.list_search.text = ""
	panel.list_search.text_changed.emit("")
	panel.settlement_chosen.emit(int(porto_economy.call().id))
	panel.settlement_profile_set.emit(salinas, 1.0)
	reg.SetProfileGood(salinas, sal, 0.0)
	prod.refresh()
	if not panel.place_outside.text.contains("não tem nenhum produto"):
		return fail("um perfil sem bens avisa: %s" % panel.place_outside.text)
	reg.SetProfileGood(salinas, sal, 2.0)
	panel.edit_world.button_pressed = false
	panel.share_set.emit(10.0)
	if int(porto_economy.call().workers) != 240 or porto_economy.call().follows_world:
		return fail("a %% própria da cidade vale no lugar da do mundo: %s" % [porto_economy.call()])
	panel.follow_world_requested.emit()
	if int(porto_economy.call().workers) != 600 or not porto_economy.call().follows_world:
		return fail("a cidade volta a seguir a % do mundo")

	# A economia abre pela ficha do país e pelo clique na cidade no globo.
	main.tool_panel.settlements_toggle.button_pressed = false
	main.domains.open(reino)
	await frames(3)
	main.domains.sheet.city_economy_requested.emit(porto)
	await frames(2)
	if not panel.visible or panel.current_screen() != "povoado" or prod.settlement_id != int(porto_economy.call().id):
		return fail("o botão Economia da ficha abre a cidade")
	main.tool_panel.settlements_toggle.button_pressed = false
	main.domains.sheet.hide()
	await frames(2)
	main.select(EvronGeo.dir(2.0, 12.0))
	await frames(2)
	if not panel.visible or prod.settlement_id != int(porto_economy.call().id):
		return fail("clicar na cidade no globo abre a economia dela")
	main.domains.deselect()  # com um país selecionado, Recursos filtraria por ele
	panel.back_requested.emit()
	panel.settlement_chosen.emit(village)
	await save("perfis_povoado")
	panel.settlement_profile_set.emit(salinas, 0.0)
	if not reg.Activities(village).is_empty():
		return fail("tirar o perfil do povoado tira o que ele pôs")
	panel.back_requested.emit()

	# No painel Recursos, o bem fabricado aparece pelos povoados e perfis, e o bem diz quanto cada pessoa produz.
	main.tool_panel.resources_toggle.button_pressed = true
	await frames(2)
	if not panel.visible or not main.resources.panel.visible or panel.get_global_rect().intersects(main.resources.panel.get_global_rect()):
		return fail("Economia e Recursos ficam abertos juntos, lado a lado")
	var res_panel = main.resources.panel
	res_panel.type_chosen.emit(sword)
	if not res_panel._made or res_panel.tab_buttons[1].visible or not res_panel.made_note.text.contains("Nenhuma atividade econômica"):
		return fail("Manufatura sem lugar no mapa mostra a produção: %s" % res_panel.made_note.text)
	res_panel.type_chosen.emit(sal)
	if res_panel._made or not res_panel.tab_buttons[1].visible or res_panel.type_per_person.text != "10":
		return fail("um recurso natural continua no mapa, com a produção por pessoa: %s" % res_panel.type_per_person.text)
	res_panel.type_per_person.text = "2,5"
	res_panel.type_renewable.button_pressed = true
	res_panel.type_saved.emit("Sal", "", "mineral", "kg", Color.WHITE)
	var saved: Dictionary = reg.ResourceTypes("Sal")[0]
	if saved.per_person != 2.5 or not saved.renewable:
		return fail("salvar o recurso grava a produção e se é renovável: %s" % [saved])
	if res_panel._place_rows[0].amount != "renovável":
		return fail("um renovável não pede quantidade: %s" % res_panel._place_rows[0].amount)
	main.commands.undo()
	if reg.ResourceTypes("Sal")[0].per_person != 10.0 or reg.ResourceTypes("Sal")[0].renewable:
		return fail("um Ctrl+Z desfaz a edição do recurso")
	main.resources.set_open(false)
	# Na ficha do pais, o formulario de cidade nova tambem marca o ponto fixado no globo.
	var vazio: int = reg.Create("pais", "Sem cidades")
	main.domains.open(vazio)
	await frames(3)
	main.domains.sheet.show_page("População")
	await frames(2)
	main.select(EvronGeo.dir(-12.0, 33.0))
	await frames(3)
	if not main.domains.sheet.wants_pin() or main.globe.pin.label_count != 1:
		return fail("a cidade nova da ficha marca o ponto no globo")
	main.domains.sheet.hide()
	await frames(2)
	if main.globe.pin.label_count != 0:
		return fail("fechada a ficha, o marcador some")
	ok("cena: perfis, produzir à mão, o mês no calendário, a lista e o bem no painel Recursos")


## O povoado é a economia de uma cidade: um mundo antigo ganha a cidade de cada povoado; dá para dar economia a uma cidade que já existe
## (uma vez só); renomear e mover valem para os dois; excluir leva a cidade criada só para ele, mas não a de uma ficha.
func _test_cities() -> bool:
	var path := _fresh("production_cities.db")
	r.OpenAtVersion(path, 23)  # antes de SettlementCityMigration
	r.Close()
	var raw = load("res://scripts/data/WorldDb.cs").new()
	raw.Open(path)
	raw.Execute("insert into settlement(id, name, lat, lon, workers) values (7, 'Vila antiga', 10, 20, 30)")
	raw.Close()
	r.Open(path)
	var old: Dictionary = r.Settlements()[0]
	var city: Array = Array(r.Cities(0)).filter(func(c): return int(c.place_id) == int(old.place_id))
	if int(old.place_id) == 0 or city.size() != 1 or city[0].name != "Vila antiga" or int(city[0].settlement_id) != 7:
		return _no("o povoado de um mundo antigo vira a economia de uma cidade nova no mesmo lugar: %s" % [old])
	var reino: int = r.Create("pais", "Reino")
	var porto: int = r.AddPlace("Porto", "assentamento", 1.0, 2.0, 0.0, "")
	r.AddPresence(reino, porto, "presenca", "media")
	r.AddEstimate(reino, porto, 0, 2400.0, 2400.0, "alta", "")
	var listed: Dictionary = Array(r.Cities(10)).filter(func(c): return int(c.place_id) == porto)[0]
	if listed.country != "Reino" or listed.population != 2400.0 or int(listed.settlement_id) != 0:
		return _no("a cidade aparece com o país e a população: %s" % [listed])
	var eco: int = r.CreateSettlementInCity(porto, 600)
	if eco == 0 or r.CreateSettlementInCity(porto, 1) != null or r.CreateSettlementInCity(reino, 1) != null:
		return _no("dar economia a uma cidade: uma vez só, e só a uma cidade")
	r.UpdatePlace(porto, "Porto", "assentamento", 7.0, 8.0, 0.0)  # mover pela ficha leva a economia junto
	if Array(r.Settlements()).filter(func(s): return int(s.id) == eco)[0].lat != 7.0:
		return _no("mover a cidade pela ficha move o povoado")
	r.SetSettlement(eco, "Porto Alto", 600, 50.0)
	r.MoveSettlement(eco, 3.0, 4.0)
	r.SetSettlementShare(eco, 25.0)
	var place: Dictionary = r.Place(porto)
	var mine: Dictionary = Array(r.SettlementsAt(10)).filter(func(s): return int(s.id) == eco)[0]
	if place.name != "Porto Alto" or place.lat != 3.0 or mine.work_pct != 25.0 or mine.population != 2400.0:
		return _no("renomear e mover valem para a cidade; a parte que trabalha fica guardada: %s %s" % [place, mine])
	var fresh: int = r.CreateSettlement("Aldeia nova", 5.0, 5.0, 10)
	var fresh_place: int = int(Array(r.Settlements()).filter(func(s): return int(s.id) == fresh)[0].place_id)
	r.DeleteSettlement(fresh)
	r.DeleteSettlement(eco)
	if Array(r.Cities(0)).any(func(c): return int(c.place_id) == fresh_place) or not Array(r.Cities(0)).any(func(c): return int(c.place_id) == porto):
		return _no("excluir o povoado leva a cidade criada para ele, não a da ficha")
	var burgo: int = r.AddPlace("Burgo", "assentamento", -3.0, -4.0, 0.0, "")
	var vazia: int = r.AddPlace("Vazia", "assentamento", -9.0, -9.0, 0.0, "")
	r.AddEstimate(reino, burgo, 0, 1000.0, 1000.0, "alta", "")
	r.SetWorldWorkShare(40.0)
	r.SyncCityEconomies(10)
	var of := func(id: int) -> Array: return Array(r.Settlements()).filter(func(s): return int(s.place_id) == id)
	if of.call(burgo).size() != 1 or int(of.call(burgo)[0].workers) != 400 or int(of.call(vazia)[0].workers) != 0 or of.call(vazia).size() != 1:
		return _no("toda cidade ganha economia, com a % do mundo sobre a população")
	r.SyncCityEconomies(10)
	if of.call(burgo).size() != 1 or r.SetWorldWorkShare(120.0) != null or r.WorldWorkShare() != 40.0:
		return _no("pôr em dia não repete; mais de 100% é recusado")
	if r.CountLoosePlaces() < 1:
		return _no("uma cidade só com a economia automática continua solta")
	r.SetSettlementShare(int(of.call(burgo)[0].id), NAN)  # número digitado: para de seguir a população
	r.SetWorldWorkShare(10.0)
	r.SyncCityEconomies(10)
	if int(of.call(burgo)[0].workers) != 400:
		return _no("o número digitado não é refeito")
	var orphan: int = int(of.call(vazia)[0].id)
	r.DeletePlace(vazia)
	r.SyncCityEconomies(10)
	if Array(r.Settlements()).any(func(s): return int(s.id) == orphan):
		return _no("apagar a cidade leva a economia vazia dela")
	r.Close()
	ok("toda cidade tem economia: migração, % do mundo, número próprio, nome e ponto juntos")
	return true


## Perfis: o exemplo do desenho. 600 pessoas, 20 à mão; Mineração (ferro 2, cobre 1, estanho 1) com peso 7 e Pastoreio com peso 3;
## sem estanho ao alcance, Mineração reparte 406 entre ferro e cobre (2:1) e Pastoreio fica com 174. Tirar um perfil passa a gente
## ao outro; um perfil sem nada possível não leva ninguém; o mês usa as atividades dos perfis e refazer a distribuição guarda o resultado.
## O rendimento das jazidas: cansa sem zerar, a boa leva a gente, a reposta não cansa, e os cristais do meteoro acabam.
func _test_veins() -> bool:
	r.Open(_fresh("production_veins.db"))
	var sal := _good("Sal", "kg", "mineral", 10.0)
	var near: int = r.AddPoint(sal, 0.0, 10.01).Id
	var big: int = r.AddPoint(sal, 0.0, 10.3).Id
	r.SetOccurrenceWorkers(near, 1.0)
	r.SetOccurrenceWorkers(big, 100.0)
	var vila: int = r.CreateSettlement("Vila", 0.0, 10.0, 100)
	r.AddActivity(vila, sal, 100)
	var made: Array = []
	for m in 1200:
		var had := _stock(vila, sal)
		r.RunMonth(m * 2592000, (m + 1) * 2592000, terrain, {})
		if m in [0, 599, 1199]:
			made.append(_stock(vila, sal) - had)
	var a: Dictionary = r.OccurrenceReserve(near)
	var b: Dictionary = r.OccurrenceReserve(big)
	if made[0] < 600.0 or made[0] > 640.0 or made[1] >= made[0] or made[2] >= made[1] or made[2] < 0.25 * made[0] or b.extracted < 90.0 * a.extracted:
		return _no("a jazida cansa devagar e a maior leva a gente: %s, perto %s, grande %s" % [made, a, b])
	if absf(b.wear - 1.0 / (1.0 + 3.0 * b.extracted / (100.0 * 10.0 * 1200.0))) > 1e-9 or not _near(b.workers, 100.0) or not _near(b.yield, 10.0 * b.wear):
		return _no("o rendimento sai do que já foi tirado: %s" % [b])
	if not r.Activities(vila)[0].last.contains("gastas"):
		return _no("a nota diz que a jazida cansou: %s" % r.Activities(vila)[0].last)
	r.SetOccurrenceDetails(big, NAN, NAN, "", NAN, "reposicao", -9223372036854775807 - 1, 9223372036854775807)
	if r.OccurrenceReserve(big).wear != 1.0:
		return _no("a reposta pelo autor não cansa")
	var err: String = r.ImportMinerals('[{"tipo":"meteoro","nome":"Chuva de cristais","lat":20.0,"lon":20.0,"mar":false,"porte":"média","tamanho":1.0,"minerais":["cristal_azul"]}]')
	var blue: Dictionary = r.ResourceTypes("Cristais azuis")[0]
	var spot: int = int(r.Occurrences(int(blue.id))[0].id)
	r.SetOccurrenceReserve(spot, 5.0)
	r.SetGoodProduction(int(blue.id), 1.0, false)
	var one: int = r.CreateSettlement("Uma", 20.0, 20.1, 10)
	var two: int = r.CreateSettlement("Outra", 20.0, 19.9, 10)
	r.AddActivity(one, int(blue.id), 2)
	r.AddActivity(two, int(blue.id), 6)
	for m in [1200, 1201]:
		r.RunMonth(m * 2592000, (m + 1) * 2592000, terrain, {})
	if err != "" or not _near(_stock(one, int(blue.id)), 1.25) or not _near(_stock(two, int(blue.id)), 3.75) or r.OccurrenceReserve(spot).left > 1e-6 \
			or not r.Activities(one)[0].last.begins_with("parou: a reserva de Cristais azuis"):
		return _no("os cristais acabam, divididos pela gente: %s %s" % [err, r.Activities(one)])
	r.Close()
	ok("jazidas: 100 anos cansam sem zerar, a maior leva a gente, a reposta não cansa e os cristais acabam")
	return true


func _test_profiles() -> bool:
	var path := _fresh("production_profiles.db")
	r.Open(path)
	var ferro := _good("Ferro", "t", "mineral", 1.0)
	var cobre := _good("Cobre", "t", "mineral", 1.0)
	var estanho := _good("Estanho", "t", "mineral", 1.0)
	var peixe := _good("Peixe", "kg", "animal", 1.0)
	var ovelha := _good("Ovelha", "cabeça", "animal", 1.0)
	var espada := _good("Espada", "unidade", "manufatura", 1.0)
	for g in [ferro, cobre]:
		r.SetOccurrenceReserve(r.AddPoint(g, 0.0, 10.05).Id, 1000000.0)
	r.AddPoint(ovelha, 0.0, 10.05)  # renovável: sem quantidade
	var vila: int = r.CreateSettlement("Vila do Cobre", 0.0, 10.0, 600)
	r.AddActivity(vila, espada, 20)
	var mina: int = r.CreateProfile("Mineração")
	var pasto: int = r.CreateProfile("Pastoreio")
	var pesca: int = r.CreateProfile("Pesca")
	for pair in [[ferro, 2.0], [cobre, 1.0], [estanho, 1.0]]:
		r.SetProfileGood(mina, pair[0], pair[1])
	r.SetProfileGood(pasto, ovelha, 1.0)
	r.SetProfileGood(pesca, peixe, 1.0)
	r.SetSettlementProfile(vila, mina, 7.0)
	r.SetSettlementProfile(vila, pasto, 3.0)
	r.SetSettlementProfile(vila, pesca, 5.0)  # nada possível ali: não leva ninguém
	var start: int = Calendar.to_seconds(1, 1, 1)
	var outside: Dictionary = r.DistributeWorkers(vila, start, terrain, {}, null)
	var by := func() -> Dictionary:
		var d := {}
		for a in r.Activities(vila):
			d[a.good] = int(a.workers)
		return d
	if by.call() != {"Espada": 20, "Ferro": 271, "Cobre": 135, "Ovelha": 174} \
			or not String(outside.get(estanho, "")).contains("Estanho") or not outside.has(peixe):
		return _no("a gente se reparte pelos perfis e pelo que dá para produzir: %s, fora: %s" % [by.call(), outside])
	if Array(r.Activities(vila)).map(func(a): return a.profile) != ["", "Mineração", "Mineração", "Pastoreio"]:
		return _no("as atividades dos perfis dizem de qual perfil vieram")
	r.AddActivity(vila, espada, 1)  # à mão: tira da parte dos perfis
	r.DistributeWorkers(vila, start, terrain, {}, null)
	var auto_total := 0
	for a in r.Activities(vila):
		if int(a.profile_id) != 0:
			auto_total += int(a.workers)
	if auto_total != 579:
		return _no("os perfis ficam com o que sobra das à mão: %d" % auto_total)
	var feb: int = Calendar.to_seconds(1, 2, 1)
	r.DistributeAll(start, terrain, {}, null)
	var ids: Array = Array(r.Activities(vila)).map(func(a): return int(a.id))
	r.RunMonth(start, feb, terrain, {})
	r.DistributeWorkers(vila, feb, terrain, {}, null)
	var after: Array = Array(r.Activities(vila))
	if after.map(func(a): return int(a.id)) != ids or not after.filter(func(a): return a.good == "Ferro")[0].last.begins_with("+"):
		return _no("o mês produz pelos perfis e refazer a distribuição guarda o resultado: %s" % [after])
	var preview: Array = Array(r.ProfilePreview(mina, feb, terrain, {})).filter(func(c): return c.name == "Vila do Cobre")
	if preview.size() != 1 or Array(preview[0].possible) != ["Cobre", "Ferro"]:
		return _no("a prévia diz o que o perfil faria em cada cidade: %s" % [preview])
	r.SetSettlementProfile(vila, pasto, 0.0)
	r.DistributeWorkers(vila, feb, terrain, {}, null)
	if by.call().get("Ferro", 0) != 386 or by.call().get("Cobre", 0) != 193 or by.call().has("Ovelha"):
		return _no("tirar um perfil passa a gente aos outros: %s" % [by.call()])
	r.DeleteProfile(mina)
	if Array(r.Activities(vila)).any(func(a): return int(a.profile_id) != 0) or r.Profiles().size() != 2:
		return _no("excluir o perfil tira as atividades dele")
	r.Close()
	ok("perfis: a gente se reparte pelo peso dos perfis e dos bens possíveis, à mão primeiro, todo mês")
	return true


## Um banco novo, vazio, para um teste; deixa `r` pronto para abrir.
func _fresh(file: String) -> String:
	var path := out_dir.path_join(file)
	for ext in ["", "-journal", "-wal", "-shm", ".antes-v29", ".antes-v23"]:
		DirAccess.remove_absolute(path + ext)
	if r == null:
		r = load("res://scripts/world/Registry.cs").new()
	return path


func _no(msg: String) -> bool:
	fail(msg)
	return false


func _good(good_name: String, unit: String, category: String, per_person: float) -> int:
	var id: int = r.CreateResourceType(good_name).Id
	r.SetResourceType(id, good_name, "", category, unit, 0x808080)
	r.SetGoodProduction(id, per_person, category in ["vegetal", "animal"])
	return id


func _stock(settlement: int, good: int) -> float:
	return _stock_of(r, settlement, good)


func _stock_of(reg, settlement: int, good: int) -> float:
	for item in reg.Stock(settlement):
		if int(item.good_id) == good:
			return item.qty
	return 0.0


func _near(a: float, b: float) -> bool:
	return absf(a - b) < 1e-6 * maxf(1.0, absf(b))


func _state() -> String:
	var parts: Array = [r.Settlements(), r.ResourceTypes(""), r.Profiles()]
	for s in r.Settlements():
		parts.append_array([r.Activities(int(s.id)), r.Stock(int(s.id))])
	return var_to_str(parts)
