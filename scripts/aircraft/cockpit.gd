extends Node3D
## 第一人称座舱模型与仪表开关的射线拾取。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Instruments := preload("res://scripts/ui/cockpit_instruments.gd")
const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const Details := preload("res://scripts/aircraft/model_details.gd")
const SurfaceShader := preload("res://shaders/cockpit_surface.gdshader")
const PanelShader := preload("res://shaders/cockpit_panel.gdshader")
const EYE := Vector3(0.0, 1.24, 0.32)
const BOMBER_SEAT_X := 0.28
const DECK_SCALE := Vector3(1.58, 1.08, 1.0)
const BOMBER_EYE := Vector3(-BOMBER_SEAT_X, 1.32, 0.49)
const FIGHTER_PANEL := Vector3(0.0, 0.75, -0.51)
const BOMBER_PANEL := Vector3(-BOMBER_SEAT_X, 0.77, -0.63)
const FACE_SIZE := Vector2(0.88, 0.4086)
const INTERIOR_LAYER := 2
const MIRROR_EYE := Vector3(0.0, 1.27, 0.18)
const FRONT_SILL := Vector3(0.485, 0.88, -0.57)
const REAR_SILL := Vector3(0.49, 0.79, 0.44)
const CABIN_BACK := Vector3(0.443, 0.755, 0.93)

var aircraft: Aircraft
var game: Node
var wide_flight_deck := false
var _face: MeshInstance3D
var instruments: Instruments
var _trim: ShaderMaterial
var _panel_frame: ShaderMaterial
var _leather: ShaderMaterial
var _grip: ShaderMaterial
var _rubber: ShaderMaterial
var _metal: ShaderMaterial
var _accent_red: ShaderMaterial
var _lining: ShaderMaterial
var _panel_mat: ShaderMaterial
var _stick: Node3D
var _throttle: Node3D
var _mirror_view: SubViewport
var _mirror_camera: Camera3D
var _windscreen_mat: ShaderMaterial
var _cabin_light: OmniLight3D
var _fighter_parts: Array[Node3D] = []
var _bomber_deck: Node3D
var _bomber_yokes: Array[Node3D] = []
var _bomber_throttle: Node3D
var _systems_needles: Array[Node3D] = []


func _ready() -> void:
	_init_materials()

	var screen := SubViewport.new()
	screen.size = Instruments.PANEL_SIZE
	screen.disable_3d = true
	screen.msaa_2d = Viewport.MSAA_4X
	screen.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(screen)
	instruments = Instruments.new()
	instruments.aircraft = aircraft
	instruments.game = game
	screen.add_child(instruments)

	var panel := QuadMesh.new()
	panel.size = FACE_SIZE
	_panel_mat = ShaderMaterial.new()
	_panel_mat.shader = PanelShader
	_panel_mat.set_shader_parameter("panel_tex", screen.get_texture())
	_panel_mat.set_shader_parameter("night", 0.0)
	_panel_mat.set_shader_parameter("daylight", 1.0)
	_face = MeshInstance3D.new()
	_face.mesh = panel
	_face.material_override = _panel_mat
	_face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_face.layers = INTERIOR_LAYER
	_face.position = FIGHTER_PANEL
	_face.rotation.x = -0.28
	add_child(_face)

	var housing := _box(_face, Vector3(FACE_SIZE.x + 0.072, FACE_SIZE.y + 0.047, 0.10), Vector3(0.0, 0.0, -0.054), _trim)
	housing.name = "PanelHousing"
	_box(_face, Vector3(0.90, 0.094, 0.15), Vector3(0.0, -0.244, -0.084), _trim)
	_build_panel_hardware()
	_build_glareshield()
	_build_windshield_frame()
	_build_lower_cabin()
	_build_sport_trim()
	_build_controls()
	_build_mirrors()
	for child in get_children():
		if child is Node3D and child != _face:
			_fighter_parts.append(child)
	_build_bomber_deck()

	_cabin_light = OmniLight3D.new()
	_cabin_light.name = "CabinNightLight"
	_cabin_light.position = Vector3(0.0, 1.38, -0.18)
	_cabin_light.light_color = Color("#8ed8b8")
	_cabin_light.omni_range = 1.8
	_cabin_light.omni_attenuation = 1.6
	_cabin_light.shadow_enabled = false
	_cabin_light.light_energy = 0.0
	add_child(_cabin_light)


func _init_materials() -> void:
	_trim = _make_surface_mat(Color("#232a2e"), Color("#2f383d"), 0.28, 0.62, 78.0, 0.15, 0)
	_panel_frame = _make_surface_mat(Color("#1a2024"), Color("#262f35"), 0.38, 0.50, 95.0, 0.12, 0)
	_leather = _make_surface_mat(Color("#1f2326"), Color("#2b3034"), 0.0, 0.74, 92.0, 0.18, 1)
	_grip = _make_surface_mat(Color("#2c3135"), Color("#3a4045"), 0.0, 0.90, 120.0, 0.20, 3)
	_rubber = _make_surface_mat(Color("#191d20"), Color("#22272b"), 0.0, 0.95, 110.0, 0.16, 3)
	_metal = _make_surface_mat(Color("#9ba4a8"), Color("#c2cbcf"), 0.82, 0.34, 96.0, 0.10, 2)
	_accent_red = _make_surface_mat(Color("#9e2d20"), Color("#bd3c2c"), 0.30, 0.42, 84.0, 0.10, 0)
	_lining = _make_surface_mat(Color("#3b444a"), Color("#4a555c"), 0.16, 0.78, 72.0, 0.14, 0, true)


static func _make_surface_mat(
	base: Color, secondary: Color, metallic: float, roughness: float,
	scale: float, bump: float, mode: int, vertex_color := false
) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SurfaceShader
	m.set_shader_parameter("base_color", base)
	m.set_shader_parameter("secondary_color", secondary)
	m.set_shader_parameter("metallic_val", metallic)
	m.set_shader_parameter("roughness_val", roughness)
	m.set_shader_parameter("grain_scale", scale)
	m.set_shader_parameter("bump_strength", bump)
	m.set_shader_parameter("surface_mode", mode)
	m.set_shader_parameter("use_vertex_color", vertex_color)
	return m


func update_panel(camera: Camera3D, cursor: Vector2, interacting: bool) -> void:
	if visible:
		var throttle_angle := lerpf(-0.44, 0.44, aircraft.throttle)
		if wide_flight_deck:
			for yoke in _bomber_yokes:
				yoke.position.z = -0.47 + aircraft.cmd_elevator * 0.045
				yoke.rotation.z = -aircraft.cmd_aileron * 0.37
			_bomber_throttle.rotation.x = throttle_angle
			_systems_needles[0].rotation.z = lerpf(2.22, -2.22, aircraft.engine_power)
			_systems_needles[1].rotation.z = lerpf(2.22, -2.22, aircraft.flaps)
			_systems_needles[2].rotation.z = lerpf(2.22, -2.22, aircraft.gear_extension)
		else:
			_stick.rotation.x = 0.19 + aircraft.cmd_elevator * 0.18
			_stick.rotation.z = -aircraft.cmd_aileron * 0.24
			_throttle.rotation.x = throttle_angle
			_update_mirror_camera()
		instruments.hovered = _button_index(camera, cursor) if interacting else -1
		instruments.queue_redraw()
		var rain_str := 0.0
		var daylight := 1.0
		if game != null and game.weather != null:
			rain_str = game.weather.rain_intensity
			daylight = game.weather.daylight
		if _windscreen_mat != null:
			_windscreen_mat.set_shader_parameter("rain_strength", rain_str)
			_windscreen_mat.set_shader_parameter("airspeed_norm", clampf(aircraft.airspeed / 85.0, 0.0, 1.0))
			_windscreen_mat.set_shader_parameter("daylight", daylight)
		if _panel_mat != null:
			_panel_mat.set_shader_parameter("daylight", daylight)
			_panel_mat.set_shader_parameter("night", clampf(1.0 - daylight, 0.0, 1.0))
		if _cabin_light != null:
			_cabin_light.light_energy = (1.0 - daylight) * 0.48


