@tool
extends Node3D
## 螺旋桨特技飞机的程序化模型（机头朝 -Z，右翼 +X）。
## 机身与翼面由截面放样生成；起落架随压缩量伸缩，螺旋桨随发动机转速旋转。

const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const Details := preload("res://scripts/aircraft/model_details.gd")
const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const WeaponModel := preload("res://scripts/aircraft/weapon_model.gd")
const ExteriorCockpit := preload("res://scripts/aircraft/exterior_cockpit.gd")

const WHITE := Color(0.93, 0.93, 0.91)
const ACCENT := Color("#c84026")
const DARK := Color("#1e303b")
const TRIM := Color("#eeb064")
const FRAME := Color("#293b43")
const COWL_FRONT := Aircraft.PROP_CENTER.z + 0.14
const COCKPIT_FRONT := -1.04
const COCKPIT_REAR := 2.05
const SILL_VERTEX := 4
const FLASH_DURATION := 0.045
const GUN_MOUNTS := [Vector3(-1.97, -0.52, -0.12), Vector3(1.97, -0.52, -0.12)]
const GUIDED_MOUNTS := [Vector3(-2.66, -0.46, -0.08), Vector3(2.66, -0.46, -0.08), Vector3(0.0, -0.81, 0.24)]

var aircraft: Aircraft
var paint_tint := Color.WHITE
var squadron_mark := "CF"
var aircraft_number := "07"
var has_guided_mounts := true
var guided_rounds := GUIDED_MOUNTS.size():
	set(value):
		guided_rounds = value
		for i in _guided_meshes.size():
			_guided_meshes[i].visible = i < value
var nav_lights_on := true:
	set(value):
		nav_lights_on = value
		if _nav_lights != null:
			_nav_lights.visible = value
var hide_canopy := false:
	set(v):
		hide_canopy = v
		if _canopy != null:
			_canopy.visible = not v
		if _cockpit_nose != null:
			_cockpit_nose.visible = v
			_outer_body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if v else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
## 特技拉烟
var smoke := false

var _prop_pivot: Node3D
var _blades: MeshInstance3D
var _blade_mat: StandardMaterial3D
var _disc: MeshInstance3D
var _disc_mat: StandardMaterial3D
var _canopy: ExteriorCockpit
var _cockpit_sill := PackedVector3Array()
var _cockpit_ends: Array[PackedVector3Array] = []
var _outer_body: MeshInstance3D
var _cockpit_nose: MeshInstance3D
var _nav_lights: Node3D
var _flap_meshes: Array[MeshInstance3D] = []
var _ailerons: Array[MeshInstance3D] = []
var _aileron_axes: Array[Vector3] = []
var _guided_meshes: Array[MeshInstance3D] = []
var _smoke: CPUParticles3D
var _vortex_left: CPUParticles3D
var _vortex_right: CPUParticles3D
var _damage_smoke: CPUParticles3D
var _damage_fire: CPUParticles3D
var _muzzle_flashes: Array[MeshInstance3D] = []
var _muzzle_flash_t := 0.0
var _gear_nodes: Array[Node3D] = []
var _struts: Array[MeshInstance3D] = []
var _prop_angle := 0.0


func _ready() -> void:
	var paint := SurfaceTool.new()
	paint.begin(Mesh.PRIMITIVE_TRIANGLES)
	_build_fuselage(paint)
	_build_spinner(paint)
	paint.generate_normals()
	var body := ArrayMesh.new()
	paint.commit(body)
	body.surface_set_material(0, _paint_material())
	_outer_body = MeshInstance3D.new()
	_outer_body.name = "Body"
	_outer_body.mesh = body
	add_child(_outer_body)

	# 侧向观察仍能看见真正的翼面，机身外壳则由座舱内饰接替。
	var flight_surfaces := SurfaceTool.new()
	flight_surfaces.begin(Mesh.PRIMITIVE_TRIANGLES)
	_build_wings(flight_surfaces)
	_build_tail(flight_surfaces)
	flight_surfaces.generate_normals()
	var airframe := _mount(self, "WingsAndTail", flight_surfaces.commit(), Vector3.ZERO)
	airframe.material_override = body.surface_get_material(0)

	var cowling := SurfaceTool.new()
	cowling.begin(Mesh.PRIMITIVE_TRIANGLES)
	_build_fuselage(cowling, true)
	_build_spinner(cowling)
	cowling.generate_normals()
	_cockpit_nose = MeshInstance3D.new()
	_cockpit_nose.name = "CockpitNose"
	_cockpit_nose.mesh = cowling.commit()
	_cockpit_nose.mesh.surface_set_material(0, body.surface_get_material(0))
	_cockpit_nose.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cockpit_nose.visible = hide_canopy
	add_child(_cockpit_nose)
	_build_cowling_details()
	_build_flaps()
	_build_wing_markings()
	_canopy = ExteriorCockpit.new()
	_canopy.name = "Canopy"
	_canopy.sills = _cockpit_sill
	_canopy.ends = _cockpit_ends
	_canopy.paint = body.surface_get_material(0)
	_canopy.visible = not hide_canopy
	add_child(_canopy)
	_build_cabin_shell()
	_build_prop()
	_build_gear()
	_build_armament()
	_nav_lights = Details.navigation_lights(Vector3(4.0, -0.03, -0.05), Vector3(0, 0.22, 4.36), 0.05)
	_nav_lights.visible = nav_lights_on
	add_child(_nav_lights)
	if Engine.is_editor_hint():
		_update_gear()
		set_process(false)
		return
	_build_smoke()
	_build_immersion_fx()


