extends SceneTree
## 开发用：无头测试自动驾驶、键盘姿态控制和手动操纵。
## 运行：Godot --headless --fixed-fps 120 --path . --script res://scripts/dev/instructor_test.gd
## 环境变量 TEST_ONLY 可只跑名字里包含该字符串的科目，TEST_LOG=1 打开过程日志。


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
const FlightInput := preload("res://scripts/aircraft/flight_input.gd")

var ac: Aircraft
var fi: FlightInput
var tests: Array = []
var idx := -1
var t := 0.0
var log_t := 0.0
var rec := {}
var failures := 0
var only := ""
var verbose := false
var _was_ground := true
var _guidance_angles := Vector2.ZERO  ## 航向偏移和航迹角，单位为度


func _initialize() -> void:
	only = OS.get_environment("TEST_ONLY")
	verbose = OS.get_environment("TEST_LOG") == "1"
	var terrain := FakeTerrain.new()
	root.add_child(terrain)
	ac = Aircraft.new()
	ac.terrain = terrain
	root.add_child(ac)
	fi = FlightInput.new()
	fi.aircraft = ac
	fi.mouse_override = true
	fi.keys_override = true
	root.add_child(fi)
	ac.crashed.connect(func(reason: String) -> void: rec["crash"] = reason)
	ac.touched_down.connect(func(sink: float, speed: float) -> void: rec["td_sink"] = sink; rec["td_speed"] = speed)
	_build_tests()
	_next()


func _physics_process(delta: float) -> bool:
	if idx >= tests.size():
		print("DONE failures=", failures)
		return true
	var test: Dictionary = tests[idx]
	t += delta
	var control: Callable = test.control
	var finished: bool = control.call(delta)
	if not fi.is_physics_processing() and not ac.is_crashed:
		var heading := deg_to_rad(ac.heading + _guidance_angles.x)
		var pitch := deg_to_rad(_guidance_angles.y)
		fi.steer_toward(Vector3(sin(heading) * cos(pitch), sin(pitch), -cos(heading) * cos(pitch)), delta)
	if verbose:
		log_t += delta
		if log_t >= 1.0:
			log_t = 0.0
			_log()
	if t >= float(test.max_time) and not finished:
		print("  !! timeout")
		finished = true
	if finished:
		_finish(test)
		_next()
	return false


func _log() -> void:
	var r := fi._body_rates()
	print("     t=%5.1f V=%5.1f alt=%7.1f agl=%6.1f vs=%6.1f hdg=%5.0f pitch=%6.1f bank=%6.1f alpha=%5.1f beta=%5.1f g=%.2f p=%5.2f q=%5.2f r=%5.2f el=%5.2f ai=%5.2f ru=%5.2f man=%.2f hold=%s %s" % [
		t, ac.airspeed, ac.global_position.y, ac.agl, ac.vertical_speed, ac.heading,
		rad_to_deg(ac.pitch_angle), rad_to_deg(ac.bank_angle), rad_to_deg(ac.alpha), rad_to_deg(ac.beta),
		ac.g_load, r.x, r.y, r.z, ac.cmd_elevator, ac.cmd_aileron, ac.cmd_rudder, fi.manual, str(fi.holding),
		("crash=" + str(rec["crash"])) if rec.has("crash") else ""])


func _next() -> void:
	idx += 1
	t = 0.0
	log_t = 0.0
	rec = {}
	while idx < tests.size() and only != "" and not String(tests[idx].name).contains(only):
		idx += 1
	if idx < tests.size():
		print("== ", tests[idx].name)
		fi.reset_state()
		fi.set_assist(true)
		fi.mouse_stick = Vector2.ZERO
		_guidance_angles = Vector2.ZERO
		fi.set_physics_process(not tests[idx].get("autopilot", false))
		fi.key_pitch = 0.0
		fi.key_roll = 0.0
		fi.key_rudder = 0.0
		fi.key_throttle = 0.0
		fi.key_brake = 0.0
		var setup: Callable = tests[idx].setup
		setup.call()
		_was_ground = ac.on_ground


func _finish(test: Dictionary) -> void:
	var check: Callable = test.check
	var res: String = check.call()
	if res != "":
		failures += 1
	print("  -> ", res)


func airborne(speed: float, alt: float, pitch_deg: float = 2.0) -> void:
	var xf := Transform3D(Basis.from_euler(Vector3(deg_to_rad(pitch_deg), -PI * 0.5, 0.0)), Vector3(0, alt, 0))
	ac.reset_to(xf, speed)
	ac.parking_brake = false
	ac.on_ground = false
	ac.air_time = 5.0
	if ac.is_inside_tree():
		ac._update_telemetry(0.0)