func action_at(camera: Camera3D, cursor: Vector2) -> StringName:
	var index := _button_index(camera, cursor)
	return Instruments.ACTIONS[index] if index >= 0 else &""


func set_wide_flight_deck(wide: bool) -> void:
	wide_flight_deck = wide
	scale = DECK_SCALE if wide else Vector3.ONE
	position = Vector3(0.0, -0.12, -1.05) if wide else Vector3.ZERO
	_face.position = BOMBER_PANEL if wide else FIGHTER_PANEL
	_face.scale = Vector3(0.66, 0.94, 1.0) if wide else Vector3.ONE
	for part in _fighter_parts:
		part.visible = not wide
	_bomber_deck.visible = wide
	_sync_mirror_visibility()


func eye_position() -> Vector3:
	return transform * (BOMBER_EYE if wide_flight_deck else EYE)


func _button_index(camera: Camera3D, cursor: Vector2) -> int:
	var to_panel := _panel_transform().affine_inverse()
	var origin := to_panel * camera.project_ray_origin(cursor)
	var direction := to_panel.basis * camera.project_ray_normal(cursor)
	if direction.z >= -0.001:
		return -1
	var hit := origin - direction * (origin.z / direction.z)
	var pixel := Vector2(hit.x / FACE_SIZE.x + 0.5, 0.5 - hit.y / FACE_SIZE.y) * Vector2(Instruments.PANEL_SIZE)
	return instruments.button_at(pixel)


func _panel_transform() -> Transform3D:
	return aircraft.get_global_transform_interpolated() * transform * _face.transform


static func _panel_pos(px: Vector2, z_offset: float = 0.0) -> Vector3:
	return Vector3(
		(px.x / float(Instruments.PANEL_SIZE.x) - 0.5) * FACE_SIZE.x,
		(0.5 - px.y / float(Instruments.PANEL_SIZE.y)) * FACE_SIZE.y,
		z_offset
	)


func _build_panel_hardware() -> void:
	var px_to_m := FACE_SIZE.x / float(Instruments.PANEL_SIZE.x)
	var main_bezel := _bezel_ring_mesh(0.0736, 0.0796, 0.0075, 28)
	var screw_mesh := _cyl_mesh(0.0026, 0.0026, 0.0025, 8)
	var dial_centers := [Vector2(163.0, 258.0), Vector2(418.0, 258.0), Vector2(673.0, 258.0)]
	for dc: Vector2 in dial_centers:
		var bezel := _mount_mesh(_face, main_bezel, _panel_pos(dc, 0.0), _panel_frame)
		bezel.name = "DialBezel"
		for sx: float in [-1.0, 1.0]:
			for sy: float in [-1.0, 1.0]:
				var sc := _mount_mesh(_face, screw_mesh, _panel_pos(dc, 0.0012) + Vector3(sx * 0.0755, sy * 0.0755, 0.0), _metal)
				sc.rotation.x = PI * 0.5

	# 4th bay (Radar in combat / Engine & G-Load in free flight): slightly wider aperture, lower profile.
	var fourth_bezel := _bezel_ring_mesh(0.0746, 0.0790, 0.0065, 28)
	_mount_mesh(_face, fourth_bezel, _panel_pos(Vector2(946.0, 254.0), 0.0), _panel_frame)
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			var sc := _mount_mesh(_face, screw_mesh, _panel_pos(Vector2(946.0, 254.0), 0.0012) + Vector3(sx * 0.0765, sy * 0.0765, 0.0), _metal)
			sc.rotation.x = PI * 0.5

	# Knurled instrument adjustment knobs (Attitude pitch trim & Altimeter QNH).
	var knob_body := _cyl_mesh(0.0066, 0.0070, 0.014, 12)
	var knob_cap := _cyl_mesh(0.0042, 0.0042, 0.002, 10)
	for kpx: Vector2 in [Vector2(332.0, 344.0), Vector2(587.0, 344.0)]:
		var kpos := _panel_pos(kpx, 0.007)
		var knob := _mount_mesh(_face, knob_body, kpos, _grip)
		knob.rotation.x = PI * 0.5
		var cap := _mount_mesh(_face, knob_cap, kpos + Vector3(0.0, 0.0, 0.0075), _metal)
		cap.rotation.x = PI * 0.5

	# Top 3 avionics screen perimeter frames (offset strictly outside glass rects).
	var readouts := [Rect2(107, 30, 228, 74), Rect2(377, 30, 310, 74), Rect2(729, 30, 284, 74)]
	for r: Rect2 in readouts:
		var c := _panel_pos(r.get_center(), 0.0015)
		var w := r.size.x * px_to_m
		var h := r.size.y * px_to_m
		var rib_t := 0.0032
		var rib_d := 0.0040
		_box(_face, Vector3(w + rib_t * 2.0, rib_t, rib_d), c + Vector3(0.0, h * 0.5 + rib_t * 0.5, 0.0), _panel_frame)
		_box(_face, Vector3(w + rib_t * 2.0, rib_t, rib_d), c + Vector3(0.0, -h * 0.5 - rib_t * 0.5, 0.0), _panel_frame)
		_box(_face, Vector3(rib_t, h, rib_d), c + Vector3(-w * 0.5 - rib_t * 0.5, 0.0, 0.0), _panel_frame)
		_box(_face, Vector3(rib_t, h, rib_d), c + Vector3(w * 0.5 + rib_t * 0.5, 0.0, 0.0), _panel_frame)

	# Horizontal dividing trim molding above the switch bank (y = 389 px).
	_box(_face, Vector3(0.835, 0.0045, 0.0060), _panel_pos(Vector2(560.0, 389.0), 0.0025), _panel_frame)

	# Switch bank perimeter pockets & divider guard rails (outside button_rect hitboxes).
	for i in Instruments.ACTIONS.size():
		var br := instruments.button_rect(i)
		var c := _panel_pos(br.get_center(), 0.0022)
		var bw := br.size.x * px_to_m
		var bh := br.size.y * px_to_m
		_box(_face, Vector3(bw + 0.006, 0.0030, 0.0055), c + Vector3(0.0, bh * 0.5 + 0.0022, 0.0), _panel_frame)
		_box(_face, Vector3(bw + 0.006, 0.0030, 0.0055), c + Vector3(0.0, -bh * 0.5 - 0.0022, 0.0), _panel_frame)
		if i == 0:
			_box(_face, Vector3(0.0040, bh + 0.006, 0.0070), c + Vector3(-bw * 0.5 - 0.0030, 0.0, 0.0010), _panel_frame)
		_box(_face, Vector3(0.0045, bh + 0.006, 0.0075), c + Vector3(bw * 0.5 + 0.0051, 0.0, 0.0012), _panel_frame)

	# Outer panel perimeter mounting bolts.
	var bolt := _cyl_mesh(0.0042, 0.0042, 0.004, 8)
	for bx: float in [-0.422, 0.0, 0.422]:
		for by: float in [-0.194, 0.194]:
			var b := _mount_mesh(_face, bolt, Vector3(bx, by, 0.0015), _metal)
			b.rotation.x = PI * 0.5


func _build_glareshield() -> void:
	# Sculpted leather anti-glare shroud over the panel, keeping top peak <= aircraft y=0.983 m.
	var xs := [-0.495, -0.450, -0.340, -0.180, 0.0, 0.180, 0.340, 0.450, 0.495]
	var z_profiles := [
		[-0.145, 0.175],
		[-0.080, 0.205],
		[-0.010, 0.222],
		[0.036, 0.227],
		[0.048, 0.221],
		[0.036, 0.206],
		[-0.025, 0.203],
	]
	var rows: Array[PackedVector3Array] = []
	var colors: Array[Color] = []
	for zp: Array in z_profiles:
		var row := PackedVector3Array()
		var z: float = zp[0]
		var peak_y: float = zp[1]
		for x: float in xs:
			var ax := absf(x) / 0.495
			var arch := pow(ax, 2.2)
			var y := lerpf(peak_y, 0.172 if z > -0.05 else 0.155, arch)
			row.append(Vector3(x, y, z))
		rows.append(row)
		colors.append(Color.WHITE)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	MeshBuilder.strip(st, rows, colors, false, false, false, false, 7)
	st.generate_normals()
	var shroud := _mount_mesh(_face, st.commit(), Vector3.ZERO, _leather)
	shroud.name = "Glareshield"

	# Subtle recessed defroster louver slots & front lip trim along glareshield top.
	for lx: float in [-0.24, -0.08, 0.08, 0.24]:
		_box(_face, Vector3(0.095, 0.004, 0.018), Vector3(lx, 0.219, -0.052), _rubber)

	# Tapered lower knee-bolster cheeks joining panel housing into sidewalls.
	for side: float in [-1.0, 1.0]:
		var cheek := _box(_face, Vector3(0.075, 0.18, 0.11), Vector3(side * 0.435, -0.14, -0.035), _trim)
		cheek.rotation.z = side * 0.16


