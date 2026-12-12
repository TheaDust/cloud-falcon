extends Node3D
## 地表附属物：公路、桥梁、村镇和港口城市。
## 公路路基已经在高度场里挖填（见 terrain_data.gd 的 _carve_roads），这里只铺路面与结构物。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Port := preload("res://scripts/terrain/port.gd")

const ROAD_HALF_WIDTH := TerrainData.ROAD_HALF_WIDTH
const ROAD_SHOULDER := TerrainData.ROAD_SHOULDER
const ROAD_LIFT := TerrainData.ROAD_LIFT
const ROAD_WIDTH := ROAD_HALF_WIDTH * 2.0
const DECK_HALF_WIDTH := 11.0
const DECK_THICKNESS := 2.4
const SLAB_THICKNESS := 0.9
const ROAD_CHUNK_LENGTH := 2048.0
const WALL_COLORS := [
	Color(0.90, 0.87, 0.78), Color(0.82, 0.76, 0.66), Color(0.86, 0.74, 0.56), Color(0.80, 0.62, 0.54),
	Color(0.68, 0.74, 0.80), Color(0.74, 0.76, 0.70), Color(0.64, 0.62, 0.60), Color(0.88, 0.80, 0.62),
]
const ROOF_COLORS := [Color(0.62, 0.30, 0.22), Color(0.55, 0.28, 0.20), Color(0.34, 0.38, 0.44), Color(0.45, 0.42, 0.40), Color(0.66, 0.36, 0.24)]
const PALETTES := {
	"default": {"walls": WALL_COLORS, "roofs": ROOF_COLORS},
	"coastal": {
		"walls": [Color(0.95, 0.92, 0.85), Color(0.92, 0.86, 0.74), Color(0.88, 0.80, 0.68), Color(0.90, 0.72, 0.62), Color(0.80, 0.85, 0.86), Color(0.94, 0.88, 0.76)],
		"roofs": [Color(0.70, 0.31, 0.21), Color(0.64, 0.28, 0.19), Color(0.74, 0.40, 0.24), Color(0.36, 0.48, 0.54), Color(0.56, 0.34, 0.24)],
	},
	"alpine": {
		"walls": [Color(0.78, 0.73, 0.64), Color(0.70, 0.68, 0.66), Color(0.84, 0.78, 0.66), Color(0.62, 0.56, 0.48), Color(0.74, 0.77, 0.78), Color(0.66, 0.60, 0.52)],
		"roofs": [Color(0.24, 0.28, 0.32), Color(0.22, 0.32, 0.28), Color(0.34, 0.34, 0.36), Color(0.42, 0.30, 0.24), Color(0.28, 0.31, 0.36)],
	},
	"basalt": {
		"walls": [Color(0.74, 0.75, 0.76), Color(0.66, 0.70, 0.74), Color(0.80, 0.76, 0.68), Color(0.72, 0.60, 0.50), Color(0.60, 0.62, 0.64), Color(0.82, 0.78, 0.72)],
		"roofs": [Color(0.26, 0.30, 0.36), Color(0.32, 0.34, 0.38), Color(0.42, 0.34, 0.28), Color(0.22, 0.25, 0.30), Color(0.48, 0.32, 0.26)],
	},
}

var data: TerrainData
var road_material: ShaderMaterial
var wall_material: ShaderMaterial

var _roof_mat: StandardMaterial3D
var _steel_mat: StandardMaterial3D
var _concrete_mat: StandardMaterial3D


func build(terrain_data: TerrainData, detail_noise: Texture2D, detail_normal: Texture2D) -> void:
	data = terrain_data
	_make_materials(detail_noise, detail_normal)
	_build_roads()
	for bridge: Dictionary in TerrainData.BRIDGES:
		_build_bridge(bridge)
	_build_towns()
	_build_ports()


func _make_materials(detail_noise: Texture2D, detail_normal: Texture2D) -> void:
	road_material = ShaderMaterial.new()
	road_material.shader = preload("res://shaders/road.gdshader")
	road_material.set_shader_parameter("detail_noise", detail_noise)
	road_material.set_shader_parameter("detail_normal", detail_normal)
	road_material.set_shader_parameter("width_m", ROAD_WIDTH)

	wall_material = ShaderMaterial.new()
	wall_material.shader = preload("res://shaders/building.gdshader")
	wall_material.set_shader_parameter("detail_noise", detail_noise)

	_roof_mat = StandardMaterial3D.new()
	_roof_mat.vertex_color_use_as_albedo = true
	_roof_mat.roughness = 0.72
	_steel_mat = StandardMaterial3D.new()
	_steel_mat.albedo_color = Color(0.56, 0.62, 0.68)
	_steel_mat.roughness = 0.55
	_steel_mat.metallic = 0.35
	_concrete_mat = StandardMaterial3D.new()
	_concrete_mat.albedo_color = Color(0.62, 0.61, 0.58)
	_concrete_mat.roughness = 0.92


