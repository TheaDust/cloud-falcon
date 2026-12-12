extends Control
## 在仪表盘专用视口内绘制实时航空仪表、航电状态与开关。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Radar := preload("res://scripts/ui/radar.gd")
const PANEL_SIZE := Vector2i(1120, 520)
const ACTIONS := [&"flaps", &"assist", &"lights", &"weather", &"gear"]
const PAPER := Color("#e5e9e1")
const MUTED := Color("#a5b4b2")
const GREEN := Color("#85deb2")
const AMBER := Color("#ffce80")
const RED := Color("#ff8270")
const CYAN := Color("#74c9e0")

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
	var plate := Color("#171c20").lerp(Color("#0b0f12"), _night * 0.72)
	draw_rect(Rect2(Vector2.ZERO, p), plate)
	for y in range(16, 506, 4):
		draw_line(Vector2(14, y), Vector2(1106, y), Color(0.55, 0.64, 0.62, 0.018))

	# Recessed sub-panel borders separating avionics, flight gauges, and switch bay.
	var seam := Color("#2a353a").lerp(Color("#36504b"), _night * 0.55)
	draw_rect(Rect2(10, 10, p.x - 20, p.y - 20), seam, false, 2.0)
	var combat: Node = game.combat
	var in_combat: bool = combat != null and combat.enabled
	_subpanel_frame(Rect2(34, 18, 1052, 117))
	_subpanel_frame(Rect2(34, 158, 768, 222))
	_subpanel_frame(Rect2(814, 138 if in_combat else 158, 272, 244 if in_combat else 222))
	_subpanel_frame(Rect2(34, 396, 1052, 104))

	for x: float in [24.0, 1096.0]:
		for y: float in [24.0, 496.0]:
			_screw(Vector2(x, y), 6.5)

	var ac := aircraft
	_draw_heading_readout(Rect2(107, 30, 228, 74), ac.heading)
	_draw_vsi_readout(Rect2(377, 30, 310, 74), ac.vertical_speed)
	_draw_throttle_readout(Rect2(729, 30, 284, 74), ac.throttle)

	_draw_status_strip(ac, combat, in_combat)

	var dial_scale := Vector2(0.77, 0.77)
	draw_set_transform(Vector2(163, 258), 0.0, dial_scale)
	_airspeed_dial(Vector2.ZERO, ac.airspeed * 3.6, ac.stall_warning)
	draw_set_transform(Vector2(418, 258), 0.0, dial_scale)
	_attitude(Vector2.ZERO)
	draw_set_transform(Vector2(673, 258), 0.0, dial_scale)
	_altimeter_dial(Vector2.ZERO, ac.global_position.y)
	if in_combat:
		draw_set_transform(Vector2.ZERO)
		_radar_bay(Vector2(946, 254), ac, combat)
	else:
		draw_set_transform(Vector2(946, 254), 0.0, dial_scale)
		_engine_g_dial(Vector2.ZERO, ac.engine_power, ac.g_load)
	draw_set_transform(Vector2.ZERO)

	# Horizontal dividing trim line above switch bank.
	draw_line(Vector2(40, 389), Vector2(1080, 389), Color("#090d0f"), 3.0)
	draw_line(Vector2(40, 391), Vector2(1080, 391), Color("#3b4c50"), 1.5)

	var flap := roundi(ac.flap_target * 2.0)
	var assist: bool = game.flight_input.assist_enabled
	var lights: bool = game.model.nav_lights_on
	_button(0, "襟翼", ["收起", "一档", "二档"][flap], flap > 0)
	_button(1, "飞行辅助", "开启" if assist else "手动", assist)
	_button(2, "航行灯", "开启" if lights else "关闭", lights)
	_button(3, "天气", game.weather.label(), true)
	var gear_status := AMBER if ac.gear_extension > 0.0 and ac.gear_extension < 1.0 else (GREEN if ac.gear_target_down else MUTED)
	_button(4, "起落架", ac.gear_label(), ac.gear_target_down, gear_status)


func _subpanel_frame(r: Rect2) -> void:
	draw_rect(r, Color("#12171a").lerp(Color("#080c0e"), _night * 0.7))
	draw_rect(r, Color("#0a0e10"), false, 1.5)
	draw_line(r.position + Vector2(1, 1), Vector2(r.end.x - 1, r.position.y + 1), Color("#2a3539"), 1.0)