func _build_windshield_frame() -> void:
	var half_arch := _subdivide_arch([
		FRONT_SILL * Vector3(-1.0, 1.0, 1.0),
		Vector3(-0.50, 1.32, -0.57),
		Vector3(-0.45, 1.47, -0.52),
		Vector3(-0.34, 1.55, -0.48),
		Vector3(-0.15, 1.60, -0.46),
		Vector3(0.0, 1.61, -0.46),
	])
	var full_arch := PackedVector3Array()
	full_arch.append_array(half_arch)
	for i in range(half_arch.size() - 2, -1, -1):
		var p := half_arch[i]
		full_arch.append(Vector3(-p.x, p.y, p.z))

	var frame_st := SurfaceTool.new()
	frame_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seal_st := SurfaceTool.new()
	seal_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var beam_profile := _chamfer_profile(0.015, 0.019, 0.005)
	var seal_profile := _chamfer_profile(0.007, 0.009, 0.002)

	# Main smooth arched windshield frame + inner rubber glass gasket.
	_extrude_profile(frame_st, full_arch, beam_profile, Vector3.BACK, true)
	var inner_arch := PackedVector3Array()
	var glass_center := Vector3(0.0, 1.22, -0.56)
	for p in full_arch:
		inner_arch.append(p.lerp(glass_center, 0.038))
	_extrude_profile(seal_st, inner_arch, seal_profile, Vector3.BACK, true)

	# Longitudinal side sills, roof rails, and aft canopy arch.
	for side: float in [-1.0, 1.0]:
		var rail := FRONT_SILL * Vector3(side, 1.0, 1.0)
		var corner := Vector3(side * 0.34, 1.55, -0.48)
		var sill := REAR_SILL * Vector3(side, 1.0, 1.0)
		var rear_rail := CABIN_BACK * Vector3(side, 1.0, 1.0)
		var aft_shoulder := Vector3(side * 0.43, 1.37, 0.86)
		var aft_roof := Vector3(side * 0.29, 1.55, 0.81)
		var roof_mid := Vector3(side * 0.34, 1.64, 0.17)

		_extrude_profile(frame_st, PackedVector3Array([rail, sill, rear_rail]), _chamfer_profile(0.016, 0.016, 0.004), Vector3.UP, true)
		_extrude_profile(seal_st, PackedVector3Array([corner, roof_mid, aft_roof]), _chamfer_profile(0.012, 0.012, 0.003), Vector3.UP, true)
		_extrude_profile(frame_st, PackedVector3Array([rear_rail, aft_shoulder, aft_roof, Vector3(0.0, 1.58, 0.81)]), _chamfer_profile(0.014, 0.014, 0.004), Vector3.BACK, true)

		# Machined sill lock latch & canopy hinge brackets.
		for z: float in [-0.47, -0.22, 0.04]:
			var y := lerpf(rail.y, sill.y, (z - rail.z) / (sill.z - rail.z))
			_box(self, Vector3(0.016, 0.009, 0.018), Vector3(side * 0.472, y - 0.013, z), _metal)
			_box(self, Vector3(0.010, 0.005, 0.012), Vector3(side * 0.464, y - 0.013, z), _trim)
		var latch_base := _box(self, Vector3(0.020, 0.015, 0.036), Vector3(side * 0.470, rail.y - 0.015, -0.34), _metal)
		latch_base.rotation.z = side * 0.12
		var latch_lever := _box(self, Vector3(0.009, 0.009, 0.042), Vector3(side * 0.459, rail.y - 0.016, -0.315), _panel_frame)
		latch_lever.rotation.y = side * 0.16
		_box(latch_lever, Vector3(0.009, 0.009, 0.014), Vector3(0.0, 0.0, 0.024), _accent_red)

	# Slim overhead canopy lock handle & compass mount boss on crown bow.
	var crown_boss := _box(self, Vector3(0.088, 0.018, 0.026), Vector3(0.0, 1.594, -0.455), _panel_frame)
	crown_boss.rotation.x = 0.22
	_box(crown_boss, Vector3(0.042, 0.010, 0.014), Vector3(0.0, -0.012, 0.004), _metal)

	frame_st.generate_normals()
	seal_st.generate_normals()
	_mount_mesh(self, frame_st.commit(), Vector3.ZERO, _trim).name = "CanopyFrame"
	_mount_mesh(self, seal_st.commit(), Vector3.ZERO, _rubber).name = "CanopySeal"

	# Smooth windscreen glazing fan matching the contoured arch loop (CW from +Z -> +Z normals).
	var glass := SurfaceTool.new()
	glass.begin(Mesh.PRIMITIVE_TRIANGLES)
	var loop := PackedVector3Array()
	loop.append_array(full_arch)
	loop.append(Vector3(0.0, FRONT_SILL.y, FRONT_SILL.z))
	loop.append(full_arch[0])
	for i in range(loop.size() - 1):
		var a := loop[i]
		var b := loop[i + 1]
		var is_arch_seg := i < full_arch.size() - 1
		glass.set_color(Color(0.59, 0.73, 0.80, 0.015))
		glass.set_uv(_glass_uv(glass_center))
		glass.add_vertex(glass_center)
		glass.set_color(Color(0.59, 0.73, 0.80, 0.065 if is_arch_seg else 0.025))
		glass.set_uv(_glass_uv(a))
		glass.add_vertex(a)
		glass.set_uv(_glass_uv(b))
		glass.add_vertex(b)
	glass.generate_normals()
	_windscreen_mat = ShaderMaterial.new()
	_windscreen_mat.shader = preload("res://shaders/windscreen_rain.gdshader")
	var windscreen := _mount_mesh(self, glass.commit(), Vector3.ZERO, _windscreen_mat)
	windscreen.name = "Windscreen"


static func _subdivide_arch(pts: Array[Vector3]) -> PackedVector3Array:
	# Chaikin corner refinement preserving exact endpoints for a crisp yet curved arch.
	var cur := PackedVector3Array(pts)
	for _pass in 2:
		var nxt := PackedVector3Array()
		nxt.append(cur[0])
		for i in range(cur.size() - 1):
			var a := cur[i]
			var b := cur[i + 1]
			if i > 0:
				nxt.append(a.lerp(b, 0.25))
			if i < cur.size() - 2:
				nxt.append(a.lerp(b, 0.75))
		nxt.append(cur[-1])
		cur = nxt
	return cur


static func _glass_uv(p: Vector3) -> Vector2:
	return Vector2(clampf(p.x / 1.04 + 0.5, 0.0, 1.0), clampf(1.0 - (p.y - 0.84) / 0.82, 0.0, 1.0))


