extends SceneTree
## 开发用：生成地形并输出统计与小地图。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var d := TerrainData.new()
	d.generate()
	var t1 := Time.get_ticks_msec()
	print("generate ms=", t1 - t0, "  mtn_lo=", d._mtn_lo, " mtn_hi=", d._mtn_hi)

	var vmax := -1e9
	var vmin := 1e9
	var land := 0
	for v in d.heights:
		vmax = maxf(vmax, v)
		vmin = minf(vmin, v)
		if v > 0.0:
			land += 1
	print("h min=", vmin, " max=", vmax, " land ratio=", float(land) / d.heights.size())

	# 峡谷剖面：沿 z 取中心线与两岸
	for z in [6600.0, 5600.0, 4600.0, 3000.0, 0.0, -3000.0, -5000.0, -6500.0]:
		var cx: float = TerrainData.canyon_x(z)
		var line := ""
		for off in [-900.0, -600.0, -400.0, -250.0, -120.0, -60.0, 0.0, 60.0, 120.0, 250.0, 400.0, 600.0, 900.0]:
			line += "%5d " % int(d.height_at(cx + off, z))
		print("z=%6d cx=%6d | %s" % [int(z), int(cx), line])

	# 跑道平整度
	var rmin := 1e9
	var rmax := -1e9
	var a: Vector2 = d.runway_a()
	var b: Vector2 = d.runway_b()
	for i in 131:
		var p := a.lerp(b, i / 130.0)
		for j in 5:
			var hh := d.height_at(p.x, p.y + (j - 2) * 10.0)
			rmin = minf(rmin, hh)
			rmax = maxf(rmax, hh)
	print("runway h min=", rmin, " max=", rmax)

	# 跑道→峡谷口沿途最高地形
	var top := -1e9
	var m: Vector2 = d.mouth
	for i in 60:
		var p := b.lerp(m, i / 59.0)
		top = maxf(top, d.height_at(p.x, p.y))
	print("corridor max h=", top)

	t0 = Time.get_ticks_msec()
	var chunks := d.build_all_chunks()
	t1 = Time.get_ticks_msec()
	var tris := 0
	for c in chunks:
		if not c.is_empty():
			tris += (c[2] as PackedInt32Array).size() / 3
	print("chunks ms=", t1 - t0, " tris=", tris)

	t0 = Time.get_ticks_msec()
	d.build_forest_mask()
	var vegetation := d.build_all_vegetation(chunks)
	t1 = Time.get_ticks_msec()
	var counts := [0, 0, 0]
	for chunk in vegetation:
		if chunk == null:
			continue
		for kind in chunk.size():
			counts[kind] += chunk[kind].size() / 5
	print("vegetation ms=", t1 - t0, " conifers/broadleaves/shrubs=", counts)

	t0 = Time.get_ticks_msec()
	var img := d.build_minimap_image(320)
	var mask := d.build_canyon_mask_image(256)
	t1 = Time.get_ticks_msec()
	print("images ms=", t1 - t0)
	var out := OS.get_environment("SHOT_OUT")
	img.save_png(out)
	print("minimap saved ", out)
	quit()
