shader_type spatial;
render_mode blend_mix, cull_front, depth_test_disabled, depth_draw_never, unshaded;

uniform sampler2D depth_texture : hint_depth_texture, filter_linear;
uniform sampler2D coverage_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D detail_tex : repeat_enable, filter_linear_mipmap;

uniform vec3 sun_dir = vec3(0.5, 0.6, 0.4);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.88);
uniform vec3 sky_top_color : source_color = vec3(0.17, 0.38, 0.76);
uniform vec3 sky_horizon_color : source_color = vec3(0.66, 0.77, 0.90);
uniform vec3 fog_color : source_color = vec3(0.66, 0.77, 0.90);
uniform float fog_density = 0.0001;
uniform float cloud_cover = 0.45;
uniform float daylight = 1.0;
uniform float twilight = 0.0;
uniform vec2 wind_offset = vec2(0.0);

const float CLOUD_BOTTOM = 1020.0;
const float CLOUD_TOP = 1760.0;
const float CLOUD_TILE_SIZE = 16000.0;
const float CIRRUS_ALT = 4400.0;
const float MAX_DIST = 25000.0;

varying vec3 v_world_pos;

float ign(vec2 px) {
	return fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));
}

float remap(float v, float lo, float hi, float nlo, float nhi) {
	return nlo + (clamp(v, lo, hi) - lo) / max(hi - lo, 1e-5) * (nhi - nlo);
}

float hg(float cos_theta, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * 3.14159265 * pow(max(1.0 + g2 - 2.0 * g * cos_theta, 0.02), 1.5));
}

vec3 sample_detail_3d(vec3 uvw) {
	float y_slice = uvw.y * 12.0;
	float s0 = floor(y_slice);
	float f = y_slice - s0;
	f = f * f * (3.0 - 2.0 * f);
	vec2 uv0 = uvw.xz + vec2(s0 * 0.371, s0 * 0.619);
	vec2 uv1 = uvw.xz + vec2((s0 + 1.0) * 0.371, (s0 + 1.0) * 0.619);
	return mix(texture(detail_tex, uv0).rgb, texture(detail_tex, uv1).rgb, f);
}

float sample_cloud(vec3 p, vec3 ro, bool detailed) {
	vec2 delta = p.xz - ro.xz;
	float horiz_sq = dot(delta, delta);
	float y_eff = p.y + horiz_sq * 0.00000034;
	if (y_eff <= CLOUD_BOTTOM || y_eff >= CLOUD_TOP) {
		return 0.0;
	}
	float h = (y_eff - CLOUD_BOTTOM) / (CLOUD_TOP - CLOUD_BOTTOM);

	vec2 cov_uv = (p.xz - wind_offset) / CLOUD_TILE_SIZE;
	vec2 cov = texture(coverage_tex, cov_uv).rg;
	float base_threshold = mix(0.64, 0.14, cloud_cover);
	float local_cov = clamp((cov.r - base_threshold) / max(1.0 - base_threshold, 0.18), 0.0, 1.0);
	local_cov = smoothstep(0.0, 0.65, local_cov);
	if (local_cov <= 0.004) {
		return 0.0;
	}

	// 积云垂直剖面：平底圆顶，云量越厚顶越耸
	float top_h = mix(0.55, 0.98, clamp(local_cov * 0.65 + cov.g * 0.45, 0.0, 1.0));
	float height_grad = smoothstep(0.0, 0.16, h) * (1.0 - smoothstep(top_h * 0.48, top_h, h));
	if (height_grad <= 0.004) {
		return 0.0;
	}

	vec3 base_uvw = vec3(p.x - wind_offset.x * 0.85, y_eff * 2.2, p.z - wind_offset.y * 0.85) / 4200.0;
	vec3 d_base = sample_detail_3d(base_uvw);
	float base_fbm = d_base.r * 0.56 + d_base.g * 0.44;
	float base_shape = remap(base_fbm, 1.0 - local_cov * 0.88, 1.0, 0.0, 1.0) * height_grad;
	if (base_shape <= 0.004) {
		return 0.0;
	}

	float density = base_shape;
	if (detailed) {
		vec3 fine_uvw = vec3(p.x - wind_offset.x * 1.15, y_eff * 2.0, p.z - wind_offset.y * 1.15) / 1450.0;
		vec3 d_fine = sample_detail_3d(fine_uvw);
		float erosion = mix(d_fine.b, 1.0 - d_fine.g, 0.35);
		float erode_weight = mix(0.24, 0.12, h);
		density = remap(density, erosion * erode_weight, 1.0, 0.0, 1.0);
	}

	float density_scale = mix(0.022, 0.048, cloud_cover);
	return max(density, 0.0) * density_scale;
}

