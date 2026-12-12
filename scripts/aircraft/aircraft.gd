extends RigidBody3D
## 螺旋桨特技飞机：六自由度气动模型。
##
## 机体坐标：+X 右翼，+Y 向上，-Z 机头。
## 升力/阻力/侧力与三轴力矩按迎角、侧滑角、角速度算出，交给物理引擎积分；
## 起落架是三根射线弹簧阻尼支柱 + 轮胎摩擦（纵向滚动阻力/刹车、侧向抓地）。
## 地面用解析高度查询而不是碰撞体，结果确定且不会穿透。

signal crashed(reason: String)
signal touched_down(sink_rate: float, speed: float)
signal lifted_off

enum LandingSurface { RUNWAY, ROAD, FIELD }

const G := 9.81
const RHO := 1.225
const MASS := 900.0
const WING_AREA := 10.5
const WING_SPAN := 8.0
const WING_CHORD := 1.3
const I_PITCH := 2200.0
const I_YAW := 2600.0
const I_ROLL := 1300.0

# ── 升阻力 ──
const CL0 := 0.25
const CL_ALPHA := 4.6
const ALPHA_STALL := 0.262  # 15°
const CD0 := 0.032
const K_INDUCED := 0.065
const FLAP_CL := 0.38
const FLAP_CD := 0.045
const AIRBRAKE_CD := 0.075

# ── 力矩系数（每弧度）──
const CM0 := 0.0
const CM_ALPHA := -0.9
const CM_Q := -22.0
const CM_DE := -0.85
const CM_FLAP := -0.04
const CL_BETA := -0.08
const CL_P := -0.45
const CL_DA := 0.22
const CL_R := 0.08
const CN_BETA := 0.12
const CN_R := -0.14
const CN_DR := -0.09
const CN_DA := -0.012
const CY_BETA := -0.9
const SURF_MAX := 0.35  # 舵面最大偏角（弧度）

# ── 动力 ──
const POWER := 220000.0
const PROP_EFF := 0.80
const THRUST_STATIC := 3800.0
const PROP_DISC_AREA := 2.84
const PROP_OMEGA := 283.0
const PROP_CENTER := Vector3(0.0, 0.19, -3.16)
const PROP_YAW_ARM := 0.30

# ── 起落架 ──
const GEAR := [
	{"pos": Vector3(-1.25, -0.55, 0.15), "k": 16000.0, "c": 2500.0, "len": 1.2, "nose": false},
	{"pos": Vector3(1.25, -0.55, 0.15), "k": 16000.0, "c": 2500.0, "len": 1.2, "nose": false},
	# 前轮承受刹车时的载荷转移。提高阻尼，避免停稳后回弹导致机尾触地。
	{"pos": Vector3(0.0, -0.55, -1.90), "k": 7000.0, "c": 2700.0, "len": 1.09, "nose": true},
]
## 静置时重心离地高度（主轮压缩 0.256 m、前轮 0.092 m，机头微抬约 1.5°）
const REST_HEIGHT := 1.495
const GEAR_TRAVEL_TIME := 1.25
const PARKING_HOLD_SPEED := 0.2  ## 车轮近乎静止时进入静摩擦保持（m/s）
const ROAD_IMPACT_LIMIT := 5.0  ## 机轮相对于地表的法向速度（m/s）
const FIELD_IMPACT_LIMIT := 2.8

# ── 机体外形检查点（触地即坠毁）──
const HULL_POINTS := [
	PROP_CENTER + Vector3(0.0, -0.21, 0.18),  # 机头
	PROP_CENTER + Vector3.DOWN,  # 桨盘下缘
	Vector3(0.0, 0.35, 4.30),    # 尾锥
	Vector3(0.0, 1.45, 4.00),    # 垂尾顶
	Vector3(-4.0, 0.05, 0.20),   # 左翼尖
	Vector3(4.0, 0.05, 0.20),    # 右翼尖
	Vector3(0.0, -0.62, -0.30),  # 机腹
]

## 失速速度（襟翼全放、1g）
const STALL_SPEED := 27.6
## 抬轮速度
const ROTATE_SPEED := 31.0

# ── 操纵输入（由飞行教官 / 玩家写入）──
var cmd_elevator := 0.0  ## -1 推杆（低头）… +1 拉杆（抬头）
var cmd_aileron := 0.0   ## -1 左滚 … +1 右滚
var cmd_rudder := 0.0    ## -1 左 … +1 右
var throttle := 0.0      ## 0..1
var flap_target := 0.0   ## 0 / 0.5 / 1
var brake_input := 0.0   ## 0..1：机轮刹车（地面）/ 减速板（空中）

