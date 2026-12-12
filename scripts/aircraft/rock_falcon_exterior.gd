@tool
extends Node3D
## 与苍岭一样，编辑器和飞行时都从截面生成外形。活动部件由 bomber_model 驱动。

const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const Details := preload("res://scripts/aircraft/model_details.gd")
const SKIN := Color("#777777")
const WING := Color("#6a6a6a")
const DARK := Color("#4f4f4f")
const LINE := Color("#575757")
const STRIPE := Color("#929292")
const STEEL := Color("#9a9a9a")
const BELLY := Color("#878787")
const TRIM := Color("#acacac")
const ENGINE_OFFSET := 2.46

var paint: StandardMaterial3D
var glass: ShaderMaterial
var frame: StandardMaterial3D
var inset: StandardMaterial3D
var metal: StandardMaterial3D


func _ready() -> void:
	paint = _material(Color.WHITE, 0.18, 0.54)
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	glass = ShaderMaterial.new()
	glass.shader = preload("res://shaders/canopy_glass.gdshader")
	frame = _material(Color("#606060"), 0.32, 0.41)
	frame.cull_mode = BaseMaterial3D.CULL_DISABLED
	inset = _material(Color("#292929"), 0.24, 0.61)
	metal = _material(STEEL, 0.55, 0.33)
	_build_canopy()
	_loft(self, "Fuselage", 0.0, [
		[-5.52, 0.025, 0.03, -0.08, DARK], [-5.43, 0.23, 0.16, -0.072, DARK],
		[-5.22, 0.42, 0.28, -0.064, DARK], [-4.89, 0.56, 0.37, -0.057, DARK],
		[-4.54, 0.67, 0.47, -0.041, DARK], [-4.42, 0.70, 0.505, -0.029, DARK],
		[-4.405, 0.702, 0.508, -0.028, TRIM], [-4.38, 0.709, 0.514, -0.027, TRIM],
		[-4.365, 0.713, 0.517, -0.026, SKIN], [-4.10, 0.77, 0.57, -0.008, SKIN],
		[-3.62, 0.86, 0.66, 0.015, SKIN], [-2.91, 0.95, 0.74, 0.05, SKIN],
		[-2.13, 1.02, 0.79, 0.075, SKIN], [-1.20, 1.06, 0.82, 0.09, SKIN],
		[0.44, 1.06, 0.82, 0.10, SKIN], [1.54, 1.00, 0.75, 0.10, SKIN],
		[2.55, 0.90, 0.69, 0.12, SKIN], [3.48, 0.74, 0.57, 0.15, SKIN],
		[4.34, 0.59, 0.46, 0.18, SKIN], [5.14, 0.42, 0.35, 0.21, SKIN],
		[5.83, 0.28, 0.26, 0.24, SKIN], [6.37, 0.18, 0.19, 0.26, WING],
		[6.78, 0.095, 0.13, 0.27, DARK], [7.01, 0.016, 0.031, 0.28, DARK],
	], 2.2, true)
	for side: float in [-1.0, 1.0]:
		var label := "Left" if side < 0 else "Right"
		_build_wing(side, label)
		_build_nacelle(side, label)
		_build_prop(side, label)
		_build_tail(side, label)
		_build_fuselage_detail(side, label)
	_build_gear()
	_build_belly_panels()
	add_child(Details.navigation_lights(Vector3(7.735, 0.27, 0.18), Vector3(0, 0.28, 7.01), 0.067))


