extends Node3D
## 主场景：搭建地形与飞行环境，管理开始、暂停和坠毁重开。

const Terrain := preload("res://scripts/terrain/terrain.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const AircraftModel := preload("res://scripts/aircraft/aircraft_model.gd")
const AircraftModelScene := preload("res://scenes/aircraft_model.tscn")
const BomberModel := preload("res://scripts/aircraft/bomber_model.gd")
const BomberScene := preload("res://scenes/rock_falcon.tscn")
const BombingStation := preload("res://scripts/aircraft/bombing_station.gd")
const BombingMission := preload("res://scripts/game/bombing_mission.gd")
const Cockpit := preload("res://scripts/aircraft/cockpit.gd")
const FlightInput := preload("res://scripts/aircraft/flight_input.gd")
const FlightCamera := preload("res://scripts/camera/flight_camera.gd")
const Stunts := preload("res://scripts/game/stunts.gd")
const Weather := preload("res://scripts/game/weather.gd")
const Combat := preload("res://scripts/game/combat.gd")
const Radio := preload("res://scripts/game/radio.gd")
const FlightAudio := preload("res://scripts/audio/flight_audio.gd")
const Hud := preload("res://scripts/ui/hud.gd")
const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")

enum State { LOADING, READY, FLYING, CRASHED }

const C_AMBER := Color(1.0, 0.74, 0.28)
const C_GREEN := Color(0.52, 0.95, 0.62)
const C_RED := Color(1.0, 0.40, 0.34)

var state := State.LOADING
var paused := false
var load_progress := 0.0
var crash_reason := ""

var weather: Weather
var aircraft: Aircraft
var model: AircraftModel
var cockpit: Cockpit
var flight_input: FlightInput
var camera_rig: FlightCamera
var stunts: Stunts
var audio: FlightAudio
var combat: Combat
var radio: Radio
var hud: Hud
var bombing_mission: BombingMission
var bombing_station: BombingStation
var bomber: BomberModel
@onready var terrain: Terrain = $Terrain
@onready var sun: DirectionalLight3D = $Sun

var _explosion: CPUParticles3D
var _pause_velocity := Vector3.ZERO
var _pause_angular_velocity := Vector3.ZERO
var _flight_pointer := Vector2.ZERO
var _look_pointer := Vector2.ZERO
var _last_weather_preset := -1
var _last_approach_airport := ""
var _player_airport := 0
var _bombing_air_start := true


func _ready() -> void:
	sun.light_cull_mask &= ~BombingStation.CABIN_LAYER
	weather = Weather.new()
	weather.environment = $WorldEnvironment.environment
	weather.sun = sun
	weather.name = "Weather"
	add_child(weather)
	terrain.build_finished.connect(_on_terrain_ready)
	terrain.start_build()

	# HUD 先建出来显示加载进度
	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	add_child(layer)
	hud = Hud.new()
	hud.name = "Hud"
	hud.game = self
	layer.add_child(hud)

	var args := OS.get_cmdline_user_args()
	if "--shots" in args:
		_add_director("res://scripts/dev/game_shots.gd", "GameShots")
	elif "--terrain-shots" in args:
		_add_director("res://scripts/dev/shots.gd", "Shots")
	elif "--perf" in args:
		_add_director("res://scripts/dev/perf_probe.gd", "PerfProbe")
	elif "--input-test" in args:
		_add_director("res://scripts/dev/input_e2e_test.gd", "InputTest")


func _add_director(path: String, node_name: String) -> void:
	var director: Node = load(path).new()
	director.name = node_name
	add_child(director)


# ───────────────────────── 初始化 ─────────────────────────

func _on_terrain_ready() -> void:
	aircraft = Aircraft.new()
	aircraft.name = "Aircraft"
	aircraft.terrain = terrain
	add_child(aircraft)
	model = AircraftModelScene.instantiate() as AircraftModel
	model.aircraft = aircraft
	aircraft.add_child(model)

	flight_input = FlightInput.new()
	flight_input.name = "FlightInput"
	flight_input.aircraft = aircraft
	flight_input.input_enabled = false
	add_child(flight_input)

	camera_rig = FlightCamera.new()
	camera_rig.name = "CameraRig"
	camera_rig.process_priority = -1
	camera_rig.aircraft = aircraft
	camera_rig.flight_input = flight_input
	add_child(camera_rig)

	cockpit = Cockpit.new()
	cockpit.name = "Cockpit"
	cockpit.aircraft = aircraft
	cockpit.game = self
	cockpit.hide()
	aircraft.add_child(cockpit)
	camera_rig.cockpit = cockpit

	stunts = Stunts.new()
	stunts.name = "Stunts"
	stunts.aircraft = aircraft
	stunts.terrain = terrain
	stunts.enabled = false
	add_child(stunts)
	stunts.stunt.connect(_on_stunt)

	audio = FlightAudio.new()
	audio.name = "Audio"
	audio.aircraft = aircraft
	audio.camera_rig = camera_rig
	audio.weather = weather
	add_child(audio)

	radio = Radio.new()
	radio.name = "Radio"
	radio.transmitted.connect(audio.radio_beep)
	add_child(radio)

	combat = Combat.new()
	combat.name = "Combat"
	combat.player = aircraft
	combat.player_model = model
	combat.terrain = terrain
	combat.weather = weather
	combat.notice.connect(hud.popup)
	combat.weapon_fired.connect(audio.weapon)
	combat.weapon_fired.connect(camera_rig.weapon_recoil)
	combat.player_hit.connect(audio.hit_warning)
	combat.enemy_destroyed.connect(_play_explosion)
	combat.ground_impact.connect(_play_explosion)
	combat.enemy_destroyed.connect(_on_enemy_destroyed_radio)
	combat.enemy_spotted.connect(radio.on_enemy_spotted)
	combat.enemy_retreating.connect(radio.on_enemy_retreating)
	add_child(combat)
	audio.combat = combat
	_last_weather_preset = weather.preset

	aircraft.crashed.connect(_on_crashed)
	aircraft.touched_down.connect(_on_touched_down)
	aircraft.lifted_off.connect(_on_lifted_off)

	hud.aircraft = aircraft
	hud.flight_input = flight_input
	hud.camera = camera_rig.camera
	hud.map_texture = terrain.minimap_texture
	terrain.bind_weather(weather)
	terrain.update_weather_visuals(weather)

	_make_explosion()
	aircraft.reset_to(_runway_start(), 0.0)
	camera_rig.snap()
	state = State.READY
	hud.mode_menu.show()


func _runway_start() -> Transform3D:
	return terrain.runway_spawn(_player_airport, Aircraft.REST_HEIGHT)


func _make_explosion() -> void:
	_explosion = CPUParticles3D.new()
	_explosion.name = "Explosion"
	_explosion.emitting = false
	_explosion.one_shot = true
	_explosion.amount = 110
	_explosion.lifetime = 2.4
	_explosion.explosiveness = 0.93
	_explosion.direction = Vector3.UP
	_explosion.spread = 180.0
	_explosion.initial_velocity_min = 5.0
	_explosion.initial_velocity_max = 24.0
	_explosion.gravity = Vector3(0, 4.0, 0)
	_explosion.damping_min = 2.5
	_explosion.damping_max = 5.0
	_explosion.scale_amount_min = 2.0
	_explosion.scale_amount_max = 5.0
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.78, 0.32, 0.95))
	grad.add_point(0.25, Color(0.95, 0.42, 0.16, 0.85))
	grad.set_color(1, Color(0.10, 0.10, 0.10, 0.0))
	_explosion.color_ramp = grad
	_explosion.mesh = MeshBuilder.soft_quad()
	_explosion.material_override = MeshBuilder.soft_material()
	_explosion.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_explosion)