func _paint_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = paint_tint
	m.roughness = 0.44
	m.metallic = 0.0
	m.metallic_specular = 0.43
	m.clearcoat_enabled = true
	m.clearcoat = 0.26
	m.clearcoat_roughness = 0.47
	return m


func _build_fuselage(st: SurfaceTool, nose_only := false) -> void:
	# [z, 半宽, 半高, 中心高度, 颜色]；颜色变化处重复一环以得到清晰分界
	var spec := [
		[COWL_FRONT, 0.150, 0.150, Aircraft.PROP_CENTER.y, ACCENT],
		[-2.86, 0.237, 0.234, 0.159, ACCENT],
		[-2.54, 0.312, 0.324, 0.128, ACCENT],
		[-2.18, 0.352, 0.401, 0.091, ACCENT],
		[-1.67, 0.392, 0.480, 0.062, ACCENT],
		[-1.67, 0.392, 0.480, 0.062, DARK],
		[-1.55, 0.400, 0.494, 0.061, DARK],
		[-1.55, 0.400, 0.494, 0.061, WHITE],
		[COCKPIT_FRONT, 0.471, 0.518, 0.066, WHITE],
		[-0.80, 0.509, 0.537, 0.080, WHITE],
		[-0.10, 0.548, 0.562, 0.100, WHITE],
		[0.70, 0.513, 0.539, 0.100, WHITE],
		[1.50, 0.401, 0.435, 0.090, WHITE],
		[COCKPIT_REAR, 0.302, 0.357, 0.090, WHITE],
		[2.40, 0.251, 0.310, 0.090, WHITE],
		[3.30, 0.160, 0.196, 0.100, WHITE],
		[3.30, 0.160, 0.196, 0.100, ACCENT],
		[4.00, 0.082, 0.112, 0.120, ACCENT],
		[4.35, 0.020, 0.030, 0.130, ACCENT],
	]
	var rows := []
	var cols := []
	var stripe_rows := []
	var opening := []
	var opening_start := 0
	var opening_end := 0
	for s: Array in spec:
		# 座舱有独立的内饰，只保留仪表盘前方的发动机罩。
		if nose_only and s[0] > -0.80:
			break
		var ring := MeshBuilder.ring(Vector3(0.0, s[3], s[0]), s[1], s[2], 36, 2.3)
		rows.append(ring)
		cols.append(s[4])
		if s[4] == WHITE and not nose_only:
			stripe_rows.append(ring)
		if not nose_only and s[0] >= COCKPIT_FRONT and s[0] <= COCKPIT_REAR:
			if opening.is_empty():
				opening_start = rows.size() - 1
			opening_end = rows.size() - 1
			_cockpit_sill.append(ring[SILL_VERTEX])
			var lower := PackedVector3Array()
			for i in range(int(ring.size() * 0.5) - SILL_VERTEX, ring.size() + SILL_VERTEX + 1):
				lower.append(ring[i % ring.size()])
			opening.append(lower)
	if nose_only:
		MeshBuilder.strip(st, rows, cols, true, true, true)
		return
	for end: PackedVector3Array in [rows[opening_start], rows[opening_end]]:
		_cockpit_ends.append(end.slice(SILL_VERTEX, int(end.size() * 0.5) - SILL_VERTEX + 1))
	MeshBuilder.strip(st, rows.slice(0, opening_start + 1), cols.slice(0, opening_start + 1), true, true, false)
	MeshBuilder.strip(st, opening, cols.slice(opening_start, opening_end + 1), false, false, false)
	MeshBuilder.strip(st, rows.slice(opening_end), cols.slice(opening_end), true, false, true)
	_build_fuselage_stripes(st, stripe_rows)
	_build_airframe_details(rows, spec)


func _build_airframe_details(rows: Array, spec: Array) -> void:
	var skin := Details.new()
	# 发动机罩环缝、沿接缝的快卸钉和散热百叶。
	for i in [2, 4, 14]:
		skin.panel_joint(rows[i], Vector3(0, spec[i][3], spec[i][0]), 0.012, Details.ALLOY)
	for side: float in [-1.0, 1.0]:
		for i in 5:
			var edge := Vector3(side * (0.348 + i * 0.010), 0.077 - i * 0.019, -2.43 + i * 0.108)
			skin.rod(edge + Vector3.UP * 0.029, edge + Vector3(0, -0.028, 0.015), 0.008, Details.ALLOY)
		# 翼根防滑踏条与后缘铰链。
		for i in 6:
			skin.plate(Vector3(side * 0.623, -0.198 - i * 0.0038 - i * i * 0.00085, -0.32 + i * 0.081),
				Vector3(0.146, 0.063, 0.013), Details.GRAPHITE, Basis(Vector3.RIGHT, -PI * 0.5 + 0.05 + i * 0.02))
		for x: float in [0.61, 1.49, 2.02, 3.52]:
			var t := maxf(0, (x - 1.70) / 2.30)
			var hinge := Vector3(side * x, -0.30 + 0.26 * t, 0.52 - 0.124 * t)
			skin.rod(hinge - Vector3.RIGHT * 0.048, hinge + Vector3.RIGHT * 0.048, 0.019, Details.GRAPHITE)
		var light := Vector3(side * 3.99, -0.04, -0.05)
		skin.rod(light - Vector3.BACK * 0.15, light + Vector3.BACK * 0.18, 0.046, Details.GRAPHITE)
	_mount(self, "CowlingAndWingHardware", skin.mesh(), Vector3.ZERO)