func _build_canopy() -> void:
	var canopy := _group(self, "FlightDeckGlazing", Vector3.ZERO)
	var deck := Details.new()
	deck.plate(Vector3(0, 0.89, -1.19), Vector3(1.42, 2.49, 0.085), Details.INK, Basis(Vector3.RIGHT, -PI * 0.5))
	deck.plate(Vector3(0, 0.93, -2.26), Vector3(1.26, 0.205, 0.33), Details.GRAPHITE)
	deck.plate(Vector3(0, 0.973, -1.42), Vector3(0.22, 0.122, 1.13), Details.GRAPHITE)
	for x: float in [-0.045, 0.045]:
		deck.rod(Vector3(x, 1.02, -1.56), Vector3(x, 1.14, -1.60), 0.014, STEEL)
		deck.rod(Vector3(x - 0.035, 1.14, -1.60), Vector3(x + 0.035, 1.14, -1.60), 0.027, Details.INK)
	for x: float in [-0.34, 0.34]:
		deck.cockpit_shell(x, 0.92, -0.68, 0.86)
		deck.rod(Vector3(x, 0.94, -2.07), Vector3(x, 1.04, -1.87), 0.026, Details.ALLOY)
		deck.rod(Vector3(x - 0.15, 1.04, -1.87), Vector3(x + 0.15, 1.04, -1.87), 0.028, Details.GRAPHITE)
	_mesh(canopy, "DeckInterior", deck.mesh(), Vector3.ZERO, null)
	var sections := [
		[-3.21, 0.54, 0.72, 0.32, 0.75],
		[-2.50, 0.74, 0.81, 0.43, 1.37],
		[-1.82, 0.83, 0.86, 0.53, 1.49],
		[-0.76, 0.83, 0.87, 0.55, 1.49],
		[0.16, 0.78, 0.87, 0.52, 1.36],
		[0.91, 0.65, 0.83, 0.47, 1.07],
		[1.36, 0.51, 0.78, 0.38, 0.82],
	]
	var rows: Array[PackedVector3Array] = []
	for section: Array in sections:
		var z: float = section[0]
		var side_step: float = section[1]
		var sill: float = section[2]
		var top_step: float = section[3]
		var roof: float = section[4]
		rows.append(PackedVector3Array([
			Vector3(-side_step, sill, z), Vector3(-top_step, roof, z),
			Vector3(0, roof + 0.01, z), Vector3(top_step, roof, z), Vector3(side_step, sill, z),
		]))
	for row in rows.size() - 1:
		var a := rows[row]
		var b := rows[row + 1]
		for j in [0, 4]:
			var inset_edge := Vector3(0.87, 0.58, 1)
			_quad(canopy, "Apron%d_%d" % [row, j], a[j], b[j], b[j] * inset_edge, a[j] * inset_edge, frame)
		for pane in 4:
			var glazed := row < 2 or (pane in [0, 3] and row < 4)
			_quad(canopy, "Pane%d_%d" % [row, pane], a[pane], a[pane + 1], b[pane + 1], b[pane], glass if glazed else frame)
			if glazed:
				_rod(canopy, a[pane], b[pane], 0.018, frame)
				_rod(canopy, b[pane], b[pane + 1], 0.018, frame)
		if row < 4:
			_rod(canopy, a[4], b[4], 0.018, frame)


func _build_wing(side: float, label: String) -> void:
	_loft(self, label + "WingRootFairing", side * 0.94, [
		[-2.50, 0.022, 0.02, -0.12, SKIN], [-2.12, 0.27, 0.16, -0.13, SKIN],
		[-1.58, 0.46, 0.22, -0.16, SKIN], [-0.74, 0.48, 0.19, -0.16, WING],
		[0.55, 0.37, 0.14, -0.15, WING], [1.60, 0.22, 0.09, -0.13, SKIN],
		[2.21, 0.06, 0.037, -0.12, SKIN], [2.45, 0.014, 0.015, -0.12, SKIN],
	])
	_foil(self, label + "Wing", [
		[side * 0.83, -0.16, -1.69, 3.07, 0.119, WING],
		[side * 2.46, -0.10, -1.48, 2.74, 0.113, WING],
		[side * 4.81, 0.04, -1.02, 1.94, 0.103, WING],
		[side * 6.69, 0.19, -0.53, 1.25, 0.093, WING],
		[side * 6.74, 0.20, -0.515, 1.22, 0.092, LINE],
		[side * 6.78, 0.20, -0.50, 1.20, 0.092, STRIPE],
		[side * 7.00, 0.22, -0.44, 1.09, 0.089, STRIPE],
		[side * 7.035, 0.22, -0.425, 1.065, 0.088, WING],
		[side * 7.37, 0.25, -0.29, 0.82, 0.085, WING],
		[side * 7.53, 0.26, -0.15, 0.56, 0.082, WING],
		[side * 7.63, 0.27, -0.01, 0.30, 0.080, WING],
		[side * 7.69, 0.27, 0.10, 0.16, 0.079, WING],
		[side * 7.71, 0.27, 0.16, 0.04, 0.077, WING],
	], Vector3.UP, side > 0)
	_hinged_foil(label + "Flap", [
		[side * 0.95, -0.16, 1.39, 0.68, 0.135, DARK],
		[side * 2.46, -0.10, 1.28, 0.63, 0.132, WING],
		[side * 4.78, 0.038, 0.944, 0.51, 0.124, SKIN],
	], side)
	_hinged_foil(label + "Aileron", [
		[side * 4.84, 0.042, 0.938, 0.508, 0.124, SKIN],
		[side * 6.69, 0.19, 0.74, 0.36, 0.111, SKIN],
		[side * 7.33, 0.245, 0.554, 0.21, 0.105, WING],
	], side)
	_foil(self, label + "WingTipTrailingEdge", [
		[side * 7.37, 0.25, 0.54, 0.20, 0.105, WING],
		[side * 7.57, 0.26, 0.38, 0.12, 0.10, WING],
	], Vector3.UP, side > 0)