# ───────────────────────── 流程 ─────────────────────────

func _process(delta: float) -> void:
	if state == State.LOADING:
		load_progress = terrain.load_progress
		return
	model.smoke = stunts.smoke and state == State.FLYING
	cockpit.update_panel(camera_rig.camera, flight_input.pointer_position, flight_input.panel_pointer_active)
	if not paused:
		var active_cam := get_viewport().get_camera_3d()
		var weather_camera := active_cam if active_cam != null else camera_rig.camera
		weather.update_camera_effects(weather_camera, delta)
		weather.draw_rain(weather_camera, aircraft.linear_velocity, aircraft.wind_velocity)
		terrain.update_water_wake(aircraft.get_global_transform_interpolated().origin, aircraft.linear_velocity, delta, state == State.FLYING)
		terrain.update_world_lighting(camera_rig.camera.global_position, weather.daylight, delta)
		terrain.update_weather_visuals(weather, delta)
		if state == State.FLYING:
			if _last_weather_preset != weather.preset:
				_last_weather_preset = weather.preset
				radio.on_weather_changed(weather.label())
			var approach := hud._approach_runway_label()
			if approach != "" and approach != _last_approach_airport:
				radio.on_approach(approach, aircraft.wind_velocity, aircraft.gear_target_down and aircraft.gear_extension == 1.0)
			_last_approach_airport = approach