# ── 状态 ──
var engine_power := 0.0
var flaps := 0.0
var airbrake := 0.0
var parking_brake := true
var is_crashed := false
var integrity := 1.0
var engine_health := 1.0
var control_health := 1.0
var wind_velocity := Vector3.ZERO  ## 空气在世界坐标中的速度，m/s
var runway_wetness := 0.0
var gear_target_down := true
var gear_extension := 1.0

# ── 遥测 ──
var airspeed := 0.0
var alpha := 0.0
var beta := 0.0
var g_load := 1.0
var agl := 0.0
var on_ground := true
var ground_time := 0.0
var air_time := 0.0
var vertical_speed := 0.0
var heading := 0.0
var pitch_angle := 0.0
var bank_angle := 0.0
var stall_warning := false
var stall_buffet := 0.0
var tail_speed := 0.0
var gear_compression: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0])
var landing_surface := LandingSurface.RUNWAY

var terrain: Node3D  # 需提供 surface_at(x, z) 与 data.normal_at / data.on_runway / data.on_road

var _prev_vy := 0.0
var _stopped_time := 0.0
var _took_off_reported := false


func _ready() -> void:
	mass = MASS
	inertia = Vector3(I_PITCH, I_YAW, I_ROLL)
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.ZERO
	can_sleep = false
	# Godot 默认带 0.1 的线性阻尼，对飞机来说相当于凭空多出几倍阻力，必须关掉
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	# 机身碰撞体只用于给物理引擎提供质量属性；地形不参与碰撞（走解析查询），
	# 所以放在一个没有任何物体使用的层上。
	collision_layer = 8
	collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.0, 1.0, 6.0)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)


# ───────────────────────── 气动系数 ─────────────────────────

## 失速后分离的气流比例，随局部迎角增长。
static func _separated_flow(local_alpha: float) -> float:
	return smoothstep(ALPHA_STALL, ALPHA_STALL + 0.10, absf(local_alpha))


## 失速后的附加阻力
static func stall_drag(a: float) -> float:
	var s := smoothstep(ALPHA_STALL - 0.02, ALPHA_STALL + 0.12, absf(a))
	return s * 1.6 * sin(a) * sin(a)


## 当前襟翼构型下、平飞 1g 时的失速参考空速。
func stall_speed() -> float:
	var max_lift := CL0 + CL_ALPHA * ALPHA_STALL + FLAP_CL * flaps
	return sqrt(2.0 * MASS * G / (RHO * WING_AREA * max_lift))


## 尾翼处有效动压（含滑流修正）；教官反解升降舵时也用它
func tail_dynamic_pressure() -> float:
	var q := 0.5 * RHO * airspeed * airspeed
	return q + 0.4 * (0.5 * RHO * tail_speed * tail_speed - q)


# ───────────────────────── 每物理帧 ─────────────────────────

func _physics_process(delta: float) -> void:
	if is_crashed:
		return
	_step_engine(delta)
	gear_extension = move_toward(gear_extension, 1.0 if gear_target_down else 0.0, delta / GEAR_TRAVEL_TIME)
	_step_aero()
	var was_airborne := not on_ground
	var report_touchdown := air_time > 1.0
	var sink := -_prev_vy
	var impact := _step_gear(delta)
	_update_telemetry(delta)
	_check_crash()
	if was_airborne and on_ground and not is_crashed:
		if landing_surface == LandingSurface.FIELD and impact > FIELD_IMPACT_LIMIT:
			_crash("野地迫降冲击过大")
		elif landing_surface == LandingSurface.ROAD and impact > ROAD_IMPACT_LIMIT:
			_crash("公路迫降冲击过大")
		elif report_touchdown:
			touched_down.emit(sink, linear_velocity.length())


func _step_engine(delta: float) -> void:
	engine_power = move_toward(engine_power, throttle, delta / 0.7)
	flaps = move_toward(flaps, flap_target, delta / 1.5)
	var want_airbrake := 1.0 if (brake_input > 0.5 and not on_ground) else 0.0
	airbrake = move_toward(airbrake, want_airbrake, delta / 0.4)


