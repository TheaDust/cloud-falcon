@tool
extends RefCounted
## 固定在同一部件上的饰板、铆钉和管件合成一个带顶点色的网格。

const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const GRAPHITE := Color("#263036")
const ALLOY := Color("#adb8ba")
const INK := Color("#10171b")
const IVORY := Color("#ece9d9")
const OCHRE := Color("#e69a37")
var _surface := SurfaceTool.new()


static func navigation_lights(right_tip: Vector3, tail: Vector3, radius: float) -> Node3D:
	var lights := Node3D.new()
	lights.name = "NavigationLights"
	var lens := SphereMesh.new()
	lens.radius = radius
	lens.height = 2.0 * radius
	lens.radial_segments = 12
	lens.rings = 6
	for spec: Array in [
		["LeftWingLight", right_tip * Vector3(-1, 1, 1), Color(1.0, 0.12, 0.08)],
		["RightWingLight", right_tip, Color(0.10, 1.0, 0.25)],
		["TailLight", tail, Color.WHITE],
	]:
		var bulb := MeshInstance3D.new()
		bulb.name = spec[0]
		bulb.position = spec[1]
		bulb.mesh = lens
		var mat := StandardMaterial3D.new()
		mat.albedo_color = spec[2]
		mat.emission_enabled = true
		mat.emission = spec[2]
		mat.emission_energy_multiplier = 3.0
		bulb.material_override = mat
		bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lights.add_child(bulb)
	return lights


func _init() -> void:
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)


func mesh() -> ArrayMesh:
	_surface.generate_normals()
	_surface.index()
	var result := _surface.commit()
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.metallic = 0.22
	paint.roughness = 0.45
	result.surface_set_material(0, paint)
	return result


func rod(a: Vector3, b: Vector3, radius: float, color: Color, sides := 8) -> void:
	var rim := MeshBuilder.ring(Vector3.ZERO, radius, radius, sides)
	var rotation := Basis(Quaternion(Vector3.BACK, (b - a).normalized()))
	var start := Transform3D(rotation, a) * rim
	var end := Transform3D(rotation, b) * rim
	MeshBuilder.strip(_surface, [start, end], [color, color], true, false, false)
	MeshBuilder.cap(_surface, start, color, false)
	MeshBuilder.cap(_surface, end, color, true)


## 带切角和斜边的面板，正面朝局部 +Z。
func plate(center: Vector3, size: Vector3, color: Color, basis := Basis.IDENTITY) -> void:
	var half := size * 0.5
	var corner := minf(half.x, half.y) * 0.23
	var bevel := minf(corner * 0.55, half.z * 0.55)
	var rows := []
	for depth: float in [-half.z, half.z - bevel, half.z]:
		var inset := bevel if depth == half.z else 0.0
		var x := half.x - inset
		var y := half.y - inset
		var c := corner - inset * 0.5
		var rim := PackedVector3Array([
			Vector3(x, y-c, depth), Vector3(x-c, y, depth), Vector3(-x+c, y, depth), Vector3(-x, y-c, depth),
			Vector3(-x, -y+c, depth), Vector3(-x+c, -y, depth), Vector3(x-c, -y, depth), Vector3(x, -y+c, depth),
		])
		rows.append(Transform3D(basis, center) * rim)
	MeshBuilder.strip(_surface, rows, [color.darkened(0.32), color, color], true, false, false)
	MeshBuilder.cap(_surface, rows[0], color, false)
	MeshBuilder.cap(_surface, rows[-1], color, true)


## 直接在放样截面上画窄接缝，避免直线穿入曲面。
func seam(points: PackedVector3Array, offset: Vector3, color: Color) -> void:
	var other := Transform3D(Basis.IDENTITY, offset) * points
	MeshBuilder.strip(_surface, [points, other], [color, color], false, false, false)