## 夜间亮灯程度（0 = 白天，1 = 深夜），由 terrain.gd 按日照驱动
func set_night(night: float) -> void:
	wall_material.set_shader_parameter("night", night)


# ───────────────────────── 网格小工具 ─────────────────────────

func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ua: Vector2 = Vector2.ZERO, ub: Vector2 = Vector2.ZERO, uc: Vector2 = Vector2.ZERO) -> void:
	var n := (c - a).cross(b - a).normalized()
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_uv(uc)
	st.add_vertex(c)


## 四边形（a→b→c→d 环形），自动选绕序让正面朝 outward
func _quad_facing(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3, ua: Vector2 = Vector2.ZERO, ub: Vector2 = Vector2.ZERO, uc: Vector2 = Vector2.ZERO, ud: Vector2 = Vector2.ZERO) -> void:
	# 环 a→b→c→d 从 a 点扇形剖分成两个三角形（共用对角线 a–c），两个三角形同向：
	# 正面朝 outward 时是 (a,b,c) 与 (a,c,d)，反向时是 (a,c,b) 与 (a,d,c)。
	# 不能用 (a,b,c)+(b,c,d)：它们共用的是边 b–c，会在四边形里留下一个三角形空洞。
	if (c - a).cross(b - a).dot(outward) >= 0.0:
		_tri(st, a, b, c, ua, ub, uc)
		_tri(st, a, c, d, ua, uc, ud)
	else:
		_tri(st, a, c, b, ua, uc, ub)
		_tri(st, a, d, c, ua, ud, uc)


func _add_box(st: SurfaceTool, center: Vector3, size: Vector3, basis: Basis) -> void:
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var c: Array[Vector3] = []
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				c.append(center + basis * Vector3(sx * hx, sy * hy, sz * hz))
	# 索引 = x(1) + y(2) + z(4)
	_quad_facing(st, c[1], c[3], c[7], c[5], basis.x)
	_quad_facing(st, c[0], c[2], c[6], c[4], -basis.x)
	_quad_facing(st, c[2], c[3], c[7], c[6], basis.y)
	_quad_facing(st, c[0], c[1], c[5], c[4], -basis.y)
	_quad_facing(st, c[4], c[5], c[7], c[6], basis.z)
	_quad_facing(st, c[0], c[1], c[3], c[2], -basis.z)


func _add_tube(st: SurfaceTool, pts: PackedVector3Array, radius: float, sides: int) -> void:
	for i in pts.size() - 1:
		var p0 := pts[i]
		var p1 := pts[i + 1]
		var dir := (p1 - p0).normalized()
		var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
		var u := dir.cross(up).normalized()
		var v := dir.cross(u).normalized()
		for k in sides:
			var a0 := TAU * k / sides
			var a1 := TAU * (k + 1) / sides
			var o0 := (u * cos(a0) + v * sin(a0)) * radius
			var o1 := (u * cos(a1) + v * sin(a1)) * radius
			_quad_facing(st, p0 + o0, p0 + o1, p1 + o1, p1 + o0, o0 + o1)


