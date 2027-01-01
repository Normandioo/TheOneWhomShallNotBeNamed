// Cor natural: água do mar pela profundidade e grão fino sintetizado, comuns ao globo (globe.gdshader) e aos
// blocos de perto (globe_tile.gdshader, bloco "natural").

// Água do mar pela profundidade (h < 0), como nas fotos da órbita: azul-escuro quase sem saturação, que clareia sem degrau até a costa.
// Só a lâmina rasa dos mares quentes fica turquesa. `lat` em radianos.
vec3 water_color(float h, float lat) {
	float d = max(-h, 0.0);
	float warm = smoothstep(0.75, 0.35, abs(lat));
	vec3 deep = mix(vec3(0.066, 0.165, 0.262), vec3(0.042, 0.112, 0.205), smoothstep(1200.0, 6000.0, d));
	vec3 shelf = mix(vec3(0.105, 0.235, 0.305), vec3(0.090, 0.270, 0.340), warm);
	vec3 shore = mix(vec3(0.150, 0.270, 0.300), vec3(0.160, 0.400, 0.410), warm);
	return mix(mix(deep, shelf, 0.85 * exp(-d / 700.0)), shore, 0.6 * exp(-d / 45.0));
}

// A neve da imagem é quase branca: com a luz por cima ela estoura e esconde o relevo. Aqui ela baixa até as sombras aparecerem.
// Devolve também em `snow` o quanto a cor é de neve (0..1).
vec3 snow_tone(vec3 linear_color, out float snow) {
	snow = smoothstep(0.42, 0.72, min(linear_color.r, min(linear_color.g, linear_color.b)));
	return linear_color * mix(vec3(1.0), vec3(0.60, 0.63, 0.67), snow);
}

// O ar entre a câmera e o chão: some no centro do disco e azula de leve perto da borda.
vec3 air_glow(float facing) {
	return vec3(0.060, 0.115, 0.215) * pow(1.0 - clamp(facing, 0.0, 1.0), 3.0);
}

// Detalhe abaixo do pixel da imagem até 50 m: oitavas que só entram quando cabem em ~3 pixels da tela,
// para não cintilar de longe. `pos_m` = posição na esfera em metros; `px_m` = metros por pixel da tela.
// Devolve x = variação de brilho (-1..1), y = deslocamento em metros (para o relevo fino).
vec2 fine_detail(vec3 pos_m, float px_m) {
	float wl = 6400.0;
	float amp = 1.0;
	vec2 acc = vec2(0.0);
	for (int o = 0; o < 8; o++) {
		float fade = clamp(wl / (3.0 * px_m) - 1.0, 0.0, 1.0);
		if (fade <= 0.0) {
			break;
		}
		float v = vnoise(pos_m / wl + float(o) * 17.31);
		acc += fade * vec2(amp * v, v * wl * 0.03);
		wl *= 0.5;
		amp *= 0.7;
	}
	return acc * vec2(0.45, 1.0);
}

// Normal entortada por um deslocamento `d` (mesma unidade de `pos`), pelas derivadas da tela (Mikkelsen 2010).
vec3 bump(vec3 N, vec3 pos, float d) {
	vec3 dpdx = dFdx(pos);
	vec3 dpdy = dFdy(pos);
	vec3 r1 = cross(dpdy, N);
	vec3 r2 = cross(N, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dFdx(d) * r1 + dFdy(d) * r2);
	return normalize(abs(det) * N - grad);
}

