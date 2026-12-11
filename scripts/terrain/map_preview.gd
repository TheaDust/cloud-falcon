@tool
extends Node3D
## 用真实世界坐标绘制编辑器地图，预览网格和标记由数据临时生成。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const GRID_CELLS := 256
const DEEP_WATER := Color("#255077")
const SHALLOW_WATER := Color("#58a7b2")
const LOWLAND := Color("#719554")
const HIGHLAND := Color("#b4a58d")


func _ready() -> void:
	if not Engine.is_editor_hint():
		return
	_add_relief(TerrainData.new())
	for airport: Dictionary in TerrainData.AIRPORTS:
		_add_airport_marker(airport)


func _add_relief(data: TerrainData) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := GRID_CELLS + 1
	var step := TerrainData.SIZE / GRID_CELLS
	for z in side:
		var world_z := z * step - TerrainData.HALF
		for x in side:
			var world_x := x * step - TerrainData.HALF
			var elevation := data.sample_height(world_x, world_z)
			surface.set_color(_height_color(elevation))
			surface.add_vertex(Vector3(world_x, maxf(elevation, 0.0), world_z))

	for z in GRID_CELLS:
		for x in GRID_CELLS:
			var north := z * side + x
			var south := north + side
			surface.add_index(north)
			surface.add_index(north + 1)
			surface.add_index(south + 1)
			surface.add_index(north)
			surface.add_index(south + 1)
			surface.add_index(south)
	surface.generate_normals()

	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.0
	var relief := MeshInstance3D.new()
	relief.name = "Relief"
	relief.mesh = surface.commit()
	relief.material_override = material
	relief.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(relief)


func _height_color(elevation: float) -> Color:
	if elevation <= 0.0:
		return DEEP_WATER.lerp(SHALLOW_WATER, smoothstep(-45.0, 0.0, elevation))
	return LOWLAND.lerp(HIGHLAND, smoothstep(0.0, 1100.0, elevation))


func _add_airport_marker(airport: Dictionary) -> void:
	var center: Vector2 = airport.center
	var color: Color = airport.color
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true

	var strip := PlaneMesh.new()
	# 总览中加宽标记，中心、朝向和长度与实际跑道一致。
	strip.size = Vector2(TerrainData.RUNWAY_LENGTH, 160.0)
	var marker := MeshInstance3D.new()
	marker.name = airport.label + "跑道标记"
	marker.position = Vector3(center.x, float(airport.elevation) + 25.0, center.y)
	marker.rotation.y = -float(airport.angle)
	marker.mesh = strip
	marker.material_override = material
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(marker)

	var title := Label3D.new()
	title.text = airport.label + "机场"
	title.position = Vector3(center.x, float(airport.elevation) + 25.0, center.y + 560.0)
	title.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	title.no_depth_test = true
	title.font_size = 48
	title.pixel_size = 10.0
	title.modulate = color
	add_child(title)
