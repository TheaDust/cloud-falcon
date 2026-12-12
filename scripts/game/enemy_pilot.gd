extends Node
## 巡逻机。航线决策与气动控制独立更新。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const FlightInput := preload("res://scripts/aircraft/flight_input.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

enum Phase { TAKEOFF, PATROL, INTERCEPT, EVADE, RETURN, REPOSITION }

const PATROL_OFFSETS := [Vector2(-150, 3550), Vector2(-2200, 1850), Vector2(-500, -600)]
const DECISION_STEP := 0.125
const CLOSE_PASS_SECONDS := 5.0
const SEPARATION_SECONDS := 7.0

var aircraft: Aircraft
var player: Aircraft
var terrain: Node3D
var phase := Phase.TAKEOFF
var player_in_sight := false
var service_center := Vector3.ZERO

var _controller := FlightInput.new()
var _patrol_leg := 0
var _decision_time := 0.0
var _evasion_time := 0.0
var _evasion_cooldown := 0.0
var _evasion_heading := Vector3.FORWARD
var _close_chase := 0.0
var _separation_time := 0.0
var _separation_heading := Vector3.FORWARD
var _last_seen := Vector3.ZERO
var _memory := 0.0
var _direction := Vector3.RIGHT
var _launch_heading := Vector3.RIGHT
var _launch_origin := Vector3.ZERO
var _home: Dictionary


func _ready() -> void:
	_controller.aircraft = aircraft
	_controller.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(_controller)


func reset(airport: Dictionary) -> void:
	_home = airport
	var center: Vector2 = airport.center
	var service := center + Vector2(TerrainData.SUPPLY_OFFSET, 0.0).rotated(airport.angle)
	service_center = Vector3(service.x, airport.elevation, service.y)
	phase = Phase.TAKEOFF
	player_in_sight = false
	_patrol_leg = 0
	_decision_time = 0.0
	_evasion_time = 0.0
	_evasion_cooldown = 0.0
	_close_chase = 0.0
	_separation_time = 0.0
	_memory = 0.0
	_launch_heading = -aircraft.global_basis.z
	_launch_origin = aircraft.global_position
	_direction = _launch_heading
	_controller.reset_state()


func step(delta: float, needs_supply: bool, incoming_pulse: bool) -> void:
	_decision_time -= delta
	if _decision_time <= 0.0:
		_decision_time += DECISION_STEP
		_decide(needs_supply, incoming_pulse)
	_controller.steer_toward(_direction, delta)
	if phase == Phase.TAKEOFF and aircraft.on_ground:
		var cross_track := (aircraft.global_position - _launch_origin).dot(_launch_heading.cross(Vector3.UP))
		var nose := -aircraft.global_basis.z
		var yaw := angle_difference(atan2(nose.x, -nose.z), atan2(_launch_heading.x, -_launch_heading.z))
		aircraft.cmd_rudder = clampf(yaw * 2.2 - cross_track * 0.045, -0.8, 0.8)


