shader_type spatial;
render_mode blend_mix, depth_draw_never, unshaded, cull_disabled;

uniform vec4 cloud_tint : source_color = vec4(0.95, 0.97, 1.0, 1.0);
uniform float cloud_alpha = 0.42;

varying float v_seed;
varying float v_cam_dist;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		v += amp * value_noise(p);
		p *= 2.04;
		amp *= 0.5;
	}
	return v;
}

void vertex() {
	v_seed = INSTANCE_CUSTOM.x;
	// Billboard matrix facing camera while keeping per-instance scale.
	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	vec3 cam_right = normalize(INV_VIEW_MATRIX[0].xyz);
	vec3 cam_up = normalize(INV_VIEW_MATRIX[1].xyz);
	vec3 billboard_pos = world_origin + cam_right * (VERTEX.x * sx) + cam_up * (VERTEX.y * sy);
	vec4 view_pos = VIEW_MATRIX * vec4(billboard_pos, 1.0);
	v_cam_dist = length(view_pos.xyz);
	POSITION = PROJECTION_MATRIX * view_pos;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	// Flatten bottom slightly so clouds sit naturally like cumulus puffs.
	vec2 shaped = vec2(p.x * 0.92, p.y < 0.0 ? p.y * 1.25 : p.y * 1.05);
	float radial = length(shaped);
	float n = fbm(UV * 3.1 + vec2(v_seed * 13.7, v_seed * 7.3) + vec2(TIME * 0.008, 0.0));
	float density = smoothstep(0.95, 0.25, radial + (n - 0.5) * 0.42);
	// Softly fade out when camera flies inside or very close to the quad.
	float near_fade = smoothstep(45.0, 210.0, v_cam_dist);
	float far_fade = 1.0 - smoothstep(14000.0, 28000.0, v_cam_dist);
	float alpha = density * cloud_alpha * near_fade * far_fade;
	if (alpha < 0.004) {
		discard;
	}
	// Subtle vertical self-shadowing: brighter top, cooler underside.
	float top_light = smoothstep(-0.7, 0.85, p.y + (n - 0.5) * 0.3);
	vec3 under = cloud_tint.rgb * vec3(0.76, 0.80, 0.86);
	ALBEDO = mix(under, cloud_tint.rgb, top_light);
	ALPHA = alpha;
}
