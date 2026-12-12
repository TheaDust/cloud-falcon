extends Node3D
## 对战回合、弹药、补给与雷达。飞行与碰撞由飞机和地形负责。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const AircraftModel := preload("res://scripts/aircraft/aircraft_model.gd")
const AircraftModelScene := preload("res://scenes/aircraft_model.tscn")
const WeaponModel := preload("res://scripts/aircraft/weapon_model.gd")
const EnemyPilot := preload("res://scripts/game/enemy_pilot.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const MeshBuilder := preload("res://scripts/util/mesh_builder.gd")

signal notice(title: String, detail: String, color: Color)
signal weapon_fired(guided: bool)
signal player_hit
signal enemy_destroyed(point: Vector3)
signal ground_impact(point: Vector3)
signal enemy_spotted(bearing_deg: int, distance_m: float)
signal enemy_retreating(airport_label: String)

const GUN_AMMO := 180
const PULSE_AMMO := 3
const GUN_RANGE := 760.0
const PULSE_RANGE := 2400.0
const LOCK_TIME := 0.85
const RADAR_INTERVAL := 0.16
const CLOSE_SCOPE_RANGE := 1200.0
const SERVICE_TIME := 3.0
const ENEMY_AMMO := 36
const COLORS := [Color("#90ebe0"), Color("#ff9d64")]
const PULSE_VISUAL_SCALE := Vector3(1.9, 1.9, 2.6)

var terrain: Node3D
var weather: Node
var player: Aircraft
var player_model: AircraftModel
var enemy: Aircraft
var pilot: EnemyPilot
var enabled := false
var weapons_enabled := false
var rounds := GUN_AMMO
var charges := PULSE_AMMO:
	set(value):
		charges = value
		player_model.guided_rounds = value
var kills := 0
var radar_range := 8000.0
var radar_contact := false
var close_scope := false
var contact_position := Vector3.ZERO
var lock_progress := 0.0
var hit_flash := 0.0
var damage_flash := 0.0
var service_progress := 0.0

var _enemy_rounds := ENEMY_AMMO
var _player_cooldown := 0.0
var _enemy_cooldown := 0.0
var _radar_clock := 0.0
var _respawn := 0.0
var enemy_airport := 1
var shared_runway := false
var _enemy_service := 0.0
var _returning := false
var _enemy_hit := false
var _enemy_model: AircraftModel
var _pulse: MeshInstance3D
var _pulse_trail: CPUParticles3D
var _pulse_direction := Vector3.FORWARD
var _pulse_life := 0.0
var _traces: Array[LightStreak] = []
var _trace_mesh: QuadMesh
var _enemy_trace_mat: ShaderMaterial
var _pause_velocity := Vector3.ZERO
var _pause_rotation_rate := Vector3.ZERO
var _spotted_reported := false
var _retreat_reported := false


func _ready() -> void:
	_trace_mesh = WeaponModel.light_streak()
	_enemy_trace_mat = _trace_mesh.material.duplicate() as ShaderMaterial
	_enemy_trace_mat.set_shader_parameter("tint", Color("#ff4924"))
	enemy = Aircraft.new()
	enemy.name = "EnemyAircraft"
	enemy.terrain = terrain
	add_child(enemy)
	enemy.crashed.connect(_on_enemy_crashed)
	_enemy_model = AircraftModelScene.instantiate() as AircraftModel
	_enemy_model.aircraft = enemy
	_enemy_model.paint_tint = Color("#72829b")
	_enemy_model.squadron_mark = "NR"
	_enemy_model.aircraft_number = "12"
	_enemy_model.has_guided_mounts = false
	enemy.add_child(_enemy_model)
	pilot = EnemyPilot.new()
	pilot.aircraft = enemy
	pilot.player = player
	pilot.terrain = terrain
	add_child(pilot)
	_pulse = MeshInstance3D.new()
	_pulse.name = "GuidedProjectile"
	_pulse.mesh = WeaponModel.guided_round()
	_pulse.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_pulse)
	var plume := MeshInstance3D.new()
	plume.mesh = _trace_mesh
	plume.scale = Vector3(0.25, 0.25, 1.35)
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.position.z = 0.56
	_pulse.add_child(plume)
	_pulse_trail = CPUParticles3D.new()
	_pulse_trail.name = "PulseTrail"
	_pulse_trail.emitting = false
	_pulse_trail.local_coords = false
	_pulse_trail.amount = 260
	_pulse_trail.lifetime = 1.65
	_pulse_trail.lifetime_randomness = 0.18
	_pulse_trail.angle_max = 360.0
	_pulse_trail.angular_velocity_min = -37.0
	_pulse_trail.angular_velocity_max = 37.0
	_pulse_trail.direction = Vector3(0, 0, 1)
	_pulse_trail.spread = 34.0
	_pulse_trail.initial_velocity_min = 0.5
	_pulse_trail.initial_velocity_max = 1.5
	_pulse_trail.gravity = Vector3(0, 0.6, 0)
	_pulse_trail.scale_amount_min = 5.5
	_pulse_trail.scale_amount_max = 8.5
	var pcurve := Curve.new()
	pcurve.add_point(Vector2(0.0, 0.24))
	pcurve.add_point(Vector2(0.14, 0.50))
	pcurve.add_point(Vector2(1.0, 1.0))
	_pulse_trail.scale_amount_curve = pcurve
	var pgrad := Gradient.new()
	pgrad.set_color(0, Color(1.0, 0.86, 0.64, 0.42))
	pgrad.add_point(0.08, Color(0.91, 0.94, 0.96, 0.32))
	pgrad.add_point(0.43, Color(0.73, 0.77, 0.80, 0.14))
	pgrad.set_color(1, Color(0.64, 0.68, 0.74, 0.0))
	_pulse_trail.color_ramp = pgrad
	_pulse_trail.mesh = _vapor_quad()
	_pulse_trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 尾烟留在世界里自行淡出，不随显示模型一同隐藏。
	add_child(_pulse_trail)
	player_model.guided_rounds = charges
	_reset_action()