func _decide(needs_supply: bool, incoming_pulse: bool) -> void:
	var p := aircraft.global_position
	var target := player.global_position
	var offset := target - p
	var distance := offset.length()
	var nose := -aircraft.global_basis.z
	if phase == Phase.TAKEOFF and (aircraft.on_ground or aircraft.agl < 65.0):
		aircraft.throttle = 1.0
		aircraft.flap_target = 0.5
		_direction = _launch_heading + Vector3.UP * (0.16 if aircraft.on_ground else 0.24)
		return

	aircraft.gear_target_down = false
	aircraft.flap_target = 0.0
	_evasion_cooldown = maxf(0.0, _evasion_cooldown - DECISION_STEP)
	_evasion_time = maxf(0.0, _evasion_time - DECISION_STEP)
	_separation_time = maxf(0.0, _separation_time - DECISION_STEP)
	player_in_sight = not player.on_ground and distance < 7400.0 and terrain.clear_fraction(p, target) == 1.0
	if player_in_sight:
		_last_seen = target
		_memory = 8.0
	else:
		_memory = maxf(0.0, _memory - DECISION_STEP)

	var tail_threat := player_in_sight and distance < 650.0 and nose.dot(offset.normalized()) < -0.65
	tail_threat = tail_threat and (-player.global_basis.z).dot(-offset.normalized()) > 0.80
	if _evasion_cooldown == 0.0 and (tail_threat or incoming_pulse):
		var turn := -1.0 if nose.cross(offset).y > 0.0 else 1.0
		_evasion_heading = Vector3(nose.x, 0.0, nose.z).normalized().rotated(Vector3.UP, turn * 1.45)
		_evasion_time = 3.2
		_evasion_cooldown = 8.0

	if phase == Phase.INTERCEPT and player_in_sight and distance < 650.0:
		_close_chase += DECISION_STEP
	else:
		_close_chase = maxf(0.0, _close_chase - DECISION_STEP * 2.0)
	if _close_chase >= CLOSE_PASS_SECONDS and _evasion_time == 0.0 and not needs_supply:
		var turn := -1.0 if nose.cross(offset).y > 0.0 else 1.0
		_separation_heading = Vector3(nose.x, 0.0, nose.z).normalized().rotated(Vector3.UP, turn * deg_to_rad(105.0))
		_separation_time = SEPARATION_SECONDS
		_close_chase = 0.0

	var goal: Vector3
	var minimum_clearance := 155.0
	var speed_target := 61.0
	if _evasion_time > 0.0:
		phase = Phase.EVADE
		goal = p + _evasion_heading * 550.0 + Vector3.UP * 40.0
		speed_target = 77.0
	elif needs_supply:
		phase = Phase.RETURN
		goal = service_center + Vector3.UP * 340.0
		speed_target = 72.0
	elif _separation_time > 0.0:
		phase = Phase.REPOSITION
		goal = p + _separation_heading * 650.0 + Vector3.UP * 48.0
		speed_target = 73.0
	elif player_in_sight or _memory > 0.0:
		phase = Phase.INTERCEPT
		goal = _last_seen
		if player_in_sight:
			# 远距离预测交汇位置；近距离收掉提前量，避免掠过目标。
			var lead := clampf((distance - 150.0) / 125.0, 0.0, 9.0)
			goal += player.linear_velocity * lead
			if distance > 600.0:
				goal.y += clampf((distance - 600.0) * 0.12, 0.0, 230.0)
		minimum_clearance = 85.0
		speed_target = clampf(player.airspeed + (distance - 190.0) * 0.08, 43.0, 77.0)
	else:
		phase = Phase.PATROL
		var center: Vector2 = _home.center
		var waypoint := center + (PATROL_OFFSETS[_patrol_leg] as Vector2).rotated(_home.angle)
		if Vector2(p.x, p.z).distance_to(waypoint) < 420.0:
			_patrol_leg = (_patrol_leg + 1) % PATROL_OFFSETS.size()
			waypoint = center + (PATROL_OFFSETS[_patrol_leg] as Vector2).rotated(_home.angle)
		goal = Vector3(waypoint.x, _home.elevation + 600.0, waypoint.y)

	aircraft.throttle = clampf(0.55 + (speed_target - aircraft.airspeed) * 0.062, 0.05, 1.0)
	var course := Vector3(goal.x - p.x, 0.0, goal.z - p.z).normalized()
	if course.is_zero_approx():
		course = Vector3(nose.x, 0.0, nose.z).normalized()
	var track := Vector3(aircraft.linear_velocity.x, 0.0, aircraft.linear_velocity.z).normalized()
	var climb_floor := _terrain_floor(p, track, clampf(aircraft.airspeed * 7.0, 245.0, 520.0), minimum_clearance)
	if climb_floor > p.y + 190.0:
		var left := track.rotated(Vector3.UP, 0.9)
		var right := track.rotated(Vector3.UP, -0.9)
		course = left if _terrain_floor(p, left, 500.0, minimum_clearance) < _terrain_floor(p, right, 500.0, minimum_clearance) else right
		aircraft.throttle = 1.0
	var clearance := _terrain_floor(p, course, 420.0, minimum_clearance)
	var desired_y := maxf(goal.y, maxf(climb_floor, clearance))
	var horizontal := clampf(Vector2(goal.x - p.x, goal.z - p.z).length() * 0.6, 140.0, 440.0)
	_direction = course + Vector3.UP * clampf((desired_y - p.y) / horizontal, -0.24, 0.28)


func _terrain_floor(at: Vector3, direction: Vector3, distance: float, clearance: float) -> float:
	var peak: float = maxf(terrain.surface_at(at.x, at.z), 0.0)
	for i in range(1, 9):
		var p := at + direction * (distance * i / 8.0)
		peak = maxf(peak, terrain.surface_at(p.x, p.z))
	return peak + clearance
