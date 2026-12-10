shader_type spatial;
// 地形：按坡度/海拔着色，峡谷崖壁带红褐色岩层；近处叠加细节噪声与法线扰动。

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D canyon_mask : filter_linear, repeat_disable;
uniform float world_size = 32768.0;
uniform float snow_line = 1010.0;

varying vec3 w_pos;
varying vec3 w_nrm;

float rock_noise(vec3 p, vec3 weights) {
	return texture(detail_noise, p.zy).r * weights.x
		+ texture(detail_noise, p.xz).r * weights.y
		+ texture(detail_noise, p.xy).r * weights.z;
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
	rock_weights /= rock_weights.x + rock_weights.y + rock_weights.z;

	float d1 = texture(detail_noise, w_pos.xz / 310.0).r;
	float d2 = texture(detail_noise, w_pos.xz / 47.0).r;
	float d3 = texture(detail_noise, w_pos.xz / 9.0).r;
	float d = d1 * 0.45 + d2 * 0.35 + d3 * 0.20;

	// 基础色
	vec3 grass = mix(vec3(0.15, 0.22, 0.10), vec3(0.29, 0.33, 0.17), d);
	vec3 forest = mix(vec3(0.08, 0.14, 0.08), vec3(0.14, 0.21, 0.11), d);
	vec3 rock = mix(vec3(0.20, 0.20, 0.19), vec3(0.43, 0.39, 0.33), d);
	vec3 snow = vec3(0.90, 0.92, 0.96);
	float limestone = smoothstep(7950.0, 9550.0, w_pos.x);
	float basalt = smoothstep(7800.0, 10400.0, -w_pos.x);
	rock = mix(rock, mix(vec3(0.33, 0.30, 0.24), vec3(0.62, 0.56, 0.44), d), limestone);

	// 以岩壁朝向投影纹理，打散竖壁上的条纹和拉伸。
	float strata = h + (d1 - 0.5) * 53.0 + (d2 - 0.5) * 16.0 + dot(w_pos.xz, vec2(0.028, -0.018));
	float shelf = 0.5 + 0.5 * sin(strata * 0.083 + sin(strata * 0.031 + d1 * 2.7) * 1.8);
	float seam = smoothstep(0.71, 0.98, 0.5 + 0.5 * sin(strata * 0.22 + d2 * 2.5));
	vec3 canyon_rock = mix(vec3(0.31, 0.26, 0.22), vec3(0.55, 0.44, 0.34), 0.54 * shelf + 0.46 * d);
	canyon_rock *= 1.0 - seam * (0.10 + 0.16 * d1);
	rock = mix(rock, mix(vec3(0.095, 0.118, 0.132), vec3(0.29, 0.33, 0.35), shelf * 0.46 + d * 0.54), basalt);

	float cm = texture(canyon_mask, (w_pos.xz + vec2(world_size * 0.5)) / world_size).r;

	float rock_t = smoothstep(0.12, 0.35, slope + (d2 - 0.5) * 0.17 + (d3 - 0.5) * 0.085);
	float rock_detail = rock_t * (1.0 - smoothstep(650.0, 1800.0, camera_distance));
	float crevices = 0.0;
	if (rock_detail > 0.0) {
		vec3 offset = vec3(d2 - 0.5, d1 - 0.5, d3 - 0.5) * 13.0;
		float blocks = rock_noise((w_pos + offset) / vec3(37.0, 23.0, 41.0), rock_weights);
		float chips = rock_noise(w_pos / vec3(6.7, 4.8, 7.6) + vec3(0.18, 0.41, 0.29), rock_weights);
		crevices = (1.0 - smoothstep(0.28, 0.48, blocks)) * smoothstep(0.32, 0.61, chips) * rock_detail;
		float shade = 0.69 + 0.50 * blocks + 0.26 * chips;
		canyon_rock *= mix(1.0, shade, rock_detail);
		rock *= mix(1.0, shade, rock_detail);
	}
	float forest_t = smoothstep(0.42, 0.60, d1 + 0.18 * (1.0 - smoothstep(300.0, 700.0, h)));
	vec3 col = mix(grass, forest, forest_t);
	// 低地的草被沿岸坡渐密；小尺度的草丛和露土随视距淡出。
	float lowland = (1.0 - smoothstep(95.0, 310.0, h)) * smoothstep(3.0, 13.0, h) * (1.0 - rock_t);
	float ground_cover = lowland * smoothstep(0.27, 0.64, d1 * 0.55 + d2 * 0.30 + d3 * 0.15);
	vec3 meadow = mix(vec3(0.14, 0.23, 0.08), vec3(0.31, 0.40, 0.16), 0.45 * d2 + 0.55 * d3);
	float grass_detail = lowland * (1.0 - smoothstep(100.0, 720.0, camera_distance));
	if (grass_detail > 0.0) {
		float tufts = texture(detail_noise, w_pos.xz / vec2(3.9, 2.8) + vec2(0.29, 0.52)).r;
		float blades = texture(detail_noise, w_pos.xz / vec2(0.64, 0.39)).r;
		float shimmer = smoothstep(0.45, 0.72, tufts * 0.72 + blades * 0.28);
		meadow *= mix(1.0, 0.77 + shimmer * 0.43, grass_detail);
		vec3 soil = mix(vec3(0.22, 0.23, 0.13), vec3(0.32, 0.28, 0.16), d2);
		meadow = mix(meadow, soil, grass_detail * 0.40 * (1.0 - smoothstep(0.24, 0.44, tufts + d3 * 0.09)));
	}
	col = mix(col, meadow, ground_cover);
	col = mix(col, mix(rock, canyon_rock, cm), rock_t);

	// 雪线
	float snow_t = smoothstep(snow_line - 90.0, snow_line + 130.0, h + (d1 - 0.5) * 280.0) * (1.0 - smoothstep(0.30, 0.58, slope));
	col = mix(col, snow, snow_t);

	// 低处的湿砾石随岸坡和高度渐变到干燥的沙土。
	vec3 gravel = mix(vec3(0.25, 0.22, 0.17), vec3(0.49, 0.43, 0.33), 0.34 * d2 + 0.66 * d3);
	vec3 sand = mix(vec3(0.46, 0.36, 0.22), vec3(0.71, 0.62, 0.43), 0.38 * d2 + 0.62 * d3);
	gravel = mix(gravel, sand, limestone);
	gravel = mix(gravel, rock * 0.84, basalt);
	float wet = 1.0 - smoothstep(0.1, 2.7, h + (d2 - 0.5) * 2.1);
	float shore = 1.0 - smoothstep(2.0, 10.5 + 2.5 * limestone, h + (d2 - 0.5) * 5.4);
	vec3 shore_color = mix(gravel, col, rock_t * 0.58);
	shore_color *= mix(vec3(1.0), vec3(0.56, 0.65, 0.65), wet * 0.73);
	col = mix(col, shore_color, shore);
	col = mix(vec3(0.11, 0.17, 0.16), col, smoothstep(-6.0, 0.0, h));

	ALBEDO = col * (0.90 + 0.20 * d1);
	ROUGHNESS = mix(mix(0.96, 0.79, rock_t), 0.52, max(snow_t, wet * shore));
	SPECULAR = mix(0.25, 0.40, wet * shore);
	AO = 1.0 - 0.29 * crevices;
	AO_LIGHT_AFFECT = 0.28;

	// 近处细节法线
	float near_fade = 1.0 - smoothstep(230.0, 1500.0, camera_distance);
	if (near_fade > 0.0) {
		vec3 t1 = texture(detail_normal, w_pos.xz / 53.0).xyz * 2.0 - 1.0;
		vec3 t2 = texture(detail_normal, w_pos.xz / 8.5).xyz * 2.0 - 1.0;
		vec2 dn = t1.xy + t2.xy * 0.6;
		vec3 relief = vec3(dn.x, 0.0, dn.y);
		if (rock_t > 0.0) {
			vec2 zy = texture(detail_normal, w_pos.zy / 11.0).xy * 2.0 - 1.0;
			vec2 xy = texture(detail_normal, w_pos.xy / 11.0).xy * 2.0 - 1.0;
			vec3 wall_relief = relief * rock_weights.y
				+ vec3(0.0, zy.y, zy.x) * rock_weights.x
				+ vec3(xy.x, xy.y, 0.0) * rock_weights.z;
			relief = mix(relief, wall_relief, rock_t);
		}
		relief -= n * dot(relief, n);
		vec3 nd = normalize(n + relief * mix(0.23, 0.43, rock_t) * near_fade);
		NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
	}
}
