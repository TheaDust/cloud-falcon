extends Node
## 飞行输入与「飞行教官」。
##
## 三层控制，按权重平滑切换：
##   1. 鼠标操纵杆（默认）：鼠标相对屏幕中心的偏移决定滚转与俯仰角速度。
##      鼠标下移是拉杆，上移是推杆，回中停止主动转动。
##   2. 键盘姿态（按住方向键）：↑/↓ 俯仰、←/→ 滚转，按「角速度指令」操纵；松手后保持当前
##      姿态若干秒（坡度或俯仰越极端保持越久），方便做刀锋、倒飞、筋斗。
##   3. 关闭辅助（T）：鼠标或方向键直接操纵舵面，PgUp / PgDn 调节俯仰配平。
## 油门 W/S、方向舵 A/D、刹车 空格、襟翼 F 始终有效。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const TRIM_STEP := 0.02
const TRIM_LIMIT := 0.24
const MOUSE_STICK_TRAVEL := 0.39  ## 满杆距离占视口宽度或高度的比例
const MOUSE_ASSIST_RATE_SCALE := 0.55  ## 留出用鼠标微调姿态的余量

signal flaps_changed(level: float)
signal assist_changed(enabled: bool)

## 鼠标杆位（X 右压为正，Y 拉杆为正，±1 为满量程）
var mouse_stick := Vector2.ZERO
var pointer_position := Vector2.ZERO
var panel_pointer_active := false
var view_pointer_active := false
var mouse_override := false  ## 测试用：直接设置 mouse_stick，不读真实鼠标
var keys_override := false   ## 测试用：直接设置下面的 key_*，不读真实键盘
var input_enabled := true

# 键位状态（+1 / -1 / 0）
var key_pitch := 0.0    ## 俯仰：+1 拉杆抬头，-1 推杆低头
var key_roll := 0.0     ## 滚转：+1 右，-1 左
var key_rudder := 0.0   ## 方向舵：+1 右，-1 左
var key_throttle := 0.0 ## 油门：+1 加，-1 减
var key_brake := 0.0

var assist_enabled := true
var manual := 0.0          ## 键盘接管权重 0..1（0 = 鼠标）
var holding := false       ## 是否处于「姿态保持」
var pitch_trim := 0.0      ## 手动操纵时升降舵的中立偏置

var aircraft: Aircraft

var _flap_level := 0
var _hold_left := 0.0
var _hold_bank := 0.0
var _hold_pitch := 0.0
var _hold_stick := Vector2.ZERO
var _last_key_cmd := Vector3.ZERO
var _keys_were_active := false
var _rudder_smooth := 0.0
var _manual_stick := Vector2.ZERO  ## X 俯仰，Y 滚转
var _rot_int := 0.0       ## 地面抬轮的积分项
var _prev_gamma := 0.0
var _gamma_dot := 0.0     ## 实测航迹角速度（滤波后）


func _ready() -> void:
	pointer_position = get_viewport().get_visible_rect().get_center()


func center_mouse_stick() -> void:
	if not mouse_override:
		mouse_stick = Vector2.ZERO
		pointer_position = get_viewport().get_visible_rect().get_center()
		get_viewport().warp_mouse(pointer_position)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and not view_pointer_active:
		pointer_position = event.position


func _process(delta: float) -> void:
	if aircraft == null:
		return
	if not input_enabled:
		key_pitch = 0.0
		key_roll = 0.0
		key_rudder = 0.0
		key_throttle = 0.0
		key_brake = 0.0
	elif not keys_override:
		key_pitch = float(Input.is_key_pressed(KEY_DOWN)) - float(Input.is_key_pressed(KEY_UP))
		key_roll = float(Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_LEFT))
		key_rudder = float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))
		key_throttle = float(Input.is_key_pressed(KEY_W)) - float(Input.is_key_pressed(KEY_S))
		key_brake = float(Input.is_key_pressed(KEY_SPACE))

	if input_enabled and not mouse_override and not panel_pointer_active and not view_pointer_active:
		var vp := get_viewport().get_visible_rect()
		var target := (pointer_position - vp.get_center()) / (vp.size * MOUSE_STICK_TRAVEL)
		mouse_stick = mouse_stick.lerp(target.clampf(-1.0, 1.0), 1.0 - exp(-delta * 20.0))

	aircraft.throttle = clampf(aircraft.throttle + key_throttle * 0.6 * delta, 0.0, 1.0)
	aircraft.brake_input = key_brake
	_rudder_smooth = move_toward(_rudder_smooth, key_rudder, delta * 5.0)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F:
			cycle_flaps()
		elif event.keycode == KEY_T:
			set_assist(not assist_enabled)
		elif not assist_enabled and event.keycode in [KEY_PAGEUP, KEY_PAGEDOWN]:
			var step := TRIM_STEP if event.keycode == KEY_PAGEUP else -TRIM_STEP
			pitch_trim = clampf(pitch_trim + step, -TRIM_LIMIT, TRIM_LIMIT)


