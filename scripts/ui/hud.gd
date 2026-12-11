extends Control
## HUD：仪表、鼠标杆位、航迹标记、小地图、飞行提示和操作面板。
## 全部用 _draw() 绘制；风格：细线、扁平、低饱和。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Radar := preload("res://scripts/ui/radar.gd")

const ST_LOADING := 0
const ST_READY := 1
const ST_FLYING := 2
const ST_CRASHED := 3
const FIRM_TOUCHDOWN_SINK := 3.0

const C_TEXT := Color(1, 1, 1, 0.92)
const C_DIM := Color(1, 1, 1, 0.56)
const C_FAINT := Color(1, 1, 1, 0.20)
const C_CYAN := Color(0.45, 0.90, 1.0)
const C_AMBER := Color(1.0, 0.74, 0.28)
const C_RED := Color(1.0, 0.40, 0.34)
const C_SHADOW := Color(0, 0, 0, 0.55)

var aircraft: Aircraft
var flight_input: Node
var camera: Camera3D
var game: Node
var map_texture: Texture2D

var _font: Font
var _panel: StyleBoxFlat
var _modal: StyleBoxFlat  ## 模态面板（开始、暂停、坠毁）用更实的底色
var _popups: Array[Dictionary] = []
var _clock := 0.0
var _vignette: GradientTexture2D


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])
	sf.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	_font = sf
	_panel = StyleBoxFlat.new()
	_panel.bg_color = Color(0.05, 0.07, 0.09, 0.44)
	_panel.border_color = Color(1, 1, 1, 0.10)
	_panel.set_border_width_all(1)
	_panel.set_corner_radius_all(6)
	_panel.anti_aliasing = true
	_modal = _panel.duplicate() as StyleBoxFlat
	_modal.bg_color = Color(0.05, 0.07, 0.09, 0.80)
	_modal.border_color = Color(1, 1, 1, 0.16)
	_vignette = GradientTexture2D.new()
	_vignette.width = 256
	_vignette.height = 256
	_vignette.fill = GradientTexture2D.FILL_RADIAL
	_vignette.fill_from = Vector2(0.5, 0.5)
	_vignette.fill_to = Vector2(1.0, 0.5)
	var vg := Gradient.new()
	vg.set_color(0, Color(1, 1, 1, 0.0))
	vg.add_point(0.38, Color(1, 1, 1, 0.08))
	vg.add_point(0.72, Color(1, 1, 1, 0.58))
	vg.set_color(1, Color(1, 1, 1, 1.0))
	_vignette.gradient = vg


func popup(title: String, sub: String, color: Color) -> void:
	_popups.append({"title": title, "sub": sub, "color": color, "t": 0.0})
	if _popups.size() > 5:
		_popups.pop_front()


func runway_touchdown(sink: float, speed: float) -> void:
	var firm := sink >= FIRM_TOUCHDOWN_SINK
	var title := "平稳接地" if sink < 1.5 else "跑道接地"
	if firm:
		title = "接地偏重"
	popup(title, "下沉 %.1f m/s · 接地速度 %d km/h" % [sink, roundi(speed * 3.6)], C_AMBER if firm else C_CYAN)


func clear_popups() -> void:
	_popups.clear()


func _process(delta: float) -> void:
	_clock += delta
	var i := 0
	while i < _popups.size():
		_popups[i].t += delta
		if _popups[i].t > 3.4:
			_popups.remove_at(i)
		else:
			i += 1
	queue_redraw()


# ───────────────────────── 绘制小工具 ─────────────────────────

