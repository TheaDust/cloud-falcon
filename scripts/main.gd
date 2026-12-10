extends Node3D
## 主场景：搭建地形与飞行环境，管理开始、暂停和坠毁重开。

const Terrain := preload("res://scripts/terrain/terrain.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const AircraftModel := preload("res://scripts/aircraft/aircraft_model.gd")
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

var terrain: Node3D
var weather := Weather.new()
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
var sun: DirectionalLight3D

var _explosion: CPUParticles3D
var _pause_velocity := Vector3.ZERO
var _pause_angular_velocity := Vector3.ZERO
var _flight_pointer := Vector2.ZERO
var _look_pointer := Vector2.ZERO
var _last_weather_preset := -1
var _last_approach_airport := ""


func _ready() -> void:
	_setup_environment()
	weather.name = "Weather"
	add_child(weather)
	terrain = Terrain.new()
	terrain.name = "Terrain"
	add_child(terrain)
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
	elif "--input-test" in args:
		_add_director("res://scripts/dev/input_e2e_test.gd", "InputTest")


func _add_director(path: String, node_name: String) -> void:
	var director: Node = load(path).new()
	director.name = node_name
	add_child(director)


func _setup_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.17, 0.38, 0.76)
	sky_mat.sky_horizon_color = Color(0.66, 0.77, 0.90)
	sky_mat.ground_bottom_color = Color(0.30, 0.44, 0.56)
	sky_mat.ground_horizon_color = Color(0.66, 0.77, 0.90)
	sky_mat.ground_curve = 0.02
	sky_mat.sun_angle_max = 40.0
	sky_mat.sun_curve = 0.12
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.55
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.92
	env.tonemap_white = 6.0
	env.fog_enabled = true
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.0
	env.fog_sun_scatter = 0.12
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.10
	env.adjustment_contrast = 1.04

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 3000.0
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.5
	add_child(sun)
	weather.environment = env
	weather.sun = sun


# ───────────────────────── 初始化 ─────────────────────────

func _on_terrain_ready() -> void:
	aircraft = Aircraft.new()
	aircraft.name = "Aircraft"
	aircraft.terrain = terrain
	add_child(aircraft)
	model = AircraftModel.new()
	model.name = "Model"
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

	_make_explosion()
	aircraft.reset_to(_runway_start(), 0.0)
	camera_rig.snap()
	state = State.READY


func _runway_start() -> Transform3D:
	var x := TerrainData.RUNWAY_CENTER.x - TerrainData.RUNWAY_LENGTH * 0.5 + 90.0
	var z := TerrainData.RUNWAY_CENTER.y
	var y: float = terrain.surface_at(x, z) + Aircraft.REST_HEIGHT
	return Transform3D(Basis.looking_at(Vector3(1, 0, 0), Vector3.UP), Vector3(x, y, z))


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
	cockpit.update_panel(camera_rig.camera, flight_input.pointer_position, flight_input.panel_pointer_active, delta)
	if not paused:
		weather.draw_rain(camera_rig.camera, aircraft.linear_velocity, aircraft.wind_velocity)
		weather.update_camera_effects(camera_rig.camera, delta)
		terrain.update_water_wake(aircraft.get_global_transform_interpolated().origin, aircraft.linear_velocity, delta, state == State.FLYING)
		terrain.update_world_lighting(camera_rig.camera.global_position, weather.daylight, delta)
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
	aircraft.runway_wetness = weather.runway_wetness
	terrain.update_airport_weather(weather.wind_at, weather.runway_wetness)
	if state == State.FLYING:
		var mouse_trigger := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not flight_input.panel_pointer_active and not flight_input.view_pointer_active
		var trigger := Input.is_key_pressed(KEY_CTRL) or mouse_trigger
		combat.step(delta, trigger)


func _start() -> void:
	if state != State.READY:
		return
	state = State.FLYING
	stunts.enabled = true
	flight_input.center_mouse_stick()
	flight_input.input_enabled = true
	_last_weather_preset = weather.preset
	_last_approach_airport = ""
	if radio != null:
		radio.on_takeoff_ready(aircraft.wind_velocity)


