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
signal enemy_spotted(bearing_deg: int, distance_m: float)
signal enemy_retreating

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
var _enemy_service := 0.0
var _returning := false
var _enemy_hit := false
var _enemy_model: AircraftModel
var _pulse: MeshInstance3D
var _pulse_trail: CPUParticles3D
var _pulse_direction := Vector3.FORWARD
var _pulse_life := 0.0
var _traces: Array[MeshInstance3D] = []
var _trace_mesh := BoxMesh.new()
var _trace_mats: Array[StandardMaterial3D] = []
var _pause_velocity := Vector3.ZERO
var _pause_rotation_rate := Vector3.ZERO
var _spotted_reported := false
var _retreat_reported := false


func _ready() -> void:
	_trace_mesh.size = Vector3.ONE
	for color: Color in COLORS:
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = color
		_trace_mats.append(material)
	enemy = Aircraft.new()
	enemy.name = "NorthAircraft"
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
	var cone := CylinderMesh.new()
	cone.top_radius = 0.060
	cone.bottom_radius = 0.004
	cone.height = 0.95
	cone.radial_segments = 12
	plume.mesh = cone
	plume.material_override = _trace_mats[0]
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.position.z = 1.02
	plume.rotation.x = -PI * 0.5
	_pulse.add_child(plume)
	_pulse_trail = CPUParticles3D.new()
	_pulse_trail.name = "PulseTrail"
	_pulse_trail.emitting = false
	_pulse_trail.local_coords = false
	_pulse_trail.amount = 90
	_pulse_trail.lifetime = 1.4
	_pulse_trail.direction = Vector3(0, 0, 1)
	_pulse_trail.spread = 4.0
	_pulse_trail.initial_velocity_min = 0.5
	_pulse_trail.initial_velocity_max = 1.5
	_pulse_trail.gravity = Vector3(0, 0.6, 0)
	_pulse_trail.scale_amount_min = 0.85
	_pulse_trail.scale_amount_max = 1.65
	var pcurve := Curve.new()
	pcurve.add_point(Vector2(0.0, 0.35))
	pcurve.add_point(Vector2(1.0, 1.15))
	_pulse_trail.scale_amount_curve = pcurve
	var pgrad := Gradient.new()
	pgrad.set_color(0, Color(0.95, 0.97, 0.99, 0.65))
	pgrad.set_color(1, Color(0.85, 0.90, 0.95, 0.0))
	_pulse_trail.color_ramp = pgrad
	_pulse_trail.mesh = MeshBuilder.soft_quad()
	_pulse_trail.material_override = MeshBuilder.soft_material()
	_pulse_trail.position = Vector3(0.0, 0.0, 1.1)
	_pulse_trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pulse.add_child(_pulse_trail)
	player_model.guided_rounds = charges
	_reset_action()


func _reset_action() -> void:
	enemy.hide()
	enemy.freeze = true
	enemy.set_physics_process(false)
	_pulse.hide()
	_pulse_trail.emitting = false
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
	_reset_action()
	if active:
		_spawn_enemy()


func reset_round() -> void:
	rounds = GUN_AMMO
	charges = PULSE_AMMO
	kills = 0
	_player_cooldown = 0.0
	set_enabled(enabled)


func _spawn_enemy() -> void:
	var base := TerrainData.NORTH_RUNWAY_CENTER
	var x := base.x - TerrainData.RUNWAY_LENGTH * 0.5 + 90.0
	var p := Vector3(x, terrain.surface_at(x, base.y) + Aircraft.REST_HEIGHT, base.y)
	enemy.wind_velocity = weather.wind_at(p, 2.0)
	enemy.reset_to(Transform3D(Basis.looking_at(Vector3.RIGHT), p))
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
	pilot.reset()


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
	_reset_action()


func cycle_radar() -> void:
	radar_range = 4000.0 if radar_range == 8000.0 else 8000.0
	_radar_clock = 0.0
	if radar_contact and Vector2(contact_position.x - player.global_position.x, contact_position.z - player.global_position.z).length() > radar_range:
		radar_contact = false


func step(delta: float, trigger: bool) -> void:
	hit_flash = maxf(0.0, hit_flash - delta)
	damage_flash = maxf(0.0, damage_flash - delta)
	_player_cooldown = maxf(0.0, _player_cooldown - delta)
	_step_traces(delta)
	_step_player_service(delta)
	if not enabled:
		return
	if trigger and not player.on_ground and rounds > 0 and _player_cooldown == 0.0:
		rounds -= 1
		_player_cooldown = 0.095
		weapon_fired.emit(false)
		_shoot(player, enemy, true)
	if enemy.is_crashed:
		_respawn -= delta
		if _respawn <= 14.0:
			enemy.hide()
		if _respawn <= 0.0:
			_spawn_enemy()
		return
	enemy.wind_velocity = weather.wind_at(enemy.global_position, enemy.agl)
	enemy.runway_wetness = weather.runway_wetness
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
	if not enabled or player.on_ground:
		return
	if charges == 0 or _pulse_life > 0.0 or lock_progress < LOCK_TIME:
		var detail := "将机头对准雷达目标，持续锁定"
		if charges == 0:
			detail = "导引弹耗尽"
		elif _pulse_life > 0.0:
			detail = "导引弹飞行中"
		notice.emit("导引弹", detail, COLORS[1])
		return
	var origin := player.global_position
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
	_pulse_trail.reset_physics_interpolation()
	_pulse_trail.restart()
	_pulse_trail.emitting = true
	weapon_fired.emit(true)


