shader_type spatial;
// 地形：烘焙四通道地质图（峡谷/曲率/天空AO/林地遮罩）、三平面岩石纹理、远中近三档法线与动态云影。

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D rock_normal : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D terrain_map : filter_linear, repeat_disable;
uniform sampler2D cloud_coverage_tex : repeat_enable, filter_linear, hint_default_black;
uniform float world_size = 32768.0;
uniform float snow_line = 1010.0;
uniform vec2 atoll_center;
uniform vec2 volcano_center;
uniform vec2 cloud_wind_offset = vec2(0.0);
uniform float cloud_cover = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.8, 0.3);
uniform float wetness = 0.0;
uniform float daylight = 1.0;

varying vec3 w_pos;
varying vec3 w_nrm;

float rock_noise(vec3 p, vec3 weights) {
	return texture(detail_noise, p.zy).r * weights.x
		+ texture(detail_noise, p.xz).r * weights.y
		+ texture(detail_noise, p.xy).r * weights.z;
}

vec3 triplanar_normal(sampler2D nmap, vec3 p, vec3 weights) {
	vec2 ny = texture(nmap, p.xz).xy * 2.0 - 1.0;
	vec2 nx = texture(nmap, p.zy).xy * 2.0 - 1.0;
	vec2 nz = texture(nmap, p.xy).xy * 2.0 - 1.0;
	return vec3(ny.x, 0.0, ny.y) * weights.y
		+ vec3(0.0, nx.y, nx.x) * weights.x
		+ vec3(nz.x, nz.y, 0.0) * weights.z;
}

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
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	float h = w_pos.y;
	vec3 n = normalize(w_nrm);
	float slope = clamp(1.0 - n.y, 0.0, 1.0);
	float camera_distance = length(VERTEX);
	vec3 rock_weights = pow(abs(n), vec3(4.0));
	rock_weights /= max(rock_weights.x + rock_weights.y + rock_weights.z, 1e-4);

	float d0 = texture(detail_noise, w_pos.xz / 1650.0).r;
	float d1 = texture(detail_noise, w_pos.xz / 310.0).r;
	float d2 = texture(detail_noise, w_pos.xz / 47.0).r;
	float d3 = texture(detail_noise, w_pos.xz / 9.0).r;
	float d = d0 * 0.22 + d1 * 0.34 + d2 * 0.28 + d3 * 0.16;

	// 三平面岩石分形噪声（彻底消除陡壁竖向拉伸）
	float r_macro = rock_noise(w_pos / 320.0, rock_weights);
	float r_mid = rock_noise(w_pos / 52.0, rock_weights);
	float r_fine = rock_noise(w_pos / 9.5, rock_weights);
	float dr = r_macro * 0.42 + r_mid * 0.36 + r_fine * 0.22;

	// 四通道地质图：峡谷遮罩、曲率、天空AO、森林密度
	vec4 tmap = texture(terrain_map, (w_pos.xz + vec2(world_size * 0.5)) / world_size);
	float cm = tmap.r;
	float curv = tmap.g;
	float sky_ao = tmap.b;
	float fmask = tmap.a;

	float ridge = smoothstep(0.54, 0.80, curv);
	float gully = smoothstep(0.46, 0.20, curv);
	float north_aspect = clamp(0.5 - n.z * 0.5, 0.0, 1.0);

	// 基础植被色
	vec3 grass = mix(vec3(0.15, 0.23, 0.10), vec3(0.30, 0.35, 0.17), d);
	grass = mix(grass, grass * vec3(0.84, 0.94, 0.90), north_aspect * 0.32);
	vec3 forest = mix(vec3(0.065, 0.125, 0.068), vec3(0.135, 0.205, 0.105), d1 * 0.5 + d2 * 0.5);
	vec3 rock = mix(vec3(0.17, 0.175, 0.17), vec3(0.41, 0.37, 0.32), dr);
	vec3 snow = vec3(0.91, 0.93, 0.97);
	float limestone = smoothstep(7950.0, 9550.0, w_pos.x);
	float basalt = smoothstep(7800.0, 10400.0, -w_pos.x);
	float warm_south = smoothstep(18000.0, 26000.0, w_pos.z);
	float volcano = smoothstep(3000.0, 2300.0, distance(w_pos.xz, volcano_center));
	float atoll = smoothstep(2550.0, 1800.0, distance(w_pos.xz, atoll_center));
	limestone *= 1.0 - volcano;
	basalt *= 1.0 - warm_south;
	rock = mix(rock, mix(vec3(0.31, 0.28, 0.22), vec3(0.60, 0.54, 0.42), dr), limestone);

	// 峡谷砂岩层理与山体岩脉层次（三平面噪声扰动 + 竖向风化渍痕）
	float strata = h + (r_macro - 0.5) * 52.0 + (r_mid - 0.5) * 16.0 + dot(w_pos.xz, vec2(0.028, -0.018));
	float shelf = 0.5 + 0.5 * sin(strata * 0.083 + sin(strata * 0.031 + r_macro * 2.7) * 1.8);
	float seam = smoothstep(0.71, 0.98, 0.5 + 0.5 * sin(strata * 0.22 + r_mid * 2.5));
	float streak = texture(detail_noise, vec2(w_pos.x * 0.018 + w_pos.z * 0.014, h * 0.0025)).r;
	rock *= mix(0.86, 1.12, shelf) * (1.0 - seam * (0.07 + 0.09 * r_macro));
	rock *= 1.0 - 0.12 * smoothstep(0.55, 0.85, streak);
	vec3 canyon_rock = mix(vec3(0.26, 0.19, 0.15), vec3(0.49, 0.37, 0.27), 0.54 * shelf + 0.46 * dr);
	canyon_rock *= 1.0 - seam * (0.12 + 0.18 * r_macro);
	canyon_rock *= 1.0 - 0.16 * smoothstep(0.55, 0.85, streak) * cm;
	rock = mix(rock, mix(vec3(0.095, 0.118, 0.132), vec3(0.30, 0.34, 0.36), shelf * 0.46 + dr * 0.54), basalt);
	vec3 cinder = mix(vec3(0.075, 0.064, 0.059), vec3(0.30, 0.18, 0.13), dr);
	rock = mix(rock, cinder, volcano);

	// 山脊露岩、沟谷碎石暗沉
	float slope_mod = slope + (r_mid - 0.5) * 0.17 + (r_fine - 0.5) * 0.085 + ridge * 0.11 - gully * 0.06;
	float rock_t = smoothstep(0.12, 0.35, slope_mod);
	rock = mix(rock, rock * 1.14 + vec3(0.03, 0.025, 0.02), ridge * 0.45);
	canyon_rock = mix(canyon_rock, canyon_rock * 1.10, ridge * 0.38);

	float rock_detail = rock_t * (1.0 - smoothstep(850.0, 2600.0, camera_distance));
	float crevices = 0.0;
	if (rock_detail > 0.0) {
		vec3 offset = vec3(r_mid - 0.5, r_macro - 0.5, r_fine - 0.5) * 13.0;
		float blocks = rock_noise((w_pos + offset) / vec3(37.0, 23.0, 41.0), rock_weights);
		float chips = rock_noise(w_pos / vec3(6.7, 4.8, 7.6) + vec3(0.18, 0.41, 0.29), rock_weights);
		crevices = (1.0 - smoothstep(0.28, 0.48, blocks)) * smoothstep(0.32, 0.61, chips) * rock_detail;
		float shade = 0.68 + 0.50 * blocks + 0.27 * chips;
		canyon_rock *= mix(1.0, shade, rock_detail);
		rock *= mix(1.0, shade, rock_detail);
	}

	// 林地底色：与实际树木密度遮罩对齐
	float forest_t = smoothstep(0.26, 0.56, fmask + (d2 - 0.5) * 0.14 + 0.10 * north_aspect);
	float cold_forest = 1.0 - smoothstep(-13300.0, -7800.0, w_pos.z);
	forest *= mix(vec3(1.0), vec3(0.73, 0.83, 0.81), cold_forest);
	forest_t *= (1.0 - smoothstep(mix(320.0, 590.0, cold_forest), mix(660.0, 880.0, cold_forest), h)) * (1.0 - rock_t);
	vec3 col = mix(grass, forest, forest_t);

	// 低地草甸与林隙泥土
	float lowland = (1.0 - smoothstep(95.0, 310.0, h)) * smoothstep(3.0, 13.0, h) * (1.0 - rock_t);
	float ground_cover = lowland * smoothstep(0.27, 0.64, d1 * 0.55 + d2 * 0.30 + d3 * 0.15) * (1.0 - forest_t * 0.55);
	vec3 meadow = mix(vec3(0.14, 0.23, 0.08), vec3(0.32, 0.41, 0.16), 0.45 * d2 + 0.55 * d3);
	float grass_detail = lowland * (1.0 - smoothstep(110.0, 780.0, camera_distance));
	if (grass_detail > 0.0) {
		float tufts = texture(detail_noise, w_pos.xz / vec2(3.9, 2.8) + vec2(0.29, 0.52)).r;
		float blades = texture(detail_noise, w_pos.xz / vec2(0.64, 0.39)).r;
		float shimmer = smoothstep(0.45, 0.72, tufts * 0.72 + blades * 0.28);
		meadow *= mix(1.0, 0.77 + shimmer * 0.43, grass_detail);
		vec3 soil = mix(vec3(0.21, 0.22, 0.12), vec3(0.32, 0.28, 0.16), d2);
		meadow = mix(meadow, soil, grass_detail * 0.40 * (1.0 - smoothstep(0.24, 0.44, tufts + d3 * 0.09)));
	}
	col = mix(col, meadow, ground_cover);
	col = mix(col, mix(rock, canyon_rock, cm), rock_t);

	// 冲沟沉积深色碎石与湿土
	vec3 gully_tint = mix(vec3(0.16, 0.16, 0.14), vec3(0.11, 0.13, 0.09), lowland);
	col = mix(col, col * 0.74 + gully_tint * 0.16, gully * 0.52 * (1.0 - smoothstep(820.0, 1100.0, h)));

	// 雪线（阴坡与凹槽积雪海拔更低）
	float snow_bias = gully * 120.0 + north_aspect * 90.0 - ridge * 60.0;
	float snow_t = smoothstep(snow_line - 90.0, snow_line + 130.0, h + snow_bias + (d1 - 0.5) * 260.0)
		* (1.0 - smoothstep(0.30, 0.60, slope - gully * 0.08));
	snow_t *= 1.0 - volcano;
	col = mix(col, snow, snow_t);

	// 岸线砾石与沙滩
	vec3 gravel = mix(vec3(0.25, 0.22, 0.17), vec3(0.49, 0.43, 0.33), 0.34 * d2 + 0.66 * d3);
	vec3 sand = mix(vec3(0.46, 0.36, 0.22), vec3(0.71, 0.62, 0.43), 0.38 * d2 + 0.62 * d3);
	gravel = mix(gravel, sand, max(limestone, warm_south * 0.85));
	gravel = mix(gravel, rock * 0.84, basalt);
	gravel = mix(gravel, mix(vec3(0.59, 0.48, 0.34), vec3(0.84, 0.75, 0.56), d3), atoll);
	gravel = mix(gravel, cinder, volcano);
	float wet_shore = 1.0 - smoothstep(0.1, 2.7, h + (d2 - 0.5) * 2.1);
	float shore = 1.0 - smoothstep(2.0, 10.5 + 2.5 * max(limestone, warm_south * 0.85), h + (d2 - 0.5) * 5.4);
	vec3 shore_color = mix(gravel, col, rock_t * 0.58);
	shore_color *= mix(vec3(1.0), vec3(0.56, 0.65, 0.65), wet_shore * 0.73);
	col = mix(col, shore_color, shore);
	col = mix(vec3(0.11, 0.17, 0.16), col, smoothstep(-6.0, 0.0, h));

	// 天气降雨湿润与低洼潮湿（草地温和增湿，避免过度镜面斑点）
	float porous = 1.0 - snow_t * 0.85;
	float rain_damp = wetness * porous * smoothstep(-1.0, 4.0, h);
	float puddle = wetness * (1.0 - snow_t) * (1.0 - rock_t) * smoothstep(0.14, 0.02, slope)
		* smoothstep(0.62, 0.80, d2 * 0.58 + d3 * 0.42 + gully * 0.14) * smoothstep(1.5, 10.0, h);
	col *= mix(1.0, mix(0.80, 0.68, puddle), rain_damp);

	// 动态云影
	float cloud_shadow = eval_cloud_shadow(w_pos);
	vec3 shadow_tint = mix(vec3(0.58, 0.66, 0.80), vec3(1.0), cloud_shadow);

	ALBEDO = col * (0.90 + 0.20 * d1) * mix(0.84, 1.08, d0) * shadow_tint;
	float base_rough = mix(mix(0.96, 0.78, rock_t), 0.52, max(snow_t, wet_shore * shore));
	base_rough = mix(base_rough, 0.68, rain_damp * 0.55);
	ROUGHNESS = mix(base_rough, 0.42, puddle);
	SPECULAR = mix(mix(0.25, 0.40, wet_shore * shore), 0.46, max(puddle, rain_damp * 0.3)) * cloud_shadow;
	AO = mix(0.48, 1.0, sky_ao) * (1.0 - 0.30 * crevices) * (1.0 - 0.14 * gully);
	AO_LIGHT_AFFECT = 0.48;

	// 远 / 中 / 近 三档三平面法线（消除远山橡皮泥感并覆盖陡壁）
	float far_fade = 1.0 - smoothstep(6500.0, 14500.0, camera_distance);
	if (far_fade > 0.0) {
		vec3 relief = triplanar_normal(rock_normal, w_pos / 190.0, rock_weights) * mix(0.13, 0.38, rock_t) * far_fade;

		float mid_fade = 1.0 - smoothstep(600.0, 2800.0, camera_distance);
		if (mid_fade > 0.0) {
			vec2 dn_mid = texture(detail_normal, w_pos.xz / 48.0).xy * 2.0 - 1.0;
			vec3 mid_ground = vec3(dn_mid.x, 0.0, dn_mid.y);
			vec3 mid_rock = triplanar_normal(rock_normal, w_pos / 38.0, rock_weights);
			relief += mix(mid_ground, mid_rock, rock_t) * mix(0.18, 0.34, rock_t) * mid_fade;
		}

		float near_fade = 1.0 - smoothstep(80.0, 420.0, camera_distance);
		if (near_fade > 0.0) {
			vec2 dn_near = texture(detail_normal, w_pos.xz / 7.5).xy * 2.0 - 1.0;
			vec3 near_ground = vec3(dn_near.x, 0.0, dn_near.y);
			vec3 near_rock = triplanar_normal(rock_normal, w_pos / 7.2, rock_weights);
			relief += mix(near_ground, near_rock, rock_t) * mix(0.17, 0.30, rock_t) * near_fade;
		}

		relief -= n * dot(relief, n);
		vec3 nd = normalize(n + relief);
		NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
	}
}
