shader_type spatial;
// Especular só na água da cor natural (brilho do sol no mar); nas outras camadas SPECULAR = 0.

// O globo de Evron: uma camada de imagem (ou a altitude calibrada) sobre a esfera, com o relevo na iluminação.
// A posição na esfera vira lat/lon e daí a coordenada do mapa equiretangular (convenção de EvronGeo).

#include "res://shaders/relief.gdshaderinc"
#include "res://shaders/brush.gdshaderinc"
#include "res://shaders/political.gdshaderinc"
#include "res://shaders/natural.gdshaderinc"
#include "res://shaders/experimental.gdshaderinc"

uniform bool experimental = false;

uniform sampler2D layer_linear : source_color, filter_linear_mipmap_anisotropic, repeat_enable; // camada atual, valores contínuos
uniform sampler2D layer_nearest : source_color, filter_nearest, repeat_enable; // a mesma camada, para categorias
uniform bool nearest = false;
uniform bool land_only = false;  // a camada só tem dado em terra (biomas, solos...): a água dela segue a costa do mapa
uniform vec2 sea_uv;             // um ponto de mar fundo, de onde sai a cor de "sem dado"
uniform bool flow_on = false;    // vento ou correntes: traços que correm no sentido do fluxo
uniform sampler2DArray flow_map : filter_linear, repeat_enable;  // R = leste, G = norte, 0,5 = parado (±4); uma fatia por mês (correntes: uma só)
uniform float month = 0.0;       // 0 = meados de janeiro, 0..12
uniform bool monthly_on = false; // a camada de imagem muda com o mês
uniform sampler2DArray layer_months : source_color, filter_linear, repeat_enable;
uniform bool ice_on = false;     // gelo no mar, por mês
uniform sampler2DArray ice_months : filter_linear, repeat_enable;
uniform bool flow_land = false;  // o vento também corre sobre a terra
// Rios com largura em metros (tools/build_rivers.py; GlobeMaterial liga rivers_on quando os arquivos existem).
uniform bool rivers_on = false;
uniform sampler2D river_offset : filter_linear, repeat_enable; // km (leste, norte) até a linha central do rio
uniform sampler2D river_width : filter_linear, repeat_enable;  // largura: 0..1 = log de RIVER_W_MIN a RIVER_W_MAX
const float RIVER_W_MIN = 0.1; // km (build_rivers.W_MIN / W_MAX)
const float RIVER_W_MAX = 5.0;
uniform int mode = 0;            // 0 camada de imagem, 1 altitude calibrada, 2 cor natural, 3 temperatura sazonal, 4 mapa político (GlobeMaterial.MODES)
// Temperatura sazonal: °C de janeiro e de julho, misturados pelo peso de julho (SeasonalTemperature.july_weight) e só
// então pintados com a escala magma da legenda (misturar as cores da legenda daria valores sem sentido).
uniform sampler2D temp_jan : filter_linear, repeat_enable;
uniform sampler2D temp_jul : filter_linear, repeat_enable;
uniform sampler2D temp_ramp : source_color, filter_linear;
uniform float season_july = 0.0;
// Rampa da altitude: mesmos pontos de MapLayers.ALTITUDE_OFFSETS/COLORS (mar à esquerda do centro, terra à direita).
const float SEA_FLOOR = -13500.0;
const float PEAK = 9103.4;

varying vec3 obj_pos;
// Mapa plano: a mesma malha (uma grade de lat/lon com UV equiretangular) desdobrada no plano z = 0, com x = lon · raio e y = lat · raio.
// O fragmento continua lendo a direção da esfera (obj_pos): é o mesmo mapa, só a geometria muda.
uniform float flat_map = 0.0;
// Relevo 3D em pedaços de 16×16 quadros (ReliefChunks.cs), com este mesmo material: UV2.x = 2 é terra, 1 é mar, 0 é o globo comum.
// Cada instância diz o canto dela na grade da altitude, o passo entre os vértices e quantas vezes o vizinho de cada lado é mais grosso.
uniform sampler2D relief_bed : filter_linear, repeat_enable, hint_default_black;  // metros a somar: leito dos rios e nível dos lagos (ReliefBed)
uniform float chunk_radius = 6.371;  // o raio do globo na cena
const float CHUNK = 16.0;            // quadros em cada lado de um pedaço
varying flat float piece;
varying flat float chunk_step;
varying float mesh_metres;  // a altura do triângulo neste ponto, sem o exagero
uniform bool show_mesh = false;  // as linhas dos triângulos por cima do mapa
varying vec2 mesh_cell;  // a posição na grade do pedaço: inteiro = vértice
uniform float relief_3d = 0.0;  // quantas vezes a altura da terra é exagerada na forma do globo (0 = esfera lisa)
// Onde a água editada difere da do Gleba, costa e lagos (Terrain.CoastChangeImage): 1 = virou terra, 0,5 = virou água. Os mapas de imagem seguem a costa nova.
uniform sampler2D coast_change : hint_default_black, filter_nearest, repeat_enable;
// A mesma máscara com filtro e mipmaps: quanto de cada ponto mudou, sem os degraus de 10 km na borda da área editada.
uniform sampler2D coast_change_soft : hint_default_black, filter_linear_mipmap, repeat_enable;

