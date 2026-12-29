extends "res://tests/test_suite.gd"
## O gerador de planetas em grade pequena, sem cena nem mapas.

const W := 256
const H := 128


func run() -> void:
	var generator: RefCounted = load("res://scripts/world/PlanetGenerator.cs").new()
	var made: Dictionary = generator.Generate(7, 38.0, 20, 1.0, W)
	var bytes: PackedByteArray = made.height
	var again: Dictionary = generator.Generate(7, 38.0, 20, 1.0, W)
	if bytes != again.height or made.flow != again.flow or made.water != again.water:
		return fail("a mesma semente deveria repetir o planeta")
	if bytes == generator.Generate(8, 38.0, 20, 1.0, W).height:
		return fail("outra semente deveria dar outro planeta")
	ok("a semente decide o planeta")
	if made.uphill != 0 or absf(made.balance - 1.0) > 1e-9:
		return fail("os rios deveriam descer sempre e levar toda a área ao mar: %d subidas, %f" % [made.uphill, made.balance])
	ok("os rios descem até o mar com toda a água")
	var h := bytes.to_float32_array()
	var land := 0.0
	var area := 0.0
	var seam := 0.0
	var inside := 0.0
	for y in H:
		var weight := cos(PI * (0.5 - (y + 0.5) / H))
		for x in W:
			var v := h[y * W + x]
			if not is_finite(v) or v < -11000.0 or v > 9000.0:
				return fail("altitude fora da escala: %f" % v)
			land += weight if v >= 0.0 else 0.0
			area += weight
		seam += absf(h[y * W] - h[y * W + W - 1])
		inside += absf(h[y * W + W / 2] - h[y * W + W / 2 - 1])
	if absf(100.0 * land / area - 38.0) > 1.0:
		return fail("terra pedida 38%%, veio %.1f%%" % (100.0 * land / area))
	if seam > 2.0 * inside + 100.0 * H:
		return fail("emenda visível em 180°: %.0f contra %.0f m por linha" % [seam / H, inside / H])
	ok("terra na porcentagem pedida e sem emenda em 180°")
	_climate()