func _build_lower_cabin() -> void:
	# 从窗沿放样到地板，把仪表台和左右侧壁接成同一个舱体，使用明暗梯度模拟舱底环境光遮蔽。
	var sections := [Vector3(0.462, 0.875, -0.75), FRONT_SILL, REAR_SILL, CABIN_BACK]
	var rows: Array[PackedVector3Array] = []
	for rail: Vector3 in sections:
		rows.append(PackedVector3Array([
			Vector3(-rail.x, rail.y, rail.z), Vector3(-rail.x + 0.023, rail.y - 0.041, rail.z),
			Vector3(-rail.x + 0.064, 0.48, rail.z), Vector3(-rail.x + 0.13, 0.235, rail.z),
			Vector3(rail.x - 0.13, 0.235, rail.z), Vector3(rail.x - 0.064, 0.48, rail.z),
			Vector3(rail.x - 0.023, rail.y - 0.041, rail.z), rail,
		]))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var colors := [Color("#747e85"), Color("#869299"), Color("#909ca4"), Color("#7c878e")]
	MeshBuilder.strip(st, rows, colors, false, false, false, true)
	st.generate_normals()
	var tub := _mount_mesh(self, st.commit(), Vector3.ZERO, _lining)
	tub.name = "CabinLining"

	# Front/rear bulkheads & center pedestal tunnel.
	_box(self, Vector3(0.934, 0.64, 0.055), Vector3(0.0, 0.555, -0.737), _trim)
	_box(self, Vector3(0.890, 0.53, 0.045), Vector3(0.0, 0.496, 0.923), _trim)
	_box(self, Vector3(0.20, 0.23, 0.15), Vector3(0.0, 0.37, -0.57), _trim)
	_box(self, Vector3(0.145, 0.055, 0.58), Vector3(0.0, 0.265, -0.26), _trim)

	# Ribbed cabin floor & rudder heel trays.
	_box(self, Vector3(0.73, 0.025, 1.59), Vector3(0.0, 0.245, 0.06), _rubber)
	for fz: float in [-0.45, -0.20, 0.05]:
		_box(self, Vector3(0.60, 0.008, 0.028), Vector3(0.0, 0.259, fz), _panel_frame)

	# Contoured bucket seat with leather side bolsters, harness straps & aft headrest (behind EYE z=0.32).
	_box(self, Vector3(0.50, 0.065, 0.43), Vector3(0.0, 0.305, 0.43), _leather)
	_box(self, Vector3(0.38, 0.072, 0.38), Vector3(0.0, 0.312, 0.42), _grip)
	var seat_back := _box(self, Vector3(0.46, 0.54, 0.082), Vector3(0.0, 0.575, 0.65), _leather)
	seat_back.rotation.x = 0.12
	var headrest := _box(self, Vector3(0.24, 0.17, 0.075), Vector3(0.0, 0.92, 0.70), _leather)
	headrest.rotation.x = 0.12
	for side: float in [-1.0, 1.0]:
		# Seat hip & shoulder side bolsters.
		_box(self, Vector3(0.068, 0.095, 0.40), Vector3(side * 0.245, 0.355, 0.43), _leather)
		var wing := _box(self, Vector3(0.062, 0.48, 0.105), Vector3(side * 0.245, 0.58, 0.625), _leather)
		wing.rotation.x = 0.12
		wing.rotation.y = -side * 0.18
		# Shoulder harness webbing.
		var strap := _box(self, Vector3(0.048, 0.38, 0.016), Vector3(side * 0.105, 0.64, 0.61), _rubber)
		strap.rotation.x = 0.12
		_box(strap, Vector3(0.054, 0.036, 0.022), Vector3(0.0, -0.06, 0.004), _metal)

		# Contoured leather sill coaming bolsters hugging the canopy sill rail.
		var bolster_st := SurfaceTool.new()
		bolster_st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var b_start := Vector3(side * 0.462, 0.848, -0.53)
		var b_mid := Vector3(side * 0.465, 0.805, -0.05)
		var b_end := Vector3(side * 0.465, 0.762, 0.42)
		_extrude_profile(bolster_st, PackedVector3Array([b_start, b_mid, b_end]), _oval_profile(0.022, 0.024, 10), Vector3.UP, true)
		bolster_st.generate_normals()
		_mount_mesh(self, bolster_st.commit(), Vector3.ZERO, _leather)

		# Rudder footwells & tubular aluminum scissor pedals.
		_box(self, Vector3(0.20, 0.013, 0.56), Vector3(side * 0.188, 0.261, -0.142), _rubber)
		for groove in 7:
			_box(self, Vector3(0.167, 0.005, 0.019), Vector3(side * 0.188, 0.269, -0.36 + groove * 0.071), _panel_frame)
		_box(self, Vector3(0.056, 0.040, 0.105), Vector3(side * 0.19, 0.278, -0.55), _trim)
		for arm_x: float in [-0.034, 0.034]:
			var arm := _mount_mesh(self, _cyl_mesh(0.007, 0.007, 0.14, 8), Vector3(side * 0.19 + arm_x, 0.312, -0.525), _metal)
			arm.rotation.x = 0.32
		var pedal := _box(self, Vector3(0.105, 0.135, 0.016), Vector3(side * 0.19, 0.346, -0.500), _metal)
		pedal.rotation.x = -0.30
		for notch in 3:
			_box(pedal, Vector3(0.088, 0.013, 0.007), Vector3(0.0, (notch - 1) * 0.038, 0.011), _rubber)

	# Interior structural fuselage frame ribs tucked below the sill bolster along lower walls.
	var rib_st := SurfaceTool.new()
	rib_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for rz: float in [-0.34, 0.02, 0.38]:
		var t := inverse_lerp(FRONT_SILL.z, REAR_SILL.z, rz)
		var sx := lerpf(FRONT_SILL.x, REAR_SILL.x, t)
		var rib_pts := PackedVector3Array([
			Vector3(-sx + 0.044, 0.67, rz),
			Vector3(-sx + 0.062, 0.48, rz),
			Vector3(-sx + 0.122, 0.246, rz),
			Vector3(sx - 0.122, 0.246, rz),
			Vector3(sx - 0.062, 0.48, rz),
			Vector3(sx - 0.044, 0.67, rz),
		])
		_extrude_profile(rib_st, rib_pts, _chamfer_profile(0.007, 0.009, 0.002), Vector3.BACK, true)
	rib_st.generate_normals()
	_mount_mesh(self, rib_st.commit(), Vector3.ZERO, _panel_frame).name = "CabinRibs"

	# Right-side auxiliary panel, circuit breakers, eyeball air vent & emergency handle.
	var r_console := _box(self, Vector3(0.068, 0.075, 0.36), Vector3(0.418, 0.625, -0.04), _panel_frame)
	r_console.rotation.z = 0.12
	for cb_i in 6:
		var cb := _mount_mesh(r_console, _cyl_mesh(0.0042, 0.0042, 0.010, 8), Vector3(-0.036, 0.014, -0.12 + cb_i * 0.042), _metal)
		cb.rotation.z = PI * 0.5
	var vent_housing := _mount_mesh(self, _cyl_mesh(0.022, 0.022, 0.018, 14), Vector3(0.422, 0.705, -0.42), _panel_frame)
	vent_housing.rotation.z = PI * 0.5
	var vent_ball := MeshInstance3D.new()
	var sp := SphereMesh.new()
	sp.radius = 0.016
	sp.height = 0.032
	sp.radial_segments = 14
	sp.rings = 8
	vent_ball.mesh = sp
	vent_ball.material_override = _grip
	vent_ball.layers = INTERIOR_LAYER
	vent_ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	vent_ball.position = Vector3(0.415, 0.705, -0.42)
	add_child(vent_ball)

	# Pleated accordion stick dust boot (keeping exact "StickBoot" node name).
	var boot := Node3D.new()
	boot.name = "StickBoot"
	boot.position = Vector3(0.0, 0.258, -0.34)
	add_child(boot)
	_mount_mesh(boot, _cyl_mesh(0.062, 0.068, 0.012, 16), Vector3(0.0, 0.006, 0.0), _panel_frame)
	for r_i in 4:
		var frac := float(r_i) / 3.0
		var r_bot := lerpf(0.056, 0.034, frac)
		var r_top := lerpf(0.042, 0.024, frac)
		_mount_mesh(boot, _cyl_mesh(r_top, r_bot, 0.018, 14), Vector3(0.0, 0.020 + r_i * 0.015, 0.0), _grip)