func cycle_flaps() -> void:
	_flap_level = (_flap_level + 1) % 3
	var level := _flap_level * 0.5
	if aircraft != null:
		aircraft.flap_target = level
	flaps_changed.emit(level)


func set_assist(enabled: bool) -> void:
	assist_enabled = enabled
	if enabled:
		manual = 0.0
	else:
		holding = false
		if aircraft != null:
			_manual_stick = Vector2(aircraft.cmd_elevator, aircraft.cmd_aileron)
	assist_changed.emit(enabled)


## 回到默认状态（重开时调用）
func reset_state() -> void:
	holding = false
	manual = 0.0
	_hold_left = 0.0
	_rudder_smooth = 0.0
	_manual_stick = Vector2.ZERO
	_last_key_cmd = Vector3.ZERO
	pitch_trim = 0.0
	_rot_int = 0.0
	_prev_gamma = 0.0
	_gamma_dot = 0.0
	_keys_were_active = false
	_flap_level = 0


## 中心附近更细腻的响应曲线（含 2% 死区）
static func _curve(v: float) -> float:
	var a := absf(v)
	if a < 0.02:
		return 0.0
	return signf(v) * pow((a - 0.02) / 0.98, 1.6)


func _physics_process(delta: float) -> void:
	if aircraft == null or aircraft.is_crashed:
		return
	var ac := aircraft
	var keys_active := absf(key_pitch) > 0.01 or absf(key_roll) > 0.01
	_update_mode(delta, keys_active)
	var roll := _curve(mouse_stick.x)
	var pitch := _curve(mouse_stick.y)

	var cmd: Vector3  # (升降舵, 副翼, 方向舵)
	if assist_enabled:
		if ac.on_ground:
			cmd = _instructor_ground(delta, pitch >= -0.1)
		else:
			cmd = _rate_cmd(roll * MOUSE_ASSIST_RATE_SCALE, pitch * MOUSE_ASSIST_RATE_SCALE)
			cmd.z = clampf(ac.beta * 3.8, -0.7, 0.7)
			if keys_active:
				_last_key_cmd = _rate_cmd(key_roll, key_pitch)
			elif holding:
				_last_key_cmd = _hold_cmd(delta)
			cmd = cmd.lerp(_last_key_cmd, manual)
	else:
		manual = 1.0
		# 方向键接管时仍平滑推杆，短按可给小舵量。
		var pitch_input := key_pitch if keys_active else pitch
		var roll_input := key_roll if keys_active else roll
		var elevator := pitch_input + pitch_trim * (1.0 - absf(pitch_input))
		_manual_stick.x = move_toward(_manual_stick.x, elevator, delta * (7.0 if key_pitch == 0.0 else 4.5))
		_manual_stick.y = move_toward(_manual_stick.y, roll_input, delta * (8.0 if key_roll == 0.0 else 5.5))
		cmd = Vector3(_manual_stick.x, _manual_stick.y, 0.0)

	ac.cmd_elevator = cmd.x
	ac.cmd_aileron = cmd.y
	ac.cmd_rudder = clampf(cmd.z + _rudder_smooth, -1.0, 1.0)


func _update_mode(delta: float, keys_active: bool) -> void:
	if not assist_enabled:
		holding = false
		return
	if aircraft.on_ground:
		holding = false
		_keys_were_active = false
		_hold_left = 0.0
		manual = move_toward(manual, 0.0, delta * 6.0)
		return
	if keys_active:
		holding = false
		_keys_were_active = true
		manual = move_toward(manual, 1.0, delta * 10.0)
		return
	if _keys_were_active:
		# 刚松开方向键：锁存当前姿态，保持一段时间
		_keys_were_active = false
		holding = true
		_hold_bank = aircraft.bank_angle
		_hold_pitch = aircraft.pitch_angle
		_hold_stick = mouse_stick
		var unusual := maxf(smoothstep(deg_to_rad(35.0), deg_to_rad(65.0), absf(_hold_bank)),
				smoothstep(deg_to_rad(25.0), deg_to_rad(45.0), absf(_hold_pitch)))
		_hold_left = lerpf(0.5, 4.0, unusual)
	if holding:
		_hold_left -= delta
		# 鼠标明显移动 = 玩家想重新接管方向
		if _hold_left <= 0.0 or mouse_stick.distance_to(_hold_stick) > 0.15:
			holding = false
	manual = move_toward(manual, 1.0 if holding else 0.0, delta * (10.0 if holding else 2.5))