func _txt(pos: Vector2, text: String, fs: int, col: Color) -> void:
	draw_string(_font, pos + Vector2(1, 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(C_SHADOW.r, C_SHADOW.g, C_SHADOW.b, C_SHADOW.a * col.a))
	draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


func _txt_c(cx: float, y: float, text: String, fs: int, col: Color, width: float = 1200.0) -> void:
	draw_string(_font, Vector2(cx - width * 0.5 + 1, y + 1), text, HORIZONTAL_ALIGNMENT_CENTER, width, fs, Color(C_SHADOW.r, C_SHADOW.g, C_SHADOW.b, C_SHADOW.a * col.a))
	draw_string(_font, Vector2(cx - width * 0.5, y), text, HORIZONTAL_ALIGNMENT_CENTER, width, fs, col)


func _txt_r(rx: float, y: float, text: String, fs: int, col: Color) -> void:
	draw_string(_font, Vector2(rx - 600.0 + 1, y + 1), text, HORIZONTAL_ALIGNMENT_RIGHT, 600.0, fs, Color(C_SHADOW.r, C_SHADOW.g, C_SHADOW.b, C_SHADOW.a * col.a))
	draw_string(_font, Vector2(rx - 600.0, y), text, HORIZONTAL_ALIGNMENT_RIGHT, 600.0, fs, col)


func _box(r: Rect2, modal: bool = false) -> void:
	draw_style_box(_modal if modal else _panel, r)


# ───────────────────────── 主入口 ─────────────────────────

func _draw() -> void:
	if game == null:
		return
	var sz := size
	var st: int = game.state
	if st == ST_LOADING:
		_draw_loading(sz)
		return
	if aircraft == null or camera == null:
		return
	if st == ST_CRASHED:
		_draw_weather(sz)
		_draw_crashed(sz)
		return
	_draw_cloud_veil(sz)
	_draw_g_effect(sz)
	_draw_flight_path(sz)
	if st == ST_FLYING and not game.paused and not flight_input.panel_pointer_active and not flight_input.view_pointer_active:
		_draw_mouse_stick(sz)
	if game.cockpit.visible:
		if st == ST_FLYING and not game.paused:
			_draw_cockpit_hint(sz)
	else:
		_draw_instruments(sz)
		if game.combat.enabled:
			_draw_combat()
	if map_texture != null:
		_draw_minimap(sz)
	if game.combat.enabled:
		_draw_gunsight()
	if game.combat.service_progress > 0.0:
		_txt_c(sz.x * 0.5, sz.y * 0.77, "正在补给 · %.1f / %.0f 秒" % [game.combat.service_progress, game.combat.SERVICE_TIME], 18, C_CYAN)
	if game.combat.damage_flash > 0.0:
		draw_rect(Rect2(Vector2(2, 2), sz - Vector2(4, 4)), Color(C_RED, game.combat.damage_flash * 0.65), false, 4.0)
		_txt_c(sz.x * 0.5, sz.y * 0.22, "机体受击", 23, C_RED)
	_draw_weather(sz)
	var approach := _approach_runway_label()
	if not approach.is_empty():
		_draw_approach(sz, approach)
	_draw_radio(sz)
	_draw_popups(sz)
	_draw_warnings(sz, not approach.is_empty())
	if st == ST_READY:
		_draw_start(sz)
	if game.paused:
		_draw_pause(sz)


# ───────────────────────── 杆位与航迹 ─────────────────────────

func _draw_mouse_stick(sz: Vector2) -> void:
	var center := Vector2(sz.x * 0.5, sz.y - 64.0)
	var travel := 24.0
	var stick: Vector2 = flight_input.assist_stick if flight_input.keyboard_steering else flight_input.mouse_stick
	draw_rect(Rect2(center - Vector2.ONE * 29.0, Vector2.ONE * 58.0), Color(0.05, 0.07, 0.09, 0.44))
	draw_line(center - Vector2.RIGHT * travel, center + Vector2.RIGHT * travel, C_DIM, 1.0)
	draw_line(center - Vector2.DOWN * travel, center + Vector2.DOWN * travel, C_DIM, 1.0)
	draw_circle(center + stick * travel, 3.5, C_TEXT, true, -1.0, true)


func _draw_flight_path(sz: Vector2) -> void:
	# 航迹标记：飞机的实际运动方向。
	var v := aircraft.linear_velocity
	if v.length() > 12.0 and not aircraft.is_crashed:
		var target := aircraft.global_position + v.normalized() * 500.0
		if not camera.is_position_behind(target):
			var sp := camera.unproject_position(target)
			if sp.x > 0.0 and sp.x < sz.x and sp.y > 0.0 and sp.y < sz.y:
				var c := Color(C_CYAN.r, C_CYAN.g, C_CYAN.b, 0.95)
				draw_arc(sp, 7.0, 0.0, TAU, 24, c, 1.6, true)
				draw_line(sp + Vector2(-7, 0), sp + Vector2(-17, 0), c, 1.6, true)
				draw_line(sp + Vector2(7, 0), sp + Vector2(17, 0), c, 1.6, true)
				draw_line(sp + Vector2(0, -7), sp + Vector2(0, -12), c, 1.6, true)


# ───────────────────────── 仪表 ─────────────────────────

func _draw_cockpit_hint(sz: Vector2) -> void:
	var r := Rect2(20, sz.y - 56, 229, 36)
	_box(r)
	var hint := "中键观察 · 右键操作座舱"
	if flight_input.panel_pointer_active:
		hint = "左键点击开关"
	elif flight_input.view_pointer_active:
		hint = "松开中键回正"
	_txt(r.position + Vector2(12, 24), hint, 15, C_TEXT)


func _draw_combat() -> void:
	var combat: Node = game.combat
	var r := Rect2(20, 20, 236, 304)
	_box(r)
	Radar.draw_scope(self, Vector2(138, 139), 81.0, aircraft, combat, _font)
	draw_line(Vector2(r.position.x + 13, 254), Vector2(r.end.x - 13, 254), C_FAINT)
	_txt(r.position + Vector2(13, 254), "机炮 %03d    导引弹 %d" % [combat.rounds, combat.charges], 15, C_TEXT)
	_txt(r.position + Vector2(13, 275), "机体 %d%%   动力 %d%%   舵效 %d%%" % [
		roundi(aircraft.integrity * 100), roundi(aircraft.engine_health * 100), roundi(aircraft.control_health * 100)],
		13, C_RED if aircraft.integrity < 0.5 else C_DIM)
	_txt(r.position + Vector2(13, 294), "击落 %d" % combat.kills, 13, C_DIM)
	_txt_r(r.end.x - 13, r.position.y + 294, "Tab 量程", 13, C_DIM)


func _draw_gunsight() -> void:
	if aircraft.on_ground or flight_input.view_pointer_active:
		return
	var forward := aircraft.global_position - aircraft.global_basis.z * 600.0
	if camera.is_position_behind(forward):
		return
	var p := camera.unproject_position(forward)
	var color := C_TEXT if game.combat.hit_flash == 0.0 else C_AMBER
	draw_circle(p, 2.0, color, true, -1.0, true)
	for dir: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		if game.combat.hit_flash > 0.0:
			dir = dir.rotated(PI * 0.25)
		draw_line(p + dir * 6.0, p + dir * 12.0, color, 1.5, true)


func _draw_instruments(sz: Vector2) -> void:
	var r := Rect2(20, sz.y - 198, 424, 178)
	_box(r)
	_draw_attitude(Vector2(r.position.x + 72, r.position.y + 89), 54.0)

	var x0 := r.position.x + 146.0
	var y0 := r.position.y
	_txt(Vector2(x0, y0 + 28), "空速 · km/h", 13, C_DIM)
	var v_col := C_TEXT
	if aircraft.stall_warning:
		v_col = C_RED
	_txt(Vector2(x0, y0 + 74), "%d" % (aircraft.airspeed * 3.6), 44, v_col)
	var ground_speed := Vector2(aircraft.linear_velocity.x, aircraft.linear_velocity.z).length()
	_txt(Vector2(x0 + 112.0, y0 + 70), "地速 %d km/h" % roundi(ground_speed * 3.6), 13, C_DIM)

	var cols := [
		["高度 m", "%d" % (aircraft.global_position.y)],
		["升降 m/s", "%+.1f" % aircraft.vertical_speed],
		["航向", "%03d°" % int(aircraft.heading)],
		["过载", "%.1f G" % aircraft.g_load],
	]
	var cw := 68.0
	for i in cols.size():
		var cx := x0 + cw * i
		_txt(Vector2(cx, y0 + 104), cols[i][0], 12, C_DIM)
		_txt(Vector2(cx, y0 + 128), cols[i][1], 19, C_TEXT)

	# 油门条
	var ty := y0 + 158.0
	_txt(Vector2(x0, ty), "油门", 12, C_DIM)
	var bar := Rect2(x0 + 40, ty - 11, 108, 10)
	draw_rect(bar, Color(1, 1, 1, 0.12))
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * aircraft.throttle, bar.size.y)), Color(C_TEXT.r, C_TEXT.g, C_TEXT.b, 0.85))
	_txt(Vector2(bar.end.x + 8, ty), "%d%%" % (aircraft.throttle * 100.0), 13, C_TEXT)
	# 襟翼与刹车
	var flap := int(roundf(aircraft.flap_target * 2.0))
	var flap_start := r.end.x - 14.0 - 15.0
	_txt(Vector2(flap_start - 34, ty), "襟翼", 12, C_DIM)
	for i in 2:
		var fr := Rect2(flap_start + i * 9, ty - 9, 6, 10)
		if i < flap:
			draw_rect(fr, C_AMBER)
		else:
			draw_rect(fr, Color(1, 1, 1, 0.16))
	var braking := aircraft.brake_input > 0.5 or (aircraft.on_ground and aircraft.parking_brake)
	_txt(Vector2(x0 - 126, ty), "刹车", 12, C_AMBER if braking else Color(C_DIM.r, C_DIM.g, C_DIM.b, 0.45))

	# 操纵模式
	var mode := "鼠标辅助"
	var mcol := C_DIM
	if flight_input != null:
		if not flight_input.assist_enabled:
			mode = "手动操纵 · 配平 %+d%%" % roundi(flight_input.pitch_trim * 100.0)
			mcol = C_AMBER
		elif flight_input.keyboard_steering:
			mode = "键盘辅助"
			mcol = C_CYAN
	_txt_r(r.position.x + r.size.x - 14, r.position.y + 22, mode, 13, mcol)
	var gear_color := C_TEXT if aircraft.gear_target_down and aircraft.gear_extension == 1.0 else C_AMBER
	_txt_r(r.end.x - 14, r.position.y + 43, "起落架 %s · L" % aircraft.gear_label(), 13, gear_color)


