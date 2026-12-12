shader_type spatial;
// Physically shaded instrument panel shader with glass gauge apertures and calibrated backlighting.

uniform sampler2D panel_tex : source_color, filter_linear;
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform float daylight : hint_range(0.0, 1.0) = 1.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float rect_mask(vec2 px, vec2 pos, vec2 size) {
	vec2 d = abs(px - (pos + size * 0.5)) - size * 0.5;
	float dist = max(d.x, d.y);
	return 1.0 - smoothstep(-1.5, 1.5, dist);
}

float circle_mask(vec2 px, vec2 center, float radius, out float edge_norm) {
	float d = length(px - center);
	edge_norm = clamp(d / radius, 0.0, 1.0);
	return 1.0 - smoothstep(radius - 1.5, radius + 1.5, d);
}

void fragment() {
	vec4 tex = texture(panel_tex, UV);
	vec2 panel_size = vec2(1120.0, 520.0);
	vec2 px = UV * panel_size;

	// Circular gauge glass apertures matching CockpitInstruments layout.
	float e0 = 1.0;
	float e1 = 1.0;
	float e2 = 1.0;
	float e3 = 1.0;
	float c0 = circle_mask(px, vec2(163.0, 258.0), 92.4, e0);
	float c1 = circle_mask(px, vec2(418.0, 258.0), 92.4, e1);
	float c2 = circle_mask(px, vec2(673.0, 258.0), 92.4, e2);
	float c3 = circle_mask(px, vec2(946.0, 254.0), 94.0, e3);
	float dial_glass = max(max(c0, c1), max(c2, c3));
	float dial_edge = max(max(c0 * e0, c1 * e1), max(c2 * e2, c3 * e3));

	// Top 3 digital avionics readout screen glass masks.
	float r0 = rect_mask(px, vec2(107.0, 30.0), vec2(228.0, 74.0));
	float r1 = rect_mask(px, vec2(377.0, 30.0), vec2(310.0, 74.0));
	float r2 = rect_mask(px, vec2(729.0, 30.0), vec2(284.0, 74.0));
	float lcd_glass = max(r0, max(r1, r2));

	float glass_mask = max(dial_glass, lcd_glass);

	// Powder-coat metal micro-grain on exposed faceplate outside glass.
	float grain = noise2d(px * 0.42);
	float gx = noise2d((px + vec2(1.0, 0.0)) * 0.42);
	float gy = noise2d((px + vec2(0.0, 1.0)) * 0.42);
	vec3 metal_nrm_offset = (VIEW_MATRIX * (MODEL_MATRIX * vec4(gx - grain, grain - gy, 0.0, 0.0))).xyz;

	// Glareshield overhang AO along top edge.
	float overhang_ao = mix(0.68, 1.0, smoothstep(0.0, 0.14, UV.y));

	// Subtle glass inner bezel vignette & grazing sky reflection.
	float dial_vignette = mix(1.0, 0.82, pow(dial_edge, 3.0) * dial_glass);
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, 3.2) * 0.16 * (0.35 + 0.65 * daylight);
	vec3 glass_glint = vec3(0.48, 0.66, 0.78) * fresnel * glass_mask;

	vec3 base_rgb = tex.rgb * overhang_ao * dial_vignette;
	// Modulate matte metal faceplate subtly with powder-coat stipple.
	base_rgb *= mix(0.95 + grain * 0.10, 1.0, glass_mask);
	ALBEDO = base_rgb + glass_glint;

	ROUGHNESS = mix(0.64, 0.18, glass_mask);
	METALLIC = mix(0.24, 0.04, glass_mask);
	SPECULAR = mix(0.45, 0.55, glass_mask);

	// Apply subtle tactile normal grain only on the powder-coated metal faceplate.
	NORMAL = normalize(NORMAL - clamp(metal_nrm_offset * 0.12 * (1.0 - glass_mask), vec3(-0.2), vec3(0.2)));

	// Calibrated backlit emission: suppress dark faceplate pixels, illuminate graphics & LCDs.
	float max_c = max(tex.r, max(tex.g, tex.b));
	float min_c = min(tex.r, min(tex.g, tex.b));
	float sat = (max_c - min_c) / max(max_c, 0.001);
	float bright_mask = smoothstep(0.09, 0.22, max_c);
	float self_lit = clamp(lcd_glass + c3 * 0.55 + sat * 0.85, 0.0, 1.0);

	float day_floor = mix(0.32, 0.56, self_lit);
	float night_boost = mix(0.88, 1.18, self_lit);
	float glow_gain = mix(day_floor, night_boost, night);

	EMISSION = tex.rgb * bright_mask * glow_gain * mix(0.85, 1.0, glass_mask);
}
