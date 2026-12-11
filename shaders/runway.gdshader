shader_type spatial;
// 跑道：多尺度沥青颗粒与微法线、接地胶痕、航向数字（09/27 或 18/36）、雨天水洼反射与动态云影。

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D cloud_coverage_tex : repeat_enable, filter_linear, hint_default_black;
uniform float length_m = 1300.0;
uniform float width_m = 46.0;
uniform float wetness = 0.0;
uniform int heading_a = 9;
uniform int heading_b = 27;
uniform vec2 cloud_wind_offset = vec2(0.0);
uniform float cloud_cover = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.8, 0.3);

varying vec3 w_pos;
varying vec3 w_nrm;

float line(float v, float center, float half_w) {
	return 1.0 - smoothstep(half_w - 0.12, half_w + 0.12, abs(v - center));
}

float box2d(vec2 p, vec2 center, vec2 half_size) {
	vec2 d = abs(p - center) - half_size;
	return (1.0 - smoothstep(-0.08, 0.08, d.x)) * (1.0 - smoothstep(-0.08, 0.08, d.y));
}

float digit_7seg(vec2 p, int d) {
	int mask = 0;
	if (d == 0) mask = 63;
	else if (d == 1) mask = 6;
	else if (d == 2) mask = 91;
	else if (d == 3) mask = 79;
	else if (d == 4) mask = 102;
	else if (d == 5) mask = 109;
	else if (d == 6) mask = 125;
	else if (d == 7) mask = 7;
	else if (d == 8) mask = 127;
	else if (d == 9) mask = 111;

	const float w = 3.0;
	const float h = 7.4;
	const float st = 0.88;
	float m = 0.0;
	if ((mask & 1) != 0) m = max(m, box2d(p, vec2(0.0, h - st), vec2(w, st)));          // 上横
	if ((mask & 2) != 0) m = max(m, box2d(p, vec2(w - st, h * 0.5), vec2(st, h * 0.5))); // 右上
	if ((mask & 4) != 0) m = max(m, box2d(p, vec2(w - st, -h * 0.5), vec2(st, h * 0.5)));// 右下
	if ((mask & 8) != 0) m = max(m, box2d(p, vec2(0.0, -h + st), vec2(w, st)));         // 下横
	if ((mask & 16) != 0) m = max(m, box2d(p, vec2(-w + st, -h * 0.5), vec2(st, h * 0.5)));// 左下
	if ((mask & 32) != 0) m = max(m, box2d(p, vec2(-w + st, h * 0.5), vec2(st, h * 0.5))); // 左上
	if ((mask & 64) != 0) m = max(m, box2d(p, vec2(0.0, 0.0), vec2(w, st)));            // 中横
	return m;
}

float draw_heading(vec2 p, int hdg) {
	int tens = clamp(hdg / 10, 0, 9);
	int ones = clamp(hdg % 10, 0, 9);
	float left_d = digit_7seg(p - vec2(-4.3, 0.0), tens);
	float right_d = digit_7seg(p - vec2(4.3, 0.0), ones);
	return max(left_d, right_d);
}

