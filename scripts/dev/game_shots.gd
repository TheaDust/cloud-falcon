extends Node
## 开发用：把游戏摆到几个预设场面并截图（含 HUD），验收画面。
## 运行：Godot --path . --resolution 1600x900 --fixed-fps 60 -- --shots
## 环境变量 SHOT_DIR 指定输出目录，SHOT_ONLY 可用逗号选择场景。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const FlightCamera := preload("res://scripts/camera/flight_camera.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

var _game: Node
var _ac: Aircraft
var _fi: Node
var _cam: FlightCamera
var _dir := ""


func _ready() -> void:
	_game = get_parent()
	while _game.state == _game.State.LOADING:
		await get_tree().process_frame
	_ac = _game.aircraft
	_fi = _game.flight_input
	_cam = _game.camera_rig
	_fi.mouse_override = true
	_fi.keys_override = true
	_dir = OS.get_environment("SHOT_DIR")
	_run.call_deferred()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _air(pos: Vector3, fwd: Vector3, speed: float, throttle: float, aim: Vector2 = Vector2.ZERO) -> void:
	_ac.reset_to(Transform3D(Basis.looking_at(fwd, Vector3.UP), pos), speed)
	_ac.on_ground = false
	_ac.air_time = 5.0
	_ac.parking_brake = false
	_ac.throttle = throttle
	_fi.reset_state()
	_fi.key_roll = 0.0
	_fi.key_pitch = 0.0
	_fi.key_rudder = 0.0
	_fi.mouse_stick = aim
	_cam.snap()


func _fly_canyon(z: float, altitude: float, aim: Vector2 = Vector2.ZERO, speed: float = 72.0) -> void:
	var x := TerrainData.canyon_x(z)
	var fwd := Vector3(TerrainData.canyon_x(z - 500.0) - x, 0.0, -500.0).normalized()
	_air(Vector3(x, altitude, z), fwd, speed, 0.8, aim)


func _shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/game_%s.png" % [_dir, shot_name])
	print("shot ", shot_name)


