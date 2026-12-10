extends RefCounted
## 机头朝上显示，HUD 和座舱共用同一组回波。

const PLOT := Color("#081719")
const GRID := Color("#2b5552")
const GREEN := Color("#8ce2b0")
const AMBER := Color("#ffd182")
const RED := Color("#ff8270")
const BEARINGS := ["前方", "右前", "右侧", "右后", "后方", "左后", "左侧", "左前"]
const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const Combat := preload("res://scripts/game/combat.gd")


static func draw_scope(canvas: Control, c: Vector2, radius: float, ac: Aircraft, combat: Combat, font: Font) -> void:
	canvas.draw_circle(c + Vector2(0, 3), radius + 5, Color("#080c0e"), true, -1, true)
	canvas.draw_circle(c, radius, PLOT, true, -1, true)
	canvas.draw_circle(c, radius, GRID, false, 2.0, true)
	canvas.draw_circle(c, radius * 0.5, GRID, false, 1.0, true)
	canvas.draw_line(c - Vector2(radius, 0), c + Vector2(radius, 0), GRID, 1.0, true)
	canvas.draw_line(c - Vector2(0, radius), c + Vector2(0, radius), GRID, 1.0, true)
	canvas.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -6), c + Vector2(-4, 5), c + Vector2(4, 5)]), GREEN)
	var heading := deg_to_rad(ac.heading)
	var north := Vector2(-sin(heading), -cos(heading))
	canvas.draw_line(c + north * (radius - 7), c + north * radius, GREEN, 2, true)

	var scale := Combat.CLOSE_SCOPE_RANGE if combat.close_scope else combat.radar_range
	var status := "搜索中" if combat.enabled else "待机"
	var status_color := GREEN if combat.enabled else GRID.lightened(0.35)
	if combat.radar_contact:
		var delta: Vector3 = combat.contact_position - ac.global_position
		var offset := Vector2(delta.x, delta.z).rotated(-heading)
		var range_m := offset.length()
		var color := AMBER if combat.lock_progress > 0.0 else RED
		var direction := offset.normalized()
		var p := c + direction * clampf((radius - 8.0) * range_m / scale, 0.0, radius - 8.0)
		if range_m >= 8.0:
			var inside_tick := c + direction * (radius - 13.0)
			canvas.draw_line(inside_tick, c + direction * (radius - 2.0), color, 2.5, true)
			p = c + direction * maxf(15.0, p.distance_to(c))
		var points := PackedVector2Array([p + Vector2(0, -6), p + Vector2(6, 0), p + Vector2(0, 6), p + Vector2(-6, 0), p + Vector2(0, -6)])
		canvas.draw_polyline(points, color, 1.6, true)
		if combat.lock_progress > 0.0:
			canvas.draw_arc(p, 11.0, -PI * 0.5, -PI * 0.5 + TAU * combat.lock_progress / Combat.LOCK_TIME, 28, AMBER, 1.5, true)
		var state := ""
		if combat.lock_progress >= Combat.LOCK_TIME:
			state = "锁定 · "
		elif combat.lock_progress > 0.0:
			state = "捕获 · "
		var distance_text := "%d m" % roundi(range_m) if range_m < 1000.0 else "%.1f km" % (range_m / 1000.0)
		status = "%s%s  %s  %+.0f m" % [state, bearing_label(offset, delta.y), distance_text, delta.y]
		status_color = color
	var title := "近距雷达  %.1f km" % (scale / 1000.0) if combat.close_scope else "雷达  %d km" % roundi(scale / 1000.0)
	_centered(canvas, font, c + Vector2(0, -radius - 10), title, 15, GREEN)
	_centered(canvas, font, c + Vector2(0, radius + 23), status, 14, status_color)


static func bearing_label(offset: Vector2, altitude: float) -> String:
	if offset.length_squared() < 64.0:
		return "正上方" if altitude > 0.0 else "正下方"
	var sector := roundi(atan2(offset.x, -offset.y) / (PI * 0.25))
	return BEARINGS[posmod(sector, BEARINGS.size())]


static func _centered(canvas: Control, font: Font, baseline: Vector2, value: String, size_px: int, color: Color) -> void:
	var width := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	canvas.draw_string(font, baseline - Vector2(width * 0.5, 0), value, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)