func _add_mesh(node_name: String, st: SurfaceTool, material: Material, shadows: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = st.commit()
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


## 桥轴线上一点向侧面偏移 lateral、抬到高度 h 的世界坐标
func _pt(p: Vector2, lateral: float, h: float, side: Vector2) -> Vector3:
	return Vector3(p.x + side.x * lateral, h, p.y + side.y * lateral)


# ───────────────────────── 公路 ─────────────────────────

func _build_roads() -> void:
	var chunk_id := 0
	for segment: Dictionary in data.route_segments:
		var path: PackedVector2Array = segment.path
		if path.size() < 2:
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var has_tris := false
		var dist := 0.0
		var chunk_dist := 0.0
		var prev_row: Array[Vector3] = []
		var prev_uv: Array[Vector2] = []
		for i in path.size():
			var p := path[i]
			var tangent := (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)]).normalized()
			var side := tangent.orthogonal()
			if i > 0:
				var step_len := p.distance_to(path[i - 1])
				dist += step_len
				chunk_dist += step_len
			# 路基已经挖填到纵断面高度，这里取挖填后的地形再加一层路面厚度
			var h := data.height_at(p.x, p.y) + ROAD_LIFT
			var left := p - side * ROAD_HALF_WIDTH
			var right := p + side * ROAD_HALF_WIDTH
			var left_out := p - side * (ROAD_HALF_WIDTH + ROAD_SHOULDER)
			var right_out := p + side * (ROAD_HALF_WIDTH + ROAD_SHOULDER)
			# 路肩外缘压进地里，路面悬在路基上方
			var row: Array[Vector3] = [
				Vector3(left_out.x, data.height_at(left_out.x, left_out.y) - 0.8, left_out.y),
				Vector3(left.x, h, left.y),
				Vector3(right.x, h, right.y),
				Vector3(right_out.x, data.height_at(right_out.x, right_out.y) - 0.8, right_out.y),
			]
			var uv: Array[Vector2] = [Vector2(-0.3, dist), Vector2(0.0, dist), Vector2(1.0, dist), Vector2(1.3, dist)]
			if i > 0:
				for k in 3:
					_quad_facing(st, prev_row[k], prev_row[k + 1], row[k + 1], row[k], Vector3.UP, prev_uv[k], prev_uv[k + 1], uv[k + 1], uv[k])
				has_tris = true
				if chunk_dist >= ROAD_CHUNK_LENGTH and i < path.size() - 1:
					_add_mesh("Road_%d_%d" % [segment.route, chunk_id], st, road_material, false)
					chunk_id += 1
					st = SurfaceTool.new()
					st.begin(Mesh.PRIMITIVE_TRIANGLES)
					has_tris = false
					chunk_dist = 0.0
			prev_row = row
			prev_uv = uv
		if has_tris:
			_add_mesh("Road_%d_%d" % [segment.route, chunk_id], st, road_material, false)
			chunk_id += 1


# ───────────────────────── 桥梁 ─────────────────────────