vec3 altitude_color(float h) {
	const float M[22] = float[](-13500.0, -10000.0, -8000.0, -6000.0, -4000.0, -2000.0, -1000.0, -200.0, -1.0, 1.0, 80.0, 300.0, 600.0, 1100.0, 1800.0, 2500.0, 3500.0, 4800.0, 5600.0, 6500.0, 8000.0, 9103.4);
	const vec3 C[22] = vec3[](
		vec3(0.592, 0.000, 1.000),
		vec3(0.592, 0.000, 1.000),
		vec3(0.471, 0.133, 0.996),
		vec3(0.235, 0.361, 0.980),
		vec3(0.039, 0.596, 1.000),
		vec3(0.361, 0.737, 1.000),
		vec3(0.631, 0.859, 1.000),
		vec3(0.745, 0.894, 1.000),
		vec3(0.863, 0.957, 0.996),
		vec3(0.173, 0.431, 0.047),
		vec3(0.235, 0.800, 0.388),
		vec3(0.659, 0.890, 0.604),
		vec3(1.000, 0.851, 0.659),
		vec3(0.953, 0.812, 0.565),
		vec3(0.878, 0.671, 0.188),
		vec3(0.659, 0.604, 0.125),
		vec3(0.639, 0.553, 0.090),
		vec3(0.600, 0.408, 0.000),
		vec3(0.612, 0.361, 0.314),
		vec3(0.710, 0.529, 0.537),
		vec3(0.867, 0.867, 0.867),
		vec3(1.000, 1.000, 1.000));
	int i = 1;
	while (i < 21 && h > M[i]) i++;
	return mix(C[i - 1], C[i], clamp((h - M[i - 1]) / (M[i] - M[i - 1]), 0.0, 1.0));
}

// --- Mapa político (docs/mapa-politico.md, etapa 2): as cores e as medidas vêm de tools/mapa_politico.py, que as tirou da referência. Tudo em sRGB.

// Altura da terra (mar = 0) suavizada: média 2×2 de amostras bilineares a meio texel (spline quadrática). Sem isso o gradiente da bilinear muda
// de inclinação em cada texel e, de perto, o sombreado mostra facetas quadradas.
float land_smooth(vec2 uv, vec2 t) {
	return 0.25 * (max(height(uv + vec2(0.5, 0.5) * t), 0.0) + max(height(uv + vec2(-0.5, 0.5) * t), 0.0)
		+ max(height(uv + vec2(0.5, -0.5) * t), 0.0) + max(height(uv + vec2(-0.5, -0.5) * t), 0.0));
}

// Sombreado de mapa (1 = plano): luz fixa do noroeste a 40°, não o sol. Duas escalas: o relevo macio e bem exagerado (±2 texels) e um pouco do fino.
float map_shade(vec3 n, vec2 uv) {
	vec2 t = 1.0 / vec2(textureSize(height_map, 0));
	float coslat = max(sqrt(1.0 - n.y * n.y), 0.05);
	float ex = TAU * t.x * coslat * RADIUS, ey = PI * t.y * RADIUS;  // metros por texel (leste, norte)
	vec3 L = vec3(-0.5417, 0.5417, 0.6428);  // (leste, norte, cima), unitário
	float s = 0.0;
	for (int k = 1; k <= 2; k++) {
		float r = float(k);
		float gx = (land_smooth(uv + vec2(r * t.x, 0.0), t) - land_smooth(uv - vec2(r * t.x, 0.0), t)) / (2.0 * r * ex);
		float gy = (land_smooth(uv - vec2(0.0, r * t.y), t) - land_smooth(uv + vec2(0.0, r * t.y), t)) / (2.0 * r * ey);
		float exag = k == 2 ? 20.0 : 5.0;
		s += (k == 2 ? 0.75 : 0.25) * dot(normalize(vec3(-gx * exag, -gy * exag, 1.0)), L) / L.z;
	}
	return s;
}

// A cor do país no mapa (estilo Europa Universalis): a do cadastro, quase com a saturação cheia e o brilho puxado de leve para ~0,5. Os tons
// continuam variados entre países vizinhos; o que dá a cara terrosa é a borda interna, a altitude e o relevo por cima (political_style).
vec3 map_tone(vec3 c) {
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	vec3 m = mix(vec3(l), c, 1.35);
	return clamp(m * (mix(l, 0.55, 0.30) / max(l, 0.05)), 0.0, 1.0);
}

// O mar pela profundidade (m): azul acinzentado #4a7f96 no raso a azul-petróleo #1d4259 no fundo (estilo Europa Universalis).
vec3 sea_ramp(float depth) {
	return mix(vec3(0.290, 0.498, 0.588), vec3(0.114, 0.259, 0.349), pow(clamp(depth / 5000.0, 0.0, 1.0), 0.6));
}

