extends Node3D
## 岩隼的双靶任务和自由训练共用任务系统舱与弹体。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Terrain := preload("res://scripts/terrain/terrain.gd")
const TrainingPayload := preload("res://scenes/training_payload.tscn")
const START_X := -5200.0
const ENTRY_X := -5010.0
const EXIT_X := -3490.0
const ROUTE_Z := 4100.0
const ROUTE_SPEED := 67.0
const PAYLOAD := 20
const PRACTICE_CLEARANCE := 60.0
const SERVICE_TIME := 3.0
## 训练弹使用关卡设定的落点和动画时长。
const RELEASE_REACH := 300.0
const FALL_TIME_AT_TRAINING_HEIGHT := 6.0
const TRAINING_HEIGHT := 185.0
const MIN_FALL_TIME := 3.4
const PATH_STEPS := 36
const TARGET_POINTS := [Vector2(-4290.0, ROUTE_Z - 6.0), Vector2(-3860.0, ROUTE_Z + 6.0)]
const TARGET_NAMES := ["一号靶楼", "二号靶楼"]

signal impact(point: Vector3, hit: bool, finished: bool)
signal resupplied

class FallingPayload:
	var model: Node3D
	var path: PackedVector3Array
	var elapsed := 0.0
	var fall_time: float
	var release_heading: Vector3

var aircraft: Aircraft
var terrain: Terrain
var active := false
var practice := false
var in_station := false
var ammo := PAYLOAD
var hits := 0
var altitude := 0.0
var service_progress := 0.0
var target_positions: Array[Vector3] = []
var _buildings: Array[Node3D] = []
var _rubble: Array[Node3D] = []
var _payloads: Array[FallingPayload] = []
var _practice_velocity := Vector3.ZERO


func _ready() -> void:
	var wall := _material(Color("#8c9c9c"))
	var roof := _material(Color("#c17b49"))
	var frame := _material(Color("#3a4c54"))
	var pale := _material(Color("#d5c4a5"))
	for index in TARGET_POINTS.size():
		var point: Vector2 = TARGET_POINTS[index]
		var ground := Vector3(point.x, terrain.surface_at(point.x, point.y), point.y)
		target_positions.append(ground)
		var building := Node3D.new()
		building.position = ground
		add_child(building)
		_buildings.append(building)
		_box(building, Vector3(36, 3, 27), Vector3(0, -1, 0), frame)
		_box(building, Vector3(33, 12, 22), Vector3(0, 5, 0), wall)
		_box(building, Vector3(35, 2, 24), Vector3(0, 12, 0), roof)
		_box(building, Vector3(9, 1, 21), Vector3(0, 13, 0), pale)
		for x: float in [-10.0, 0.0, 10.0]:
			_box(building, Vector3(6, 4, 0.4), Vector3(x, 6, 11), frame)
		var debris := Node3D.new()
		debris.position = ground
		add_child(debris)
		_rubble.append(debris)
		_box(debris, Vector3(34, 3, 26), Vector3(0, -1, 0), frame)
		for piece: int in 7:
			var offset := Vector3(float(piece % 3 - 1) * 9.0, 1.0, float(piece / 3 - 1) * 6.0)
			var block := _box(debris, Vector3(9, 2.5, 6.8), offset, roof if piece % 2 == 0 else wall)
			block.rotation = Vector3(0.13 * piece, 0.44 * piece, -0.09 * piece)

	deactivate()


func begin(runway: Transform3D, airborne: bool) -> void:
	active = true
	show()
	ammo = PAYLOAD
	hits = 0
	service_progress = 0.0
	_clear_payloads()
	for index in _buildings.size():
		_buildings[index].visible = not practice
		_rubble[index].hide()
	if practice:
		aircraft.reset_to(runway)
		return
	altitude = 0.0
	for x in range(int(START_X), int(EXIT_X) + 1, 32):
		for z: float in [ROUTE_Z - 95.0, ROUTE_Z, ROUTE_Z + 95.0]:
			altitude = maxf(altitude, terrain.surface_at(x, z))
	altitude += 184.0
	if not airborne:
		aircraft.reset_to(runway)
		return
	var heading := Basis(Vector3.UP, -PI * 0.5)
	aircraft.reset_to(Transform3D(heading, Vector3(START_X, altitude, ROUTE_Z)), ROUTE_SPEED)
	aircraft.on_ground = false
	aircraft.agl = altitude - terrain.surface_at(START_X, ROUTE_Z)
	aircraft.gear_target_down = false
	aircraft.gear_extension = 0.0
	aircraft.parking_brake = false
	aircraft.throttle = 0.68
	aircraft.engine_power = aircraft.throttle


func deactivate() -> void:
	active = false
	_clear_payloads()
	hide()


func _clear_payloads() -> void:
	for payload in _payloads:
		payload.model.hide()
		payload.model.queue_free()
	_payloads.clear()


