extends "res://tests/test_suite.gd"
## Demografia (E4; aceite A08 e A09), sem cena: o mês calcula nascimentos, mortes, aglomeração e fome e grava a estimativa da cidade;
## repetir com a mesma semente dá os mesmos números; o valor do autor prevalece; mudar o ponto de partida marca o resultado como
## desatualizado e recalcular resolve; a comida sai do estoque do povoado.

const MONTH := 31 * 86400


func run() -> void:
	var r = load("res://scripts/world/Registry.cs").new()
	r.Open(":memory:")
	var country: int = r.Create("pais", "Lumen")
	var city: int = r.AddPlace("Aster", "assentamento", 10.0, 20.0, 5.0, "")
	r.AddEstimate(country, city, 0, 10000, 10000, "alta", "censo")

	# Um mês: a conta fecha e vira estimativa no fim do mês.
	var done = r.RunDemography(0, MONTH, 7, null)
	if not done.ran or done.cities != 1:
		return fail("o mês calcula a cidade com população: %s" % [done])
	var h: Dictionary = r.DemographyHistory(city)[0]
	if h.before != 10000.0 or h.after != h.before + h.births - h.deaths - h.crowding - h.famine or h.status != "calculado":
		return fail("depois = antes + nascimentos − mortes − aglomeração − fome: %s" % [h])
	if h.births < 25 or h.births > 40 or h.deaths < 20 or h.deaths > 35:
		return fail("38‰ e 32‰ ao ano dão ~32 nascimentos e ~27 mortes num mês de 10 mil: %s" % [h])
	if r.Cities(MONTH)[0].population != h.after or h.note == "":
		return fail("o resultado vira a população da cidade no fim do mês, com a explicação")
	if r.RunDemography(0, MONTH, 7, null).ran:
		return fail("o mesmo mês não roda duas vezes")
	ok("um mês: %s" % h.note)

	# Repetir: apagar e refazer com a mesma semente dá o mesmo; outra semente pode mudar só o arredondamento.
	r.RunDemography(MONTH, 2 * MONTH, 7, null)
	var first: Array = r.DemographyHistory(city).map(func(x): return x.after)
	r.ResetDemography(0)
	if r.DemographyHistory(city).size() != 0 or r.Cities(MONTH)[0].population != 10000.0:
		return fail("recalcular apaga os meses e as estimativas geradas, e o valor do autor fica")
	r.RunDemography(0, MONTH, 7, null)
	r.RunDemography(MONTH, 2 * MONTH, 7, null)
	if r.DemographyHistory(city).map(func(x): return x.after) != first:
		return fail("a mesma semente repete os mesmos números")
	ok("repetir com a mesma semente e versão dá os mesmos números: %s" % [first])

	# Fixação: o autor dá a população no segundo mês; o modelo registra o que daria e não grava por cima.
	r.ResetDemography(0)
	r.AddEstimate(country, city, MONTH + 86400, 9000, 9000, "alta", "autor")
	r.RunDemography(0, MONTH, 7, null)
	r.RunDemography(MONTH, 2 * MONTH, 7, null)
	var fixed: Dictionary = r.DemographyHistory(city)[0]
	if fixed.status != "fixado" or fixed.after != 9000.0 or r.Cities(2 * MONTH)[0].population != 9000.0:
		return fail("o valor do autor prevalece: %s" % [fixed])
	ok("fixação: %s" % fixed.note)

	# Desatualizado: o autor muda o ponto de partida; os meses depois ficam marcados; recalcular resolve.
	r.AddEstimate(country, city, 0, 12000, 12000, "alta", "censo revisto")  # a mesma data, gravada depois: vale esta
	var stale: Array = r.DemographyStale()
	if stale.size() != 1 or stale[0].place_id != city or r.DemographyHistory(city)[-1].stale == "":
		return fail("mudar o ponto de partida marca o resultado como desatualizado: %s" % [stale])
	r.ResetDemography(0)
	r.RunDemography(0, MONTH, 7, null)
	r.RunDemography(MONTH, 2 * MONTH, 7, null)
	if r.DemographyStale().size() != 0 or r.DemographyHistory(city)[-1].before != 12000.0:
		return fail("recalcular parte do valor novo e fica em dia")
	ok("desatualizado: %s; recalcular resolve" % stale[0].why)

	# Comida: a cidade come do estoque do povoado; faltando, morre gente de fome.
	r.ResetDemography(0)
	var grain: int = r.CreateResourceType("Grão").Id
	var town: int = r.CreateSettlementInCity(city, 100)
	r.Intervene(town, grain, 500, 0, "colheita")
	r.SetDemographyParam("comida_bem", grain)
	r.SetDemographyParam("comida_por_pessoa", 1.2)  # 12 mil pessoas comem ~1200 por mês: 500 é menos da metade
	r.RunDemography(0, MONTH, 7, null)
	var hungry: Dictionary = r.DemographyHistory(city)[0]
	var left: float = r.StockAt(town, MONTH).filter(func(s): return s.good_id == grain).map(func(s): return s.qty).reduce(func(a, b): return a + b, 0.0)
	if hungry.famine <= 0 or absf(left) > 1e-6 or not "faltou" in hungry.note:
		return fail("sem comida bastante, o estoque acaba e há mortes por fome: %s, sobra %s" % [hungry, left])
	r.ResetDemography(0)
	if r.StockAt(town, MONTH).filter(func(s): return s.good_id == grain)[0].qty != 500.0:
		return fail("recalcular devolve a comida consumida pelo modelo")
	ok("comida: %s" % hungry.note)

	# Parâmetros: recusa o que não existe e o negativo.
	r.SetDemographyParam("inventado", 1)  # recusas: o erro do C# aparece no log
	r.SetDemographyParam("natalidade", -1)
	if r.DemographyParams().any(func(p): return p.key == "inventado") or r.DemographyParams()[0].value != 38.0:
		return fail("parâmetro desconhecido ou negativo é recusado")
	if r.DemographyParams().size() < 19:
		return fail("os parâmetros incluem os fatores dos 12 biomas")
	ok("parâmetros: %d, com recusa do inválido" % r.DemographyParams().size())
	r.Close()
