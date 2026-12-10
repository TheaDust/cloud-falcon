extends SceneTree
## 开发用：无头飞行测试。在平地上跑一组飞行科目，打印关键数据。
## 运行：Godot --headless --fixed-fps 120 --path . --script res://scripts/dev/flight_test.gd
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

var ac: Aircraft
var tests: Array = []
var idx := -1
var t := 0.0
var log_t := 0.0
var rec := {}
var failures := 0
var _elev := 0.0
var _int := 0.0
var _ramp := 0.0
var only := ""
var verbose := false


func _initialize() -> void:
	only = OS.get_environment("TEST_ONLY")
	verbose = OS.get_environment("TEST_LOG") == "1"
	var terrain := FakeTerrain.new()
	root.add_child(terrain)
	ac = Aircraft.new()
	ac.terrain = terrain
	root.add_child(ac)
	ac.crashed.connect(func(reason: String) -> void: rec["crash"] = reason)
	ac.touched_down.connect(func(sink: float, speed: float) -> void: rec["td_sink"] = sink; rec["td_speed"] = speed)
	ac.lifted_off.connect(func() -> void: rec["liftoff"] = true)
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
	var w := ac.global_basis.transposed() * ac.angular_velocity
	print("     t=%5.1f V=%5.1f alt=%7.1f agl=%6.1f vs=%6.1f hdg=%5.0f pitch=%6.1f bank=%6.1f alpha=%5.1f beta=%5.1f g=%.2f p=%5.2f q=%5.2f r=%5.2f %s %s" % [
		t, ac.airspeed, ac.global_position.y, ac.agl, ac.vertical_speed, ac.heading,
		rad_to_deg(ac.pitch_angle), rad_to_deg(ac.bank_angle), rad_to_deg(ac.alpha), rad_to_deg(ac.beta),
		ac.g_load, -w.z, w.x, -w.y, ("crash=" + str(rec["crash"])) if rec.has("crash") else "", "el=%.3f" % ac.cmd_elevator])


func _next() -> void:
	idx += 1
	t = 0.0
	log_t = 0.0
	rec = {}
	_elev = 0.0
	_int = 0.0
	_ramp = 0.0
	while idx < tests.size() and only != "" and not String(tests[idx].name).contains(only):
		idx += 1
	if idx < tests.size():
		print("== ", tests[idx].name)
		var setup: Callable = tests[idx].setup
		setup.call()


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


## 机体轴角速度：(滚转右为正, 俯仰抬头为正, 偏航右为正)
func rates() -> Vector3:
	var w := ac.global_basis.transposed() * ac.angular_velocity
	return Vector3(-w.z, w.x, -w.y)


## 副翼保持坡度
func hold_bank(delta: float, target: float) -> void:
	var r := rates()
	var e := clampf((target - ac.bank_angle) * 2.5 - r.x * 0.9, -1.0, 1.0)
	ac.cmd_aileron = lerpf(ac.cmd_aileron, e, 1.0 - exp(-delta * 30.0))


## 俯仰保持：让垂直速度趋近目标
func hold_vs(delta: float, target: float) -> void:
	var e := clampf((target - ac.linear_velocity.y) * 0.08 - rates().y * 0.6, -1.0, 1.0)
	_elev = lerpf(_elev, e, 1.0 - exp(-delta * 20.0))
	ac.cmd_elevator = _elev