func _build_bridge(bridge: Dictionary) -> void:
	var a: Vector2 = bridge.a
	var b: Vector2 = bridge.b
	var dir := (b - a).normalized()
	var side := dir.orthogonal()
	var length := a.distance_to(b)
	# 桥面与路面齐平：端头路基高度加上路面厚度
	var ha := _anchor_height(a) + ROAD_LIFT
	var hb := _anchor_height(b) + ROAD_LIFT
	var style: String = bridge.style
	var yaw := Basis(Vector3.UP, atan2(-dir.y, dir.x))
	var deck := SurfaceTool.new()
	deck.begin(Mesh.PRIMITIVE_TRIANGLES)
	var concrete := SurfaceTool.new()
	concrete.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steel := SurfaceTool.new()
	steel.begin(Mesh.PRIMITIVE_TRIANGLES)

	var n := maxi(2, ceili(length / 24.0))
	var seg := length / n
	# 悬空段：桥面明显高出地形（峡谷或海面）的范围，塔柱立在它两端
	var gap0 := -1.0
	var gap1 := -1.0
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(b, t)
		if data.height_at(p.x, p.y) < lerpf(ha, hb, t) - 20.0:
			if gap0 < 0.0:
				gap0 = t
			gap1 = t
	var span := (gap1 - gap0) * length if gap0 >= 0.0 else 0.0
	# 梁高随跨度加大：远看才是一条有体量的桥，而不是一条线
	var depth := maxf(DECK_THICKNESS, 3.0 + (span * 0.0035 if style == "suspension" else length * 0.0012))
	var u0 := 0.5 - DECK_HALF_WIDTH / ROAD_WIDTH
	var u1 := 0.5 + DECK_HALF_WIDTH / ROAD_WIDTH
	var web := DECK_HALF_WIDTH - 2.6

	var dist := 0.0
	for i in n:
		var t0 := float(i) / n
		var t1 := float(i + 1) / n
		var p0 := a.lerp(b, t0)
		var p1 := a.lerp(b, t1)
		var h0 := lerpf(ha, hb, t0)
		var h1 := lerpf(ha, hb, t1)
		# 桥面：中间 14 米是车道，两侧按路面着色器的路肩处理
		_quad_facing(deck, _pt(p0, -DECK_HALF_WIDTH, h0, side), _pt(p0, DECK_HALF_WIDTH, h0, side), _pt(p1, DECK_HALF_WIDTH, h1, side), _pt(p1, -DECK_HALF_WIDTH, h1, side), Vector3.UP, Vector2(u0, dist), Vector2(u1, dist), Vector2(u1, dist + seg), Vector2(u0, dist + seg))
		dist += seg
		# 桥面板底面
		_quad_facing(concrete, _pt(p0, -DECK_HALF_WIDTH, h0 - SLAB_THICKNESS, side), _pt(p0, DECK_HALF_WIDTH, h0 - SLAB_THICKNESS, side), _pt(p1, DECK_HALF_WIDTH, h1 - SLAB_THICKNESS, side), _pt(p1, -DECK_HALF_WIDTH, h1 - SLAB_THICKNESS, side), Vector3.DOWN)
		# 箱梁底面：比桥面窄，檐口留一道阴影线
		_quad_facing(concrete, _pt(p0, -web, h0 - depth, side), _pt(p0, web, h0 - depth, side), _pt(p1, web, h1 - depth, side), _pt(p1, -web, h1 - depth, side), Vector3.DOWN)
		for sgn: float in [-1.0, 1.0]:
			var out := Vector3(side.x * sgn, 0.0, side.y * sgn)
			_quad_facing(concrete, _pt(p0, sgn * DECK_HALF_WIDTH, h0, side), _pt(p0, sgn * DECK_HALF_WIDTH, h0 - SLAB_THICKNESS, side), _pt(p1, sgn * DECK_HALF_WIDTH, h1 - SLAB_THICKNESS, side), _pt(p1, sgn * DECK_HALF_WIDTH, h1, side), out)
			_quad_facing(concrete, _pt(p0, sgn * web, h0 - SLAB_THICKNESS, side), _pt(p0, sgn * web, h0 - depth, side), _pt(p1, sgn * web, h1 - depth, side), _pt(p1, sgn * web, h1 - SLAB_THICKNESS, side), out)
			# 护栏
			var mid := (p0 + p1) * 0.5 + side * sgn * (DECK_HALF_WIDTH - 0.3)
			_add_box(concrete, Vector3(mid.x, (h0 + h1) * 0.5 + 0.7, mid.y), Vector3(seg + 0.2, 1.4, 0.5), yaw)

	# 桥墩：悬空段之外按间距落墩，栈桥与梁桥全程落墩
	var pier_step := 62.0 if style == "viaduct" else 54.0
	var t_pier := pier_step * 0.5
	while t_pier < length:
		var t := t_pier / length
		if style == "suspension" and gap0 >= 0.0 and t > gap0 - 0.02 and t < gap1 + 0.02:
			t_pier += pier_step
			continue
		var p := a.lerp(b, t)
		var top := lerpf(ha, hb, t) - depth
		var ground := data.height_at(p.x, p.y)
		if top - ground > 3.0:
			# 盖梁 + 墩身
			var cap_h := 2.6
			var shaft_top := top - cap_h
			var bottom := ground - 6.0
			_add_box(concrete, Vector3(p.x, top - cap_h * 0.5, p.y), Vector3(7.5, cap_h, DECK_HALF_WIDTH * 2.0 - 1.0), yaw)
			_add_box(concrete, Vector3(p.x, (shaft_top + bottom) * 0.5, p.y), Vector3(5.2, shaft_top - bottom, DECK_HALF_WIDTH * 1.25), yaw)
		t_pier += pier_step

	var has_cables := style == "suspension" and gap0 >= 0.0 and gap1 > gap0
	if has_cables:
		_add_suspension(steel, a, b, dir, side, ha, hb, gap0, gap1, depth)

	_add_mesh("%s桥面" % bridge.name, deck, road_material, false)
	_add_mesh("%s结构" % bridge.name, concrete, _concrete_mat, true)
	if has_cables:
		_add_mesh("%s塔索" % bridge.name, steel, _steel_mat, true)


## 桥头高程：取接在它上面的那段公路的端头高度（已含桥面净空），保证路面与桥面齐平
func _anchor_height(p: Vector2) -> float:
	for segment: Dictionary in data.route_segments:
		var path: PackedVector2Array = segment.path
		if path.size() < 2:
			continue
		var profile: PackedFloat32Array = segment.profile
		if segment.a == p:
			return profile[0]
		if segment.b == p:
			return profile[profile.size() - 1]
	return data.height_at(p.x, p.y)