// Ruído de valor com período inteiro (sem costura na longitude 180°): freq = ciclos no mapa todo, em u e v.
float pol_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float pol_noise(vec2 uv, vec2 freq) {
	vec2 p = vec2(uv.x * freq.x, clamp(uv.y, 0.0, 1.0) * freq.y);
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec2 i1 = i + 1.0;
	i = vec2(mod(i.x, freq.x), i.y);
	i1 = vec2(mod(i1.x, freq.x), i1.y);
	return mix(mix(pol_hash(i), pol_hash(vec2(i1.x, i.y)), f.x), mix(pol_hash(vec2(i.x, i1.y)), pol_hash(i1), f.x), f.y);
}

// Quão perto da borda do país (ou da costa) este ponto está, por dentro: 0 = longe, 1 = colado. Três anéis de 8 direções em volta (1,5, 3,5 e 6
// pixels do mapa, uns 15 a 60 km); conta quem é de outro país ou de ninguém. A província do mesmo país não conta.
float political_edge_cell(ivec2 c, ivec2 size, int top) {
	float acc = 0.0;
	for (int r = 0; r < 2; r++) {
		float radius = r == 0 ? 2.0 : 5.0;
		float count = 0.0;
		for (int k = 0; k < 8; k++) {
			float a = float(k) * 0.785398;
			count += political_top_id(political_id(c + ivec2(int(round(cos(a) * radius)), int(round(sin(a) * radius))), size)) != top ? 1.0 : 0.0;
		}
		acc += (r == 0 ? 0.55 : 0.45) * min(count / 4.0, 1.0);
	}
	return acc;
}

// Calculado nos 4 pixels do mapa em volta e interpolado: sem isso a sombra da borda sai em degraus do tamanho do pixel do mapa.
float political_edge(vec2 uv, int id) {
	ivec2 size = textureSize(political_map, 0);
	vec2 p = vec2(uv.x * float(size.x), clamp(uv.y, 0.0, 1.0) * float(size.y)) - 0.5;
	ivec2 c = ivec2(floor(p));
	vec2 f = fract(p);
	int top = political_top_id(id);
	float a = political_edge_cell(c, size, top), b = political_edge_cell(c + ivec2(1, 0), size, top);
	float d = political_edge_cell(c + ivec2(0, 1), size, top), e = political_edge_cell(c + ivec2(1, 1), size, top);
	return clamp(mix(mix(a, b, f.x), mix(d, e, f.x), f.y), 0.0, 1.0);
}

float pol_coast_dist(vec2 uv) {
	return textureLod(coast_map, vec2(uv.x, clamp(uv.y, 0.0, 1.0)), 0.0).r;
}

// A cor do país dono da costa mais perto, para tingir a água ao redor (como no Europa Universalis). amount (0..1) = fração das 5 amostras que acharam um país.
// O gradiente da distância aponta para a terra; as amostras abrem um leque para a cor do vizinho não deixar raios na água.
vec3 political_sea_tint(vec2 uv, float dist_km, out float amount) {
	amount = 0.0;
	vec2 ct = 1.0 / vec2(textureSize(coast_map, 0));
	vec2 g = vec2(pol_coast_dist(uv + vec2(ct.x, 0.0)) - pol_coast_dist(uv - vec2(ct.x, 0.0)),
		pol_coast_dist(uv + vec2(0.0, ct.y)) - pol_coast_dist(uv - vec2(0.0, ct.y)));
	if (length(g) < 0.0001) {
		return vec3(0.0);
	}
	vec2 dir = normalize(g);
	ivec2 size = textureSize(political_map, 0);
	vec2 p = vec2(uv.x * float(size.x), clamp(uv.y, 0.0, 1.0) * float(size.y));
	float reach = dist_km / 9.77 + 1.5;  // pixels do mapa até a costa (o pixel do mapa tem ~9,77 km no equador)
	vec3 acc = vec3(0.0);
	float found = 0.0;
	for (int k = 0; k < 5; k++) {
		float a = (float(k) - 2.0) * 0.28;
		vec2 v = vec2(cos(a) * dir.x - sin(a) * dir.y, sin(a) * dir.x + cos(a) * dir.y);
		int o = political_id(ivec2(floor(p + v * reach)), size);
		if (o > 0 && political_color(o).a > 0.5) {
			acc += map_tone(political_color(o).rgb);
			found += 1.0;
		}
	}
	amount = found / 5.0;
	return found > 0.0 ? acc / found : vec3(0.0);
}

