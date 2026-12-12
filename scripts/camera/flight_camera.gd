extends Node3D
## 飞行相机：追尾视角（默认）与座舱视角，按 C 切换。
## 追尾视角以航迹方向为主、机身方向为辅，地平线始终保持水平（坡度只体现在飞机上）；
## 追尾视角下中键可绕飞机自由旋转、不限角度；座舱视角的中键观察仍限制在座舱视野内。
## 坠毁后镜头绕残骸缓慢环绕。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Cockpit := preload("res://scripts/aircraft/cockpit.gd")
const COCKPIT_FOV := 82.0
const BOMBER_COCKPIT_FOV := 87.0
const LOOK_YAW_LIMIT := PI * 0.5
const LOOK_PITCH_LIMIT := PI / 6.0
const LOOK_SENSITIVITY := 0.0035

enum Mode { CHASE, COCKPIT }

var aircraft: Aircraft
var cockpit: Cockpit
var flight_input: Node
var mode := Mode.CHASE
var camera: Camera3D
var look_yaw := 0.0
var look_pitch := 0.0
## 过载生理视觉效果：>0 为黑视，<0 为红视，范围 -1..1
var g_effect := 0.0

var _dir := Vector3.FORWARD
var _up := Vector3.UP
var _snap := true
var _orbit := 0.0
var _orbiting := false
var _shake_t := 0.0
var _touchdown_bump := 0.0
var _cockpit_look := Quaternion.IDENTITY
var _cockpit_view_angles := Vector2.ZERO
var _head_offset := Vector3.ZERO
var _recoil := 0.0


func _ready() -> void:
	camera = Camera3D.new()
	camera.near = 0.3
	camera.far = 400000.0
	camera.fov = 68.0
	# 相机每帧在 _process 里跟随飞机「插值后」的位姿（与飞机实际渲染位置一致），
	# 自身不能再被物理插值二次插值，否则座舱视角里眼点会相对机身前后漂移。
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	camera.current = true


func toggle_mode() -> void:
	mode = Mode.COCKPIT if mode == Mode.CHASE else Mode.CHASE
	_snap = true


func move_view(relative: Vector2) -> void:
	var yaw := relative.x * LOOK_SENSITIVITY
	var pitch := -relative.y * LOOK_SENSITIVITY
	if mode == Mode.COCKPIT:
		look_yaw = clampf(look_yaw + yaw, -LOOK_YAW_LIMIT, LOOK_YAW_LIMIT)
		look_pitch = clampf(look_pitch + pitch, -LOOK_PITCH_LIMIT, LOOK_PITCH_LIMIT)
	else:
		# 追尾视角绕飞机自由环绕，水平与垂直方向都不设角度上限。
		look_yaw = wrapf(look_yaw + yaw, -PI, PI)
		look_pitch = wrapf(look_pitch + pitch, -PI, PI)


## 瞬移后调用：下一帧直接对齐，不做平滑
func snap() -> void:
	_snap = true
	look_yaw = 0.0
	look_pitch = 0.0
	_touchdown_bump = 0.0
	g_effect = 0.0
	_head_offset = Vector3.ZERO
	_recoil = 0.0


func weapon_recoil(guided: bool) -> void:
	_recoil = maxf(_recoil, 1.0 if guided else 0.45)


func touchdown(strength: float) -> void:
	_touchdown_bump = lerpf(0.009, 0.040, strength)


func _process(delta: float) -> void:
	if aircraft == null:
		return
	var xf := aircraft.get_global_transform_interpolated()
	var b := xf.basis
	var origin := xf.origin
	var v := aircraft.linear_velocity
	var speed := v.length()
	var fwd := -b.z.normalized()
	if aircraft.is_crashed:
		g_effect = 0.0
		_head_offset = Vector3.ZERO
		_recoil = 0.0
		_update_crash_camera(origin, delta)
		return
	if not aircraft.on_ground:
		var g := aircraft.g_load
		if g > 4.0:
			g_effect = minf(1.0, g_effect + (g - 4.0) * 0.22 * delta)
		elif g < -1.8:
			g_effect = maxf(-1.0, g_effect + (g + 1.8) * 0.30 * delta)
		else:
			g_effect = move_toward(g_effect, 0.0, 0.45 * delta)
	else:
		g_effect = move_toward(g_effect, 0.0, 0.8 * delta)
	_recoil = _recoil * exp(-delta * 18.0) if _recoil > 0.002 else 0.0
	if flight_input != null and not flight_input.view_pointer_active:
		look_yaw = move_toward(look_yaw, 0.0, delta * 4.5)
		look_pitch = move_toward(look_pitch, 0.0, delta * 4.5)
	_orbiting = false
	_shake_t += delta
	var bump := _touchdown_bump
	_touchdown_bump = move_toward(_touchdown_bump, 0.0, delta * 0.18)
	if mode == Mode.COCKPIT:
		_update_cockpit_camera(xf, delta, bump)
		return

	var shake := 0.010 * smoothstep(55.0, 95.0, speed) + 0.020 * clampf((absf(aircraft.g_load) - 3.0) / 3.0, 0.0, 1.0)
	shake += _recoil * 0.018
	if aircraft.stall_warning:
		shake += 0.065 * aircraft.stall_buffet
	camera.h_offset = sin(_shake_t * 47.0) * shake
	camera.v_offset = sin(_shake_t * 61.0 + 1.3) * shake - bump * 2.0

	# ── 追尾 ──
	camera.near = 0.3
	var target_dir := fwd
	if speed > 12.0:
		target_dir = ((v / speed) * 0.75 + fwd * 0.25).normalized()
	if _snap:
		_dir = target_dir
		_up = Vector3.UP
	else:
		_dir = _follow_direction(_dir, target_dir, 1.0 - exp(-delta * 3.2))
	# 镜头的「上」：世界向上在垂直于视线平面内的投影；视线接近垂直时沿用上一帧
	var up_proj := Vector3.UP - _dir * Vector3.UP.dot(_dir)
	if up_proj.length() > 0.12:
		var up_target := up_proj.normalized()
		if _snap:
			_up = up_target
		else:
			_up = _follow_direction(_up, up_target, 1.0 - exp(-delta * 5.0))
	var wake: float = aircraft.terrain.water_wake_strength
	var dist := lerpf(12.0, 15.0, smoothstep(30.0, 90.0, speed)) + wake * 16.0
	var height := lerpf(2.3, 2.8, smoothstep(30.0, 90.0, speed))
	var offset := _up * height - _dir * dist
	var orbit := _orbit_rotation()
	var look := _dir * 60.0 + _up * (3.5 - wake * 4.5) - offset
	camera.global_transform = Transform3D(
		Basis(orbit) * Basis.looking_at(look, _up),
		origin + orbit * offset,
	)
	var target_fov := 66.0 + 12.0 * smoothstep(45.0, 92.0, speed)
	camera.fov = target_fov if _snap else lerpf(camera.fov, target_fov, 1.0 - exp(-delta * 2.5))
	_snap = false