## 悬索桥：两座塔柱、主缆、吊索与锚碇拉索。构件尺寸随跨度加大。
func _add_suspension(st: SurfaceTool, a: Vector2, b: Vector2, dir: Vector2, side: Vector2, ha: float, hb: float, gap0: float, gap1: float, depth: float) -> void:
	var length := a.distance_to(b)
	var span := (gap1 - gap0) * length
	var tower_h := clampf(span * 0.11, 70.0, 300.0)
	var leg_w := clampf(4.2 + span * 0.004, 4.6, 16.0)
	var cable_r := clampf(0.7 + span * 0.0007, 0.85, 3.0)
	var hanger_r := clampf(0.26 + span * 0.00012, 0.3, 0.7)
	var steps := clampi(roundi(span / 46.0), 14, 80)
	var leg_off := DECK_HALF_WIDTH + 0.8 + leg_w * 0.5
	var edge := DECK_HALF_WIDTH - 0.4
	var yaw := Basis(Vector3.UP, atan2(-dir.y, dir.x))
	var ta := gap0
	var tb := gap1
	var top_a := lerpf(ha, hb, ta) + tower_h
	var top_b := lerpf(ha, hb, tb) + tower_h
	for t: float in [ta, tb]:
		var p := a.lerp(b, t)
		var top := top_a if t == ta else top_b
		var deck_h := lerpf(ha, hb, t)
		var ground := data.height_at(p.x, p.y) - 8.0
		for sgn: float in [-1.0, 1.0]:
			var leg := p + side * sgn * leg_off
			_add_box(st, Vector3(leg.x, (top + ground) * 0.5, leg.y), Vector3(leg_w, top - ground, leg_w), yaw)
		# 上横梁、桥面下横梁；高塔再加一道中横梁
		var beam_w := leg_off * 2.0 + leg_w
		_add_box(st, Vector3(p.x, top - leg_w * 0.45, p.y), Vector3(leg_w * 0.8, leg_w * 0.9, beam_w), yaw)
		_add_box(st, Vector3(p.x, deck_h - depth - leg_w * 0.5, p.y), Vector3(leg_w * 0.8, leg_w, beam_w), yaw)
		if tower_h > 110.0:
			_add_box(st, Vector3(p.x, deck_h + tower_h * 0.55, p.y), Vector3(leg_w * 0.7, leg_w * 0.8, beam_w), yaw)
	# 主缆与吊索
	for sgn: float in [-1.0, 1.0]:
		var cable := PackedVector3Array()
		for i in steps + 1:
			var s := float(i) / steps
			var t := lerpf(ta, tb, s)
			var p := a.lerp(b, t)
			var sag := 4.0 * s * (1.0 - s)
			var h := lerpf(top_a, top_b, s) - sag * (tower_h - 7.0)
			cable.append(_pt(p, sgn * leg_off, h, side))
			# 吊索从主缆斜拉到桥面边缘
			if i > 0 and i < steps:
				_add_tube(st, PackedVector3Array([_pt(p, sgn * leg_off, h, side), _pt(p, sgn * edge, lerpf(ha, hb, t), side)]), hanger_r, 4)
		_add_tube(st, cable, cable_r, 6)
		# 锚碇拉索：塔顶到桥面两端
		var back_a := maxf(ta - 0.06, 0.0)
		var back_b := minf(tb + 0.06, 1.0)
		_add_tube(st, PackedVector3Array([_pt(a.lerp(b, back_a), sgn * edge, lerpf(ha, hb, back_a), side), _pt(a.lerp(b, ta), sgn * leg_off, top_a, side)]), cable_r, 6)
		_add_tube(st, PackedVector3Array([_pt(a.lerp(b, back_b), sgn * edge, lerpf(ha, hb, back_b), side), _pt(a.lerp(b, tb), sgn * leg_off, top_b, side)]), cable_r, 6)


# ───────────────────────── 村镇 ─────────────────────────