func _build_tests() -> void:
	tests = [
		{
			"name": "ground_rest 静置",
			"setup": func() -> void: on_ground(),
			"control": func(_d: float) -> bool: return t > 5.0,
			"max_time": 6.0,
			"check": func() -> String:
				var p := ac.global_position
				print("     y=%.3f speed=%.4f pitch=%.2f comp=%s" % [p.y, ac.airspeed, rad_to_deg(ac.pitch_angle), str(ac.gear_compression)])
				return "" if absf(p.y - Aircraft.REST_HEIGHT) < 0.08 and ac.airspeed < 0.05 else "FAIL 静置不稳",
		},
		{
			"name": "trim 松杆配平（70% 油门，仅副翼保平）",
			"setup": func() -> void: airborne(70.0, 1000.0); ac.throttle = 0.7,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				log_t += d
				if log_t >= 10.0:
					log_t = 0.0
					print("     t=%4.0f V=%5.1f alt=%7.1f vs=%5.1f pitch=%5.1f alpha=%5.1f bank=%5.1f" % [t, ac.airspeed, ac.global_position.y, ac.vertical_speed, rad_to_deg(ac.pitch_angle), rad_to_deg(ac.alpha), rad_to_deg(ac.bank_angle)])
				return t > 80.0,
			"max_time": 81.0,
			"check": func() -> String:
				return "" if absf(ac.vertical_speed) < 5.0 and ac.airspeed > 55.0 and ac.airspeed < 95.0 else "FAIL 配平发散",
		},
		{
			"name": "stall 收油门减速到失速",
			"setup": func() -> void: airborne(60.0, 1000.0); ac.throttle = 0.0,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				# 带积分项的高度保持：速度越低需要的升降舵越大，直到失速
				_int += (0.0 - ac.linear_velocity.y) * d
				ac.cmd_elevator = clampf((0.0 - ac.linear_velocity.y) * 0.08 + _int * 0.004 - rates().y * 0.6, -1.0, 1.0)
				rec["max_alpha"] = maxf(float(rec.get("max_alpha", 0.0)), ac.alpha)
				rec["min_v"] = minf(float(rec.get("min_v", 999.0)), ac.airspeed)
				if ac.stall_warning and not rec.has("stall_v"):
					rec["stall_v"] = ac.airspeed
					rec["stall_alpha"] = ac.alpha
					rec["stall_t"] = t
				if rec.has("stall_v"):
					# 告警后继续拉满升降舵：应当越过失速迎角、升力塌掉、机头下沉
					rec["stall_pitch"] = maxf(float(rec.get("stall_pitch", -9.0)), ac.pitch_angle)
					_ramp += d * 0.5
					ac.cmd_elevator = clampf(ac.cmd_elevator + _ramp, -1.0, 1.0)
				return (rec.has("stall_v") and t > float(rec["stall_t"]) + 4.0) or t > 80.0,
			"max_time": 90.0,
			"check": func() -> String:
				print("     失速告警 V=%.1f alpha=%.1f (t=%.1f) | 之后 4 s: max alpha=%.1f min V=%.1f 俯仰 %.1f→%.1f vs=%.1f" % [rec.get("stall_v", -1.0), rad_to_deg(rec.get("stall_alpha", 0.0)), rec.get("stall_t", -1.0), rad_to_deg(rec.get("max_alpha", 0.0)), rec.get("min_v", -1.0), rad_to_deg(rec.get("stall_pitch", 0.0)), rad_to_deg(ac.pitch_angle), ac.vertical_speed])
				return "" if rec.has("stall_v") and float(rec["stall_v"]) > 31.0 and float(rec["stall_v"]) < 37.0 and float(rec.get("max_alpha", 0.0)) > Aircraft.ALPHA_STALL and ac.vertical_speed < -6.0 else "FAIL 失速速度异常",
		},
		{
			"name": "stall_wing_drop 失速时下沉翼继续掉翼",
			"setup": func() -> void:
				airborne(37.0, 1000.0, 0.0)
				var body := ac.global_basis
				var a := deg_to_rad(18.0)
				ac.linear_velocity = (-body.z * cos(a) - body.y * sin(a)) * 37.0
				ac.angular_velocity = -body.z * 0.24,
			"control": func(_d: float) -> bool: return t >= 0.08,
			"max_time": 0.2,
			"check": func() -> String:
				print("     roll rate=%.2f rad/s, buffet=%.2f" % [rates().x, ac.stall_buffet])
				return "" if rates().x > 0.26 and ac.stall_warning and ac.stall_buffet > 0.5 else "FAIL 未出现掉翼和失速抖振",
		},
		{
			"name": "max_speed 全油门平飞",
			"setup": func() -> void: airborne(75.0, 600.0); ac.throttle = 1.0,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				hold_vs(d, 0.0)
				return t > 90.0,
			"max_time": 91.0,
			"check": func() -> String:
				print("     V=%.1f m/s (%.0f km/h) alpha=%.1f" % [ac.airspeed, ac.airspeed * 3.6, rad_to_deg(ac.alpha)])
				return "" if ac.airspeed > 80.0 and ac.airspeed < 95.0 else "FAIL 最大速度异常",
		},
		{
			"name": "climb 全油门爬升率",
			"setup": func() -> void: airborne(60.0, 300.0); ac.throttle = 1.0,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				hold_vs(d, 8.0)
				return t > 30.0,
			"max_time": 31.0,
			"check": func() -> String:
				print("     V=%.1f vs=%.1f m/s" % [ac.airspeed, ac.vertical_speed])
				return "" if ac.vertical_speed > 8.0 else "FAIL 爬升率不足",
		},
		{
			"name": "roll_rate 满副翼滚转率",
			"setup": func() -> void: airborne(70.0, 1000.0); ac.throttle = 0.8,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				hold_vs(d, 0.0)
				if t > 3.0:
					ac.cmd_aileron = 1.0
				if t > 3.6 and not rec.has("rate"):
					rec["rate"] = rates().x
				return t > 3.9,
			"max_time": 4.0,
			"check": func() -> String:
				var rate := rad_to_deg(rec.get("rate", 0.0))
				print("     roll rate=%.0f deg/s at V=%.1f" % [rate, ac.airspeed])
				return "" if rate > 100.0 and rate < 280.0 else "FAIL 滚转率异常",
		},
		{
			"name": "pitch_response 升降舵阶跃",
			"setup": func() -> void: airborne(70.0, 1000.0); ac.throttle = 0.8,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				hold_vs(d, 0.0)
				if t > 3.0:
					ac.cmd_elevator = 0.3
				rec["max_q"] = maxf(float(rec.get("max_q", 0.0)), rates().y)
				rec["max_g"] = maxf(float(rec.get("max_g", 0.0)), ac.g_load)
				return t > 6.0,
			"max_time": 7.0,
			"check": func() -> String:
				print("     30%% 升降舵: max pitch rate=%.1f deg/s max g=%.2f  终值 pitch=%.1f alpha=%.1f vs=%.1f" % [rad_to_deg(rec.get("max_q", 0.0)), rec.get("max_g", 0.0), rad_to_deg(ac.pitch_angle), rad_to_deg(ac.alpha), ac.vertical_speed])
				return "" if rec.get("max_g", 0.0) > 1.3 and rec.get("max_g", 0.0) < 4.5 else "FAIL 俯仰响应异常",
		},
		{
			"name": "loop 满拉杆筋斗",
			"setup": func() -> void: airborne(90.0, 300.0, 5.0); ac.throttle = 1.0,
			"control": func(d: float) -> bool:
				ac.cmd_elevator = 1.0
				rec["acc"] = float(rec.get("acc", 0.0)) + rates().y * d
				rec["min_v"] = minf(float(rec.get("min_v", 999.0)), ac.airspeed)
				rec["max_g"] = maxf(float(rec.get("max_g", 0.0)), ac.g_load)
				rec["top"] = maxf(float(rec.get("top", 0.0)), ac.global_position.y)
				return float(rec["acc"]) > TAU or t > 25.0,
			"max_time": 26.0,
			"check": func() -> String:
				print("     t=%.1f minV=%.1f maxG=%.1f top=%.0f pitch_acc=%.0f deg" % [t, rec.get("min_v", 0.0), rec.get("max_g", 0.0), rec.get("top", 0.0), rad_to_deg(rec.get("acc", 0.0))])
				return "" if float(rec.get("acc", 0.0)) > TAU and rec.get("min_v", 0.0) > 20.0 else "FAIL 无法完成筋斗",
		},
		{
			"name": "hard_landing 平姿态重着陆应坠毁",
			"setup": func() -> void:
				# 轮子离地 0.3 m、以 -9 m/s 的下降率平姿态砸向地面
				airborne(38.0, Aircraft.REST_HEIGHT + 0.3, 2.0)
				PhysicsServer3D.body_set_state(ac.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(38.0, -9.0, 0.0))
				ac.throttle = 0.0,
			"control": func(d: float) -> bool:
				hold_bank(d, 0.0)
				# 姿态保持：保证是「平姿态」接地
				ac.cmd_elevator = clampf((deg_to_rad(2.0) - ac.pitch_angle) * 2.0 - rates().y * 0.8, -1.0, 1.0)
				return rec.has("crash") or t > 2.0,
			"max_time": 3.0,
			"check": func() -> String:
				print("     crash=%s" % rec.get("crash", "-"))
				return "" if rec.get("crash", "") == "重着陆" else "FAIL 重着陆未判定",
		},
		{
			"name": "taxi 地面滑行转向",
			"setup": func() -> void: on_ground(),
			"control": func(_d: float) -> bool:
				ac.throttle = 0.35
				ac.cmd_rudder = 1.0
				rec["max_r"] = maxf(float(rec.get("max_r", 0.0)), rates().z)
				return t > 8.0,
			"max_time": 9.0,
			"check": func() -> String:
				print("     V=%.1f max yaw rate=%.0f deg/s heading=%.0f" % [ac.airspeed, rad_to_deg(rec.get("max_r", 0.0)), ac.heading])
				return "" if rec.get("max_r", 0.0) > 0.4 and not rec.has("crash") else "FAIL 地面转向无效",
		},
		{
			"name": "inverted 倒飞与恢复",
			"setup": func() -> void: airborne(80.0, 1500.0); ac.throttle = 1.0,
			"control": func(d: float) -> bool:
				if t < 1.0:
					ac.cmd_aileron = 1.0
				else:
					hold_bank(d, 0.0)
					if absf(ac.bank_angle) < 0.5:
						hold_vs(d, 0.0)
					else:
						ac.cmd_elevator = 0.0
				return t > 14.0,
			"max_time": 15.0,
			"check": func() -> String:
				print("     final alt=%.0f bank=%.1f V=%.1f" % [ac.global_position.y, rad_to_deg(ac.bank_angle), ac.airspeed])
				return "" if absf(ac.bank_angle) < 0.25 and not rec.has("crash") else "FAIL 倒飞恢复失败",
		},
	]
