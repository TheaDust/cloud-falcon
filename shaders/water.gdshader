shader_type spatial;
// 海面 / 河面：按水深混合浅滩和深水，叠加岸边细浪与飞行尾波。

uniform sampler2D ripple : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D terrain_height : repeat_disable, filter_nearest;
uniform float world_size = 32768.0;
uniform vec3 deep_color : source_color = vec3(0.028, 0.15, 0.20);
uniform vec3 shallow_color : source_color = vec3(0.20, 0.40, 0.32);
uniform vec4 wake_path = vec4(0.0, 0.0, 0.0, -1.0);
uniform float wake_strength = 0.0;
uniform float wake_length = 100.0;

varying vec3 w_pos;

float water_depth(vec2 map_uv) {
	if (any(lessThan(map_uv, vec2(0.0))) || any(greaterThan(map_uv, vec2(1.0)))) {
		return 40.0;
	}
	ivec2 size_px = textureSize(terrain_height, 0);
	vec2 grid = map_uv * vec2(size_px - 1);
	ivec2 cell = min(ivec2(grid), size_px - 2);
	vec2 offset = grid - vec2(cell);
	// 与地形网格使用同一条对角线，避免浅水和泡沫越过可见岸边。
	ivec2 corner = offset.x > offset.y ? ivec2(1, 0) : ivec2(0, 1);
	float low = texelFetch(terrain_height, cell, 0).r;
	float side = texelFetch(terrain_height, cell + corner, 0).r;
	float high = texelFetch(terrain_height, cell + 1, 0).r;
	float height = low + (side - low) * max(offset.x, offset.y) + (high - side) * min(offset.x, offset.y);
	return max(0.0, -height);
}

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv1 = w_pos.xz / 96.0 + TIME * vec2(0.010, 0.006);
	vec2 uv2 = w_pos.xz / 21.0 - TIME * vec2(0.008, 0.014);
	vec3 n1 = texture(ripple, uv1).xyz * 2.0 - 1.0;
	vec3 n2 = texture(ripple, uv2).xyz * 2.0 - 1.0;
	float depth = water_depth(w_pos.xz / world_size + 0.5);
	float distance_to_eye = length(VERTEX);
	float near_detail = 1.0 - smoothstep(85.0, 480.0, distance_to_eye);
	float open_water = smoothstep(0.2, 9.0, depth);
	vec2 surface_normal = n1.xy * mix(0.38, 0.88, open_water) + n2.xy * 0.55;
	if (near_detail > 0.0) {
		vec2 capillary_uv = w_pos.xz / vec2(4.7, 3.1) + TIME * vec2(0.018, -0.029);
		vec2 capillary = texture(ripple, capillary_uv).xy * 2.0 - 1.0;
		surface_normal += capillary * (0.25 * near_detail);
	}
	float wave = sin(depth * 2.8 - TIME * 1.55 + n1.x * 1.25 + n2.y * 0.6);
	float ripples = smoothstep(0.62, 0.98, wave) * smoothstep(-0.52, 0.36, n2.y + n1.x * 0.4);
	float edge = smoothstep(0.06, 0.38, depth) * (1.0 - smoothstep(0.65, 2.8, depth)) * ripples;
	float bay = smoothstep(7950.0, 9550.0, w_pos.x);
	float shelf = bay * (1.0 - smoothstep(7.5, 24.0, depth));
	float headland = smoothstep(7800.0, 10400.0, -w_pos.x);
	vec2 wake_normal = vec2(0.0);
	float foam = 0.0;
	float disturbance_tint = 0.0;
	if (wake_strength > 0.0 && depth > 0.0) {
		vec2 travel = wake_path.zw;
		vec2 side = vec2(-travel.y, travel.x);
		vec2 offset = w_pos.xz - wake_path.xy;
		float aft = -dot(offset, travel);
		float across = dot(offset, side);
		float depth_fade = smoothstep(0.0, 0.8, depth);
		if (aft > -30.0 && aft < 20.0 && abs(across) < 17.0) {
			float footprint = smoothstep(-30.0, -7.0, aft) * (1.0 - smoothstep(3.0, 20.0, aft));
			footprint *= (1.0 - smoothstep(3.0, 17.0, abs(across))) * wake_strength * depth_fade;
			float surface_ripple = sin(across * 0.92 + aft * 0.58 - TIME * 3.0 + n2.y * 2.2);
			wake_normal = footprint * surface_ripple * (0.5 * side + 0.3 * travel);
			disturbance_tint = footprint * (0.10 + 0.26 * smoothstep(-0.65, 0.7, surface_ripple));
		}
		if (aft > 1.0 && aft < wake_length && abs(across) < 12.0 + aft * 0.40) {
			float envelope = smoothstep(1.0, 8.0, aft) * (1.0 - smoothstep(wake_length * 0.25, wake_length, aft));
			envelope *= depth_fade;
			float width = 1.2 + aft * 0.047;
			float arm = abs(across) - (1.1 + aft * 0.17 + aft * aft * 0.0006);
			float arms = 1.0 - smoothstep(0.0, width, abs(arm));
			float phase = arm * 2.1 - aft * 0.09 - TIME * 3.4 + sin(aft * 0.32 + across * 0.18) * 0.65 + n2.x * 1.8;
			float crest = smoothstep(0.36, 0.94, sin(phase));
			float foam_breakup = 0.30 + 0.70 * smoothstep(-0.70, 0.62, sin(aft * 0.78 + across * 0.32 + n1.y * 4.0));
			float center = (1.0 - smoothstep(0.25, 2.2 + aft * 0.025, abs(across))) * smoothstep(-0.18, 0.42, n2.y + n1.x);
			float disturbance = 1.0 - smoothstep(width, 2.8 * width, abs(arm));
			float foam_strength = smoothstep(0.25, 0.95, wake_strength);
			foam = envelope * foam_strength * (arms * crest * foam_breakup * 0.76 + center * 0.48);
			wake_normal += envelope * wake_strength * disturbance * cos(phase) * (side * sign(across) + travel * 0.22) * 0.68;
		}
	}
	vec3 nm = normalize(vec3(surface_normal + wake_normal, 1.4));
	NORMAL_MAP = nm * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.55;
	vec3 water_color = mix(shallow_color, deep_color, smoothstep(0.2, 17.0, depth));
	vec3 sediment = mix(vec3(0.18, 0.20, 0.15), vec3(0.35, 0.32, 0.23), smoothstep(-0.35, 0.40, n2.x));
	if (shelf > 0.0) {
		float shoal = smoothstep(-0.28, 0.58, n1.x * 0.68 + n2.y * 0.32);
		vec3 turquoise = mix(vec3(0.034, 0.29, 0.29), vec3(0.16, 0.59, 0.49), shoal);
		water_color = mix(water_color, turquoise, 0.84 * shelf);
		sediment = mix(sediment, vec3(0.43, 0.43, 0.29), shelf);
	}
	water_color = mix(water_color, sediment, 0.60 * exp(-0.72 * depth));
	water_color = mix(water_color, vec3(0.62, 0.74, 0.70), edge * (0.42 + 0.24 * max(bay, headland)));
	water_color = mix(water_color, vec3(0.21, 0.40, 0.48), disturbance_tint);
	ALBEDO = mix(water_color, vec3(0.64, 0.79, 0.81), foam);
	EMISSION = vec3(0.035, 0.052, 0.056) * foam;
	float base_roughness = mix(0.18, 0.09, open_water) + 0.055 * (1.0 - near_detail);
	ROUGHNESS = mix(base_roughness, 0.37, max(edge * 0.72, foam));
	METALLIC = 0.0;
	SPECULAR = 0.58;
}
