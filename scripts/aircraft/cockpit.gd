extends Node3D
## 第一人称座舱模型与仪表开关的射线拾取。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Instruments := preload("res://scripts/ui/cockpit_instruments.gd")
const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")
const EYE := Vector3(0.0, 1.24, 0.32)
const FACE_SIZE := Vector2(0.88, 0.4086)
const INTERIOR_LAYER := 2
const MIRROR_EYE := Vector3(0.0, 1.27, 0.18)
const FRONT_SILL := Vector3(0.485, 0.88, -0.57)
const REAR_SILL := Vector3(0.49, 0.79, 0.44)
const CABIN_BACK := Vector3(0.443, 0.755, 0.93)

var aircraft: Aircraft
var game: Node
var _face: MeshInstance3D
var instruments: Instruments
var _trim := StandardMaterial3D.new()
var _grip := StandardMaterial3D.new()
var _metal := StandardMaterial3D.new()
var _stick: Node3D
var _throttle: MeshInstance3D
var _mirror_view: SubViewport
var _mirror_camera: Camera3D
var _windscreen_mat: ShaderMaterial
var _cabin_light: OmniLight3D


func _ready() -> void:
	_trim.albedo_color = Color("#252c2f")
	_trim.roughness = 0.66
	_grip.albedo_color = Color("#4b5154")
	_grip.roughness = 0.88
	_metal.albedo_color = Color("#a3acab")
	_metal.metallic = 0.65
	_metal.roughness = 0.43

	var screen := SubViewport.new()
	screen.size = Instruments.PANEL_SIZE
	screen.disable_3d = true
	screen.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(screen)
	instruments = Instruments.new()
	instruments.aircraft = aircraft
	instruments.game = game
	screen.add_child(instruments)

	var panel := QuadMesh.new()
	panel.size = FACE_SIZE
	var face_mat := StandardMaterial3D.new()
	face_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	face_mat.albedo_texture = screen.get_texture()
	_face = MeshInstance3D.new()
	_face.mesh = panel
	_face.material_override = face_mat
	_face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_face.layers = INTERIOR_LAYER
	_face.position = Vector3(0.0, 0.75, -0.51)
	_face.rotation.x = -0.28
	add_child(_face)

	var shell := BoxMesh.new()
	shell.size = Vector3(FACE_SIZE.x + 0.072, FACE_SIZE.y + 0.047, 0.10)
	var housing := MeshInstance3D.new()
	housing.mesh = shell
	housing.material_override = _trim
	housing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	housing.layers = INTERIOR_LAYER
	housing.position.z = -0.054
	_face.add_child(housing)

	_box(_face, Vector3(0.90, 0.094, 0.15), Vector3(0.0, -0.244, -0.084), _trim)
	_box(_face, Vector3(0.96, 0.026, 0.16), Vector3(0.0, 0.220, -0.044), _grip)
	_build_windshield_frame()
	_build_lower_cabin()
	_build_controls()
	_build_mirrors()
	_cabin_light = OmniLight3D.new()
	_cabin_light.name = "CabinNightLight"
	_cabin_light.position = Vector3(0.0, 0.92, -0.25)
	_cabin_light.light_color = Color("#8ed8b8")
	_cabin_light.omni_range = 1.4
	_cabin_light.omni_attenuation = 1.6
	_cabin_light.shadow_enabled = false
	_cabin_light.light_energy = 0.0
	add_child(_cabin_light)


func update_panel(camera: Camera3D, cursor: Vector2, interacting: bool) -> void:
	if visible:
		_stick.rotation.x = 0.19 + aircraft.cmd_elevator * 0.18
		_stick.rotation.z = -aircraft.cmd_aileron * 0.24
		_throttle.rotation.x = lerpf(-0.44, 0.44, aircraft.throttle)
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
		if _cabin_light != null:
			_cabin_light.light_energy = (1.0 - daylight) * 0.48
		_update_mirror_camera()


func action_at(camera: Camera3D, cursor: Vector2) -> StringName:
	var index := _button_index(camera, cursor)
	return Instruments.ACTIONS[index] if index >= 0 else &""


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
	return aircraft.get_global_transform_interpolated() * _face.transform