func _screw(pos: Vector2, r: float) -> void:
	draw_circle(pos + Vector2(0, 1.5), r + 0.5, Color("#090d0f"), true, -1.0, true)
	draw_circle(pos, r, Color("#3a484c"), true, -1.0, true)
	draw_arc(pos, r - 0.5, PI * 0.9, TAU * 0.95, 16, Color("#5c6d73"), 1.2, true)
	draw_line(pos + Vector2(-r * 0.5, r * 0.45), pos + Vector2(r * 0.5, -r * 0.45), Color("#111719"), 2.0, true)


func _text(center: float, baseline: float, value: String, size_px: int, color: Color, numeric := false) -> void:
	var font := _digits if numeric else _font
	var width := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	draw_string(font, Vector2(center - width * 0.5, baseline), value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)


func _text_left(pos: Vector2, value: String, size_px: int, color: Color, numeric := false) -> void:
	var font := _digits if numeric else _font
	draw_string(font, pos, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)


func _text_right(right_x: float, baseline: float, value: String, size_px: int, color: Color, numeric := false) -> void:
	var font := _digits if numeric else _font
	var width := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	draw_string(font, Vector2(right_x - width, baseline), value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)


func _lcd_well(rect: Rect2) -> void:
	draw_rect(rect, Color("#070d10"))
	draw_rect(rect, Color("#1f2e30").lerp(Color("#365d53"), _night * 0.65), false, 1.5)
	draw_line(rect.position + Vector2(2, 2), Vector2(rect.end.x - 2, rect.position.y + 2), Color("#030607"), 2.0)


func _draw_heading_readout(rect: Rect2, heading_deg: float) -> void:
	_lcd_well(rect)
	var hdg := posmod(roundi(heading_deg), 360)
	_text_left(rect.position + Vector2(12, 22), "航向", 17, MUTED)
	_text_right(rect.end.x - 12, rect.position.y + 21, "HDG", 13, Color("#496e68"), true)
	_text(rect.get_center().x + 8.0, rect.position.y + 46.0, "%03d°" % hdg, 34, GREEN.lightened(_night * 0.16), true)
	# Live scrolling compass tape ticks along bottom of readout.
	var tape_y := rect.end.y - 10.0
	var cx := rect.get_center().x
	draw_line(Vector2(rect.position.x + 12, tape_y - 9.0), Vector2(rect.end.x - 12, tape_y - 9.0), Color("#18302f"), 1.0)
	var px_per_deg := 2.8
	var base_deg := floorf((heading_deg - 34.0) / 5.0) * 5.0
	for i in 16:
		var d := base_deg + i * 5.0
		var dx := (d - heading_deg) * px_per_deg
		if absf(dx) > rect.size.x * 0.5 - 16.0:
			continue
		var x := cx + dx
		var major := posmod(roundi(d), 15) == 0
		draw_line(Vector2(x, tape_y - (7.0 if major else 4.0)), Vector2(x, tape_y - 1.0), Color("#4c8276") if major else Color("#284c47"), 1.5 if major else 1.0)
	draw_colored_polygon(PackedVector2Array([Vector2(cx, tape_y - 8.0), Vector2(cx - 4.0, tape_y - 13.0), Vector2(cx + 4.0, tape_y - 13.0)]), AMBER)


func _draw_vsi_readout(rect: Rect2, vsi: float) -> void:
	_lcd_well(rect)
	_text_left(rect.position + Vector2(12, 22), "升降率", 17, MUTED)
	_text_right(rect.end.x - 12, rect.position.y + 21, "m/s", 14, Color("#496e68"), true)
	var val_col := GREEN if vsi >= -0.2 else (RED if vsi < -6.0 else AMBER)
	_text(rect.get_center().x, rect.position.y + 46.0, "%+.1f" % vsi, 34, val_col.lightened(_night * 0.14), true)
	# Centered vertical speed deviation bar along bottom.
	var cx := rect.get_center().x
	var by := rect.end.y - 12.0
	var half_w := rect.size.x * 0.5 - 22.0
	draw_rect(Rect2(cx - half_w, by, half_w * 2.0, 5.0), Color("#102022"))
	var frac := clampf(vsi / 15.0, -1.0, 1.0)
	if absf(frac) > 0.01:
		var bx := cx if frac >= 0.0 else cx + frac * half_w
		draw_rect(Rect2(bx, by, absf(frac) * half_w, 5.0), val_col)
	draw_line(Vector2(cx, by - 2.0), Vector2(cx, by + 7.0), PAPER, 1.5)


