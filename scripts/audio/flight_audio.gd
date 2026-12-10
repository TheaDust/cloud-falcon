extends Node
## 程序化音效：发动机、风噪、起落架接地与滚动、告警和战斗音效。
## 全部运行时合成，不依赖任何音频文件。

const TOUCHDOWN_TIME := 0.24

var aircraft: Node
var camera_rig: Node
var weather: Node
var combat: Node
var muted := false

var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback
var _mix := 22050.0
var _phase := 0.0
var _lp := 0.0
var _lp2 := 0.0
var _lp_out_l := 0.0
var _lp_out_r := 0.0
var _beep_t := 0.0
var _tone_t := 0.0
var _tone_freq := 0.0
var _tone_sweep := 0.0
var _tone_amp := 0.0
var _tone_phase := 0.0
var _crash_t := 0.0
var _touchdown_t := 0.0
var _touchdown_strength := 0.0
var _weapon_t := 0.0
var _guided_sound := false
var _radio_t := 0.0
var _radio_phase := 0.0
var _gear_clunk_t := 0.0
var _gear_was_moving := false
var _mech_phase := 0.0
var _lock_t := 0.0
var _lock_phase := 0.0
var _doppler_phase := 0.0
var _heart_t := 0.0
var _rain_drop_l := 0.0
var _rain_drop_r := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = _mix
	gen.buffer_length = 0.12
	_player = AudioStreamPlayer.new()
	_player.stream = gen
	_player.volume_db = -6.0
	add_child(_player)
	_player.play()
	_playback = _player.get_stream_playback() as AudioStreamGeneratorPlayback


func _exit_tree() -> void:
	_player.stop()
	_playback = null


func stunt_chime() -> void:
	_tone_t = 0.28
	_tone_freq = 660.0
	_tone_sweep = (990.0 - 660.0) / 0.28
	_tone_amp = 0.15
	_tone_phase = 0.0


func crash() -> void:
	clear_touchdown()
	_crash_t = 1.4


func touchdown(strength: float) -> void:
	if not muted:
		_touchdown_strength = strength
		_touchdown_t = TOUCHDOWN_TIME


func clear_touchdown() -> void:
	_touchdown_t = 0.0


func weapon(guided: bool) -> void:
	if not guided and _guided_sound and _weapon_t > 0.0:
		return
	_guided_sound = guided
	_weapon_t = 0.34 if guided else 0.075


func hit_warning() -> void:
	_tone_t = 0.33
	_tone_freq = 420.0
	_tone_sweep = -230.0
	_tone_amp = 0.26
	_tone_phase = 0.0


func radio_beep() -> void:
	_radio_t = 0.095
	_radio_phase = 0.0


