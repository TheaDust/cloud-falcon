extends SceneTree
## 开发用：生成地形，输出标出机场与路线的大尺寸俯视图，并检查跑道平整度、路基贴合与路线坡度。
## 运行：Godot --headless --path . --script res://scripts/dev/world_probe.gd
## 环境变量 SHOT_OUT 指定输出 PNG；PROBE_LINES="x0,z0,x1,z1;..." 打印沿线地形剖面。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Props := preload("res://scripts/terrain/props.gd")

const IMG := 1024


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var d := TerrainData.new()
	d.generate()
	var land_cells := 0
	for v in d.heights:
		if v > 0.0:
			land_cells += 1
	var land_km2 := float(land_cells) * TerrainData.CELL * TerrainData.CELL / 1_000_000.0
	print("generate ms=", Time.get_ticks_msec() - t0, "  N=", TerrainData.N, " size=", TerrainData.SIZE, " land_km2=%.1f (%.1f%%)" % [land_km2, 100.0 * land_cells / float(d.heights.size())])
	print("water_test_pt (20000,20000) h=%.2f  (-8500,4900) h=%.2f" % [d.height_at(20000.0, 20000.0), d.height_at(-8500.0, 4900.0)])
	for lh: Dictionary in TerrainData.LIGHTHOUSES:
		var lp: Vector2 = lh.pos
		print("lighthouse %s pos=%s h=%.1f" % [lh.name, lp, d.height_at(lp.x, lp.y)])
	var t1 := Time.get_ticks_msec()
	d.plan_routes()
	var t2 := Time.get_ticks_msec()
	d.carve_routes()
	var t3 := Time.get_ticks_msec()
	print("plan_routes ms=", t2 - t1, "  carve_routes ms=", t3 - t2)

	var out := OS.get_environment("SHOT_OUT")
	var img := d.build_minimap_image(IMG)
	for airport: Dictionary in TerrainData.AIRPORTS:
		var axis := Vector2.RIGHT.rotated(airport.angle)
		var side := axis.orthogonal()
		var rmin := 1e9
		var rmax := -1e9
		for i in 131:
			var p: Vector2 = airport.center + axis * (i / 130.0 - 0.5) * TerrainData.RUNWAY_LENGTH
			for j in 5:
				var q: Vector2 = p + side * (j - 2) * 10.0
				var hh := d.height_at(q.x, q.y)
				rmin = minf(rmin, hh)
				rmax = maxf(rmax, hh)
			_mark(img, p, airport.color)
		print("airport %s elev=%.1f h min=%.2f max=%.2f" % [airport.label, airport.elevation, rmin, rmax])

	var total_length := 0.0
	for segment: Dictionary in d.route_segments:
		var path: PackedVector2Array = segment.path
		var profile: PackedFloat32Array = segment.profile
		var max_slope := 0.0
		var h_min := 1e9
		var h_max := -1e9
		var length := 0.0
		var poke := -1e9
		var float_gap := 1e9
		for i in path.size():
			var p := path[i]
			var hh := d.height_at(p.x, p.y)
			h_min = minf(h_min, hh)
			h_max = maxf(h_max, hh)
			var tangent := (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)]).normalized()
			var side := tangent.orthogonal()
			for sgn: float in [-1.0, 1.0]:
				var e := p + side * sgn * 7.0
				var diff := d.height_at(e.x, e.y) - profile[i]
				poke = maxf(poke, diff)
				float_gap = minf(float_gap, diff)
			if i > 0:
				var step := path[i].distance_to(path[i - 1])
				length += step
				if step > 0.5:
					max_slope = maxf(max_slope, absf(profile[i] - profile[i - 1]) / step)
			_mark(img, p, Color(1.0, 0.25, 0.25), 1)
		total_length += length
		print("route %d %s -> %s  len=%.0f  h=%.0f..%.0f  max_slope=%.2f  bridge=%s  edge_above_road=%.2f  edge_below_road=%.2f" % [
			segment.route, segment.a, segment.b, length, h_min, h_max, max_slope, segment.bridge != null, poke, float_gap])
	print("route total km=%.1f" % (total_length / 1000.0))
	for town: Dictionary in d.town_sites:
		var c: Vector2 = town.center
		var h0 := d.height_at(c.x, c.y)
		var hx := d.height_at(c.x + 60.0, c.y) - d.height_at(c.x - 60.0, c.y)
		var hz := d.height_at(c.x, c.y + 60.0) - d.height_at(c.x, c.y - 60.0)
		print("town %s center=%s h=%.0f slope=%.2f" % [town.name, c, h0, Vector2(hx, hz).length() / 120.0])
	for bridge: Dictionary in TerrainData.BRIDGES:
		var a: Vector2 = bridge.a
		var b: Vector2 = bridge.b
		var span := 0.0
		var best := 0.0
		for i in 101:
			var p := a.lerp(b, i / 100.0)
			if d.height_at(p.x, p.y) < 2.0:
				span += a.distance_to(b) / 100.0
				best = maxf(best, span)
			else:
				span = 0.0
		print("bridge %s len=%.0f water_span=%.0f h_a=%.0f h_b=%.0f" % [bridge.name, a.distance_to(b), best, d.height_at(a.x, a.y), d.height_at(b.x, b.y)])
		for i in 41:
			_mark(img, a.lerp(b, i / 40.0), Color(1.0, 0.55, 0.0), 1)

	# 每 4000 米一条网格线，便于读坐标
	var grid_extent := int(TerrainData.HALF / 4000.0)
	for k in range(-grid_extent, grid_extent + 1):
		var world := k * 4000.0
		for s in IMG:
			var px := int((world + TerrainData.HALF) / TerrainData.SIZE * IMG)
			if px >= 0 and px < IMG:
				img.set_pixel(px, s, img.get_pixel(px, s).lerp(Color(1, 1, 1), 0.35))
				img.set_pixel(s, px, img.get_pixel(s, px).lerp(Color(1, 1, 1), 0.35))
	for town: Dictionary in TerrainData.TOWNS:
		_mark(img, town.center, Color(1.0, 1.0, 0.2), 3)
	img.save_png(out)
	print("saved ", out)

	var t4 := Time.get_ticks_msec()
	d.build_forest_mask()
	d.build_clear_mask()
	var chunks := d.build_all_chunks()
	var t5 := Time.get_ticks_msec()
	var tris := 0
	for chunk: Array in chunks:
		if not chunk.is_empty():
			tris += (chunk[2] as PackedInt32Array).size() / 3
	print("chunks ms=", t5 - t4, "  tris=", tris)
	var veg := d.build_all_vegetation(chunks)
	var counts := PackedInt32Array()
	counts.resize(TerrainData.Plant.size())
	for item in veg:
		if item == null:
			continue
		for kind in counts.size():
			counts[kind] += (item[kind] as PackedFloat32Array).size() / TerrainData.PLANT_STRIDE
	print("vegetation ms=", Time.get_ticks_msec() - t5, "  counts=", counts)
	var t6 := Time.get_ticks_msec()
	d.build_terrain_map_image(1024)
	print("terrain_map ms=", Time.get_ticks_msec() - t6)

	# PROBE_ROAD=1 逐点比较路面与路幅内实际地形，找出被地形盖住的位置。
	if OS.get_environment("PROBE_ROAD") == "1":
		for segment: Dictionary in d.route_segments:
			var path: PackedVector2Array = segment.path
			if path.size() < 2:
				continue
			var worst := -1e9
			var worst_at := Vector2.ZERO
			var worst_ribbon := 0.0
			var worst_ground := 0.0
			var covered := 0
			var samples := 0
			for i in path.size() - 1:
				var a := path[i]
				var b := path[i + 1]
				var dir := (b - a).normalized()
				var side := dir.orthogonal()
				var ha := d.height_at(a.x, a.y) + Props.ROAD_LIFT
				var hb := d.height_at(b.x, b.y) + Props.ROAD_LIFT
				var steps := maxi(1, ceili(a.distance_to(b) / 2.0))
				for k in steps:
					var t := float(k) / steps
					var c := a.lerp(b, t)
					var ribbon := lerpf(ha, hb, t)
					for offset: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
						var lat := Props.ROAD_HALF_WIDTH * offset
						var q := c + side * lat
						var ground := d.height_at(q.x, q.y)
						samples += 1
						if ground > ribbon:
							covered += 1
						if ground - ribbon > worst:
							worst = ground - ribbon
							worst_at = q
							worst_ribbon = ribbon
							worst_ground = ground
			print("roadcheck %d %s -> %s  covered=%d/%d  worst=%.2f at %s ribbon=%.2f ground=%.2f" % [
				segment.route, segment.a, segment.b, covered, samples, worst, worst_at, worst_ribbon, worst_ground])

	# PROBE_CROSS="x,z" 打印最近路径点的横断面：路中线、路面与两侧各距离处的地形
	if OS.get_environment("PROBE_CROSS") != "":
		var cv := OS.get_environment("PROBE_CROSS").split_floats(",")
		var want := Vector2(cv[0], cv[1])
		var best_i := -1
		var best_seg := -1
		var best_d := 1e18
		for si in d.route_segments.size():
			var path: PackedVector2Array = d.route_segments[si].path
			for i in path.size():
				var dd := path[i].distance_squared_to(want)
				if dd < best_d:
					best_d = dd
					best_i = i
					best_seg = si
		if best_seg >= 0:
			var seg: Dictionary = d.route_segments[best_seg]
			var path: PackedVector2Array = seg.path
			var profile: PackedFloat32Array = seg.profile
			for k in range(maxi(best_i - 3, 0), mini(best_i + 4, path.size())):
				var p := path[k]
				var tangent := (path[mini(k + 1, path.size() - 1)] - path[maxi(k - 1, 0)]).normalized()
				var side := tangent.orthogonal()
				var text := ""
				for lat: float in [-19.0, -13.0, -10.5, -7.0, -3.5, 0.0, 3.5, 7.0, 10.5, 13.0, 19.0]:
					var q := p + side * lat
					text += "%.2f " % d.height_at(q.x, q.y)
				print("cross %d %s  profile=%.2f center=%.2f | %s" % [k, p, profile[k], d.height_at(p.x, p.y), text])

	# PROBE_TURN=1 统计各路段相邻线段的转角与点距，排查路面网格扭曲
	if OS.get_environment("PROBE_TURN") == "1":
		for segment: Dictionary in d.route_segments:
			var path: PackedVector2Array = segment.path
			if path.size() < 3:
				continue
			var max_turn := 0.0
			var sharp := 0
			var min_step := 1e9
			var max_step := 0.0
			for i in range(1, path.size() - 1):
				var d0 := path[i] - path[i - 1]
				var d1 := path[i + 1] - path[i]
				var turn := absf(d0.angle_to(d1))
				max_turn = maxf(max_turn, turn)
				if turn > deg_to_rad(50.0):
					sharp += 1
				min_step = minf(min_step, d0.length())
				max_step = maxf(max_step, d0.length())
			print("turn %d %s -> %s  points=%d max_turn=%.1f sharp=%d step=%.1f..%.1f" % [
				segment.route, segment.a, segment.b, path.size(), rad_to_deg(max_turn), sharp, min_step, max_step])

	# PROBE_PATH=1 打印各路段每约 400 米的走向
	if OS.get_environment("PROBE_PATH") == "1":
		for segment: Dictionary in d.route_segments:
			var path: PackedVector2Array = segment.path
			var text := ""
			for i in range(0, path.size(), 33):
				text += "(%d,%d h%d) " % [path[i].x, path[i].y, d.height_at(path[i].x, path[i].y)]
			print("path %d %s -> %s | %s" % [segment.route, segment.a, segment.b, text])

	# PROBE_SPIKE=1 找高度场里的尖刺：比四周邻居都高出 60 米以上的格点
	if OS.get_environment("PROBE_SPIKE") == "1":
		var found := 0
		var n_side := TerrainData.N
		for iz in range(1, n_side - 1):
			var row := iz * n_side
			for ix in range(1, n_side - 1):
				var i := row + ix
				var hh := d.heights[i]
				var top := maxf(maxf(d.heights[i - 1], d.heights[i + 1]), maxf(d.heights[i - n_side], d.heights[i + n_side]))
				if hh > top + 60.0:
					print("spike (%d,%d) h=%.1f neighbors_max=%.1f" % [ix * int(TerrainData.CELL) - int(TerrainData.HALF), iz * int(TerrainData.CELL) - int(TerrainData.HALF), hh, top])
					found += 1
		print("spike total=", found)

	# PROBE_VIEW="x,y,z,tx,ty,tz;..." 检查机位：相机处的地形高度、视线是否被地形挡住
	for view: String in OS.get_environment("PROBE_VIEW").split(";", false):
		var v := view.split_floats(",")
		var from := Vector3(v[0], v[1], v[2])
		var to := Vector3(v[3], v[4], v[5])
		var blocked := -1e9
		for k in range(1, 61):
			var q := from.lerp(to, k / 60.0)
			blocked = maxf(blocked, maxf(d.height_at(q.x, q.z), 0.0) - q.y)
		print("view %s ground_at_camera=%.0f clearance=%.0f max_block=%.0f" % [view, d.height_at(from.x, from.z), from.y - d.height_at(from.x, from.z), blocked])

	# PROBE_NEAR="x,z,r" 打印该点附近各路段的全部路径点（原始地形、纵断面、挖填后地形）
	if OS.get_environment("PROBE_NEAR") != "":
		var nv := OS.get_environment("PROBE_NEAR").split_floats(",")
		var near := Vector2(nv[0], nv[1])
		for segment: Dictionary in d.route_segments:
			var path: PackedVector2Array = segment.path
			var profile: PackedFloat32Array = segment.profile
			for i in path.size():
				if path[i].distance_to(near) > nv[2]:
					continue
				print("near %d %s (%.0f,%.0f) profile=%.1f ground=%.1f" % [i, segment.a, path[i].x, path[i].y, profile[i], d.height_at(path[i].x, path[i].y)])

	# PROBE_CROPS="name:cx,cz,half_span;..." 按 16 米/像素输出局部放大图
	var crops := OS.get_environment("PROBE_CROPS").split(";", false)
	if not crops.is_empty():
		var base := d.build_minimap_image(int(TerrainData.SIZE / TerrainData.CELL))
		for segment: Dictionary in d.route_segments:
			for p: Vector2 in segment.path:
				_mark(base, p, Color(1.0, 0.2, 0.2), 0)
		for bridge: Dictionary in TerrainData.BRIDGES:
			for i in 81:
				_mark(base, (bridge.a as Vector2).lerp(bridge.b, i / 80.0), Color(1.0, 0.6, 0.0), 0)
		for town: Dictionary in d.town_sites:
			_mark(base, town.center, Color(1.0, 1.0, 0.2), 2)
		for airport: Dictionary in TerrainData.AIRPORTS:
			var axis := Vector2.RIGHT.rotated(airport.angle)
			for i in 41:
				_mark(base, (airport.center as Vector2) + axis * (i / 40.0 - 0.5) * TerrainData.RUNWAY_LENGTH, airport.color, 0)
		for crop: String in crops:
			var parts := crop.split(":")
			var v := parts[1].split_floats(",")
			var half := int(v[2] / TerrainData.CELL)
			var c := Vector2i(int((v[0] + TerrainData.HALF) / TerrainData.CELL), int((v[1] + TerrainData.HALF) / TerrainData.CELL))
			var region := base.get_region(Rect2i(c - Vector2i(half, half), Vector2i(half * 2, half * 2)))
			var file := out.get_basename() + "_" + parts[0] + ".png"
			region.save_png(file)
			print("crop ", file)

	for line: String in OS.get_environment("PROBE_LINES").split(";", false):
		var v := line.split_floats(",")
		var a := Vector2(v[0], v[1])
		var b := Vector2(v[2], v[3])
		var text := ""
		for i in 41:
			var p := a.lerp(b, i / 40.0)
			text += "%d " % int(d.height_at(p.x, p.y))
		print("line %s | %s" % [line, text])
	quit()


func _mark(img: Image, world: Vector2, color: Color, half: int = 2) -> void:
	var px := Vector2i(int((world.x + TerrainData.HALF) / TerrainData.SIZE * img.get_width()), int((world.y + TerrainData.HALF) / TerrainData.SIZE * img.get_height()))
	for dy in range(-half, half + 1):
		for dx in range(-half, half + 1):
			var q := px + Vector2i(dx, dy)
			if q.x >= 0 and q.x < img.get_width() and q.y >= 0 and q.y < img.get_height():
				img.set_pixel(q.x, q.y, color)
