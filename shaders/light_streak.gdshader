shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

// 四边形沿模型的 +Z 轴展开。宽度用像素计算，深度仍由场景遮挡。
uniform vec3 tint : source_color = vec3(1.0, 0.64, 0.23);
uniform bool flare = false;
varying vec3 screen_offset;
varying flat float span;
varying flat float radius;

void vertex() {
	vec3 a = MODELVIEW_MATRIX[3].xyz;
	vec3 b = a + MODELVIEW_MATRIX[2].xyz;
	// 穿过相机时先裁掉背面的部分，防止投影翻转成贯穿屏幕的亮线。
	float near_z = -0.08;
	if (max(a.z, b.z) > near_z && min(a.z, b.z) < near_z) {
		vec3 cut = mix(a, b, (near_z - a.z) / (b.z - a.z));
		if (a.z > near_z) { a = cut; } else { b = cut; }
	}
	vec4 head = PROJECTION_MATRIX * vec4(a, 1.0);
	vec4 tail = PROJECTION_MATRIX * vec4(b, 1.0);
	vec2 delta = (tail.xy / max(tail.w, 0.001) - head.xy / max(head.w, 0.001)) * VIEWPORT_SIZE * 0.5;
	span = length(delta);
	vec2 axis = span > 0.001 ? delta / span : vec2(1.0, 0.0);
	float pixels = abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y * 0.5 / max(head.w, 0.1);
	radius = clamp(length(MODELVIEW_MATRIX[0].xyz) * pixels * 0.23, flare ? 0.6 : 1.05, flare ? 26.0 : 5.0);
	float margin = radius * 7.0;
	vec2 offset = (UV - 0.5) * (2.0 * margin);
	vec4 clip = mix(head, tail, UV.x);
	clip.xy += (axis * offset.x + vec2(-axis.y, axis.x) * offset.y) * 2.0 * clip.w / VIEWPORT_SIZE;
	POSITION = clip;
	// 抵消透视插值，保证沿屏幕的衰减在斜视和追尾时都连续。
	screen_offset = vec3(offset.x + UV.x * span, offset.y, 1.0) * clip.w;
}

void fragment() {
	vec2 p = screen_offset.xy / screen_offset.z / radius;
	float t = clamp(p.x * radius / max(span, radius), 0.0, 1.0);
	float heat = 1.0 - t;
	float d = length(vec2(min(p.x, 0.0), p.y));
	float core = exp2(-d * d * 2.8) * heat * heat * (flare ? 1.0 : heat);
	float haze = exp2(-d * d * 0.22) * heat;
	float hotspot = exp2(-dot(p, p) * 0.38);
	float shimmer = 0.94 + 0.06 * sin(TIME * 73.0 + t * 29.0);
	vec3 white = mix(tint, vec3(1.0, 0.94, 0.76), 0.85 * heat);
	vec3 ember = tint * mix(vec3(1.0), vec3(1.0, 0.28, 0.06), t);
	ALBEDO = (white * (3.9 * core + 2.1 * hotspot) + ember * (0.76 * haze + 0.52 * exp2(-dot(p,p) * 0.083))) * shimmer;
	ALPHA = 1.0;
}