func _build_sport_trim() -> void:
	var trim := Details.new()
	var red := Color("#bd4328")
	# 前弓上的快锁与两侧握把，保留风挡中央和后视镜视野。
	trim.plate(Vector3(0, 1.584, -0.437), Vector3(0.161, 0.056, 0.042), Details.GRAPHITE)
	trim.rod(Vector3(-0.058, 1.581, -0.409), Vector3(0.058, 1.581, -0.409), 0.012, red)
	for side: float in [-1.0, 1.0]:
		var p := Vector3(side * 0.054, 1.581, -0.434)
		trim.rod(p, p + Vector3.BACK * 0.035, 0.009, Details.ALLOY)
		for h: float in [1.00, 1.09, 1.34, 1.415]:
			var bolt := Vector3(side * (0.491 if h < 1.35 else 0.479), h, -0.549 if h < 1.35 else -0.524)
			trim.rod(bolt - Vector3.BACK * 0.014, bolt + Vector3.BACK * 0.003, 0.005, Details.ALLOY)
		var top := Vector3(side * 0.417, 1.49, -0.456)
		var foot := Vector3(side * 0.484, 1.345, -0.493)
		trim.rod(top + Vector3.FORWARD * 0.039, top, 0.011, Details.ALLOY)
		trim.rod(foot + Vector3.FORWARD * 0.061, foot, 0.011, Details.ALLOY)
		trim.rod(top, foot, 0.012, Details.GRAPHITE)
		trim.rod(top.lerp(foot, 0.18), top.lerp(foot, 0.82), 0.014, Color("#8d4e32"))
		# 沿窗台走向的锁杆与缝线。
		var a := Vector3(side * 0.445, 0.86, -0.51)
		var b := Vector3(side * 0.448, 0.775, 0.42)
		trim.rod(a, b, 0.0022, Color("#b99267"))
		for i in 4:
			var catch := a.lerp(b, 0.11 + i * 0.203)
			trim.plate(catch, Vector3(0.028, 0.016, 0.042), Details.ALLOY)
			trim.rod(catch, catch + Vector3.UP * 0.012, 0.006, Details.INK)
	# 右侧内倾电气面板。
	var console := Node3D.new()
	console.name = "ElectricalConsole"
	console.position = Vector3(0.396, 0.656, -0.106)
	console.basis = Basis(Vector3.BACK, 0.42) * Basis(Vector3.RIGHT, -PI * 0.5)
	add_child(console)
	var bank := Details.new()
	bank.plate(Vector3.ZERO, Vector3(0.107, 0.46, 0.044), Details.GRAPHITE)
	for i in 3:
		var p := Vector3(0, 0.145 - i * 0.143, 0.025)
		bank.plate(p, Vector3(0.095, 0.133, 0.008), Color("#455157"))
		for j in 2:
			var center := p + Vector3(0, 0.018 - j * 0.048, 0.006)
			bank.plate(center + Vector3(0.021, 0, 0.002), Vector3(0.022, 0.005, 0.003), Details.IVORY)
			_toggle(bank, center + Vector3.LEFT * 0.016, i == 0)
	_mount_mesh(console, bank.mesh(), Vector3.ZERO, null)
	_mount_mesh(self, trim.mesh(), Vector3.ZERO, null).name = "CanopyHardware"


func _toggle(parts: Details, base: Vector3, guarded: bool) -> void:
	parts.rod(base, base + Vector3.BACK * 0.006, 0.012, Details.INK, 12)
	parts.rod(base + Vector3.BACK * 0.006, base + Vector3.BACK * 0.009, 0.009, Details.ALLOY, 6)
	var end := base + Vector3(0, 0.009, 0.031)
	parts.rod(base, end, 0.0036, Details.ALLOY)
	parts.rod(end - Vector3.BACK * 0.009, end, 0.0058, Color("#cf4a28") if guarded else Details.IVORY)
	if guarded:
		for side: float in [-1.0, 1.0]:
			parts.plate(base + Vector3(side * 0.016, 0, 0.013), Vector3(0.004, 0.036, 0.027), Color("#a6331e"))


func _build_mirrors() -> void:
	# 两块镜面裁切同一张后视画面，左右各取一半，避免每次刷新绘制两遍世界。
	_mirror_view = SubViewport.new()
	_mirror_view.name = "RearView"
	_mirror_view.size = Vector2i(512, 144)
	_mirror_view.world_3d = get_viewport().world_3d
	_mirror_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_mirror_view)
	_mirror_camera = Camera3D.new()
	_mirror_camera.fov = 43.0
	_mirror_camera.near = 0.18
	_mirror_camera.far = 25000.0
	_mirror_camera.cull_mask &= ~INTERIOR_LAYER
	_mirror_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_mirror_view.add_child(_mirror_camera)
	_mirror_camera.make_current()

	var housing_mesh := _mirror_housing_mesh(0.178, 0.100, 0.028)
	var clamp_mesh := _cyl_mesh(0.016, 0.016, 0.032, 12)
	var arm_mesh := _cyl_mesh(0.0065, 0.0085, 0.068, 10)
	var ball_mesh := _cyl_mesh(0.013, 0.011, 0.016, 12)

	for side: float in [-1.0, 1.0]:
		var center := Vector3(side * 0.54, 1.16, -0.51)
		var anchor := Vector3(side * 0.495, 1.14, -0.57)
		var clamp_node := _mount_mesh(self, clamp_mesh, anchor, _panel_frame)
		clamp_node.rotation.z = -side * 0.05

		var arm := _mount_mesh(self, arm_mesh, (anchor + center) * 0.5, _metal)
		arm.basis = Basis(Quaternion(Vector3.UP, (center - anchor).normalized()))

		var housing := _mount_mesh(self, housing_mesh, center, _panel_frame)
		housing.name = "LeftMirror" if side < 0.0 else "RightMirror"
		housing.rotation.y = -side * 0.22

		var ball := _mount_mesh(housing, ball_mesh, Vector3(0.0, 0.0, -0.020), _metal)
		ball.rotation.x = PI * 0.5

		# Thin recessed dark bezel lip framing the optical mirror glass.
		_box(housing, Vector3(0.168, 0.005, 0.008), Vector3(0.0, 0.0445, 0.014), _rubber)
		_box(housing, Vector3(0.168, 0.005, 0.008), Vector3(0.0, -0.0445, 0.014), _rubber)
		_box(housing, Vector3(0.005, 0.084, 0.008), Vector3(-0.082, 0.0, 0.014), _rubber)
		_box(housing, Vector3(0.005, 0.084, 0.008), Vector3(0.082, 0.0, 0.014), _rubber)

		var glass := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(0.160, 0.084)
		glass.mesh = quad
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		mat.albedo_color = Color(0.93, 0.97, 0.99)
		mat.albedo_texture = _mirror_view.get_texture()
		# 朝后相机画面的右半边对应飞机左侧。翻转 U 使画面像镜面一样显示。
		mat.uv1_scale = Vector3(-0.50, 1.0, 1.0)
		mat.uv1_offset = Vector3(1.0 if side < 0.0 else 0.50, 0.0, 0.0)
		glass.material_override = mat
		glass.layers = INTERIOR_LAYER
		glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		glass.position.z = 0.0155
		housing.add_child(glass)
	visibility_changed.connect(_sync_mirror_visibility)
	_sync_mirror_visibility()


func _sync_mirror_visibility() -> void:
	_mirror_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() and not wide_flight_deck else SubViewport.UPDATE_DISABLED


func _update_mirror_camera() -> void:
	var xf := aircraft.get_global_transform_interpolated()
	var facing_back := Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, -0.075)
	_mirror_camera.global_transform = Transform3D(xf.basis.orthonormalized() * facing_back, xf * transform * MIRROR_EYE)