func _build_nacelle(side: float, label: String) -> void:
	var x := side * ENGINE_OFFSET
	_loft(self, label + "Nacelle", x, [
		[-3.62, 0.22, 0.24, -0.16, DARK], [-3.49, 0.29, 0.32, -0.16, DARK],
		[-3.09, 0.38, 0.39, -0.15, WING], [-2.64, 0.43, 0.44, -0.14, WING],
		[-2.55, 0.43, 0.44, -0.14, LINE], [-2.51, 0.44, 0.45, -0.14, SKIN],
		[-1.76, 0.46, 0.45, -0.13, SKIN], [-0.84, 0.44, 0.40, -0.17, SKIN],
		[0.38, 0.37, 0.32, -0.19, WING], [1.43, 0.29, 0.25, -0.17, WING],
		[2.14, 0.18, 0.16, -0.13, WING], [2.69, 0.056, 0.067, -0.10, DARK],
		[2.85, 0.015, 0.022, -0.09, DARK],
	], 2.45, true)
	_loft(self, label + "CowlLip", x, [
		[-3.65, 0.205, 0.224, -0.16, DARK], [-3.61, 0.233, 0.250, -0.16, STEEL],
		[-3.55, 0.263, 0.282, -0.16, STEEL], [-3.51, 0.277, 0.302, -0.16, DARK],
	], 2.45)
	for band in 4:
		var outlet := _box(Vector3(0.05, 0.023, 0.26 - band * 0.029), Vector3(x + side * (0.425 + band * 0.006), 0.008 - band * 0.049, -2.26))
		_mesh(self, label + "Vent%d" % band, outlet[0], outlet[1], inset)
	var exhaust := _group(self, label + "Exhaust", Vector3(x + side * -0.395, -0.235, -1.93))
	for outlet_z: float in [-0.11, 0.0, 0.11]:
		_rod(exhaust, Vector3(0.027 * side, 0, outlet_z), Vector3(-0.09 * side, -0.045, outlet_z + 0.058), 0.029, metal)
	_loft(self, label + "LowerIntake", x, [
		[-3.23, 0.12, 0.042, -0.466, DARK], [-3.10, 0.19, 0.072, -0.493, DARK],
		[-2.91, 0.18, 0.079, -0.522, WING], [-2.60, 0.11, 0.047, -0.547, WING],
		[-2.40, 0.029, 0.028, -0.554, WING],
	], 2.8)