float light_march(vec3 p, vec3 ro, vec3 sdir) {
	float od = 0.0;
	float prev = 0.0;
	for (int i = 0; i < 4; i++) {
		float dist = i == 0 ? 40.0 : (i == 1 ? 105.0 : (i == 2 ? 210.0 : 370.0));
		float step_len = dist - prev;
		prev = dist;
		float d = sample_cloud(p + sdir * dist, ro, i == 0);
		od += d * step_len;
	}
	return od;
}

vec4 eval_cirrus(vec3 ro, vec3 rd, float scene_dist) {
	float cover_fade = 1.0 - smoothstep(0.60, 0.90, cloud_cover);
	if (rd.y <= 0.015 || cover_fade == 0.0) {
		return vec4(0.0);
	}
	float t = (CIRRUS_ALT - ro.y) / rd.y;
	if (t <= 0.0 || t >= scene_dist || t > 38000.0) {
		return vec4(0.0);
	}
	vec2 pos = ro.xz + rd.xz * t - wind_offset * 0.45;
	vec2 warp = vec2(texture(detail_tex, pos / 18000.0).r, texture(detail_tex, pos / 18000.0 + 0.37).g) * 1400.0;
	vec2 uv1 = (pos + warp) / vec2(12000.0, 4200.0);
	vec2 uv2 = (pos - warp * 0.5) / vec2(4400.0, 1600.0) + vec2(0.17, 0.43);
	float streak = texture(detail_tex, uv1).r * 0.62 + texture(detail_tex, uv2).b * 0.38;
	float cov = texture(coverage_tex, pos / 24000.0 + vec2(0.31, 0.12)).g;
	float alpha = smoothstep(0.58, 0.88, streak * 0.78 + cov * 0.32);
	alpha *= smoothstep(0.015, 0.16, rd.y) * cover_fade;
	alpha *= mix(0.14, 0.28, daylight);
	vec3 day_c = mix(vec3(0.86, 0.91, 0.98), sun_color * 1.05, 0.45 + 0.45 * twilight);
	vec3 col = mix(vec3(0.18, 0.24, 0.36), day_c, daylight);
	return vec4(col, clamp(alpha, 0.0, 0.42));
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 rd = normalize(v_world_pos - ro);

	float raw_depth = texture(depth_texture, SCREEN_UV).x;
	float scene_dist = MAX_DIST;
	if (raw_depth > 0.00001) {
		vec4 clip_p = vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
		vec4 view_p = INV_PROJECTION_MATRIX * clip_p;
		view_p.xyz /= view_p.w;
		scene_dist = min(length(view_p.xyz), MAX_DIST);
	}

	float t0 = 0.0;
	float t1 = scene_dist;
	if (abs(rd.y) > 0.0002) {
		float ta = (CLOUD_BOTTOM - 210.0 - ro.y) / rd.y;
		float tb = (CLOUD_TOP - ro.y) / rd.y;
		t0 = max(0.0, min(ta, tb));
		t1 = min(scene_dist, max(ta, tb));
	} else {
		if (ro.y < CLOUD_BOTTOM - 210.0 || ro.y > CLOUD_TOP) {
			t1 = -1.0;
		}
	}

	vec3 accum_light = vec3(0.0);
	float transmittance = 1.0;

	if (t1 > t0 + 1.0) {
		float span = min(t1 - t0, MAX_DIST);
		float jitter = ign(FRAGCOORD.xy);
		float coarse_step = clamp(span / 38.0, 55.0, 220.0);
		float fine_step = clamp(span / 56.0, 30.0, 120.0);
		float t = t0 + coarse_step * jitter;
		vec3 sdir = normalize(sun_dir);
		float cos_theta = dot(rd, sdir);
		float phase = mix(hg(cos_theta, 0.62), hg(cos_theta, -0.22), 0.36);
		float phase_norm = clamp(0.75 + phase * 1.15, 0.72, 2.45);

		float storm = smoothstep(0.45, 0.90, cloud_cover);
		float sun_dim = mix(1.0, 0.42, storm);
		float direct_power = clamp(daylight * 1.15 + twilight * 0.45, 0.0, 1.3) * sun_dim;

		vec3 day_top = mix(vec3(1.02, 1.02, 1.04), vec3(0.62, 0.67, 0.74), storm);
		vec3 day_bot = mix(sky_horizon_color * vec3(0.68, 0.75, 0.85), vec3(0.32, 0.37, 0.44), storm);
		vec3 amb_top = mix(vec3(0.14, 0.20, 0.32), day_top, daylight);
		vec3 amb_bot = mix(vec3(0.06, 0.10, 0.18), day_bot, daylight);
		amb_top = mix(amb_top, vec3(1.04, 0.68, 0.44), twilight * 0.65);
		amb_bot = mix(amb_bot, vec3(0.46, 0.34, 0.44), twilight * 0.55);

		int empty_count = 0;
		bool in_cloud = false;
		float weighted_dist = 0.0;
		float weight_sum = 0.0;

		for (int i = 0; i < 64; i++) {
			if (t >= t1 || transmittance < 0.025) {
				break;
			}
			vec3 pos = ro + rd * t;
			bool use_detail = in_cloud && t < 7500.0;
			float d = sample_cloud(pos, ro, use_detail);
			if (!in_cloud && d > 0.0004) {
				in_cloud = true;
				empty_count = 0;
				t = max(t0, t - coarse_step * 0.5);
				pos = ro + rd * t;
				d = sample_cloud(pos, ro, t < 7500.0);
			}

			if (d > 0.0004) {
				empty_count = 0;
				float near_clear = smoothstep(14.0, 58.0, t);
				float depth_feather = smoothstep(0.0, 95.0, scene_dist - t);
				float d_eff = d * near_clear * depth_feather;
				if (d_eff > 0.0002) {
					float h_norm = clamp((pos.y - CLOUD_BOTTOM) / (CLOUD_TOP - CLOUD_BOTTOM), 0.0, 1.0);
					vec3 direct_col = vec3(0.0);
					if (direct_power > 0.0) {
						float od = light_march(pos, ro, sdir);
						float beer = mix(exp(-od * 1.10), exp(-od * 0.24) * 0.65, 0.52);
						float powder = 1.0 - exp(-d_eff * 95.0);
						direct_col = sun_color * (0.22 + 1.45 * beer) * mix(0.72, 1.32, powder) * phase_norm * direct_power;
					}
					vec3 ambient_col = mix(amb_bot, amb_top, smoothstep(0.06, 0.84, h_norm));
					vec3 sample_col = mix(ambient_col * 0.82, ambient_col * 0.48 + direct_col, 0.78);

					float step_len = in_cloud ? fine_step : coarse_step;
					float step_t = exp(-d_eff * step_len);
					float contrib = transmittance * (1.0 - step_t);
					accum_light += sample_col * contrib;
					weighted_dist += t * contrib;
					weight_sum += contrib;
					transmittance *= step_t;
				}
				t += fine_step;
			} else {
				empty_count++;
				if (in_cloud && empty_count >= 2) {
					in_cloud = false;
				}
				t += in_cloud ? fine_step : coarse_step;
			}
		}

		if (weight_sum > 0.0001) {
			float avg_dist = weighted_dist / weight_sum;
			float aerial = 1.0 - exp(-avg_dist * max(fog_density * 0.35, 0.000035));
			vec3 cloud_col = accum_light / max(1.0 - transmittance, 0.001);
			vec3 horizon_blend = mix(sky_horizon_color, fog_color, 0.60);
			cloud_col = mix(cloud_col, horizon_blend, clamp(aerial * 0.55, 0.0, 0.62));
			float far_fade = 1.0 - smoothstep(14000.0, MAX_DIST, avg_dist);
			accum_light = cloud_col * (1.0 - transmittance) * far_fade;
			transmittance = mix(1.0, transmittance, far_fade);
		}
	}

	vec4 cirrus = eval_cirrus(ro, rd, scene_dist);
	if (cirrus.a > 0.002) {
		accum_light += transmittance * cirrus.rgb * cirrus.a;
		transmittance *= (1.0 - cirrus.a);
	}

	float final_alpha = clamp(1.0 - transmittance, 0.0, 1.0);
	if (final_alpha < 0.003) {
		discard;
	}
	ALBEDO = accum_light / max(final_alpha, 1e-4);
	ALPHA = final_alpha;
}