vec3 political_style(vec3 n, vec2 uv, float h, vec2 frag) {
	vec3 c = coast_sample(uv);
	float d = c.x;
	float km_px = c.z;  // km por pixel de tela
	float line, sub;
	int id = political_owner(uv, 1.4, max(d, 0.0), line, sub);
	// Terra (estilo Europa Universalis): o país (ou a terra sem dono, pergaminho claro) com manchas suaves, as montanhas mais cinzentas, a borda por
	// dentro mais escura que o miolo e o relevo por cima. Fronteira marrom quase preta. Províncias têm a cor do país: só uma linha fina e discreta.
	// O país selecionado fica mais claro, com um aro de luz por dentro; os outros ficam um pouco apagados.
	float focus = id != 0 ? political_focus(id) : (political_selected != 0 ? -1.0 : 0.0);
	float edge = id != 0 ? political_edge(uv, id) : 0.0;
	vec3 base = id != 0 ? map_tone(political_color(id).rgb) : vec3(0.82, 0.76, 0.60);
	int aid = 0;
	if (area_on > 0.5) {  // uma área sobreposta: se o mapa de baixo são os países, eles ficam cinzas (a fronteira continua)
		aid = area_owner(uv);
		if (area_gray > 0.5 && area_gray < 1.5) {
			base = vec3(0.34 + 0.30 * dot(base, vec3(0.299, 0.587, 0.114)));
		}
	}
	float patch = pol_noise(uv, vec2(96.0, 48.0)) * 0.6 + pol_noise(uv, vec2(384.0, 192.0)) * 0.4 - 0.5;
	base *= 1.0 + patch * 0.16;
	base = mix(base, vec3(0.55, 0.54, 0.51), smoothstep(1300.0, 3900.0, h) * 0.20);
	base *= (1.0 - 0.26 * edge) * (1.0 + 0.05 * (1.0 - edge));
	if (focus > 0.5) {
		base = mix(base, vec3(1.0), 0.14);
	} else if (focus < -0.5) {
		base = mix(base, vec3(dot(base, vec3(0.299, 0.587, 0.114))), 0.35) * 0.85;
	}
	float t = map_shade(n, uv) - 1.0;
	float lit = clamp(t, 0.0, 0.6), dark = clamp(-t, 0.0, 0.85);
	vec3 land = base * (1.0 + 0.4 * lit) * (1.0 - 0.62 * dark) + dark * 0.10 * vec3(0.165, 0.102, 0.078);
	land = mix(land, land * 0.55, sub * (focus > 0.5 ? 0.85 : 0.4));
	if (focus > 0.5) {
		land += vec3(1.0, 0.95, 0.78) * edge * 0.30;
	}
	float dist_fade = 1.0 - 0.6 * smoothstep(4.0, 25.0, km_px);  // de longe as linhas afinam e ficam mais claras, sem ar de desenho animado
	land = mix(land, focus > 0.5 ? vec3(0.98, 0.93, 0.70) : land * 0.30, line * 0.75 * dist_fade);
	if (aid != 0) {
		vec3 tint = map_tone(area_color(aid).rgb) * (1.0 + 0.4 * lit) * (1.0 - 0.62 * dark);
		if (area_gray > 1.5) {  // reivindicação: listras diagonais de largura fixa na tela, com a cor do país de baixo entre elas
			float stripe = smoothstep(0.35, 0.5, abs(fract((frag.x + frag.y) / 12.0) - 0.5) * 2.0);
			land = mix(land, tint, 0.78 * stripe);
		} else {
			land = mix(land, tint, mix(0.6, 0.82, area_gray));
		}
	}
	// Água: mar pela profundidade com manchas; lago de cor fixa; halo claro na costa; perto da costa a água pega a cor do país dono.
	bool lake = c.y > 0.5 || (c.y > 0.0 && h >= 0.0);  // na beira a marca cai abaixo de 0,5, e a água acima do nível do mar virava mar raso
	float dist = max(-d, 0.0);
	vec3 water = lake ? vec3(0.122, 0.306, 0.353) : sea_ramp(-h);
	float sea_patch = pol_noise(uv, vec2(120.0, 60.0)) * 0.6 + pol_noise(uv, vec2(420.0, 210.0)) * 0.4 - 0.5;
	water *= 1.0 + sea_patch * 0.20;
	water = mix(water, lake ? vec3(0.298, 0.522, 0.565) : vec3(0.525, 0.722, 0.776), lake ? 0.3 * exp(-dist / 3.0) : 0.40 * exp(-dist / 45.0));
	if (!lake && dist < 150.0) {
		float amount;
		vec3 tint = political_sea_tint(uv, dist, amount);
		water = mix(water, tint * 0.85, amount * 0.46 * exp(-dist / 60.0) * (1.0 - area_on * float(area_gray > 0.5 && area_gray < 1.5)));
	}
	// Costa: troca de terra para água em um pixel e a linha escura #15191c.
	vec3 col = mix(water, land, smoothstep(-0.5 * km_px, 0.5 * km_px, d));
	return mix(col, vec3(0.12, 0.14, 0.15), 0.85 * dist_fade * (1.0 - smoothstep(0.45, 1.0, abs(d) / km_px)));
}

// Um vértice de um pedaço: `node` = ponto da grade da altitude. As linhas 0 e a última são os polos. `dir` = a direção, sem o relevo.
vec3 place(vec2 node, float kind, out vec3 dir, out float metres) {
	vec2 size = vec2(textureSize(height_map, 0));
	bool pole = node.y <= 0.0 || node.y >= size.y;
	node.x = mod(node.x, size.x);  // a longitude 180° é o mesmo vértice dos dois lados
	vec2 uv = vec2((node.x + 0.5) / size.x, pole ? step(size.y, node.y) : (node.y + 0.5) / size.y);
	float lat = PI * (0.5 - uv.y), lon = TAU * (uv.x - 0.5);
	dir = vec3(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon));
	float h = 0.0;
	if (kind == 2.0) {
		// O fundo do mar fica raso: com a profundidade real, o mar subiria pela encosta de quem está ao lado dele.
		vec2 at = vec2(pole ? 0.5 / size.x : uv.x, clamp(uv.y, 0.5 / size.y, 1.0 - 0.5 / size.y));  // um ponto só no polo, sem fresta
		h = max(textureLod(height_map, at, 0.0).r + textureLod(relief_bed, at, 0.0).r, -30.0);
	}
	metres = h;
	return dir * chunk_radius * (1.0 + h * relief_3d / 6371000.0);
}

