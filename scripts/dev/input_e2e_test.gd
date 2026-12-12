extends Node
## 开发用：向游戏注入输入事件，端到端检查自由飞行、操作、起降和坠毁重开。
## 运行：Godot --headless --path . --fixed-fps 60 -- --input-test

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Cockpit := preload("res://scripts/aircraft/cockpit.gd")
const FlightCamera := preload("res://scripts/camera/flight_camera.gd")
const FlightInput := preload("res://scripts/aircraft/flight_input.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Weather := preload("res://scripts/game/weather.gd")

var _game: Node
var _ac: Aircraft
var _fi: Node
var _cam: FlightCamera
var _checks := 0
var _fails := 0
var _trace := false


func _ready() -> void:
	_game = get_parent()
	while _game.state == _game.State.LOADING:
		await get_tree().process_frame
	_ac = _game.aircraft
	_fi = _game.flight_input
	_cam = _game.camera_rig
	# 固定局部天气布局，使无风起降和干湿跑道对照可重复。
	_game.weather.local_weather._rng.seed = 20261212
	_game.weather.local_weather.randomize_layout()
	_run.call_deferred()


func _input(event: InputEvent) -> void:
	if _trace:
		print("   [input] ", event.get_class(), " key=", event.get("keycode"), " pressed=", event.get("pressed"))


func _unhandled_input(event: InputEvent) -> void:
	if _trace:
		print("   [unhandled] ", event.get_class(), " key=", event.get("keycode"), " pressed=", event.get("pressed"))


func _ok(cond: bool, label: String, detail: String = "") -> void:
	_checks += 1
	if cond:
		print("  ok   ", label, "  ", detail)
	else:
		_fails += 1
		print("  FAIL ", label, "  ", detail)


func _key(code: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _hold(code: Key, sec: float) -> void:
	_key(code, true)
	await _wait(sec)
	_key(code, false)
	await _frames(2)


func _tap(code: Key) -> void:
	_key(code, true)
	await _frames(2)
	_key(code, false)
	await _frames(2)


## pos 为视口坐标；换算成窗口像素坐标再注入（无头窗口很小，视口被拉伸）
func _mouse(pos: Vector2) -> void:
	var win_pos := get_viewport().get_final_transform() * pos
	var ev := InputEventMouseMotion.new()
	ev.position = win_pos
	ev.global_position = win_pos
	Input.parse_input_event(ev)
	Input.flush_buffered_events()
	await _frames(2)


func _mouse_button(button: MouseButton, pressed: bool, pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = get_viewport().get_final_transform() * pos
	ev.global_position = ev.position
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


func _click_button(button: Button) -> void:
	var center := button.get_global_rect().get_center()
	await _mouse(center)
	_mouse_button(MOUSE_BUTTON_LEFT, true, center)
	_mouse_button(MOUSE_BUTTON_LEFT, false, center)
	await _frames(2)


func _click_cockpit_switch(index: int) -> void:
	var cockpit: Cockpit = _game.cockpit
	var pixel := cockpit.instruments.button_rect(index).get_center()
	var uv := pixel / Vector2(Cockpit.Instruments.PANEL_SIZE) - Vector2(0.5, 0.5)
	var p := Vector3(uv.x * Cockpit.FACE_SIZE.x, -uv.y * Cockpit.FACE_SIZE.y, 0.0)
	var screen := _cam.camera.unproject_position(cockpit._panel_transform() * p)
	_mouse_button(MOUSE_BUTTON_LEFT, true, screen)
	_mouse_button(MOUSE_BUTTON_LEFT, false, screen)


## 从视口中心偏移鼠标。X 为右压，Y 为拉杆。
func _stick(roll: float, pitch: float) -> void:
	var vp := get_viewport().get_visible_rect()
	_mouse(vp.get_center() + vp.size * FlightInput.MOUSE_STICK_TRAVEL * Vector2(roll, pitch))


func _air(pos: Vector3, fwd: Vector3, speed: float, throttle: float) -> void:
	_ac.reset_to(Transform3D(Basis.looking_at(fwd, Vector3.UP), pos), speed)
	_ac.on_ground = false
	_ac.air_time = 5.0
	_ac.parking_brake = false
	_ac.throttle = throttle
	_fi.reset_state()
	_cam.snap()


func _run() -> void:
	print("== 输入端到端测试 ==")
	print("   视口=", get_viewport().get_visible_rect().size, " 窗口=", get_window().size, " 拉伸=", get_viewport().get_final_transform().get_scale())
	print("   input_enabled=", _fi.input_enabled, " mouse_override=", _fi.mouse_override, " keys_override=", _fi.keys_override, " processing=", _fi.is_processing())
	_ok(_game.state == _game.State.READY, "加载完成后停在跑道待命", "state=%s" % _game.state)
	_ok(not _game.has_node("Course"), "自由飞行场景没有赛道节点")
	var menu: Control = _game.hud.mode_menu
	var setup: Control = _game.hud.battle_setup
	await _click_button(menu.get_node("FreeFlight"))
	_ok(setup.visible and not setup.get_node("EnemySpawn").visible, "自由模式打开起飞机场选择")
	await _click_button(setup.get_node("Airport3"))
	await _click_button(setup.get_node("StartBattle"))
	_ok(_game.state == _game.State.FLYING and not menu.visible and not _game.combat.enemy.visible
		and _game._player_airport == 3, "从选中的云崖机场开始自由飞行")
	await _tap(KEY_B)
	_ok(not _game.combat.enabled, "自由飞行中按 B 不切换模式")
	await _tap(KEY_ESCAPE)
	await _click_button(_game.hud.return_button)
	_ok(_game.state == _game.State.READY and menu.visible and not _game.paused, "从暂停界面点击返回主菜单")
	await _tap(KEY_B)
	_ok(setup.visible and not _game.combat.enabled, "B 打开对战设置")
	await _tap(KEY_ESCAPE)
	_ok(menu.visible and not setup.visible, "Esc 返回模式菜单")
	await _click_button(menu.get_node("Battle"))
	var player_spawn: Button = setup.get_node("PlayerSpawn")
	var enemy_spawn: Button = setup.get_node("EnemySpawn")
	var all_airports_mapped := true
	for index in TerrainData.AIRPORTS.size():
		all_airports_mapped = all_airports_mapped and setup.has_node("Airport%d" % index)
	_ok(setup.visible and all_airports_mapped, "对战地图标出全部机场")
	await _click_button(player_spawn)
	await _click_button(setup.get_node("Airport3"))
	await _click_button(enemy_spawn)
	await _click_button(setup.get_node("Airport6"))
	_ok(player_spawn.text.contains("云崖") and enemy_spawn.text.contains("西隘"), "点击地图机场独立设置双方出生点")
	await _click_button(setup.get_node("StartBattle"))
	var enemy: Aircraft = _game.combat.enemy
	var player_start := Vector2(TerrainData.CLIFF_RUNWAY.x, TerrainData.CLIFF_RUNWAY.y - 560.0)
	var enemy_start := Vector2(TerrainData.WEST_RUNWAY.x, TerrainData.WEST_RUNWAY.y - 560.0)
	_ok(_game.state == _game.State.FLYING and _game.combat.enabled and enemy.visible and _game.radio.text.contains("西隘"),
		"开始对战后报告选中的敌方机场")
	_ok(Vector2(_ac.position.x, _ac.position.z).distance_to(player_start) < 1.0 and Vector2(enemy.position.x, enemy.position.z).distance_to(enemy_start) < 1.0
		and (-_ac.basis.z).dot(Vector3.BACK) > 0.99 and (-enemy.basis.z).dot(Vector3.BACK) > 0.99, "双方从各自选定的纵向跑道起步")
	_air(Vector3(0.0, 2000.0, 0.0), Vector3.FORWARD, 70.0, 0.7)
	enemy.reset_to(Transform3D(Basis.looking_at(Vector3.FORWARD), Vector3(1000.0, 2000.0, 0.0)), 70.0)
	await _tap(KEY_R)
	_ok(_game.combat.enabled and enemy.visible and Vector2(_ac.position.x, _ac.position.z).distance_to(player_start) < 1.0
		and Vector2(enemy.position.x, enemy.position.z).distance_to(enemy_start) < 1.0, "重开保留双方出生点")
	await _tap(KEY_ESCAPE)
	await _tap(KEY_Q)
	_ok(_game.state == _game.State.READY and menu.visible and not _game.combat.enabled and not _game.combat.enemy.visible,
		"对战返回主菜单后停用对战")
	await _tap(KEY_B)
	await _click_button(player_spawn)
	await _click_button(setup.get_node("Airport0"))
	await _click_button(enemy_spawn)
	await _click_button(setup.get_node("Airport0"))
	await _click_button(setup.get_node("StartBattle"))
	_ok(_game.combat.enabled and enemy.visible and absf(enemy.position.x - _ac.position.x - 140.0) < 1.0
		and absf(enemy.position.z - _ac.position.z) < 1.0, "选择同一机场时双方沿跑道错开")
	await _tap(KEY_ESCAPE)
	await _tap(KEY_Q)
	# 无风科目使用固定晴朗条件，最后再单独检查自动变化。
	_game.weather.set_preset(2, true)
	await _wait(1.0)
	var parked_at := _ac.global_position
	var parked_heading := _ac.heading
	await _wait(15.0)
	var drift := _ac.global_position - parked_at
	var yaw_drift := absf(wrapf(_ac.heading - parked_heading, -180.0, 180.0))
	_ok(_ac.on_ground and _ac.parking_brake and _ac.wind_velocity.length() > 3.0 and Vector2(drift.x, drift.z).length() < 0.01 and yaw_drift < 0.1,
		"侧风下驻车维持位置和机头朝向", "水平偏移=%.3f m 航向变化=%.2f°" % [Vector2(drift.x, drift.z).length(), yaw_drift])
	_game.weather.set_preset(0, true)
	_game.weather._minutes_until_weather_change = INF

	_stick(0.0, 0.0)
	await _wait(0.3)
	var mp: Vector2 = _fi.pointer_position
	var center := get_viewport().get_visible_rect().size * 0.5
	_ok(mp.distance_to(center) < 2.0, "鼠标位置注入生效", "视口内位置=%s 中心=%s" % [mp, center])

	# ── 开始 ──
	_trace = true
	await _tap(KEY_W)
	_ok(setup.visible and _game.state == _game.State.READY, "W 从待命打开自由模式机场选择")
	await _tap(KEY_ENTER)
	_trace = false
	_ok(_game.state == _game.State.FLYING, "Enter 确认起飞机场并开始飞行", "state=%s" % _game.state)
	if _game.state != _game.State.FLYING:
		print("DONE checks=%d failures=%d（按键事件没有送达，终止）" % [_checks, _fails])
		get_tree().quit(1)
		return

	# ── 油门 ──
	await _tap(KEY_L)
	_ok(_ac.gear_target_down and _ac.gear_extension == 1.0, "地面承重时锁定起落架")
	var t0 := _ac.throttle
	var taxi_start := _ac.global_position
	await _hold(KEY_W, 1.0)
	_ok(_ac.throttle > t0 + 0.3, "W 加油门", "%.2f -> %.2f" % [t0, _ac.throttle])
	_ok(not _ac.parking_brake and _ac.global_position.distance_to(taxi_start) > 0.2, "加油门解除驻车并开始滑行")
	var t1 := _ac.throttle
	await _hold(KEY_S, 0.5)
	_ok(_ac.throttle < t1 - 0.1, "S 减油门", "%.2f -> %.2f" % [t1, _ac.throttle])

	# ── 飞到空中 ──
	_air(Vector3(0.0, 2000.0, 0.0), Vector3(0.0, 0.0, -1.0), 70.0, 0.7)
	_stick(0.0, 0.0)
	await _wait(1.5)
	_ok(absf(rad_to_deg(_ac.bank_angle)) < 6.0 and absf(_fi._body_rates().y) < 0.1, "鼠标居中时没有主动滚转或俯仰")

	# ── 鼠标细调、持续转弯和回中 ──
	_stick(0.06, -0.06)
	await _wait(0.4)
	_ok(_fi.assist_stick.is_zero_approx(), "中心小幅抖动留在死区")
	var heading := _ac.heading
	_stick(0.65, 0.0)
	await _wait(1.8)
	var bank := rad_to_deg(_ac.bank_angle)
	var turn_start := _ac.heading
	await _wait(2.0)
	_ok(bank > 12.0 and bank < 30.0 and absf(rad_to_deg(_ac.bank_angle) - bank) < 4.0
		and angle_difference(deg_to_rad(heading), deg_to_rad(turn_start)) > 0.03
		and angle_difference(deg_to_rad(turn_start), deg_to_rad(_ac.heading)) > 0.06,
		"固定右杆持续转弯，坡度趋于稳定", "bank=%.1f → %.1f heading=%.1f → %.1f" % [bank, rad_to_deg(_ac.bank_angle), turn_start, _ac.heading])
	await _tap(KEY_Z)
	await _wait(1.7)
	_ok(_fi.mouse_stick.is_zero_approx() and absf(rad_to_deg(_ac.bank_angle)) < 5.0, "Z 回中并恢复水平", "bank=%.1f" % rad_to_deg(_ac.bank_angle))
	_stick(-0.65, 0.0)
	await _wait(1.5)
	_ok(_ac.bank_angle < deg_to_rad(-12.0), "向左移杆可建立左坡度")

	# ── 鼠标纵向 ──
	_air(Vector3(0.0, 2000.0, 0.0), Vector3.FORWARD, 70.0, 0.7)
	_stick(0.0, 0.65)
	await _wait(3.0)
	_ok(_ac.vertical_speed > 3.0 and rad_to_deg(_ac.pitch_angle) < 16.0, "固定拉杆建立稳定爬升", "pitch=%.1f vy=%.1f" % [rad_to_deg(_ac.pitch_angle), _ac.vertical_speed])
	_stick(0.0, -0.65)
	await _wait(3.0)
	_ok(_ac.vertical_speed < -3.0 and rad_to_deg(_ac.pitch_angle) > -16.0, "固定推杆建立稳定下降", "pitch=%.1f vy=%.1f" % [rad_to_deg(_ac.pitch_angle), _ac.vertical_speed])

	# ── 方向键连续操纵与鼠标接回 ──
	_air(Vector3(0.0, 2000.0, 0.0), Vector3.FORWARD, 70.0, 0.7)
	_stick(-0.65, 0.0)
	await _wait(0.3)
	_key(KEY_RIGHT, true)
	await _frames(4)
	_ok(_fi.keyboard_steering and _fi.assist_stick.x < 0.2, "方向键短按只给部分输入")
	await _wait(2.5)
	bank = rad_to_deg(_ac.bank_angle)
	turn_start = _ac.heading
	await _wait(2.5)
	_ok(bank > 25.0 and _ac.bank_angle < deg_to_rad(54.0) and absf(rad_to_deg(_ac.bank_angle) - bank) < 6.0
		and angle_difference(deg_to_rad(turn_start), deg_to_rad(_ac.heading)) > 0.10,
		"持续按住方向键可以连续转弯", "bank=%.1f → %.1f heading=%.1f → %.1f" % [bank, rad_to_deg(_ac.bank_angle), turn_start, _ac.heading])
	_key(KEY_RIGHT, false)
	await _wait(2.0)
	_ok(_fi.keyboard_steering and absf(rad_to_deg(_ac.bank_angle)) < 5.0, "松开方向键回平，停留在一侧的鼠标杆位不会重新生效", "bank=%.1f" % rad_to_deg(_ac.bank_angle))
	_stick(0.55, 0.0)
	await _wait(1.4)
	_ok(not _fi.keyboard_steering and _ac.bank_angle > deg_to_rad(8.0), "主动移动鼠标可恢复鼠标操纵")
	_stick(0.0, 0.0)
	_air(Vector3(0.0, 2000.0, 0.0), Vector3.FORWARD, 70.0, 0.7)

	# ── 视角 / 辅助 / 襟翼 ──
	await _tap(KEY_C)
	_ok(_cam.mode == FlightCamera.Mode.COCKPIT and not _game.model._canopy.visible, "C 切座舱视角并隐藏座舱盖", "mode=%d canopy_visible=%s" % [_cam.mode, _game.model._canopy.visible])
	_ok(_cam.camera.fov >= 76.0 and is_equal_approx(_cam.camera.near, 0.12), "座舱镜头切换时立即更新视野")
	_ok(_game.cockpit.visible, "第一人称仪表盘可见")
	_ok(_cam.camera.h_offset == 0.0 and _cam.camera.v_offset == 0.0 and _cam.camera.fov == FlightCamera.COCKPIT_FOV, "座舱取消高频位移并固定视野")
	_mouse_button(MOUSE_BUTTON_MIDDLE, true, _fi.pointer_position)
	var stick_before: Vector2 = _fi.mouse_stick
	await _mouse(get_viewport().get_visible_rect().get_center() + Vector2(200.0, 100.0))
	_ok(_fi.view_pointer_active and _fi.mouse_stick.is_equal_approx(stick_before), "中键观察时鼠标移动不改变杆位")
	_mouse_button(MOUSE_BUTTON_MIDDLE, false, _fi.pointer_position)
	_ok(not _fi.view_pointer_active, "松开中键返回鼠标操纵")
	_click_cockpit_switch(0)
	_ok(is_zero_approx(_ac.flap_target), "普通飞行鼠标点击不会误触襟翼")
	var pointer: Vector2 = _fi.pointer_position
	_mouse_button(MOUSE_BUTTON_RIGHT, true, pointer)
	stick_before = _fi.mouse_stick
	await _mouse(get_viewport().get_visible_rect().size * Vector2(0.63, 0.82))
	_ok(_fi.panel_pointer_active and _fi.mouse_stick.is_equal_approx(stick_before), "操作面板时鼠标移动不改变杆位")
	_click_cockpit_switch(0)
	_ok(is_equal_approx(_ac.flap_target, 0.5), "座舱襟翼开关驱动真实襟翼")
	await _wait(0.28)
	_ok(_game.model._flap_meshes[0].rotation.x > 0.06 and _game.model._flap_meshes[1].rotation.x > 0.06, "两侧襟翼模型随实际襟翼放下")
	_click_cockpit_switch(0)
	_click_cockpit_switch(0)
	_click_cockpit_switch(1)
	_ok(not _fi.assist_enabled, "座舱辅助开关切换操纵模式")
	_click_cockpit_switch(1)
	_click_cockpit_switch(2)
	_ok(not _game.model.nav_lights_on and not _game.model._nav_lights.visible, "座舱航灯开关控制机身航灯")
	_click_cockpit_switch(2)
	var weather_before: int = _game.weather.preset
	_click_cockpit_switch(3)
	_ok(_game.weather.preset != weather_before, "座舱天气按钮调用天气系统")
	_game.weather.set_preset(weather_before, true)
	_game.weather._minutes_until_weather_change = INF
	_click_cockpit_switch(4)
	_ok(not _ac.gear_target_down, "座舱起落架开关可收起起落架")
	await _wait(0.4)
	var gear: Node3D = _game.model.get_node("Gear2")
	_ok(_ac.gear_extension > 0.0 and _ac.gear_extension < 1.0 and gear.rotation.x > 0.08 and gear.visible, "起落架按过程折叠")
	await _wait(1.0)
	_ok(_ac.gear_extension == 0.0 and not gear.visible and _ac.gear_compression == PackedFloat32Array([0.0, 0.0, 0.0]), "收起后机轮隐藏且不提供支撑")
	_mouse_button(MOUSE_BUTTON_RIGHT, false, pointer)
	_ok(not _fi.panel_pointer_active, "松开右键返回鼠标飞行操纵")
	await _tap(KEY_C)
	_ok(_cam.mode == FlightCamera.Mode.CHASE and _game.model._canopy.visible and not _game.cockpit.visible, "C 切回追尾视角", "mode=%d canopy_visible=%s" % [_cam.mode, _game.model._canopy.visible])
	await _tap(KEY_L)
	await _wait(1.4)
	_ok(_ac.gear_target_down and _ac.gear_extension == 1.0 and gear.visible, "L 在追尾视角放下并锁好起落架")
	await _tap(KEY_T)
	_ok(not _fi.assist_enabled, "T 关闭辅助", "assist=%s" % _fi.assist_enabled)
	_stick(0.4, 0.5)
	await _wait(0.35)
	_ok(_ac.cmd_elevator > 0.25 and _ac.cmd_elevator < 0.4 and _ac.cmd_aileron > 0.15 and _ac.cmd_aileron < 0.3, "关闭辅助后鼠标直接给出部分舵量", "elevator=%.2f aileron=%.2f" % [_ac.cmd_elevator, _ac.cmd_aileron])
	_stick(0.0, 0.0)
	await _wait(0.2)
	_key(KEY_DOWN, true)
	await _frames(3)
	_key(KEY_DOWN, false)
	_ok(_ac.cmd_elevator > 0.05 and _ac.cmd_elevator < 0.55, "短按拉杆得到部分舵量", "elevator=%.2f" % _ac.cmd_elevator)
	await _tap(KEY_PAGEUP)
	await _wait(0.2)
	_ok(_fi.pitch_trim > 0.0 and is_equal_approx(_ac.cmd_elevator, _fi.pitch_trim), "松杆回到 PgUp 设置的抬头配平位")
	await _tap(KEY_PAGEDOWN)
	_ok(is_zero_approx(_fi.pitch_trim) and is_zero_approx(_ac.cmd_elevator), "PgDn 取消一格抬头配平")
	await _tap(KEY_T)
	_ok(_fi.assist_enabled, "T 恢复辅助", "assist=%s" % _fi.assist_enabled)
	_tap(KEY_F)
	_ok(is_equal_approx(_ac.flap_target, 0.5), "F 襟翼一档", "flap_target=%.1f" % _ac.flap_target)
	_tap(KEY_F)
	_ok(is_equal_approx(_ac.flap_target, 1.0), "F 襟翼二档", "flap_target=%.1f" % _ac.flap_target)
	_tap(KEY_F)
	_ok(is_equal_approx(_ac.flap_target, 0.0), "F 襟翼收起", "flap_target=%.1f" % _ac.flap_target)

	# ── 刹车 / 方向舵 ──
	_key(KEY_SPACE, true)
	await _wait(0.2)
	_ok(_ac.brake_input > 0.9, "空格刹车", "brake=%.2f" % _ac.brake_input)
	_key(KEY_SPACE, false)
	await _wait(0.2)
	_ok(_ac.brake_input < 0.1, "松开空格停止刹车", "brake=%.2f" % _ac.brake_input)
	_key(KEY_D, true)
	await _wait(0.7)
	_ok(_ac.cmd_rudder > 0.3, "D 右舵", "rudder=%.2f" % _ac.cmd_rudder)
	_key(KEY_D, false)
	_key(KEY_A, true)
	await _wait(0.9)
	_ok(_ac.cmd_rudder < -0.3, "A 左舵", "rudder=%.2f" % _ac.cmd_rudder)
	_key(KEY_A, false)
	await _wait(0.3)

	# ── 暂停 / 静音 ──
	_tap(KEY_ESCAPE)
	_ok(_game.paused, "Esc 暂停", "paused=%s" % _game.paused)
	var p0 := _ac.global_position
	var v0 := _ac.linear_velocity.length()
	await _wait(0.5)
	_ok(_ac.global_position.distance_to(p0) < 2.0, "暂停时飞机不动", "moved=%.3f m" % _ac.global_position.distance_to(p0))
	_tap(KEY_ESCAPE)
	_ok(not _game.paused, "Esc 继续", "paused=%s" % _game.paused)
	await _frames(4)
	_ok(absf(_ac.linear_velocity.length() - v0) < 3.0, "继续后速度不变", "%.1f -> %.1f m/s" % [v0, _ac.linear_velocity.length()])
	_tap(KEY_M)
	_ok(_game.audio.muted, "M 静音", "muted=%s" % _game.audio.muted)
	_tap(KEY_M)
	_ok(not _game.audio.muted, "M 取消静音", "muted=%s" % _game.audio.muted)

	# ── 自由降落、停稳和再次起飞 ──
	var runway_start: Transform3D = _game._runway_start()
	var final_approach := runway_start.origin + Vector3(-360.0, 20.0, 0.0)
	_air(final_approach, Vector3(1.0, -0.055, 0.0).normalized(), 39.0, 0.2)
	await _frames(2)
	_ok(_game.hud._approach_runway_label() == "南岸", "飞向跑道入口时显示进近辅助")
	_ok(_game.hud._terrain_alert(false) and not _game.hud._terrain_alert(true), "稳定进近时抑制低空误报警")
	_ac.gear_target_down = false
	_ok(_game.hud._terrain_alert(true), "起落架收起时保留低空告警")
	_ac.gear_target_down = true
	_fi.set_assist(false)
	_ok(_game.hud._approach_runway_label().is_empty(), "直接控舵时隐藏进近辅助")
	_fi.set_assist(true)
	_air(final_approach, Vector3.LEFT, 39.0, 0.2)
	await _frames(2)
	_ok(_game.hud._approach_runway_label().is_empty(), "飞离跑道入口时隐藏进近辅助")

	_air(runway_start.origin + Vector3(160.0, 0.65, 0.0), Vector3.RIGHT, 32.0, 0.0)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(32.0, -3.6, 0.0))
	for frame in 30:
		await _frames(1)
		if _ac.on_ground or _ac.is_crashed:
			break
	var firm_strength: float = _game.audio._touchdown_strength
	var firm_bump: float = _cam._touchdown_bump
	var firm_popup: bool = _game.hud._popups.any(func(popup: Dictionary) -> bool: return popup.title == "接地偏重")
	_ok(_ac.on_ground and not _ac.is_crashed and firm_popup and firm_bump > 0.0, "偏重接地触发提示和镜头反馈", "sound=%.2f bump=%.3f reason=%s" % [firm_strength, firm_bump, _game.crash_reason])

	var approach := runway_start.origin + Vector3(250.0, 0.30, 0.0)
	_air(approach, Vector3.RIGHT, 27.0, 0.0)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(27.0, -0.6, 0.0))
	_stick(0.0, 0.0)
	for frame in 60:
		await _frames(1)
		if _ac.on_ground or _ac.is_crashed:
			break
	var soft_popup: bool = _game.hud._popups.any(func(popup: Dictionary) -> bool: return popup.title == "平稳接地")
	_ok(_ac.on_ground and soft_popup and _game.audio._touchdown_strength < firm_strength and _cam._touchdown_bump < firm_bump, "平稳接地的声音和镜头反馈更轻", "sound=%.2f bump=%.3f" % [_game.audio._touchdown_strength, _cam._touchdown_bump])
	await _hold(KEY_SPACE, 6.0)
	var p := _ac.global_position
	_ok(_ac.on_ground and not _ac.is_crashed and _ac.airspeed < 1.0 and _game.terrain.data.on_runway(p.x, p.z), "飞机在跑道上着陆并停稳", "pos=%s speed=%.1f reason=%s pitch=%.1f comp=%s" % [p, _ac.airspeed, _game.crash_reason, rad_to_deg(_ac.pitch_angle), _ac.gear_compression])
	_ok(_game.state == _game.State.FLYING and _fi.input_enabled, "停稳后仍可操纵飞机", "state=%s reason=%s" % [_game.state, _game.crash_reason])
	_key(KEY_D, true)
	await _wait(0.3)
	var nose_gear: Node3D = _game.model.get_node("Gear2")
	_ok(nose_gear.rotation.y < -0.2 and is_equal_approx(nose_gear.rotation.y, _ac.nose_steer_angle(_ac.linear_velocity.length())), "地面右舵带动前轮转向")
	_key(KEY_D, false)
	await _wait(0.3)
	_stick(0.0, 0.3)
	_key(KEY_W, true)
	for i in 120:
		await _wait(0.2)
		if (not _ac.on_ground and _ac.air_time > 1.0) or _ac.is_crashed:
			break
	_key(KEY_W, false)
	_ok(not _ac.on_ground and not _ac.is_crashed and _ac.air_time > 1.0, "同一次自由飞行中再次起飞", "agl=%.1f air_time=%.1f" % [_ac.agl, _ac.air_time])
	await _wait(1.1)
	_ok(_game.hud._popups.any(func(popup: Dictionary) -> bool: return popup.title == "已离地"), "辅助飞行在离地后提示收起起落架")

	# ── 坠毁与回到跑道 ──
	await _tap(KEY_C)
	var z := 3200.0
	var x := TerrainData.canyon_x(z) + 240.0
	var crash_pos := Vector3(x, maxf(_game.terrain.surface_at(x, z), 0.0) + 25.0, z)
	_air(crash_pos, Vector3(0.0, -0.45, -1.0).normalized(), 60.0, 0.5)
	_stick(0.0, 0.0)
	_fi.set_assist(false)
	var crashed := false
	var t_used := 0.0
	for i in 80:
		await _wait(0.1)
		t_used = (i + 1) * 0.1
		if _game.state == _game.State.CRASHED:
			crashed = true
			break
	_fi.set_assist(true)
	_ok(crashed and _game.crash_reason == "撞击地形", "撞击峡谷斜坡时判定坠毁", "state=%s reason=%s 用时=%.1f s" % [_game.state, _game.crash_reason, t_used])
	var min_clearance := INF
	for i in 15:
		await _wait(2.0)
		var eye := _cam.camera.global_position
		var floor_y := maxf(_game.terrain.surface_at(eye.x, eye.z), 0.0)
		min_clearance = minf(min_clearance, eye.y - floor_y)
	_ok(min_clearance > 0.0 and _cam.camera.h_offset == 0.0 and _cam.camera.v_offset == 0.0, "坠毁镜头环绕一周时保持在地表上方并停止抖动", "最小净空=%.1f m" % min_clearance)
	_ok(_game.model.visible and _game.model._canopy.visible and not _game.model._disc.visible, "坠毁后镜头保留静止的飞机和座舱盖")
	await _stick(0.6, 0.6)
	await _tap(KEY_R)
	await _frames(3)
	_ok(_game.state == _game.State.FLYING and not _ac.is_crashed and _fi.input_enabled, "坠毁后 R 恢复自由飞行", "state=%s crashed=%s" % [_game.state, _ac.is_crashed])
	_ok(_ac.global_position.distance_to(runway_start.origin) < 2.0, "重开位置在跑道起点", "dist=%.1f m" % _ac.global_position.distance_to(runway_start.origin))
	_ok(_fi.mouse_stick.is_zero_approx(), "重开时鼠标杆位回中")
	_ok(_cam.mode == FlightCamera.Mode.COCKPIT and not _game.model._canopy.visible and _cam.camera.fov >= 76.0, "重开后恢复原先的座舱视角", "mode=%s fov=%.1f" % [_cam.mode, _cam.camera.fov])

	await _test_weather(runway_start)
	await _test_time_and_random_weather()
	await _test_gear_and_water(runway_start)
	_game.weather.set_preset(0, true)
	_game.weather._minutes_until_weather_change = INF
	_fi.set_assist(true)
	for airport in TerrainData.AIRPORTS.slice(2):
		await _test_island_airport(airport)
	await _test_emergency_landings()
	print("DONE checks=%d failures=%d" % [_checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _test_emergency_landings() -> void:
	# 南岸跑道旁的平直西线公路，和机场围界外的平地。
	var road := Vector2(-4096.0, 5020.0)
	var field := Vector2(-3610.0, 4920.0)
	_fi.set_assist(false)
	await _stick(0.0, 0.0)
	await _land_at(road, Vector3.BACK, 3.6)
	var road_popup: bool = _game.hud._popups.any(func(popup: Dictionary) -> bool: return popup.title == "公路迫降接地")
	await _hold(KEY_SPACE, 6.0)
	_ok(_ac.on_ground and not _ac.is_crashed and _ac.airspeed < 1.0 and road_popup,
		"西线公路可承受偏重接地并刹停", "speed=%.1f reason=%s" % [_ac.airspeed, _game.crash_reason])
	if _ac.is_crashed:
		await _tap(KEY_R)
	await _land_at(field, Vector3.RIGHT, 0.8)
	var field_popup: bool = _game.hud._popups.any(func(popup: Dictionary) -> bool: return popup.title == "野地迫降接地")
	await _hold(KEY_SPACE, 6.0)
	_ok(_ac.on_ground and not _ac.is_crashed and _ac.airspeed < 1.0 and field_popup,
		"平坦野地轻接地可迫降并刹停", "speed=%.1f reason=%s" % [_ac.airspeed, _game.crash_reason])
	if _ac.is_crashed:
		await _tap(KEY_R)
	await _land_at(field, Vector3.RIGHT, 3.6)
	_ok(_ac.is_crashed and _game.crash_reason == "野地迫降冲击过大", "同等下沉速度在野地坠毁", _game.crash_reason)
	await _tap(KEY_R)
	await _land_at(road, Vector3.BACK, 6.2)
	_ok(_ac.is_crashed and _game.crash_reason == "公路迫降冲击过大", "公路迫降超过承受范围仍会坠毁", _game.crash_reason)
	await _tap(KEY_R)
	await _land_at(Vector2(20000.0, 20000.0), Vector3.RIGHT, 3.6)
	_ok(_ac.is_crashed and _game.crash_reason == "坠入水中", "放下机轮触水仍判定坠入水中", _game.crash_reason)


func _land_at(point: Vector2, direction: Vector3, sink: float) -> void:
	var height := maxf(_game.terrain.surface_at(point.x, point.y), 0.0) + Aircraft.REST_HEIGHT + 0.5
	_air(Vector3(point.x, height, point.y), direction, 28.0, 0.0)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, direction * 28.0 + Vector3.DOWN * sink)
	for frame in 60:
		await _frames(1)
		if _ac.on_ground or _ac.is_crashed:
			break


func _test_island_airport(airport: Dictionary) -> void:
	var center: Vector2 = airport.center
	var axis := Vector2.RIGHT.rotated(airport.angle)
	var direction := Vector3(axis.x, 0.0, axis.y)
	var p := center - axis * 390.0
	var data: TerrainData = _game.terrain.data
	var site: Node3D = _game.terrain.get_node(airport.label + "机场")
	var runway: MeshInstance3D = site.get_node("Runway")
	var edge := axis.orthogonal() * (TerrainData.RUNWAY_WIDTH * 0.5 + 0.5)
	var flat := true
	for meters: float in [-649.0, -300.0, 0.0, 300.0, 649.0]:
		var sample := center + axis * meters
		var outside := sample + edge
		flat = flat and data.on_runway(sample.x, sample.y) and not data.on_runway(outside.x, outside.y)
		flat = flat and is_equal_approx(_game.terrain.surface_at(sample.x, sample.y), runway.global_position.y)
	_ok(flat and absf(runway.global_basis.z.dot(direction)) > 0.999, "%s跑道的表面、边缘和模型对齐" % airport.label)
	var approach_clearance := INF
	for side: float in [-1.0, 1.0]:
		for meters in range(50, 1501, 50):
			var sample := center + axis * side * (TerrainData.RUNWAY_LENGTH * 0.5 + meters)
			var altitude := runway.global_position.y + 3.0 + tan(deg_to_rad(3.0)) * meters
			approach_clearance = minf(approach_clearance, altitude - data.height_at(sample.x, sample.y))
	_ok(approach_clearance > 0.0, "%s跑道两端的 3° 进近路径畅通" % airport.label, "最小净空=%.1f m" % approach_clearance)
	var height: float = _game.terrain.surface_at(p.x, p.y) + Aircraft.REST_HEIGHT + 0.4
	_air(Vector3(p.x, height, p.y), direction, 24.0, 0.0)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, direction * 24.0 + Vector3.DOWN)
	await _stick(0.0, 0.0)
	await _hold(KEY_SPACE, 6.0)
	var landing := _ac.global_position
	var ground_speed := _ac.linear_velocity.length()
	_ok(_ac.on_ground and not _ac.is_crashed and ground_speed < 1.0 and data.on_runway(landing.x, landing.z),
		"%s机场可着陆并停稳" % airport.label, "pos=%s ground_speed=%.1f" % [landing, ground_speed])
	await _stick(0.0, 0.3)
	_key(KEY_W, true)
	for i in 70:
		await _wait(0.2)
		if (not _ac.on_ground and _ac.air_time > 1.0) or _ac.is_crashed:
			break
	_key(KEY_W, false)
	_ok(not _ac.on_ground and not _ac.is_crashed and _ac.air_time > 1.0,
		"%s机场可再次起飞" % airport.label, "agl=%.1f" % _ac.agl)
	if _ac.is_crashed:
		await _tap(KEY_R)


func _test_weather(runway_start: Transform3D) -> void:
	# 同一跑道、位置和初速分别测量干湿刹车。
	_game.weather.set_preset(0, true)
	_fi.set_assist(false)
	var dry_speed := await _speed_after_braking(runway_start)
	await _tap(KEY_G)
	_ok(_game.weather.label() == "阵风" and _ac.wind_velocity.length() < 1.0, "G 切换阵风，风速逐步变化")
	await _wait(4.0)
	_air(Vector3(0.0, 2500.0, 0.0), Vector3.FORWARD, 60.0, 0.0)
	await _wait(0.15)
	var speed_difference := absf(_ac.airspeed - _ac.linear_velocity.length())
	_ok(speed_difference > 2.0 and absf(_ac.beta) > 0.015 and absf(_ac.angular_velocity.y) > 0.02,
		"风改变空速和侧滑，并使飞机偏航", "空速差=%.1f m/s 侧滑=%.3f 偏航角速度=%.3f" % [speed_difference, _ac.beta, _ac.angular_velocity.y])
	var sock := _game.terrain.windsock as Node3D
	var wind: Vector3 = _game.weather.wind_at(sock.global_position, 9.0)
	var sock_heading := -sock.global_basis.z
	_ok(Vector2(sock_heading.x, sock_heading.z).normalized().dot(Vector2(wind.x, wind.z).normalized()) > 0.99,
		"风向袋指向跑道处的下风方向")

	await _tap(KEY_G)
	await _tap(KEY_R)
	await _wait(8.5)
	_ok(_game.weather.label() == "雨天" and _ac.runway_wetness > 0.9 and _game.weather.environment.fog_density > 0.0009,
		"雨天使跑道变湿、能见度降低，回到跑道时保留天气")
	var wet_speed := await _speed_after_braking(runway_start)
	_ok(wet_speed > dry_speed + 0.8, "相同初速刹车，湿跑道减速更慢", "干=%.1f 湿=%.1f m/s" % [dry_speed, wet_speed])
	await _tap(KEY_R)
	await _tap(KEY_G)
	await _wait(14.0)
	_ok(_game.weather.label() == "台风" and _game.weather.global_rain_intensity > 1.5
		and _game.weather.current_wind().length() > 25.0 and _game.weather.airport_wetness(2) > 0.95,
		"G 切换台风，全图强风暴雨并打湿其他机场")
	_ok(_ac.on_ground and _ac.parking_brake and not _ac.is_crashed
		and _ac.global_position.distance_to(runway_start.origin) < 0.5, "台风期间驻车飞机停稳")
	await _tap(KEY_G)
	await _wait(22.0)
	_ok(_game.weather.label() == "晴朗" and _ac.wind_velocity.is_zero_approx() and _ac.runway_wetness > 0.0,
		"晴朗时风消退，湿跑道逐渐变干", "%s wind=%.2f wet=%.2f state=%d %s" % [
			_game.weather.label(), _ac.wind_velocity.length(), _ac.runway_wetness, _game.state, _game.crash_reason])


func _speed_after_braking(runway_start: Transform3D) -> float:
	_ac.reset_to(runway_start, 20.0)
	await _hold(KEY_SPACE, 0.8)
	return _ac.linear_velocity.length()


func _test_time_and_random_weather() -> void:
	var weather := _game.weather as Weather
	var previous_minute := weather.time_minutes
	await _wait(1.2)
	_ok(absf(weather.time_minutes - previous_minute - 1.2) < 0.08, "游戏时钟随飞行推进")

	await _tap(KEY_ESCAPE)
	weather.adjust_time(15.0 - weather.time_minutes)
	var scheduled_change := weather._minutes_until_weather_change
	await _tap(KEY_BRACKETLEFT)
	_ok(weather.clock_label() == "23:45" and is_zero_approx(weather.sun.light_energy), "[ 回拨半小时并跨过午夜，场景切到夜间")
	await _tap(KEY_BRACKETRIGHT)
	await _wait(0.3)
	_ok(weather.clock_label() == "00:15" and is_equal_approx(weather.time_minutes, 15.0), "] 跨午夜前进半小时，暂停时钟不自行推进")
	weather.adjust_time(12.0 * 60.0 - weather.time_minutes)
	_ok(weather.sun.light_energy > 1.0 and weather.sun.global_basis.z.y > 0.5, "正午恢复日光，太阳升到天空")
	_ok(weather._minutes_until_weather_change == scheduled_change, "手动调时间时天气按原定间隔演变")
	await _tap(KEY_ESCAPE)

	var previous_weather := weather.preset
	weather._minutes_until_weather_change = 0.15
	await _wait(0.25)
	var next_interval := weather._minutes_until_weather_change
	_ok(previous_weather == Weather.Preset.CLEAR and weather.preset != Weather.Preset.CLEAR
		and next_interval > 31.0 and next_interval <= 75.0, "晴天随机触发短暂的全图天气事件")
	await _wait(4.0)
	_ok(_ac.wind_velocity.length() > 2.0, "自动天气的风进入飞机气动", "风速=%.1f m/s" % _ac.wind_velocity.length())
	weather._minutes_until_weather_change = 0.0
	await _wait(0.10)
	_ok(weather.preset == Weather.Preset.CLEAR and weather._minutes_until_weather_change >= 44.0,
		"天气事件结束后回到较长的晴朗期")


func _test_gear_and_water(runway_start: Transform3D) -> void:
	_game.weather.set_preset(0, true)
	_fi.set_assist(false)
	await _tap(KEY_C)
	var ocean := Vector3(-8500.0, 3.5, 4900.0)
	var water: ShaderMaterial = _game.terrain.get_node("Water").material_override
	_air(ocean + Vector3.UP * 18.5, Vector3.FORWARD, 55.0, 0.0)
	await _wait(0.38)
	var approach: float = water.get_shader_parameter("wake_strength")
	_ok(approach > 0.15 and approach < 0.4, "离水面约 22 米时已有轻微扰动", "强度=%.2f" % approach)
	_air(ocean, Vector3.FORWARD, 30.0, 0.0)
	await _wait(0.38)
	var slow: float = water.get_shader_parameter("wake_strength")
	_ok(slow > approach and slow < 0.6, "低速贴水时波纹逐渐增强", "强度=%.2f" % slow)
	_air(ocean, Vector3.FORWARD, 55.0, 0.0)
	await _wait(0.28)
	var strength: float = water.get_shader_parameter("wake_strength")
	var path: Vector4 = water.get_shader_parameter("wake_path")
	_ok(strength > 0.6 and path.w < -0.95 and path.y < ocean.z, "高速贴水时尾波跟随实际航迹")
	var camera_distance := _cam.camera.global_position.distance_to(_ac.get_global_transform_interpolated().origin)
	_ok(_cam.mode == FlightCamera.Mode.CHASE and camera_distance > 22.0, "追尾镜头贴水时退到能看到尾波的位置")
	_air(ocean + Vector3.UP * 42.0, Vector3.FORWARD, 55.0, 0.0)
	await _wait(0.25)
	var departing: float = water.get_shader_parameter("wake_strength")
	_ok(departing > 0.0 and departing < strength, "拉高后尾波继续平滑衰减")
	await _wait(1.65)
	_ok(water.get_shader_parameter("wake_strength") == 0.0, "离开水面后尾波衰减消失")

	_air(runway_start.origin + Vector3.UP * 15.0, Vector3.RIGHT, 38.0, 0.0)
	await _tap(KEY_L)
	await _wait(1.4)
	_ok(water.get_shader_parameter("wake_strength") == 0.0, "近地干跑道不产生尾波")
	var landing := Transform3D(runway_start.basis, runway_start.origin + Vector3.UP * 0.3)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, landing)
	PhysicsServer3D.body_set_state(_ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(18.0, -4.0, 0.0))
	await _wait(0.6)
	_ok(_ac.is_crashed and _game.crash_reason == "起落架未放下" and not _ac.on_ground, "收轮后触地由机体碰撞判定")
	await _tap(KEY_R)
	_ok(_ac.gear_target_down and _ac.gear_extension == 1.0, "重开恢复放下起落架")