func _build_cabin_shell() -> void:
	var cabin := Details.new()
	cabin.plate(Vector3(0, 0.46, 0.06), Vector3(0.79, 1.72, 0.11), Details.INK, Basis(Vector3.RIGHT, -PI * 0.5))
	cabin.plate(Vector3(0, 0.63, -0.55), Vector3(0.71, 0.235, 0.24), Details.GRAPHITE)
	cabin.cockpit_shell(0, 0.51, 0.61, 1.0)
	for side: float in [-1.0, 1.0]:
		for i in range(_cockpit_sill.size() - 1):
			var offset := Vector3(side * 0.005, -0.037, 0)
			var mirror := Vector3(side, 1, 1)
			var a := _cockpit_sill[i] * mirror + offset
			var b := _cockpit_sill[i + 1] * mirror + offset
			cabin.rod(a, b, 0.011, TRIM)
			for t: float in [0.2, 0.5, 0.8]:
				var point := a.lerp(b, t) + Vector3.DOWN * 0.032
				cabin.rod(point, point + Vector3.RIGHT * side * 0.042, 0.009, Details.ALLOY)
		var handle := Vector3(side * 0.454, 0.405, 0.48)
		cabin.plate(handle, Vector3(0.19, 0.064, 0.041), Details.GRAPHITE, Basis(Vector3.UP, side * PI * 0.5))
		cabin.rod(handle + Vector3(side * 0.026, 0, -0.065), handle + Vector3(side * 0.026, 0, 0.065), 0.012, Details.ALLOY)
	_mount(_canopy, "CabinAndSill", cabin.mesh(), Vector3.ZERO)


func _build_fuselage_stripes(st: SurfaceTool, body_rows: Array) -> void:
	for start: int in [32, 18]:
		var rows := []
		var colors := []
		for i in body_rows.size():
			var ring: PackedVector3Array = body_rows[i]
			var stripe := PackedVector3Array()
			for j in 5:
				var p := ring[(start + j) % ring.size()]
				p.x += signf(p.x) * 0.004
				if i == body_rows.size() - 1:
					p = p.lerp(ring[start + 2] + Vector3(signf(p.x) * 0.004, 0, 0), 0.70)
				stripe.append(p)
			rows.append(stripe)
			colors.append(DARK.lerp(Color("#596b70"), 0.8 * float(i) / (body_rows.size() - 1)))
		MeshBuilder.strip(st, rows, colors, false, false, false, false, 4)


func _build_wings(st: SurfaceTool) -> void:
	var panels := Details.new()
	for side: float in [-1.0, 1.0]:
		var root_le := Vector3(side * 1.70, -0.30, -0.80)
		var tip_le := Vector3(side * 4.00, -0.04, -0.42)
		var hinge := root_le + Vector3(0, 0, 1.32)
		var tip_hinge := tip_le + Vector3(0, 0, 0.816)
		var main_wing := [
			{"le": Vector3(side * 0.30, -0.30, -0.80), "chord": 1.32, "t": 0.16, "c": WHITE},
		]
		var aileron := []
		for band: Array in [
			[0.0, WHITE], [0.48, WHITE], [0.485, DARK], [0.57, DARK],
			[0.575, TRIM], [0.605, TRIM], [0.61, ACCENT], [1.0, ACCENT],
		]:
			var span: float = band[0]
			var color: Color = band[1]
			var le := root_le.lerp(tip_le, span)
			var chord := lerpf(1.65, 1.02, span)
			main_wing.append({"le": le, "chord": chord * 0.80, "t": lerpf(0.16, 0.135, span), "c": color})
			var control_le := hinge.lerp(tip_hinge, span) - hinge + Vector3(0, 0, 0.012)
			control_le.x -= side * 0.02 * (2.0 * span - 1.0)
			aileron.append({"le": control_le, "chord": chord * 0.20 - 0.012, "t": 0.19, "c": color})
		var upper := MeshBuilder.wing(st, main_wing, Vector3.UP, side > 0.0, 18)
		panels.wing_panels(upper, false)
		var control := SurfaceTool.new()
		control.begin(Mesh.PRIMITIVE_TRIANGLES)
		MeshBuilder.wing(control, aileron, Vector3.UP, side > 0.0)
		control.generate_normals()
		var mesh := control.commit()
		var surface := _mount(self, "LeftAileron" if side < 0.0 else "RightAileron", mesh, hinge)
		surface.material_override = _paint_material()
		_ailerons.append(surface)
		_aileron_axes.append((tip_hinge - hinge).normalized())
	_mount(self, "WingPanels", panels.mesh(), Vector3.ZERO)