void vertex() {
	piece = UV2.x;
	obj_pos = VERTEX;
	if (piece > 0.5) {
		vec2 ij = round(VERTEX.xz);
		chunk_step = INSTANCE_CUSTOM.z;
		mesh_cell = ij;
		int edges = int(INSTANCE_CUSTOM.w + 0.5);
		float ratio = 1.0;
		vec2 along = vec2(0.0);
		if (ij.x == 0.0 || ij.x == CHUNK) {
			ratio = float(1 << ((ij.x == 0.0 ? edges : edges >> 3) & 7));
			along = vec2(0.0, 1.0);
		}
		if ((ij.y == 0.0 || ij.y == CHUNK) && ratio == 1.0) {
			ratio = float(1 << ((ij.y == 0.0 ? edges >> 6 : edges >> 9) & 7));
			along = vec2(1.0, 0.0);
		}
		// Na borda com um vizinho mais grosso, o vértice vai para o vértice dele mais perto: os triângulos de sobra somem, sem fresta.
		float off = mod(dot(ij, along), ratio);
		ij += along * (off * 2.0 < ratio ? -off : ratio - off);
		mesh_cell = ij;
		vec3 dir;
		float metres;
		VERTEX = place(INSTANCE_CUSTOM.xy + ij * chunk_step, piece, dir, metres);
		mesh_metres = metres;
		NORMAL = dir;
		obj_pos = NORMAL * chunk_radius;
	}
	if (flat_map > 0.5) {
		float r = length(VERTEX);
		VERTEX = vec3((UV.x - 0.5) * TAU * r, (0.5 - UV.y) * PI * r, 0.0);
		NORMAL = vec3(0.0, 0.0, 1.0);
	}
}

// O valor entre o mês atual e o seguinte.
vec4 between_months(sampler2DArray maps, vec2 uv) {
	float count = float(textureSize(maps, 0).z);
	float m = mod(month, count);
	vec2 at = vec2(uv.x, clamp(uv.y, 0.0, 1.0));
	return mix(textureLod(maps, vec3(at, floor(m)), 0.0), textureLod(maps, vec3(at, mod(floor(m) + 1.0, count)), 0.0), fract(m));
}

vec3 sea_ice(vec3 col, vec2 uv, float h) {
	if (!ice_on || h >= 0.0) {
		return col;
	}
	return mix(col, vec3(0.78, 0.84, 0.88), 0.94 * between_months(ice_months, uv).r);
}

// Fundo das camadas de vento e correntes dos planetas gerados: claro, com faixas pela força do fluxo e a costa em linha.
// As linhas que correm por cima são outra malha (flow_lines.gdshader).
vec3 flow_background(vec2 uv, float h) {
	float speed = length((between_months(flow_map, uv).rg * 255.0 - 127.5) / 31.875);
	float s = clamp(speed * 1.3, 0.0, 3.0);
	float edge = max(fwidth(s), 0.001);
	float level = floor(s) + smoothstep(1.0 - edge, 1.0, fract(s));
	vec3 sea = mix(vec3(0.62, 0.71, 0.83), vec3(0.47, 0.57, 0.76), clamp(level / 3.0, 0.0, 1.0));
	vec3 ground = flow_land ? mix(sea, vec3(0.93, 0.96, 0.99), 0.3) : vec3(0.93, 0.96, 0.99);
	vec3 c = coast_sample(uv);
	float d = (c.x != 0.0 || c.y != 0.0) ? c.x : (h >= 0.0 ? 80.0 : -80.0);
	float km_px = max(c.z, 0.001);
	vec3 col = mix(sea, ground, smoothstep(-0.5 * km_px, 0.5 * km_px, d));
	return mix(col, vec3(0.29, 0.37, 0.48), 0.9 * (1.0 - smoothstep(0.5, 1.2, abs(d) / km_px)));
}