func _restart() -> void:
	if aircraft == null:
		return
	if paused:
		_set_paused(false)
	crash_reason = ""
	stunts.reset()
	aircraft.reset_to(_runway_start(), 0.0)
	combat.reset_round()
	terrain.clear_water_wake()
	model.visible = true
	_set_cockpit_view(camera_rig.mode == FlightCamera.Mode.COCKPIT)
	flight_input.reset_state()
	flight_input.center_mouse_stick()
	audio.clear_touchdown()
	flight_input.input_enabled = true
	stunts.enabled = true
	hud.clear_popups()
	_explosion.emitting = false
	_last_approach_airport = ""
	_last_weather_preset = weather.preset
	if radio != null:
		radio.reset()
	state = State.FLYING


func _set_paused(p: bool) -> void:
	if state != State.FLYING and p:
		return
	paused = p
	if p:
		_end_panel_interaction()
		_end_view_interaction()
	aircraft.set_physics_process(not p)
	if not aircraft.is_crashed:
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
	combat.set_paused(p)
	weather.process_mode = Node.PROCESS_MODE_DISABLED if p else Node.PROCESS_MODE_INHERIT
	if radio != null:
		radio.process_mode = Node.PROCESS_MODE_DISABLED if p else Node.PROCESS_MODE_INHERIT
	audio.muted = p


func _unhandled_input(event: InputEvent) -> void:
	if state == State.LOADING:
		return
	if event is InputEventKey and event.pressed:
		if event.echo and event.keycode != KEY_BRACKETLEFT and event.keycode != KEY_BRACKETRIGHT:
			return
		match event.keycode:
			KEY_ESCAPE, KEY_H:
				_set_paused(not paused)
			KEY_ENTER, KEY_KP_ENTER:
				if state == State.READY:
					_start()
				else:
					_restart()
			KEY_R:
				if state == State.FLYING or state == State.CRASHED:
					_restart()
			KEY_W:
				if state == State.READY:
					_start()
			KEY_B:
				if not paused and (state == State.READY or state == State.FLYING):
					_start()
					combat.set_enabled(not combat.enabled)
					if combat.enabled:
						hud.popup("对战开始", "北岭机场有敌机升空", C_AMBER)
						if radio != null:
							radio.on_combat_started()
			KEY_TAB:
				if not paused and state == State.FLYING:
					combat.cycle_radar()
			KEY_X:
				if not paused and state == State.FLYING:
					combat.launch_pulse()
			KEY_C:
				if state == State.FLYING or state == State.READY:
					camera_rig.toggle_mode()
					_set_cockpit_view(camera_rig.mode == FlightCamera.Mode.COCKPIT)
			KEY_G:
				if not paused and (state == State.FLYING or state == State.READY):
					weather.cycle()
			KEY_L:
				if not paused and state == State.FLYING:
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
			elif state == State.READY and not flight_input.view_pointer_active:
				_start()


func _set_cockpit_view(in_cockpit: bool) -> void:
	_end_panel_interaction()
	_end_view_interaction()
	camera_rig.snap()
	cockpit.visible = in_cockpit
	model.hide_canopy = in_cockpit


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


func _operate_cockpit(action: StringName) -> void:
	match action:
		&"flaps":
			flight_input.cycle_flaps()
		&"assist":
			flight_input.set_assist(not flight_input.assist_enabled)
		&"lights":
			model.nav_lights_on = not model.nav_lights_on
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
	var p := aircraft.global_position
	var airport_label := _airport_at(p)
	if terrain.data.on_runway(p.x, p.z, 2.0):
		hud.runway_touchdown(sink, speed)
		if radio != null and not airport_label.is_empty():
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
		radio.on_liftoff()


func _on_crashed(reason: String) -> void:
	if state != State.FLYING:
		return
	crash_reason = reason
	state = State.CRASHED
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
