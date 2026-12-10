shader_type spatial;

void fragment() {
	// A softer blue highlight follows the angle of each opaque pane.
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, 3.0);
	ALBEDO = mix(vec3(0.025, 0.047, 0.061), vec3(0.072, 0.126, 0.170), fresnel);
	ROUGHNESS = 0.21;
	METALLIC = 0.25;
	SPECULAR = 0.56;
}
