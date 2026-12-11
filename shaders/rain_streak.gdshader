shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform;

uniform vec3 rain_color : source_color = vec3(0.76, 0.81, 0.85);
uniform vec3 camera_velocity = vec3(0.0);
uniform float fall_speed = 13.0;
uniform float rain_opacity = 0.0;

varying float distance_fade;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 to_eye = CAMERA_POSITION_WORLD - origin;
	vec3 particle_y = MODEL_MATRIX[1].xyz;
	float size = length(particle_y);
	// 雨线沿粒子相对相机的运动方向展开。
	vec3 relative_fall = normalize(particle_y) * fall_speed - camera_velocity;
	float speed = length(relative_fall);
	vec3 along = relative_fall / max(speed, 0.001);
	vec3 across = cross(along, to_eye);
	across /= max(length(across), 0.001);
	float streak_length = clamp(0.06 + speed * 0.0065, 0.13, 0.46);
	vec3 point = origin + size * (along * VERTEX.y * streak_length + across * VERTEX.x);
	VERTEX = (VIEW_MATRIX * vec4(point, 1.0)).xyz;

	float distance_to_eye = length(to_eye);
	distance_fade = smoothstep(1.1, 4.2, distance_to_eye) * (1.0 - smoothstep(18.0, 40.0, distance_to_eye));
}

void fragment() {
	float width = mix(0.30, 0.50, 1.0 - UV.y);
	float soft_edge = 1.0 - smoothstep(0.0, width, abs(UV.x - 0.5));
	float taper = smoothstep(0.0, 0.20, UV.y) * (1.0 - smoothstep(0.24, 1.0, UV.y));
	ALBEDO = rain_color;
	ALPHA = soft_edge * taper * distance_fade * rain_opacity;
}