## Um continente chato com uma serra norte-sul: nos alísios o vento vem do leste, então o leste da serra chove mais.
func _climate() -> void:
	var height := PackedFloat32Array()
	height.resize(W * H)
	var water := PackedByteArray()
	water.resize(W * H * 3)
	water.fill(30)
	for y in H:
		for x in W:
			var land := absi(x - W / 2) < 45 and absi(y - H / 2) < 30
			height[y * W + x] = -4000.0 if not land else (3000.0 if absi(x - W / 2) < 3 else 200.0)
	var climate: RefCounted = load("res://scripts/world/PlanetClimate.cs").new()
	var made: Dictionary = climate.Generate(height.to_byte_array(), water)
	if made.koppen != climate.Generate(height.to_byte_array(), water).koppen:
		return fail("o mesmo relevo deveria dar o mesmo clima")
	for i in W * H:
		var white: bool = made.koppen[3 * i] == 255 and made.koppen[3 * i + 1] == 255 and made.koppen[3 * i + 2] == 255
		if white != (height[i] < 0.0):
			return fail("Köppen deveria pintar toda a terra e só ela (pixel %d)" % i)
	var row := int((90.0 - 15.0) / 180.0 * H) * W  # 15° N
	var windward: int = made.rain[3 * (row + W / 2 + 6) + 1]  # o verde da viridis cresce com a chuva
	var sheltered: int = made.rain[3 * (row + W / 2 - 6) + 1]
	if windward <= sheltered:
		return fail("o lado do vento deveria chover mais que o abrigado: %d contra %d" % [windward, sheltered])
	ok("o clima repete, cobre a terra e faz sombra de chuva atrás da serra")
	# Controles: sem inclinação não há estações; mais quente, menos gelo no mar.
	climate.Tilt = 0.0
	var still: Dictionary = climate.Generate(height.to_byte_array(), water)
	if still.temp_jan != still.temp_jul:
		return fail("sem inclinação do eixo janeiro e julho deveriam ser iguais")
	climate.Tilt = 23.5
	climate.Warm = 10.0
	var hot: Dictionary = climate.Generate(height.to_byte_array(), water)
	var ice := func(data: PackedByteArray) -> int:
		var sum := 0
		for v in data:
			sum += v
		return sum
	if ice.call(made.ice_months) <= ice.call(hot.ice_months) or ice.call(made.ice_months) == 0:
		return fail("o planeta mais quente deveria ter menos gelo no mar")
	ok("os controles mudam as estações e o gelo")
	# Geologia: repete, não muda a altitude e toda a terra tem uma cor da legenda.
	var planet: Dictionary = load("res://scripts/world/PlanetGenerator.cs").new().Generate(7, 38.0, 20, 1.0, W)
	var sky: Dictionary = load("res://scripts/world/PlanetClimate.cs").new().Generate(planet.height, planet.water)
	var maker: RefCounted = load("res://scripts/world/PlanetGenerator.cs").new()
	var geology: Dictionary = maker.Geology(7, 20, 1.0, planet.height, sky.koppen, sky.rain, planet.water, true)
	if geology != maker.Geology(7, 20, 1.0, planet.height, sky.koppen, sky.rain, planet.water, true):
		return fail("a geologia deveria repetir")
	var biomes := {}
	for c in [0xfff6d5, 0x87decd, 0xececec, 0x2ca05a, 0x005500, 0x71c837, 0xcdde87, 0xc87137, 0xc6afe9, 0xffdd55, 0xd4aa00, 0x447821, 0xffffff]:
		biomes[c] = true
	var rocks := {}
	for i in W * W / 2:
		var at := 3 * i
		var biome: int = geology["BiomasGleba.png"][at] << 16 | geology["BiomasGleba.png"][at + 1] << 8 | geology["BiomasGleba.png"][at + 2]
		if not biomes.has(biome):
			return fail("cor fora da legenda de biomas: %06x" % biome)
		if planet.height.decode_float(4 * i) >= 0.0:
			rocks[geology["Bedrock.png"][at] << 16 | geology["Bedrock.png"][at + 1] << 8 | geology["Bedrock.png"][at + 2]] = true
	if rocks.size() < 10 or rocks.size() > 38:
		return fail("rochas estranhas na terra: %d cores" % rocks.size())
	ok("biomas e rochas nas cores da legenda")
	# Jazidas: repetem, ficam em terra (só o petróleo, os peixes e as pérolas vão ao mar) e todo mineral tem de onde sair.
	if maker.CheckMinerals() != "":
		return fail("minerais sem jazida ou fora do catálogo: " + maker.CheckMinerals())
	var dig := func(seed_value: int):
		return maker.Deposits(seed_value, 38.0, 20, 1.0, planet.height, sky.koppen, planet.flow, planet.water, geology["Vulcanismo.png"], geology["Provincias geologicas.png"], geology["Bedrock.png"],
			geology["Soil Richness.png"], geology["Soil Depth.png"], geology["Soil Permeability.png"], true)
	var first = dig.call(7)
	if not first is String or first != dig.call(7) or first == dig.call(8):
		return fail("a semente deveria decidir as jazidas")
	var deposits: Array = JSON.parse_string(first)
	if deposits.size() < 300:
		return fail("poucas jazidas: %d" % deposits.size())
	for d in deposits:
		var x := clampi(int((d.lon + 180.0) / 360.0 * W), 0, W - 1)
		var y := clampi(int((90.0 - d.lat) / 180.0 * H), 0, H - 1)
		if d.minerais.is_empty() or (not d.mar and planet.height.decode_float(4 * (y * W + x)) < 0.0):
			return fail("jazida vazia ou no mar: %s" % d)
	ok("jazidas em terra, com minerais e decididas pela semente")
