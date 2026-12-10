shader_type spatial;
// 跑道：沥青底 + 边线 / 中线虚线 / 入口斑马线 / 接地区标志。

uniform float length_m = 1300.0;
uniform float width_m = 46.0;
uniform float wetness = 0.0;

float line(float v, float center, float half_w) {
	return 1.0 - smoothstep(half_w - 0.12, half_w + 0.12, abs(v - center));
}

void fragment() {
	float across = (UV.x - 0.5) * width_m;      // 横向（米），0 为中线
	float along = UV.y * length_m;              // 纵向（米）
	float abs_across = abs(across);

	vec3 asphalt = vec3(0.105, 0.108, 0.115);
	// 轮胎擦痕
	float rubber = (1.0 - smoothstep(2.0, 9.0, abs_across)) * (1.0 - smoothstep(0.0, 380.0, abs(along - length_m * 0.5) - 200.0));
	asphalt *= 1.0 - 0.22 * rubber * step(0.5, fract(across * 0.31 + along * 0.013));

	float paint = 0.0;
	// 边线
	paint = max(paint, line(abs_across, width_m * 0.5 - 1.5, 0.45));
	// 中线虚线：30 m 线段 + 20 m 间隔
	paint = max(paint, line(across, 0.0, 0.4) * step(fract(along / 50.0), 0.6));
	// 两端入口斑马线：长 30 m，8 条
	float ends = min(along, length_m - along);
	float stripe = step(fract(across / 4.6 + 0.5), 0.52) * step(abs_across, width_m * 0.5 - 3.5);
	paint = max(paint, stripe * step(ends, 36.0) * step(8.0, ends));
	// 接地区标志：距入口 150 m 与 300 m
	paint = max(paint, step(abs_across, 9.0) * step(5.5, abs_across) * line(ends, 150.0, 11.0));
	paint = max(paint, step(abs_across, 9.0) * step(5.5, abs_across) * line(ends, 300.0, 11.0));
	// 跑道号位置的两条引导线
	paint = max(paint, step(abs_across, 6.0) * step(4.5, abs_across) * line(ends, 60.0, 4.0));

	vec3 col = mix(asphalt, vec3(0.78, 0.78, 0.75), paint);
	ALBEDO = col * mix(1.0, 0.66, wetness);
	ROUGHNESS = mix(mix(0.88, 0.6, paint), 0.30, wetness);
	SPECULAR = mix(0.3, 0.50, wetness);
}