func _physics_process(delta: float) -> void:
	if state == State.LOADING or paused:
		return
	weather.advance(delta)
	aircraft.wind_velocity = weather.wind_at(aircraft.global_position, aircraft.agl)
	aircraft.runway_wetness = weather.runway_wetness_at(aircraft.global_position)
	terrain.update_airport_weather(weather)
	if state == State.FLYING and bombing_mission != null and bombing_mission.active:
		if bombing_mission.step(delta):
			_leave_bombing_station()
			var title := "接近地形" if bombing_mission.practice else "航段结束"
			hud.popup(title, "已交还飞行控制", C_AMBER)
	if state == State.FLYING and combat.weapons_enabled:
		var mouse_trigger := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not flight_input.panel_pointer_active and not flight_input.view_pointer_active
		var trigger := Input.is_key_pressed(KEY_CTRL) or mouse_trigger
		combat.step(delta, trigger)


func _start(start_combat := false, player_airport := 0, enemy_airport := 1) -> void:
	if state != State.READY:
		return
	state = State.FLYING
	radio.callsign = "苍岭 07"
	hud.mode_menu.hide()
	hud.battle_setup.hide()
	_player_airport = player_airport
	var start := _runway_start()
	aircraft.wind_velocity = weather.wind_at(start.origin, 2.0)
	aircraft.reset_to(start)
	_set_cockpit_view(camera_rig.mode == FlightCamera.Mode.COCKPIT)
	if start_combat:
		combat.enemy_airport = enemy_airport
		combat.shared_runway = player_airport == enemy_airport
	stunts.enabled = true
	flight_input.center_mouse_stick()
	flight_input.input_enabled = true
	_last_weather_preset = weather.preset
	_last_approach_airport = ""
	combat.reset_round(start_combat)
	if start_combat:
		var enemy_base: String = TerrainData.AIRPORTS[enemy_airport].label
		hud.popup("对战开始", "敌机从%s机场出发" % enemy_base, C_AMBER)
		radio.on_combat_started(enemy_base)
	else:
		radio.on_takeoff_ready(TerrainData.AIRPORTS[player_airport].label, aircraft.wind_velocity)


func _start_bombing(spawn_airport := -1, free_practice := false) -> void:
	if state != State.READY:
		return
	_bombing_air_start = spawn_airport < 0 and not free_practice
	_player_airport = maxi(0, spawn_airport)
	if bombing_mission == null:
		bombing_mission = BombingMission.new()
		bombing_mission.aircraft = aircraft
		bombing_mission.terrain = terrain
		bombing_mission.impact.connect(_on_bombing_impact)
		bombing_mission.resupplied.connect(func() -> void: hud.popup("补给完成", "训练弹已补满", C_GREEN))
		add_child(bombing_mission)

		bomber = BomberScene.instantiate() as BomberModel
		bomber.aircraft = aircraft
		bombing_station = bomber.get_node("BombingStation") as BombingStation
		bombing_station.mission = bombing_mission
		aircraft.add_child(bomber)
		bomber.nav_lights.visible = model.nav_lights_on
	bombing_mission.practice = free_practice
	state = State.FLYING
	hud.mode_menu.hide()
	hud.battle_setup.hide()
	_begin_bombing_run()