static func _vapor_quad() -> QuadMesh:
	# 只生成一次柔边噪声贴图，各粒子随机旋转并受场景日照影响。
	const SIZE := 96
	var noise := FastNoiseLite.new()
	noise.frequency = 0.056
	noise.fractal_octaves = 4
	var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for y in SIZE:
		for x in SIZE:
			var r := (Vector2(x, y) + Vector2(0.5, 0.5)).distance_to(Vector2.ONE * SIZE * 0.5) / (SIZE * 0.5)
			var cloud := noise.get_noise_2d(x, y)
			var alpha := (1.0 - smoothstep(0.08, 0.88, r + 0.24 * cloud)) * clampf(0.65 - cloud, 0, 1)
			image.set_pixel(x, y, Color(1, 1, 1, alpha))
	image.generate_mipmaps()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(image)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
	mat.metallic_specular = 0.0
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = mat
	return quad


func _reset_action() -> void:
	enemy.hide()
	enemy.freeze = true
	enemy.set_physics_process(false)
	_pulse.hide()
	_pulse_trail.emitting = false
	_pulse_trail.hide()
	_pulse_life = 0.0
	_spotted_reported = false
	_retreat_reported = false
	for tracer in _traces:
		tracer.queue_free()
	_traces.clear()
	radar_contact = false
	close_scope = false
	lock_progress = 0.0
	hit_flash = 0.0
	damage_flash = 0.0
	service_progress = 0.0


func set_enabled(active: bool) -> void:
	enabled = active
	weapons_enabled = active
	_reset_action()
	if active:
		_spawn_enemy()


func reset_round(active: bool) -> void:
	rounds = GUN_AMMO
	charges = PULSE_AMMO
	kills = 0
	_player_cooldown = 0.0
	set_enabled(active)
	weapons_enabled = true


func _spawn_enemy() -> void:
	var start: Transform3D = terrain.runway_spawn(enemy_airport, Aircraft.REST_HEIGHT, 140.0 if shared_runway else 0.0)
	enemy.wind_velocity = weather.wind_at(start.origin, 2.0)
	enemy.reset_to(start)
	enemy.show()
	enemy.set_physics_process(true)
	_enemy_rounds = ENEMY_AMMO
	_enemy_cooldown = 0.0
	_enemy_service = 0.0
	_returning = false
	_enemy_hit = false
	_spotted_reported = false
	_retreat_reported = false
	_radar_clock = 0.0
	_respawn = 0.0
	pilot.reset(TerrainData.AIRPORTS[enemy_airport])