func _build_prop(side: float, label: String) -> void:
	var prop := _group(self, label + "Propeller", Vector3(side * ENGINE_OFFSET, -0.16, -3.66))
	_loft(prop, "Spinner", 0, [
		[-0.43, 0.025, 0.025, 0.0, STEEL], [-0.32, 0.13, 0.13, 0.0, STEEL],
		[-0.14, 0.17, 0.17, 0.0, WING], [0.08, 0.204, 0.204, 0.0, WING],
	])
	for index in 4:
		var arm := _group(prop, "Blade%d" % index, Vector3.ZERO)
		arm.rotation.z = TAU * index / 4.0
		var blade := _group(arm, "Blade", Vector3.ZERO)
		blade.rotation.x = -PI * 0.5
		_loft(blade, "BladeSkin", 0, [
			[0.17, 0.042, 0.025, 0.0, DARK], [0.37, 0.09, 0.022, -0.008, DARK],
			[0.70, 0.115, 0.018, -0.015, DARK], [1.05, 0.088, 0.013, -0.028, DARK],
			[1.107, 0.073, 0.012, -0.030, DARK], [1.12, 0.070, 0.012, -0.031, STRIPE],
			[1.23, 0.044, 0.008, -0.033, STRIPE], [1.26, 0.009, 0.004, -0.033, STRIPE],
		], 2.45)


func _build_tail(side: float, label: String) -> void:
	_foil(self, label + "Tailplane", [
		[side * 0.22, 0.24, 4.10, 2.10, 0.14, WING],
		[side * 1.69, 0.33, 4.50, 1.68, 0.13, WING],
		[side * 2.91, 0.47, 5.07, 1.02, 0.11, SKIN],
		[side * 3.15, 0.53, 5.29, 0.68, 0.10, WING],
		[side * 3.20, 0.55, 5.45, 0.38, 0.09, WING],
	], Vector3.UP, side > 0)
	_foil(self, label + "TailFin", [
		[side * 2.45, -0.01, 4.91, 1.28, 0.14, WING],
		[side * 2.51, 0.48, 4.76, 1.62, 0.14, DARK],
		[side * 2.59, 1.13, 4.92, 1.39, 0.13, WING],
		[side * 2.64, 1.58, 5.20, 1.10, 0.11, WING],
		[side * 2.65, 1.65, 5.26, 1.02, 0.11, STRIPE],
		[side * 2.67, 1.81, 5.39, 0.83, 0.09, STRIPE],
		[side * 2.67, 1.86, 5.47, 0.67, 0.07, WING],
	], Vector3.RIGHT, false)


func _build_fuselage_detail(side: float, label: String) -> void:
	var hatch := _group(self, label + "AccessHatch", Vector3(side * 1.035, 0.17, 1.07))
	hatch.rotation.y = -side * 0.062
	var panel := _box(Vector3(0.021, 0.34, 0.67), Vector3.ZERO)
	_mesh(hatch, "Panel", panel[0], panel[1], frame)
	for edge: float in [-0.163, 0.163]:
		_rod(hatch, Vector3(side * 0.014, edge, -0.30), Vector3(side * 0.014, edge, 0.30), 0.008, inset)
	for hinge_z: float in [-0.21, 0.21]:
		_rod(hatch, Vector3(side * 0.025, 0.149, hinge_z - 0.044), Vector3(side * 0.025, 0.149, hinge_z + 0.044), 0.012, metal)
	var handle := _box(Vector3(0.023, 0.028, 0.115), Vector3(side * 0.020, -0.081, 0))
	_mesh(hatch, "Handle", handle[0], handle[1], metal)
	var detail := Details.new()
	# 舷侧舷窗、窗框和门框紧固件。
	var outward := Vector3.RIGHT * side
	for p: Vector3 in [Vector3(0.908, 0.21, 2.35), Vector3(0.823, 0.22, 2.94)]:
		var center := p * Vector3(side, 1, 1)
		var normal := Vector3(side, 0.14, 0.15).normalized()
		detail.rod(center - normal * 0.043, center + normal * 0.018, 0.156, STEEL, 24)
		detail.rod(center + normal * 0.017, center + normal * 0.026, 0.136, Details.INK, 24)
		detail.rod(center + normal * 0.024, center + normal * 0.028, 0.115, Color("#33454f"), 24)
	for i in 6:
		var p := Vector3(side * 1.047, 0.045, 0.80 + i * 0.105)
		p.x -= side * (p.z - 1.07) * 0.062
		detail.rod(p, p + outward * 0.013, 0.011, TRIM)
	# 双垂尾上的斜向识别带和方向舵分缝。
	for face: float in [-1.0, 1.0]:
		var start := Vector3(side * 2.52 + face * 0.073, 0.55, 5.95)
		var end := Vector3(side * 2.65 + face * 0.039, 1.63, 6.0)
		detail.rod(start, end, 0.012, Color("#393939"))
		var badge := Vector3(side * 2.571 + face * 0.107, 0.99, 5.43)
		var arc := Basis(Vector3.BACK, -side * 0.116) * Basis(Vector3.UP, face * PI * 0.5)
		for i in 3:
			detail.plate(badge + Vector3(side * i * 0.011, i * 0.092, i * 0.048), Vector3(0.46 - i * 0.085, 0.052, 0.018), TRIM, arc)
	_mesh(self, label + "Trim", detail.mesh(), Vector3.ZERO, null)
	var serial := Label3D.new()
	serial.name = label + "Serial"
	serial.text = "CF-02"
	serial.font_size = 64
	serial.pixel_size = 0.0055
	serial.outline_size = 0
	serial.modulate = Color("#c9c9c9")
	serial.shaded = true
	serial.rotation.y = side * PI * 0.5
	serial.position = Vector3(side * 1.067, 0.24, -0.19)
	serial.double_sided = false
	add_child(serial)