func _build_wing_markings() -> void:
	var stencil := FontVariation.new()
	stencil.base_font = ThemeDB.fallback_font
	stencil.variation_embolden = 1.1
	for i in 2:
		var label := Label3D.new()
		label.name = "SquadronMark" if i == 0 else "AircraftNumber"
		label.text = squadron_mark if i == 0 else aircraft_number
		label.font = stencil
		label.font_size = 90
		label.pixel_size = 0.0052
		label.outline_size = 0
		label.modulate = DARK
		label.shaded = true
		label.double_sided = false
		label.position = Vector3(-1.12 if i == 0 else 1.12, -0.188, -0.39)
		label.rotation.x = -PI * 0.5
		add_child(label)


func _build_flaps() -> void:
	var paint := _paint_material()
	for side: float in [-1.0, 1.0]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var stations := [
			{"le": Vector3.ZERO, "chord": 0.32, "t": 0.16, "c": WHITE},
			{"le": Vector3(side * 1.35, 0.0, 0.0), "chord": 0.32, "t": 0.16, "c": WHITE},
		]
		MeshBuilder.wing(st, stations, Vector3.UP, side > 0.0)
		st.generate_normals()
		var flap := MeshInstance3D.new()
		flap.name = "LeftFlap" if side < 0.0 else "RightFlap"
		flap.mesh = st.commit()
		flap.material_override = paint
		flap.position = Vector3(side * 0.34, -0.30, 0.526)
		add_child(flap)
		_flap_meshes.append(flap)


func _build_tail(st: SurfaceTool) -> void:
	var hardware := Details.new()
	for side: float in [-1.0, 1.0]:
		var stab := [
			{"le": Vector3(side * 0.10, 0.14, 3.30), "chord": 0.85, "t": 0.10, "c": WHITE},
			{"le": Vector3(side * 1.15, 0.14, 3.56), "chord": 0.62, "t": 0.10, "c": WHITE},
			{"le": Vector3(side * 1.15, 0.14, 3.56), "chord": 0.62, "t": 0.10, "c": ACCENT},
			{"le": Vector3(side * 1.39, 0.14, 3.64), "chord": 0.52, "t": 0.10, "c": ACCENT},
			{"le": Vector3(side * 1.46, 0.14, 3.71), "chord": 0.40, "t": 0.09, "c": ACCENT},
			{"le": Vector3(side * 1.49, 0.14, 3.80), "chord": 0.20, "t": 0.08, "c": ACCENT},
		]
		hardware.tail_hinge(MeshBuilder.wing(st, stab, Vector3.UP, side > 0.0), Vector3.UP, side)
		var id_label := Label3D.new()
		id_label.text = aircraft_number
		id_label.font_size = 72
		id_label.pixel_size = 0.0041
		id_label.modulate = WHITE
		id_label.outline_size = 0
		id_label.shaded = true
		id_label.double_sided = false
		id_label.position = Vector3(side * 0.055, 0.735, 3.81)
		id_label.rotation.y = side * PI * 0.5
		add_child(id_label)
	var fin := [
		{"le": Vector3(0.0, 0.18, 3.10), "chord": 1.20, "t": 0.10, "c": ACCENT},
		{"le": Vector3(0.0, 1.05, 3.60), "chord": 0.72, "t": 0.10, "c": ACCENT},
		{"le": Vector3(0.0, 1.06, 3.606), "chord": 0.7145, "t": 0.10, "c": WHITE},
		{"le": Vector3(0.0, 1.16, 3.666), "chord": 0.6595, "t": 0.10, "c": WHITE},
		{"le": Vector3(0.0, 1.17, 3.672), "chord": 0.654, "t": 0.10, "c": DARK},
		{"le": Vector3(0.0, 1.43, 3.81), "chord": 0.48, "t": 0.10, "c": DARK},
		{"le": Vector3(0.0, 1.46, 3.87), "chord": 0.37, "t": 0.10, "c": DARK},
	]
	var upper := MeshBuilder.wing(st, fin, Vector3.RIGHT, false)
	hardware.tail_hinge(upper, Vector3.RIGHT, -1)
	var other := []
	for row: PackedVector3Array in upper:
		other.append(Transform3D.FLIP_X * row)
	hardware.tail_hinge(other, Vector3.LEFT, 1)
	_mount(self, "TailDetails", hardware.mesh(), Vector3.ZERO)


func _build_spinner(st: SurfaceTool) -> void:
	var spec := [[-0.40, 0.004], [-0.32, 0.06], [-0.18, 0.11], [0.0, 0.15]]
	var rows := []
	var cols := []
	for s: Array in spec:
		rows.append(MeshBuilder.ring(Vector3(0.0, Aircraft.PROP_CENTER.y, COWL_FRONT + s[0]), s[1], s[1], 24, 2.0))
		cols.append(WHITE)
	MeshBuilder.strip(st, rows, cols, true, true, false, false, 0)


