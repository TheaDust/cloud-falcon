extends Node3D
## 任务系统舱的实体瞄准席。屏幕接入机腹的前下视摄像机。

const Mission := preload("res://scripts/game/bombing_mission.gd")
const Details := preload("res://scripts/aircraft/model_details.gd")
const DISPLAY_SIZE := Vector2i(1024, 576)
const CABIN_LAYER := 1 << 19
const NORMAL_FOV := 70.0
const FORWARD_VIEW_BIAS := deg_to_rad(11.0)

var mission: Mission
var dragging := false
@onready var camera: Camera3D = $SeatCamera
@onready var _display: MeshInstance3D = $Display
@onready var _payload_lamp: MeshInstance3D = $PayloadLamp
var _view: SubViewport
var _ground_camera: Camera3D
var _scope: Scope
var _aim_pixel := Vector2.INF
var _zoom := NORMAL_FOV
var _release_preview := PackedVector3Array()
var _seat_motion: Tween
var _seat_position := Vector3.ZERO


func _ready() -> void:
	_build_wall_lining()
	_seat_position = camera.position
	_view = SubViewport.new()
	_view.size = DISPLAY_SIZE
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_view)
	_ground_camera = Camera3D.new()
	_ground_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_ground_camera.keep_aspect = Camera3D.KEEP_WIDTH
	_ground_camera.cull_mask &= ~CABIN_LAYER
	_ground_camera.near = 0.18
	_ground_camera.far = 6500.0
	_view.add_child(_ground_camera)
	_ground_camera.make_current()
	_scope = Scope.new()
	_scope.mission = mission
	_scope.camera = _ground_camera
	_scope.size = Vector2(DISPLAY_SIZE)
	_view.add_child(_scope)
	mission.impact.connect(_scope.show_impact)
	var screen_material := _display.material_override.duplicate() as StandardMaterial3D
	screen_material.albedo_color = Color.WHITE
	screen_material.albedo_texture = _view.get_texture()
	_display.material_override = screen_material
	hide()


func _build_wall_lining() -> void:
	var cabin := Details.new()
	for side: float in [-1.0, 1.0]:
		var inward := Vector3.LEFT * side
		var base := Vector3(side * 0.892, 1.29, 0.11)
		var face := Basis(Vector3.UP, -side * PI * 0.5)
		cabin.plate(base, Vector3(0.68, 0.48, 0.035), Color("#445253"), face)
		cabin.plate(base + inward * 0.019, Vector3(0.51, 0.29, 0.014), Details.INK, face)
		for i in 8:
			var p := base + Vector3.UP * (i - 3.5) * 0.034 + inward * 0.033
			cabin.plate(p, Vector3(0.48, 0.016, 0.022), Color("#667879"), face)
		for h: float in [-0.195, 0.195]:
			for z: float in [-0.282, 0.282]:
				var p := base + Vector3(0, h, z)
				cabin.rod(p, p + inward * 0.025, 0.014, Details.ALLOY)
		for z: float in [-0.15, 0.25]:
			var p := Vector3(side * 0.92, 0.92, z)
			cabin.rod(p, p + inward * 0.07, 0.028, Details.GRAPHITE)
	var lining := MeshInstance3D.new()
	lining.name = "CabinVents"
	lining.mesh = cabin.mesh()
	lining.layers = CABIN_LAYER
	lining.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lining)


func open() -> void:
	_aim_pixel = Vector2.INF
	_zoom = NORMAL_FOV
	dragging = false
	_scope.feedback_time = 0.0
	show()
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_update_screen()
	camera.position = _seat_position + Vector3(0.0, 0.10, 0.43)
	camera.make_current()
	_seat_motion = create_tween()
	_seat_motion.tween_property(camera, "position", _seat_position, 0.36).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func close() -> void:
	if _seat_motion != null:
		_seat_motion.kill()
	dragging = false
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	hide()