func _build_towns() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261115
	var box_mesh := _box_mesh()
	var roof_mesh := _roof_mesh()
	for town: Dictionary in data.town_sites:
		var walls: Array = []
		var roofs: Array = []
		var flat_roofs: Array = []
		var center: Vector2 = town.center
		var radius: float = town.radius
		var count: int = town.count
		var pal_key: String = town.get("palette", "default")
		var palette: Dictionary = PALETTES.get(pal_key, PALETTES["default"])
		var wall_cols: Array = palette.walls
		var roof_cols: Array = palette.roofs
		var road_pts := _road_points_near(center, radius + 60.0)
		var placed: Array[Vector2] = []
		# 先把沿街两侧排满，再在镇子范围内补散落的房子，最后立一座钟楼
		_street_lots(center, radius, rng, road_pts, placed, wall_cols, roof_cols, walls, roofs)
		var tries := 0
		var city := count >= 100
		while placed.size() < count and tries < count * 40:
			tries += 1
			var angle := rng.randf() * TAU
			var p := center + Vector2(cos(angle), sin(angle)) * (sqrt(rng.randf()) * radius)
			if not _lot_free(p, 16.0, road_pts, 26.0, placed):
				continue
			var roll := rng.randf()
			if city and roll < 0.12:
				var w := rng.randf_range(11.0, 18.0)
				var d := rng.randf_range(10.0, 15.0)
				var hgt := rng.randf_range(15.0, 26.0)
				_add_flat_building(p, rng.randf() * TAU, w, d, hgt, rng, wall_cols, walls, flat_roofs)
			elif city and roll < 0.20:
				var w := rng.randf_range(20.0, 30.0)
				var d := rng.randf_range(12.0, 16.0)
				var hgt := rng.randf_range(6.5, 9.5)
				_add_house(p, rng.randf() * TAU, w, d, hgt, 2.0 + w * 0.05, rng, wall_cols, roof_cols, walls, roofs)
			else:
				var w := rng.randf_range(9.0, 20.0)
				var d := rng.randf_range(8.0, 14.0)
				var hgt := rng.randf_range(4.5, 11.0)
				if rng.randf() < 0.10:
					hgt = rng.randf_range(17.0, 28.0)
					w = rng.randf_range(8.0, 11.0)
					d = rng.randf_range(8.0, 11.0)
				_add_house(p, rng.randf() * TAU, w, d, hgt, rng.randf_range(2.2, 4.0) + w * 0.08, rng, wall_cols, roof_cols, walls, roofs)
			placed.append(p)
		if count >= 60:
			for _try in 80:
				var angle := rng.randf() * TAU
				var p := center + Vector2(cos(angle), sin(angle)) * (sqrt(rng.randf()) * radius * 0.4)
				if not _lot_free(p, 18.0, road_pts, 26.0, placed):
					continue
				_add_house(p, rng.randf() * TAU, 7.0, 7.0, rng.randf_range(24.0, 30.0), 9.0, rng, wall_cols, roof_cols, walls, roofs)
				placed.append(p)
				break
		_add_multimesh("%sWalls" % town.name, box_mesh, wall_material, walls, true)
		_add_multimesh("%sRoofs" % town.name, roof_mesh, _roof_mat, roofs)
		_add_multimesh("%sFlatRoofs" % town.name, box_mesh, _roof_mat, flat_roofs)