func _begin_bombing_run() -> void:
	radio.callsign = "岩隼 CF-02"
	var runway := _runway_start()
	if not _bombing_air_start:
		aircraft.wind_velocity = weather.wind_at(runway.origin, 2.0)
		radio.on_takeoff_ready(TerrainData.AIRPORTS[_player_airport].label, aircraft.wind_velocity)
	bombing_mission.begin(runway, _bombing_air_start)
	aircraft.inertia = Vector3(Aircraft.I_PITCH * 1.28, Aircraft.I_YAW * 1.30, Aircraft.I_ROLL * 1.40)
	stunts.enabled = false
	flight_input.center_mouse_stick()
	flight_input.input_enabled = true
	camera_rig.mode = FlightCamera.Mode.CHASE
	_set_cockpit_view(false)
	if bombing_mission.practice:
		hud.popup("岩隼 · 自由模式", "起飞后按 V 前往任务系统舱", C_AMBER)
	else:
		var guidance := "沿航线前进，到达入口后按 V 前往任务系统舱" if _bombing_air_start else "起飞后按 HUD 指引飞向航线入口"
		hud.popup("岩隼 · 双靶训练", guidance, C_AMBER)


func _toggle_bombing_station() -> void:
	if bombing_mission == null or not bombing_mission.active:
		return
	if bombing_mission.in_station:
		_leave_bombing_station()
	elif bombing_mission.can_board():
		_end_panel_interaction()
		_end_view_interaction()
		camera_rig.mode = FlightCamera.Mode.COCKPIT
		flight_input.input_enabled = false
		bombing_mission.board()
		cockpit.hide()
		bomber.exterior.hide()
		bombing_station.open()
	else:
		var guidance := bombing_mission.status() if bombing_mission.practice else "在入口附近沿航线向东飞行"
		hud.popup("等待航线接管", guidance, C_AMBER)


func _leave_bombing_station() -> void:
	if bombing_mission == null or not bombing_mission.in_station:
		return
	bombing_station.close()
	bombing_mission.leave()
	flight_input.center_mouse_stick()
	flight_input.input_enabled = true
	camera_rig.camera.make_current()
	_set_cockpit_view(true)


func _on_bombing_impact(point: Vector3, hit: bool, finished: bool) -> void:
	_play_explosion(point)
	if bombing_mission.practice:
		hud.popup("训练弹落地", "剩余 %d 枚" % bombing_mission.ammo, C_AMBER)
		return
	if hit:
		audio.stunt_chime()
	if finished:
		var success := bombing_mission.hits == BombingMission.TARGET_POINTS.size()
		var title := "任务完成" if success else "弹药耗尽"
		var detail := "摧毁 %d / %d · 投弹 %d 枚" % [bombing_mission.hits, BombingMission.TARGET_POINTS.size(), BombingMission.PAYLOAD - bombing_mission.ammo]
		hud.popup(title, detail, C_GREEN if success else C_RED)
	elif bombing_mission.hits < BombingMission.TARGET_POINTS.size():
		hud.popup("命中" if hit else "打偏", "剩余 %d 枚" % bombing_mission.ammo, C_GREEN if hit else C_AMBER)


func _restart() -> void:
	if aircraft == null:
		return
	_reset_flight()
	if bombing_mission != null and bombing_mission.active:
		state = State.FLYING
		_begin_bombing_run()
		return
	combat.reset_round(combat.enabled)
	flight_input.input_enabled = true
	stunts.enabled = true
	state = State.FLYING
	hud.mode_menu.hide()


func _return_to_menu() -> void:
	_player_airport = 0
	if paused:
		_set_paused(false)
	_leave_bombing_station()
	if bombing_mission != null:
		bombing_mission.deactivate()
		aircraft.inertia = Vector3(Aircraft.I_PITCH, Aircraft.I_YAW, Aircraft.I_ROLL)
	_reset_flight()
	combat.set_enabled(false)
	flight_input.input_enabled = false
	stunts.enabled = false
	state = State.READY
	hud.mode_menu.show()


func _reset_flight() -> void:
	if paused:
		_set_paused(false)
	_leave_bombing_station()
	crash_reason = ""
	stunts.reset()
	aircraft.reset_to(_runway_start(), 0.0)
	terrain.clear_water_wake()
	model.visible = true
	_set_cockpit_view(camera_rig.mode == FlightCamera.Mode.COCKPIT)
	flight_input.reset_state()
	flight_input.center_mouse_stick()
	audio.clear_touchdown()
	hud.clear_popups()
	_explosion.emitting = false
	_last_approach_airport = ""
	_last_weather_preset = weather.preset
	if radio != null:
		radio.reset()


