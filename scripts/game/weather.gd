extends Node3D
## 全图天气随飞行时间变化，局部天气按世界坐标采样。风速单位为 m/s。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const LocalWeather := preload("res://scripts/game/local_weather.gd")

const MINUTES_PER_DAY := 1440.0
const MINUTES_PER_SECOND := 1.0
const TIME_STEP_MINUTES := 30.0
const CLOUD_BOTTOM := 1020.0
const CLOUD_TOP := 1760.0
const CLOUD_TILE_SIZE := 16000.0
const CLOUD_BOX_SIZE := Vector3(24000.0, 14000.0, 24000.0)
enum Preset { CLEAR, GUSTS, RAIN, TYPHOON }

const PRESETS := [
	{"name": "晴朗", "wind": Vector3.ZERO, "gust": 0.0, "cover": 0.0, "rain": 0.0},
	{"name": "阵风", "wind": Vector3(-4.0, 0.0, 5.0), "gust": 1.3, "cover": 0.35, "rain": 0.0},
	{"name": "雨天", "wind": Vector3(3.0, 0.0, 9.0), "gust": 2.6, "cover": 1.0, "rain": 1.0},
	{"name": "台风", "wind": Vector3(19.0, 0.0, 23.0), "gust": 8.0, "cover": 1.0, "rain": 1.8},
]

var environment: Environment
var sun: DirectionalLight3D
var preset := 0
var time_minutes := 9.0 * 60.0
var surface_wetness := 0.0
var daylight := 1.0
var global_rain_intensity := 0.0
var rain_intensity := 0.0
var cloud_immersion := 0.0

var local_weather := LocalWeather.new()
var _rng := RandomNumberGenerator.new()
var _airport_wetness := PackedFloat32Array()
var _minutes_until_weather_change := 0.0
var _time := 0.0
var _wind := Vector3.ZERO
var _gust := 0.0
var _cover := 0.0
var _sky: ProceduralSkyMaterial
var _clear_sky_top: Color
var _clear_horizon: Color
var _rain_particles: CPUParticles3D
var _rain_material: ShaderMaterial
var _clouds: MeshInstance3D
var _cloud_material: ShaderMaterial
var _cloud_coverage_image: Image
var cloud_coverage_texture: ImageTexture
var sun_direction := Vector3(0.4, 0.8, 0.3)
var sun_color := Color(1.0, 0.95, 0.88)
var _cloud_wind_offset := Vector2.ZERO
var _cloud_centers := PackedVector3Array()


func _ready() -> void:
	_sky = environment.sky.sky_material as ProceduralSkyMaterial
	_clear_sky_top = _sky.sky_top_color
	_clear_horizon = _sky.sky_horizon_color

	_rain_material = ShaderMaterial.new()
	_rain_material.shader = preload("res://shaders/rain_streak.gdshader")
	var drop := QuadMesh.new()
	drop.size = Vector2(0.029, 1.0)

	_rain_particles = CPUParticles3D.new()
	_rain_particles.name = "Rain"
	_rain_particles.emitting = false
	_rain_particles.amount = 1800
	_rain_particles.lifetime = 0.55
	_rain_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_rain_particles.emission_box_extents = Vector3(19.0, 12.0, 19.0)
	_rain_particles.gravity = Vector3.ZERO
	_rain_particles.spread = 3.0
	_rain_particles.particle_flag_align_y = true
	_rain_particles.scale_amount_min = 0.65
	_rain_particles.scale_amount_max = 1.28
	_rain_particles.mesh = drop
	_rain_particles.material_override = _rain_material
	_rain_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain_particles.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_rain_particles)
	_build_clouds()
	local_weather.name = "LocalWeather"
	add_child(local_weather)
	local_weather.build(_cloud_material.get_shader_parameter("detail_tex"))
	_airport_wetness.resize(TerrainData.AIRPORTS.size())
	_rng.randomize()
	set_preset(Preset.CLEAR, true)


func cycle() -> void:
	set_preset((preset + 1) % PRESETS.size())


func set_preset(next_preset: int, immediate := false) -> void:
	preset = next_preset
	# 晴天经过一段最短时长后，按恒定概率触发天气事件。
	_minutes_until_weather_change = (
		45.0 - 220.0 * log(_rng.randf_range(0.0001, 1.0)) if preset == Preset.CLEAR
		else _rng.randf_range(32.0, 75.0)
	)
	if immediate:
		var target: Dictionary = PRESETS[preset]
		_wind = target.wind
		_gust = target.gust
		_cover = target.cover
		global_rain_intensity = target.rain
		var camera := get_viewport().get_camera_3d()
		rain_intensity = rain_at(camera.global_position) if camera else global_rain_intensity
		surface_wetness = minf(global_rain_intensity, 1.0)
		for i in _airport_wetness.size():
			_airport_wetness[i] = _airport_rain(i)
		_update_lighting()