func _run() -> void:
	var only := OS.get_environment("SHOT_ONLY").split(",", false)
	var want := func(n: String) -> bool: return only.is_empty() or n in only
	_game.weather.set_preset(0, true)

	# 1. 跑道上的操作说明
	await _wait(1.0)
	if want.call("briefing"):
		await _shot("briefing")

	# 2. 起飞滑跑
	_game._start()
	_fi.key_throttle = 1.0
	await _wait(5.0)
	if want.call("takeoff"):
		await _shot("takeoff")

	if want.call("approach"):
		_game._restart()
		_cam.toggle_mode()
		_game._set_cockpit_view(true)
		var runway: Transform3D = _game._runway_start()
		_air(runway.origin + Vector3(-350.0, 17.0, 0.0), Vector3(1.0, -0.032, 0.0).normalized(), 39.0, 0.25)
		_ac.flap_target = 0.5
		_ac.flaps = 0.5
		await _wait(0.25)
		await _shot("approach")
		_cam.toggle_mode()
		_game._set_cockpit_view(false)

	# 3. 峡谷中段
	_game._restart()
	_fly_canyon(1400.0, 145.0, Vector2(0.2, 0.0))
	await _wait(2.0)
	if want.call("canyon"):
		await _shot("canyon")

	# 4. 峡谷低空
	_game._restart()
	_fly_canyon(3200.0, 65.0, Vector2.ZERO, 78.0)
	await _wait(2.0)
	if want.call("canyon_low"):
		await _shot("canyon_low")

	# 5. 峡谷急转
	_game._restart()
	_fly_canyon(-450.0, 160.0, Vector2(0.65, 0.05))
	await _wait(1.0)
	if want.call("canyon_turn"):
		await _shot("canyon_turn")

	# 6. 海岸飞行
	_game._restart()
	_air(Vector3(-7400.0, 130.0, 4300.0), Vector3(0.4, 0.0, 1.0).normalized(), 72.0, 0.8)
	await _wait(2.0)
	if want.call("coast"):
		await _shot("coast")

	# 7. 座舱视角
	_game._restart()
	_fly_canyon(600.0, 150.0, Vector2(0.1, 0.0))
	_game.weather.set_preset(1, true)
	_cam.toggle_mode()
	_game._set_cockpit_view(true)
	await _wait(2.0)
	var eye_local := _ac.get_global_transform_interpolated().affine_inverse() * _cam.camera.global_position
	print("cockpit: fov=%.1f eye_local=%s canopy_visible=%s pitch=%.1f speed=%.1f" % [
		_cam.camera.fov, eye_local, _game.model._canopy.visible, rad_to_deg(_ac.pitch_angle), _ac.linear_velocity.length()])
	if want.call("cockpit"):
		await _shot("cockpit")
	# 保留单独检查座舱遮挡物的截图入口。
	if want.call("cockpit_bare"):
		_game.model.hide()
		await _shot("cockpit_bare")
		_game.model.show()
	if want.call("cockpit_canopy"):
		_game.model._canopy.show()
		await _shot("cockpit_canopy")
		_game.model._canopy.hide()
	var nose: MeshInstance3D = _game.model.get_node("CockpitNose")
	if want.call("cockpit_body"):
		var magenta := StandardMaterial3D.new()
		magenta.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		magenta.albedo_color = Color(1.0, 0.0, 1.0)
		nose.material_override = magenta
		await _shot("cockpit_body")
		nose.material_override = null
	if want.call("cockpit_nobody"):
		nose.hide()
		await _shot("cockpit_nobody")
		nose.show()
	_cam.toggle_mode()
	_game._set_cockpit_view(false)
	_game.weather.set_preset(0, true)

	# 飞机外观近景
	if want.call("aircraft"):
		_cam.set_process(false)
		var xf := _ac.get_global_transform_interpolated()
		_cam.camera.global_position = xf * Vector3(-7.0, 2.4, -8.5)
		_cam.camera.look_at(xf * Vector3(0, 0.1, 0), xf.basis.y)
		_cam.camera.fov = 55.0
		await _shot("aircraft")
		_cam.set_process(true)
		_cam.snap()

	if want.call("water_approach"):
		_game._restart()
		_fly_canyon(3200.0, 22.0, Vector2.ZERO, 65.0)
		await _wait(0.62)
		await _shot("water_approach")

	if want.call("water_wake") or want.call("water_chase"):
		_game._restart()
		_fly_canyon(3200.0, 3.4, Vector2.ZERO, 65.0)
		_game._toggle_gear()
		_ac.flap_target = 1.0
		await _wait(0.62)
		if want.call("water_chase"):
			await _shot("water_chase")
	if want.call("water_wake"):
		_cam.set_process(false)
		var xf := _ac.get_global_transform_interpolated()
		_cam.camera.global_position = xf.origin + Vector3(0, 18, 0) + xf.basis * Vector3(29, 0, 57)
		_cam.camera.look_at(xf.origin + xf.basis.z * 22.0, Vector3.UP)
		_cam.camera.fov = 57.0
		_game.hud.hide()
		await _shot("water_wake")
		_game.hud.show()
		_cam.set_process(true)
		_cam.snap()

	# 8. 刀锋飞行（拉烟）
	_game._restart()
	_fly_canyon(2200.0, 230.0)
	_fi.key_roll = 1.0
	await _wait(0.85)
	_fi.key_roll = 0.0
	_fi.key_rudder = -1.0
	await _wait(2.2)
	if want.call("knife"):
		await _shot("knife")

	# 9. 坠毁
	_game._restart()
	var z := 3200.0
	var x := TerrainData.canyon_x(z)
	var flat := Vector3(TerrainData.canyon_x(z - 500.0) - x, 0.0, -500.0).normalized()
	var start := Vector3(x, maxf(_game.terrain.surface_at(x, z), 0.0) + 36.0, z)
	_air(start, flat, 75.0, 0.8)
	await _wait(0.2)
	_fi.set_assist(false)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, flat * 70.0 + Vector3(0.0, -32.0, 0.0))
	await _wait(1.9)
	_fi.set_assist(true)
	print("crash: crashed=%s state=%s reason=%s agl=%.1f" % [_ac.is_crashed, _game.state, _game.crash_reason, _ac.agl])
	if want.call("crash"):
		await _shot("crash")

	get_tree().quit()