func _build_gear() -> void:
	var gear := _group(self, "LandingGear", Vector3.ZERO)
	var fittings := Details.new()
	var rubber := _material(Color("#252525"), 0.0, 0.80)
	for index in 3:
		var x: float = [-ENGINE_OFFSET, ENGINE_OFFSET, 0.0][index]
		var z: float = [-0.15, -0.15, -3.35][index]
		var joint := Vector3(x, -0.49, z)
		var axle := Vector3(x, -1.32 if index == 2 else -1.24, z + 0.19)
		_rod(gear, joint, axle, 0.076, metal)
		fittings.rod(joint, joint.lerp(axle, 0.59), 0.094, DARK)
		fittings.rod(joint.lerp(axle, 0.53), joint.lerp(axle, 0.64), 0.103, TRIM)
		fittings.rod(joint + Vector3.BACK * 0.49, joint.lerp(axle, 0.71), 0.037, STEEL)
		fittings.rod(axle - Vector3.RIGHT * 0.19, axle + Vector3.RIGHT * 0.19, 0.068, DARK)
		var wheel := CylinderMesh.new()
		wheel.top_radius = 0.25
		wheel.bottom_radius = 0.25
		wheel.height = 0.16
		for offset: float in [-0.11, 0.11]:
			var tire := _mesh(gear, "Tire%d_%d" % [index, int(offset > 0.0)], wheel, axle + Vector3(offset, 0, 0), rubber)
			tire.rotation.z = PI * 0.5
			var out := Vector3.RIGHT * signf(offset)
			fittings.rod(axle + out * 0.186, axle + out * 0.20, 0.154, DARK, 24)
			fittings.rod(axle + out * 0.20, axle + out * 0.216, 0.119, STEEL, 24)
			fittings.rod(axle + out * 0.216, axle + out * 0.23, 0.053, LINE, 16)
			for bolt in 6:
				var p := axle + out * 0.216 + Vector3.UP.rotated(out, TAU * bolt / 6) * 0.086
				fittings.rod(p, p + out * 0.008, 0.014, DARK)
	_mesh(gear, "HubsAndBraces", fittings.mesh(), Vector3.ZERO, null)


func _build_belly_panels() -> void:
	for side: float in [-1.0, 1.0]:
		_loft(self, "BellyPanel" + ("L" if side < 0.0 else "R"), side * 0.227, [
			[-1.13, 0.05, 0.026, -0.70, BELLY], [-0.87, 0.211, 0.045, -0.71, BELLY],
			[0.82, 0.211, 0.047, -0.69, BELLY], [1.28, 0.052, 0.024, -0.65, BELLY],
		], 3.2)