func _draw_throttle_readout(rect: Rect2, throttle: float) -> void:
	_lcd_well(rect)
	var pct := roundi(throttle * 100.0)
	var col := RED if pct > 95 else (AMBER if pct > 82 else GREEN)
	_text_left(rect.position + Vector2(12, 22), "油门", 17, MUTED)
	_text_right(rect.end.x - 12, rect.position.y + 21, "THR", 13, Color("#496e68"), true)
	_text(rect.get_center().x, rect.position.y + 46.0, "%d%%" % pct, 34, col.lightened(_night * 0.14), true)
	# Segmented power bar graph.
	var segs := 12
	var start_x := rect.position.x + 18.0
	var total_w := rect.size.x - 36.0
	var gap := 4.0
	var seg_w := (total_w - gap * (segs - 1)) / segs
	var by := rect.end.y - 13.0
	for i in segs:
		var threshold := float(i + 1) / segs
		var lit := throttle >= threshold - 0.03
		var seg_col := Color("#142426")
		if lit:
			seg_col = RED if i >= 11 else (AMBER if i >= 9 else GREEN)
		draw_rect(Rect2(start_x + i * (seg_w + gap), by, seg_w, 6.0), seg_col)


func _draw_status_strip(ac: Aircraft, combat: Node, in_combat: bool) -> void:
	var y := 108.0
	var h := 23.0
	_annunciator_bar(Rect2(107, y, 134, h), "机体", ac.integrity)
	_annunciator_bar(Rect2(251, y, 134, h), "动力", ac.engine_health)
	_annunciator_bar(Rect2(395, y, 134, h), "操纵", ac.control_health)
	if in_combat:
		_annunciator_pill(Rect2(544, y, 134, h), "机炮", "%03d" % combat.rounds, AMBER if combat.rounds < 40 else CYAN)
		_annunciator_pill(Rect2(688, y, 128, h), "导引弹", "%d" % combat.charges, GREEN if combat.charges > 0 else MUTED)
	else:
		var warn_active := ac.stall_warning
		var warn_txt := "失速告警" if warn_active else "系统正常"
		_annunciator_pill(Rect2(544, y, 134, h), "告警", warn_txt, RED if warn_active else GREEN)
		var brake_active := ac.airbrake > 0.05 or (ac.on_ground and ac.brake_input > 0.1)
		_annunciator_pill(Rect2(688, y, 128, h), "制动", "减速板" if ac.airbrake > 0.05 else ("刹车" if brake_active else "释放"), AMBER if brake_active else MUTED)
	var gear_text := "放下" if ac.gear_extension >= 0.99 else ("收起" if ac.gear_extension <= 0.01 else "动作")
	var gear_col := GREEN if ac.gear_extension >= 0.99 else (AMBER if ac.gear_extension > 0.01 else MUTED)
	_annunciator_pill(Rect2(834, y, 179, h), "起落架状态", gear_text, gear_col)


func _annunciator_bar(rect: Rect2, label: String, val: float) -> void:
	draw_rect(rect, Color("#0c1215"))
	draw_rect(rect, Color("#29393c"), false, 1.2)
	var col := RED if val < 0.45 else (AMBER if val < 0.75 else GREEN)
	_text_left(rect.position + Vector2(8, 16), label, 13, MUTED)
	_text_right(rect.end.x - 8, rect.position.y + 16, "%d%%" % roundi(val * 100.0), 14, col, true)
	var bar_x := rect.position.x + 40.0
	var bar_w := rect.size.x - 82.0
	if bar_w > 12.0:
		draw_rect(Rect2(bar_x, rect.position.y + 9.0, bar_w, 5.0), Color("#152023"))
		draw_rect(Rect2(bar_x, rect.position.y + 9.0, bar_w * clampf(val, 0.0, 1.0), 5.0), col)


func _annunciator_pill(rect: Rect2, label: String, value: String, color: Color) -> void:
	draw_rect(rect, Color("#0c1215"))
	draw_rect(rect, color.darkened(0.45), false, 1.2)
	_text_left(rect.position + Vector2(8, 16), label, 13, MUTED)
	_text_right(rect.end.x - 8, rect.position.y + 16, value, 14, color, true)