func _step_aero() -> void:
	var b := global_basis
	var v := linear_velocity - wind_velocity
	var speed := v.length()
	airspeed = speed
	var v_body := b.transposed() * v
	var u := -v_body.z   # 前向
	var vr := v_body.x   # 右向
	var vu := v_body.y   # 向上
	if speed > 3.0:
		alpha = atan2(-vu, maxf(u, 0.5))
		beta = atan2(vr, sqrt(u * u + vu * vu) + 0.01)
	else:
		alpha = 0.0
		beta = 0.0

	var q := 0.5 * RHO * speed * speed
	var w := b.transposed() * angular_velocity
	var p_rate := -w.z  # 滚转（右滚为正）
	var q_rate := w.x   # 俯仰（抬头为正）
	var r_rate := -w.y  # 偏航（右转为正）
	var v_eff := maxf(speed, 8.0)
	# 侧滑遇到上反角、滚转中的下沉翼，都有更大的局部迎角。
	var wing_offset := clampf(0.11 * beta + p_rate * WING_SPAN * 0.22 / v_eff, -0.12, 0.12)
	var left_flow := _separated_flow(alpha - wing_offset)
	var right_flow := _separated_flow(alpha + wing_offset)
	var separated := (left_flow + right_flow) * 0.5
	var peak_alpha := absf(alpha) + absf(wing_offset)
	stall_buffet = smoothstep(ALPHA_STALL - 0.06, ALPHA_STALL + 0.07, peak_alpha)
	var attached_lift := CL0 + CL_ALPHA * alpha + FLAP_CL * flaps
	var separated_lift := 1.1 * sin(2.0 * alpha) + 0.35 * FLAP_CL * flaps
	var lift_loss := attached_lift - separated_lift
	# 地面效应：贴近地面时升力增加、诱导阻力减小
	var ge := 1.0 + 0.22 * pow(clampf(1.0 - agl / (WING_SPAN * 0.8), 0.0, 1.0), 2.0)
	var cl := lerpf(attached_lift, separated_lift, separated) * ge
	var cd_stall := (stall_drag(alpha - wing_offset) + stall_drag(alpha + wing_offset)) * 0.5
	var cd := CD0 + K_INDUCED * cl * cl / ge + FLAP_CD * flaps + AIRBRAKE_CD * airbrake + cd_stall
	cd += (1.0 - integrity) * 0.04
	cd -= 0.006 * (1.0 - gear_extension)

	var fwd := -b.z
	var right := b.x
	var up := b.y
	var f_aero := Vector3.ZERO
	if speed > 0.5:
		var vel_dir := v / speed
		var lift_dir := right.cross(vel_dir).normalized()
		f_aero = lift_dir * (q * WING_AREA * cl)
		f_aero -= vel_dir * (q * WING_AREA * cd)
		f_aero -= right * (q * WING_AREA * (-CY_BETA) * beta)

	# 螺旋桨推力：低速受静推力限制，高速受功率限制
	var u_pos := maxf(u, 0.0)
	var effective_power := engine_power * engine_health
	var thrust := minf(THRUST_STATIC, PROP_EFF * POWER / maxf(u_pos, 1.0)) * effective_power * (1.0 - 0.15 * airbrake)
	# 滑流：螺旋桨后方气流更快，尾翼舵效提高（尾翼只有一部分浸在滑流里，取 40%）
	tail_speed = sqrt(u_pos * u_pos + 2.0 * thrust / (RHO * PROP_DISC_AREA))
	var q_tail := tail_dynamic_pressure()

	var vt := maxf(tail_speed, 8.0)

	var m_pitch := q * WING_AREA * WING_CHORD * (CM0 + CM_ALPHA * alpha + CM_FLAP * flaps)
	m_pitch += q_tail * WING_AREA * WING_CHORD * (CM_Q * q_rate * WING_CHORD / (2.0 * vt) + (-CM_DE) * SURF_MAX * cmd_elevator * control_health)
	var aileron := cmd_aileron * control_health * lerpf(1.0, 0.38, separated)
	var m_roll := q * WING_AREA * WING_SPAN * (CL_BETA * beta + CL_P * p_rate * WING_SPAN / (2.0 * v_eff) + CL_R * r_rate * WING_SPAN / (2.0 * v_eff) + CL_DA * SURF_MAX * aileron)
	# 半翼升力损失的差值在约四分之一翼展处形成掉翼力矩。
	m_roll += q * WING_AREA * WING_SPAN * 0.125 * ge * lift_loss * (right_flow - left_flow)
	m_roll -= POWER * effective_power / PROP_OMEGA * 0.3  # 螺旋桨反扭矩：向左滚
	var adverse_yaw := CN_DA * SURF_MAX * aileron * lerpf(0.8, 1.7, smoothstep(0.3, 1.2, absf(cl)))
	var m_yaw := q * WING_AREA * WING_SPAN * (CN_BETA * beta + adverse_yaw)
	m_yaw -= thrust * PROP_YAW_ARM * sin(alpha)  # 大迎角、高动力时螺旋桨推力不对称
	m_yaw += q_tail * WING_AREA * WING_SPAN * (CN_R * r_rate * WING_SPAN / (2.0 * vt) + (-CN_DR) * SURF_MAX * cmd_rudder * control_health)

	# 驻车时地面约束抵消阵风载荷，避免停稳的飞机被侧风掀翻。
	if not (parking_brake and axis_lock_linear_x and throttle <= 0.15):
		apply_central_force(f_aero + fwd * thrust)
		apply_torque(b * Vector3(m_pitch, -m_yaw, -m_roll))
	g_load = f_aero.dot(up) / (MASS * G)


