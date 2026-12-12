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

vec3 rain_layer(vec2 uv, vec2 cells, float airflow, float density) {
	vec2 grid = uv * cells;
	float aa = min(length(fwidth(grid)) * 0.45, 0.026);
	vec2 id = floor(grid);
	float seed = hash21(id);
	vec2 jitter = vec2(hash21(id + 7.1), hash21(id + 23.7)) - 0.5;
	float life = fract(TIME * mix(0.28, 0.68, seed) + seed * 17.0);
	float alive = step(seed, density) * smoothstep(0.0, 0.11, life) * (1.0 - smoothstep(0.77, 1.0, life));
	float travel = smoothstep(0.18, 0.94, life);
	float side = (id.x + 0.5) / cells.x - 0.5;
	// 停机时沿玻璃向下滑，空速升高时被气流向上和两侧拉开。
	vec2 drift = vec2(side * 0.36 * airflow, mix(0.20, -0.26, airflow));
	vec2 d = fract(grid) - 0.5 - jitter * vec2(0.44, 0.24) - drift * travel;
	float radius = mix(0.031, 0.073, hash21(id + 4.6));
	float rim_dist = length(d * vec2(1.0, mix(1.0, 0.68, airflow)));
	float bead = 1.0 - smoothstep(radius - aa, radius + aa, rim_dist);
	float glint = bead * (1.0 - smoothstep(radius * 0.20, radius * 0.52 + aa, length(d + radius * vec2(0.28, 0.31))));
	float lower_rim = bead * smoothstep(radius * 0.52, radius, rim_dist) * smoothstep(0.0, radius * 0.65, d.y);

	vec2 tail = -drift * mix(0.40, 0.85, airflow) * travel;
	float along_tail = clamp(dot(d, tail) / max(dot(tail, tail), 0.0001), 0.0, 1.0);
	float tail_radius = radius * mix(0.45, 0.26, airflow);
	float trail = (1.0 - smoothstep(tail_radius * 0.35, tail_radius + aa, length(d - along_tail * tail)));
	trail *= (1.0 - along_tail) * travel;
	return vec3(max(bead * 0.65, trail * 0.50), glint, lower_rim) * alive;
}

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, 3.2);
	vec3 base_col = mix(vec3(0.34, 0.50, 0.60), vec3(0.76, 0.86, 0.94), fresnel);
	float base_alpha = max(COLOR.a * 0.92, 0.014) + fresnel * 0.045 * (0.35 + 0.65 * daylight);

	float rain = clamp(rain_strength, 0.0, 1.0);
	vec3 drops = vec3(0.0);
	if (rain > 0.01) {
		float airflow = smoothstep(0.12, 0.76, airspeed_norm);
		vec3 large_drops = rain_layer(UV, vec2(15.0, 10.0), airflow, 0.52 * rain);
		vec3 fine_drops = rain_layer(UV, vec2(27.0, 18.0), airflow, 0.42 * rain);
		drops = max(large_drops, fine_drops * 0.70);
	}

	vec3 drop_col = mix(vec3(0.25, 0.36, 0.46), vec3(0.82, 0.90, 0.96), daylight);
	ALBEDO = mix(base_col * (1.0 - 0.78 * drops.z), drop_col, drops.y);
	ALPHA = clamp(base_alpha + rain * dot(drops, vec3(0.15, 0.19, 0.12)), 0.0, 0.92);
	ROUGHNESS = mix(0.07, 0.03, drops.x * rain);
	SPECULAR = mix(0.32, 0.55, drops.x * rain);
	EMISSION = drop_col * drops.y * rain * mix(0.045, 0.11, daylight);
}