func _draw_attitude(c: Vector2, r: float) -> void:
	var bank := aircraft.bank_angle
	var pitch := aircraft.pitch_angle
	draw_circle(c, r, Color(0.30, 0.47, 0.64, 0.85))
	# 地平线方向（屏幕坐标 y 向下）：右坡度时地平线右端抬高
	var d := Vector2(cos(bank), -sin(bank))
	var n := Vector2(sin(bank), cos(bank))  # 指向地面一侧，与地平线正交
	var s := -clampf(pitch / deg_to_rad(30.0), -1.2, 1.2) * r
	if s >= r * 0.98:
		# 俯冲太陡：地平线已经跑出表盘，整个表盘都是地面
		draw_circle(c, r, Color(0.36, 0.29, 0.22, 0.92))
	elif s > -r * 0.98:
		# s 贴近 ±r 时弦长趋近 0，多边形会退化，三角化失败；所以留出余量
		var h := sqrt(maxf(r * r - s * s, 0.0))
		var a := c - n * s + d * h
		var b := c - n * s - d * h
		var ang_a := atan2(a.y - c.y, a.x - c.x)
		var ang_b := atan2(b.y - c.y, b.x - c.x)
		var ang_n := atan2(n.y, n.x)
		var to_n := wrapf(ang_n - ang_a, 0.0, TAU)
		var to_b := wrapf(ang_b - ang_a, 0.0, TAU)
		var sweep := to_b if to_n <= to_b else to_b - TAU
		var pts := PackedVector2Array([a])
		for i in range(1, 16):
			var ang := ang_a + sweep * i / 16.0
			pts.append(c + Vector2(cos(ang), sin(ang)) * r)
		pts.append(b)
		draw_colored_polygon(pts, Color(0.36, 0.29, 0.22, 0.92))
		draw_line(a, b, C_TEXT, 1.6, true)
		for deg: float in [-20.0, -10.0, 10.0, 20.0]:
			var off := deg / 30.0 * r
			if absf(off) < r * 0.86:
				var mid := c + n * off
				var half := r * (0.42 if absf(deg) > 15.0 else 0.26)
				draw_line(mid - d * half, mid + d * half, C_DIM, 1.2, true)
	draw_arc(c, r, 0.0, TAU, 48, Color(1, 1, 1, 0.55), 1.4, true)
	draw_line(c + Vector2(-r * 0.62, 0), c + Vector2(-r * 0.2, 0), C_AMBER, 2.2, true)
	draw_line(c + Vector2(r * 0.2, 0), c + Vector2(r * 0.62, 0), C_AMBER, 2.2, true)
	draw_circle(c, 2.2, C_AMBER)


