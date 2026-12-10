extends Control
## 在仪表盘专用视口内绘制实时仪表和开关。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Radar := preload("res://scripts/ui/radar.gd")
const PANEL_SIZE := Vector2i(1120, 520)
const ACTIONS := [&"flaps", &"assist", &"lights", &"weather", &"gear"]
const PAPER := Color("#e5e9e1")
const MUTED := Color("#a5b4b2")
const GREEN := Color("#85deb2")
const AMBER := Color("#ffce80")
const RED := Color("#ff8270")

var aircraft: Aircraft
var game: Node
var hovered := -1
var _font: Font
var _digits: Font
var _night := 0.0


func _ready() -> void:
	var ui_font := SystemFont.new()
	ui_font.font_names = PackedStringArray(["Microsoft YaHei UI", "Noto Sans CJK SC", "sans-serif"])
	_font = ui_font
	var number_font := SystemFont.new()
	number_font.font_names = PackedStringArray(["Bahnschrift", "DejaVu Sans", "sans-serif"])
	_digits = number_font


func button_rect(index: int) -> Rect2:
	return Rect2(44.0 + index * 209.0, 405.0, 196.0, 86.0)


func button_at(point: Vector2) -> int:
	for i in ACTIONS.size():
		if button_rect(i).has_point(point):
			return i
	return -1


func _draw() -> void:
	_night = clampf(1.0 - game.weather.daylight, 0.0, 1.0) if game != null and game.weather != null else 0.0
	var p := Vector2(PANEL_SIZE)
	draw_rect(Rect2(Vector2.ZERO, p), Color("#161d20").lerp(Color("#0c1215"), _night * 0.7))
	for y in range(18, 504, 5):
		draw_line(Vector2(14, y), Vector2(1106, y), Color(0.58, 0.68, 0.64, 0.025))
	draw_rect(Rect2(10, 10, p.x - 20, p.y - 20), Color("#2d3a3f").lerp(Color("#3b5551"), _night * 0.6), false, 2.0)
	for x: float in [26.0, 1094.0]:
		for y: float in [26.0, 494.0]:
			var screw := Vector2(x, y)
			draw_circle(screw, 7.0, Color("#36494d"), true, -1.0, true)
			draw_line(screw + Vector2(-3, 3), screw + Vector2(3, -3), Color("#13191c"), 2.0, true)

	var ac := aircraft
	_readout(Rect2(107, 30, 228, 74), "航向", "%03d°" % posmod(roundi(ac.heading), 360))
	_readout(Rect2(377, 30, 310, 74), "升降率  m/s", "%+.1f" % ac.vertical_speed)
	_readout(Rect2(729, 30, 284, 74), "油门", "%d%%" % roundi(ac.throttle * 100.0))

	var combat: Node = game.combat
	if combat != null:
		_text(560, 130, "机体 %d%%     动力 %d%%     操纵 %d%%      机炮 %03d     导引弹 %d" % [
			roundi(ac.integrity * 100), roundi(ac.engine_health * 100), roundi(ac.control_health * 100),
			combat.rounds, combat.charges], 18, RED if ac.integrity < 0.50 else PAPER)
	var dial_scale := Vector2(0.77, 0.77)
	draw_set_transform(Vector2(163, 258), 0.0, dial_scale)
	_dial(Vector2.ZERO, "空速", "km/h", ac.airspeed * 3.6, 400.0, 100, RED if ac.stall_warning else GREEN)
	draw_set_transform(Vector2(418, 258), 0.0, dial_scale)
	_attitude(Vector2.ZERO)
	draw_set_transform(Vector2(673, 258), 0.0, dial_scale)
	_dial(Vector2.ZERO, "高度", "m", ac.global_position.y, 3000.0, 1000, AMBER)
	draw_set_transform(Vector2.ZERO)
	if combat != null:
		Radar.draw_scope(self, Vector2(946, 254), 94.0, ac, combat, _font)
	draw_line(Vector2(44, 389), Vector2(1076, 389), Color("#425151"), 2.0)

	var flap := roundi(ac.flap_target * 2.0)
	var assist: bool = game.flight_input.assist_enabled
	var lights: bool = game.model.nav_lights_on
	_button(0, "襟翼", ["收起", "一档", "二档"][flap], flap > 0)
	_button(1, "飞行辅助", "开启" if assist else "手动", assist)
	_button(2, "航行灯", "开启" if lights else "关闭", lights)
	_button(3, "天气", game.weather.label(), true)
	var gear_status := AMBER if ac.gear_extension > 0.0 and ac.gear_extension < 1.0 else (GREEN if ac.gear_target_down else MUTED)
	_button(4, "起落架", ac.gear_label(), ac.gear_target_down, gear_status)


func _text(center: float, baseline: float, value: String, size_px: int, color: Color, numeric := false) -> void:
	var font := _digits if numeric else _font
	var width := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	draw_string(font, Vector2(center - width * 0.5, baseline), value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)


func _readout(rect: Rect2, caption: String, value: String) -> void:
	draw_rect(rect, Color("#0c1316"))
	draw_line(rect.position, rect.position + Vector2(rect.size.x, 0.0), Color("#39534f").lerp(Color("#558e7e"), _night * 0.7), 2.0)
	var center := rect.get_center().x
	_text(center, rect.position.y + 23.0, caption, 20, MUTED)
	_text(center, rect.end.y - 10.0, value, 36, GREEN.lightened(_night * 0.16), true)