func can_board() -> bool:
	if not active or aircraft.on_ground:
		return false
	if practice:
		var velocity := aircraft.linear_velocity
		return aircraft.agl >= PRACTICE_CLEARANCE and Vector2(velocity.x, velocity.z).length() >= aircraft.stall_speed()
	var pos := aircraft.global_position
	return (
		pos.x >= ENTRY_X and pos.x < EXIT_X
		and absf(pos.z - ROUTE_Z) < 95.0 and absf(pos.y - altitude) < 85.0
		and (-aircraft.global_basis.z).dot(Vector3.RIGHT) > 0.55
	)


func board() -> void:
	if practice:
		var velocity := aircraft.linear_velocity
		_practice_velocity = Vector3(velocity.x, 0.0, velocity.z)
	in_station = true
	aircraft.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	aircraft.freeze = true
	aircraft.set_physics_process(false)


func leave() -> void:
	in_station = false
	aircraft.freeze = false
	aircraft.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	aircraft.set_physics_process(true)
	aircraft.linear_velocity = _practice_velocity if practice else Vector3.RIGHT * ROUTE_SPEED
	aircraft.angular_velocity = Vector3.ZERO
	aircraft.cmd_elevator = 0.0
	aircraft.cmd_aileron = 0.0
	aircraft.cmd_rudder = 0.0
	aircraft.brake_input = 0.0


func step(delta: float) -> bool:
	_advance_payloads(delta)
	if practice:
		_step_practice_service(delta)
		return in_station and _follow_practice_course(delta)
	if in_station:
		var flight := aircraft.global_transform
		flight.origin.x = minf(flight.origin.x + ROUTE_SPEED * delta, EXIT_X)
		flight.origin.y = move_toward(flight.origin.y, altitude, 32.0 * delta)
		flight.origin.z = move_toward(flight.origin.z, ROUTE_Z, 36.0 * delta)
		flight.basis = flight.basis.slerp(Basis(Vector3.UP, -PI * 0.5), minf(1.0, 2.5 * delta))
		aircraft.global_transform = flight
		aircraft.agl = flight.origin.y - terrain.surface_at(flight.origin.x, flight.origin.z)
	return in_station and aircraft.global_position.x >= EXIT_X


func _follow_practice_course(delta: float) -> bool:
	var flight := aircraft.global_transform
	var next := flight.origin + _practice_velocity * delta
	var clearance := next.y - terrain.surface_at(next.x, next.z)
	if clearance < PRACTICE_CLEARANCE:
		return true
	flight.origin = next
	flight.basis = flight.basis.slerp(Basis.looking_at(_practice_velocity), minf(1.0, 2.5 * delta))
	aircraft.global_transform = flight
	aircraft.agl = clearance
	return false


func _step_practice_service(delta: float) -> void:
	var point := aircraft.global_position
	var stopped := aircraft.on_ground and aircraft.linear_velocity.length_squared() < 9.0 and aircraft.throttle < 0.08
	var ready := ammo < PAYLOAD and stopped and not payload_in_flight() and terrain.data.on_runway(point.x, point.z)
	service_progress = service_progress + delta if ready else 0.0
	if service_progress >= SERVICE_TIME:
		ammo = PAYLOAD
		service_progress = 0.0
		resupplied.emit()


func aim_on_terrain(origin: Vector3, direction: Vector3, distance: float) -> Vector3:
	var above := origin
	for step_index in range(1, 161):
		var point := origin + direction * (distance * step_index / 160.0)
		if point.y <= _surface(point):
			return _surface_contact(above, point)
		above = point
	return Vector3.INF


func preview_release(pose: Transform3D, aim := Vector3.INF) -> PackedVector3Array:
	var start := pose * Vector3(0.0, -0.94, 0.3)
	var forward := -pose.basis.z
	forward = Vector3(forward.x, 0.0, forward.z).normalized()
	var end := aim
	if end == Vector3.INF:
		end = start + forward * RELEASE_REACH
		end.y = terrain.surface_at(end.x, end.z)
	end.y -= 0.35
	# 屏幕选点使用训练关卡的动画曲线，起点仍朝向飞机前方。
	var reach := Vector2(end.x - start.x, end.z - start.z).length()
	var lead := start + forward * reach * 0.5
	var path := PackedVector3Array([start])
	for index in range(1, PATH_STEPS + 1):
		var progress := float(index) / PATH_STEPS
		var point := start.lerp(lead, progress).lerp(lead.lerp(end, progress), progress)
		point.y = lerpf(start.y, end.y, progress * progress)
		if point.y <= _surface(point):
			# 在最后一小段细化触点，瞄准屏和弹体共用该路径。
			path.append(_surface_contact(path[-1], point))
			break
		path.append(point)
	return path