func nose_steer_angle(speed: float) -> float:
	return -cmd_rudder * lerpf(0.60, 0.07, smoothstep(8.0, 36.0, speed))


func toggle_gear() -> bool:
	if on_ground and gear_target_down:
		return false
	gear_target_down = not gear_target_down
	return true


func gear_label() -> String:
	if gear_target_down:
		return "已放下" if gear_extension == 1.0 else "放下中"
	return "已收起" if gear_extension == 0.0 else "收起中"


func _step_gear(delta: float) -> float:
	var b := global_basis
	var v := linear_velocity
	var speed := v.length()
	var wheel_brake := maxf(brake_input, 1.0 if parking_brake else 0.0)
	var any_contact := false
	var contact_surface := LandingSurface.RUNWAY
	var impact := 0.0

	for i in GEAR.size():
		if gear_extension < 1.0:
			gear_compression[i] = 0.0
			continue
		var g: Dictionary = GEAR[i]
		var attach: Vector3 = b * (g.pos as Vector3) + global_position
		var down := -b.y
		var comp := 0.0
		var hit := attach
		var ground_height := 0.0
		if down.y < -0.25:
			ground_height = terrain.surface_at(attach.x, attach.z)
			var t := (attach.y - ground_height) / -down.y
			# 只有轮子够得着地面时才求精确交点。大坡度时支柱几乎横着指，
			# 不加这个判断的话射线会斜射到几百米外的崖壁，把「距离」误当成「压缩量」。
			if t < float(g.len) + 1.0:
				for it in 3:
					hit = attach + down * t
					ground_height = terrain.surface_at(hit.x, hit.z)
					t = (attach.y - ground_height) / -down.y
				comp = float(g.len) - t
		if comp <= 0.0 or ground_height < 0.0:
			gear_compression[i] = 0.0
			continue
		any_contact = true
		gear_compression[i] = comp
		var r := attach - global_position
		var v_point := v + angular_velocity.cross(r)
		var ground_n: Vector3 = terrain.data.normal_at(hit.x, hit.z, 4.0)
		var normal_speed := v_point.dot(ground_n)
		var k: float = g.k
		var c: float = g.c
		var fn := clampf(k * comp - c * normal_speed, 0.0, k * 0.8)

		var wheel_fwd := -b.z
		if g.nose:
			wheel_fwd = wheel_fwd.rotated(b.y, nose_steer_angle(speed))
		wheel_fwd = (wheel_fwd - ground_n * wheel_fwd.dot(ground_n)).normalized()
		var wheel_side := wheel_fwd.cross(ground_n)
		var v_long := v_point.dot(wheel_fwd)
		var v_lat := v_point.dot(wheel_side)
		var runway: bool = terrain.data.on_runway(hit.x, hit.z)
		var road: bool = not runway and terrain.data.on_road(hit.x, hit.z)
		var paved := runway or road
		if not on_ground:
			impact = maxf(impact, -normal_speed)
			if not paved:
				contact_surface = LandingSurface.FIELD
			elif road and contact_surface == LandingSurface.RUNWAY:
				contact_surface = LandingSurface.ROAD
		# 湿路面会降低制动和侧向抓地，滚动阻力仍按地面材质计算。
		var wet := runway_wetness if paved else 0.0
		var rolling := (0.018 if paved else 0.07) * fn
		var brake_grip := lerpf(0.75, 0.48, wet) * fn
		var lateral_grip := lerpf(0.85, 0.58, wet) * fn
		var long_limit := rolling + brake_grip * wheel_brake
		var f_long := -clampf(v_long * 12000.0, -long_limit, long_limit)
		var f_lat := -clampf(v_lat * 9000.0, -lateral_grip, lateral_grip)
		# 刹车和侧向抓地共用轮胎的摩擦椭圆。
		var grip_used := Vector2(f_long / maxf(rolling + brake_grip, 1.0), f_lat / maxf(lateral_grip, 1.0))
		var tire_force := (wheel_fwd * f_long + wheel_side * f_lat) / maxf(grip_used.length(), 1.0)
		apply_force(ground_n * fn + tire_force, r)

	# 接地 / 离地事件
	if any_contact and not on_ground:
		landing_surface = contact_surface
		on_ground = true
		ground_time = 0.0
		_took_off_reported = false
	elif not any_contact and on_ground:
		on_ground = false
		air_time = 0.0
	if on_ground:
		ground_time += delta
	else:
		air_time += delta
		if air_time > 2.0 and ground_time > 0.0 and speed > STALL_SPEED * 1.1 and not _took_off_reported:
			_took_off_reported = true
			lifted_off.emit()

	# 停稳后自动刹住
	if on_ground and speed < 0.6 and throttle < 0.05:
		_stopped_time += delta
		if _stopped_time > 0.8:
			parking_brake = true
	else:
		_stopped_time = 0.0
	if throttle > 0.15:
		parking_brake = false
	var main_wheels_in_contact := gear_compression[0] > 0.0 and gear_compression[1] > 0.0
	_set_ground_hold(main_wheels_in_contact and speed < PARKING_HOLD_SPEED and (parking_brake or brake_input >= 1.0))
	return impact


