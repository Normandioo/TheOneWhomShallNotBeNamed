shader_type spatial;
render_mode unshaded, depth_draw_never, blend_mix;

// Uma linha fina por caminho (FlowLines.cs); o trecho aceso corre do começo ao fim, com a cauda sumindo.
uniform float flat_map = 0.0;
uniform float radius = 1.0;
uniform float relief_3d = 0.0;
uniform sampler2D height_map : filter_linear, repeat_enable;

void vertex() {
	vec3 p = VERTEX;
	if (flat_map > 0.5) {
		VERTEX = vec3(atan(p.x, p.z), asin(clamp(p.y, -1.0, 1.0)), 0.002) * radius;
	} else {
		vec2 at = vec2(atan(p.x, p.z) / TAU + 0.5, 0.5 - asin(clamp(p.y, -1.0, 1.0)) / PI);
		float lift = max(textureLod(height_map, at, 1.0).r, 0.0) * relief_3d / 6371000.0;
		VERTEX = p * radius * (1.0008 + lift);
	}
}

void fragment() {
	float head = fract(TIME * 0.3 + UV.y) * 1.8;  // passa do fim: uma pausa entre uma volta e outra
	float behind = head - UV.x;
	float glow = behind >= 0.0 ? max(1.0 - behind / 0.8, 0.0) : 0.0;
	ALBEDO = COLOR.rgb;
	ALPHA = glow * smoothstep(0.0, 0.15, UV.x) * 0.85;
}