# ───────────────────────── 小地图 ─────────────────────────

func _map_pt(x: float, z: float, r: Rect2) -> Vector2:
	return Vector2(r.position.x + (x + TerrainData.HALF) / TerrainData.SIZE * r.size.x,
			r.position.y + (z + TerrainData.HALF) / TerrainData.SIZE * r.size.y)


func _draw_minimap(sz: Vector2) -> void:
	var side := 214.0
	var outer := Rect2(sz.x - 20 - side, sz.y - 20 - side, side, side)
	_box(outer)
	var inner := outer.grow(-6.0)
	draw_texture_rect(map_texture, inner, false, Color(1, 1, 1, 0.92))
	for airport in TerrainData.AIRPORTS:
		_draw_map_airport(airport, inner)
	# 飞机
	var p := aircraft.global_position
	var mp := _map_pt(p.x, p.z, inner)
	if inner.has_point(mp):
		var f := -aircraft.global_basis.z
		var fwd := Vector2(f.x, f.z).normalized()
		if fwd.length() < 0.5:
			fwd = Vector2(0, -1)
		var side_v := Vector2(-fwd.y, fwd.x)
		var tri := PackedVector2Array([mp + fwd * 8.0, mp - fwd * 5.0 + side_v * 5.0, mp - fwd * 2.0, mp - fwd * 5.0 - side_v * 5.0])
		draw_colored_polygon(tri, C_TEXT)
	_txt(Vector2(outer.position.x + 10, outer.position.y + 22), "N", 13, C_DIM)
	_txt(Vector2(outer.position.x + 10, outer.position.y + outer.size.y - 10), "%.1f km" % (TerrainData.SIZE / 1000.0), 12, C_DIM)


