shader_type spatial;
// 公路与桥面：沥青路面、白色边线、黄色中线虚线与碎石路肩。
// UV.x 横向（0..1 为路面，之外是路肩），UV.y 是沿路里程（米）。

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D cloud_coverage_tex : repeat_enable, filter_linear, hint_default_black;
uniform float width_m = 14.0;
uniform float wetness = 0.0;
uniform vec2 cloud_wind_offset = vec2(0.0);
uniform float cloud_cover = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.8, 0.3);

varying vec3 w_pos;
varying vec3 w_nrm;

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
	float across = (UV.x - 0.5) * width_m;
	float along = UV.y;
	float abs_across = abs(across);
	float shoulder = smoothstep(width_m * 0.5 - 0.2, width_m * 0.5 + 1.4, abs_across);
	float camera_distance = length(VERTEX);

	float n_macro = texture(detail_noise, w_pos.xz / 37.0).r;
	float n_mid = texture(detail_noise, w_pos.xz / 6.5).r;
	float n_grain = texture(detail_noise, w_pos.xz / 1.3).r;
	vec3 asphalt = vec3(0.098, 0.101, 0.108) * (0.84 + 0.24 * n_macro + 0.14 * n_grain);
	// 车辙：两条略深的轮迹
	float track = 1.0 - smoothstep(0.5, 1.6, abs(abs_across - 2.6));
	asphalt *= 1.0 - 0.14 * track * (0.5 + 0.5 * n_mid);

	float edge_line = 1.0 - smoothstep(0.30, 0.44, abs(abs_across - (width_m * 0.5 - 0.9)));
	float dash = step(fract(along / 14.0), 0.55);
	float center_line = (1.0 - smoothstep(0.24, 0.38, abs_across)) * dash;
	vec3 col = mix(asphalt, vec3(0.80, 0.80, 0.76), edge_line * 0.88);
	col = mix(col, vec3(0.84, 0.68, 0.20), center_line * 0.88);

	vec3 gravel = mix(vec3(0.25, 0.24, 0.21), vec3(0.38, 0.36, 0.31), n_grain);
	col = mix(col, gravel, shoulder);

	float puddle = smoothstep(0.56, 0.74, n_macro * 0.62 + n_mid * 0.38) * wetness * (1.0 - shoulder);
	col *= mix(1.0, mix(0.66, 0.52, puddle), wetness);

	float cloud_shadow = eval_cloud_shadow(w_pos);
	vec3 shadow_tint = mix(vec3(0.58, 0.66, 0.80), vec3(1.0), cloud_shadow);
	ALBEDO = col * shadow_tint;

	float dry_rough = mix(0.90, 0.62, max(edge_line, center_line));
	dry_rough = mix(dry_rough, 0.96, shoulder);
	ROUGHNESS = mix(dry_rough, mix(0.30, 0.08, puddle), wetness * (1.0 - shoulder));
	SPECULAR = mix(0.30, 0.60, wetness) * cloud_shadow;

	float near_fade = 1.0 - smoothstep(40.0, 170.0, camera_distance);
	if (near_fade > 0.0) {
		vec2 dn = texture(detail_normal, w_pos.xz / 9.0).xy * 2.0 - 1.0;
		vec3 relief = vec3(dn.x, 0.0, dn.y) * (0.13 * (1.0 - 0.7 * puddle) * near_fade);
		vec3 nd = normalize(w_nrm + relief);
		NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
	}
}