func _loft(parent: Node3D, part_name: String, x: float, specs: Array, section_power := 2.0, two_tone := false) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := []
	var colors := []
	for spec: Array in specs:
		rows.append(MeshBuilder.ring(Vector3(x, spec[3], spec[0]), spec[1], spec[2], 48, section_power))
		colors.append(spec[4])
	MeshBuilder.strip(surface, rows, colors, true, true, true)
	if part_name.ends_with("Nacelle") or part_name == "Fuselage":
		var details := Details.new()
		var engine := part_name.ends_with("Nacelle")
		for i in ([3, 6, 8] if engine else [10, 13, 15, 17, 19]):
			details.panel_joint(rows[i], Vector3(x, specs[i][3], specs[i][0]), 0.016, STEEL)
		_mesh(parent if engine else $FlightDeckGlazing, part_name + "Seams", details.mesh(), Vector3.ZERO, null)
	surface.generate_normals()
	surface.index()
	var mesh := surface.commit()
	if two_tone:
		var arrays := mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var tones: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		for i in vertices.size():
			tones[i] = BELLY.lerp(tones[i], smoothstep(-0.24, -0.16, vertices[i].y))
		arrays[Mesh.ARRAY_COLOR] = tones
		mesh.clear_surfaces()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mesh(parent, part_name, mesh, Vector3.ZERO, paint)


func _hinged_foil(part_name: String, specs: Array, side: float) -> void:
	var first: Array = specs[0]
	var last: Array = specs[-1]
	var origin := Vector3(first[0], first[1], first[2])
	var end := Vector3(last[0], last[1], last[2])
	# 两侧铰链的本地 X 轴均朝机身右侧，方便用同一旋转方向放下襟翼。
	var axis := (end - origin).normalized() * side
	var rear := axis.cross(Vector3.UP).normalized()
	var hinge := _group(self, part_name, origin)
	hinge.basis = Basis(axis, rear.cross(axis), rear)
	var skin := _foil(hinge, "Skin", specs, Vector3.UP, side > 0)
	skin.transform = hinge.transform.affine_inverse()


func _foil(parent: Node3D, part_name: String, specs: Array, up: Vector3, flip: bool) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stations := []
	for spec: Array in specs:
		stations.append({"le": Vector3(spec[0], spec[1], spec[2]), "chord": spec[3], "t": spec[4], "c": spec[5]})
	var upper := MeshBuilder.wing(surface, stations, up, flip, 24)
	if part_name.ends_with("Wing"):
		var panels := Details.new()
		panels.wing_panels(upper, true)
		_mesh(parent, part_name + "Panels", panels.mesh(), Vector3.ZERO, null)
	elif part_name.ends_with("Tailplane"):
		var hinges := Details.new()
		hinges.tail_hinge(upper, up, 1.0 if flip else -1.0)
		_mesh(parent, part_name + "Hinges", hinges.mesh(), Vector3.ZERO, null)
	surface.generate_normals()
	return _mesh(parent, part_name, surface.commit(), Vector3.ZERO, paint)


func _quad(parent: Node3D, part_name: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, mat: Material) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for point: Vector3 in [a, b, c, a, c, d]:
		surface.add_vertex(point)
	surface.generate_normals()
	_mesh(parent, part_name, surface.commit(), Vector3.ZERO, mat)


func _rod(parent: Node3D, a: Vector3, b: Vector3, radius: float, mat: Material) -> void:
	var tube := CylinderMesh.new()
	tube.top_radius = radius
	tube.bottom_radius = radius
	tube.radial_segments = 10
	tube.height = a.distance_to(b)
	var beam := _mesh(parent, "Strut%d" % parent.get_child_count(), tube, (a + b) * 0.5, mat)
	beam.basis = Basis(Quaternion(Vector3.UP, (b - a).normalized()))


func _box(size: Vector3, pos: Vector3) -> Array:
	var part := BoxMesh.new()
	part.size = size
	return [part, pos]


func _group(parent: Node3D, part_name: String, point: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = part_name
	node.position = point
	parent.add_child(node)
	return node


func _mesh(parent: Node3D, part_name: String, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.position = pos
	part.material_override = mat
	parent.add_child(part)
	return part


func _material(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	return material
