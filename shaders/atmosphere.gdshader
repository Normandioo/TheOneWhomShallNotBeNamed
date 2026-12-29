shader_type spatial;
render_mode unshaded, blend_add, cull_front, depth_draw_never, shadows_disabled;

// O ar em volta do planeta, no satélite: uma casca um pouco maior que o globo. Brilha pelo ponto mais baixo por onde o raio da vista
// passa: um anel fino que some para fora, visto de longe, e o céu por cima do horizonte, visto de perto.

uniform float radius = 6.371;       // do globo, na cena
uniform float thickness = 0.011;    // em raios: a altura em que o brilho cai a um terço

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 eye = CAMERA_POSITION_WORLD;
	vec3 dir = normalize(world_pos - eye);
	float lowest = length(eye + dir * max(-dot(eye, dir), 0.0));
	float altitude = max(lowest / radius - 1.0, 0.0) / thickness;
	float edge = 1.0 - smoothstep(0.75, 1.0, (lowest / radius - 1.0) / 0.06);  // a casca acaba em 1,06 raio
	ALBEDO = mix(vec3(0.040, 0.110, 0.300), vec3(0.110, 0.215, 0.360), exp(-altitude * 1.6)) * exp(-altitude) * edge;
}