func _build_cowling_details() -> void:
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color("#595a53")
	metal.metallic = 0.76
	metal.roughness = 0.37
	var slots := StandardMaterial3D.new()
	slots.albedo_color = Color("#262d2c")
	slots.roughness = 0.88

	var vent := BoxMesh.new()
	vent.size = Vector3(0.026, 0.052, 0.078)
	for side: float in [-1.0, 1.0]:
		for i in 5:
			var louver := MeshInstance3D.new()
			louver.mesh = vent
			louver.material_override = slots
			louver.position = Vector3(side * (0.334 + i * 0.010), 0.073 - i * 0.019, -2.40 + i * 0.108)
			louver.rotation.y = -side * 0.12
			add_child(louver)
		var pipe := CylinderMesh.new()
		pipe.top_radius = 0.031
		pipe.bottom_radius = 0.034
		pipe.height = 0.26
		pipe.radial_segments = 12
		var exhaust := MeshInstance3D.new()
		exhaust.mesh = pipe
		exhaust.material_override = metal
		exhaust.position = Vector3(side * 0.275, -0.33, -1.76)
		exhaust.rotation.x = PI * 0.40
		add_child(exhaust)
	_build_cowling_intake()


func _build_cowling_intake() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shroud := [
		MeshBuilder.ring(Vector3(0, -0.212, -2.51), 0.138, 0.065, 24, 2.7),
		MeshBuilder.ring(Vector3(0, -0.246, -2.42), 0.171, 0.091, 24, 2.7),
		MeshBuilder.ring(Vector3(0, -0.294, -2.20), 0.167, 0.087, 24, 2.7),
		MeshBuilder.ring(Vector3(0, -0.341, -1.95), 0.091, 0.048, 24, 2.3),
	]
	MeshBuilder.strip(st, shroud, [FRAME, ACCENT, ACCENT, ACCENT], true, false, false)
	var throat := [
		shroud[0],
		MeshBuilder.ring(Vector3(0, -0.216, -2.51), 0.114, 0.044, 24, 2.7),
		MeshBuilder.ring(Vector3(0, -0.227, -2.45), 0.106, 0.041, 24, 2.7),
	]
	var recess := Color("#101719")
	MeshBuilder.strip(st, throat, [FRAME, FRAME, recess], true, false, false, true, 4)
	MeshBuilder.cap(st, throat.back(), recess, false)
	st.generate_normals()
	var intake := _mount(self, "CowlingIntake", st.commit(), Vector3.ZERO)
	intake.material_override = _paint_material()


func _build_armament() -> void:
	var armament := Node3D.new()
	armament.name = "Armament"
	add_child(armament)
	var pylon := WeaponModel.pylon()
	var pod := WeaponModel.gun_pod()
	for i in GUN_MOUNTS.size():
		var position_on_wing: Vector3 = GUN_MOUNTS[i]
		_mount(armament, "GunPylon%d" % i, pylon, position_on_wing + Vector3.UP * 0.12)
		_mount(armament, "GunPod%d" % i, pod, position_on_wing)
	if not has_guided_mounts:
		return
	var round_mesh := WeaponModel.guided_round()
	for i in GUIDED_MOUNTS.size():
		var position_on_airframe: Vector3 = GUIDED_MOUNTS[i]
		_mount(armament, "GuidedPylon%d" % i, pylon, position_on_airframe + Vector3.UP * 0.15)
		var round_node := _mount(armament, "GuidedRound%d" % i, round_mesh, position_on_airframe)
		round_node.visible = i < guided_rounds
		_guided_meshes.append(round_node)


func _mount(parent: Node3D, part_name: String, mesh: Mesh, center: Vector3) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.position = center
	parent.add_child(part)
	return part