func _bezel(center: Vector2) -> void:
	draw_circle(center + Vector2(0, 4), 132.0, Color("#080b0d"), true, -1.0, true)
	draw_circle(center, 130.0, Color("#39484e"), true, -1.0, true)
	draw_circle(center, 120.0, Color("#0a1012"), true, -1.0, true)
	if _night > 0.02:
		draw_arc(center, 117.0, 0.0, TAU, 48, Color(0.52, 0.87, 0.70, 0.24 * _night), 4.0, true)
	draw_arc(center, 124.0, PI, TAU, 40, Color("#58696d"), 2.0, true)


func _dial(center: Vector2, title: String, unit: String, value: float, scale_max: float, step: int, color: Color) -> void:
	_bezel(center)
	var begin := PI * 0.75
	var sweep := PI * 1.5
	draw_arc(center, 107.0, begin, begin + sweep, 54, Color("#33494a"), 3.0, true)
	var ticks := roundi(scale_max / step) * 4
	for i in range(ticks + 1):
		var fraction := float(i) / ticks
		var direction := Vector2.from_angle(begin + sweep * fraction)
		var major := i % 4 == 0
		draw_line(center + direction * 107.0, center + direction * (94.0 if major else 100.0), PAPER, 2.5 if major else 1.3, true)
		if major:
			var p := center + direction * 74.0
			var scale_value := fraction * scale_max
			var label := "%dk" % roundi(scale_value / 1000.0) if step >= 1000 and i > 0 else str(roundi(scale_value))
			_text(p.x, p.y + 7.0, label, 20, MUTED.lerp(GREEN, _night * 0.45), true)

	var angle := begin + sweep * clampf(value / scale_max, 0.0, 1.0)
	var needle := Vector2.from_angle(angle)
	draw_line(center - needle * 14.0, center + needle * 87.0, color.lightened(_night * 0.18), 4.0, true)
	draw_circle(center, 8.0, color.lightened(_night * 0.18), true, -1.0, true)
	_text(center.x, center.y + 58.0, "%d" % roundi(value), 42, PAPER, true)
	_text(center.x, center.y + 92.0, "%s  %s" % [title, unit], 22, MUTED.lerp(PAPER, _night * 0.35))


func _attitude(center: Vector2) -> void:
	_bezel(center)
	var radius := 112.0
	var roll := aircraft.bank_angle
	var tilt := clampf(aircraft.pitch_angle / deg_to_rad(42.0), -1.0, 1.0) * radius
	var bank := Vector2.from_angle(-roll)
	var down := Vector2(-bank.y, bank.x)
	var sky_color := Color("#4e94b2")
	var earth_color := Color("#845439")
	draw_circle(center, radius, sky_color if tilt > -radius else earth_color, true, -1.0, true)
	if absf(tilt) < radius - 0.1:
		var angle := asin(tilt / radius)
		var earth := PackedVector2Array()
		for i in range(41):
			var a := lerpf(angle, PI - angle, i / 40.0)
			earth.append(center + (bank * cos(a) + down * sin(a)) * radius)
		draw_colored_polygon(earth, earth_color)
		draw_line(earth[0], earth[-1], PAPER, 3.0, true)
	for i: int in [-2, -1, 1, 2]:
		var offset := tilt + i * 24.0
		if absf(offset) < 93.0:
			var p := center + down * offset
			var width := 27.0 if absi(i) == 2 else 16.0
			draw_line(p - bank * width, p + bank * width, PAPER, 2.0, true)
	draw_arc(center, radius, 0.0, TAU, 64, Color("#758a90"), 2.5, true)
	for side: float in [-1.0, 1.0]:
		draw_polyline(PackedVector2Array([center + Vector2(side * 22.0, 13), center + Vector2(side * 22.0, 0), center + Vector2(side * 69.0, 0)]), AMBER, 4.0, true)
	draw_circle(center, 4.0, AMBER, true, -1.0, true)


func _button(index: int, caption: String, value: String, active: bool, indicator := Color.TRANSPARENT) -> void:
	var rect := button_rect(index)
	var selected := hovered == index
	var light := indicator if indicator.a > 0.0 else (GREEN if active else MUTED)
	draw_rect(rect, Color("#324951") if selected else Color("#0e1519").lerp(Color("#142327"), _night * 0.55))
	draw_rect(rect, AMBER if selected else Color("#455a60").lerp(Color("#5e8a80"), _night * 0.55), false, 3.0)
	draw_line(rect.position + Vector2(4, 4), Vector2(rect.end.x - 4.0, rect.position.y + 4.0), Color("#607378"), 2.0)
	draw_circle(rect.position + Vector2(20, 22), 8.0, Color("#080d0f"), true, -1.0, true)
	draw_circle(rect.position + Vector2(20, 22), 5.0, light, true, -1.0, true)
	_text(rect.get_center().x, rect.position.y + 34.0, caption, 25, PAPER)
	_text(rect.get_center().x, rect.position.y + 67.0, value, 23, light)
