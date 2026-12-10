extends Node
## 开发用：按预设机位截图，验收画面。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

var _cam: Camera3D


func _ready() -> void:
	var terrain := get_parent().get_node("Terrain")
	while terrain.loading:
		await get_tree().process_frame
	var game := get_parent()
	game.weather.set_preset(0, true)
	game.weather._minutes_until_weather_change = INF
	_cam = Camera3D.new()
	_cam.far = 90000.0
	_cam.near = 0.5
	_cam.fov = 70.0
	add_child(_cam)
	_cam.current = true
	var dir := OS.get_environment("SHOT_DIR")
	var only := OS.get_environment("SHOT_ONLY").split(",", false)
	var shots := _shot_list(terrain)
	var i := 0
	for s in shots:
		i += 1
		if not only.is_empty() and s[0] not in only:
			continue
		if s.size() > 3:
			game.hud.visible = s[0] == "cliff_approach"
			if game.hud.visible:
				game._start()
				game.flight_input.mouse_override = true
				var approach := Transform3D(Basis.looking_at(Vector3.BACK), s[1] + Vector3(0.0, -3.0, 33.0))
				game.aircraft.reset_to(approach, 45.0)
				game.aircraft.on_ground = false
				game.aircraft.throttle = 0.30
			game.weather.adjust_time(s[3] - game.weather.time_minutes)
		_cam.global_position = s[1]
		_cam.look_at(s[2], Vector3.UP)
		for f in 6:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png("%s/%02d_%s.png" % [dir, i, s[0]])
		print("shot ", s[0])
	get_tree().quit()


func _shot_list(terrain: Node3D) -> Array:
	var h := func(x: float, z: float) -> float: return terrain.surface_at(x, z)
	var cx := func(z: float) -> float: return TerrainData.canyon_x(z)
	return [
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
		["cliff_approach", Vector3(-11840, 130, -8790), Vector3(-11840, 92, -7320), 950.0],
	]