func _build_ports() -> void:
	var rail_mat := ShaderMaterial.new()
	rail_mat.shader = preload("res://shaders/railway.gdshader")
	var drum := CylinderMesh.new()
	drum.top_radius = 0.5
	drum.bottom_radius = 0.5
	drum.height = 1.0
	drum.radial_segments = 16
	drum.rings = 0
	var box := _box_mesh()
	var roof := _roof_mesh()
	for site: Dictionary in TerrainData.PORTS:
		var port := Port.new(site)
		var yaw := -(site.axis as Vector2).angle()
		var origin := Vector3(site.shore.x, 0.0, site.shore.y)
		var frame := Transform3D(Basis(Vector3.UP, yaw), origin)
		var prefix: String = site.name
		_add_multimesh(prefix + "港区", box, _roof_mat, port.boxes, false, frame)
		_add_multimesh(prefix + "罐区", drum, _roof_mat, port.drums, false, frame)
		_add_multimesh(prefix + "铁路", box, rail_mat, port.tracks, true, frame)

		var rng := RandomNumberGenerator.new()
		rng.seed = prefix.hash()
		var palette: Dictionary = PALETTES[site.palette]
		var walls: Array = []
		var roofs: Array = []
		var flat: Array = []
		# 港库、带跨厂房、站房。
		for z in [-252, -170, -88, 72, 154, 236]:
			_add_house(TerrainData.port_point(site, 166, z), yaw, 104, 54, 15, 7, rng, palette.walls, palette.roofs, walls, roofs)
		for yard: int in site.yards:
			var length := rng.randf_range(140, 198)
			var height := rng.randf_range(14, 25)
			for j in 3:
				var p := TerrainData.port_point(site, absi(yard), signi(yard) * (74 + j * 33))
				_add_house(p, yaw, length, 28, height, 7, rng, palette.walls, [Port.STEEL, Port.OXIDE], walls, roofs)
		_add_house(TerrainData.port_point(site, 2608, 50), yaw, 162, 32, 16, 9, rng, palette.walls, palette.roofs, walls, roofs)
		# 车站周围留广场，市中心采用较高的平顶楼，外围混入坡顶住宅。
		for col: int in site.blocks:
			var x := TerrainData.CITY_END - 48 - col * 96
			for z: int in [-259, -169, -78, 74, 166, 258]:
				if z == 74 and absf(x - 2608) < 144:
					continue
				var central := absf(x - 2608) < 225 and absi(z) < 200
				if not central and rng.randf() < 0.12:
					continue
				for i in 3:
					for j in 3:
						if i == 1 and j == 1:
							continue
						var p := TerrainData.port_point(site, x + (i - 1) * 25, z + (j - 1) * 24)
						var w := rng.randf_range(15, 21)
						var d := rng.randf_range(13, 20)
						if central or rng.randf() < 0.36:
							var h := rng.randf_range(22, 56) if central else rng.randf_range(10, 23)
							_add_flat_building(p, yaw, w, d, h, rng, palette.walls, walls, flat)
						else:
							_add_house(p, yaw, w, d, rng.randf_range(6, 15), 5, rng, palette.walls, palette.roofs, walls, roofs)
		_add_multimesh(prefix + "街区", box, wall_material, walls, true)
		_add_multimesh(prefix + "坡顶", roof, _roof_mat, roofs)
		_add_multimesh(prefix + "平顶", box, _roof_mat, flat)


## 沿街两侧排房子：面宽顺着公路，间距 2～5 米
func _street_lots(center: Vector2, radius: float, rng: RandomNumberGenerator, road_pts: PackedVector2Array, placed: Array[Vector2], wall_cols: Array, roof_cols: Array, walls: Array, roofs: Array) -> void:
	for segment: Dictionary in data.route_segments:
		var path: PackedVector2Array = segment.path
		for i in path.size() - 1:
			var a := path[i]
			var b := path[i + 1]
			var seg_len := a.distance_to(b)
			if seg_len < 0.01:
				continue
			var tangent := (b - a) / seg_len
			var side := tangent.orthogonal()
			var yaw := atan2(-tangent.y, tangent.x)
			var s := 0.0
			while s < seg_len:
				var w := rng.randf_range(10.0, 18.0)
				var d := rng.randf_range(9.0, 13.0)
				var mid := s + w * 0.5
				s = s + w + rng.randf_range(2.0, 5.0)
				if mid >= seg_len:
					break
				var p := a + tangent * mid
				if p.distance_to(center) > radius or rng.randf() < 0.08:
					continue
				for sgn: float in [-1.0, 1.0]:
					var lot := p + side * sgn * (ROAD_HALF_WIDTH + ROAD_SHOULDER + 3.5 + d * 0.5)
					if not _lot_free(lot, 9.0, road_pts, ROAD_HALF_WIDTH + ROAD_SHOULDER + 1.0, placed):
						continue
					_add_house(lot, yaw, w, d, rng.randf_range(5.0, 11.0), rng.randf_range(2.2, 4.0) + w * 0.08, rng, wall_cols, roof_cols, walls, roofs)
					placed.append(lot)


## 地块可用：避开跑道、进近区和公路，建筑落在平缓陆地上。
func _lot_free(p: Vector2, spacing: float, road_pts: PackedVector2Array, road_clear: float, placed: Array[Vector2]) -> bool:
	if TerrainData.airport_clearance(p) or data.height_at(p.x, p.y) < 2.5:
		return false
	var hx := data.height_at(p.x + 12.0, p.y) - data.height_at(p.x - 12.0, p.y)
	var hz := data.height_at(p.x, p.y + 12.0) - data.height_at(p.x, p.y - 12.0)
	if Vector2(hx, hz).length() / 24.0 > 0.30:
		return false
	for q in road_pts:
		if q.distance_squared_to(p) < road_clear * road_clear:
			return false
	for q in placed:
		if q.distance_to(p) < spacing:
			return false
	return true