func _set_ground_hold(held: bool) -> void:
	if axis_lock_linear_x == held:
		return
	# 静摩擦抵消小外力，垂直悬挂仍可活动。
	axis_lock_linear_x = held
	axis_lock_linear_z = held
	axis_lock_angular_y = held


func _update_telemetry(_delta: float) -> void:
	var b := global_basis
	var v := linear_velocity
	vertical_speed = v.y
	_prev_vy = v.y
	var p := global_position
	agl = p.y - maxf(terrain.surface_at(p.x, p.z), 0.0)
	var fwd := -b.z
	heading = fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)
	pitch_angle = asin(clampf(fwd.y, -1.0, 1.0))
	bank_angle = atan2(-b.x.y, b.y.y)
	stall_warning = not on_ground and airspeed > 8.0 and stall_buffet > 0.0


func _check_crash() -> void:
	for i in gear_compression.size():
		if gear_compression[i] > 0.72:
			_crash("重着陆")
			return
	var b := global_basis
	for p: Vector3 in HULL_POINTS:
		var wp: Vector3 = b * p + global_position
		var ground: float = terrain.surface_at(wp.x, wp.z)
		if wp.y < maxf(ground, 0.0) - 0.05:
			var reason := "坠入水中" if ground < 0.0 else "撞击地形"
			if gear_extension < 1.0 and ground >= 0.0 and p.x == 0.0 and p.y < 0.0 and absf(bank_angle) < 0.3 and absf(pitch_angle) < 0.3:
				reason = "起落架未放下"
			_crash(reason)
			return


func _crash(reason: String) -> void:
	if is_crashed:
		return
	is_crashed = true
	integrity = 0.0
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	crashed.emit(reason)


func apply_damage(amount: float, engine: float, controls: float, reason: String) -> void:
	if is_crashed:
		return
	integrity = maxf(0.0, integrity - amount)
	engine_health = maxf(0.0, engine_health - engine)
	control_health = maxf(0.15, control_health - controls)
	if integrity == 0.0:
		_crash(reason)


func repair() -> void:
	integrity = 1.0
	engine_health = 1.0
	control_health = 1.0


## 重置到指定位姿（跑道起点 / 空中出生点）
func reset_to(xf: Transform3D, initial_speed: float = 0.0) -> void:
	is_crashed = false
	repair()
	_set_ground_hold(false)
	freeze = false
	_took_off_reported = false
	cmd_elevator = 0.0
	cmd_aileron = 0.0
	cmd_rudder = 0.0
	throttle = 0.0
	engine_power = 0.0
	flap_target = 0.0
	flaps = 0.0
	airbrake = 0.0
	brake_input = 0.0
	parking_brake = true
	gear_target_down = true
	gear_extension = 1.0
	on_ground = true
	landing_surface = LandingSurface.RUNWAY
	ground_time = 0.0
	air_time = 0.0
	_prev_vy = 0.0
	_stopped_time = 0.0
	gear_compression = PackedFloat32Array([0.0, 0.0, 0.0])
	airspeed = (-xf.basis.z * initial_speed - wind_velocity).length()
	alpha = 0.0
	beta = 0.0
	g_load = 1.0
	vertical_speed = -xf.basis.z.y * initial_speed
	stall_warning = false
	stall_buffet = 0.0
	var rid := get_rid()
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, -xf.basis.z * initial_speed)
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	global_transform = xf
	linear_velocity = -xf.basis.z * initial_speed
	angular_velocity = Vector3.ZERO
	reset_physics_interpolation()
