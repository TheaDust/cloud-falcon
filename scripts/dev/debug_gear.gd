extends SceneTree
## 开发用：起落架与地面操纵诊断。

class FakeData extends RefCounted:
	func normal_at(_x: float, _z: float, _eps: float = 6.0) -> Vector3:
		return Vector3.UP

	func on_runway(_x: float, _z: float, _margin: float = 0.0) -> bool:
		return true


class FakeTerrain extends Node3D:
	var data := FakeData.new()

	func surface_at(_x: float, _z: float) -> float:
		return 0.0


const Aircraft := preload("res://scripts/aircraft/aircraft.gd")

var ac: Aircraft
var t := 0.0
var log_t := 0.0
var mode := "taxi"
var rec := {}


func _initialize() -> void:
	var terrain := FakeTerrain.new()
	root.add_child(terrain)
	ac = Aircraft.new()
	ac.terrain = terrain
	root.add_child(ac)
	ac.crashed.connect(func(reason: String) -> void: rec["crash"] = reason)
	ac.lifted_off.connect(func() -> void: rec["liftoff"] = true)
	mode = OS.get_environment("DBG_MODE")
	if mode == "taxi":
		ac.reset_to(Transform3D(Basis.from_euler(Vector3(0, -PI * 0.5, 0.0)), Vector3(0, 1.52, 0)), 0.0)
	else:
		ac.reset_to(Transform3D(Basis.from_euler(Vector3(0, -PI * 0.5, 0.0)), Vector3(0, 1.52, 0)), 0.0)


func _physics_process(delta: float) -> bool:
	t += delta
	log_t += delta
	if mode == "taxi":
		ac.throttle = 0.35
		ac.cmd_rudder = 1.0
	else:
		ac.throttle = 1.0
		if ac.airspeed > Aircraft.ROTATE_SPEED:
			ac.cmd_elevator = 0.5
	if log_t >= 0.5:
		log_t = 0.0
		var w := ac.global_basis.transposed() * ac.angular_velocity
		print("t=%5.1f V=%5.1f hdg=%6.1f yawrate=%6.2f pitch=%6.1f y=%6.2f comp=%s on_ground=%s alpha=%5.1f vs=%5.1f %s" % [
			t, ac.airspeed, ac.heading, -w.y, rad_to_deg(ac.pitch_angle), ac.global_position.y,
			str(ac.gear_compression), str(ac.on_ground), rad_to_deg(ac.alpha), ac.vertical_speed,
			("crash=" + str(rec.get("crash", ""))) if rec.has("crash") else ""])
	return t > 16.0 or rec.has("crash")
