extends SceneTree
## 局部天气与全图降雨专项验证，不加载地形。用 --headless --script res://scripts/dev/local_weather_test.gd 运行。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Weather := preload("res://scripts/game/weather.gd")
var failed := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
	print("PASS " if ok else "FAIL ", label)


func _run() -> void:
	var weather := Weather.new()
	weather.environment = Environment.new()
	weather.environment.sky = Sky.new()
	weather.environment.sky.sky_material = ProceduralSkyMaterial.new()
	weather.sun = DirectionalLight3D.new()
	root.add_child(weather.sun)
	var local := weather.local_weather
	local._rng.seed = 20261212
	root.add_child(weather)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.make_current()
	var corners := {}
	for cell in local._cells:
		if minf(absf(cell.center.x), absf(cell.center.y)) > TerrainData.HALF * 0.7:
			corners[cell.center.sign()] = true
	_check(corners.size() == 4, "地图四角都有局部天气")
	var dry := true
	for i in TerrainData.AIRPORTS.size():
		dry = dry and weather.airport_wetness(i) == 0.0
	_check(dry, "开局机场干燥")
	var storm := local._storms[0]
	var old_center := storm.center
	cam.position = Vector3(old_center.x, 200.0, old_center.y)
	_check(local.label_at(cam.position) == "局部雷暴" and weather.rain_at(cam.position) > 1.4
		and weather.wind_at(cam.position, 200.0).length() > 0.0, "雷暴中心有强降雨和局部风")
	_check(weather.rain_at(cam.position + Vector3.UP * 3000.0) == 0.0, "飞出雨层后停止降雨")
	local._next_flash = 0.0
	local.advance(0.01)
	_check(local._bolt.visible and local._flashing_storm == storm, "附近雷暴产生闪电")
	local.advance(2.0)
	_check(storm.center != old_center and storm.cloud.position.x == storm.center.x
		and storm.shaft.position.z == storm.center.y, "云和雨幕同步漂移")
	var cloud := local._low_clouds[0]
	_check(local.cloud_at(cloud.cloud.position) > 0.99, "穿越低云")
	var shower := local._showers[0]
	var airport := TerrainData.AIRPORTS.back() as Dictionary
	shower.center = airport.center
	weather.advance(6.0)
	_check(weather.airport_wetness(TerrainData.AIRPORTS.size() - 1) > 0.75
		and weather.airport_wetness(0) == 0.0, "局部阵雨只打湿所在机场")
	old_center = shower.center
	weather.set_preset(Weather.Preset.TYPHOON, true)
	_check(shower.center == old_center and weather.airport_wetness(0) == 1.0, "切换全图天气保留局部天气位置")
	weather.set_preset(Weather.Preset.CLEAR, true)
	shower.age = shower.lifetime - 12.5
	local.advance(0.0)
	var rain := weather.rain_at(shower.shaft.position)
	_check(is_equal_approx(rain, 0.43), "阵雨逐渐消散")
	local.advance(12.5)
	_check(shower.center.distance_to(old_center) > 1000.0 and shower.strength == 0.0
		and weather.rain_at(shower.shaft.position) == 0.0, "天气消散后在新位置从零生成")
	local.advance(25.0)
	_check(shower.strength == 1.0 and weather.rain_at(shower.shaft.position) >= 0.85, "新位置降雨逐渐增强")
	var mist := local._mist[0]
	var previous := [shower.center, storm.center, cloud.center, mist.center]
	local.randomize_layout()
	_check(shower.center != previous[0] and storm.center != previous[1]
		and cloud.center != previous[2] and mist.center != previous[3], "重新生成布局时四类天气都重新选址")
	for preset in [Weather.Preset.RAIN, Weather.Preset.TYPHOON]:
		cam.position = Vector3(TerrainData.RUNWAY_CENTER.x, Weather.CLOUD_TOP + 100.0, TerrainData.RUNWAY_CENTER.y)
		weather.set_preset(preset, true)
		_check(weather.rain_intensity == 0.0, weather.label() + "在云顶上方切换时无雨")
		cam.position.y = Weather.CLOUD_BOTTOM
		weather.draw_rain(cam, Vector3.ZERO, Vector3.ZERO)
		_check(weather.rain_intensity == weather.global_rain_intensity and weather._rain_particles.emitting,
			weather.label() + "在云底保持全部雨量")
		cam.position.y = (Weather.CLOUD_BOTTOM + Weather.CLOUD_TOP) * 0.5
		weather.draw_rain(cam, Vector3.ZERO, Vector3.ZERO)
		_check(is_equal_approx(weather.rain_intensity, weather.global_rain_intensity * 0.5),
			weather.label() + "在云层中部雨量减半")
		cam.position.y = Weather.CLOUD_TOP
		weather.draw_rain(cam, Vector3.ZERO, Vector3.ZERO)
		_check(weather.rain_intensity == 0.0 and not weather._rain_particles.emitting
			and weather.airport_wetness(0) == 1.0, weather.label() + "到云顶停雨，地面跑道仍湿")
	print("local weather failures=", failed)
	quit(failed)