// A praia vista de perto, desenhada por cima da imagem a partir da distância à costa: água rasa turquesa, espuma e areia (ou rocha onde a
// costa é alta). Só enfeite: não muda a costa nem os dados. As larguras são maiores que as de verdade, para aparecerem no zoom máximo.
// `shore` = coast_sample: x = km até a costa (+ terra), y = lago, z = km por pixel. `high` = altura da terra ali (m). `sand` devolve quanto é areia.
vec3 beach_paint(vec3 col, vec3 shore, float high, vec3 pos_m, float lat, out float sand) {
	sand = 0.0;
	float d = shore.x, px = max(shore.z, 0.001);
	float zoom = 1.0 - smoothstep(0.5, 1.6, px);
	if (zoom <= 0.0 || shore.y > 0.05 || abs(d) > 8.0 || (d == 0.0 && shore.y == 0.0)) {
		return col;
	}
	float broad = vnoise(pos_m / 4000.0), small = vnoise(pos_m / 700.0), fine = vnoise(pos_m / 180.0);
	float warm = smoothstep(1.05, 0.55, abs(lat)), ice = smoothstep(1.05, 1.2, abs(lat));
	float land = smoothstep(-px, px, d);
	// Água rasa: clareia para a costa, em manchas.
	float reach = 1.4 * (1.0 + 0.6 * broad);
	vec3 shallow = pow(mix(vec3(0.13, 0.36, 0.40), vec3(0.14, 0.53, 0.53), warm), vec3(2.2));
	vec3 very = pow(mix(vec3(0.32, 0.50, 0.50), vec3(0.45, 0.72, 0.65), warm), vec3(2.2));
	float near = exp(min(d, 0.0) / reach), edge = exp(min(d, 0.0) / 0.25);
	vec3 water = mix(col, shallow * (1.0 + 0.10 * small), 0.85 * near * (1.0 - ice));
	water = mix(water, very, 0.8 * edge * (1.0 - ice));
	col = mix(col, water, (1.0 - land) * zoom);
	// Areia em costa baixa, com a largura variando; em costa alta, uma beirada de rocha.
	float low = 1.0 - smoothstep(30.0, 250.0, high);
	float width = mix(0.07, 0.30 * max(1.0 + 0.9 * broad + 0.3 * small, 0.15), low);
	float strip = land * (1.0 - smoothstep(width - px, width + px, d)) * zoom * (1.0 - ice);
	vec3 tone = mix(vec3(0.42, 0.40, 0.36), mix(vec3(0.70, 0.64, 0.50), vec3(0.85, 0.77, 0.58), warm), low);
	col = mix(col, pow(tone * (1.0 + 0.10 * fine + 0.06 * small), vec3(2.2)), strip);
	sand = strip;
	// Espuma: a arrebentação na beira e uma segunda onda, quebrada, um pouco para dentro do mar.
	float line = max(0.035 * (1.0 + 0.8 * small), px);
	float surf = (1.0 - smoothstep(0.5 * line, line, abs(d + 0.6 * line))) * min(1.0, 0.07 / px);
	float wave = (1.0 - smoothstep(0.3 * line, line, abs(d + 0.22 + 0.04 * fine))) * smoothstep(0.0, 0.45, small + 0.5 * broad) * min(1.0, 0.04 / px);
	return mix(col, pow(vec3(0.90, 0.94, 0.95), vec3(2.2)), clamp(surf * (0.75 + 0.25 * fine) + 0.7 * wave, 0.0, 1.0) * zoom * (1.0 - 0.5 * ice));
}

// O chão por tipo de terreno, inventado por cima da imagem quando o zoom é grande: mata, campo, areia, neve e rocha. O tipo sai da cor.
// Distâncias em metros; `px_m` = metros por pixel da tela. Cada desenho só entra quando cabe em alguns pixels, para não cintilar.

// Ruído em 4 oitavas (-1..1, quase sempre perto de 0); a oitava menor que 3 pixels da tela não entra.
float patches(vec3 pos_m, float wl, float px_m) {
	float sum = 0.0, amp = 0.55;
	for (int o = 0; o < 4; o++) {
		float fade = clamp(wl / (3.0 * px_m) - 1.0, 0.0, 1.0);
		if (fade <= 0.0) {
			break;
		}
		sum += fade * amp * vnoise(pos_m / wl + float(o) * 19.7);
		wl *= 0.45;
		amp *= 0.6;
	}
	return sum;
}

// Grão de duas oitavas: x = o valor ali, y = o valor um passo na direção do sol (`toward`), para a sombra. `wl` = o tamanho do grão.
vec2 grain2(vec3 pos_m, vec3 toward, float wl, float px_m) {
	vec2 sum = vec2(0.0);
	for (int o = 0; o < 2; o++) {
		float weight = clamp(wl / (2.0 * px_m) - 1.0, 0.0, 1.0) * (o == 0 ? 0.6 : 0.5);
		if (weight > 0.0) {
			sum += weight * vec2(vnoise(pos_m / wl + float(o) * 31.0), vnoise((pos_m + toward) / wl + float(o) * 31.0));
		}
		wl *= 0.45;
	}
	return sum;
}

// Ravinas: riscos que descem a encosta. Cada célula tem uma onda que varia na direção `across` (de través à ladeira); a soma das vizinhas,
// cada uma pesada pela distância, emenda sem costura. Devolve -1 (fundo da ravina) a 1 (crista).
float gullies(vec3 p, vec3 across) {
	ivec3 base = ivec3(floor(p - 0.5));
	float sum = 0.0, total = 0.0;
	for (int k = 0; k < 8; k++) {
		ivec3 c = base + ivec3(k & 1, (k >> 1) & 1, k >> 2);
		vec3 d = p - (vec3(c) + 0.2 + 0.6 * vec3(hash3(c + 5), hash3(c + 29), hash3(c + 61)));
		float w = max(1.0 - dot(d, d) * 1.6, 0.0);  // some antes de a célula sair das 8, sem emenda
		w *= w;
		// fundo estreito e fundo, crista larga; cada célula com o seu passo
		sum += w * (2.0 * pow(abs(sin(PI * ((1.0 + 0.5 * hash3(c + 97)) * dot(d, across) + hash3(c + 131)))), 0.8) - 1.1);
		total += w;
	}
	return sum / (total + 0.04);
}

