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
	weather.local_weather._rng.seed = 20261212
	weather.local_weather.randomize_layout()
	weather.set_preset(0, true)
	weather._minutes_until_weather_change = INF

	print("== 沉浸感专项验证 ==")

	# 1. 无线电起飞与不污染弹窗
	var popups_before: int = game.hud._popups.size()
	game._start()
	await _frames(2)
	_ok(game.radio.is_active() and game.radio.sender == "南岸塔台", "进入飞行后触发塔台起飞无线电字幕", game.radio.text)
	_ok(game.hud._popups.size() == popups_before, "无线电播报不污染特技/系统弹窗")
	game._return_to_menu()
	_tap(KEY_B)
	await _frames(2)
	_tap(KEY_ENTER)
	await _frames(2)
	_ok(game.combat.enabled and game.radio.sender == "空情中心", "从主菜单进入对战触发空情无线电警报")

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
	var rear_view: SubViewport = game.cockpit._mirror_view
	_ok(rear_view.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "座舱后视镜连续刷新")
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

	# 7. 地面四通道地质图、云影绑定、水风浪、跑道番号与机场夜景窗灯
	var tmap: Image = terrain._terrain_map_image
	var r_lo := 1.0; var r_hi := 0.0
	var g_lo := 1.0; var g_hi := 0.0
	var b_lo := 1.0; var b_hi := 0.0
	var a_lo := 1.0; var a_hi := 0.0
	if tmap != null:
		for j in range(0, tmap.get_height(), 32):
			for i in range(0, tmap.get_width(), 32):
				var c := tmap.get_pixel(i, j)
				r_lo = minf(r_lo, c.r); r_hi = maxf(r_hi, c.r)
				g_lo = minf(g_lo, c.g); g_hi = maxf(g_hi, c.g)
				b_lo = minf(b_lo, c.b); b_hi = maxf(b_hi, c.b)
				a_lo = minf(a_lo, c.a); a_hi = maxf(a_hi, c.a)
	_ok(tmap != null and tmap.get_width() == 1024 and tmap.get_height() == 1024 and tmap.get_format() == Image.FORMAT_RGBA8,
		"烘焙地质图为 1024x1024 RGBA8")
	_ok(r_hi - r_lo > 0.8 and g_hi - g_lo > 0.25 and b_hi - b_lo > 0.20 and a_hi - a_lo > 0.5,
		"地质图 R/G/B/A 四通道均有有效分布",
		"dR=%.2f dG=%.2f dB=%.2f dA=%.2f" % [r_hi - r_lo, g_hi - g_lo, b_hi - b_lo, a_hi - a_lo])
	var has_cloud_tex: bool = (
		terrain._terrain_mat.get_shader_parameter("cloud_coverage_tex") != null
		and terrain._water_material.get_shader_parameter("cloud_coverage_tex") != null
		and terrain._tree_mat.get_shader_parameter("cloud_coverage_tex") != null
		and terrain._runway_mats[0].get_shader_parameter("cloud_coverage_tex") != null
	)
	_ok(has_cloud_tex, "地形、水面、植被与跑道均绑定动态云影贴图")
	terrain.update_weather_visuals(weather)
	_ok(
		float(terrain._terrain_mat.get_shader_parameter("wetness")) > 0.9
		and float(terrain._terrain_mat.get_shader_parameter("cloud_cover")) > 0.8
		and float(terrain._water_material.get_shader_parameter("rain_intensity")) > 0.9
		and float(terrain._water_material.get_shader_parameter("wind_speed")) > 8.0,
		"天气湿润度、云量、降雨与风速正确同步至地面/水面着色器"
	)
	_ok(
		int(terrain._runway_mats[0].get_shader_parameter("heading_a")) == 9
		and int(terrain._runway_mats[3].get_shader_parameter("heading_a")) == 18,
		"东西向/南北向机场跑道正确配置 09/27 与 18/36 番号"
	)
	terrain.update_world_lighting(cam.camera.global_position, 0.0, 0.016)
	_ok(terrain._airport_window_mat.emission_energy_multiplier > 1.8,
		"夜间塔台与机库门口灯光自发光激活",
		"energy=%.2f" % terrain._airport_window_mat.emission_energy_multiplier)

	var water: ShaderMaterial = terrain._water_material
	var flow: Vector2 = water.get_shader_parameter("flow_offset")
	var swell: Vector2 = water.get_shader_parameter("swell_offset")
	var shore: float = water.get_shader_parameter("shore_wave_phase")
	weather.set_preset(0, true)
	terrain.update_weather_visuals(weather)
	_ok(water.get_shader_parameter("flow_offset") == flow
		and water.get_shader_parameter("swell_offset") == swell
		and water.get_shader_parameter("shore_wave_phase") == shore, "换天气瞬间连续保留水波相位")
	await _tap(KEY_C)
	_ok(rear_view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "离开座舱后停止后视渲染")
	await _frames(2)
	_ok(water.get_shader_parameter("flow_offset") != flow
		and water.get_shader_parameter("swell_offset") != swell
		and water.get_shader_parameter("shore_wave_phase") != shore, "换天气后的水波持续推进")

	print("DONE immersion checks=%d failures=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)