func handle_mouse(event: InputEvent) -> void:
	if event is InputEventMouseMotion and dragging:
		_move_aim(_display_pixel(event.position))
	elif event is InputEventMouseButton:
		var pixel := _display_pixel(event.position)
		var on_screen := Rect2(Vector2.ZERO, Vector2(DISPLAY_SIZE)).has_point(pixel)
		match event.button_index:
			MOUSE_BUTTON_MIDDLE:
				dragging = event.pressed and _scope._image_rect().has_point(pixel)
				if dragging:
					_move_aim(pixel)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed and on_screen:
					var scale_factor := 0.82 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.82
					_zoom = clampf(_zoom * scale_factor, 30.0, 75.0)
					_update_screen()
			MOUSE_BUTTON_LEFT:
				if event.pressed and on_screen and not dragging and _scope.aim_visible():
					mission.drop(_release_preview)


func _move_aim(pixel: Vector2) -> void:
	if pixel.is_finite():
		var area := _scope._image_rect().grow(-18.0)
		_aim_pixel = pixel.clamp(area.position, area.end)
		_update_screen()


func _process(delta: float) -> void:
	if visible:
		_scope.feedback_time = maxf(0.0, _scope.feedback_time - delta)
		_update_screen()


func _update_screen() -> void:
	var pose := mission.aircraft.get_global_transform_interpolated()
	var neutral_path := mission.preview_release(pose)
	var eye := pose * Vector3(0.0, -1.5, -0.82)
	var offset := neutral_path[-1] - eye
	var forward := -pose.basis.z
	forward = Vector3(forward.x, 0.0, forward.z).normalized()
	var aim_pitch := atan2(-offset.y, Vector2(offset.x, offset.z).length())
	var half_vertical := atan(tan(deg_to_rad(_zoom) * 0.5) * DISPLAY_SIZE.y / DISPLAY_SIZE.x)
	# 让落点位于画面中下部，留出前方地形供观察。
	var center_pitch := aim_pitch - minf(FORWARD_VIEW_BIAS, half_vertical * 0.56)
	var down_limit := PI * 0.5 - half_vertical - deg_to_rad(2.0)
	var pitch := clampf(center_pitch, half_vertical + deg_to_rad(1.0), down_limit)
	var direction := forward.rotated(forward.cross(Vector3.UP), -pitch)
	_ground_camera.global_position = eye
	_ground_camera.look_at(eye + direction)
	_ground_camera.fov = _zoom
	_release_preview = neutral_path
	if _aim_pixel.is_finite():
		var ray := _ground_camera.project_ray_normal(_aim_pixel)
		var aim := mission.aim_on_terrain(eye, ray, _ground_camera.far)
		_release_preview = mission.preview_release(pose, aim) if aim.is_finite() else PackedVector3Array()
	_scope.aim_cursor = _aim_pixel
	_scope.aim_point = _release_preview[-1] if not _release_preview.is_empty() else Vector3.INF
	_scope.zoom = NORMAL_FOV / _zoom
	_payload_lamp.visible = mission.ammo > 0 or mission.payload_in_flight()
	_scope.queue_redraw()


func _display_pixel(point: Vector2) -> Vector2:
	var display_space := _display.global_transform.affine_inverse()
	var origin := display_space * camera.project_ray_origin(point)
	var ray := display_space.basis * camera.project_ray_normal(point)
	if ray.z >= 0.0:
		return Vector2.INF
	var contact := origin - ray * (origin.z / ray.z)
	var size: Vector2 = (_display.mesh as QuadMesh).size
	var uv := Vector2(contact.x / size.x, -contact.y / size.y) + Vector2(0.5, 0.5)
	return uv * Vector2(DISPLAY_SIZE)