func _build_prop() -> void:
	_prop_pivot = Node3D.new()
	_prop_pivot.name = "Prop"
	_prop_pivot.position = Aircraft.PROP_CENTER
	add_child(_prop_pivot)

	# 三叶桨：每片沿径向放样，根部大桨距、叶尖小桨距
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stations := [
		[0.12, 0.10, 0.050, 60.0, DARK],
		[0.30, 0.17, 0.035, 48.0, DARK],
		[0.60, 0.14, 0.020, 30.0, DARK],
		[0.86, 0.09, 0.012, 20.0, DARK],
		[0.86, 0.09, 0.012, 20.0, ACCENT],
		[0.95, 0.03, 0.006, 18.0, ACCENT],
	]
	for b in 3:
		var phi := TAU * b / 3.0
		var radial := Vector3(cos(phi), sin(phi), 0.0)
		var tangent := Vector3(-sin(phi), cos(phi), 0.0)
		var axial := Vector3(0.0, 0.0, 1.0)
		var rows := []
		var cols := []
		for s: Array in stations:
			var beta := deg_to_rad(s[3])
			var chord_dir := tangent * cos(beta) + axial * sin(beta)
			var thick_dir := -tangent * sin(beta) + axial * cos(beta)
			var pts := PackedVector3Array()
			pts.resize(8)
			for j in 8:
				var a := TAU * j / 8.0
				pts[j] = radial * float(s[0]) + chord_dir * (float(s[1]) * 0.5 * cos(a)) + thick_dir * (float(s[2]) * 0.5 * sin(a))
			rows.append(pts)
			cols.append(s[4])
		MeshBuilder.strip(st, rows, cols, true, true, true, false, 0)
	st.generate_normals()
	_blade_mat = StandardMaterial3D.new()
	_blade_mat.vertex_color_use_as_albedo = true
	_blade_mat.roughness = 0.5
	_blade_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_blades = MeshInstance3D.new()
	_blades.mesh = st.commit()
	_blades.mesh.surface_set_material(0, _blade_mat)
	_blades.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_prop_pivot.add_child(_blades)

	# 高转速时显示的半透明桨盘（中心与外缘透明，中段略深）
	var dst := SurfaceTool.new()
	dst.begin(Mesh.PRIMITIVE_TRIANGLES)
	var radii := [0.22, 0.55, 0.90, 0.96]
	var alphas := [0.0, 0.20, 0.16, 0.0]
	var drows := []
	var dcols := []
	for i in radii.size():
		var pts := PackedVector3Array()
		pts.resize(32)
		for j in 32:
			var a := TAU * j / 32.0
			pts[j] = Vector3(cos(a), sin(a), 0.0) * radii[i]
		drows.append(pts)
		dcols.append(Color(0.08, 0.08, 0.09, alphas[i]))
	MeshBuilder.strip(dst, drows, dcols, true, false, false, false, 0)
	_disc_mat = StandardMaterial3D.new()
	_disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_disc_mat.vertex_color_use_as_albedo = true
	_disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_disc_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_disc = MeshInstance3D.new()
	_disc.mesh = dst.commit()
	_disc.mesh.surface_set_material(0, _disc_mat)
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_disc.position = _prop_pivot.position
	_disc.visible = false
	add_child(_disc)


func _build_gear() -> void:
	# 轮罩（流线型整流罩）：沿 +Z 放样，机轮从下缘露出
	var spec := [
		[-0.50, 0.01, 0.02, 0.02],
		[-0.34, 0.07, 0.12, 0.04],
		[-0.08, 0.10, 0.17, 0.04],
		[0.20, 0.085, 0.14, 0.04],
		[0.44, 0.01, 0.02, 0.03],
	]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := []
	var cols := []
	for s: Array in spec:
		rows.append(MeshBuilder.ring(Vector3(0.0, s[3], s[0]), s[1], s[2], 24, 2.0))
		cols.append(ACCENT if s[0] <= -0.34 else WHITE)
	MeshBuilder.strip(st, rows, cols, true, true, true, false, 0)
	st.generate_normals()
	var pant_mesh := st.commit()
	pant_mesh.surface_set_material(0, _paint_material())

	var tire := StandardMaterial3D.new()
	tire.albedo_color = Color(0.07, 0.07, 0.08)
	tire.roughness = 0.9
	var hub_mat := StandardMaterial3D.new()
	hub_mat.albedo_color = Color("#96a0a0")
	hub_mat.metallic = 0.72
	hub_mat.roughness = 0.38
	var strut_mat := StandardMaterial3D.new()
	strut_mat.albedo_color = Color(0.72, 0.74, 0.76)
	strut_mat.metallic = 0.7
	strut_mat.roughness = 0.35
	var shaft := CylinderMesh.new()
	shaft.top_radius = 0.034
	shaft.bottom_radius = 0.043
	shaft.height = 1.0
	shaft.radial_segments = 12
	var sleeve := CylinderMesh.new()
	sleeve.top_radius = 0.066
	sleeve.bottom_radius = 0.054
	sleeve.height = 0.49
	sleeve.radial_segments = 12

	for i in Aircraft.GEAR.size():
		var g: Dictionary = Aircraft.GEAR[i]
		var wheel_r := 0.15 if g.nose else 0.18
		var node := Node3D.new()
		node.name = "Gear%d" % i
		var pant := MeshInstance3D.new()
		pant.mesh = pant_mesh
		if g.nose:
			pant.scale = Vector3(0.85, 0.85, 0.85)
		node.add_child(pant)
		var wheel := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = wheel_r
		cm.bottom_radius = wheel_r
		cm.height = 0.10
		cm.radial_segments = 20
		cm.rings = 1
		wheel.mesh = cm
		wheel.material_override = tire
		wheel.rotation.z = PI * 0.5
		node.add_child(wheel)
		var hub_mesh := CylinderMesh.new()
		hub_mesh.top_radius = wheel_r * 0.48
		hub_mesh.bottom_radius = hub_mesh.top_radius
		hub_mesh.height = 0.112
		hub_mesh.radial_segments = 16
		var hub := MeshInstance3D.new()
		hub.mesh = hub_mesh
		hub.material_override = hub_mat
		wheel.add_child(hub)
		add_child(node)
		_gear_nodes.append(node)

		var strut := _mount(self, "GearStrut%d" % i, shaft, Vector3.ZERO)
		strut.material_override = strut_mat
		_mount(strut, "Sleeve", sleeve, Vector3.UP * 0.22).material_override = hub_mat
		_struts.append(strut)
	_update_gear()