func on_ground() -> void:
	var xf := Transform3D(Basis.from_euler(Vector3(0, -PI * 0.5, 0.0)), Vector3(0, Aircraft.REST_HEIGHT, 0))
	ac.reset_to(xf, 0.0)
	if ac.is_inside_tree():
		ac._update_telemetry(0.0)


func bank() -> float:
	return rad_to_deg(ac.bank_angle)


## 航向变化量，折算到 (-180, 180]
func heading_change(h0: float) -> float:
	return fposmod(ac.heading - h0 + 180.0, 360.0) - 180.0


func _build_tests() -> void:
	tests = [
		{
			"name": "inst_takeoff 辅助抬轮后用鼠标爬升",
			"setup": func() -> void:
				on_ground()
				fi.key_throttle = 1.0,
			"control": func(_d: float) -> bool:
				if _was_ground and not ac.on_ground:
					rec["lift_t"] = t
					rec["lift_dist"] = ac.global_position.x
					rec["lift_v"] = ac.airspeed
				_was_ground = ac.on_ground
				if not ac.on_ground:
					if ac.pitch_angle > deg_to_rad(12.0):
						rec["climb_pitch_reached"] = true
					fi.mouse_stick.y = 0.0 if rec.has("climb_pitch_reached") else 0.35
				return t > 30.0,
			"max_time": 31.0,
			"check": func() -> String:
				print("     离地 t=%.1f s 滑跑=%.0f m V=%.1f | 30 s 后 alt=%.0f V=%.1f vs=%.1f crash=%s" % [rec.get("lift_t", -1.0), rec.get("lift_dist", -1.0), rec.get("lift_v", -1.0), ac.global_position.y, ac.airspeed, ac.vertical_speed, rec.get("crash", "-")])
				return "" if rec.has("lift_t") and float(rec["lift_dist"]) < 450.0 and float(rec["lift_v"]) > 30.0 and float(rec["lift_v"]) < 45.0 and rec.has("climb_pitch_reached") and ac.global_position.y > 100.0 and ac.vertical_speed > 0.0 and not rec.has("crash") else "FAIL 起飞失败",
		},
		{
			"name": "inst_level 自动驾驶平飞",
			"autopilot": true,
			"setup": func() -> void:
				airborne(70.0, 1000.0)
				ac.throttle = 0.7
				rec["h0"] = 90.0,
			"control": func(_d: float) -> bool: return t > 20.0,
			"max_time": 21.0,
			"check": func() -> String:
				var dh := heading_change(float(rec["h0"]))
				print("     V=%.1f vs=%.2f bank=%.1f 航向变化=%.1f" % [ac.airspeed, ac.vertical_speed, bank(), dh])
				return "" if absf(ac.vertical_speed) < 3.0 and absf(bank()) < 5.0 and absf(dh) < 10.0 else "FAIL 平飞不稳",
		},
		{
			"name": "inst_turn_right 自动驾驶右转",
			"autopilot": true,
			"setup": func() -> void:
				airborne(70.0, 1000.0)
				ac.throttle = 0.85
				_guidance_angles = Vector2(24.0, 0.0)
				rec["h0"] = 90.0,
			"control": func(_d: float) -> bool:
				rec["max_beta"] = maxf(float(rec.get("max_beta", 0.0)), absf(ac.beta))
				rec["max_bank"] = maxf(float(rec.get("max_bank", 0.0)), bank())
				return t > 8.0,
			"max_time": 9.0,
			"check": func() -> String:
				var dh := heading_change(float(rec["h0"]))
				print("     8 s 航向变化=%.1f max bank=%.1f max |beta|=%.1f 高度变化=%.1f" % [dh, rec.get("max_bank", 0.0), rad_to_deg(rec.get("max_beta", 0.0)), ac.global_position.y - 1000.0])
				return "" if dh > 40.0 and rad_to_deg(rec.get("max_beta", 1.0)) < 5.0 and ac.global_position.y > 900.0 else "FAIL 右转异常",
		},
		{
			"name": "inst_turn_left 自动驾驶左转",
			"autopilot": true,
			"setup": func() -> void:
				airborne(70.0, 1000.0)
				ac.throttle = 0.85
				_guidance_angles = Vector2(-24.0, 0.0)
				rec["h0"] = 90.0,
			"control": func(_d: float) -> bool:
				rec["max_beta"] = maxf(float(rec.get("max_beta", 0.0)), absf(ac.beta))
				rec["min_bank"] = minf(float(rec.get("min_bank", 0.0)), bank())
				return t > 8.0,
			"max_time": 9.0,
			"check": func() -> String:
				var dh := heading_change(float(rec["h0"]))
				print("     8 s 航向变化=%.1f min bank=%.1f max |beta|=%.1f 高度变化=%.1f" % [dh, rec.get("min_bank", 0.0), rad_to_deg(rec.get("max_beta", 0.0)), ac.global_position.y - 1000.0])
				return "" if dh < -40.0 and rad_to_deg(rec.get("max_beta", 1.0)) < 5.0 and ac.global_position.y > 900.0 else "FAIL 左转异常",
		},
		{
			"name": "inst_climb_dive 自动驾驶爬升和下降",
			"autopilot": true,
			"setup": func() -> void:
				airborne(70.0, 1000.0)
				ac.throttle = 0.9
				_guidance_angles = Vector2(0.0, 22.0),
			"control": func(_d: float) -> bool:
				if t < 5.5:
					rec["vs_up"] = ac.vertical_speed
				elif t < 6.0:
					_guidance_angles = Vector2(0.0, -22.0)
				else:
					rec["vs_down"] = ac.vertical_speed
				return t > 12.5,
			"max_time": 13.0,
			"check": func() -> String:
				print("     爬升 vs=%.1f | 下降 vs=%.1f" % [rec.get("vs_up", 0.0), rec.get("vs_down", 0.0)])
				return "" if float(rec.get("vs_up", 0.0)) > 8.0 and float(rec.get("vs_down", 0.0)) < -8.0 else "FAIL 爬升/俯冲异常",
		},
		{
			"name": "inst_stall_guard 自动驾驶收油爬升时保护迎角",
			"autopilot": true,
			"setup": func() -> void:
				airborne(48.0, 1000.0)
				ac.throttle = 0.0
				_guidance_angles = Vector2(0.0, 50.0),
			"control": func(_d: float) -> bool:
				rec["max_alpha"] = maxf(float(rec.get("max_alpha", 0.0)), ac.alpha)
				rec["min_v"] = minf(float(rec.get("min_v", 999.0)), ac.airspeed)
				return t > 25.0,
			"max_time": 26.0,
			"check": func() -> String:
				print("     max alpha=%.1f (失速迎角 %.1f) min V=%.1f alt=%.0f" % [rad_to_deg(rec.get("max_alpha", 0.0)), rad_to_deg(Aircraft.ALPHA_STALL), rec.get("min_v", -1.0), ac.global_position.y])
				return "" if float(rec.get("max_alpha", 1.0)) < 0.225 and not rec.has("crash") else "FAIL 失速保护失效",
		},
		{
			"name": "inst_landing 自动驾驶进近接地并刹停",
			"autopilot": true,
			"setup": func() -> void:
				airborne(38.0, 60.0, -2.0)
				ac.throttle = 0.2
				ac.flap_target = 1.0
				ac.flaps = 1.0
				_guidance_angles = Vector2(0.0, -9.0),
			"control": func(_d: float) -> bool:
				if not rec.has("td_sink"):
					fi.key_throttle = -1.0 if ac.throttle > 0.12 else 0.0
					if ac.agl < 6.0:
						_guidance_angles = Vector2(0.0, -1.0)
				else:
					if not rec.has("td_x"):
						rec["td_x"] = ac.global_position.x
					fi.key_throttle = -1.0
					fi.key_brake = 1.0
					_guidance_angles = Vector2.ZERO
				return rec.has("td_sink") and ac.airspeed < 0.5,
			"max_time": 80.0,
			"check": func() -> String:
				print("     接地下降率=%.2f m/s V=%.1f | 滑跑刹停=%.0f m 用时=%.1f s crash=%s" % [rec.get("td_sink", -1.0), rec.get("td_speed", -1.0), ac.global_position.x - float(rec.get("td_x", 0.0)), t, rec.get("crash", "-")])
				return "" if rec.has("td_sink") and float(rec["td_sink"]) < 3.0 and float(rec["td_speed"]) > 26.0 and float(rec["td_speed"]) < 42.0 and ac.global_position.x - float(rec.get("td_x", 0.0)) < 700.0 and not rec.has("crash") else "FAIL 着陆失败",
		},
		{
			"name": "rca_roll 方向键滚转→保持→鼠标改出",
			"setup": func() -> void:
				airborne(75.0, 1500.0)
				ac.throttle = 0.8,
			"control": func(_d: float) -> bool:
				fi.key_roll = 1.0 if t < 0.8 else 0.0
				if t >= 0.8 and not rec.has("rel_bank"):
					rec["rel_bank"] = bank()
				if t > 0.8 and t < 4.8:
					rec["dev"] = maxf(float(rec.get("dev", 0.0)), absf(bank() - float(rec["rel_bank"])))
					rec["vs_hold"] = maxf(float(rec.get("vs_hold", 0.0)), absf(ac.vertical_speed))
				if t >= 4.8:
					fi.mouse_stick.x = clampf(-bank() / 45.0, -1.0, 1.0)
				return t > 8.0,
			"max_time": 9.0,
			"check": func() -> String:
				print("     松手坡度=%.1f | 保持 4 s 最大偏差=%.1f 最大|vs|=%.1f | 8 s 后坡度=%.1f" % [rec.get("rel_bank", 0.0), rec.get("dev", 0.0), rec.get("vs_hold", 0.0), bank()])
				return "" if float(rec.get("rel_bank", 0.0)) > 70.0 and float(rec.get("rel_bank", 0.0)) < 115.0 and float(rec.get("dev", 99.0)) < 12.0 and absf(bank()) < 15.0 else "FAIL 滚转保持异常",
		},
		{
			"name": "rca_knife 刀锋飞行（右坡度 + 左舵）",
			"setup": func() -> void:
				airborne(80.0, 1500.0)
				ac.throttle = 1.0,
			"control": func(d: float) -> bool:
				if not rec.has("knife_t0"):
					if bank() < 88.0:
						fi.key_roll = 1.0
					else:
						fi.key_roll = 0.0
						rec["knife_t0"] = t
						rec["alt0"] = ac.global_position.y
				else:
					fi.key_roll = 0.0
					fi.key_rudder = -1.0
					if absf(bank() - 90.0) < 20.0:
						rec["knife_time"] = float(rec.get("knife_time", 0.0)) + d
						rec["max_vs"] = maxf(float(rec.get("max_vs", 0.0)), absf(ac.vertical_speed))
					if t > float(rec["knife_t0"]) + 4.0:
						return true
				return false,
			"max_time": 12.0,
			"check": func() -> String:
				print("     刀锋保持=%.2f s 最大|vs|=%.1f 高度变化=%.1f beta=%.1f" % [rec.get("knife_time", 0.0), rec.get("max_vs", 0.0), ac.global_position.y - float(rec.get("alt0", 0.0)), rad_to_deg(ac.beta)])
				return "" if float(rec.get("knife_time", 0.0)) >= 2.5 and float(rec.get("max_vs", 99.0)) < 15.0 else "FAIL 刀锋飞行不可控",
		},
		{
			"name": "rca_loop 方向键拉杆筋斗",
			"setup": func() -> void:
				airborne(90.0, 400.0, 5.0)
				ac.throttle = 1.0,
			"control": func(d: float) -> bool:
				fi.key_pitch = 1.0
				rec["acc"] = float(rec.get("acc", 0.0)) + fi._body_rates().y * d
				rec["min_v"] = minf(float(rec.get("min_v", 999.0)), ac.airspeed)
				rec["max_g"] = maxf(float(rec.get("max_g", 0.0)), ac.g_load)
				return float(rec["acc"]) > TAU or t > 25.0,
			"max_time": 26.0,
			"check": func() -> String:
				print("     用时=%.1f s minV=%.1f maxG=%.1f 俯仰累计=%.0f crash=%s" % [t, rec.get("min_v", 0.0), rec.get("max_g", 0.0), rad_to_deg(rec.get("acc", 0.0)), rec.get("crash", "-")])
				return "" if float(rec.get("acc", 0.0)) > TAU and float(rec.get("min_v", 0.0)) > 22.0 and not rec.has("crash") else "FAIL 无法完成筋斗",
		},
		{
			"name": "assist_off 关闭辅助后方向键直接推舵面",
			"setup": func() -> void:
				airborne(70.0, 1000.0)
				ac.throttle = 0.8
				fi.set_assist(false),
			"control": func(_d: float) -> bool:
				fi.key_pitch = 1.0
				fi.key_roll = -1.0
				return t > 1.5,
			"max_time": 2.0,
			"check": func() -> String:
				print("     elevator=%.2f aileron=%.2f" % [ac.cmd_elevator, ac.cmd_aileron])
				return "" if ac.cmd_elevator > 0.95 and ac.cmd_aileron < -0.95 else "FAIL 手动舵面无效",
		},
	]