func _next_global_weather() -> int:
	if preset != Preset.CLEAR:
		return Preset.CLEAR
	var roll := _rng.randf()
	if roll < 0.60:
		return Preset.GUSTS
	return Preset.RAIN if roll < 0.90 else Preset.TYPHOON


func label() -> String:
	return PRESETS[preset].name


func clock_label() -> String:
	var minute := int(time_minutes)
	@warning_ignore("integer_division")
	return "%02d:%02d" % [minute / 60, minute % 60]


func adjust_time(minutes: float) -> void:
	time_minutes = fposmod(time_minutes + minutes, MINUTES_PER_DAY)
	_update_lighting()


func advance(delta: float) -> void:
	var previous_minute := int(time_minutes)
	var elapsed_minutes := delta * MINUTES_PER_SECOND
	time_minutes = fposmod(time_minutes + elapsed_minutes, MINUTES_PER_DAY)
	_minutes_until_weather_change -= elapsed_minutes
	if _minutes_until_weather_change <= 0.0:
		set_preset(_next_global_weather())

	_time += delta
	local_weather.advance(delta)
	var target: Dictionary = PRESETS[preset]
	_wind = _wind.move_toward(target.wind, 2.0 * delta)
	_gust = move_toward(_gust, target.gust, 0.38 * delta)
	var previous_rain := global_rain_intensity
	global_rain_intensity = move_toward(global_rain_intensity, target.rain, 0.14 * delta)
	surface_wetness = _step_wetness(surface_wetness, minf(global_rain_intensity, 1.0), delta)
	for i in _airport_wetness.size():
		_airport_wetness[i] = _step_wetness(_airport_wetness[i], _airport_rain(i), delta)

	var previous_cover := _cover
	_cover = move_toward(_cover, target.cover, 0.14 * delta)
	_cloud_wind_offset += (Vector2(_wind.x, _wind.z) * 1.4 + Vector2(6.0, -3.5)) * delta
	if _cloud_material != null:
		_cloud_material.set_shader_parameter("wind_offset", _cloud_wind_offset)
	if _cover != previous_cover or global_rain_intensity != previous_rain or int(time_minutes) != previous_minute:
		_update_lighting()


func _step_wetness(wetness: float, rain: float, delta: float) -> float:
	var rate := 0.16 if rain > wetness else 0.035
	return move_toward(wetness, rain, rate * delta)


func _airport_rain(index: int) -> float:
	var airport: Dictionary = TerrainData.AIRPORTS[index]
	return minf(rain_at(Vector3(airport.center.x, airport.elevation, airport.center.y)), 1.0)


func airport_wetness(index: int) -> float:
	return _airport_wetness[index]


func runway_wetness_at(position: Vector3) -> float:
	var nearest := 0
	var distance := INF
	var xz := Vector2(position.x, position.z)
	for i in TerrainData.AIRPORTS.size():
		var current := xz.distance_squared_to(TerrainData.AIRPORTS[i].center)
		if current < distance:
			nearest = i
			distance = current
	return airport_wetness(nearest)


func rain_at(position: Vector3) -> float:
	var global_rain := global_rain_intensity * (1.0 - smoothstep(CLOUD_BOTTOM, CLOUD_TOP, position.y))
	return maxf(global_rain, local_weather.rain_at(position))