// `col` = a cor da imagem (linear); `down` = para onde a ladeira desce (vetor no plano do chão; o tamanho é a inclinação, m/m).
// Muda a cor e devolve em `relief_m` o relevo fino (m) e em `own` o quanto o desenho próprio substitui o ruído comum.
vec3 ground_paint(vec3 col, vec3 n, vec3 pos_m, float px_m, float h, vec3 down, out float relief_m, out float own) {
	relief_m = 0.0;
	own = 0.0;
	float near = 1.0 - smoothstep(90.0, 220.0, px_m);
	if (near <= 0.0) {
		return col;
	}
	vec3 east = normalize(vec3(n.z, 0.0, -n.x)), north = cross(n, east);
	vec3 sun = normalize(north - east);  // a sombra cai para o sudeste, como o relevo sombreado
	vec3 toward = sun * max(70.0, 1.5 * px_m);  // um passo para o lado do sol
	// Floresta: verde escuro.
	float forest = smoothstep(1.05, 1.35, col.g / max(col.r, 0.001)) * (1.0 - smoothstep(0.07, 0.14, col.g)) * near;
	if (forest > 0.0) {
		// Vista de avião, a mata não tem bolas: é um grão fino sobre talhões irregulares, com clareiras e brejos.
		vec3 bent = pos_m + 500.0 * vec3(vnoise(pos_m / 1300.0), vnoise(pos_m / 1300.0 + 11.0), vnoise(pos_m / 1300.0 + 23.0));
		float young = smoothstep(0.08, 0.16, patches(bent, 3400.0, px_m));           // mata mais nova ou de folha larga
		float dense = smoothstep(0.05, 0.20, patches(bent + 7000.0, 1900.0, px_m));  // conífera fechada
		float open = smoothstep(0.28, 0.44, patches(bent + 15000.0, 1100.0, px_m) + 0.12 * vnoise(pos_m / 190.0));  // clareira e brejo
		vec3 wood = col * (0.92 + 0.35 * patches(pos_m, 5200.0, px_m));
		wood = mix(wood, wood * vec3(1.45, 1.30, 0.85), young);
		wood = mix(wood, wood * vec3(0.55, 0.66, 0.78), dense);
		// Grão: cada copa é pouco mais que um pixel; o escuro é a sombra entre elas.
		vec2 canopy = grain2(pos_m, toward, 170.0, px_m);
		float grain = canopy.x, ahead = canopy.y;
		wood *= 1.0 + 0.85 * grain + 0.25 * min(grain, 0.0);
		vec3 bog = vec3(dot(col, vec3(0.3, 0.55, 0.15))) * vec3(1.40, 1.45, 0.80) * (1.0 + 0.7 * grain + 0.25 * vnoise(pos_m / 420.0));
		wood *= 1.0 - 0.75 * clamp(ahead - grain, 0.0, 0.6);  // sombra das copas
		// Volume: as copas, a mata fechada mais alta e a clareira mais baixa. A luz do relevo desenha as bordas.
		relief_m += (22.0 * grain + 9.0 * dense + 8.0 * (1.0 - open)) * forest;
		col = mix(col, mix(wood, bog, 0.75 * open), forest);
		own = forest;
	}
	float snow = smoothstep(0.35, 0.60, min(col.r, min(col.g, col.b))) * near;
	float sand = smoothstep(1.18, 1.36, col.r / max(col.g, 0.001)) * smoothstep(0.12, 0.18, dot(col, vec3(0.3, 0.55, 0.15))) * (1.0 - snow) * near;
	float grass = max(near - forest - snow - sand, 0.0);
	// Campo, estepe e tundra: manchas suaves de tons e moitas soltas com sombra.
	if (grass > 0.01) {
		vec3 bent = pos_m + 500.0 * vec3(vnoise(pos_m / 1300.0), vnoise(pos_m / 1300.0 + 11.0), vnoise(pos_m / 1300.0 + 23.0));
		float lush = patches(bent + 3000.0, 2600.0, px_m), dry = smoothstep(0.06, 0.20, patches(bent + 9000.0, 1500.0, px_m));
		vec3 field = col * (1.0 + 0.30 * lush);
		field = mix(field, field * vec3(1.22, 1.10, 0.88), 0.8 * dry);
		field = mix(field, field * vec3(0.84, 0.96, 0.86), smoothstep(0.02, 0.28, -lush));
		vec2 bush = grain2(pos_m, toward, 150.0, px_m);
		float cover = smoothstep(0.0, 0.25, patches(bent + 21000.0, 2100.0, px_m));  // onde há moitas
		float clump = smoothstep(0.12, 0.42, bush.x);
		field *= 1.0 + 0.30 * bush.x - 0.55 * clump * cover - 0.45 * clamp(bush.y - bush.x, 0.0, 0.6) * (0.4 + cover);
		col = mix(col, field, grass);
		relief_m += (12.0 * bush.x + 18.0 * clump * cover) * grass;
		own = max(own, grass);
	}
	// Areia: dunas de cristas longas e sinuosas, com o lado do vento suave e o outro íngreme e na sombra; entre os campos, chão pedregoso.
	if (sand > 0.01) {
		float field = smoothstep(-0.12, 0.12, patches(pos_m + 4000.0, 9000.0, px_m));
		float shade = 0.0, height = 0.0, wl = 850.0;
		for (int o = 0; o < 2; o++) {
			float fade = clamp(wl / (8.0 * px_m) - 1.0, 0.0, 1.0) * field;
			if (fade > 0.0) {
				float seed = float(o) * 41.0;
				// As fileiras seguem os paralelos, entortadas pelo ruído; onde ele aperta, duas cristas se juntam.
				float phase = pos_m.y / wl + 2.2 * vnoise(pos_m / 9000.0 + seed) + 0.75 * vnoise(pos_m / (wl * 3.0) + seed + 7.0) + 0.12 * vnoise(pos_m / (wl * 0.8) + seed + 29.0);
				float t = fract(phase);
				float size = smoothstep(-0.60, -0.05, vnoise(pos_m / (wl * 2.2) + seed + 13.0));  // cristas nascem e somem
				float soft = max(px_m / wl, 0.02);
				float slip = smoothstep(0.66 - soft, 0.66 + soft, t) * (1.0 - smoothstep(0.82, 1.0, t));
				float rise = t < 0.66 ? t / 0.66 : 1.0 - (t - 0.66) / 0.34;
				float amp = fade * size * (o == 0 ? 1.0 : 0.14);
				shade += amp * (0.30 * (smoothstep(0.15, 0.66, t) * (1.0 - step(0.66, t)) - 0.4) - 0.34 * slip);
				height += amp * rise * rise * wl * 0.045;
			}
			wl *= 0.27;
		}
		vec2 stones = grain2(pos_m, toward, 120.0, px_m);
		float tint = patches(pos_m, 3800.0, px_m);
		vec3 dunes = col * (1.04 + 0.22 * tint + 0.05 * stones.x + shade);
		vec3 flats = col * (0.90 + 0.40 * patches(pos_m + 800.0, 1600.0, px_m) + 0.14 * stones.x - 0.20 * clamp(stones.y - stones.x, 0.0, 0.5));
		col = mix(col, mix(flats, dunes, field), sand);
		relief_m += (height + 6.0 * stones.x * (1.0 - field)) * sand;
		own = max(own, sand);
	}
	// Neve: montes alongados pelo vento, com sombra azulada.
	if (snow > 0.01) {
		vec3 bend = 700.0 * vec3(vnoise(pos_m / 2100.0), vnoise(pos_m / 2100.0 + 37.0), vnoise(pos_m / 2100.0 + 53.0));
		float drift = gullies((pos_m + bend) / 1500.0, normalize(north - 0.4 * east)) * clamp(1500.0 / (8.0 * px_m) - 1.0, 0.0, 1.0);
		float soft = patches(pos_m + bend, 2400.0, px_m);
		vec3 ice = col * (1.0 + 0.10 * soft + 0.05 * drift);
		ice = mix(ice, ice * vec3(0.72, 0.84, 1.0), clamp(-2.0 * soft - 0.3 * drift, 0.0, 1.0));
		col = mix(col, ice, snow);
		vec2 powder = grain2(pos_m, toward, 160.0, px_m);
		relief_m += (20.0 * drift + 45.0 * soft + 5.0 * powder.x) * snow;
		own = max(own, snow);
	}
	// Montanha: ravinas descendo a encosta e rocha nas cristas.
	float steep = length(down);
	float rock = smoothstep(0.015, 0.07, steep) * smoothstep(250.0, 1100.0, h) * near * (1.0 - 0.6 * forest);
	if (rock > 0.0) {
		vec3 fall = down / steep, across = normalize(cross(n, fall));
		vec3 bend = 1500.0 * vec3(vnoise(pos_m / 4100.0), vnoise(pos_m / 4100.0 + 37.0), vnoise(pos_m / 4100.0 + 53.0))
			+ 260.0 * vec3(vnoise(pos_m / 900.0 + 5.0), vnoise(pos_m / 900.0 + 41.0), vnoise(pos_m / 900.0 + 67.0));
		float g = 0.0, amp = 1.0, wl = 5200.0;
		for (int o = 0; o < 4; o++) {
			float fade = clamp(wl / (8.0 * px_m) - 1.0, 0.0, 1.0);
			if (fade > 0.0) {
				// Os riscos finos saem de lado, como afluentes, para um lado ou o outro conforme o lugar.
				float side = o == 0 ? 0.0 : clamp(3.0 * vnoise(pos_m / (wl * 2.5) + float(o) * 13.0), -1.0, 1.0) * 1.1;
				float w = gullies((pos_m + bend) / wl + float(o) * 3.7, normalize(across + side * fall));
				g += fade * amp * w;
				relief_m += fade * amp * w * wl * 0.026 * rock;
			}
			wl *= 0.5;
			amp *= 0.65;
		}
		g *= 0.7 + 0.5 * vnoise(pos_m / 6000.0 + 2.0);  // trechos mais e menos recortados
		float ridge = smoothstep(0.1, 0.9, g), gully = smoothstep(0.1, 0.9, -g);
		vec3 stone = vec3(dot(col, vec3(0.3, 0.55, 0.15))) * vec3(1.35, 1.28, 1.18);
		col = mix(col, stone, 0.65 * ridge * rock);
		col *= 1.0 - 0.45 * gully * rock;
		vec2 grit = grain2(pos_m, toward, 140.0, px_m);  // pedras soltas
		col *= 1.0 + (0.25 * grit.x - 0.45 * clamp(grit.y - grit.x, 0.0, 0.5)) * rock;
		relief_m += 10.0 * grit.x * rock;
		own = max(own, 0.35 * rock);
	}
	return col;
}

