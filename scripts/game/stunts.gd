extends Node
## 特技识别：根据飞行状态判定筋斗、横滚、殷麦曼、半滚倒转、刀锋、倒飞、
## 贴地/掠水、极速俯冲与惊险掠过，提供动作提示和拉烟效果。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")

signal stunt(name: String, detail: String)

var aircraft: Aircraft
var terrain: Node3D
var enabled := true
## 是否正在做需要拉烟的特技（给飞机模型用）
var smoke := false

var _loop_acc := 0.0      ## 俯仰累计（弧度）
var _roll_acc := 0.0      ## 滚转累计
var _inv_pitch := 0.0     ## 倒飞状态下累计的俯仰
var _was_inverted := false
var _level_t := 0.0
var _maneuver_t := 0.0
var _knife_t := 0.0
var _inverted_t := 0.0
var _low_t := 0.0
var _water_t := 0.0
var _dive_t := 0.0
var _near_cd := 0.0
var _smoke_hold := 0.0


func _reset() -> void:
	_loop_acc = 0.0
	_roll_acc = 0.0
	_inv_pitch = 0.0
	_was_inverted = false
	_level_t = 0.0
	_maneuver_t = 0.0
	_knife_t = 0.0
	_inverted_t = 0.0
	_low_t = 0.0
	_water_t = 0.0
	_dive_t = 0.0
	_near_cd = 2.0
	_smoke_hold = 0.0
	smoke = false


func reset() -> void:
	_reset()


func _physics_process(delta: float) -> void:
	if not enabled or aircraft == null or aircraft.is_crashed:
		if smoke:
			smoke = false
		return
	var ac := aircraft
	if ac.on_ground:
		if _knife_t > 0.0 or _loop_acc != 0.0 or _roll_acc != 0.0:
			_reset()
		return
	var b := ac.global_basis
	var w := b.transposed() * ac.angular_velocity
	var p_rate := -w.z
	var q_rate := w.x
	var bank := ac.bank_angle
	var pitch := ac.pitch_angle
	var speed := ac.airspeed
	var inverted := absf(bank) > deg_to_rad(140.0)
	var upright := absf(bank) < deg_to_rad(40.0)

	# ── 垂直机动：累计俯仰与滚转，回到改平状态时识别动作 ──
	_loop_acc += q_rate * delta
	_roll_acc += p_rate * delta
	_maneuver_t += delta
	if inverted:
		_was_inverted = true
		_inv_pitch += q_rate * delta
	var level := upright and absf(pitch) < deg_to_rad(18.0) and absf(q_rate) < 0.3 and absf(p_rate) < 0.6
	_level_t = _level_t + delta if level else 0.0
	if _level_t > 0.7:
		_settle_vertical()
		_loop_acc = 0.0
		_roll_acc = 0.0
		_inv_pitch = 0.0
		_was_inverted = false
		_maneuver_t = 0.0

	# ── 刀锋飞行 ──
	if absf(absf(bank) - PI * 0.5) < deg_to_rad(20.0) and absf(ac.vertical_speed) < 15.0 and speed > 35.0:
		_knife_t += delta
		if _knife_t >= 2.0:
			stunt.emit("刀锋飞行", "%.1f 秒" % _knife_t)
			_smoke_hold = 1.5
			_knife_t -= 2.0
	else:
		_knife_t = 0.0

	# ── 倒飞 ──
	if inverted and absf(ac.vertical_speed) < 15.0 and speed > 35.0:
		_inverted_t += delta
		if _inverted_t >= 2.5:
			stunt.emit("倒飞", "%.1f 秒" % _inverted_t)
			_smoke_hold = 1.5
			_inverted_t -= 3.0
	else:
		_inverted_t = 0.0

	# ── 贴地 / 掠水 ──
	var p := ac.global_position
	var ground: float = terrain.surface_at(p.x, p.z)
	var over_water := ground < 0.0
	var agl := ac.agl
	if speed > 50.0 and over_water and agl < 15.0:
		_water_t += delta
		_low_t = 0.0
		if _water_t >= 2.5:
			stunt.emit("掠水飞行", "离水面 %.0f 米 · %d km/h" % [agl, speed * 3.6])
			_water_t -= 5.0
	elif speed > 50.0 and not over_water and agl < 25.0:
		_low_t += delta
		_water_t = 0.0
		if _low_t >= 3.0:
			stunt.emit("贴地飞行", "离地 %.0f 米 · %d km/h" % [agl, speed * 3.6])
			_low_t -= 6.0
	else:
		_low_t = 0.0
		_water_t = 0.0

	# ── 极速俯冲 ──
	if ac.vertical_speed < -40.0:
		_dive_t += delta
		if _dive_t >= 2.0:
			stunt.emit("极速俯冲", "%d km/h" % (speed * 3.6))
			_dive_t -= 6.0
	else:
		_dive_t = 0.0

	# ── 惊险掠过：机体任一点离地不足 4 米 ──
	_near_cd -= delta
	if _near_cd <= 0.0 and speed > 50.0 and ac.air_time > 3.0:
		var min_clear := 1e9
		for hp: Vector3 in Aircraft.HULL_POINTS:
			var wp := b * hp + p
			min_clear = minf(min_clear, wp.y - maxf(terrain.surface_at(wp.x, wp.z), 0.0))
		if min_clear < 4.0:
			stunt.emit("惊险掠过", "最近 %.1f 米" % maxf(min_clear, 0.0))
			_near_cd = 10.0

	_smoke_hold = maxf(_smoke_hold - delta, 0.0)
	smoke = _smoke_hold > 0.0 or absf(_loop_acc) > deg_to_rad(70.0) or absf(_roll_acc) > deg_to_rad(100.0)


func _settle_vertical() -> void:
	var loop_deg := rad_to_deg(_loop_acc)
	var roll_deg := rad_to_deg(_roll_acc)
	var inv_deg := rad_to_deg(_inv_pitch)
	var dur := _maneuver_t
	if absf(loop_deg) > 300.0:
		if loop_deg > 0.0:
			stunt.emit("筋斗", "用时 %.1f 秒" % dur)
		else:
			stunt.emit("倒飞筋斗", "用时 %.1f 秒" % dur)
	elif absf(loop_deg) > 140.0 and _was_inverted:
		if absf(inv_deg) > 100.0:
			stunt.emit("半滚倒转", "用时 %.1f 秒" % dur)
		else:
			stunt.emit("殷麦曼", "用时 %.1f 秒" % dur)
	elif absf(roll_deg) > 300.0:
		var n := int(absf(roll_deg) / 330.0)
		stunt.emit("横滚" if n <= 1 else "连续横滚 ×%d" % n, "用时 %.1f 秒" % dur)
	else:
		return
	_smoke_hold = 2.5
