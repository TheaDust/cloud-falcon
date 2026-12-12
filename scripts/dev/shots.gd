extends Node
## 开发用：按预设机位截图，验收画面。
## 运行：Godot --path . -- --terrain-shots
## 环境变量：SHOT_DIR 输出目录；SHOT_ONLY="机位名,机位名" 只拍指定机位（空 = 全部）；
## SHOT_EXTRA="name:x,y,z:tx,ty,tz;..." 追加临时机位。
## 机位格式：[名称, 相机位置, 注视点, 一天里的分钟数(可选), true = 飞行视角(可选，带 HUD 与飞机)]。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

const DAY_MINUTES := 9.0 * 60.0

var _cam: Camera3D


func _ready() -> void:
	var terrain := get_parent().get_node("Terrain")
	while terrain.loading:
		await get_tree().process_frame
	var game := get_parent()
	game.weather.set_preset(0, true)
	game.weather._minutes_until_weather_change = INF
	_cam = Camera3D.new()
	_cam.far = 200000.0
	_cam.near = 0.5
	_cam.fov = 70.0
	add_child(_cam)
	_cam.current = true
	var dir := OS.get_environment("SHOT_DIR")
	var only := OS.get_environment("SHOT_ONLY").split(",", false)
	var shots := _shot_list(terrain)
	for extra: String in OS.get_environment("SHOT_EXTRA").split(";", false):
		var parts := extra.split(":")
		var pos := parts[1].split_floats(",")
		var look := parts[2].split_floats(",")
		shots.append([parts[0], Vector3(pos[0], pos[1], pos[2]), Vector3(look[0], look[1], look[2])])
	var i := 0
	for s in shots:
		i += 1
		if not only.is_empty() and s[0] not in only:
			continue
		var minutes := DAY_MINUTES
		if s.size() > 3:
			minutes = s[3]
		game.weather.adjust_time(minutes - game.weather.time_minutes)
		var flying: bool = s.size() > 4 and s[4]
		game.hud.visible = flying
		if flying:
			game._start()
			game.flight_input.mouse_override = true
			var approach := Transform3D(Basis.looking_at(Vector3.BACK), s[1] + Vector3(0.0, -3.0, 33.0))
			game.aircraft.reset_to(approach, 45.0)
			game.aircraft.on_ground = false
			game.aircraft.throttle = 0.30
		_cam.global_position = s[1]
		if not flying:
			_cam.global_position.y = maxf(_cam.global_position.y, maxf(terrain.surface_at(s[1].x, s[1].z), 0.0) + 2.0)
		_cam.look_at(s[2], Vector3.UP)
		for f in 6:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png("%s/%02d_%s.png" % [dir, i, s[0]])
		print("shot %s fps=%d draw_calls=%d objects=%d primitives=%d" % [
			s[0], Engine.get_frames_per_second(),
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
	get_tree().quit()


func _shot_list(terrain: Node3D) -> Array:
	var h := func(x: float, z: float) -> float: return terrain.surface_at(x, z)
	var cx := func(z: float) -> float: return TerrainData.canyon_x(z)
	return [
		# 原有地貌机位
		["runway_high", Vector3(-4700, 190, 5350), Vector3(-2500, 40, 4800)],
		["runway_ground", Vector3(-3930, h.call(-3930, 5006) + 2.2, 5006), Vector3(-2600, 60, 4980)],
		["mouth", Vector3(cx.call(7300) - 150, 140, 7300), Vector3(cx.call(5000), 120, 5000)],
		["canyon_low", Vector3(cx.call(3200), 70, 3200), Vector3(cx.call(2200), 110, 2200)],
		["canyon_mid", Vector3(cx.call(600) + 60, 330, 600), Vector3(cx.call(-700), 150, -700)],
		["rim", Vector3(cx.call(500) + 900, 1000, 900), Vector3(cx.call(-1500), 100, -1500)],
		["peaks", Vector3(-6500, 2400, 6500), Vector3(500, 300, -500)],
		["north", Vector3(cx.call(-6200), 260, -6200), Vector3(cx.call(-4000), 80, -4000)],
		["coast", Vector3(-7400, 120, 5600), Vector3(-3300, 60, 5000)],
		["bay_island", Vector3(14180, 1250, 5110), Vector3(11250, 75, 1830), 550.0],
		["bay_lagoon", Vector3(13450, 245, 4320), Vector3(11370, 70, 2580), 555.0],
		["cliff_island", Vector3(-14420, 875, -5390), Vector3(-11280, 120, -7770), 955.0],
		["cliff_lighthouse", Vector3(-13960, 142, -6995), Vector3(-13395, 77, -7680), 1045.0],
		["cliff_approach", Vector3(-11840, 130, -8790), Vector3(-11840, 92, -7320), 950.0, true],
		# 全图与新增地物
		["overview", Vector3(0, 9000, 16000), Vector3(0, 0, -1000)],
		["atoll", Vector3(14130, 940, 15840), Vector3(12150, 0, 14130), 630.0],
		["volcano", Vector3(16300, 2600, -11350), Vector3(18800, 900, -13800), 950.0],
		["frost_airport", Vector3(-870, 520, -10710), Vector3(-630, 220, -13700), 520.0],
		["town_south", Vector3(-3050, 120, 5250), Vector3(-3300, 35, 4860)],
		["town_south_night", Vector3(-3050, 120, 5250), Vector3(-3300, 35, 4860), 21.5 * 60.0],
		["town_river", Vector3(1450, 130, 6400), Vector3(1000, 36, 6010)],
		["town_bay", Vector3(9400, 130, 1750), Vector3(9800, 16, 1280)],
		["town_east", Vector3(12300, 170, -2700), Vector3(12920, 38, -3150)],
		["town_frost", Vector3(-950, 190, -11500), Vector3(-540, 100, -12050)],
		["town_west", Vector3(-14400, 200, 5300), Vector3(-15000, 94, 4860)],
		["bay_bridge", Vector3(7360, 320, 4440), Vector3(7450, 78, 2330), 970.0],
		["bay_bridge_low", Vector3(6650, 38, 2520), Vector3(7900, 110, 2330)],
		["east_bridge", Vector3(13900, 150, -700), Vector3(13150, 70, -100)],
		["frost_bridge", Vector3(2950, 170, -9350), Vector3(2000, 60, -9350)],
		["viaduct", Vector3(-9500, 110, 3450), Vector3(-9500, 40, 2690)],
		["canyon_bridge", Vector3(1880, 640, 700), Vector3(1880, 500, 0)],
		["east_airport", Vector3(12920, 350, -2300), Vector3(13200, 40, -3100)],
		["runway_start", Vector3(-3860, h.call(-3860, 5000) + 6.0, 5000), Vector3(-2500, 40, 5000), DAY_MINUTES, true],
		["south_cape", Vector3(-14400, 950, 13300), Vector3(-7750, 300, 10600), 940.0],
		["frost_fjord", Vector3(-4700, 900, -28500), Vector3(-5300, 360, -22900), 620.0],
		["cape_pines", Vector3(-11250, 125, 11050), Vector3(-10600, 101, 11300), 955.0],
		["frost_spruces", Vector3(-2900, 112, -23410), Vector3(-2530, 66, -23050), 620.0],
		["frost_larches", Vector3(-10080, 565, -23480), Vector3(-9640, 470, -22970), 630.0],
	]