func _build_windshield_frame() -> void:
	var glass := SurfaceTool.new()
	glass.begin(Mesh.PRIMITIVE_TRIANGLES)
	var glass_center := Vector3(0.0, 1.22, -0.56)
	for side: float in [-1.0, 1.0]:
		var rail := FRONT_SILL * Vector3(side, 1.0, 1.0)
		var shoulder := Vector3(side * 0.50, 1.32, -0.57)
		var bend := Vector3(side * 0.45, 1.47, -0.52)
		var corner := Vector3(side * 0.34, 1.55, -0.48)
		var crown := Vector3(side * 0.15, 1.60, -0.46)
		var bow := Vector3(0.0, 1.61, -0.46)
		var sill := REAR_SILL * Vector3(side, 1.0, 1.0)
		var rear_rail := CABIN_BACK * Vector3(side, 1.0, 1.0)
		var aft_shoulder := Vector3(side * 0.43, 1.37, 0.86)
		var aft_roof := Vector3(side * 0.29, 1.55, 0.81)
		var roof_mid := Vector3(side * 0.34, 1.64, 0.17)
		_frame_tube(sill, rail, 0.016)
		_frame_tube(sill, rear_rail, 0.016)
		_frame_tube(corner, roof_mid, 0.012, _grip)
		_frame_tube(roof_mid, aft_roof, 0.012, _grip)
		_frame_tube(aft_roof, aft_shoulder, 0.014)
		_frame_tube(aft_shoulder, rear_rail, 0.014)
		_frame_tube(aft_roof, Vector3(0.0, 1.58, 0.81), 0.014)
		var arch := PackedVector3Array([rail, shoulder, bend, corner, crown, bow])
		arch.append(Vector3(0.0, rail.y, rail.z))
		arch.append(rail)
		for i in range(arch.size() - 1):
			if i < 5:
				_frame_tube(arch[i], arch[i + 1], 0.013)
			if i != 5:
				var p1 := arch[i if side < 0.0 else i + 1]
				var p2 := arch[i + 1 if side < 0.0 else i]
				glass.set_color(Color(0.59, 0.73, 0.80, 0.015))
				glass.set_uv(_glass_uv(glass_center))
				glass.add_vertex(glass_center)
				glass.set_color(Color(0.59, 0.73, 0.80, 0.065 if i < 5 else 0.025))
				glass.set_uv(_glass_uv(p1))
				glass.add_vertex(p1)
				glass.set_uv(_glass_uv(p2))
				glass.add_vertex(p2)
		for z: float in [-0.47, -0.22, 0.04]:
			var y := lerpf(rail.y, sill.y, (z - rail.z) / (sill.z - rail.z))
			_box(self, Vector3(0.012, 0.007, 0.013), Vector3(side * 0.473, y - 0.016, z), _metal)
	glass.generate_normals()
	_windscreen_mat = ShaderMaterial.new()
	_windscreen_mat.shader = preload("res://shaders/windscreen_rain.gdshader")
	var windscreen := MeshInstance3D.new()
	windscreen.mesh = glass.commit()
	windscreen.material_override = _windscreen_mat
	windscreen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	windscreen.layers = INTERIOR_LAYER
	add_child(windscreen)


static func _glass_uv(p: Vector3) -> Vector2:
	return Vector2(clampf(p.x / 1.04 + 0.5, 0.0, 1.0), clampf(1.0 - (p.y - 0.84) / 0.82, 0.0, 1.0))


