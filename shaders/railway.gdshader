shader_type spatial;

varying vec2 track;

void vertex() {
	track = VERTEX.xz * vec2(INSTANCE_CUSTOM.x, 7.8);
}

void fragment() {
	float lateral = abs(track.y);
	float pixel = fwidth(track.y);
	float sleeper = step(abs(fract(track.x / 1.2) - 0.5), 0.18) * step(lateral, 1.8);
	float rail = 1.0 - smoothstep(0.09, 0.12 + pixel, abs(lateral - 1.05));
	vec3 ballast = vec3(0.15, 0.137, 0.126);
	vec3 wood = vec3(0.065, 0.043, 0.03);
	vec3 bed = mix(ballast, wood, sleeper * (1.0 - smoothstep(0.25, 0.9, fwidth(track.x))));
	rail *= 1.0 - smoothstep(0.4, 2.0, pixel);
	ALBEDO = mix(bed, vec3(0.48, 0.5, 0.53), rail);
	ROUGHNESS = mix(0.95, 0.34, rail);
}