func set_paused(paused: bool) -> void:
	if enabled and not enemy.is_crashed and enemy.visible:
		# 冻结刚体时保留线速度和角速度，解除暂停后继续当前机动。
		if paused:
			_pause_velocity = enemy.linear_velocity
			_pause_rotation_rate = enemy.angular_velocity
		enemy.set_physics_process(not paused)
		enemy.freeze = paused
		if not paused:
			enemy.linear_velocity = _pause_velocity
			enemy.angular_velocity = _pause_rotation_rate


func finish_round() -> void:
	weapons_enabled = false
	_reset_action()


func cycle_radar() -> void:
	radar_range = 4000.0 if radar_range == 8000.0 else 8000.0
	_radar_clock = 0.0
	if radar_contact and Vector2(contact_position.x - player.global_position.x, contact_position.z - player.global_position.z).length() > radar_range:
		radar_contact = false


func step(delta: float, trigger: bool) -> void:
	if not weapons_enabled:
		return
	hit_flash = maxf(0.0, hit_flash - delta)
	damage_flash = maxf(0.0, damage_flash - delta)
	_player_cooldown = maxf(0.0, _player_cooldown - delta)
	_step_traces(delta)
	_step_player_service(delta)
	if trigger and not player.on_ground and rounds > 0 and _player_cooldown == 0.0:
		rounds -= 1
		_player_cooldown = 0.095
		weapon_fired.emit(false)
		_shoot(player, enemy if enabled else null, true)
	if not enabled:
		_step_pulse(delta)
		return
	if enemy.is_crashed:
		_respawn -= delta
		if _respawn <= 14.0:
			enemy.hide()
		if _respawn <= 0.0:
			_spawn_enemy()
		return
	enemy.wind_velocity = weather.wind_at(enemy.global_position, enemy.agl)
	enemy.runway_wetness = weather.runway_wetness_at(enemy.global_position)
	_step_radar(delta)
	var incoming := _pulse_life > 0.0 and _pulse.global_position.distance_squared_to(enemy.global_position) < 520.0 * 520.0
	pilot.step(delta, _returning, incoming)
	_step_enemy_service(delta)
	_step_pulse(delta)
	_enemy_cooldown = maxf(0.0, _enemy_cooldown - delta)
	if pilot.phase == EnemyPilot.Phase.INTERCEPT and pilot.player_in_sight and _enemy_rounds > 0 and _enemy_cooldown == 0.0:
		var offset := player.global_position - enemy.global_position
		if offset.length_squared() < 630.0 * 630.0 and (-enemy.global_basis.z).dot(offset.normalized()) > 0.996:
			_enemy_rounds -= 1
			_enemy_cooldown = 0.23
			_shoot(enemy, player, false)


func _step_radar(delta: float) -> void:
	_radar_clock -= delta
	if _radar_clock > 0.0:
		return
	_radar_clock += RADAR_INTERVAL
	var p := player.global_position
	var target := enemy.global_position
	var offset := target - p
	var planar_range := Vector2(offset.x, offset.z).length()
	radar_contact = planar_range < radar_range and terrain.clear_fraction(p, target) == 1.0
	var zoom_threshold := 1120.0 if close_scope else 900.0
	close_scope = radar_contact and planar_range < zoom_threshold
	if radar_contact:
		contact_position = target
		if not _spotted_reported:
			_spotted_reported = true
			var bearing := posmod(roundi(rad_to_deg(atan2(offset.x, -offset.z))), 360)
			enemy_spotted.emit(bearing, planar_range)
	var tracking := radar_contact and not player.on_ground and not enemy.on_ground
	tracking = tracking and offset.length_squared() < PULSE_RANGE * PULSE_RANGE and (-player.global_basis.z).dot(offset.normalized()) > 0.95
	lock_progress = minf(LOCK_TIME, lock_progress + RADAR_INTERVAL) if tracking else 0.0