func _update_lighting() -> void:
	# 06:00 从东侧升起，18:00 从西侧落下。
	var angle := (time_minutes / MINUTES_PER_DAY - 0.25) * TAU
	var to_sun := Vector3(cos(angle), 0.84 * sin(angle), 0.38).normalized()
	daylight = smoothstep(-0.18, 0.22, to_sun.y)
	sun_direction = to_sun
	var direct_light := smoothstep(-0.03, 0.30, to_sun.y)
	var twilight := (1.0 - smoothstep(0.03, 0.27, absf(to_sun.y))) * (1.0 - 0.72 * _cover)
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_color = Color(1.0, 0.95, 0.88).lerp(Color(1.0, 0.62, 0.37), twilight)
	sun_color = sun.light_color
	sun.light_energy = direct_light * lerpf(1.15, 0.35, _cover)
	# 太阳光强为零时，阴影图不会影响画面。
	var casts_shadows := direct_light > 0.0
	if sun.shadow_enabled != casts_shadows:
		sun.shadow_enabled = casts_shadows

	var day_top := _clear_sky_top.lerp(Color(0.31, 0.35, 0.41), _cover)
	var day_horizon := _clear_horizon.lerp(Color(0.58, 0.62, 0.65), _cover)
	var horizon := Color(0.13, 0.17, 0.26).lerp(day_horizon, daylight)
	horizon = horizon.lerp(Color(0.86, 0.43, 0.25), twilight * 0.68)
	_sky.sky_top_color = Color(0.035, 0.05, 0.10).lerp(day_top, daylight)
	_sky.sky_horizon_color = horizon
	_sky.ground_bottom_color = Color(0.035, 0.05, 0.08).lerp(Color(0.30, 0.44, 0.56), daylight)
	_sky.ground_horizon_color = horizon

	var day_fog := Color(0.66, 0.77, 0.90).lerp(Color(0.43, 0.49, 0.56), _cover)
	environment.fog_light_color = Color(0.07, 0.10, 0.17).lerp(day_fog, daylight)
	environment.fog_density = lerpf(0.00007, 0.0011, _cover) + 0.0014 * maxf(global_rain_intensity - 1.0, 0.0)
	environment.fog_aerial_perspective = lerpf(1.0, 0.2, _cover)
	environment.fog_sky_affect = 0.9 * _cover
	environment.ambient_light_color = Color(0.36, 0.45, 0.61).lerp(Color(0.80, 0.82, 0.86), daylight)
	environment.ambient_light_energy = lerpf(0.26, lerpf(0.55, 0.42, _cover), daylight)
	var haze := environment.fog_light_color.lerp(horizon, twilight * 0.80)
	local_weather.update_light(daylight, haze, environment.fog_density, sun_color, to_sun)
	if _cloud_material != null:
		_cloud_material.set_shader_parameter("sun_dir", to_sun)
		_cloud_material.set_shader_parameter("sun_color", sun.light_color)
		_cloud_material.set_shader_parameter("sky_top_color", _sky.sky_top_color)
		_cloud_material.set_shader_parameter("sky_horizon_color", _sky.sky_horizon_color)
		_cloud_material.set_shader_parameter("fog_color", environment.fog_light_color)
		_cloud_material.set_shader_parameter("fog_density", environment.fog_density)
		_cloud_material.set_shader_parameter("cloud_cover", lerpf(0.24, 0.90, _cover))
		_cloud_material.set_shader_parameter("daylight", daylight)
		_cloud_material.set_shader_parameter("twilight", twilight)


func wind_at(position: Vector3, agl: float) -> Vector3:
	var strength := lerpf(0.68, 1.0, smoothstep(0.0, 220.0, agl))
	var storm := local_weather.storm_at(position)
	var local_rain := local_weather.rain_at(position)
	var gust_strength_here := maxf(_gust, 1.5 * local_rain + 4.2 * storm)
	var base := (_wind + Vector3(-2.0, 0.0, 3.0) * local_rain + Vector3(-5.0, 0.0, 2.0) * storm) * strength
	if gust_strength_here > 0.0:
		# 不同位置的阵风有相位差，贴地时逐渐压低垂直分量。
		var phase := _time * 1.15 + position.x / 170.0 + position.z / 230.0
		var vertical := sin(phase * 1.37) * 0.55 * smoothstep(0.0, 85.0, agl)
		var gust := Vector3(sin(phase) * 0.65, vertical, sin(phase * 0.73 + 1.8))
		base += gust * gust_strength_here * strength

	# 峡谷内部上升气流与山脊乱流：仅在峡谷低空生效，不影响跑道及高空平飞基准。
	if agl > 15.0 and position.y < 780.0 and absf(position.z) < 6200.0:
		var dist := TerrainData.canyon_distance(position.x, position.z)
		if dist < 420.0:
			var wall_factor := smoothstep(420.0, 80.0, dist) * smoothstep(15.0, 45.0, agl) * (1.0 - smoothstep(560.0, 780.0, position.y))
			var thermal_phase := _time * 0.9 + position.z * 0.0085 + position.x * 0.006
			var updraft := (1.1 + 1.4 * sin(thermal_phase)) * wall_factor
			var ridge_turb := Vector3(
				cos(thermal_phase * 1.7 + position.y * 0.02) * 1.3,
				0.0,
				sin(thermal_phase * 1.3 - position.x * 0.01) * 1.1
			) * wall_factor
			base += Vector3(ridge_turb.x, updraft, ridge_turb.z)
	return base