func _build_smoke() -> void:
	_smoke = CPUParticles3D.new()
	_smoke.name = "Smoke"
	_smoke.emitting = false
	_smoke.local_coords = false
	_smoke.amount = 180
	_smoke.lifetime = 2.6
	_smoke.direction = Vector3(0, 0, 1)
	_smoke.spread = 6.0
	_smoke.initial_velocity_min = 1.0
	_smoke.initial_velocity_max = 3.0
	_smoke.gravity = Vector3(0, 0.5, 0)
	_smoke.scale_amount_min = 1.2
	_smoke.scale_amount_max = 2.4
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.35))
	curve.add_point(Vector2(1.0, 1.0))
	_smoke.scale_amount_curve = curve
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.55))
	grad.set_color(1, Color(1, 1, 1, 0.0))
	_smoke.color_ramp = grad
	_smoke.mesh = MeshBuilder.soft_quad()
	_smoke.position = Vector3(0.0, 0.1, 4.4)
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_smoke)


func _build_immersion_fx() -> void:
	var soft_mat := MeshBuilder.soft_material()
	var soft_quad := MeshBuilder.soft_quad()

	# 双翼尖涡流
	var vortex_curve := Curve.new()
	vortex_curve.add_point(Vector2(0.0, 0.38))
	vortex_curve.add_point(Vector2(1.0, 1.0))
	var vortex_grad := Gradient.new()
	vortex_grad.set_color(0, Color(0.96, 0.98, 1.0, 0.18))
	vortex_grad.set_color(1, Color(0.96, 0.98, 1.0, 0.0))
	for side: float in [-1.0, 1.0]:
		var v := CPUParticles3D.new()
		v.name = "VortexLeft" if side < 0.0 else "VortexRight"
		v.emitting = false
		v.local_coords = false
		v.amount = 220
		v.lifetime = 0.28
		v.direction = Vector3(0, 0, 1)
		v.spread = 1.5
		v.initial_velocity_min = 0.2
		v.initial_velocity_max = 0.8
		v.gravity = Vector3.ZERO
		v.scale_amount_min = 0.42
		v.scale_amount_max = 0.72
		v.scale_amount_curve = vortex_curve
		v.color_ramp = vortex_grad
		v.mesh = soft_quad
		v.material_override = soft_mat
		v.position = Vector3(side * 4.0, 0.02, 0.42)
		v.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(v)
		if side < 0.0:
			_vortex_left = v
		else:
			_vortex_right = v

	# 战损黑烟
	_damage_smoke = CPUParticles3D.new()
	_damage_smoke.name = "DamageSmoke"
	_damage_smoke.emitting = false
	_damage_smoke.local_coords = false
	_damage_smoke.amount = 110
	_damage_smoke.lifetime = 1.9
	_damage_smoke.direction = Vector3(0, 0.08, 1)
	_damage_smoke.spread = 11.0
	_damage_smoke.initial_velocity_min = 2.0
	_damage_smoke.initial_velocity_max = 5.0
	_damage_smoke.gravity = Vector3(0, 1.4, 0)
	_damage_smoke.scale_amount_min = 1.1
	_damage_smoke.scale_amount_max = 2.6
	var ds_curve := Curve.new()
	ds_curve.add_point(Vector2(0.0, 0.4))
	ds_curve.add_point(Vector2(1.0, 1.1))
	_damage_smoke.scale_amount_curve = ds_curve
	var ds_grad := Gradient.new()
	ds_grad.set_color(0, Color(0.18, 0.17, 0.19, 0.65))
	ds_grad.set_color(1, Color(0.14, 0.14, 0.16, 0.0))
	_damage_smoke.color_ramp = ds_grad
	_damage_smoke.mesh = soft_quad
	_damage_smoke.material_override = soft_mat
	_damage_smoke.position = Vector3(0.0, 0.18, -1.55)
	_damage_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_damage_smoke)

	# 战损火光
	_damage_fire = CPUParticles3D.new()
	_damage_fire.name = "DamageFire"
	_damage_fire.emitting = false
	_damage_fire.local_coords = false
	_damage_fire.amount = 54
	_damage_fire.lifetime = 0.42
	_damage_fire.direction = Vector3(0, 0.1, 1)
	_damage_fire.spread = 16.0
	_damage_fire.initial_velocity_min = 3.0
	_damage_fire.initial_velocity_max = 7.0
	_damage_fire.gravity = Vector3(0, 1.2, 0)
	_damage_fire.scale_amount_min = 0.55
	_damage_fire.scale_amount_max = 1.15
	var df_grad := Gradient.new()
	df_grad.set_color(0, Color(1.0, 0.85, 0.35, 0.92))
	df_grad.add_point(0.35, Color(1.0, 0.42, 0.14, 0.82))
	df_grad.set_color(1, Color(0.25, 0.08, 0.04, 0.0))
	_damage_fire.color_ramp = df_grad
	_damage_fire.mesh = soft_quad
	_damage_fire.material_override = soft_mat
	_damage_fire.position = Vector3(0.0, 0.18, -1.55)
	_damage_fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_damage_fire)

	# 机炮枪口火光
	var flare := WeaponModel.light_streak(true)
	for mount: Vector3 in GUN_MOUNTS:
		var flash := _mount(self, "Flash%d" % _muzzle_flashes.size(), flare, mount + WeaponModel.GUN_MUZZLE)
		flash.rotation.y = PI
		flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flash.visible = false
		var bounce := OmniLight3D.new()
		bounce.name = "Glow"
		bounce.light_color = Color("#ffad59")
		bounce.omni_range = 2.6
		bounce.position.z = 0.4
		flash.add_child(bounce)
		_muzzle_flashes.append(flash)


