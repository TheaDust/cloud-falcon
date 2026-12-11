@tool
extends Node3D
## 外部座舱沿机身的舱沿放样。风挡和主舱盖采用带框的分片外形。

const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const Glass := preload("res://shaders/canopy_glass.gdshader")
const WINDSHIELD_BOW := -0.44
const WINDSHIELD_BOW_END := -0.395
const REAR_BOW := 0.85
const REAR_BOW_END := 0.90
const PANEL_STEPS := 6
const ARC_STEPS := 30
const PANE_PROFILE := [
	Vector2(1.0, 0.0), Vector2(0.96, 0.67), Vector2(0.70, 1.0),
	Vector2(-0.70, 1.0), Vector2(-0.96, 0.67), Vector2(-1.0, 0.0),
]

var sills: PackedVector3Array
var ends: Array[PackedVector3Array]
var paint: Material


func _ready() -> void:
	var profile := [
		[float(sills[0].z), 0.584], [-0.94, 0.650], [-0.80, 0.766], [-0.62, 0.923],
		[WINDSHIELD_BOW, 1.070], [WINDSHIELD_BOW_END, 1.105], [-0.24, 1.177],
		[-0.06, 1.220], [0.15, 1.238], [0.36, 1.231], [0.58, 1.197],
		[REAR_BOW, 1.132], [REAR_BOW_END, 1.116], [1.08, 1.043], [1.30, 0.929],
		[1.54, 0.792], [1.80, 0.631], [float(sills[-1].z), 0.447],
	]
	var sections := []
	sections.append(_match_end(ends[0]))
	for i in range(1, profile.size() - 1):
		sections.append(_section(profile[i][0], profile[i][1]))
	sections.append(_match_end(ends[1]))

	var glass := SurfaceTool.new()
	var frame := SurfaceTool.new()
	var deck := SurfaceTool.new()
	glass.begin(Mesh.PRIMITIVE_TRIANGLES)
	frame.begin(Mesh.PRIMITIVE_TRIANGLES)
	deck.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(sections.size() - 1):
		var z: float = profile[i][0]
		if z >= REAR_BOW_END:
			MeshBuilder.strip(deck, [sections[i], sections[i + 1]], [Color.WHITE, Color.WHITE], false, false, false)
		elif (z >= WINDSHIELD_BOW and z < WINDSHIELD_BOW_END) or (z >= REAR_BOW and z < REAR_BOW_END):
			_build_panes(frame, sections[i], sections[i + 1])
		else:
			_build_panes(glass, sections[i], sections[i + 1])
	_build_sill_rails(frame, sections)
	_build_roof_rails(frame, sections)

	var glazing := ShaderMaterial.new()
	glazing.shader = Glass
	var frame_material := StandardMaterial3D.new()
	frame_material.albedo_color = Color("#49565b")
	frame_material.roughness = 0.45
	frame_material.metallic = 0.22
	_shell_part("Glazing", glass, glazing)
	_shell_part("CanopyFrame", frame, frame_material)
	_shell_part("RearFairing", deck, paint)


func _section(z: float, crown: float) -> PackedVector3Array:
	var sill := _sill_at(z)
	var arc := PackedVector3Array()
	var roundness := smoothstep(REAR_BOW_END, sills[-1].z, z)
	for j in range(ARC_STEPS + 1):
		var t := float(j) / PANEL_STEPS
		var panel := mini(int(t), PANE_PROFILE.size() - 2)
		var section: Vector2 = PANE_PROFILE[panel].lerp(PANE_PROFILE[panel + 1], t - panel)
		var angle := PI * float(j) / ARC_STEPS
		section = section.lerp(Vector2(cos(angle), sin(angle)), roundness)
		arc.append(Vector3(section.x * sill.x, lerpf(sill.y, crown, section.y), z))
	return arc


func _match_end(edge: PackedVector3Array) -> PackedVector3Array:
	# 舱盖首尾与机身的同一段蒙皮边线重合。
	var arc := PackedVector3Array()
	for j in ARC_STEPS:
		var t := float(j) * (edge.size() - 1) / ARC_STEPS
		var i := int(t)
		arc.append(edge[i].lerp(edge[i + 1], t - i))
	arc.append(edge[-1])
	return arc


func _sill_at(z: float) -> Vector3:
	for i in range(1, sills.size()):
		var next := sills[i]
		if z <= next.z:
			var previous := sills[i - 1]
			return previous.lerp(next, inverse_lerp(previous.z, next.z, z))
	return sills[-1]


func _build_panes(st: SurfaceTool, front: PackedVector3Array, rear: PackedVector3Array) -> void:
	for i in range(PANE_PROFILE.size() - 1):
		var first := i * PANEL_STEPS
		var last := first + PANEL_STEPS + 1
		MeshBuilder.strip(st, [front.slice(first, last), rear.slice(first, last)], [Color.WHITE, Color.WHITE], false, false, false, false, i)


func _build_sill_rails(st: SurfaceTool, sections: Array) -> void:
	for side in [-1.0, 1.0]:
		var rows := []
		var colors := []
		for arc: PackedVector3Array in sections:
			if arc[0].z > REAR_BOW_END + 0.001:
				break
			var end := 0 if side > 0.0 else ARC_STEPS
			var inside := 1 if side > 0.0 else ARC_STEPS - 1
			var lip := arc[end] + Vector3(side * 0.007, -0.017, 0.0)
			var top := arc[end].lerp(arc[inside], 0.42) + Vector3(side * 0.009, 0.004, 0.0)
			rows.append(PackedVector3Array([lip, top] if side > 0.0 else [top, lip]))
			colors.append(Color.WHITE)
		MeshBuilder.strip(st, rows, colors, false, false, false, false, 5)


func _build_roof_rails(st: SurfaceTool, sections: Array) -> void:
	for corner in [PANEL_STEPS * 2, PANEL_STEPS * 3]:
		var rows := []
		var colors := []
		for arc: PackedVector3Array in sections:
			if arc[0].z > REAR_BOW_END + 0.001:
				break
			var edge := arc[corner]
			var offset := Vector3(signf(edge.x) * 0.003, 0.005, 0.0)
			rows.append(PackedVector3Array([edge.lerp(arc[corner - 1], 0.28) + offset, edge + offset, edge.lerp(arc[corner + 1], 0.28) + offset]))
			colors.append(Color.WHITE)
		MeshBuilder.strip(st, rows, colors, false, false, false, false, 6)


func _shell_part(part_name: String, surface: SurfaceTool, material: Material) -> void:
	surface.generate_normals()
	var part := MeshInstance3D.new()
	part.name = part_name
	part.mesh = surface.commit()
	part.material_override = material
	add_child(part)
