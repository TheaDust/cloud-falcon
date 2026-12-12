extends Node
## 开发用：实测帧率。关掉垂直同步，在若干机位各停 2 秒，统计平均帧时间与渲染负载。
## 运行：godot --path . --resolution 1600x900 -- --perf

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

const WARMUP_FRAMES := 24
const MEASURE_FRAMES := 120

var _cam: Camera3D


func _ready() -> void:
	var terrain := get_parent().get_node("Terrain")
	while terrain.loading:
		await get_tree().process_frame
	var game := get_parent()
	game.weather.set_preset(0, true)
	game.weather._minutes_until_weather_change = INF
	game.hud.visible = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_cam = Camera3D.new()
	_cam.far = 90000.0
	_cam.near = 0.5
	_cam.fov = 70.0
	add_child(_cam)
	_cam.current = true
	var h := func(x: float, z: float) -> float: return terrain.surface_at(x, z)
	var spots := [
		["runway", Vector3(-3860.0, h.call(-3860.0, 5000.0) + 8.0, 5000.0), Vector3(-2500.0, 40.0, 4980.0)],
		["town_low", Vector3(-3700.0, 90.0, 5200.0), Vector3(-3200.0, 30.0, 4700.0)],
		["forest_low", Vector3(-6500.0, h.call(-6500.0, 6500.0) + 80.0, 6500.0), Vector3(-5500.0, h.call(-5500.0, 5600.0), 5600.0)],
		["canyon_bridge", Vector3(1880.0, 640.0, 700.0), Vector3(1880.0, 500.0, 0.0)],
		["bay_bridge", Vector3(7400.0, 160.0, 3300.0), Vector3(7400.0, 40.0, 2350.0)],
		["frost", Vector3(-260.0, 300.0, -10500.0), Vector3(-260.0, 100.0, -12000.0)],
		["east", Vector3(13400.0, 200.0, -2200.0), Vector3(13400.0, 40.0, -3100.0)],
		["west", Vector3(-9500.0, 150.0, 3600.0), Vector3(-9500.0, 30.0, 2690.0)],
		["overview", Vector3(0.0, 6000.0, 9000.0), Vector3(0.0, 0.0, 0.0)],
	]
	for s in spots:
		_cam.global_position = s[1]
		_cam.look_at(s[2], Vector3.UP)
		for _f in WARMUP_FRAMES:
			await get_tree().process_frame
		var t0 := Time.get_ticks_usec()
		var last := t0
		var worst := 0
		for _f in MEASURE_FRAMES:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			worst = maxi(worst, now - last)
			last = now
		var avg := float(Time.get_ticks_usec() - t0) / MEASURE_FRAMES
		print("perf %-14s avg_ms=%.2f fps=%.1f worst_ms=%.2f draw_calls=%d objects=%d primitives=%d" % [
			s[0], avg / 1000.0, 1000000.0 / avg, worst / 1000.0,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
	get_tree().quit()
