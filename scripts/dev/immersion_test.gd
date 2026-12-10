extends SceneTree
## 沉浸感专项验证：过载黑红视、翼尖涡流、战损烟火、枪口火光/导引弹尾烟、
## 夜间座舱灯、PAPI 四灯仰角、云崖灯塔旋转光柱、峡谷局部气流、风挡雨痕与无线电字幕。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const FlightCamera := preload("res://scripts/camera/flight_camera.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Weather := preload("res://scripts/game/weather.gd")

var game: Node
var checks := 0
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _ok(cond: bool, label: String, detail: String = "") -> void:
	checks += 1
	if not cond:
		fails += 1
	print(("  ok   " if cond else "  FAIL "), label, "  ", detail)


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _tap(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	ev = InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = false
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


func _air(pos: Vector3, fwd: Vector3, speed: float, throttle: float) -> void:
	var ac: Aircraft = game.aircraft
	ac.reset_to(Transform3D(Basis.looking_at(fwd, Vector3.UP), pos), speed)
	ac.on_ground = false
	ac.air_time = 5.0
	ac.parking_brake = false
	ac.throttle = throttle
	game.flight_input.reset_state()
	game.camera_rig.snap()


func _run() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	while game.state == game.State.LOADING:
		await process_frame
	var ac: Aircraft = game.aircraft
	var cam: FlightCamera = game.camera_rig
	var weather: Weather = game.weather
	var model: Node = game.model
	var terrain: Node3D = game.terrain
	var fi: Node = game.flight_input
	fi.mouse_override = true
	fi.keys_override = true
	weather.set_preset(0, true)
	weather._minutes_until_weather_change = INF

	print("== 沉浸感专项验证 ==")

	# 1. 无线电起飞与不污染弹窗
	var popups_before: int = game.hud._popups.size()
	game._start()
	await _frames(2)
	_ok(game.radio.is_active() and game.radio.sender == "南岸塔台", "进入飞行后触发塔台起飞无线电字幕", game.radio.text)
	_ok(game.hud._popups.size() == popups_before, "无线电播报不污染特技/系统弹窗")

	# 2. 高 G 过载黑视、翼尖涡流、以及重开清零
	_air(Vector3(0.0, 2200.0, 0.0), Vector3.FORWARD, 86.0, 1.0)
	fi.set_assist(false)
	fi.key_pitch = 1.0
	await _wait(1.25)
	_ok(ac.g_load > 4.2, "高速度拉杆产生高 G 过载", "g_load=%.2f" % ac.g_load)
	_ok(cam.g_effect > 0.10, "高正过载触发黑视状态 g_effect", "g_effect=%.2f" % cam.g_effect)
	_ok(model._vortex_left.emitting and model._vortex_right.emitting, "高 G 拉起时开启双翼尖涡流")
	fi.key_pitch = 0.0
	fi.set_assist(true)

	# 3. 战损黑烟、起火、机炮枪口火光、导引弹尾烟
	ac.apply_damage(0.35, 0.35, 0.1, "test")
	await _frames(2)
	_ok(model._damage_smoke.emitting and not model._damage_fire.emitting, "中度受损时开启战损黑烟但尚未起火", "integrity=%.2f" % ac.integrity)
	ac.apply_damage(0.35, 0.35, 0.1, "test")
	await _frames(2)
	_ok(model._damage_smoke.emitting and model._damage_fire.emitting, "重度受损时叠加战损火光", "integrity=%.2f" % ac.integrity)

	_tap(KEY_B)
	await _frames(2)
	_ok(game.combat.enabled and game.radio.sender == "空情中心", "开启对战触发空情无线电警报")
	var enemy: Aircraft = game.combat.enemy
	_air(Vector3(-3200.0, 1500.0, -2600.0), Vector3.RIGHT, 70.0, 0.8)
	enemy.reset_to(Transform3D(Basis.looking_at(Vector3.RIGHT), Vector3(-2700.0, 1500.0, -2600.0)), 60.0)
	enemy.on_ground = false
	enemy.air_time = 5.0
	await _wait(1.05)
	_ok(game.combat.lock_progress >= game.combat.LOCK_TIME, "锁定目标以验证导引弹尾烟", "lock=%.2f" % game.combat.lock_progress)
	_tap(KEY_X)
	await _frames(2)
	_ok(game.combat._pulse.visible and game.combat._pulse_trail.emitting, "导引弹发射后激活尾烟粒子")
	model.flash_guns()
	_ok(model._muzzle_flashes[0].visible and model._muzzle_flashes[1].visible, "机炮开火激活双翼炮口火光")

	# 重置后全部清零
	game._restart()
	await _frames(2)
	_ok(cam.g_effect == 0.0 and not model._damage_smoke.emitting and not model._damage_fire.emitting, "重开后黑视与战损烟火全部清零")

	# 4. 峡谷气流 vs 跑道/高空晴朗零风
	weather.set_preset(0, true)
	var runway_wind: Vector3 = weather.wind_at(game._runway_start().origin, 2.0)
	var high_wind: Vector3 = weather.wind_at(Vector3(0.0, 2500.0, 0.0), 2000.0)
	var canyon_pos := Vector3(TerrainData.canyon_x(2400.0) + 120.0, 180.0, 2400.0)
	var canyon_wind: Vector3 = weather.wind_at(canyon_pos, 160.0)
	_ok(runway_wind.is_zero_approx() and high_wind.is_zero_approx(), "晴朗时跑道与高空基准风速仍为零")
	_ok(canyon_wind.length() > 0.3, "晴朗时峡谷内部低空存在局部上升/山脊气流", "wind=%s" % canyon_wind)

	# 5. 夜航灯塔、座舱背光与雨天风挡 Shader、PAPI 四灯
	weather.adjust_time(23.0 * 60.0 - weather.time_minutes)
	weather.set_preset(2, true)
	await _tap(KEY_C)
	await _frames(3)
	_ok(weather.daylight == 0.0, "夜间 23:00 daylight 归零")
	_ok(game.cockpit._cabin_light.light_energy > 0.35, "夜间座舱微光灯点亮", "energy=%.2f" % game.cockpit._cabin_light.light_energy)
	var shader_rain: float = game.cockpit._windscreen_mat.get_shader_parameter("rain_strength")
	_ok(shader_rain > 0.9, "雨天座舱风挡雨痕 Shader 参数激活", "rain=%.2f" % shader_rain)
	_ok(terrain._lighthouse_rotor.visible, "夜间云崖灯塔旋转光柱可见")

	# PAPI 四灯检验：南岸东侧端 PAPI（approach_from = +X，飞机在东侧外 1000m 进近）
	var papi: Dictionary = terrain._papi_units[1]
	var papi_pos: Vector3 = (papi.node as Node3D).global_position
	var papi_mats: Array[StandardMaterial3D] = papi.mats
	terrain.update_world_lighting(papi_pos + Vector3(1000.0, 25.0, 0.0), 0.0, 0.016) # ~1.43° 太低 -> 全红
	var low_whites := papi_mats.filter(func(m: StandardMaterial3D) -> bool: return m.albedo_color.g > 0.8).size()
	terrain.update_world_lighting(papi_pos + Vector3(1000.0, 52.4, 0.0), 0.0, 0.016) # ~3.00° 理想 -> 2白2红
	var ideal_whites := papi_mats.filter(func(m: StandardMaterial3D) -> bool: return m.albedo_color.g > 0.8).size()
	terrain.update_world_lighting(papi_pos + Vector3(1000.0, 85.0, 0.0), 0.0, 0.016) # ~4.86° 太高 -> 全白
	var high_whites := papi_mats.filter(func(m: StandardMaterial3D) -> bool: return m.albedo_color.g > 0.8).size()
	_ok(low_whites == 0 and ideal_whites == 2 and high_whites == 4, "PAPI 四灯随低/标准/高进近角显示 0/2/4 白灯", "%d / %d / %d" % [low_whites, ideal_whites, high_whites])

	# 6. 云层穿入浸入度
	var cloud_c: Vector3 = weather._cloud_centers[0]
	cam.camera.global_position = cloud_c
	for i in 25:
		weather.update_camera_effects(cam.camera, 0.05)
	_ok(weather.cloud_immersion > 0.5, "相机进入云团时平滑提升穿云雾化强度", "immersion=%.2f" % weather.cloud_immersion)

	print("DONE immersion checks=%d failures=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)
