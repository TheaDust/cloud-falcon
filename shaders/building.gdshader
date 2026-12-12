shader_type spatial;
// 村镇建筑外墙：程序化窗格，夜间随机亮灯。
// 实例自定义数据 INSTANCE_CUSTOM = (面宽, 墙高, 进深, 随机种子) / 64。

uniform float night = 0.0;
uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap;

varying vec3 local_pos;
varying vec3 local_nrm;
varying vec3 size_m;
varying float seed;

void vertex() {
	size_m = INSTANCE_CUSTOM.xyz * 64.0;
	seed = INSTANCE_CUSTOM.w;
	local_pos = VERTEX;
	local_nrm = NORMAL;
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	vec3 p = local_pos * size_m;
	float side_x = step(0.5, abs(local_nrm.x));
	float face_w = mix(size_m.x, size_m.z, side_x);
	float u = mix(p.x, p.z, side_x) / face_w + 0.5;
	float from_top = size_m.y * 0.5 - p.y;
	float is_wall = 1.0 - step(0.5, abs(local_nrm.y));

	// 窗格：横向每开间约 3.2 米，层高 3.4 米，从檐口往下排
	float bays = max(1.0, floor(face_w / 3.2 + 0.5));
	vec2 cell = vec2(u * bays, from_top / 3.4);
	vec2 id = floor(cell);
	vec2 f = fract(cell);
	float px = max(fwidth(cell.x), fwidth(cell.y));
	float sharp = clamp(1.0 - px * 2.2, 0.0, 1.0);
	float win = smoothstep(0.20, 0.27, f.x) * (1.0 - smoothstep(0.73, 0.80, f.x))
		* smoothstep(0.24, 0.31, f.y) * (1.0 - smoothstep(0.66, 0.73, f.y));
	// 远到窗格小于一个像素时淡出成平均覆盖率，避免闪烁
	win = mix(0.26, win, sharp) * is_wall;

	float face = local_nrm.x + local_nrm.z * 2.0;
	float r = hash21(id + vec2(seed * 61.0, face * 17.0));
	// 窗户小于像素时，对亮灯比例与色温也做平均，防止夜景出现亮点闪烁。
	float lit = mix(0.28 + seed * 0.16, step(0.62, r), sharp) * night;
	float warmth = mix(0.5, hash21(id.yx + seed), sharp);

	vec3 wall = COLOR.rgb;
	float grime = texture(detail_noise, vec2(u * face_w, from_top) / 11.0).r;
	wall *= 0.88 + 0.20 * grime;
	// 楼层分隔线
	wall *= 1.0 - 0.12 * (1.0 - smoothstep(0.0, 0.05, f.y)) * is_wall * sharp;

	vec3 glass = mix(vec3(0.09, 0.13, 0.18), vec3(0.20, 0.28, 0.36), mix(0.5, r, sharp));
	ALBEDO = mix(wall, glass, win);
	ROUGHNESS = mix(0.88, 0.18, win);
	SPECULAR = mix(0.30, 0.65, win);
	EMISSION = mix(vec3(1.0, 0.63, 0.28), vec3(1.0, 0.83, 0.58), warmth) * lit * win * 1.15;
}