func _draw_map_airport(airport: Dictionary, inner: Rect2) -> void:
	var center: Vector2 = airport.center
	var offset := Vector2(TerrainData.RUNWAY_LENGTH * 0.5, 0.0).rotated(airport.angle)
	var a := _map_pt(center.x - offset.x, center.y - offset.y, inner)
	var b := _map_pt(center.x + offset.x, center.y + offset.y, inner)
	draw_line(a, b, airport.color, 2.0, true)
	if airport.supply:
		var supply := TerrainData.supply_center(center)
		var p := _map_pt(supply.x, supply.y, inner)
		draw_circle(p, 4.5, Color("#15252c"), true, -1.0, true)
		draw_circle(p, 3.0, airport.color, false, 1.25, true)
	var label_pos := (a + b) * 0.5 + Vector2(absf(offset.x) / TerrainData.SIZE * inner.size.x + 5.0, 5.0)
	_txt(label_pos, airport.label, 13, airport.color)


func _draw_weather(sz: Vector2) -> void:
	var r := Rect2(sz.x - 234.0, sz.y - 317.0, 214.0, 75.0)
	_box(r)
	var conditions: String = game.weather.label()
	if aircraft.runway_wetness > 0.18:
		conditions += " · 跑道湿滑"
	_txt(r.position + Vector2(12, 21), conditions, 14, C_TEXT)
	_txt_r(r.end.x - 12.0, r.position.y + 21.0, "G 切换天气", 12, C_DIM)
	var wind := aircraft.wind_velocity
	var speed := Vector2(wind.x, wind.z).length()
	var wind_text := "静风"
	if speed >= 0.1:
		# 气象风向指风吹来的方向，正北为 000°。
		var bearing := posmod(roundi(rad_to_deg(atan2(-wind.x, wind.z))), 360)
		wind_text = "来风 %03d° · %.1f m/s" % [bearing, speed]
		_draw_wind_arrow(r.position + Vector2(182, 39), Vector2(wind.x, wind.z) / speed)
	_txt(r.position + Vector2(12, 42), wind_text, 14, C_CYAN)
	_txt(r.position + Vector2(12, 63), game.weather.clock_label(), 14, C_TEXT)
	_txt_r(r.end.x - 12.0, r.position.y + 63.0, "[ / ] 调时间", 12, C_DIM)