func _bezel(center: Vector2) -> void:
	draw_circle(center + Vector2(1.5, 4.5), 131.0, Color("#06090b"), true, -1.0, true)
	draw_circle(center, 129.0, Color("#2b363b"), true, -1.0, true)
	draw_arc(center, 127.0, PI * 0.95, TAU * 0.95, 48, Color("#49585e"), 2.0, true)
	draw_circle(center, 121.0, Color("#151c1f"), true, -1.0, true)
	draw_circle(center, 118.0, Color("#080d0f"), true, -1.0, true)
	# Inner overhang rim shadow (top-left recessed shadow inside dial well).
	draw_arc(center + Vector2(2.0, 3.0), 116.5, PI * 0.9, TAU * 0.95, 40, Color(0.0, 0.0, 0.0, 0.55), 5.0, true)
	if _night > 0.02:
		draw_arc(center, 116.0, 0.0, TAU, 48, Color(0.48, 0.85, 0.68, 0.24 * _night), 3.5, true)


func _dial_glass_glare(center: Vector2, r: float) -> void:
	draw_arc(center, r - 6.0, -PI * 0.88, -PI * 0.28, 24, Color(0.80, 0.90, 0.98, 0.055), 3.0, true)


func _needle(center: Vector2, angle: float, length: float, tail: float, half_w: float, color: Color) -> void:
	var dir := Vector2.from_angle(angle)
	var perp := Vector2(-dir.y, dir.x)
	var pts := PackedVector2Array([
		center - dir * tail - perp * (half_w * 1.15),
		center - dir * tail + perp * (half_w * 1.15),
		center + dir * (length * 0.25) + perp * half_w,
		center + dir * length + perp * 0.8,
		center + dir * length - perp * 0.8,
		center + dir * (length * 0.25) - perp * half_w,
	])
	var shadow_pts := PackedVector2Array()
	for pt in pts:
		shadow_pts.append(pt + Vector2(2.5, 4.0))
	draw_colored_polygon(shadow_pts, Color(0.0, 0.0, 0.0, 0.52))
	draw_colored_polygon(pts, color.lightened(_night * 0.16))
	# Counterweight cap & screw hub.
	draw_circle(center + Vector2(1.5, 2.5), 11.5, Color(0.0, 0.0, 0.0, 0.55), true, -1.0, true)
	draw_circle(center, 11.0, Color("#2d373b"), true, -1.0, true)
	draw_circle(center, 6.5, Color("#59686e"), true, -1.0, true)
	draw_line(center + Vector2(-3.5, 2.0), center + Vector2(3.5, -2.0), Color("#111618"), 1.8, true)


func _airspeed_dial(center: Vector2, speed_kmh: float, stall: bool) -> void:
	_bezel(center)
	var scale_max := 400.0
	var begin := PI * 0.75
	var sweep := PI * 1.5
	var to_angle := func(spd: float) -> float: return begin + sweep * clampf(spd / scale_max, 0.0, 1.0)

	# Colored aviation V-speed operating arcs.
	draw_arc(center, 111.0, to_angle.call(95.0), to_angle.call(170.0), 20, Color("#d4deda"), 3.2, true)
	draw_arc(center, 106.0, to_angle.call(115.0), to_angle.call(310.0), 32, Color("#409c6d"), 5.5, true)
	draw_arc(center, 106.0, to_angle.call(310.0), to_angle.call(365.0), 16, Color("#cfa13e"), 5.5, true)
	draw_arc(center, 106.0, to_angle.call(365.0), to_angle.call(400.0), 12, Color("#c74436"), 6.0, true)
	var vne_dir := Vector2.from_angle(to_angle.call(365.0))
	draw_line(center + vne_dir * 92.0, center + vne_dir * 114.0, RED, 3.2, true)

	var ticks := 40
	for i in range(ticks + 1):
		var frac := float(i) / ticks
		var dir := Vector2.from_angle(begin + sweep * frac)
		var major := i % 10 == 0
		var mid := i % 5 == 0
		var inner_r := 90.0 if major else (95.0 if mid else 100.0)
		draw_line(center + dir * 108.0, center + dir * inner_r, PAPER, 2.6 if major else (1.8 if mid else 1.1), true)
		if major:
			var p := center + dir * 76.0
			_text(p.x, p.y + 7.0, str(roundi(frac * scale_max)), 19, MUTED.lerp(GREEN, _night * 0.45), true)

	_text(center.x, center.y - 34.0, "空速  IAS", 17, MUTED)
	# Recessed digital drum cutout window (narrowed cleanly between 0 and 400 labels).
	var box := Rect2(center.x - 34.0, center.y + 30.0, 68.0, 34.0)
	draw_rect(box, Color("#05090b"))
	draw_rect(box, Color("#3a4b50"), false, 1.5)
	_text(center.x, center.y + 56.0, "%03d" % roundi(speed_kmh), 28, RED if stall else PAPER, true)
	_text(center.x, center.y + 86.0, "km/h", 17, MUTED, true)

	_needle(center, to_angle.call(speed_kmh), 92.0, 22.0, 3.6, RED if stall else PAPER)
	_dial_glass_glare(center, 118.0)


