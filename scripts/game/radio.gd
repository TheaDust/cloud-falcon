extends Node
## 轻量无线电塔台与空情字幕系统：按事件触发并防刷屏，不占用现有特技弹窗。

signal transmitted

const C_TOWER := Color("#7ee3d4")
const C_AWACS := Color("#ffcf78")
const C_ALERT := Color("#ff7d70")
const DEFAULT_DURATION := 4.2

var sender := ""
var text := ""
var color := C_TOWER
var elapsed := 0.0
var duration := DEFAULT_DURATION
var callsign := "苍岭 07"

var _cooldowns: Dictionary = {}
var _active := false


func reset() -> void:
	sender = ""
	text = ""
	elapsed = 0.0
	_active = false
	_cooldowns.clear()


func is_active() -> bool:
	return _active


func progress_alpha() -> float:
	if not _active:
		return 0.0
	var fade_in := clampf(elapsed / 0.18, 0.0, 1.0)
	var fade_out := clampf((duration - elapsed) / 0.55, 0.0, 1.0)
	return fade_in * fade_out


func _process(delta: float) -> void:
	for k: String in _cooldowns.keys():
		_cooldowns[k] = float(_cooldowns[k]) - delta
		if float(_cooldowns[k]) <= 0.0:
			_cooldowns.erase(k)
	if not _active:
		return
	elapsed += delta
	if elapsed >= duration:
		_active = false


func say(from: String, line: String, col: Color = C_TOWER, key: String = "", cooldown: float = 0.0, hold: float = DEFAULT_DURATION) -> bool:
	if key != "" and _cooldowns.has(key):
		return false
	sender = from
	text = line
	color = col
	elapsed = 0.0
	duration = hold
	_active = true
	if key != "" and cooldown > 0.0:
		_cooldowns[key] = cooldown
	transmitted.emit()
	return true


func on_takeoff_ready(airport_label: String, wind: Vector3) -> void:
	var speed := Vector2(wind.x, wind.z).length()
	var wind_info := "地面静风"
	if speed >= 0.4:
		var bearing := posmod(roundi(rad_to_deg(atan2(-wind.x, wind.z))), 360)
		wind_info = "风向 %03d° 风速 %.0f m/s" % [bearing, speed]
	say("%s塔台" % airport_label, "%s，%s，跑道净空，准许起飞" % [callsign, wind_info], C_TOWER, "takeoff_ready", 12.0, 4.8)


func on_liftoff(airport_label: String) -> void:
	say("%s塔台" % airport_label, "%s 已离地，祝航程顺利" % callsign, C_TOWER, "liftoff", 18.0, 3.6)


func on_approach(airport_label: String, wind: Vector3, gear_down: bool) -> void:
	var speed := Vector2(wind.x, wind.z).length()
	var wind_info := "跑道静风"
	if speed >= 0.4:
		var bearing := posmod(roundi(rad_to_deg(atan2(-wind.x, wind.z))), 360)
		wind_info = "风向 %03d° %.0f m/s" % [bearing, speed]
	var gear_note := "注意检查起落架" if not gear_down else "准许着陆"
	say("%s塔台" % airport_label, "%s 五边进近，%s，%s" % [callsign, wind_info, gear_note], C_ALERT if not gear_down else C_TOWER, "approach_%s" % airport_label, 22.0, 4.4)


func on_touchdown(airport_label: String, sink: float) -> void:
	var note := "接地非常平稳" if sink < 1.5 else ("接地略重，注意姿态" if sink >= 3.0 else "欢迎着陆")
	say("%s塔台" % airport_label, "%s 落地，下沉 %.1f m/s，%s" % [callsign, sink, note], C_TOWER, "touchdown", 8.0, 4.0)


func on_weather_changed(weather_label: String) -> void:
	say("气象台", "空域气象更新：%s，注意风切变与能见度" % weather_label, C_TOWER, "weather", 10.0, 3.8)


func on_combat_started(airport_label: String) -> void:
	say("空情中心", "敌机从%s机场出发，注意雷达监视" % airport_label, C_AWACS, "combat_start", 12.0, 4.4)


func on_enemy_spotted(bearing: int, dist_m: float) -> void:
	say("空情中心", "发现目标：方位 %03d°，距离 %.1f 公里" % [bearing, dist_m / 1000.0], C_AWACS, "spotted", 14.0, 4.0)


func on_enemy_retreating(airport_label: String) -> void:
	say("空情中心", "敌机正在脱离并返航%s补给" % airport_label, C_AWACS, "retreat", 18.0, 4.0)


func on_enemy_down(kills: int) -> void:
	say("空情中心", "确认击落敌机（累计 %d），警戒后续波次" % kills, C_AWACS, "kill", 6.0, 4.2)