func _build_clouds() -> void:
	const COV_RES := 256
	const DET_RES := 256

	var n_cov := FastNoiseLite.new()
	n_cov.seed = 20261210
	n_cov.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_cov.frequency = 0.012
	n_cov.fractal_octaves = 4
	var raw_cov := n_cov.get_seamless_image(COV_RES, COV_RES)

	var n_height := FastNoiseLite.new()
	n_height.seed = 7711
	n_height.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_height.frequency = 0.022
	n_height.fractal_octaves = 3
	var raw_h := n_height.get_seamless_image(COV_RES, COV_RES)

	var lo := 1.0
	var hi := 0.0
	for y in COV_RES:
		for x in COV_RES:
			var v := raw_cov.get_pixel(x, y).r
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var span := maxf(hi - lo, 0.05)

	_cloud_coverage_image = Image.create(COV_RES, COV_RES, false, Image.FORMAT_RG8)
	var best_pt := Vector2.ZERO
	var best_val := -1.0
	for y in COV_RES:
		for x in COV_RES:
			var r := clampf((raw_cov.get_pixel(x, y).r - lo) / span, 0.0, 1.0)
			var g := raw_h.get_pixel(x, y).r
			_cloud_coverage_image.set_pixel(x, y, Color(r, g, 0.0, 1.0))
			if r > best_val:
				best_val = r
				best_pt = Vector2(x, y)
			if r >= 0.74 and (x % 16 == 0) and (y % 16 == 0):
				var wx := float(x) / COV_RES * CLOUD_TILE_SIZE
				var wz := float(y) / COV_RES * CLOUD_TILE_SIZE
				if wx > CLOUD_TILE_SIZE * 0.5:
					wx -= CLOUD_TILE_SIZE
				if wz > CLOUD_TILE_SIZE * 0.5:
					wz -= CLOUD_TILE_SIZE
				_cloud_centers.append(Vector3(wx, 1320.0, wz))
	if _cloud_centers.is_empty():
		var wx := best_pt.x / COV_RES * CLOUD_TILE_SIZE
		var wz := best_pt.y / COV_RES * CLOUD_TILE_SIZE
		if wx > CLOUD_TILE_SIZE * 0.5:
			wx -= CLOUD_TILE_SIZE
		if wz > CLOUD_TILE_SIZE * 0.5:
			wz -= CLOUD_TILE_SIZE
		_cloud_centers.append(Vector3(wx, 1320.0, wz))

	var n_fbm := FastNoiseLite.new()
	n_fbm.seed = 31415
	n_fbm.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_fbm.frequency = 0.015
	n_fbm.fractal_octaves = 4
	var raw_fbm := n_fbm.get_seamless_image(DET_RES, DET_RES)

	var n_worley := FastNoiseLite.new()
	n_worley.seed = 27182
	n_worley.noise_type = FastNoiseLite.TYPE_CELLULAR
	n_worley.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	n_worley.frequency = 0.020
	n_worley.fractal_octaves = 2
	var raw_worley := n_worley.get_seamless_image(DET_RES, DET_RES)

	var n_erode := FastNoiseLite.new()
	n_erode.seed = 98765
	n_erode.noise_type = FastNoiseLite.TYPE_CELLULAR
	n_erode.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	n_erode.frequency = 0.038
	n_erode.fractal_octaves = 2
	var raw_erode := n_erode.get_seamless_image(DET_RES, DET_RES)

	var detail_img := Image.create(DET_RES, DET_RES, false, Image.FORMAT_RGB8)
	for y in DET_RES:
		for x in DET_RES:
			var r := raw_fbm.get_pixel(x, y).r
			var g := 1.0 - raw_worley.get_pixel(x, y).r
			var b := 1.0 - raw_erode.get_pixel(x, y).r
			detail_img.set_pixel(x, y, Color(r, g, b, 1.0))

	_cloud_material = ShaderMaterial.new()
	_cloud_material.shader = preload("res://shaders/cloud.gdshader")
	_cloud_material.render_priority = -10
	cloud_coverage_texture = ImageTexture.create_from_image(_cloud_coverage_image)
	_cloud_material.set_shader_parameter("coverage_tex", cloud_coverage_texture)
	_cloud_material.set_shader_parameter("detail_tex", ImageTexture.create_from_image(detail_img))

	var box := BoxMesh.new()
	box.size = CLOUD_BOX_SIZE
	_clouds = MeshInstance3D.new()
	_clouds.name = "Clouds"
	_clouds.mesh = box
	_clouds.material_override = _cloud_material
	_clouds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_clouds.extra_cull_margin = 16000.0
	_clouds.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_clouds.position = Vector3(0.0, (CLOUD_BOTTOM + CLOUD_TOP) * 0.5, 0.0)
	add_child(_clouds)