func _altimeter_dial(center: Vector2, alt_m: float) -> void:
	_bezel(center)
	var scale_max := 3000.0
	var begin := PI * 0.75
	var sweep := PI * 1.5
	draw_arc(center, 106.0, begin, begin + sweep, 56, Color("#2c4143"), 3.0, true)

	var ticks := 30
	for i in range(ticks + 1):
		var frac := float(i) / ticks
		var dir := Vector2.from_angle(begin + sweep * frac)
		var major := i % 10 == 0
		var mid := i % 5 == 0
		var inner_r := 90.0 if major else (95.0 if mid else 100.0)
		draw_line(center + dir * 107.0, center + dir * inner_r, PAPER, 2.6 if major else (1.8 if mid else 1.1), true)
		if major:
			var p := center + dir * 76.0
			var val := frac * scale_max
			var lbl := "%dk" % roundi(val / 1000.0) if i > 0 else "0"
			_text(p.x, p.y + 7.0, lbl, 19, MUTED.lerp(AMBER, _night * 0.35), true)

	_text(center.x, center.y - 36.0, "高度  ALT", 17, MUTED)
	# Barometric pressure window.
	var qnh := Rect2(center.x - 42.0, center.y - 20.0, 84.0, 17.0)
	draw_rect(qnh, Color("#05090b"))
	draw_rect(qnh, Color("#2f4044"), false, 1.0)
	_text(center.x, center.y - 7.0, "QNH 1013", 12, Color("#73978c"), true)

	# Digital altitude drum readout (cleanly between 0 and 3k labels).
	var box := Rect2(center.x - 36.0, center.y + 30.0, 72.0, 34.0)
	draw_rect(box, Color("#05090b"))
	draw_rect(box, Color("#3a4b50"), false, 1.5)
	_text(center.x, center.y + 56.0, "%d" % roundi(alt_m), 27, PAPER, true)
	_text(center.x, center.y + 86.0, "m", 17, MUTED, true)

	var angle := begin + sweep * clampf(alt_m / scale_max, 0.0, 1.0)
	_needle(center, angle, 91.0, 22.0, 3.6, AMBER)
	_dial_glass_glare(center, 118.0)


func _draw_ball_band(center: Vector2, bank: Vector2, down: Vector2, r: float, y_lo: float, y_hi: float, color: Color) -> void:
	var a := clampf(y_lo, -r, r)
	var b := clampf(y_hi, -r, r)
	if b <= a + 0.25:
		return
	var ang_a := asin(a / r)
	var ang_b := asin(b / r)
	var pts := PackedVector2Array()
	var steps := 14
	for i in range(steps + 1):
		var ang := lerpf(ang_a, ang_b, float(i) / steps)
		pts.append(center + (bank * cos(ang) + down * sin(ang)) * r)
	for i in range(steps + 1):
		var ang := lerpf(PI - ang_b, PI - ang_a, float(i) / steps)
		pts.append(center + (bank * cos(ang) + down * sin(ang)) * r)
	draw_colored_polygon(pts, color)