func flash_guns() -> void:
	_muzzle_flash_t = FLASH_DURATION
	for flash in _muzzle_flashes:
		flash.scale = Vector3(0.15, 0.15, 0.56)
		flash.transparency = 0.0
		flash.get_node("Glow").light_energy = 2.6
		flash.visible = true


func _update_gear() -> void:
	var extension := aircraft.gear_extension if aircraft != null else 1.0
	var travel := smoothstep(0.0, 1.0, extension)
	for i in Aircraft.GEAR.size():
		var g: Dictionary = Aircraft.GEAR[i]
		var pos: Vector3 = g.pos
		var comp := aircraft.gear_compression[i] if aircraft != null else 0.0
		var wheel_r := 0.15 if g.nose else 0.18
		var pivot := pos + Vector3.UP * 0.17
		var deployed := pos + Vector3.DOWN * (float(g.len) - comp - wheel_r)
		var stowed := Vector3(0.0, -0.14, -1.03) if g.nose else Vector3(signf(pos.x) * 0.44, -0.30, pos.z)
		var wheel := _gear_nodes[i]
		wheel.position = stowed.lerp(deployed, travel)
		wheel.visible = extension > 0.02
		if g.nose:
			wheel.rotation.x = deg_to_rad(79.0) * (1.0 - travel)
			wheel.rotation.y = aircraft.nose_steer_angle(aircraft.linear_velocity.length()) if aircraft != null and aircraft.on_ground else 0.0
		else:
			wheel.rotation.z = -signf(pos.x) * deg_to_rad(80.0) * (1.0 - travel)
		var strut := _struts[i]
		var axis := pivot - wheel.position
		strut.visible = wheel.visible
		strut.position = (pivot + wheel.position) * 0.5
		strut.basis = Basis(Quaternion(Vector3.UP, axis.normalized())).scaled_local(Vector3(1.0, axis.length(), 1.0))


func _process(delta: float) -> void:
	if aircraft == null:
		return
	var rpm := 0.0 if aircraft.is_crashed else aircraft.engine_power * aircraft.engine_health
	var heavy_smoke := not aircraft.is_crashed and (aircraft.integrity < 0.72 or aircraft.engine_health < 0.72)
	var on_fire := not aircraft.is_crashed and (aircraft.integrity < 0.42 or aircraft.engine_health < 0.42)
	_smoke.emitting = not aircraft.is_crashed and smoke
	_smoke.color = Color.WHITE
	if _damage_smoke != null:
		_damage_smoke.emitting = heavy_smoke
	if _damage_fire != null:
		_damage_fire.emitting = on_fire
	var high_g_vortex := not aircraft.is_crashed and not aircraft.on_ground and aircraft.airspeed > 38.0 and (
		absf(aircraft.g_load) > 2.6 or absf(aircraft.alpha) > 0.16 or aircraft.stall_buffet > 0.15
	)
	if _vortex_left != null:
		_vortex_left.emitting = high_g_vortex
	if _vortex_right != null:
		_vortex_right.emitting = high_g_vortex
	# 先渲染当前强度再计时，避免低帧率下整次闪光被跳过。
	if _muzzle_flashes[0].visible:
		for flash in _muzzle_flashes:
			flash.visible = _muzzle_flash_t > 0.0
			flash.transparency = 1.0 - _muzzle_flash_t / FLASH_DURATION
			var intensity := 1.0 - flash.transparency
			flash.get_node("Glow").light_energy = 2.6 * intensity * intensity
			flash.scale.z = 0.12 + 0.44 * intensity
		_muzzle_flash_t = maxf(0.0, _muzzle_flash_t - delta)
	_prop_angle = fmod(_prop_angle + Aircraft.PROP_OMEGA * rpm * delta, TAU)
	_prop_pivot.rotation.z = -_prop_angle
	var blur := smoothstep(0.10, 0.42, rpm)
	_blade_mat.albedo_color.a = 1.0 - blur
	_blades.visible = blur < 0.98
	_disc_mat.albedo_color.a = blur
	_disc.visible = blur > 0.02
	for flap in _flap_meshes:
		flap.rotation.x = deg_to_rad(38.0) * aircraft.flaps
	var deflection := -deg_to_rad(22.0) * aircraft.cmd_aileron * aircraft.control_health
	for i in _ailerons.size():
		_ailerons[i].basis = Basis(_aileron_axes[i], deflection)
	_update_gear()