void fragment() {
	vec3 n = normalize(obj_pos);
	vec2 uv = globe_uv(n);
	vec2 uv_true = uv;  // as linhas dos rios não mudam de lugar na costa do 3D
	float h = height(uv);

	// O u salta de 1 para 0 na longitude 180°, e a derivada desse salto escolheria o mipmap mais grosso (uma costura).
	// Usa as derivadas da coordenada deslocada meia volta, que não salta ali (método de Tarini).
	vec2 dx = dFdx(uv), dy = dFdy(uv);
	vec2 uv_alt = vec2(fract(uv.x + 0.5), uv.y);
	vec2 dx_alt = dFdx(uv_alt), dy_alt = dFdy(uv_alt);
	// Relevo 3D: em costa baixa o terreno é quase o nível do mar, e vale o mapa como ele é (a mesma costa do 2D). Em paredão, a
	// parte da encosta que passa da linha do mapa ficaria pintada de mar: ali a cor é lida só dos pontos de terra em volta.
	// As derivadas acima são as do ponto de verdade.
	if (piece == 2.0 && mesh_metres * relief_3d > 1500.0) {
		vec2 size = vec2(textureSize(height_map, 0));
		vec2 p = uv * size - 0.5;
		float found = 0.0;
		// Primeiro os quatro pontos da altitude em volta; no pedaço grosso, se ali for tudo mar, os quatro vértices do triângulo.
		for (float s = 1.0; s <= chunk_step && found == 0.0; s *= max(chunk_step, 2.0)) {
			vec2 base = floor(p / s);
			vec2 f = p / s - base;
			vec2 sum = vec2(0.0);
			for (int i = 0; i < 4; i++) {
				vec2 k = vec2(float(i & 1), float(i >> 1));
				vec2 at = ((base + k) * s + 0.5) / size;
				vec2 w = mix(1.0 - f, f, k);
				float weight = height(at) >= 0.0 ? w.x * w.y + 1e-4 : 0.0;
				sum += at * weight;
				found += weight;
			}
			if (found > 0.0) {
				uv = sum / found;
			}
		}
		if (found == 0.0) {
			discard;  // só mar em volta: aparece a água
		}
		h = height(uv);
		n = vec3(cos((0.5 - uv.y) * PI) * sin((uv.x - 0.5) * TAU), sin((0.5 - uv.y) * PI), cos((0.5 - uv.y) * PI) * cos((uv.x - 0.5) * TAU));
	}
	if (abs(dx_alt.x) + abs(dy_alt.x) < abs(dx.x) + abs(dy.x)) {
		dx = dx_alt;
		dy = dy_alt;
	}
	vec4 lin = textureGrad(layer_linear, uv, dx, dy);
	// Categorias sem mipmap: a média de cores de identificadores vizinhos seria uma cor que não existe.
	vec3 col = nearest ? textureLod(layer_nearest, uv, 0.0).rgb : lin.rgb;
	vec3 geo_normal = NORMAL;
	float solid = 1.0;
	float detail_m = 0.0;
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
	if (mode == 1) {
		// Terra e água pela costa do mapa (a do político); a altitude só escolhe o tom.
		bool known;
		float land = coast_land(uv, known);
		float lake = smoothstep(0.3, 0.7, coast_sample(uv).y);
		col = !known ? altitude_color(h) : mix(mix(altitude_color(min(h, -1.0)), vec3(0.66, 0.66, 1.0), lake), altitude_color(max(h, 1.0)), land);
		col = pow(col, vec3(2.2)); // cores da legenda são sRGB; ALBEDO é linear
	} else if (mode == 2) {
		vec4 nat = lin;
		if (experimental) {
			float wet;
			col = satellite_surface(nat, n, uv, h, detail_m, wet);
			SPECULAR = 0.13 * wet;
			ROUGHNESS = mix(1.0, 0.58, wet);  // mar com ondas: um brilho largo e fraco, não um ponto branco
		} else {
		// natural.png: RGB = terra e gelo, A = superfície sólida. O resto é água: o mar pintado ao vivo pela altitude;
		// nos lagos acima do nível do mar a cor da água vem da imagem (doce ou salgada). O mar que o recorte leva sobre chão >= 0 continua mar.
		vec3 shore = coast_sample(uv);
		solid = coast_clip(uv, smoothstep(0.3, 0.7, nat.a));
		float lat = asin(clamp(n.y, -1.0, 1.0));
		vec3 water = h >= 0.0 && shore.y > 0.0 ? nat.rgb : pow(water_color(min(h, -30.0), lat), vec3(2.2));  // lago pintado: acima do mar, como água rasa
		// Detalhe fino na terra e no gelo: brilho e relevo que a imagem não tem (sintetizado, semente fixa).
		vec3 pos_m = n * RADIUS;
		float px_m = length(fwidth(pos_m));
		vec2 fd = fine_detail(pos_m, px_m);
		float rough = 0.35 + 0.65 * smoothstep(200.0, 2500.0, h); // montanha é mais áspera que planície
		// Para onde o terreno desce ali, pela altitude (uma amostra a um ponto da grade de cada lado).
		vec2 step_uv = 1.0 / vec2(textureSize(height_map, 0));
		float dx = max(textureLod(height_map, uv + vec2(step_uv.x, 0.0), 0.0).r, 0.0) - max(textureLod(height_map, uv - vec2(step_uv.x, 0.0), 0.0).r, 0.0);
		float dy = max(textureLod(height_map, uv + vec2(0.0, step_uv.y), 0.0).r, 0.0) - max(textureLod(height_map, uv - vec2(0.0, step_uv.y), 0.0).r, 0.0);
		vec3 east = normalize(vec3(n.z, 0.0, -n.x)), north = cross(n, east);
		vec2 cell_m = 6371000.0 * vec2(TAU * max(sqrt(1.0 - n.y * n.y), 0.05), PI) * step_uv;
		vec3 down = -east * dx / (2.0 * cell_m.x) + north * dy / (2.0 * cell_m.y);
		float relief_m, own;
		vec3 ground = ground_paint(nat.rgb, n, pos_m, px_m, h, down, relief_m, own);
		float far = smoothstep(80.0, 260.0, px_m);
		if (far > 0.0) {
			float river_km = satellite_rivers_on > 0.5 ? satellite_river_distance(uv, sqrt(max(0.0, 1.0 - n.y * n.y)))
					: rivers_on ? length(textureLod(river_offset, uv, 0.0).rg) : 1000.0;
			ground = mix(ground, far_paint(ground, pos_m, px_m, down, normalize(north - east), river_km, h), far);
		}
		col = ground * (1.0 + 0.22 * fd.x * solid * (1.0 - 0.7 * own));
		detail_m = (fd.y * rough * (1.0 - 0.7 * own) + relief_m) * solid;
		col = mix(water, col, solid);
		{
			// A altura da terra ali: a maior dos 4 pontos em volta (o do mar puxaria para baixo).
			ivec2 size = textureSize(height_map, 0), at = ivec2(floor(uv * vec2(size) - 0.5));
			float high = 0.0;
			for (int k = 0; k < 4; k++) {
				high = max(high, texelFetch(height_map, ivec2((at.x + (k & 1) + size.x) % size.x, clamp(at.y + (k >> 1), 0, size.y - 1)), 0).r);
			}
			float sand;
			col = beach_paint(col, shore, high, pos_m, lat, sand);
			detail_m *= 1.0 - 0.8 * sand;
		}
		// Rio: o vetor até a linha central, interpolado entre texels, dá a distância certa em qualquer ponto; a margem
		// fica nítida com 100 m ou 5 km de largura. Mais fino que um pixel da tela, vira um traço de 1 pixel com
		// opacidade = largura / pixel (de longe o rio quase some, como nas fotos da órbita).
		float river = 0.0;
		if (satellite_rivers_on > 0.5) {
			// Planeta gerado: os trechos da rede de verdade (cada ponto liga-se a quem o recebe), sem falha nem espinho.
			float ice;
			snow_tone(nat.rgb, ice);
			river = satellite_river(uv, sqrt(max(0.0, 1.0 - n.y * n.y)), max(px_m * 0.001, 1e-4), 0.0, 3.0) * solid * (1.0 - ice);
		} else if (rivers_on) {
			float dist_km = length(textureLod(river_offset, uv, 0.0).rg);
			float w_km = RIVER_W_MIN * pow(RIVER_W_MAX / RIVER_W_MIN, textureLod(river_width, uv, 0.0).r);
			float px_km = max(px_m * 0.001, 1e-4);
			float line_km = max(w_km, px_km);
			river = clamp((0.5 * line_km - dist_km) / px_km + 0.5, 0.0, 1.0) * min(1.0, w_km / px_km) * solid;
		}
		col = mix(col, pow(vec3(0.08, 0.17, 0.20), vec3(2.2)), river);
		detail_m *= 1.0 - river;
		// A água reflete o sol (o brilho que corre pelo oceano nas fotos da órbita); a terra não.
		float wet = max(1.0 - solid, river);
		SPECULAR = 0.13 * wet;
		ROUGHNESS = mix(1.0, 0.58, wet);
		}
		float snow;
		col = snow_tone(col, snow);
		detail_m *= 1.0 - 0.6 * snow;
		EMISSION = air_glow(dot(geo_normal, VIEW));
	}
	if (mode == 3) {
		vec2 tuv = vec2(uv.x, clamp(uv.y, 0.0, 1.0));
		float c = mix(textureLod(temp_jan, tuv, 0.0).r, textureLod(temp_jul, tuv, 0.0).r, season_july);
		col = textureLod(temp_ramp, vec2(clamp((c + 20.0) / 60.0, 0.0, 1.0), 0.5), 0.0).rgb;
	}
	// Camadas só de terra: os pixels da imagem viram a mesma costa dos outros mapas. Onde é água, a cor de "sem dado"; onde é terra e a
	// imagem está vazia, o dado do ponto de terra mais perto.
	if (mode == 0 && land_only && !flow_on) {
		vec3 c = coast_sample(uv);
		if ((c.x != 0.0 || c.y != 0.0) && abs(c.x) < 25.0) {
			vec3 none = textureLod(layer_nearest, sea_uv, 0.0).rgb;
			float land = smoothstep(-0.5 * c.z, 0.5 * c.z, c.x);
			vec3 ground = col;
			if (land > 0.0 && distance(textureLod(layer_nearest, uv, 0.0).rgb, none) < 0.02) {
				vec2 px = 1.0 / vec2(textureSize(layer_nearest, 0));
				for (int k = 0; k < 24; k++) {
					float a = float(k % 8) * 0.785398;
					vec3 t = textureLod(layer_nearest, uv + vec2(cos(a), sin(a)) * px * float(1 + k / 8), 0.0).rgb;
					if (distance(t, none) >= 0.02) {
						ground = t;
						break;
					}
				}
			}
			col = mix(none, ground, land);
		}
	}
	// A costa editada nos mapas que vêm de imagem (o Gleba não sabe dela). Onde a água mudou, a linha terra × água é a costa suavizada
	// (a mesma do mapa político, não os pixels de 10 km); a água nova vai pela profundidade e a terra nova, no satélite, numa cor de terra
	// pela altitude e latitude, e nos mapas de dados num tom neutro (sem dado). A área editada se funde ao resto em vez de terminar em degrau.
	if (mode == 0 || mode == 2 || mode == 3) {
		vec2 cuv = vec2(uv.x, clamp(uv.y, 0.0, 1.0));
		float changed = clamp(textureLod(coast_change_soft, cuv, 1.0).r * 2.5, 0.0, 1.0);
		if (changed > 0.001) {
			float lat = asin(clamp(n.y, -1.0, 1.0));
			bool known;
			float land = coast_land(uv, known);
			if (!known) {
				land = textureLod(coast_change, cuv, 0.0).r > 0.75 ? 1.0 : 0.0;
			}
			vec3 water = pow(water_color(min(h, -30.0), lat), vec3(2.2));  // lago pintado: acima do mar, como água rasa
			vec3 ground = vec3(0.58, 0.54, 0.42);
			if (mode == 2) {
				ground = mix(vec3(0.31, 0.35, 0.19), vec3(0.47, 0.43, 0.35), smoothstep(300.0, 2500.0, h));
				ground = mix(ground, vec3(0.86, 0.88, 0.91), max(smoothstep(62.0, 72.0, abs(degrees(lat))), smoothstep(4200.0, 5200.0, h)));
			}
			col = mix(col, mix(water, pow(ground, vec3(2.2)), land), changed);
		}
	}
	if (monthly_on && mode == 0) {
		col = between_months(layer_months, uv).rgb;
	}
	if (mode != 4 && !flow_on) {
		col = sea_ice(col, uv, h);
	}
	// A linha da costa dos mapas de dados: a mesma do político (no satélite não vai linha).
	if ((mode == 0 || mode == 1 || mode == 3) && !flow_on) {
		vec3 c = coast_sample(uv);
		if (c.x != 0.0 || c.y != 0.0) {
			col = mix(col, vec3(0.012, 0.015, 0.018), 0.85 * (1.0 - 0.6 * smoothstep(4.0, 25.0, c.z)) * (1.0 - smoothstep(0.45, 1.0, abs(c.x) / c.z)));
		}
	}
	if (flow_on && mode == 0) {
		// Cor de mapa, sem o sol: como a do político.
		vec3 m = river_highlight(uv_true, sea_ice(flow_background(uv, h), uv, h), vec3(0.20, 0.45, 0.75));
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		EMISSION = pow(m, vec3(2.2));
	} else if (mode == 4) {
		// Cor pronta, com a luz de mapa já dentro: vai na emissão, sem o sol (só um leve escurecer na borda do disco).
		float r = terrain_river_at(uv);
		vec3 m = mix(political_style(n, uv, h, FRAGCOORD.xy), vec3(0.478, 0.663, 0.714), smoothstep(0.12, 0.35, r));
		m = river_highlight(uv_true, sea_ice(m, uv, h), vec3(0.05, 0.40, 0.90));
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		EMISSION = brush_preview(n, pow(m, vec3(2.2))) * mix(0.8, 1.0, clamp(dot(NORMAL, VIEW), 0.0, 1.0));
	} else {
		ALBEDO = col;
		ALBEDO = river_paint(uv, ALBEDO);
		ALBEDO = river_highlight(uv_true, ALBEDO, pow(vec3(0.05, 0.40, 0.90), vec3(2.2)));
		ALBEDO = political_paint(uv, ALBEDO);
		ALBEDO = brush_preview(n, ALBEDO);
		NORMAL = relief_normal(n, uv, h, NORMAL, VIEW_MATRIX * MODEL_MATRIX);
		if (mode == 2) {
			NORMAL = bump(NORMAL, VERTEX, detail_m * relief * 1e-6);
		}
	}
	if (show_mesh && piece > 0.5) {
		// Os três lados de cada triângulo: coluna, linha e diagonal. Onde a malha fica miúda demais na tela, as linhas viram um véu leve.
		vec3 side = vec3(mesh_cell, mesh_cell.x + mesh_cell.y);
		vec3 width = max(fwidth(side), vec3(1e-6));
		vec3 line = (1.0 - smoothstep(0.4, 1.2, abs(fract(side + 0.5) - 0.5) / width)) * (1.0 - 0.85 * smoothstep(0.12, 0.45, width));
		float on = max(line.x, max(line.y, line.z));
		// Laranja: 10 km (ou 5); amarelo: o dobro; verde: 4 vezes; preto: 8 vezes ou mais. O mar em azul.
		float level = log(chunk_step * 4096.0 / float(textureSize(height_map, 0).x)) / log(2.0);
		vec3 color = level < 0.5 ? vec3(1.0, 0.25, 0.02) : (level < 1.5 ? vec3(0.9, 0.65, 0.0) : (level < 2.5 ? vec3(0.05, 0.6, 0.1) : vec3(0.02)));
		if (piece == 1.0) {
			color = vec3(0.02, 0.05, 0.30);
		}
		ALBEDO = mix(ALBEDO, vec3(0.0), on);
		EMISSION = mix(EMISSION, color, on);
	}
}
