shader_type spatial;
render_mode unshaded, blend_mix, cull_front, depth_test_disabled, depth_draw_never, fog_disabled;

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;
uniform sampler2D detail_tex : repeat_enable, filter_linear;
uniform vec4 tint : source_color = vec4(1.0);
uniform float density = 0.004;
uniform int layer = 0; // 0 云体，1 雨幕，2 贴地雾
uniform vec4 sunlight : source_color = vec4(1.0);
uniform vec3 sun_dir;
instance uniform vec2 noise_offset;
uniform float daylight = 1.0;
uniform float fog_density = 0.00007;
uniform vec4 fog_color : source_color = vec4(0.66, 0.77, 0.90, 1.0);
instance uniform float flash = 0.0;
instance uniform float strength = 1.0;

varying vec3 world_position;
varying flat vec3 center;
varying flat vec3 inverse_x;
varying flat vec3 inverse_y;
varying flat vec3 inverse_z;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	center = MODEL_MATRIX[3].xyz;
	vec3 axis_x = MODEL_MATRIX[0].xyz;
	vec3 axis_y = MODEL_MATRIX[1].xyz;
	vec3 axis_z = MODEL_MATRIX[2].xyz;
	inverse_x = axis_x / dot(axis_x, axis_x);
	inverse_y = axis_y / dot(axis_y, axis_y);
	inverse_z = axis_z / dot(axis_z, axis_z);
}

vec3 volume_space(vec3 offset) {
	return vec3(dot(offset, inverse_x), dot(offset, inverse_y), dot(offset, inverse_z));
}

void fragment() {
	vec3 eye = volume_space(CAMERA_POSITION_WORLD - center);
	vec3 ray = volume_space(normalize(world_position - CAMERA_POSITION_WORLD));
	float scale_factor = length(ray);
	vec3 direction = ray / scale_factor;
	float center_dist = -dot(eye, direction);
	vec3 closest = eye + direction * center_dist;
	float radius_sq = 1.0 - dot(closest, closest);
	if (radius_sq <= 0.0) {
		discard;
	}
	float extent = sqrt(radius_sq);
	float start = max(center_dist - extent, 0.0);
	float end = center_dist + extent;
	float depth = texture(depth_texture, SCREEN_UV).r;
	if (depth > 0.00001) {
		vec4 scene_point = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		float scene_distance = length(scene_point.xyz / scene_point.w);
		end = min(end, scene_distance * scale_factor);
	}
	if (end <= start) {
		discard;
	}

	// 椭球只作为采样边界，云底、云顶和横向覆盖各自衰减。
	float step_size = (end - start) / 6.0;
	float optical_depth = 0.0;
	float height_sum = 0.0;
	float sun_side = 0.0;
	for (int i = 0; i < 6; i++) {
		vec3 p = eye + direction * (start + (float(i) + 0.5) * step_size);
		vec2 uv = p.xz * 0.48 + noise_offset;
		vec3 n = textureLod(detail_tex, uv, 0.0).rgb;
		float cover = 0.72 * n.r + 0.28 * n.g;
		float radial = dot(p.xz, p.xz);
		float envelope = 1.0 - smoothstep(0.36, 1.0, dot(p, p));
		float sample_density;
		if (layer == 0) {
			vec3 fine = textureLod(detail_tex, 2.7 * uv + p.y * vec2(0.21, -0.16), 0.0).rgb;
			float erosion = 0.48 * fine.r + 0.32 * fine.g + 0.20 * fine.b - 0.5;
			float mass = cover + 0.66 * erosion - 0.36 * radial;
			float base = smoothstep(-0.70, -0.18, p.y + erosion * 0.58 + (cover - 0.5) * 0.43);
			float top = 1.0 - smoothstep(-0.06, 0.44, p.y - (mass - 0.43) * 1.65);
			sample_density = envelope * base * top * smoothstep(0.22, 0.64, mass);
			sun_side += sample_density * dot(p.xz, sun_dir.xz);
		} else if (layer == 1) {
			// 垂向一致的雨丝，顶部融到云底。
			float streak = textureLod(detail_tex, 3.2 * uv + p.y * vec2(0.065, 0.015), 0.0).r;
			sample_density = envelope * smoothstep(0.12, 0.78, cover + 0.42 * streak - 0.58 * radial);
		} else {
			// 地表深度截断雾层。近水面最浓，沿高度迅速变淡。
			float bank = smoothstep(0.10, 0.65, cover + 0.28 * n.b - 0.47 * radial);
			float falloff = 1.0 - smoothstep(-0.32, 0.38 + 0.38 * cover, p.y);
			sample_density = envelope * bank * falloff;
		}
		optical_depth += sample_density;
		height_sum += p.y * sample_density;
	}
	float inv_depth = 1.0 / max(optical_depth, 0.001);
	float light = smoothstep(-0.36, 0.56, (height_sum + 0.48 * sun_side) * inv_depth);
	// 暮光时地表先入暗，低云保留暖色天光；夜间只剩环境散射。
	float direct = smoothstep(-0.04, 0.28, sun_dir.y);
	vec3 shadow = mix(fog_color.rgb, vec3(0.44, 0.52, 0.64), direct);
	vec3 lit = mix(fog_color.rgb * 1.3, sunlight.rgb * 1.15, 0.45 + 0.55 * direct);
	vec3 day_color = tint.rgb * mix(shadow, lit, light);
	vec3 night_color = fog_color.rgb * mix(0.85, 1.85, light);
	vec3 color = mix(night_color, day_color, daylight);
	if (layer == 2) {
		color = mix(color, fog_color.rgb, 0.62);
	}
	color += vec3(0.54, 0.67, 1.0) * flash;
	float visibility = exp(-0.7 * fog_density * start / scale_factor);
	ALBEDO = mix(fog_color.rgb, color, 0.45 + 0.55 * visibility);
	float range_fade = 1.0 - smoothstep(18000.0, 24000.0, distance(CAMERA_POSITION_WORLD, center));
	ALPHA = strength * range_fade * visibility * (1.0 - exp(-optical_depth * step_size * density / scale_factor));
}