func _step_pulse(delta: float) -> void:
	if _pulse_life <= 0.0:
		return
	var from := _pulse.global_position
	var wanted := (enemy.global_position - from).normalized()
	var angle := _pulse_direction.angle_to(wanted)
	if angle > 0.001:
		_pulse_direction = _pulse_direction.slerp(wanted, minf(1.0, delta * 0.9 / angle)).normalized()
	var to := from + _pulse_direction * 315.0 * delta
	var clear: float = terrain.clear_fraction(from, to)
	_pulse_life -= delta
	if _segment_hits(from, from.lerp(to, clear), enemy.global_position, 9.0):
		_damage(enemy, true, true)
		_pulse_life = 0.0
	elif clear < 1.0:
		_pulse_life = 0.0
	_pulse.global_transform = Transform3D(_facing(_pulse_direction).scaled_local(PULSE_VISUAL_SCALE), to)
	_pulse.visible = _pulse_life > 0.0
	_pulse_trail.emitting = _pulse.visible


func _shoot(source: Aircraft, target: Aircraft, friendly: bool) -> void:
	if friendly and player_model != null:
		player_model.flash_guns(COLORS[0])
	elif not friendly and _enemy_model != null:
		_enemy_model.flash_guns(COLORS[1])
	var direction := -source.global_basis.z
	var start := source.global_position + direction * 4.0
	var end := start + direction * GUN_RANGE
	var clear: float = terrain.clear_fraction(start, end)
	end = start.lerp(end, clear)
	var aim_radius := 13.0 if friendly else 8.0
	if not target.is_crashed and not target.on_ground and (target.global_position - start).dot(direction) > 0.0 and _segment_hits(start, end, target.global_position, aim_radius):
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


func _trace(from: Vector3, to: Vector3, side: int) -> void:
	var tracer := MeshInstance3D.new()
	tracer.mesh = _trace_mesh
	tracer.material_override = _trace_mats[side]
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tracer.set_meta("remaining", 0.035)
	add_child(tracer)
	tracer.global_transform = Transform3D(_facing((to - from).normalized()).scaled_local(Vector3(0.11, 0.11, from.distance_to(to))), from.lerp(to, 0.5))
	_traces.append(tracer)


static func _facing(direction: Vector3) -> Basis:
	return Basis.looking_at(direction, Vector3.RIGHT if absf(direction.y) > 0.99 else Vector3.UP)


func _step_traces(delta: float) -> void:
	for i in range(_traces.size() - 1, -1, -1):
		var tracer := _traces[i]
		var remaining: float = tracer.get_meta("remaining") - delta
		if remaining <= 0.0:
			tracer.queue_free()
			_traces.remove_at(i)
		else:
			tracer.set_meta("remaining", remaining)


func _step_player_service(delta: float) -> void:
	if rounds == GUN_AMMO and charges == PULSE_AMMO and player.integrity == 1.0:
		return
	var spot := TerrainData.supply_center(TerrainData.RUNWAY_CENTER)
	var p := player.global_position
	var stopped := player.on_ground and player.linear_velocity.length_squared() < 9.0 and player.throttle < 0.08
	var inside := absf(p.x - spot.x) < TerrainData.SUPPLY_HALF_LENGTH and absf(p.z - spot.y) < TerrainData.RUNWAY_WIDTH * 0.5 - 4.0
	service_progress = service_progress + delta if stopped and inside else 0.0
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
		enemy_retreating.emit()
	if not _returning:
		return
	var spot := TerrainData.supply_center(TerrainData.NORTH_RUNWAY_CENTER)
	var p := enemy.global_position
	var inside := Vector2(p.x, p.z).distance_squared_to(spot) < TerrainData.NORTH_SUPPLY_RADIUS ** 2
	inside = inside and p.y > TerrainData.NORTH_RUNWAY_ELEV + 75.0 and p.y < TerrainData.NORTH_RUNWAY_ELEV + 850.0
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
	notice.emit("敌机被击落" if _enemy_hit else "敌机坠毁", "北岭机场将在 15 秒后派出下一架" if _enemy_hit else reason, COLORS[0])