func launch_pulse() -> void:
	if not weapons_enabled or player.on_ground:
		return
	if charges == 0 or _pulse_life > 0.0 or (enabled and lock_progress < LOCK_TIME):
		var label := "导引弹" if enabled else "练习弹"
		var detail := "将机头对准雷达目标，持续锁定"
		if charges == 0:
			detail = label + "耗尽"
		elif _pulse_life > 0.0:
			detail = label + "飞行中"
		notice.emit(label, detail, COLORS[1])
		return
	var origin := player.global_position
	if enabled:
		var offset := enemy.global_position - origin
		if enemy.is_crashed or enemy.on_ground or offset.length() > PULSE_RANGE or (-player.global_basis.z).dot(offset.normalized()) <= 0.95 or terrain.clear_fraction(origin, enemy.global_position) < 1.0:
			lock_progress = 0.0
			return
	charges -= 1
	lock_progress = 0.0
	_pulse_direction = -player.global_basis.z
	_pulse_life = 9.0
	_pulse.global_transform = Transform3D(_facing(_pulse_direction).scaled_local(PULSE_VISUAL_SCALE), origin + _pulse_direction * 4.0)
	_pulse.show()
	_pulse_trail.show()
	_update_trail_transform()
	_pulse_trail.reset_physics_interpolation()
	_pulse_trail.restart()
	_pulse_trail.emitting = true
	weapon_fired.emit(true)


func _step_pulse(delta: float) -> void:
	if _pulse_life <= 0.0:
		return
	var from := _pulse.global_position
	if enabled:
		var wanted := (enemy.global_position - from).normalized()
		var angle := _pulse_direction.angle_to(wanted)
		if angle > 0.001:
			_pulse_direction = _pulse_direction.slerp(wanted, minf(1.0, delta * 0.9 / angle)).normalized()
	var to := from + _pulse_direction * 315.0 * delta
	var clear: float = terrain.clear_fraction(from, to)
	_pulse_life -= delta
	if enabled and _segment_hits(from, from.lerp(to, clear), enemy.global_position, 9.0):
		_damage(enemy, true, true)
		_pulse_life = 0.0
	elif clear < 1.0:
		_pulse_life = 0.0
		ground_impact.emit(from.lerp(to, clear))
	_pulse.global_transform = Transform3D(_facing(_pulse_direction).scaled_local(PULSE_VISUAL_SCALE), to)
	_pulse.visible = _pulse_life > 0.0
	_update_trail_transform()
	_pulse_trail.emitting = _pulse.visible


func _update_trail_transform() -> void:
	_pulse_trail.global_transform = Transform3D(_pulse.global_basis.orthonormalized(), _pulse.to_global(Vector3.BACK * 1.1))


func _shoot(source: Aircraft, target: Aircraft, friendly: bool) -> void:
	if friendly and player_model != null:
		player_model.flash_guns()
	elif not friendly and _enemy_model != null:
		_enemy_model.flash_guns()
	var direction := -source.global_basis.z
	var start := source.global_position + direction * 4.0
	var end := start + direction * GUN_RANGE
	var clear: float = terrain.clear_fraction(start, end)
	end = start.lerp(end, clear)
	var aim_radius := 13.0 if friendly else 8.0
	if target != null and not target.is_crashed and not target.on_ground and (target.global_position - start).dot(direction) > 0.0 and _segment_hits(start, end, target.global_position, aim_radius):
		end = Geometry3D.get_closest_point_to_segment(target.global_position, start, end)
		_damage(target, friendly, false)
	if not player.is_crashed and start.distance_squared_to(end) > 1.0:
		for mount: Vector3 in AircraftModel.GUN_MOUNTS:
			_trace(source.to_global(mount + WeaponModel.GUN_MUZZLE), end, 0 if friendly else 1)


static func _segment_hits(from: Vector3, to: Vector3, target: Vector3, radius: float) -> bool:
	return Geometry3D.get_closest_point_to_segment(target, from, to).distance_squared_to(target) < radius * radius


func _damage(target: Aircraft, friendly: bool, guided: bool) -> void:
	if friendly:
		_enemy_hit = true
		hit_flash = 0.3
		target.apply_damage(0.64 if guided else 0.20, 0.38 if guided else 0.09, 0.30 if guided else 0.06, "敌机被击落")
	else:
		if damage_flash == 0.0:
			player_hit.emit()
		damage_flash = 0.85
		target.apply_damage(0.11, 0.07, 0.055, "被敌机击落")