func _attitude(center: Vector2) -> void:
	_bezel(center)
	var radius := 108.0
	var roll := aircraft.bank_angle
	var tilt := clampf(aircraft.pitch_angle / deg_to_rad(42.0), -1.0, 1.0) * radius
	var bank := Vector2.from_angle(-roll)
	var down := Vector2(-bank.y, bank.x)

	# Multi-band shaded sky & earth sphere.
	_draw_ball_band(center, bank, down, radius, -radius, tilt - 28.0, Color("#1a4766"))
	_draw_ball_band(center, bank, down, radius, tilt - 28.0, tilt, Color("#347296"))
	_draw_ball_band(center, bank, down, radius, tilt, tilt + 28.0, Color("#6e462e"))
	_draw_ball_band(center, bank, down, radius, tilt + 28.0, radius, Color("#3a2215"))

	if absf(tilt) < radius - 1.0:
		var chord := sqrt(maxf(0.0, radius * radius - tilt * tilt))
		var h_center := center + down * tilt
		draw_line(h_center - bank * chord, h_center + bank * chord, PAPER, 2.8, true)

	# Pitch ladder clipped inside the sphere.
	var px_per_deg := radius / 42.0
	for deg: int in [-30, -20, -15, -10, -5, 5, 10, 15, 20, 30]:
		var offset := tilt - float(deg) * px_per_deg
		var max_r := 86.0
		if absf(offset) < max_r:
			var avail := sqrt(maxf(0.0, max_r * max_r - offset * offset))
			var target_w := 34.0 if absi(deg) % 10 == 0 else 15.0
			var w := minf(target_w, avail - 4.0)
			if w > 4.0:
				var p := center + down * offset
				if deg > 0:
					draw_line(p - bank * w, p + bank * w, PAPER, 2.0, true)
				else:
					draw_line(p - bank * w, p - bank * (w * 0.35), PAPER, 1.8, true)
					draw_line(p + bank * (w * 0.35), p + bank * w, PAPER, 1.8, true)

	# Bank-angle scale around upper rim.
	for deg: int in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		var a := -PI * 0.5 + deg_to_rad(float(deg))
		var dir := Vector2.from_angle(a)
		var major := absi(deg) % 30 == 0
		draw_line(center + dir * 108.0, center + dir * (117.0 if major else 114.0), PAPER, 2.2 if major else 1.4, true)
	# Fixed 0-deg top index triangle & rotating bank pointer.
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(0, -107), center + Vector2(-5.5, -116), center + Vector2(5.5, -116)
	]), AMBER)
	var roll_dir := Vector2.from_angle(-PI * 0.5 - roll)
	var roll_perp := Vector2(-roll_dir.y, roll_dir.x)
	draw_colored_polygon(PackedVector2Array([
		center + roll_dir * 107.0,
		center + roll_dir * 96.0 - roll_perp * 6.0,
		center + roll_dir * 96.0 + roll_perp * 6.0,
	]), PAPER)

	draw_arc(center, radius, 0.0, TAU, 64, Color("#495c62"), 2.4, true)

	# Fixed gull-wing miniature aircraft symbol with dark shadow outline.
	for side: float in [-1.0, 1.0]:
		var wing_pts := PackedVector2Array([
			center + Vector2(side * 16.0, 10.0),
			center + Vector2(side * 16.0, 0.0),
			center + Vector2(side * 66.0, 0.0),
		])
		draw_polyline(wing_pts, Color("#0a0e10"), 7.0, true)
		draw_polyline(wing_pts, AMBER, 3.8, true)
	draw_circle(center, 6.0, Color("#0a0e10"), true, -1.0, true)
	draw_circle(center, 3.5, AMBER, true, -1.0, true)

	# Bottom slip/skid inclinometer ball.
	var slip_c := center + Vector2(0.0, 88.0)
	var tube := Rect2(slip_c - Vector2(34.0, 7.0), Vector2(68.0, 14.0))
	draw_rect(tube, Color("#0b1214"))
	draw_rect(tube, Color("#3a4b50"), false, 1.4)
	var slip := clampf(aircraft.beta / 0.22, -1.0, 1.0) * 24.0
	draw_circle(slip_c + Vector2(slip, 0.0), 5.2, Color("#e4ebe8"), true, -1.0, true)
	draw_line(slip_c + Vector2(-7.0, -7.0), slip_c + Vector2(-7.0, 7.0), Color("#809499"), 1.6)
	draw_line(slip_c + Vector2(7.0, -7.0), slip_c + Vector2(7.0, 7.0), Color("#809499"), 1.6)
	_dial_glass_glare(center, radius)


func _radar_bay(center: Vector2, ac: Aircraft, combat: Node) -> void:
	draw_circle(center, 98.5, Color("#242f34"), true, -1.0, true)
	Radar.draw_scope(self, center, 94.0, ac, combat, _font)
	draw_arc(center, 95.0, 0.0, TAU, 64, Color("#3b4c52"), 2.2, true)
	_dial_glass_glare(center, 93.0)