// O chão visto de longe: a imagem sozinha é lisa. Manchas de tons em várias escalas, o relevo sombreado e o verde que acompanha os rios.
// `down` = a ladeira (como em ground_paint), `sun` = de onde vem a luz, `river_km` = distância até o rio mais perto (grande se não há).
vec3 far_paint(vec3 col, vec3 pos_m, float px_m, vec3 down, vec3 sun, float river_km, float high) {
	float snow = smoothstep(0.35, 0.60, min(col.r, min(col.g, col.b)));
	vec3 bent = pos_m + 60000.0 * vec3(vnoise(pos_m / 170000.0), vnoise(pos_m / 170000.0 + 11.0), vnoise(pos_m / 170000.0 + 23.0));
	float broad = patches(bent, 260000.0, px_m), local = patches(bent + 500000.0, 55000.0, px_m);
	float soil = smoothstep(0.02, 0.24, patches(bent + 900000.0, 120000.0, px_m));  // solo aparecendo
	col *= 1.0 + (0.24 * broad + 0.20 * local) * (1.0 - 0.8 * snow);
	col = mix(col, col * vec3(1.22, 1.06, 0.88), 0.6 * soil * (1.0 - snow));
	col = mix(col, col * vec3(0.84, 0.96, 0.86), smoothstep(0.02, 0.30, -broad - local) * (1.0 - snow));
	// Verde ao longo dos rios, mais forte onde o entorno é seco.
	float dry = smoothstep(0.75, 1.05, col.r / max(col.g, 0.001));
	float ragged = river_km + 6.0 * vnoise(pos_m / 9000.0) + 3.5 * vnoise(pos_m / 3200.0 + 5.0);  // a margem verde não acompanha o rio como um tubo
	float bank = (1.0 - smoothstep(1.0, 12.0 + 18.0 * clamp(local + 0.25, 0.0, 0.45), ragged)) * (1.0 - smoothstep(9000.0, 22000.0, px_m));
	bank *= clamp(0.75 + 1.4 * patches(pos_m + 300000.0, 24000.0, px_m), 0.15, 1.0) * dry * (1.0 - snow) * (1.0 - smoothstep(1200.0, 2500.0, high));
	col = mix(col, vec3(0.038, 0.066, 0.018), 0.62 * bank);
	// Relevo: a encosta virada para a luz clareia, a outra escurece.
	float lit = clamp(dot(down, sun) * 22.0, -0.40, 0.30);
	return col * (1.0 + lit);
}