class LightStreak extends MeshInstance3D:
	const DURATION := 0.18
	var start: Vector3
	var end: Vector3
	var age := 0.0
	var initial_length: float


func _trace(from: Vector3, to: Vector3, side: int) -> void:
	var tracer := LightStreak.new()
	tracer.mesh = _trace_mesh
	if side == 1:
		tracer.material_override = _enemy_trace_mat
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(tracer)
	# 在已有的视觉线段上播放短促的曳光动画，不参与命中判定。
	var length := minf(12.0, from.distance_to(to) * 0.22)
	tracer.initial_length = length
	var axis := (to - from).normalized()
	tracer.start = from + axis * length
	tracer.end = to
	tracer.global_transform = Transform3D(_facing(axis).scaled_local(Vector3(0.095, 0.095, length)), tracer.start)
	tracer.reset_physics_interpolation()
	_traces.append(tracer)


static func _facing(direction: Vector3) -> Basis:
	return Basis.looking_at(direction, Vector3.RIGHT if absf(direction.y) > 0.99 else Vector3.UP)


func _step_traces(delta: float) -> void:
	for i in range(_traces.size() - 1, -1, -1):
		var tracer := _traces[i]
		tracer.age += delta
		if tracer.age >= LightStreak.DURATION:
			tracer.queue_free()
			_traces.remove_at(i)
		else:
			var phase := tracer.age / LightStreak.DURATION
			tracer.global_position = tracer.start.lerp(tracer.end, phase)
			# 余辉从已划过的线段逐渐收短，避免追尾视角下骤然缩成一个点。
			var swept := tracer.start.distance_to(tracer.global_position)
			tracer.scale.z = tracer.initial_length + swept * (1.0 - phase * phase)
			tracer.transparency = smoothstep(0.55, 1.0, phase)


func _step_player_service(delta: float) -> void:
	if rounds == GUN_AMMO and charges == PULSE_AMMO and player.integrity == 1.0:
		return
	var stopped := player.on_ground and player.linear_velocity.length_squared() < 9.0 and player.throttle < 0.08
	var p := player.global_position
	var inside := false
	if stopped:
		if enabled:
			var spot := TerrainData.supply_center(TerrainData.RUNWAY_CENTER)
			inside = absf(p.x - spot.x) < TerrainData.SUPPLY_HALF_LENGTH and absf(p.z - spot.y) < TerrainData.RUNWAY_WIDTH * 0.5 - 4.0
		else:
			inside = terrain.data.on_runway(p.x, p.z)
	service_progress = service_progress + delta if inside else 0.0
	if service_progress >= SERVICE_TIME:
		service_progress = 0.0
		player.repair()
		rounds = GUN_AMMO
		charges = PULSE_AMMO
		notice.emit("补给完成", "已修复机体并补满弹药", COLORS[0])


func _step_enemy_service(delta: float) -> void:
	var was_returning := _returning
	_returning = _returning or _enemy_rounds <= 4 or enemy.integrity < 0.50
	if _returning and not was_returning and not _retreat_reported:
		_retreat_reported = true
		enemy_retreating.emit(TerrainData.AIRPORTS[enemy_airport].label)
	if not _returning:
		return
	var offset := enemy.global_position - pilot.service_center
	var inside := Vector2(offset.x, offset.z).length_squared() < TerrainData.NORTH_SUPPLY_RADIUS ** 2
	inside = inside and offset.y > 75.0 and offset.y < 850.0
	_enemy_service = _enemy_service + delta if inside else 0.0
	if _enemy_service >= SERVICE_TIME:
		_enemy_service = 0.0
		_returning = false
		enemy.repair()
		_enemy_rounds = ENEMY_AMMO
		_enemy_hit = false


func _on_enemy_crashed(reason: String) -> void:
	_respawn = 15.0
	enemy_destroyed.emit(enemy.global_position)
	radar_contact = false
	close_scope = false
	lock_progress = 0.0
	_pulse_life = 0.0
	_pulse.hide()
	_pulse_trail.emitting = false
	if _enemy_hit:
		kills += 1
	var details := "%s机场将在 15 秒后派出下一架" % TerrainData.AIRPORTS[enemy_airport].label if _enemy_hit else reason
	notice.emit("敌机被击落" if _enemy_hit else "敌机坠毁", details, COLORS[0])
