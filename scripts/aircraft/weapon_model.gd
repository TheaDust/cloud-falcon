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
	_loft(st, [
		[GUN_MUZZLE.z, 0.048, 0.048, ALLOY],
		[-0.90, 0.048, 0.048, ALLOY],
		[-0.88, 0.034, 0.034, GRAPHITE],
		[-0.73, 0.034, 0.034, GRAPHITE],
		[-0.67, 0.071, 0.057, GRAPHITE],
		[-0.57, 0.101, 0.083, ALLOY],
		[-0.49, 0.118, 0.095, AMBER],
		[-0.45, 0.122, 0.100, AMBER],
		[-0.44, 0.124, 0.101, GRAPHITE],
		[-0.04, 0.128, 0.104, GRAPHITE],
		[0.43, 0.109, 0.089, GRAPHITE],
		[0.65, 0.045, 0.042, ALLOY],
		[0.69, 0.023, 0.024, ALLOY],
	], 2.8, false)
	# 枪口的凹槽与暗色内面。
	_loft(st, [
		[GUN_MUZZLE.z, 0.048, 0.048, ALLOY],
		[GUN_MUZZLE.z, 0.026, 0.026, GRAPHITE],
		[-0.92, 0.020, 0.020, Color("#11181d")],
	], 2.8, false, true)
	return _finish(st)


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