## 自动驾驶给出航向和航迹角，复用平衡机翼、迎角保护和抬轮控制。
func steer_toward(direction: Vector3, delta: float) -> void:
	var nose := -aircraft.global_basis.z
	var yaw_offset := angle_difference(atan2(nose.x, -nose.z), atan2(direction.x, -direction.z))
	var flight_path_pitch := atan2(direction.y, Vector2(direction.x, direction.z).length())
	var commands := _instructor_ground(delta, flight_path_pitch > -0.1) if aircraft.on_ground else _instructor_air(delta, yaw_offset, flight_path_pitch)
	aircraft.cmd_elevator = commands.x
	aircraft.cmd_aileron = commands.y
	aircraft.cmd_rudder = commands.z


## 机体轴角速度：(滚转右为正, 俯仰抬头为正, 偏航右为正)
func _body_rates() -> Vector3:
	var w := aircraft.global_basis.transposed() * aircraft.angular_velocity
	return Vector3(-w.z, w.x, -w.y)


## 目标俯仰角速度 → 升降舵（按机体俯仰动力学反解）
func _elevator_for(q_cmd: float, q_rate: float) -> float:
	var ac := aircraft
	var speed := maxf(ac.airspeed, 20.0)
	var q_dyn := 0.5 * Aircraft.RHO * speed * speed
	var q_tail := maxf(ac.tail_dynamic_pressure(), 20.0)
	var q_dot_cmd := 8.0 * (q_cmd - q_rate)
	var cm_free := (q_dyn / q_tail) * (Aircraft.CM0 + Aircraft.CM_ALPHA * ac.alpha + Aircraft.CM_FLAP * ac.flaps)
	cm_free += Aircraft.CM_Q * q_rate * Aircraft.WING_CHORD / (2.0 * maxf(ac.tail_speed, 8.0))
	var e := (Aircraft.I_PITCH * q_dot_cmd / (q_tail * Aircraft.WING_AREA * Aircraft.WING_CHORD) - cm_free) / ((-Aircraft.CM_DE) * Aircraft.SURF_MAX)
	return clampf(e, -1.0, 1.0)


## 迎角保护：接近失速迎角时削减拉杆指令
func _alpha_guard(q_cmd: float) -> float:
	var a := aircraft.alpha
	if a > 0.185:
		q_cmd = minf(q_cmd, (0.185 - a) * 10.0)
	elif a < -0.17:
		q_cmd = maxf(q_cmd, (-0.17 - a) * 10.0)
	return q_cmd


## 操纵杆或方向键：滚转/俯仰角速度指令
func _rate_cmd(roll: float, pitch: float) -> Vector3:
	var ac := aircraft
	var r := _body_rates()
	var speed := maxf(ac.airspeed, 20.0)
	var p_cmd := roll * deg_to_rad(115.0) * lerpf(0.55, 1.0, smoothstep(30.0, 65.0, speed))
	var ail := clampf(p_cmd / (0.0428 * speed) + (p_cmd - r.x) * 2.0, -1.0, 1.0)
	var q_lim := minf(deg_to_rad(58.0), 6.0 * Aircraft.G / speed)
	var q_cmd := _alpha_guard(pitch * q_lim)
	return Vector3(_elevator_for(q_cmd, r.y), ail, 0.0)


## 姿态保持：稳住松手瞬间的坡度与俯仰角
func _hold_cmd(delta: float) -> Vector3:
	var ac := aircraft
	var r := _body_rates()
	# 速度太低而机头还抬着：慢慢放低机头，避免失速
	if ac.airspeed < 1.2 * ac.stall_speed() and _hold_pitch > 0.1 and ac.pitch_angle > -0.3:
		_hold_pitch = move_toward(_hold_pitch, 0.1, delta * 0.6)
	# 机头接近垂直时坡度角无意义，只阻尼滚转
	var bank_w := 1.0 - smoothstep(deg_to_rad(50.0), deg_to_rad(75.0), absf(ac.pitch_angle))
	var ail_hold := clampf((_hold_bank - ac.bank_angle) * 2.6 - r.x * 0.9, -1.0, 1.0)
	var ail := lerpf(-r.x * 0.9, ail_hold, bank_w)
	var q_cmd := clampf((_hold_pitch - ac.pitch_angle) * 2.2, -0.7, 0.7)
	return Vector3(_elevator_for(_alpha_guard(q_cmd), r.y), ail, 0.0)


