shader_type spatial;
render_mode cull_back;
// 植被：随风摇曳、远距平滑缩隐淡出、世界大尺度林相变色、逆光透射与动态云影。

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap;
uniform sampler2D cloud_coverage_tex : repeat_enable, filter_linear, hint_default_black;
uniform vec2 cloud_wind_offset = vec2(0.0);
uniform float cloud_cover = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.8, 0.3);
uniform vec2 wind_vec = vec2(0.0);
uniform float gust_strength = 0.0;
uniform float wetness = 0.0;
uniform float daylight = 1.0;
uniform float fade_start = 3500.0;
uniform float fade_end = 4200.0;

varying vec3 w_pos;

float eval_cloud_shadow(vec3 pos) {
	float sun_fade = smoothstep(0.03, 0.22, sun_dir.y);
	float alt_fade = 1.0 - smoothstep(1140.0, 1380.0, pos.y);
	if (sun_fade * alt_fade <= 0.001) {
		return 1.0;
	}
	float alt_span = max(1220.0 - pos.y, 0.0);
	vec2 cloud_xz = pos.xz + sun_dir.xz * (alt_span / max(sun_dir.y, 0.22));
	vec2 cov_uv = (cloud_xz - cloud_wind_offset) / 16000.0;
	float cov_r = texture(cloud_coverage_tex, cov_uv).r;
	float base_threshold = mix(0.64, 0.14, cloud_cover);
	float density = smoothstep(0.0, 0.65, clamp((cov_r - base_threshold) / max(1.0 - base_threshold, 0.18), 0.0, 1.0));
	float strength = mix(0.48, 0.18, smoothstep(0.55, 1.0, cloud_cover)) * alt_fade * sun_fade;
	return 1.0 - density * strength;
}

void vertex() {
	vec3 base_pos = MODEL_MATRIX[3].xyz;
	float dist = length(base_pos - INV_VIEW_MATRIX[3].xyz);
	float dist_scale = 1.0 - smoothstep(fade_start, fade_end, dist);
	VERTEX *= dist_scale;

	float sway_fade = 1.0 - smoothstep(450.0, 750.0, dist);
	float sway_w = smoothstep(0.45, 5.5, VERTEX.y) * dist_scale * sway_fade;
	if (sway_w > 0.001) {
		float phase = TIME * (1.7 + 0.55 * gust_strength) + base_pos.x * 0.11 + base_pos.z * 0.09;
		float gust_amp = 0.07 + 0.055 * clamp(length(wind_vec) * 0.12 + gust_strength * 0.35, 0.0, 1.0);
		vec2 sway_xz = wind_vec * (0.028 * sway_w)
			+ vec2(sin(phase), cos(phase * 0.83)) * (gust_amp * sway_w);
		vec2 m0 = MODEL_MATRIX[0].xz;
		vec2 m2 = MODEL_MATRIX[2].xz;
		float inv_s2 = 1.0 / max(dot(m0, m0), 1e-6);
		VERTEX.x += dot(m0, sway_xz) * inv_s2;
		VERTEX.z += dot(m2, sway_xz) * inv_s2;
	}
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float macro = texture(detail_noise, w_pos.xz / 420.0).r;
	float micro = texture(detail_noise, w_pos.xz / 45.0).r;
	vec3 tint = mix(vec3(0.86, 0.94, 0.88), vec3(1.12, 1.02, 0.80), macro);
	float upland = smoothstep(140.0, 460.0, w_pos.y);
	tint = mix(tint, tint * vec3(0.84, 0.93, 0.94), upland * 0.45);

	vec3 col = COLOR.rgb * tint * (0.90 + 0.20 * micro);
	col *= mix(1.0, 0.80, wetness);

	float cloud_shadow = eval_cloud_shadow(w_pos);
	vec3 shadow_tint = mix(vec3(0.58, 0.66, 0.80), vec3(1.0), cloud_shadow);
	ALBEDO = col * shadow_tint;
	ROUGHNESS = mix(0.92, 0.58, wetness);
	SPECULAR = mix(0.08, 0.28, wetness) * cloud_shadow;
	BACKLIGHT = col * vec3(0.28, 0.34, 0.14) * daylight * cloud_shadow;
}