func _draw_wind_arrow(center: Vector2, downwind: Vector2) -> void:
	# 与下方地图共用上北下南的方向，箭头指向空气流动的方向。
	draw_arc(center, 11.0, 0.0, TAU, 32, C_FAINT, 1.0, true)
	draw_circle(center + Vector2(0, -11), 1.8, C_TEXT, true, -1.0, true)
	var tip := center + downwind * 8.0
	var side := downwind.orthogonal() * 3.8
	draw_line(center - downwind * 7.0, tip, C_CYAN, 1.7, true)
	draw_colored_polygon(PackedVector2Array([tip, tip - downwind * 6.0 + side, tip - downwind * 6.0 - side]), C_CYAN)


# ───────────────────────── 提示与告警 ─────────────────────────

func _approach_runway_label() -> String:
	if game.state != ST_FLYING or game.paused or not flight_input.assist_enabled:
		return ""
	if aircraft.on_ground or aircraft.air_time < 2.0 or aircraft.vertical_speed > 1.0:
		return ""
	var pos := aircraft.global_position
	var v := aircraft.linear_velocity
	var track := Vector2(v.x, v.z).normalized()
	for airport in TerrainData.AIRPORTS:
		var height: float = pos.y - airport.elevation
		if height < 0.0 or height > 85.0:
			continue
		var strip: Vector2 = (Vector2(pos.x, pos.z) - airport.center).rotated(-airport.angle)
		var track_along := track.rotated(-airport.angle).x
		var beyond := absf(strip.x) - TerrainData.RUNWAY_LENGTH * 0.5
		if beyond > 650.0 or absf(strip.y) > 65.0 or absf(track_along) < 0.85:
			continue
		if beyond <= 0.0 or strip.x * track_along < 0.0:
			return airport.label
	return ""


func _draw_approach(sz: Vector2, airport: String) -> void:
	var r := Rect2(sz.x - 248.0, 20.0, 228.0, 102.0)
	_box(r)
	var p := r.position
	_txt(p + Vector2(12, 22), "%s进近" % airport, 15, C_TEXT)
	var gear_down := aircraft.gear_extension == 1.0 and aircraft.gear_target_down
	var gear_text := "起落架已放下" if gear_down else "起落架 %s · L" % aircraft.gear_label()
	_txt_r(r.end.x - 12.0, p.y + 22.0, gear_text, 13, C_CYAN if gear_down else C_AMBER)
	var stall_speed := aircraft.stall_speed()
	var speed_color := C_AMBER if aircraft.airspeed < stall_speed * 1.15 else C_TEXT
	var sink := maxf(-aircraft.vertical_speed, 0.0)
	var sink_color := C_AMBER if aircraft.agl < 25.0 and sink >= FIRM_TOUCHDOWN_SINK else C_TEXT
	_txt(p + Vector2(12, 46), "空速 km/h", 12, C_DIM)
	_txt(p + Vector2(126, 46), "下沉 m/s", 12, C_DIM)
	_txt(p + Vector2(12, 72), "%d" % roundi(aircraft.airspeed * 3.6), 24, speed_color)
	_txt(p + Vector2(126, 72), "%.1f" % sink, 24, sink_color)
	_txt(p + Vector2(12, 92), "参考 %d" % roundi(stall_speed * 1.3 * 3.6), 12, C_DIM)
	if sink_color == C_AMBER:
		_txt(p + Vector2(126, 92), "下沉偏快", 12, C_AMBER)


func _draw_cloud_veil(sz: Vector2) -> void:
	if game.weather == null:
		return
	var immersion: float = game.weather.cloud_immersion
	if immersion <= 0.01:
		return
	var daylight: float = game.weather.daylight
	var mist := Color(0.16, 0.22, 0.31).lerp(Color(0.88, 0.91, 0.95), daylight)
	draw_rect(Rect2(Vector2.ZERO, sz), Color(mist.r, mist.g, mist.b, clampf(immersion * 0.54, 0.0, 0.56)))


func _draw_g_effect(sz: Vector2) -> void:
	if game.state != ST_FLYING or game.camera_rig == null:
		return
	var g: float = game.camera_rig.g_effect
	var mag := absf(g)
	if mag <= 0.02:
		return
	var col := Color(0.02, 0.02, 0.03) if g > 0.0 else Color(0.55, 0.05, 0.04)
	var full_alpha := mag * (0.40 if g > 0.0 else 0.28)
	draw_rect(Rect2(Vector2.ZERO, sz), Color(col.r, col.g, col.b, full_alpha))
	if _vignette != null:
		var tunnel_alpha := clampf(mag * 0.92, 0.0, 0.92)
		var expand := lerpf(maxf(sz.x, sz.y) * 0.28, 0.0, mag)
		draw_texture_rect(_vignette, Rect2(Vector2.ZERO, sz).grow(expand), false, Color(col.r, col.g, col.b, tunnel_alpha))


