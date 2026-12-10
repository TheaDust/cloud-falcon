shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

uniform float rain_strength = 0.0;
uniform float airspeed_norm = 0.0;
uniform float daylight = 1.0;

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float rain_layer(vec2 uv, float scale, float speed, float density) {
	vec2 st = uv * vec2(scale, scale * 0.45);
	st.y += TIME * speed;
	vec2 id = floor(st);
	vec2 gv = fract(st) - 0.5;
	float rnd = hash21(id);
	if (rnd > density) {
		return 0.0;
	}
	float x = (rnd - 0.5 * density) * 1.4;
	float y_drop = fract(TIME * speed * 0.25 + rnd * 17.0) - 0.5;
	vec2 d = gv - vec2(clamp(x, -0.35, 0.35), y_drop * 0.35);
	float drop = smoothstep(0.055, 0.010, length(d * vec2(1.0, 0.55)));
	// 向上延伸的水痕尾迹（空速越高越细长）
	float trail_w = mix(0.028, 0.015, airspeed_norm);
	float trail_y = smoothstep(-0.45, 0.05, gv.y - y_drop * 0.35) * smoothstep(0.28, -0.02, gv.y - y_drop * 0.35);
	float trail_x = smoothstep(trail_w, 0.0, abs(gv.x - clamp(x, -0.35, 0.35)));
	return clamp(drop + trail_x * trail_y * 0.45, 0.0, 1.0);
}

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, 2.8);
	vec3 base_col = mix(vec3(0.45, 0.62, 0.72), vec3(0.75, 0.86, 0.94), fresnel);
	float base_alpha = COLOR.a;

	float rain = clamp(rain_strength, 0.0, 1.0);
	float streak = 0.0;
	if (rain > 0.01) {
		float spd = mix(0.9, 3.6, airspeed_norm);
		float s1 = rain_layer(UV, 14.0, spd, 0.55 * rain);
		float s2 = rain_layer(UV + vec2(0.37, 0.19), 24.0, spd * 1.35, 0.48 * rain);
		streak = clamp(s1 * 0.7 + s2 * 0.55, 0.0, 1.0);
	}

	vec3 drop_col = mix(vec3(0.32, 0.44, 0.58), vec3(0.88, 0.94, 0.98), daylight);
	ALBEDO = mix(base_col, drop_col, streak * 0.85);
	ALPHA = clamp(base_alpha + streak * 0.28 * rain, 0.0, 0.42);
	ROUGHNESS = mix(0.12, 0.04, streak * rain);
	SPECULAR = 0.65;
	EMISSION = drop_col * streak * rain * mix(0.18, 0.06, daylight);
}