func _set_paused(p: bool) -> void:
	if state != State.FLYING and p:
		return
	paused = p
	hud.return_button.visible = p
	if p:
		_end_panel_interaction()
		_end_view_interaction()
		if _in_bombing_station():
			bombing_station.dragging = false
	aircraft.set_physics_process(not p and not _in_bombing_station())
	if not aircraft.is_crashed and not _in_bombing_station():
		if p:
			_pause_velocity = aircraft.linear_velocity
			_pause_angular_velocity = aircraft.angular_velocity
		aircraft.freeze = p
		if not p:
			aircraft.linear_velocity = _pause_velocity
			aircraft.angular_velocity = _pause_angular_velocity
	flight_input.set_process(not p)
	flight_input.set_physics_process(not p)
	stunts.set_physics_process(not p)
	if combat.enabled:
		combat.set_paused(p)
	weather.process_mode = Node.PROCESS_MODE_DISABLED if p else Node.PROCESS_MODE_INHERIT
	if radio != null:
		radio.process_mode = Node.PROCESS_MODE_DISABLED if p else Node.PROCESS_MODE_INHERIT
	audio.muted = p


func _unhandled_input(event: InputEvent) -> void:
	if state == State.LOADING:
		return
	if state == State.READY and hud.battle_setup.visible:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			hud.show_flight_setup(false)
		return
	if _in_bombing_station() and event is InputEventMouse:
		if not paused:
			bombing_station.handle_mouse(event)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed:
		if event.echo and event.keycode != KEY_BRACKETLEFT and event.keycode != KEY_BRACKETRIGHT:
			return
		match event.keycode:
			KEY_ESCAPE, KEY_H:
				_set_paused(not paused)
			KEY_ENTER, KEY_KP_ENTER:
				if state == State.READY:
					_end_view_interaction()
					hud.show_flight_setup(true, Hud.SetupMode.FREE)
				else:
					_restart()
			KEY_R:
				if state == State.FLYING or state == State.CRASHED:
					_restart()
			KEY_W:
				if state == State.READY:
					_end_view_interaction()
					hud.show_flight_setup(true, Hud.SetupMode.FREE)
			KEY_B:
				if state == State.READY:
					_end_view_interaction()
					hud.show_flight_setup(true, Hud.SetupMode.BATTLE)
			KEY_Q:
				if paused or state == State.CRASHED:
					_return_to_menu()
			KEY_TAB:
				if not paused and state == State.FLYING and combat.enabled:
					combat.cycle_radar()
			KEY_X:
				if not paused and state == State.FLYING and combat.weapons_enabled:
					combat.launch_pulse()
			KEY_C:
				if not _in_bombing_station() and state in [State.FLYING, State.READY]:
					camera_rig.toggle_mode()
					_set_cockpit_view(camera_rig.mode == FlightCamera.Mode.COCKPIT)
			KEY_V:
				if not paused and state == State.FLYING:
					_toggle_bombing_station()
			KEY_G:
				if not paused and (state == State.FLYING or state == State.READY):
					weather.cycle()
			KEY_L:
				if not paused and not _in_bombing_station() and state == State.FLYING:
					_toggle_gear()
			KEY_BRACKETLEFT:
				weather.adjust_time(-Weather.TIME_STEP_MINUTES)
			KEY_BRACKETRIGHT:
				weather.adjust_time(Weather.TIME_STEP_MINUTES)
			KEY_M:
				audio.muted = not audio.muted
	elif event is InputEventMouseMotion and flight_input.view_pointer_active:
		camera_rig.move_view(event.screen_relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			if event.pressed and not paused and not flight_input.panel_pointer_active and state in [State.READY, State.FLYING]:
				_look_pointer = event.position
				flight_input.view_pointer_active = true
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			elif not event.pressed:
				_end_view_interaction()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed and cockpit.visible and state == State.FLYING and not paused and not flight_input.view_pointer_active:
				_flight_pointer = event.position
				flight_input.panel_pointer_active = true
			elif not event.pressed:
				_end_panel_interaction()
		elif event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			if flight_input.panel_pointer_active:
				_operate_cockpit(cockpit.action_at(camera_rig.camera, event.position))
				get_viewport().set_input_as_handled()


func _set_cockpit_view(in_cockpit: bool) -> void:
	_end_panel_interaction()
	_end_view_interaction()
	camera_rig.snap()
	var flying_bomber := bombing_mission != null and bombing_mission.active
	cockpit.set_wide_flight_deck(flying_bomber)
	cockpit.visible = in_cockpit
	model.hide_canopy = in_cockpit
	model.visible = not flying_bomber
	if bomber != null:
		bomber.visible = flying_bomber
		bomber.show_flight_exterior(in_cockpit)


func _in_bombing_station() -> bool:
	return bombing_mission != null and bombing_mission.in_station


func _end_panel_interaction() -> void:
	if flight_input.panel_pointer_active:
		flight_input.panel_pointer_active = false
		flight_input.pointer_position = _flight_pointer
		get_viewport().warp_mouse(_flight_pointer)


func _end_view_interaction(restore_cursor := true) -> void:
	if flight_input != null and flight_input.view_pointer_active:
		flight_input.view_pointer_active = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		flight_input.pointer_position = _look_pointer
		if restore_cursor:
			get_viewport().warp_mouse(_look_pointer)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_end_view_interaction(false)
		if _in_bombing_station():
			bombing_station.dragging = false


func _operate_cockpit(action: StringName) -> void:
	match action:
		&"flaps":
			flight_input.cycle_flaps()
		&"assist":
			flight_input.set_assist(not flight_input.assist_enabled)
		&"lights":
			model.nav_lights_on = not model.nav_lights_on
			if bomber != null:
				bomber.nav_lights.visible = model.nav_lights_on
		&"weather":
			weather.cycle()
		&"gear":
			_toggle_gear()


func _toggle_gear() -> void:
	if not aircraft.toggle_gear():
		hud.popup("起落架已锁定", "离地后可收起", C_AMBER)


# ───────────────────────── 事件 ─────────────────────────

func _on_touched_down(sink: float, speed: float) -> void:
	if state != State.FLYING:
		return
	sink = maxf(sink, 0.0)
	var strength := smoothstep(0.4, 4.5, sink)
	audio.touchdown(strength)
	camera_rig.touchdown(strength)
	hud.landing_touchdown(sink, speed, aircraft.landing_surface)
	if aircraft.landing_surface == Aircraft.LandingSurface.RUNWAY and radio != null:
		var airport_label := _airport_at(aircraft.global_position)
		if not airport_label.is_empty():
			radio.on_touchdown(airport_label, sink)


func _airport_at(p: Vector3) -> String:
	var pos := Vector2(p.x, p.z)
	for airport in TerrainData.AIRPORTS:
		var strip: Vector2 = (pos - (airport.center as Vector2)).rotated(-airport.angle)
		if absf(strip.x) <= TerrainData.RUNWAY_LENGTH * 0.5 + 10.0 and absf(strip.y) <= TerrainData.RUNWAY_WIDTH * 0.5 + 10.0:
			return airport.label
	return ""


func _on_lifted_off() -> void:
	if state == State.FLYING and flight_input.assist_enabled and aircraft.gear_target_down:
		hud.popup("已离地", "L 收起起落架", C_GREEN)
	if state == State.FLYING and radio != null:
		radio.on_liftoff(TerrainData.AIRPORTS[_player_airport].label)


func _on_crashed(reason: String) -> void:
	if state != State.FLYING:
		return
	crash_reason = reason
	state = State.CRASHED
	_leave_bombing_station()
	flight_input.input_enabled = false
	combat.finish_round()
	hud.clear_popups()
	if radio != null:
		radio.reset()
	audio.crash()
	_play_explosion(aircraft.global_position)
	_set_cockpit_view(false)


func _on_enemy_destroyed_radio(_point: Vector3) -> void:
	if radio != null and combat.kills > 0:
		radio.on_enemy_down(combat.kills)


func _play_explosion(point: Vector3) -> void:
	_explosion.global_position = point
	_explosion.reset_physics_interpolation()
	_explosion.restart()
	_explosion.emitting = true


func _on_stunt(stunt_name: String, detail: String) -> void:
	hud.popup(stunt_name, detail, C_AMBER)
	audio.stunt_chime()