func _build_bomber_deck() -> void:
	_bomber_deck = Node3D.new()
	_bomber_deck.name = "RockFalconFlightDeck"
	add_child(_bomber_deck)
	_bomber_deck.hide()

	var deck := _bomber_deck
	_box(deck, Vector3(1.12, 0.045, 1.64), Vector3(0, 0.26, 0.04), _rubber)
	_box(deck, Vector3(1.03, 1.19, 0.07), Vector3(0, 0.90, 0.89), _lining)
	_box(deck, Vector3(0.86, 0.06, 1.29), Vector3(0, 1.70, 0.16), _lining)
	for z: float in [-0.33, 0.23, 0.79]:
		_box(deck, Vector3(0.86, 0.038, 0.042), Vector3(0, 1.657, z), _trim)
	_box(deck, Vector3(1.10, 0.18, 0.22), Vector3(0, 0.71, -0.76), _trim)
	_box(deck, Vector3(1.15, 0.52, 0.10), Vector3(0, 0.513, -0.727), _lining).name = "ForwardBulkhead"
	for x: float in [-BOMBER_SEAT_X, BOMBER_SEAT_X]:
		_box(deck, Vector3(0.41, 0.018, 0.51), Vector3(x, 0.286, -0.395), _panel_frame).name = "HeelTray"
		for z: float in [-0.51, -0.38, -0.25]:
			_box(deck, Vector3(0.37, 0.006, 0.023), Vector3(x, 0.298, z), _rubber)

	var windshield := SurfaceTool.new()
	windshield.begin(Mesh.PRIMITIVE_TRIANGLES)
	var frame := SurfaceTool.new()
	frame.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lower := PackedVector3Array([Vector3(-0.57, 0.91, -0.81), Vector3(0.0, 0.93, -0.86), Vector3(0.57, 0.91, -0.81)])
	var upper := PackedVector3Array([Vector3(-0.43, 1.66, -0.48), Vector3(0.0, 1.69, -0.57), Vector3(0.43, 1.66, -0.48)])
	var frame_profile := _chamfer_profile(0.014, 0.022, 0.006)
	for i in lower.size():
		_extrude_profile(frame, PackedVector3Array([lower[i], upper[i]]), frame_profile, Vector3.BACK, true)
	for rail in [lower, upper]:
		_extrude_profile(frame, rail, frame_profile, Vector3.BACK, true)
	for pane in 2:
		for point in [lower[pane], upper[pane], upper[pane + 1], lower[pane], upper[pane + 1], lower[pane + 1]]:
			windshield.set_color(Color(0.59, 0.73, 0.80, 0.025))
			windshield.set_uv(_glass_uv(point))
			windshield.add_vertex(point)
	windshield.generate_normals()
	_mount_mesh(deck, windshield.commit(), Vector3.ZERO, _windscreen_mat).name = "FlightDeckWindscreen"

	for side: float in [-1.0, 1.0]:
		var edge := 0 if side < 0.0 else 2
		var aft_sill := Vector3(side * 0.56, 0.86, 0.88)
		var aft_roof := Vector3(side * 0.43, 1.66, 0.88)
		_extrude_profile(frame, PackedVector3Array([lower[edge], aft_sill, aft_roof, upper[edge]]), frame_profile, Vector3.BACK, true)
		_extrude_profile(frame, PackedVector3Array([Vector3(side * 0.56, 0.88, 0.37), Vector3(side * 0.43, 1.66, 0.45)]), frame_profile, Vector3.BACK, true)
		_box(deck, Vector3(0.06, 0.61, 1.69), Vector3(side * 0.585, 0.565, 0.035), _lining)
		_box(deck, Vector3(0.057, 0.055, 1.65), Vector3(side * 0.567, 0.87, 0.03), _leather).rotation.x = 0.03
		_build_bomber_seat(side * BOMBER_SEAT_X)
	frame.generate_normals()
	_mount_mesh(deck, frame.commit(), Vector3.ZERO, _trim).name = "FlightDeckWindowFrames"

	var systems := _box(deck, Vector3(0.49, 0.30, 0.14), Vector3(0.28, 0.76, -0.68), _trim)
	systems.name = "SystemsPanel"
	systems.rotation.x = -0.28
	_box(systems, Vector3(0.48, 0.036, 0.16), Vector3(0.0, 0.153, 0.045), _leather)
	_build_systems_panel(systems)
	_build_deck_trim()

	var pedestal := _box(deck, Vector3(0.14, 0.43, 0.79), Vector3(0.04, 0.48, -0.16), _panel_frame)
	pedestal.name = "TwinThrottlePedestal"
	_box(pedestal, Vector3(0.15, 0.026, 0.73), Vector3(0, 0.224, 0), _trim)
	_bomber_throttle = Node3D.new()
	_bomber_throttle.position = Vector3(0.04, 0.71, -0.25)
	deck.add_child(_bomber_throttle)
	for lever_x: float in [-0.033, 0.033]:
		_box(deck, Vector3(0.026, 0.008, 0.19), Vector3(lever_x + 0.04, 0.718, -0.25), _rubber)
		_box(_bomber_throttle, Vector3(0.015, 0.118, 0.017), Vector3(lever_x, 0.058, 0), _metal)
		var grip := _mount_mesh(_bomber_throttle, _cyl_mesh(0.024, 0.024, 0.049, 18), Vector3(lever_x, 0.12, 0), _grip)
		grip.rotation.z = PI * 0.5
		_mount_mesh(grip, _cyl_mesh(0.0246, 0.0246, 0.008, 18), Vector3.ZERO, _metal)


func _build_systems_panel(systems: Node3D) -> void:
	var parts := Details.new()
	var pale := Color("#b4e7cf")
	var needle_mat := StandardMaterial3D.new()
	needle_mat.albedo_color = Details.IVORY
	needle_mat.emission_enabled = true
	needle_mat.emission = pale
	needle_mat.emission_energy_multiplier = 0.45
	for i in 3:
		var center := Vector3((i - 1) * 0.153, 0.05, 0.075)
		parts.plate(center, Vector3(0.146, 0.166, 0.015), Color("#424e53"))
		# 抵消宽座舱的非等比缩放，指针在圆形表盘自己的坐标系里转动。
		var dial := Details.new()
		dial.rod(Vector3.ZERO, Vector3.BACK * 0.009, 0.074, Details.ALLOY, 32)
		dial.rod(Vector3.ZERO, Vector3.BACK * 0.012, 0.069, Details.INK, 32)
		var pivot := Vector3.BACK * 0.013
		for tick in 21:
			var direction := Vector3.UP.rotated(Vector3.BACK, lerpf(2.22, -2.22, tick / 20.0))
			var inner := 0.049 if tick % 5 == 0 else 0.057
			dial.rod(pivot + direction * inner, pivot + direction * 0.063, 0.0021, pale if tick < 19 else Details.OCHRE)
		dial.rod(pivot, pivot + Vector3.BACK * 0.008, 0.008, Details.ALLOY, 12)
		var face := _mount_mesh(systems, dial.mesh(), center + Vector3.BACK * 0.008, null)
		face.scale.x = DECK_SCALE.y / DECK_SCALE.x
		var needle := Node3D.new()
		needle.position = pivot + Vector3.BACK * 0.003
		face.add_child(needle)
		_systems_needles.append(needle)
		_box(needle, Vector3(0.005, 0.063, 0.003), Vector3(0, 0.02, 0), needle_mat)
		var caption := Label3D.new()
		caption.text = ["PWR", "FLAP", "GEAR"][i]
		caption.font_size = 48
		caption.pixel_size = 0.00041
		caption.outline_size = 0
		caption.modulate = pale
		caption.layers = INTERIOR_LAYER
		caption.position = pivot + Vector3(0, -0.036, 0.001)
		face.add_child(caption)
		for side: float in [-1.0, 1.0]:
			for h: float in [-0.062, 0.062]:
				var bolt := center + Vector3(side * 0.058, h, 0.007)
				parts.rod(bolt, bolt + Vector3.BACK * 0.005, 0.0045, Details.ALLOY)
		var strip := Vector3(center.x, -0.086, 0.076)
		parts.plate(strip, Vector3(0.145, 0.093, 0.014), Color("#39454b"))
		_toggle(parts, strip + Vector3(-0.036, 0, 0.008), i == 0)
		var knob := strip + Vector3(0.029, 0, 0.008)
		parts.rod(knob, knob + Vector3.BACK * 0.011, 0.031, Details.ALLOY, 20)
		parts.rod(knob, knob + Vector3.BACK * 0.032, 0.025, Details.INK, 12)
		parts.rod(knob + Vector3.BACK * 0.032, knob + Vector3(0, 0.022, 0.032), 0.0026, Details.IVORY)
	_mount_mesh(systems, parts.mesh(), Vector3.ZERO, null).name = "AuxiliaryInstruments"