func _engine_g_dial(center: Vector2, power: float, g_load: float) -> void:
	_bezel(center)
	var begin := PI * 0.85
	var sweep := PI * 1.30
	var to_angle := func(frac: float) -> float: return begin + sweep * clampf(frac, 0.0, 1.0)

	# Engine power operating arcs (0..100%).
	draw_arc(center, 106.0, to_angle.call(0.0), to_angle.call(0.80), 28, Color("#409c6d"), 5.5, true)
	draw_arc(center, 106.0, to_angle.call(0.80), to_angle.call(0.95), 10, Color("#cfa13e"), 5.5, true)
	draw_arc(center, 106.0, to_angle.call(0.95), to_angle.call(1.0), 8, Color("#c74436"), 5.5, true)

	for i in range(11):
		var frac := float(i) / 10.0
		var dir := Vector2.from_angle(to_angle.call(frac))
		var major := i % 2 == 0
		draw_line(center + dir * 107.0, center + dir * (91.0 if major else 98.0), PAPER, 2.4 if major else 1.2, true)
		if major:
			var p := center + dir * 77.0
			_text(p.x, p.y + 6.0, str(i * 10), 17, MUTED.lerp(GREEN, _night * 0.4), true)

	var pwr_pct := roundi(clampf(power, 0.0, 1.0) * 100.0)
	_text(center.x, center.y - 36.0, "动力  PWR", 17, MUTED)
	_text(center.x, center.y + 30.0, "%d%%" % pwr_pct, 22, GREEN if pwr_pct <= 82 else AMBER, true)

	_needle(center, to_angle.call(power), 90.0, 12.0, 3.4, PAPER)

	# Lower recessed G-load sub-window.
	var g_box := Rect2(center.x - 52.0, center.y + 42.0, 104.0, 38.0)
	draw_rect(g_box, Color("#05090b"))
	draw_rect(g_box, Color("#3a4b50"), false, 1.5)
	var g_col := RED if (g_load >= 4.5 or g_load <= -1.8) else (AMBER if (g_load >= 3.5 or g_load <= -1.0) else GREEN)
	_text_left(g_box.position + Vector2(8, 25), "过载", 15, MUTED)
	_text_right(g_box.end.x - 8, g_box.position.y + 27, "%+.1fG" % g_load, 21, g_col, true)
	_dial_glass_glare(center, 118.0)


func _button(index: int, caption: String, value: String, active: bool, indicator := Color.TRANSPARENT) -> void:
	var rect := button_rect(index)
	var selected := hovered == index
	var light := indicator if indicator.a > 0.0 else (GREEN if active else MUTED)

	# Outer recessed pocket & bezel housing.
	draw_rect(rect, Color("#06090b"))
	draw_rect(rect, AMBER if selected else Color("#34444a").lerp(Color("#4c756d"), _night * 0.5), false, 2.5 if selected else 1.8)

	# Beveled switch push-cap.
	var cap := rect.grow(-4.0)
	var top_col := Color("#2e424a") if selected else Color("#222c31").lerp(Color("#253940"), _night * 0.4)
	var bot_col := Color("#202e34") if selected else Color("#161d21").lerp(Color("#18272c"), _night * 0.4)
	draw_rect(cap, bot_col)
	draw_rect(Rect2(cap.position, Vector2(cap.size.x, cap.size.y * 0.48)), top_col)
	draw_line(cap.position + Vector2(1, 1), Vector2(cap.end.x - 1, cap.position.y + 1), Color("#586b72") if selected else Color("#3d4c52"), 1.5)
	draw_line(Vector2(cap.position.x + 1, cap.end.y - 1), cap.end - Vector2(1, 1), Color("#070b0d"), 2.0)

	# Top Korry-style illuminated LED annunciator bar.
	var bar_rect := Rect2(cap.position.x + 26.0, cap.position.y + 9.0, cap.size.x - 52.0, 6.0)
	var lit_bar := active or indicator.a > 0.0
	if lit_bar:
		draw_rect(bar_rect.grow(2.5), Color(light.r, light.g, light.b, 0.16))
	draw_rect(bar_rect, light if lit_bar else Color("#182226"))

	_text(rect.get_center().x, rect.position.y + 43.0, caption, 23, PAPER)
	_text(rect.get_center().x, rect.position.y + 73.0, value, 21, light)