func _process(_delta: float) -> void:
	if muted:
		clear_touchdown()
		return
	if _playback == null:
		return
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	var rpm := 0.0
	var speed := 0.0
	var stall_amp := 0.0
	var roll_amp := 0.0
	var crashed := false
	var airbrake_amp := 0.0
	var gear_motor_amp := 0.0
	var flap_motor_amp := 0.0
	if aircraft != null:
		rpm = aircraft.engine_power * aircraft.engine_health
		speed = aircraft.airspeed
		crashed = aircraft.is_crashed
		if aircraft.stall_warning and not crashed:
			stall_amp = lerpf(0.08, 0.18, aircraft.stall_buffet)
		if aircraft.on_ground and not crashed:
			var velocity: Vector3 = aircraft.linear_velocity
			roll_amp = 0.15 * smoothstep(2.0, 34.0, Vector2(velocity.x, velocity.z).length())
		if not crashed:
			var gear_moving: bool = aircraft.gear_extension > 0.002 and aircraft.gear_extension < 0.998
			if _gear_was_moving and not gear_moving:
				_gear_clunk_t = 0.14
			_gear_was_moving = gear_moving
			if gear_moving:
				gear_motor_amp = 0.055
			if absf(aircraft.flaps - aircraft.flap_target) > 0.01:
				flap_motor_amp = 0.032
			if aircraft.airbrake > 0.02:
				airbrake_amp = aircraft.airbrake * smoothstep(20.0, 75.0, speed) * 0.16

	var in_cockpit := false
	var g_abs := 0.0
	var cam_pos := Vector3.ZERO
	var cam_right := Vector3.RIGHT
	if camera_rig != null:
		in_cockpit = camera_rig.mode == 1
		g_abs = absf(camera_rig.g_effect)
		if camera_rig.camera != null:
			cam_pos = camera_rig.camera.global_position
			cam_right = camera_rig.camera.global_basis.x

	var rain_level := 0.0
	if weather != null:
		rain_level = weather.rain_intensity

	var lock_mode := 0
	var lock_frac := 0.0
	var flyby_amp := 0.0
	var flyby_pan := 0.0
	var flyby_freq := 145.0
	if combat != null and combat.enabled and not crashed:
		if combat.lock_progress > 0.0:
			lock_frac = clampf(combat.lock_progress / combat.LOCK_TIME, 0.0, 1.0)
			lock_mode = 2 if lock_frac >= 0.999 else 1
		if combat.enemy != null and combat.enemy.visible and not combat.enemy.is_crashed:
			var rel: Vector3 = combat.enemy.global_position - cam_pos
			var dist := rel.length()
			if dist > 1.0 and dist < 280.0:
				var dir := rel / dist
				flyby_amp = pow(1.0 - dist / 280.0, 1.6) * 0.24
				flyby_pan = clampf(dir.dot(cam_right), -0.95, 0.95)
				var own_vel: Vector3 = aircraft.linear_velocity if aircraft != null else Vector3.ZERO
				var closing: float = (own_vel - combat.enemy.linear_velocity).dot(dir)
				var doppler := clampf(340.0 / maxf(340.0 - closing, 180.0), 0.70, 1.45)
				flyby_freq = 140.0 * doppler

	var f0 := 26.0 + 60.0 * rpm
	var eng_amp := 0.0 if crashed else 0.10 + 0.20 * rpm
	var wind_amp := 0.0 if crashed else minf(0.00004 * speed * speed, 0.26)
	if in_cockpit:
		eng_amp *= 0.85
		wind_amp *= 0.65
	var dt := 1.0 / _mix
	var inc := TAU * f0 * dt
	var rain_chance := (0.0022 + 0.0038 * clampf(speed / 70.0, 0.0, 1.0)) * rain_level if (in_cockpit and rain_level > 0.02 and not crashed) else 0.0
	var out_lp_alpha := clampf(lerpf(0.45 if in_cockpit else 0.92, 0.14, clampf(g_abs, 0.0, 1.0)), 0.10, 0.95)
	var heart_period := lerpf(0.70, 0.46, g_abs)
	var lock_freq := lerpf(540.0, 880.0, lock_frac) if lock_mode == 1 else 980.0
	var lock_rate := lerpf(5.0, 12.0, lock_frac)
	var flyby_l := flyby_amp * (0.5 - 0.45 * flyby_pan)
	var flyby_r := flyby_amp * (0.5 + 0.45 * flyby_pan)

	for i in frames:
		var s := 0.0
		if eng_amp > 0.0:
			_phase += inc
			if _phase > TAU:
				_phase -= TAU
			s += eng_amp * (0.45 * sin(_phase) + 0.30 * sin(_phase * 2.0 + 0.3) + 0.16 * sin(_phase * 3.0 + 1.1) + 0.22 * sin(_phase * 0.5))
		var white := _rng.randf() * 2.0 - 1.0
		_lp += (white - _lp) * 0.10
		_lp2 += (white - _lp2) * 0.45
		if wind_amp > 0.0:
			s += wind_amp * (_lp * 2.2 + _lp2 * 0.35)
		if airbrake_amp > 0.0:
			s += airbrake_amp * (_lp2 - _lp) * 1.4
		if roll_amp > 0.0:
			s += roll_amp * (_lp * 2.7 + _lp2 * 0.4)
		if gear_motor_amp > 0.0 or flap_motor_amp > 0.0:
			var m_freq := 165.0 if gear_motor_amp > 0.0 else 235.0
			_mech_phase += TAU * m_freq * dt
			if _mech_phase > TAU:
				_mech_phase -= TAU
			s += (gear_motor_amp + flap_motor_amp) * (0.6 * sin(_mech_phase) + 0.3 * sin(_mech_phase * 2.1))
		if _gear_clunk_t > 0.0:
			_gear_clunk_t -= dt
			var ce := clampf(_gear_clunk_t / 0.14, 0.0, 1.0)
			s += 0.24 * ce * ce * (sin(TAU * 95.0 * (0.14 - _gear_clunk_t)) + _lp * 0.5)
		if _touchdown_t > 0.0:
			var elapsed := TOUCHDOWN_TIME - _touchdown_t
			var tail := _touchdown_t / TOUCHDOWN_TIME
			var thump := sin(TAU * 70.0 * elapsed) * tail * tail
			var tire := (_lp2 - _lp) * maxf(1.0 - elapsed / 0.09, 0.0)
			s += lerpf(0.15, 0.65, _touchdown_strength) * (0.55 * thump + 0.60 * tire)
			_touchdown_t -= dt
		if _crash_t > 0.0:
			_crash_t -= dt
			var e := clampf(_crash_t / 1.4, 0.0, 1.0)
			s += (white * 0.5 + _lp * 1.5) * e * e * 0.9 + 0.5 * e * sin(_crash_t * TAU * 55.0)

		var sl := s
		var sr := s
		if rain_chance > 0.0:
			if _rng.randf() < rain_chance:
				_rain_drop_l = 0.095 + _rng.randf() * 0.055
			if _rng.randf() < rain_chance:
				_rain_drop_r = 0.095 + _rng.randf() * 0.055
			if _rain_drop_l > 0.0:
				sl += _rain_drop_l * (_lp2 - _lp) * 2.2
				_rain_drop_l = maxf(0.0, _rain_drop_l - dt * 4.5)
			if _rain_drop_r > 0.0:
				sr += _rain_drop_r * (_lp2 - _lp) * 2.2
				_rain_drop_r = maxf(0.0, _rain_drop_r - dt * 4.5)

		if flyby_amp > 0.0:
			_doppler_phase += TAU * flyby_freq * dt
			if _doppler_phase > TAU:
				_doppler_phase -= TAU
			var fw := sin(_doppler_phase) * 0.65 + _lp * 1.35
			sl += fw * flyby_l
			sr += fw * flyby_r

		_lp_out_l += (sl - _lp_out_l) * out_lp_alpha
		_lp_out_r += (sr - _lp_out_r) * out_lp_alpha
		sl = _lp_out_l
		sr = _lp_out_r

		# 武器、告警、锁定音、心跳与无线电不受座舱/黑视滤波压制
		var ui_s := 0.0
		if _weapon_t > 0.0:
			_weapon_t -= dt
			if _guided_sound:
				ui_s += (_lp + sin(2800.0 * _weapon_t * _weapon_t) * 0.6) * _weapon_t * 0.75
			else:
				ui_s += (_lp * 2.0 + white * 0.35) * clampf(_weapon_t / 0.06, 0.0, 1.0) * 0.48
		if stall_amp > 0.0:
			_beep_t += dt
			if _beep_t > 0.26:
				_beep_t -= 0.26
			if _beep_t < 0.13:
				ui_s += stall_amp * sin(_beep_t * TAU * 920.0)
		if lock_mode > 0:
			_lock_t += dt
			_lock_phase += TAU * lock_freq * dt
			if _lock_phase > TAU:
				_lock_phase -= TAU
			var gate := true if lock_mode == 2 else fmod(_lock_t * lock_rate, 1.0) < 0.55
			if gate:
				ui_s += (0.048 if lock_mode == 2 else 0.042) * sin(_lock_phase)
		else:
			_lock_t = 0.0
		if _tone_t > 0.0:
			_tone_t -= dt
			_tone_freq += _tone_sweep * dt
			_tone_phase += TAU * _tone_freq * dt
			if _tone_phase > TAU:
				_tone_phase -= TAU
			ui_s += _tone_amp * clampf(_tone_t / 0.06, 0.0, 1.0) * sin(_tone_phase)
		if _radio_t > 0.0:
			_radio_t -= dt
			_radio_phase += TAU * 1180.0 * dt
			if _radio_phase > TAU:
				_radio_phase -= TAU
			var re := clampf(_radio_t / 0.095, 0.0, 1.0)
			ui_s += (0.045 * sin(_radio_phase) + 0.055 * white * (re * re))
		if g_abs > 0.18 and not crashed:
			_heart_t += dt
			if _heart_t >= heart_period:
				_heart_t -= heart_period
			if _heart_t < 0.14:
				var hb := (1.0 - _heart_t / 0.14)
				ui_s += 0.16 * clampf((g_abs - 0.18) / 0.82, 0.0, 1.0) * hb * sin(TAU * 48.0 * _heart_t)

		sl = clampf(sl + ui_s, -0.95, 0.95)
		sr = clampf(sr + ui_s, -0.95, 0.95)
		_playback.push_frame(Vector2(sl, sr))