func _footprint_range(p: Vector2, yaw: float, w: float, d: float) -> Vector2:
	var low := 1e9
	var high := -1e9
	for sx: float in [-0.5, 0.5]:
		for sz: float in [-0.5, 0.5]:
			var c := p + Vector2(sx * w, sz * d).rotated(-yaw)
			var hh := data.height_at(c.x, c.y)
			low = minf(low, hh)
			high = maxf(high, hh)
	return Vector2(low, high)


## 一栋房子：墙体（带窗格，尺寸写进实例自定义数据）+ 人字屋顶
func _add_house(p: Vector2, yaw: float, w: float, d: float, hgt: float, roof_h: float, rng: RandomNumberGenerator, wall_cols: Array, roof_cols: Array, walls: Array, roofs: Array) -> void:
	var basis := Basis(Vector3.UP, yaw)
	var span := _footprint_range(p, yaw, w, d)
	var base := span.x - 1.2
	var top := span.y + hgt
	var wall_h := top - base
	walls.append([
		Transform3D(basis.scaled_local(Vector3(w, wall_h, d)), Vector3(p.x, (base + top) * 0.5, p.y)),
		wall_cols[rng.randi() % wall_cols.size()],
		Color(w / 64.0, wall_h / 64.0, d / 64.0, rng.randf()),
	])
	roofs.append([Transform3D(basis.scaled_local(Vector3(w * 1.12, roof_h, d * 1.12)), Vector3(p.x, top + roof_h * 0.5, p.y)), roof_cols[rng.randi() % roof_cols.size()]])


## 平顶中层建筑：主体墙 + 女儿墙顶板 + 屋顶设备间
func _add_flat_building(p: Vector2, yaw: float, w: float, d: float, hgt: float, rng: RandomNumberGenerator, wall_cols: Array, walls: Array, flat_roofs: Array) -> void:
	var basis := Basis(Vector3.UP, yaw)
	var span := _footprint_range(p, yaw, w, d)
	var base := span.x - 1.2
	var top := span.y + hgt
	var wall_h := top - base
	walls.append([
		Transform3D(basis.scaled_local(Vector3(w, wall_h, d)), Vector3(p.x, (base + top) * 0.5, p.y)),
		wall_cols[rng.randi() % wall_cols.size()],
		Color(w / 64.0, wall_h / 64.0, d / 64.0, rng.randf()),
	])
	var slab_col := Color(0.46, 0.48, 0.50)
	flat_roofs.append([Transform3D(basis.scaled_local(Vector3(w * 1.04, 0.9, d * 1.04)), Vector3(p.x, top + 0.45, p.y)), slab_col])
	flat_roofs.append([Transform3D(basis.scaled_local(Vector3(w * 0.34, 2.2, d * 0.34)), Vector3(p.x, top + 2.0, p.y)), slab_col.darkened(0.14)])


func _road_points_near(center: Vector2, radius: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for segment: Dictionary in data.route_segments:
		for p: Vector2 in segment.path:
			if p.distance_squared_to(center) < radius * radius:
				out.append(p)
	return out


func _box_mesh() -> Mesh:
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	return bm


## 单位人字屋顶：底面 1×1，屋脊沿 X 轴，高 1
func _roof_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-0.5, -0.5, -0.5)
	var b := Vector3(0.5, -0.5, -0.5)
	var c := Vector3(0.5, -0.5, 0.5)
	var d := Vector3(-0.5, -0.5, 0.5)
	var e := Vector3(-0.5, 0.5, 0.0)
	var f := Vector3(0.5, 0.5, 0.0)
	_quad_facing(st, a, b, f, e, Vector3(0, 1, -1))
	_quad_facing(st, d, c, f, e, Vector3(0, 1, 1))
	_tri(st, a, d, e)
	_tri(st, b, c, f)
	return st.commit()


## items 每项 = [Transform3D, 颜色, 自定义数据（可选）]
func _add_multimesh(node_name: String, mesh: Mesh, material: Material, items: Array, custom := false, frame := Transform3D.IDENTITY) -> void:
	if items.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = items.size()
	for i in items.size():
		mm.set_instance_transform(i, items[i][0])
		mm.set_instance_color(i, items[i][1])
		if custom:
			mm.set_instance_custom_data(i, items[i][2])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.transform = frame
	mmi.multimesh = mm
	mmi.material_override = material
	add_child(mmi)