func _build_deck_trim() -> void:
	# 头顶面板沿前顶梁倾斜，开关全部位于风挡上缘以上。
	var rack := Details.new()
	rack.plate(Vector3.ZERO, Vector3(0.72, 0.205, 0.048), Details.INK)
	for group in 4:
		var center := Vector3((group - 1.5) * 0.174, 0, 0.027)
		rack.plate(center, Vector3(0.166, 0.18, 0.013), Color("#49565a"))
		for i in 3:
			var p := center + Vector3((i - 1) * 0.047, 0.045, 0.008)
			_toggle(rack, p, group == 0)
			rack.plate(p + Vector3(0, -0.059, 0), Vector3(0.038, 0.025, 0.007), Details.INK)
			rack.plate(p + Vector3(0, -0.059, 0.005), Vector3(0.024, 0.008, 0.005), Details.OCHRE if group == 0 else Color("#83bbac"))
		for i in 5:
			var p := center + Vector3((i - 2) * 0.027, -0.055, 0.006)
			rack.rod(p, p + Vector3.BACK * 0.012, 0.009, Details.INK)
	var overhead := _mount_mesh(_bomber_deck, rack.mesh(), Vector3(0, 1.623, -0.264), null)
	overhead.name = "OverheadConsole"
	overhead.rotation.x = 1.15

	var fittings := Details.new()
	for side: float in [-1.0, 1.0]:
		var p := Vector3(0.04 + side * 0.058, 0.721, -0.25)
		for i in 11:
			var tick := p + Vector3.BACK * (i - 5) * 0.018
			fittings.rod(tick, tick - Vector3.RIGHT * side * (0.012 if i % 5 == 0 else 0.006), 0.0018, Details.IVORY)
		var rail := Vector3(side * 0.532, 0.899, -0.52)
		fittings.rod(rail, rail + Vector3(0, -0.035, 1.17), 0.009, Details.ALLOY)
		for i in 4:
			var lock := rail + Vector3(0, -0.008, 0.27) * i
			fittings.plate(lock, Vector3(0.035, 0.033, 0.069), Details.GRAPHITE)
			fittings.rod(lock, lock + Vector3.UP * 0.02, 0.008, Details.ALLOY)
	var top := Basis(Vector3.RIGHT, -PI * 0.5)
	fittings.plate(Vector3(0.04, 0.721, 0.039), Vector3(0.135, 0.33, 0.011), Color("#475459"), top)
	for i in 4:
		for j in 2:
			var point := Vector3(0.01 + j * 0.062, 0.734, -0.065 + i * 0.063)
			fittings.rod(point - Vector3.UP * 0.01, point, 0.024, Details.INK, 16)
			fittings.rod(point, point + Vector3.UP * 0.021, 0.016, Details.OCHRE if i == 0 else Details.ALLOY, 12)
			fittings.plate(point + Vector3.UP * 0.021, Vector3(0.003, 0.021, 0.002), Details.INK, top)
	_mount_mesh(_bomber_deck, fittings.mesh(), Vector3.ZERO, null).name = "DeckFittings"


func _build_bomber_seat(x: float) -> void:
	var seat := Node3D.new()
	seat.name = "PilotSeat" if x < 0.0 else "CopilotSeat"
	seat.position = Vector3(x, 0.31, 0.50)
	_bomber_deck.add_child(seat)
	_box(seat, Vector3(0.29, 0.13, 0.37), Vector3(0, 0.065, 0), _trim)
	_box(seat, Vector3(0.38, 0.075, 0.39), Vector3(0, 0.146, -0.025), _leather)
	var back := _box(seat, Vector3(0.34, 0.58, 0.11), Vector3(0, 0.41, 0.184), _leather)
	back.rotation.x = 0.16
	_box(back, Vector3(0.23, 0.15, 0.095), Vector3(0, 0.33, -0.018), _grip)
	for side: float in [-1.0, 1.0]:
		_box(seat, Vector3(0.052, 0.09, 0.33), Vector3(side * 0.163, 0.17, -0.025), _grip)
		_box(back, Vector3(0.032, 0.39, 0.013), Vector3(side * 0.079, 0.015, -0.06), _rubber)
		var pedal := _box(_bomber_deck, Vector3(0.092, 0.13, 0.034), Vector3(x + side * 0.108, 0.405, -0.61), _metal)
		pedal.rotation.x = -0.32
		for groove in 3:
			_box(pedal, Vector3(0.075, 0.012, 0.007), Vector3(0, (groove - 1) * 0.035, 0.019), _rubber)

	var yoke := Node3D.new()
	yoke.name = "PilotYoke" if x < 0.0 else "CopilotYoke"
	yoke.position = Vector3(x, 0.526, -0.47)
	_bomber_deck.add_child(yoke)
	_bomber_yokes.append(yoke)
	var column := _mount_mesh(yoke, _cyl_mesh(0.030, 0.036, 0.20, 16), Vector3(0, 0, -0.109), _panel_frame)
	column.rotation.x = PI * 0.5
	var grips := SurfaceTool.new()
	grips.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bar := PackedVector3Array([
		Vector3(-0.137, 0.091, -0.005), Vector3(-0.149, 0.028, 0.007), Vector3(-0.113, -0.027, 0.0),
		Vector3(0, -0.048, -0.006), Vector3(0.113, -0.027, 0.0), Vector3(0.149, 0.028, 0.007), Vector3(0.137, 0.091, -0.005),
	])
	_extrude_profile(grips, bar, _oval_profile(0.021, 0.021, 12), Vector3.BACK, true)
	grips.generate_normals()
	_mount_mesh(yoke, grips.commit(), Vector3.ZERO, _grip)
	_box(yoke, Vector3(0.091, 0.068, 0.062), Vector3(0, -0.029, 0), _trim)
	var hardware := Details.new()
	hardware.plate(Vector3(0, -0.029, 0.032), Vector3(0.08, 0.056, 0.009), Details.ALLOY)
	hardware.plate(Vector3(0, -0.029, 0.037), Vector3(0.067, 0.042, 0.005), Details.INK)
	for side: float in [-1.0, 1.0]:
		var p := Vector3(side * 0.137, 0.091, -0.005)
		hardware.rod(p, p + Vector3.UP * 0.011, 0.021, Details.ALLOY, 16)
		hardware.rod(p, p + Vector3.UP * 0.017, 0.012, Color("#cb492e") if side < 0 else Details.INK)
		hardware.rod(Vector3(0, -0.037, 0.041), Vector3(side * 0.024, -0.02, 0.041), 0.003, Details.IVORY)
	_mount_mesh(yoke, hardware.mesh(), Vector3.ZERO, null)