func _orbit_rotation() -> Quaternion:
	var yaw_rot := Quaternion(Vector3.UP, -look_yaw)
	var right := _dir.cross(_up)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = yaw_rot * right.normalized()
	return (Quaternion(right, look_pitch) * yaw_rot).normalized()


static func _follow_direction(current: Vector3, target: Vector3, weight: float) -> Vector3:
	# 方向接近时叉积过小，用线性插值保持旋转轴的数值稳定性。
	if current.dot(target) > 0.999:
		return current.lerp(target, weight).normalized()
	return current.slerp(target, weight).normalized()


func _update_cockpit_camera(xf: Transform3D, delta: float, bump: float) -> void:
	var bomber_view := cockpit.wide_flight_deck
	var attitude_response := 8.5 if bomber_view else 15.0
	var max_lag := 0.045 if bomber_view else 0.025
	var target := xf.basis.orthonormalized().get_rotation_quaternion()
	_cockpit_look = target if _snap else _cockpit_look.slerp(target, 1.0 - exp(-delta * attitude_response))
	# 保留飞机的倾斜和俯仰，同时限制相机相对座舱的角度偏移。
	var lag := _cockpit_look.angle_to(target)
	if lag > max_lag:
		_cockpit_look = target.slerp(_cockpit_look, max_lag / lag)
	camera.h_offset = 0.0
	camera.v_offset = 0.0
	camera.near = 0.12
	camera.fov = BOMBER_COCKPIT_FOV if bomber_view else COCKPIT_FOV
	var panel_active: bool = flight_input != null and bool(flight_input.panel_pointer_active)
	var head_target := Vector3.ZERO
	if not panel_active and not aircraft.on_ground:
		var head_y := clampf(-(aircraft.g_load - 1.0) * 0.006, -0.026, 0.018)
		var head_x := clampf(aircraft.cmd_aileron * 0.010 - aircraft.beta * 0.035, -0.016, 0.016)
		var head_z := clampf((aircraft.engine_power - 0.5) * 0.010 - aircraft.airbrake * 0.010 + _recoil * 0.012, -0.012, 0.018)
		head_target = Vector3(head_x, head_y, head_z)
	if not panel_active:
		head_target.y -= bump * 0.5
	if bomber_view:
		head_target *= 0.25
	var head_response := 5.5 if bomber_view else 10.0
	_head_offset = head_target if _snap else _head_offset.lerp(head_target, 1.0 - exp(-delta * head_response))
	var view_angles := Vector2(look_yaw, look_pitch)
	_cockpit_view_angles = view_angles if _snap else _cockpit_view_angles.lerp(view_angles, 1.0 - exp(-delta * 18.0))
	var neutral_pitch := -0.055 if bomber_view else -0.10
	var view := Basis(Vector3.UP, -_cockpit_view_angles.x) * Basis(Vector3.RIGHT, _cockpit_view_angles.y + neutral_pitch)
	camera.global_transform = Transform3D(Basis(_cockpit_look) * view, xf * (cockpit.eye_position() + _head_offset))
	_snap = false


func _update_crash_camera(origin: Vector3, delta: float) -> void:
	camera.h_offset = 0.0
	camera.v_offset = 0.0
	if not _orbiting:
		var offset := camera.global_position - origin
		_orbit = atan2(offset.z, offset.x)
		_orbiting = true
	_orbit += delta * 0.22
	var center := origin
	var terrain := aircraft.terrain
	center.y = maxf(center.y, maxf(terrain.surface_at(center.x, center.z), 0.0) + 1.0)
	var eye := center + Vector3(cos(_orbit) * 18.0, 7.0, sin(_orbit) * 18.0)
	# 抬高机位，使镜头到坠毁点之间避开地面和水面。
	for t: float in [0.2, 0.4, 0.6, 0.8, 1.0]:
		var p := center.lerp(eye, t)
		var surface := maxf(terrain.surface_at(p.x, p.z), 0.0)
		eye.y = maxf(eye.y, center.y + (surface + 0.8 - center.y) / t)
	camera.h_offset = 0.0
	camera.v_offset = 0.0
	camera.near = 0.3
	camera.global_position = eye
	camera.look_at(center, Vector3.UP)
	camera.fov = lerpf(camera.fov, 58.0, 1.0 - exp(-delta * 2.0))
