shader_type spatial;
// Triplanar object-space procedural PBR material for cockpit 3D hardware.
// surface_mode:
//   0 = powder-coated / wrinkle aviation aluminum
//   1 = pebbled anti-glare leather / vinyl
//   2 = brushed machined metal
//   3 = knurled / ribbed elastomer rubber

uniform vec4 base_color : source_color = vec4(0.14, 0.16, 0.18, 1.0);
uniform vec4 secondary_color : source_color = vec4(0.19, 0.22, 0.24, 1.0);
uniform float metallic_val : hint_range(0.0, 1.0) = 0.25;
uniform float roughness_val : hint_range(0.05, 1.0) = 0.65;
uniform float grain_scale = 85.0;
uniform float bump_strength : hint_range(0.0, 0.45) = 0.14;
uniform int surface_mode = 0;
uniform bool use_vertex_color = false;

varying vec3 local_pos;
varying vec3 local_nrm;

void vertex() {
	local_pos = VERTEX;
	local_nrm = NORMAL;
}

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float sample_pattern(vec2 p, int mode) {
	if (mode == 1) {
		// Pebbled anti-glare leather / vinyl: multi-scale soft cellular pebbles + broad crease.
		float n1 = noise2d(p * 0.85);
		float n2 = noise2d(p * 2.1 + 11.3);
		float pebble = pow(clamp(n1 * 0.65 + n2 * 0.35, 0.0, 1.0), 1.35);
		float crease = noise2d(p * 0.14 + 4.7);
		return mix(pebble, crease, 0.25);
	} else if (mode == 2) {
		// Brushed machined metal: directional fine streaks.
		float streak = noise2d(vec2(p.x * 2.6, p.y * 0.16));
		float micro = noise2d(vec2(p.x * 6.5, p.y * 0.35) + 7.1);
		return streak * 0.7 + micro * 0.3;
	} else if (mode == 3) {
		// Knurled / tactile elastomer rubber: crisp cross-hatch diamond / micro grain.
		float d1 = abs(fract((p.x + p.y) * 0.45) - 0.5) * 2.0;
		float d2 = abs(fract((p.x - p.y) * 0.45) - 0.5) * 2.0;
		float hatch = min(d1, d2);
		float fine = noise2d(p * 1.4);
		return mix(hatch, fine, 0.42);
	}
	// Mode 0: powder-coated / wrinkle aviation aluminum.
	float stipple = noise2d(p * 1.35);
	float fine_grain = noise2d(p * 3.1 + 5.2);
	float wear = noise2d(p * 0.18 + 2.4);
	return stipple * 0.52 + fine_grain * 0.28 + wear * 0.20;
}

float triplanar_height(vec3 pos, vec3 w, int mode, float scale) {
	vec3 sp = pos * scale;
	float hx = sample_pattern(sp.zy, mode);
	float hy = sample_pattern(sp.xz, mode);
	float hz = sample_pattern(sp.xy, mode);
	return hx * w.x + hy * w.y + hz * w.z;
}

void fragment() {
	vec3 n = normalize(local_nrm);
	vec3 w = pow(abs(n), vec3(4.0));
	w /= max(w.x + w.y + w.z, 0.0001);

	float h = triplanar_height(local_pos, w, surface_mode, grain_scale);
	float eps = 0.0018;
	float hx = triplanar_height(local_pos + vec3(eps, 0.0, 0.0), w, surface_mode, grain_scale);
	float hy = triplanar_height(local_pos + vec3(0.0, eps, 0.0), w, surface_mode, grain_scale);
	float hz = triplanar_height(local_pos + vec3(0.0, 0.0, eps), w, surface_mode, grain_scale);

	vec3 grad = vec3(hx - h, hy - h, hz - h) / eps;
	// Project gradient onto surface tangent plane in object space, then convert to view space.
	vec3 obj_tangent_grad = grad - n * dot(grad, n);
	vec3 view_grad = (VIEW_MATRIX * (MODEL_MATRIX * vec4(obj_tangent_grad, 0.0))).xyz;
	NORMAL = normalize(NORMAL - clamp(view_grad * bump_strength * 0.015, vec3(-0.35), vec3(0.35)));

	vec3 c0 = base_color.rgb;
	vec3 c1 = secondary_color.rgb;
	if (use_vertex_color) {
		c0 *= COLOR.rgb;
		c1 *= COLOR.rgb;
	}

	float color_var = (h - 0.5);
	if (surface_mode == 0) {
		ALBEDO = mix(c0, c1, clamp(h, 0.0, 1.0)) * (1.0 + color_var * 0.12);
		ROUGHNESS = clamp(roughness_val + (0.5 - h) * 0.16, 0.05, 1.0);
		METALLIC = metallic_val;
		SPECULAR = 0.46;
	} else if (surface_mode == 1) {
		ALBEDO = mix(c0, c1, smoothstep(0.25, 0.78, h));
		ROUGHNESS = clamp(roughness_val + (0.5 - h) * 0.14, 0.55, 0.92);
		METALLIC = 0.0;
		SPECULAR = 0.30;
	} else if (surface_mode == 2) {
		ALBEDO = mix(c0, c1, h) * (1.0 + color_var * 0.16);
		ROUGHNESS = clamp(roughness_val + (0.5 - h) * 0.18, 0.14, 0.65);
		METALLIC = metallic_val;
		SPECULAR = 0.62;
	} else {
		ALBEDO = mix(c0, c1, h);
		ROUGHNESS = clamp(roughness_val + (0.5 - h) * 0.10, 0.78, 0.98);
		METALLIC = 0.0;
		SPECULAR = 0.22;
	}
}