class Scope extends Control:
	const GREEN := Color("#bff2d8")
	const AMBER := Color("#ffd28b")
	const INK := Color(0.035, 0.095, 0.09, 0.92)
	var mission: Mission
	var camera: Camera3D
	var aim_point := Vector3.INF
	var aim_cursor := Vector2.INF
	var zoom := 1.0
	var feedback_time := 0.0
	var last_hit := false

	func show_impact(_point: Vector3, hit: bool, finished: bool) -> void:
		if not finished and mission.hits == Mission.TARGET_POINTS.size():
			return
		last_hit = hit
		feedback_time = 2.0

	func _image_rect() -> Rect2:
		return Rect2(24.0, 68.0, size.x - 48.0, size.y - 136.0)

	func aim_visible() -> bool:
		return aim_point.is_finite() and not camera.is_position_behind(aim_point) and _image_rect().has_point(camera.unproject_position(aim_point))

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.18, 0.17, 0.10))
		var objective_count := 0 if mission.practice else mission.target_positions.size()
		for index in objective_count:
			var world := mission.target_positions[index] + Vector3.UP * 9.0
			if camera.is_position_behind(world):
				continue
			var point := camera.unproject_position(world)
			if not _image_rect().has_point(point):
				continue
			var destroyed := mission.target_destroyed(index)
			var marker := Color(GREEN, 0.64) if destroyed else AMBER
			var radius := 15.0
			draw_rect(Rect2(point - Vector2.ONE * radius, Vector2.ONE * radius * 2.0), Color(INK, 0.55))
			draw_rect(Rect2(point - Vector2.ONE * radius, Vector2.ONE * radius * 2.0), marker, false, 2.0)
			_text(point + Vector2(21, 7), Mission.TARGET_NAMES[index] + (" · 已摧毁" if destroyed else ""), 20, marker)

		var visible_impact := aim_visible()
		if aim_cursor.is_finite():
			var cursor_color := GREEN if visible_impact else AMBER
			for axis: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
				draw_line(aim_cursor - axis * 16.0, aim_cursor - axis * 8.0, cursor_color, 2.0, true)
				draw_line(aim_cursor + axis * 8.0, aim_cursor + axis * 16.0, cursor_color, 2.0, true)
		if visible_impact:
			var drop := camera.unproject_position(aim_point)
			draw_arc(drop, 21.0, 0, TAU, 40, INK, 5.0, true)
			draw_arc(drop, 21.0, 0, TAU, 40, GREEN, 2.0, true)
			draw_line(drop - Vector2(6, 0), drop + Vector2(6, 0), GREEN, 2.0)
			draw_line(drop - Vector2(0, 6), drop + Vector2(0, 6), GREEN, 2.0)
			var caption_y := 46.0 if drop.y + 46.0 <= _image_rect().end.y else -31.0
			_text(drop + Vector2(-40, caption_y), "预计落点", 20, GREEN)
		for payload in mission.payload_positions():
			if not camera.is_position_behind(payload):
				var mark := camera.unproject_position(payload)
				if _image_rect().has_point(mark):
					draw_polyline(PackedVector2Array([mark + Vector2(-5, 0), mark + Vector2(0, -5), mark + Vector2(5, 0), mark + Vector2(0, 5), mark + Vector2(-5, 0)]), AMBER, 2.0, true)

		draw_rect(Rect2(0, 0, size.x, 53.0), INK)
		draw_rect(Rect2(0, size.y - 53.0, size.x, 53.0), INK)
		draw_line(Vector2(0, 53), Vector2(size.x, 53), Color(GREEN, 0.44))
		draw_line(Vector2(0, size.y - 53), Vector2(size.x, size.y - 53), Color(GREEN, 0.44))
		_text(Vector2(21, 34), "前下视  /  %.1f×" % zoom, 24, GREEN)
		var payload_info := "自由训练    弹药 %d" % mission.ammo if mission.practice else "弹药 %d    目标 %d / %d" % [mission.ammo, mission.hits, objective_count]
		_text(Vector2(size.x - 274, 34), payload_info, 23, AMBER)
		if feedback_time > 0.0:
			var feedback := "训练弹落地" if mission.practice else ("命中" if last_hit else "未命中")
			_text(Vector2(size.x * 0.5 - 51, 34), feedback, 22, GREEN if mission.practice or last_hit else AMBER)
		_text(Vector2(21, size.y - 20), "滚轮缩放    中键拖动准星    左键逐枚投放", 22, GREEN)
		_text(Vector2(size.x - 292, size.y - 20), mission.status(), 20, GREEN)
		if not visible_impact:
			_text(Vector2(size.x * 0.5 - 64, size.y - 20), "请选择地面", 20, AMBER)

	func _text(pos: Vector2, value: String, font_size: int, color: Color) -> void:
		var font := ThemeDB.fallback_font
		draw_string(font, pos + Vector2(1, 2), value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, INK)
		draw_string(font, pos, value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
