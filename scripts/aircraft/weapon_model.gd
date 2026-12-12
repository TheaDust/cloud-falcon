extends RefCounted
## 架空对战装备的外观网格。局部 -Z 朝前。

const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const GRAPHITE := Color("#26323b")
const ALLOY := Color("#89969f")
const CERAMIC := Color("#d6e1de")
const AMBER := Color("#efab46")
const LENS := Color("#2b7476")
const GUN_MUZZLE := Vector3(0.0, 0.0, -0.98)


static func gun_pod() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 外壳采用分段哑光漆、窄金属包边和低饱和度识别带。
	var paint := Color("#444e56")
	var trim := Color("#93918a")
	var seam := Color("#161c21")
	_loft(st, [
		[GUN_MUZZLE.z, 0.048, 0.048, GRAPHITE],
		[-0.97, 0.050, 0.050, trim],
		[-0.95, 0.050, 0.050, paint],
		[-0.90, 0.048, 0.048, paint],
		[-0.88, 0.034, 0.034, GRAPHITE],
		[-0.73, 0.034, 0.034, GRAPHITE],
		[-0.67, 0.071, 0.057, GRAPHITE],
		[-0.57, 0.101, 0.083, paint],
		[-0.52, 0.113, 0.092, paint],
		[-0.51, 0.115, 0.094, seam],
		[-0.49, 0.118, 0.095, seam],
		[-0.48, 0.121, 0.098, Color("#c59146")],
		[-0.455, 0.122, 0.100, Color("#c59146")],
		[-0.45, 0.123, 0.101, GRAPHITE],
		[-0.32, 0.129, 0.105, paint],
		[-0.31, 0.131, 0.107, trim],
		[-0.29, 0.131, 0.107, trim],
		[-0.28, 0.129, 0.105, paint],
		[0.26, 0.123, 0.100, paint],
		[0.27, 0.125, 0.102, trim],
		[0.29, 0.125, 0.102, trim],
		[0.30, 0.122, 0.099, seam],
		[0.32, 0.120, 0.097, GRAPHITE],
		[0.43, 0.109, 0.089, paint],
		[0.59, 0.070, 0.060, GRAPHITE],
		[0.65, 0.045, 0.042, trim],
		[0.69, 0.023, 0.024, GRAPHITE],
	], 2.8, false)
	# 枪口的凹槽与暗色内面。
	_loft(st, [
		[GUN_MUZZLE.z, 0.048, 0.048, trim],
		[GUN_MUZZLE.z, 0.026, 0.026, seam],
		[-0.92, 0.020, 0.020, Color("#11181d")],
	], 2.8, false, true)
	var shell := _finish(st)
	var finish := shell.surface_get_material(0) as StandardMaterial3D
	finish.vertex_color_is_srgb = true
	finish.metallic = 0.48
	return shell


## 仅用于渲染。局部原点是光迹亮端，沿 +Z 淡出。
static func light_streak(flare := false) -> QuadMesh:
	var glow := ShaderMaterial.new()
	glow.shader = preload("res://shaders/light_streak.gdshader")
	glow.set_shader_parameter("flare", flare)
	var quad := QuadMesh.new()
	quad.material = glow
	quad.custom_aabb = AABB(Vector3(-2, -2, -0.1), Vector3(4, 4, 1.2))
	return quad


static func pylon() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_loft(st, [
		[-0.43, 0.035, 0.025, ALLOY],
		[-0.26, 0.073, 0.145, GRAPHITE],
		[0.23, 0.064, 0.145, GRAPHITE],
		[0.42, 0.034, 0.025, GRAPHITE],
	], 3.6)
	return _finish(st)


static func guided_round() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_loft(st, [
		[-0.84, 0.020, 0.020, LENS],
		[-0.78, 0.053, 0.053, LENS],
		[-0.65, 0.080, 0.080, GRAPHITE],
		[-0.62, 0.087, 0.087, GRAPHITE],
		[-0.61, 0.088, 0.088, AMBER],
		[-0.54, 0.092, 0.092, AMBER],
		[-0.53, 0.093, 0.093, CERAMIC],
		[0.35, 0.093, 0.093, CERAMIC],
		[0.51, 0.087, 0.087, ALLOY],
		[0.56, 0.071, 0.071, GRAPHITE],
	], 2.0)
	for i in 4:
		var angle := PI * 0.25 + PI * 0.5 * i
		var radial := Vector3(cos(angle), sin(angle), 0.0)
		var stations := [
			{"le": radial * 0.068 + Vector3(0, 0, 0.02), "chord": 0.49, "t": 0.09, "c": GRAPHITE},
			{"le": radial * 0.215 + Vector3(0, 0, 0.35), "chord": 0.19, "t": 0.11, "c": ALLOY},
		]
		MeshBuilder.wing(st, stations, Vector3(-radial.y, radial.x, 0.0), true, 8)
	return _finish(st)


static func _loft(st: SurfaceTool, profile: Array, shape: float, close_front := true, inset := false) -> void:
	var rows := []
	var colors := []
	for section: Array in profile:
		rows.append(MeshBuilder.ring(Vector3(0, 0, section[0]), section[1], section[2], 20, shape))
		colors.append(section[3])
	MeshBuilder.strip(st, rows, colors, true, false, false, inset, 4 if inset else 0)
	if close_front:
		MeshBuilder.cap(st, rows.front(), colors.front(), false)
	MeshBuilder.cap(st, rows.back(), colors.back(), not inset)


static func _finish(st: SurfaceTool) -> ArrayMesh:
	st.generate_normals()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.42
	material.metallic = 0.22
	var mesh := st.commit()
	mesh.surface_set_material(0, material)
	return mesh