func panel_joint(section: PackedVector3Array, center: Vector3, width: float, metal: Color) -> void:
	var rim := section.duplicate()
	for j in rim.size():
		var normal := (rim[j] - center).normalized()
		rim[j] += normal * width * 0.3
		if j % 3 == 0:
			var p := rim[j] + Vector3.FORWARD * width * 2.1
			rod(p - normal * width, p + normal * width * 0.35, width * 0.75, metal)
	rim.append(rim[0])
	seam(rim, Vector3.BACK * width, Color("#393939"))


func cockpit_shell(x: float, bottom: float, z: float, scale: float) -> void:
	var base := Vector3(x, bottom, z)
	var tilt := Basis(Vector3.RIGHT, 0.14)
	plate(base + Vector3(0, 0.055, -0.186) * scale, Vector3(0.42, 0.11, 0.38) * scale, GRAPHITE)
	plate(base + Vector3(0, 0.20, 0) * scale, Vector3(0.43, 0.44, 0.10) * scale, GRAPHITE, tilt)
	for i in 4:
		plate(base + Vector3(0, 0.129 + i * 0.067, -0.064 + i * 0.009) * scale,
			Vector3(0.31, 0.064, 0.043) * scale, Color("#463f37"), tilt)
	plate(base + Vector3(0, 0.46, 0.03) * scale, Vector3(0.26, 0.16, 0.13) * scale, Color("#54483e"), tilt)
	for side: float in [-1.0, 1.0]:
		plate(base + Vector3(side * 0.194, 0.19, -0.06) * scale, Vector3(0.056, 0.36, 0.12) * scale, GRAPHITE, tilt)
		var shoulder := base + Vector3(side * 0.114, 0.39, -0.066) * scale
		rod(shoulder, shoulder + Vector3(0, -0.30, -0.05) * scale, 0.021 * scale, Color("#998468"))
		plate(shoulder + Vector3(0, -0.10, -0.025) * scale, Vector3(0.052, 0.042, 0.024) * scale, ALLOY, tilt)


## 取自翼型放样的上表面，索引从后缘向前缘递增。
func wing_panels(upper: Array, wide: bool) -> void:
	var last := 3 if wide else upper.size() - 1
	var size := 1.6 if wide else 1.0
	var line := Color("#41474b") if wide else Color("#69777d")
	var n := (upper[0] as PackedVector3Array).size() - 1
	var side := signf(upper[0][0].x)
	var lift := Vector3.UP * 0.0025 * size
	for i in range(last):
		var a: PackedVector3Array = upper[i]
		var b: PackedVector3Array = upper[i + 1]
		for k in [roundi(n * 0.27), roundi(n * 0.76)]:
			var edge := PackedVector3Array([a[k] + lift, b[k] + lift])
			seam(edge, Vector3.FORWARD * side * 0.008 * size, line)
		if absf(a[0].x - b[0].x) < 0.3:
			continue
		for t: float in [0.18, 0.82]:
			var rib := PackedVector3Array()
			for k in range(1, n):
				rib.append(a[k].lerp(b[k], t) + lift)
			seam(rib, Vector3.LEFT * 0.007 * size, line)
		# 检查口的基座和锁扣随翼面上反角倾斜。
		var mid := roundi(n * 0.61)
		var point := a[mid].lerp(b[mid], 0.32 if i == 0 else 0.59)
		var normal := (b[mid] - a[mid]).cross(a[mid - 1] - a[mid]).normalized() * -side
		rod(point - normal * 0.008, point + normal * 0.007, 0.076 * size, line, 20)
		rod(point + normal * 0.006, point + normal * 0.009, 0.060 * size, ALLOY, 20)
		rod(point + normal * 0.009, point + normal * 0.013, 0.018 * size, GRAPHITE)


func tail_hinge(upper: Array, up: Vector3, side: float) -> void:
	var line := PackedVector3Array()
	for row: PackedVector3Array in upper:
		var p := row[roundi((row.size() - 1) * 0.34)]
		line.append(p + up * 0.003)
	seam(line, Vector3.FORWARD * 0.011 * side, Color("#454a4c"))