func _build_controls() -> void:
	# Center HOTAS control stick.
	_stick = Node3D.new()
	_stick.position = Vector3(0.0, 0.31, -0.34)
	add_child(_stick)
	var lower_col := _mount_mesh(_stick, _cyl_mesh(0.0135, 0.0155, 0.24, 12), Vector3(0.0, 0.12, 0.01), _metal)
	lower_col.rotation.x = 0.08
	var neck := _mount_mesh(_stick, _cyl_mesh(0.015, 0.0135, 0.07, 12), Vector3(0.0, 0.255, 0.022), _panel_frame)
	neck.rotation.x = 0.16

	var grip := Node3D.new()
	grip.position = Vector3(0.0, 0.325, 0.032)
	grip.rotation.x = 0.10
	_stick.add_child(grip)
	var handle := _mount_mesh(grip, _cyl_mesh(0.023, 0.021, 0.105, 14), Vector3.ZERO, _grip)
	handle.scale = Vector3(0.95, 1.0, 1.18)
	_mount_mesh(grip, _cyl_mesh(0.030, 0.026, 0.014, 14), Vector3(0.0, -0.045, 0.008), _panel_frame)
	var head := _mount_mesh(grip, _cyl_mesh(0.026, 0.023, 0.034, 14), Vector3(0.0, 0.056, 0.006), _panel_frame)
	head.rotation.x = -0.25
	head.scale = Vector3(1.05, 1.0, 1.25)
	# 4-way castle trim hat & red weapon pickle button.
	_mount_mesh(grip, _cyl_mesh(0.0085, 0.0095, 0.012, 8), Vector3(-0.011, 0.074, 0.014), _grip)
	_mount_mesh(grip, _cyl_mesh(0.0072, 0.0072, 0.010, 10), Vector3(0.012, 0.074, 0.011), _accent_red)
	# Curved front gun trigger.
	var trigger := _box(grip, Vector3(0.011, 0.026, 0.016), Vector3(0.0, 0.028, -0.029), _metal)
	trigger.rotation.x = 0.28

	# Left-side integrated throttle quadrant & side console.
	var console := Node3D.new()
	console.position = Vector3(-0.39, 0.635, -0.18)
	console.rotation.z = -0.10
	add_child(console)
	_box(console, Vector3(0.095, 0.092, 0.44), Vector3(0.0, -0.018, 0.06), _trim)
	_box(console, Vector3(0.082, 0.010, 0.24), Vector3(0.0, 0.032, -0.055), _panel_frame)
	# Recessed travel slot & curved brushed-metal detent gate.
	_box(console, Vector3(0.018, 0.014, 0.16), Vector3(0.0, 0.036, -0.06), _rubber)
	_box(console, Vector3(0.012, 0.012, 0.16), Vector3(0.022, 0.038, -0.06), _metal)
	for tick_i in 5:
		_box(console, Vector3(0.014, 0.004, 0.005), Vector3(0.024, 0.044, -0.125 + tick_i * 0.032), _rubber)
	# Friction tension knob on inboard side.
	var fric := _mount_mesh(console, _cyl_mesh(0.017, 0.017, 0.014, 12), Vector3(0.052, 0.008, -0.06), _grip)
	fric.rotation.z = PI * 0.5
	# Pitch trim wheel & radio knobs aft of throttle quadrant.
	var trim_wheel := _mount_mesh(console, _cyl_mesh(0.034, 0.034, 0.014, 16), Vector3(0.020, 0.028, 0.115), _grip)
	trim_wheel.rotation.z = PI * 0.5
	_box(trim_wheel, Vector3(0.006, 0.016, 0.008), Vector3(0.030, 0.0, 0.0), _metal)
	for knob_z: float in [0.19, 0.235]:
		_mount_mesh(console, _cyl_mesh(0.009, 0.010, 0.014, 10), Vector3(-0.012, 0.035, knob_z), _metal)

	# Articulated throttle lever pivot (driven by _throttle.rotation.x in update_panel).
	_throttle = Node3D.new()
	_throttle.position = Vector3(-0.39, 0.672, -0.24)
	add_child(_throttle)
	var t_arm := _box(_throttle, Vector3(0.012, 0.115, 0.018), Vector3(0.0, 0.055, 0.0), _metal)
	t_arm.rotation.z = -0.08
	var t_grip := _mount_mesh(_throttle, _cyl_mesh(0.017, 0.017, 0.072, 14), Vector3(0.022, 0.115, 0.0), _grip)
	t_grip.rotation.z = PI * 0.5
	t_grip.scale = Vector3(1.12, 1.0, 1.25)
	_mount_mesh(_throttle, _cyl_mesh(0.0055, 0.0055, 0.008, 8), Vector3(0.056, 0.118, -0.004), _accent_red).rotation.z = PI * 0.5


func _box(parent: Node3D, dimensions: Vector3, center: Vector3, material: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	return _mount_mesh(parent, mesh, center, material)


func _mount_mesh(parent: Node3D, mesh: Mesh, center: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = material
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	part.layers = INTERIOR_LAYER
	part.position = center
	parent.add_child(part)
	return part


static func _cyl_mesh(top_r: float, bot_r: float, height: float, radial_segs: int) -> CylinderMesh:
	var cyl := CylinderMesh.new()
	cyl.top_radius = top_r
	cyl.bottom_radius = bot_r
	cyl.height = height
	cyl.radial_segments = radial_segs
	cyl.rings = 0
	return cyl


static func _bezel_ring_mesh(r_inner: float, r_outer: float, depth: float, segs: int) -> ArrayMesh:
	var r_mid_in := r_inner + (r_outer - r_inner) * 0.22
	var r_mid_out := r_outer - (r_outer - r_inner) * 0.28
	var profile := [
		Vector2(r_inner, -0.001),
		Vector2(r_inner, depth * 0.72),
		Vector2(r_mid_in, depth),
		Vector2(r_mid_out, depth),
		Vector2(r_outer, depth * 0.45),
		Vector2(r_outer, -0.001),
	]
	var rows: Array[PackedVector3Array] = []
	var colors: Array[Color] = []
	for i in range(segs + 1):
		var phi := TAU * float(i) / float(segs)
		var c := cos(phi)
		var s := sin(phi)
		var row := PackedVector3Array()
		for pt: Vector2 in profile:
			row.append(Vector3(pt.x * c, pt.x * s, pt.y))
		rows.append(row)
		colors.append(Color.WHITE)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	MeshBuilder.strip(st, rows, colors, true, false, false, false, 1)
	st.generate_normals()
	return st.commit()


static func _mirror_housing_mesh(width: float, height: float, depth: float) -> ArrayMesh:
	# Chamfered aerodynamic shell oriented in housing local space with front face at z = +depth*0.5.
	var sections := [
		[width * 0.26, height * 0.28, -depth * 0.56],
		[width * 0.44, height * 0.44, -depth * 0.16],
		[width * 0.50, height * 0.50, depth * 0.28],
		[width * 0.48, height * 0.48, depth * 0.52],
	]
	var rows: Array[PackedVector3Array] = []
	var colors: Array[Color] = []
	for s: Array in sections:
		rows.append(MeshBuilder.ring(Vector3(0.0, 0.0, s[2]), s[0], s[1], 16, 4.2))
		colors.append(Color.WHITE)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	MeshBuilder.strip(st, rows, colors, true, true, true, false, 2)
	st.generate_normals()
	return st.commit()


static func _chamfer_profile(hw: float, hh: float, ch: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(hw, -hh + ch),
		Vector2(hw, hh - ch),
		Vector2(hw - ch, hh),
		Vector2(-hw + ch, hh),
		Vector2(-hw, hh - ch),
		Vector2(-hw, -hh + ch),
		Vector2(-hw + ch, -hh),
		Vector2(hw - ch, -hh),
	])


static func _oval_profile(rx: float, ry: float, segs: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in segs:
		var a := TAU * float(i) / float(segs)
		pts.append(Vector2(rx * cos(a), ry * sin(a)))
	return pts


static func _extrude_profile(st: SurfaceTool, pts: PackedVector3Array, profile: PackedVector2Array, binormal_hint: Vector3, cap_ends: bool) -> void:
	var rows: Array[PackedVector3Array] = []
	var colors: Array[Color] = []
	var n := pts.size()
	for i in n:
		var t: Vector3
		if i == 0:
			t = (pts[1] - pts[0]).normalized()
		elif i == n - 1:
			t = (pts[n - 1] - pts[n - 2]).normalized()
		else:
			t = ((pts[i] - pts[i - 1]).normalized() + (pts[i + 1] - pts[i]).normalized()).normalized()
		var ref := binormal_hint
		if ref.is_zero_approx() or absf(t.dot(ref.normalized())) > 0.96:
			ref = Vector3.UP if absf(t.y) < 0.9 else Vector3.BACK
		var right := ref.cross(t).normalized()
		var up := t.cross(right).normalized()
		var row := PackedVector3Array()
		for pv: Vector2 in profile:
			row.append(pts[i] + right * pv.x + up * pv.y)
		rows.append(row)
		colors.append(Color.WHITE)
	MeshBuilder.strip(st, rows, colors, true, cap_ends, cap_ends, false, 1)