func _surface_contact(above: Vector3, below: Vector3) -> Vector3:
	for _iteration in 10:
		var point := above.lerp(below, 0.5)
		if point.y > _surface(point):
			above = point
		else:
			below = point
	below.y = _surface(below)
	return below


func _surface(point: Vector3) -> float:
	for index in target_positions.size():
		var offset := point - target_positions[index]
		if _buildings[index].visible and absf(offset.x) <= 17.5 and absf(offset.z) <= 12.0:
			return target_positions[index].y + 13.0
	return terrain.surface_at(point.x, point.z)


func drop(preview: PackedVector3Array) -> void:
	if not in_station or ammo == 0 or hits == TARGET_POINTS.size() or preview.size() < 2:
		return
	ammo -= 1
	var payload := FallingPayload.new()
	payload.model = TrainingPayload.instantiate()
	payload.path = preview
	var height := maxf(0.0, preview[0].y - preview[-1].y)
	payload.fall_time = maxf(MIN_FALL_TIME, FALL_TIME_AT_TRAINING_HEIGHT * sqrt(height / TRAINING_HEIGHT))
	var forward := -aircraft.get_global_transform_interpolated().basis.z
	payload.release_heading = Vector3(forward.x, 0, forward.z).normalized()
	add_child(payload.model)
	_place_payload(payload, 0, 0.0)
	payload.model.reset_physics_interpolation()
	payload.model.show()
	_payloads.append(payload)


func _advance_payloads(delta: float) -> void:
	var index := 0
	while index < _payloads.size():
		var payload := _payloads[index]
		payload.elapsed += delta
		if payload.elapsed >= payload.fall_time:
			payload.model.hide()
			payload.model.queue_free()
			_payloads.remove_at(index)
			_resolve_impact(payload.path[-1])
		else:
			var slice := payload.elapsed / payload.fall_time * (payload.path.size() - 1)
			var path_index := mini(floori(slice), payload.path.size() - 2)
			_place_payload(payload, path_index, slice - path_index)
			index += 1


func _place_payload(payload: FallingPayload, index: int, weight: float) -> void:
	var path := payload.path
	var from := path[index]
	var to := path[index + 1]
	var entry := payload.release_heading if index == 0 else (to - path[index - 1]).normalized()
	var exit := (path[mini(index + 2, path.size() - 1)] - from).normalized()
	var direction := entry.slerp(exit, weight)
	payload.model.global_transform = Transform3D(Basis.looking_at(direction, Vector3.RIGHT if absf(direction.y) > 0.99 else Vector3.UP), from.lerp(to, weight))


func payload_in_flight() -> bool:
	return not _payloads.is_empty()


func payload_positions() -> PackedVector3Array:
	var positions := PackedVector3Array()
	for payload in _payloads:
		positions.append(payload.model.get_global_transform_interpolated().origin)
	return positions


func _resolve_impact(point: Vector3) -> void:
	point.y = _surface(point)
	if practice:
		impact.emit(point, false, false)
		return
	var hit := false
	for index in target_positions.size():
		var offset := point - target_positions[index]
		if _buildings[index].visible and absf(offset.x) <= 25.0 and absf(offset.z) <= 20.0:
			_buildings[index].hide()
			_rubble[index].show()
			hits += 1
			hit = true
			break
	var success := hit and hits == TARGET_POINTS.size()
	var exhausted := hits < TARGET_POINTS.size() and ammo == 0 and not payload_in_flight()
	impact.emit(point, hit, success or exhausted)


func target_destroyed(index: int) -> bool:
	return _rubble[index].visible


func status() -> String:
	if practice:
		if ammo == 0 and not payload_in_flight():
			return "弹药耗尽 · 机场补给"
		if in_station:
			return "%d 枚下落 · V 返回驾驶舱" % _payloads.size() if payload_in_flight() else "平飞接管 · V 返回驾驶舱"
		return "V 前往任务系统舱" if can_board() else "离地 60 m 并飞稳后按 V"
	if hits == TARGET_POINTS.size():
		return "任务完成 · R 重飞"
	if ammo == 0 and not payload_in_flight():
		return "弹药耗尽 · R 重飞"
	if in_station:
		return "%d 枚下落 · V 返回驾驶舱" % _payloads.size() if payload_in_flight() else "航线接管 · V 返回驾驶舱"
	if can_board():
		return "进入航段 · V 前往任务系统舱"
	if aircraft.global_position.x < ENTRY_X:
		return "沿航线向东飞入任务区"
	return "返回航线入口 · R 重飞"


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.77
	return material


static func _box(parent: Node3D, dimensions: Vector3, center: Vector3, material: Material) -> MeshInstance3D:
	var shape := BoxMesh.new()
	shape.size = dimensions
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.position = center
	part.material_override = material
	parent.add_child(part)
	return part