func _draw_radio(sz: Vector2) -> void:
	if game.radio == null or not game.radio.is_active():
		return
	var a: float = game.radio.progress_alpha()
	if a <= 0.01:
		return
	var sender_str: String = game.radio.sender
	var body_str: String = game.radio.text
	var full_text := "[%s]  %s" % [sender_str, body_str]
	var tw := _font.get_string_size(full_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var w := clampf(tw + 62.0, 260.0, sz.x - 120.0)
	var r := Rect2(sz.x * 0.5 - w * 0.5, 18.0, w, 36.0)
	var bg := Color(0.05, 0.07, 0.09, 0.72 * a)
	var border := Color(game.radio.color.r, game.radio.color.g, game.radio.color.b, 0.45 * a)
	draw_rect(r, bg)
	draw_rect(r, border, false, 1.0)
	var blink := 0.45 + 0.55 * absf(sin(_clock * 6.0))
	draw_circle(r.position + Vector2(18.0, 18.0), 4.0, Color(game.radio.color.r, game.radio.color.g, game.radio.color.b, blink * a), true, -1.0, true)
	var col := Color(C_TEXT.r, C_TEXT.g, C_TEXT.b, C_TEXT.a * a)
	var scol := Color(game.radio.color.r, game.radio.color.g, game.radio.color.b, a)
	var sender_label := "[%s]" % sender_str
	var sw := _font.get_string_size(sender_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	_txt(r.position + Vector2(30.0, 23.0), sender_label, 15, scol)
	_txt(r.position + Vector2(38.0 + sw, 23.0), body_str, 15, col)


func _draw_popups(sz: Vector2) -> void:
	var y := 118.0
	for i in range(_popups.size() - 1, -1, -1):
		var pp := _popups[i]
		var t: float = pp.t
		var a := clampf(t / 0.15, 0.0, 1.0) * clampf((3.4 - t) / 0.6, 0.0, 1.0)
		var col: Color = pp.color
		_txt_c(sz.x * 0.5, y, pp.title, 26, Color(col.r, col.g, col.b, a))
		if pp.sub != "":
			_txt_c(sz.x * 0.5, y + 22.0, pp.sub, 14, Color(C_DIM.r, C_DIM.g, C_DIM.b, a * C_DIM.a))
		y += 54.0


func _draw_warnings(sz: Vector2, approaching: bool) -> void:
	if game.state != ST_FLYING or aircraft.is_crashed:
		return
	var blink := fmod(_clock, 0.5) < 0.3
	if aircraft.stall_warning and blink:
		_txt_c(sz.x * 0.5, sz.y * 0.34, "失速警告 · 减小迎角", 26, C_RED)
	elif not aircraft.on_ground and aircraft.vertical_speed < -14.0 and aircraft.agl < 160.0 and blink:
		_txt_c(sz.x * 0.5, sz.y * 0.34, "下降率过大", 24, C_AMBER)
	elif blink and not aircraft.on_ground and game.terrain != null and _terrain_alert(approaching):
		_txt_c(sz.x * 0.5, sz.y * 0.34, "地形接近 · 拉起", 26, C_RED)


func _terrain_alert(approaching: bool) -> bool:
	var p := aircraft.global_position
	var v := aircraft.linear_velocity
	var landing_ready := aircraft.gear_extension == 1.0 and aircraft.gear_target_down and v.y > -FIRM_TOUCHDOWN_SINK
	for t: float in [2.0, 4.0]:
		var q := p + v * t
		var clearance := q.y - maxf(game.terrain.surface_at(q.x, q.z), 0.0)
		if clearance >= 20.0:
			continue
		# 稳定进近允许更低的越障高度，以及沿跑道的正常接地。
		if landing_ready and ((approaching and clearance > 3.0) or game.terrain.data.on_runway(q.x, q.z)):
			continue
		return true
	return false


# ───────────────────────── 面板 ─────────────────────────

func _draw_loading(sz: Vector2) -> void:
	_txt_c(sz.x * 0.5, sz.y * 0.46, "云隼", 40, C_TEXT)
	_txt_c(sz.x * 0.5, sz.y * 0.46 + 34.0, "正在生成地形…", 16, C_DIM)
	var w := 360.0
	var bar := Rect2(sz.x * 0.5 - w * 0.5, sz.y * 0.46 + 58.0, w, 4.0)
	draw_rect(bar, Color(1, 1, 1, 0.14))
	draw_rect(Rect2(bar.position, Vector2(w * clampf(game.load_progress, 0.0, 1.0), 4.0)), C_TEXT)


const HELP_ROWS := [
	["鼠标", "左右转弯、下拉爬升、上推下降　　Z 回中　　中键观察"],
	["W / S", "油门"],
	["A / D", "方向舵（地面转向、刀锋修正）"],
	["↑ ↓", "俯仰　　← →  转弯（辅助开启时，松手回平）"],
	["空格", "刹车（地面）/ 减速板（空中）　　L  收放起落架"],
	["F", "襟翼：收起 / 一档 / 二档　　T  开关飞行辅助　　PgUp / PgDn  手动配平"],
	["C", "切换追尾 / 座舱视角　　G  切换天气"],
	["[ / ]", "游戏时间后退 / 前进 30 分钟"],
	["B", "切换对战　　左键 / Ctrl  机炮　　X  发射已锁定的导引弹"],
	["Tab", "切换雷达量程　　在南岸跑道蓝框内停稳 3 秒补给"],
	["R / Enter", "回到跑道起点"],
	["Esc", "暂停　　H  显示本帮助"],
]


func _draw_help_rows(r: Rect2, y: float) -> float:
	for row: Array in HELP_ROWS:
		_txt(Vector2(r.position.x + 34, y), row[0], 16, C_CYAN)
		_txt(Vector2(r.position.x + 132, y), row[1], 16, C_TEXT)
		y += 28.0
	return y


func _draw_start(sz: Vector2) -> void:
	var r := Rect2(sz.x * 0.5 - 400, sz.y * 0.5 - 296, 800, 592)
	_box(r, true)
	_txt_c(sz.x * 0.5, r.position.y + 56, "云隼", 38, C_TEXT)
	_txt_c(sz.x * 0.5, r.position.y + 84, "CLOUD FALCON", 14, C_DIM)
	var lines := [
		"从南岸机场起飞，穿越峡谷，或渡海前往碧湾与云崖机场。",
		"对战时用雷达搜寻北岭巡逻机，回南岸机场整备。",
	]
	for i in lines.size():
		_txt_c(sz.x * 0.5, r.position.y + 128 + i * 26.0, lines[i], 16, C_DIM)
	draw_line(Vector2(r.position.x + 34, r.position.y + 186), Vector2(r.end.x - 34, r.position.y + 186), C_FAINT, 1.0)
	_draw_help_rows(r, r.position.y + 222)
	if fmod(_clock, 1.2) < 0.8:
		_txt_c(sz.x * 0.5, r.end.y - 32, "W / Enter / 左键  自由飞行      B  开启对战", 18, C_AMBER)


func _draw_pause(sz: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, sz), Color(0, 0, 0, 0.35))
	var r := Rect2(sz.x * 0.5 - 380, sz.y * 0.5 - 240, 760, 480)
	_box(r, true)
	_txt_c(sz.x * 0.5, r.position.y + 54, "已暂停", 32, C_TEXT)
	_draw_help_rows(r, r.position.y + 104)
	_txt_c(sz.x * 0.5, r.end.y - 30, "Esc 继续　　R / Enter 回到跑道起点", 16, C_AMBER)


func _draw_crashed(sz: Vector2) -> void:
	var r := Rect2(sz.x * 0.5 - 210, 24, 420, 132)
	_box(r, true)
	_txt_c(sz.x * 0.5, r.position.y + 39, "坠毁", 30, C_RED)
	_txt_c(sz.x * 0.5, r.position.y + 70, game.crash_reason, 18, C_TEXT)
	_txt_c(sz.x * 0.5, r.position.y + 106, "R / Enter  回到跑道起点", 17, C_CYAN)
