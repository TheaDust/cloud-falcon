@tool
extends MeshInstance3D
## 跑道面与路肩共用机场数据定义的尺寸。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")


func _ready() -> void:
	var size := Vector2(TerrainData.RUNWAY_WIDTH, TerrainData.RUNWAY_LENGTH)
	var surface_mesh: PlaneMesh = mesh
	var shoulder_mesh: PlaneMesh = $RunwayShoulder.mesh
	surface_mesh.size = size
	shoulder_mesh.size = size + Vector2(18.0, 44.0)

	var surface: ShaderMaterial = material_override
	surface.set_shader_parameter("length_m", size.y)
	surface.set_shader_parameter("width_m", size.x)


func configure(airport_angle: float, detail_noise: Texture2D, detail_normal: Texture2D) -> ShaderMaterial:
	var surface: ShaderMaterial = material_override
	surface.set_shader_parameter("detail_noise", detail_noise)
	surface.set_shader_parameter("detail_normal", detail_normal)
	var is_north_south := absf(airport_angle) > 0.4
	surface.set_shader_parameter("heading_a", 18 if is_north_south else 9)
	surface.set_shader_parameter("heading_b", 36 if is_north_south else 27)

	var shoulder: StandardMaterial3D = $RunwayShoulder.material_override
	shoulder.albedo_texture = detail_noise
	shoulder.normal_texture = detail_normal
	return surface