func cloud_cover_param() -> float:
	return lerpf(0.24, 0.90, _cover)


func cloud_wind_offset() -> Vector2:
	return _cloud_wind_offset


func current_wind() -> Vector3:
	return _wind


func gust_strength() -> float:
	return _gust


func _sample_coverage_at(world_xz: Vector2) -> Vector2:
	if _cloud_coverage_image == null:
		return Vector2.ZERO
	var res := _cloud_coverage_image.get_width()
	var uv := (world_xz - _cloud_wind_offset) / CLOUD_TILE_SIZE
	var fx := fposmod(uv.x, 1.0) * res
	var fz := fposmod(uv.y, 1.0) * res
	var ix := int(fx) % res
	var iz := int(fz) % res
	var tx := fx - floorf(fx)
	var tz := fz - floorf(fz)
	var ix1 := (ix + 1) % res
	var iz1 := (iz + 1) % res
	var c00 := _cloud_coverage_image.get_pixel(ix, iz)
	var c10 := _cloud_coverage_image.get_pixel(ix1, iz)
	var c01 := _cloud_coverage_image.get_pixel(ix, iz1)
	var c11 := _cloud_coverage_image.get_pixel(ix1, iz1)
	var r := lerpf(lerpf(c00.r, c10.r, tx), lerpf(c01.r, c11.r, tx), tz)
	var g := lerpf(lerpf(c00.g, c10.g, tx), lerpf(c01.g, c11.g, tx), tz)
	return Vector2(r, g)


func update_camera_effects(camera: Camera3D, delta: float) -> void:
	if camera == null or _cloud_coverage_image == null:
		cloud_immersion = 0.0
		return
	var cam_pos := camera.global_position
	if _clouds != null:
		_clouds.global_position = Vector3(cam_pos.x, (CLOUD_BOTTOM + CLOUD_TOP) * 0.5, cam_pos.z)

	var target := 0.72 * local_weather.cloud_at(cam_pos)
	if cam_pos.y > CLOUD_BOTTOM and cam_pos.y < CLOUD_TOP:
		var h := (cam_pos.y - CLOUD_BOTTOM) / (CLOUD_TOP - CLOUD_BOTTOM)
		var cover_param := lerpf(0.24, 0.90, _cover)
		var cov := _sample_coverage_at(Vector2(cam_pos.x, cam_pos.z))
		var base_threshold := lerpf(0.64, 0.14, cover_param)
		var local_cov := smoothstep(0.0, 0.65, clampf((cov.x - base_threshold) / maxf(1.0 - base_threshold, 0.18), 0.0, 1.0))
		if local_cov > 0.01:
			var top_h := lerpf(0.55, 0.98, clampf(local_cov * 0.65 + cov.y * 0.45, 0.0, 1.0))
			var height_grad := smoothstep(0.0, 0.16, h) * (1.0 - smoothstep(top_h * 0.48, top_h, h))
			target = maxf(target, local_cov * height_grad * lerpf(0.75, 1.0, _cover))
	cloud_immersion = move_toward(cloud_immersion, target, delta * (2.6 if target > cloud_immersion else 1.9))


func draw_rain(camera: Camera3D, velocity: Vector3, wind: Vector3) -> void:
	rain_intensity = rain_at(camera.global_position)
	_rain_particles.emitting = rain_intensity > 0.01
	if not _rain_particles.emitting:
		return
	_rain_particles.global_position = camera.global_position + velocity * 0.16 + Vector3.UP * 5.0
	var fall := Vector3(wind.x, -13.0, wind.z)
	var fall_speed := fall.length()
	_rain_particles.direction = fall.normalized()
	_rain_particles.initial_velocity_min = fall_speed * 0.85
	_rain_particles.initial_velocity_max = fall_speed * 1.15
	_rain_material.set_shader_parameter("fall_speed", fall_speed)
	_rain_material.set_shader_parameter("camera_velocity", velocity)
	_rain_material.set_shader_parameter("rain_opacity", rain_intensity * lerpf(0.14, 0.30, daylight))