float eval_cloud_shadow(vec3 pos) {
	float sun_fade = smoothstep(0.03, 0.22, sun_dir.y);
	if (sun_fade <= 0.001) {
		return 1.0;
	}
	float alt_span = max(1220.0 - pos.y, 0.0);
	vec2 cloud_xz = pos.xz + sun_dir.xz * (alt_span / max(sun_dir.y, 0.22));
	vec2 cov_uv = (cloud_xz - cloud_wind_offset) / 16000.0;
	float cov_r = texture(cloud_coverage_tex, cov_uv).r;
	float base_threshold = mix(0.64, 0.14, cloud_cover);
	float density = smoothstep(0.0, 0.65, clamp((cov_r - base_threshold) / max(1.0 - base_threshold, 0.18), 0.0, 1.0));
	float strength = mix(0.46, 0.18, smoothstep(0.55, 1.0, cloud_cover)) * sun_fade;
	return 1.0 - density * strength;
}

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	float across = (UV.x - 0.5) * width_m;      // 横向（米），0 为中线
	float along = UV.y * length_m;              // 纵向（米）
	float abs_across = abs(across);
	float camera_distance = length(VERTEX);

	// 多尺度沥青纹理与摊铺接缝
	float n_macro = texture(detail_noise, w_pos.xz / 42.0).r;
	float n_mid = texture(detail_noise, w_pos.xz / 7.5).r;
	float n_grain = texture(detail_noise, w_pos.xz / 1.15).r;
	float lane_seam = smoothstep(0.95, 0.995, abs(sin(across * (3.14159265 / 5.75))));
	vec3 asphalt = vec3(0.088, 0.091, 0.098) * (0.86 + 0.22 * n_macro + 0.12 * n_grain);
	asphalt *= 1.0 - 0.16 * lane_seam * n_mid;

	// 双侧主轮接地区轮胎摩擦橡胶痕（近入口处更浓、中段淡出）
	float ends = min(along, length_m - along);
	float td_zone = smoothstep(105.0, 175.0, ends) * (1.0 - smoothstep(285.0, 460.0, ends));
	float wheel_track = (1.0 - smoothstep(0.5, 4.8, abs(abs_across - 3.6))) * 0.85
		+ (1.0 - smoothstep(0.0, 3.0, abs_across)) * 0.42;
	float skid = smoothstep(0.32, 0.78, texture(detail_noise, vec2(across * 0.45, along * 0.015)).r * 0.6 + n_mid * 0.4);
	float rubber = clamp(td_zone * wheel_track * (0.45 + 0.55 * skid), 0.0, 1.0);
	asphalt *= 1.0 - 0.38 * rubber;

	float paint = 0.0;
	// 边线
	paint = max(paint, line(abs_across, width_m * 0.5 - 1.5, 0.45));
	// 中线虚线：30 m 线段 + 20 m 间隔
	paint = max(paint, line(across, 0.0, 0.42) * step(fract(along / 50.0), 0.6));
	// 两端入口斑马线
	float stripe = step(fract(across / 4.6 + 0.5), 0.52) * step(abs_across, width_m * 0.5 - 3.5);
	paint = max(paint, stripe * step(ends, 36.0) * step(8.0, ends));
	// 接地区固定距离与双杠标志：150 m 与 300 m
	paint = max(paint, step(abs_across, 9.0) * step(5.5, abs_across) * line(ends, 150.0, 11.0));
	paint = max(paint, step(abs_across, 9.0) * step(5.5, abs_across) * line(ends, 300.0, 11.0));
	// 跑道两端航向识别数字
	if (along < 90.0) {
		paint = max(paint, draw_heading(vec2(-across, along - 64.0), heading_a));
	} else if (along > length_m - 90.0) {
		paint = max(paint, draw_heading(vec2(across, (length_m - 64.0) - along), heading_b));
	}

	float wear = 1.0 - 0.22 * rubber - 0.14 * smoothstep(0.62, 0.90, n_grain);
	vec3 paint_col = vec3(0.80, 0.80, 0.77) * wear;
	vec3 col = mix(asphalt, paint_col, paint);

	// 降雨水洼反射与动态云影
	float puddle_noise = n_macro * 0.64 + n_mid * 0.36;
	float puddle = smoothstep(0.55, 0.72, puddle_noise) * wetness * (1.0 - 0.35 * rubber);
	col *= mix(1.0, mix(0.66, 0.52, puddle), wetness);

	float cloud_shadow = eval_cloud_shadow(w_pos);
	vec3 shadow_tint = mix(vec3(0.58, 0.66, 0.80), vec3(1.0), cloud_shadow);
	ALBEDO = col * shadow_tint;

	float dry_rough = mix(0.88 - 0.10 * rubber, 0.60, paint);
	float wet_rough = mix(0.28, 0.06, puddle);
	ROUGHNESS = mix(dry_rough, wet_rough, wetness);
	SPECULAR = mix(0.30, mix(0.52, 0.72, puddle), wetness) * cloud_shadow;

	// 近处沥青粗糙法线微凹凸
	float near_fade = 1.0 - smoothstep(45.0, 180.0, camera_distance);
	if (near_fade > 0.0) {
		vec2 dn1 = texture(detail_normal, w_pos.xz / 11.0).xy * 2.0 - 1.0;
		vec2 dn2 = texture(detail_normal, w_pos.xz / 2.4).xy * 2.0 - 1.0;
		vec3 relief = vec3(dn1.x * 0.5 + dn2.x, 0.0, dn1.y * 0.5 + dn2.y) * (0.14 * (1.0 - 0.7 * puddle) * near_fade);
		vec3 nd = normalize(w_nrm + relief);
		NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
	}
}