## 地面：机翼保持水平；速度够了且油门足够时自动抬轮到 8°
func _instructor_ground(delta: float, allow_rotate: bool) -> Vector3:
	var ac := aircraft
	var w := ac.global_basis.transposed() * ac.angular_velocity
	var pitch_des := 0.0
	var rotating := ac.airspeed > Aircraft.ROTATE_SPEED and ac.engine_power > 0.55 and allow_rotate
	if rotating:
		pitch_des = deg_to_rad(8.0)
		# 主轮离重心很近，抬轮要克服机头下压的力矩：加积分项把升降舵顶上去
		_rot_int = clampf(_rot_int + (pitch_des - ac.pitch_angle) * delta * 4.0, 0.0, 0.5)
	else:
		_rot_int = move_toward(_rot_int, 0.0, delta * 2.0)
	var elev := clampf((pitch_des - ac.pitch_angle) * 1.5 + _rot_int - w.x * 0.8, -0.4, 0.85)
	var ail := clampf(-ac.bank_angle * 2.5 + w.z * 0.9, -1.0, 1.0)
	return Vector3(elev, ail, 0.0)


## 空中：坡度跟随航向偏移，航迹角跟随指向俯仰
func _instructor_air(delta: float, yaw_offset: float, flight_path_pitch: float) -> Vector3:
	var ac := aircraft
	var v := ac.linear_velocity
	var ground_speed := maxf(v.length(), 1.0)
	var speed := maxf(ac.airspeed, 1.0)
	var r := _body_rates()
	var bank := ac.bank_angle
	var vs := ac.stall_speed()
	var gamma := asin(clampf(v.y / ground_speed, -1.0, 1.0))
	# 实测航迹角速度：迎角内环的前馈。速度不够、升力不足时它会变负，
	# 机头就不会再跟着「想要的」航迹角速度往上抬，也就不会拖进失速。
	var raw_dot := clampf((gamma - _prev_gamma) / maxf(delta, 0.001), -1.5, 1.5)
	_prev_gamma = gamma
	_gamma_dot = lerpf(_gamma_dot, raw_dot, 1.0 - exp(-delta * 12.0))

	# ── 横向：航向偏移 → 目标坡度 → 副翼 ──
	var slow_bank := lerpf(deg_to_rad(18.0), deg_to_rad(35.0), smoothstep(vs, 1.35 * vs, speed))
	var bank_max := lerpf(slow_bank, deg_to_rad(72.0), smoothstep(1.3 * vs, 2.6 * vs, speed))
	var bank_des := clampf(yaw_offset * 1.8, -bank_max, bank_max)
	var aileron := clampf((bank_des - bank) * 2.6 - r.x * 0.9, -1.0, 1.0)

	# ── 纵向：指向俯仰 → 目标航迹角 ──
	var gamma_des := flight_path_pitch
	if ac.agl < 60.0 and ac.engine_power > 0.6 and flight_path_pitch > -0.15:
		gamma_des = maxf(gamma_des, deg_to_rad(7.0))  # 起飞后保持爬升
	if ac.agl < 40.0:
		# 近地保护：离地越近，允许的下降率越小（自动拉平）
		var vy_min := -(1.0 + 0.3 * ac.agl)
		gamma_des = maxf(gamma_des, asin(clampf(vy_min / ground_speed, -1.0, 0.0)))
	var gamma_dot := clampf((gamma_des - gamma) * 1.8, -0.45, 0.35)

	# 目标载荷因数 → 目标迎角（留失速余量）
	var cos_bank := cos(bank)
	var denom := cos_bank
	if absf(denom) < 0.3:
		denom = 0.3 if denom >= 0.0 else -0.3
	var n_des := (ground_speed * gamma_dot + Aircraft.G * cos(gamma)) / (Aircraft.G * denom)
	var n_max := minf(6.0, 0.8 * (speed / vs) * (speed / vs))
	n_des = clampf(n_des, -3.0, n_max)
	var q_dyn := 0.5 * Aircraft.RHO * speed * speed
	var cl_des := n_des * Aircraft.MASS * Aircraft.G / maxf(q_dyn * Aircraft.WING_AREA, 1.0)
	var a_des := clampf((cl_des - Aircraft.CL0 - Aircraft.FLAP_CL * ac.flaps) / Aircraft.CL_ALPHA, -0.17, 0.19)

	# 俯仰角速度指令 → 反解升降舵
	var turn_ff := Aircraft.G / maxf(speed, 25.0) * sin(bank) * tan(clampf(bank, -1.3, 1.3))
	var q_cmd := _gamma_dot * cos_bank + turn_ff + 4.0 * (a_des - ac.alpha)
	var elevator := _elevator_for(q_cmd, r.y)

	# ── 方向舵：自动协调（消除侧滑）──
	var rudder := clampf(ac.beta * 3.8, -0.7, 0.7)
	return Vector3(elevator, aileron, rudder)