func _build_lower_cabin() -> void:
	# 从窗沿放样到地板，把仪表台和左右侧壁接成同一个舱体。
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
	var colors := [Color("#435057"), Color("#4c575d"), Color("#535e65"), Color("#485259")]
	MeshBuilder.strip(st, rows, colors, false, false, false, true)
	st.generate_normals()
	var lining := StandardMaterial3D.new()
	lining.vertex_color_use_as_albedo = true
	lining.vertex_color_is_srgb = true
	lining.roughness = 0.86
	var tub := MeshInstance3D.new()
	tub.name = "CabinLining"
	tub.mesh = st.commit()
	tub.material_override = lining
	tub.layers = INTERIOR_LAYER
	tub.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(tub)

	_box(self, Vector3(0.934, 0.64, 0.055), Vector3(0.0, 0.555, -0.737), _trim)
	_box(self, Vector3(0.890, 0.53, 0.045), Vector3(0.0, 0.496, 0.923), _trim)
	_box(self, Vector3(0.20, 0.23, 0.15), Vector3(0.0, 0.37, -0.57), _trim)
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color("#24292c")
	rubber.roughness = 0.96
	_box(self, Vector3(0.73, 0.025, 1.59), Vector3(0.0, 0.245, 0.06), _grip)
	_box(self, Vector3(0.56, 0.080, 0.45), Vector3(0.0, 0.31, 0.43), _grip)
	var seat_back := _box(self, Vector3(0.58, 0.57, 0.097), Vector3(0.0, 0.58, 0.66), _grip)
	seat_back.rotation.x = 0.12
	for side: float in [-1.0, 1.0]:
		var sill_pad := _box(self, Vector3(0.044, 0.051, 0.69), Vector3(side * 0.446, 0.725, 0.04), _trim)
		sill_pad.rotation.x = 0.086
		_box(self, Vector3(0.064, 0.081, 0.39), Vector3(side * 0.269, 0.347, 0.44), rubber)
		_box(self, Vector3(0.20, 0.013, 0.56), Vector3(side * 0.188, 0.261, -0.142), rubber)
		for groove in 7:
			_box(self, Vector3(0.167, 0.005, 0.019), Vector3(side * 0.188, 0.269, -0.36 + groove * 0.071), _trim)
		_box(self, Vector3(0.052, 0.042, 0.105), Vector3(side * 0.19, 0.278, -0.55), _trim)
		var pedal := _box(self, Vector3(0.102, 0.135, 0.023), Vector3(side * 0.19, 0.344, -0.505), _metal)
		pedal.rotation.x = -0.30
		for notch in 3:
			_box(pedal, Vector3(0.085, 0.012, 0.006), Vector3(0.0, (notch - 1) * 0.038, 0.014), rubber)
	var boot := _box(self, Vector3(0.117, 0.074, 0.124), Vector3(0.0, 0.28, -0.34), _trim)
	boot.name = "StickBoot"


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

	for side: float in [-1.0, 1.0]:
		var center := Vector3(side * 0.54, 1.16, -0.51)
		_frame_tube(Vector3(side * 0.495, 1.135, -0.57), center, 0.010)
		var housing := _box(self, Vector3(0.18, 0.104, 0.025), center, _trim)
		housing.name = "LeftMirror" if side < 0.0 else "RightMirror"
		housing.rotation.y = -side * 0.22
		var glass := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(0.164, 0.088)
		glass.mesh = quad
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		mat.albedo_texture = _mirror_view.get_texture()
		# 朝后相机画面的右半边对应飞机左侧。翻转 U 使画面像镜面一样显示。
		mat.uv1_scale = Vector3(-0.50, 1.0, 1.0)
		mat.uv1_offset = Vector3(1.0 if side < 0.0 else 0.50, 0.0, 0.0)
		glass.material_override = mat
		glass.layers = INTERIOR_LAYER
		glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		glass.position.z = 0.018
		housing.add_child(glass)
	visibility_changed.connect(_sync_mirror_visibility)
	_sync_mirror_visibility()


func _sync_mirror_visibility() -> void:
	_mirror_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED


func _update_mirror_camera() -> void:
	var xf := aircraft.get_global_transform_interpolated()
	var facing_back := Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, -0.075)
	_mirror_camera.global_transform = Transform3D(xf.basis.orthonormalized() * facing_back, xf * MIRROR_EYE)


func _build_controls() -> void:
	_stick = Node3D.new()
	_stick.position = Vector3(0.0, 0.31, -0.34)
	add_child(_stick)
	_box(_stick, Vector3(0.028, 0.30, 0.026), Vector3(0.0, 0.15, 0.0), _metal)
	_box(_stick, Vector3(0.055, 0.113, 0.052), Vector3(0.0, 0.31, 0.026), _grip)
	var trigger := StandardMaterial3D.new()
	trigger.albedo_color = Color("#a03926")
	_box(_stick, Vector3(0.018, 0.012, 0.018), Vector3(0.0, 0.360, 0.035), trigger)
	_box(self, Vector3(0.075, 0.10, 0.25), Vector3(-0.39, 0.64, -0.24), _trim)
	_throttle = _box(self, Vector3(0.016, 0.12, 0.020), Vector3(-0.39, 0.70, -0.24), _metal)
	_box(_throttle, Vector3(0.073, 0.029, 0.040), Vector3(0.015, 0.067, 0.0), _grip)


func _box(parent: Node3D, dimensions: Vector3, center: Vector3, material: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = material
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	part.layers = INTERIOR_LAYER
	part.position = center
	parent.add_child(part)
	return part


func _frame_tube(start: Vector3, end: Vector3, radius: float, material: Material = null) -> void:
	var tube := CylinderMesh.new()
	tube.top_radius = radius
	tube.bottom_radius = radius
	tube.height = start.distance_to(end) + radius * 1.2
	tube.radial_segments = 10
	tube.rings = 0
	var part := MeshInstance3D.new()
	part.mesh = tube
	part.material_override = _trim if material == null else material
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	part.layers = INTERIOR_LAYER
	part.position = (start + end) * 0.5
	part.basis = Basis(Quaternion(Vector3.UP, (end - start).normalized()))
	add_child(part)
