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
