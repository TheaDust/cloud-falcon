extends Node3D
## 游戏时钟驱动昼夜与随机天气。风是空气在世界坐标中的速度，单位为 m/s。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

const MINUTES_PER_DAY := 1440.0
const MINUTES_PER_SECOND := 1.0
const TIME_STEP_MINUTES := 30.0
const WEATHER_INTERVAL_MINUTES := Vector2(60.0, 120.0)
const PRESETS := [
	{"name": "晴朗", "wind": Vector3.ZERO, "gust": 0.0, "cover": 0.0, "rain": 0.0},
	{"name": "阵风", "wind": Vector3(-4.0, 0.0, 5.0), "gust": 1.3, "cover": 0.35, "rain": 0.0},
	{"name": "雨天", "wind": Vector3(3.0, 0.0, 9.0), "gust": 2.6, "cover": 1.0, "rain": 1.0},
]

var environment: Environment
var sun: DirectionalLight3D
var preset := 0
var time_minutes := 9.0 * 60.0
var runway_wetness := 0.0
var daylight := 1.0
var rain_intensity := 0.0
var cloud_immersion := 0.0

var _rng := RandomNumberGenerator.new()
var _minutes_until_weather_change := 0.0
var _time := 0.0
var _wind := Vector3.ZERO
var _gust := 0.0
var _cover := 0.0
var _rain := 0.0
var _sky: ProceduralSkyMaterial
var _clear_sky_top: Color
var _clear_horizon: Color
var _rain_particles: CPUParticles3D
var _rain_material: StandardMaterial3D
var _clouds: MultiMeshInstance3D
var _cloud_material: ShaderMaterial
var _cloud_centers := PackedVector3Array()
var _cloud_radii := PackedFloat32Array()


func _ready() -> void:
	_sky = environment.sky.sky_material as ProceduralSkyMaterial
	_clear_sky_top = _sky.sky_top_color
	_clear_horizon = _sky.sky_horizon_color

	_rain_material = StandardMaterial3D.new()
	_rain_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rain_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var drop := BoxMesh.new()
	drop.size = Vector3(0.011, 0.42, 0.011)

	_rain_particles = CPUParticles3D.new()
	_rain_particles.name = "Rain"
	_rain_particles.emitting = false
	_rain_particles.amount = 1300
	_rain_particles.lifetime = 0.55
	_rain_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_rain_particles.emission_box_extents = Vector3(19.0, 12.0, 19.0)
	_rain_particles.gravity = Vector3.ZERO
	_rain_particles.spread = 3.0
	_rain_particles.particle_flag_align_y = true
	_rain_particles.mesh = drop
	_rain_particles.material_override = _rain_material
	_rain_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain_particles.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_rain_particles)
	_build_clouds()
	_rng.randomize()
	set_preset(_rng.randi_range(0, PRESETS.size() - 1), true)


func cycle() -> void:
	set_preset((preset + 1) % PRESETS.size())


func set_preset(next_preset: int, immediate := false) -> void:
	preset = next_preset
	_minutes_until_weather_change = _rng.randf_range(WEATHER_INTERVAL_MINUTES.x, WEATHER_INTERVAL_MINUTES.y)
	if immediate:
		var target: Dictionary = PRESETS[preset]
		_wind = target.wind
		_gust = target.gust
		_cover = target.cover
		_rain = target.rain
		rain_intensity = _rain
		runway_wetness = _rain
		_update_lighting()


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
		# 随机选择当前档位以外的一档，避免到了切换时间却没有变化。
		var offset := _rng.randi_range(1, PRESETS.size() - 1)
		set_preset((preset + offset) % PRESETS.size())

	_time += delta
	var target: Dictionary = PRESETS[preset]
	_wind = _wind.move_toward(target.wind, 2.0 * delta)
	_gust = move_toward(_gust, target.gust, 0.38 * delta)
	_rain = move_toward(_rain, target.rain, 0.14 * delta)
	rain_intensity = _rain
	var wetting_rate := 0.16 if _rain > runway_wetness else 0.035
	runway_wetness = move_toward(runway_wetness, _rain, wetting_rate * delta)

	var previous_cover := _cover
	_cover = move_toward(_cover, target.cover, 0.14 * delta)
	if _cover != previous_cover or int(time_minutes) != previous_minute:
		_update_lighting()


func _update_lighting() -> void:
	# 06:00 从东侧升起，18:00 从西侧落下。
	var angle := (time_minutes / MINUTES_PER_DAY - 0.25) * TAU
	var to_sun := Vector3(cos(angle), 0.84 * sin(angle), 0.38).normalized()
	var daylight := smoothstep(-0.18, 0.22, to_sun.y)
	self.daylight = daylight
	var direct_light := smoothstep(-0.03, 0.30, to_sun.y)
	var twilight := (1.0 - smoothstep(0.03, 0.27, absf(to_sun.y))) * (1.0 - 0.72 * _cover)
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_color = Color(1.0, 0.95, 0.88).lerp(Color(1.0, 0.62, 0.37), twilight)
	sun.light_energy = direct_light * lerpf(1.15, 0.35, _cover)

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
	environment.fog_density = lerpf(0.00007, 0.0011, _cover)
	environment.fog_aerial_perspective = lerpf(1.0, 0.2, _cover)
	environment.fog_sky_affect = 0.9 * _cover
	environment.ambient_light_color = Color(0.36, 0.45, 0.61).lerp(Color(0.80, 0.82, 0.86), daylight)
	environment.ambient_light_energy = lerpf(0.26, lerpf(0.55, 0.42, _cover), daylight)
	if _cloud_material != null:
		var clear_cloud := Color(0.95, 0.97, 1.0)
		var storm_cloud := Color(0.54, 0.59, 0.65)
		var day_cloud := clear_cloud.lerp(storm_cloud, _cover * 0.85)
		var night_cloud := Color(0.16, 0.21, 0.30)
		var cloud_col := night_cloud.lerp(day_cloud, daylight)
		cloud_col = cloud_col.lerp(Color(0.98, 0.66, 0.46), twilight * 0.55)
		_cloud_material.set_shader_parameter("cloud_tint", cloud_col)
		_cloud_material.set_shader_parameter("cloud_alpha", lerpf(0.32, 0.78, _cover))


func wind_at(position: Vector3, agl: float) -> Vector3:
	var strength := lerpf(0.68, 1.0, smoothstep(0.0, 220.0, agl))
	var base := Vector3.ZERO
	if _gust == 0.0:
		base = _wind * strength
	else:
		# 不同位置的阵风有相位差，贴地时逐渐压低垂直分量。
		var phase := _time * 1.15 + position.x / 170.0 + position.z / 230.0
		var vertical := sin(phase * 1.37) * 0.55 * smoothstep(0.0, 85.0, agl)
		var gust := Vector3(sin(phase) * 0.65, vertical, sin(phase * 0.73 + 1.8))
		base = (_wind + gust * _gust) * strength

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
	var cloud_rng := RandomNumberGenerator.new()
	cloud_rng.seed = 20261210
	var clusters := 40
	var puffs_per_cluster := 7
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []

	for c in clusters:
		var cx := cloud_rng.randf_range(-13500.0, 13500.0)
		var cz := cloud_rng.randf_range(-11000.0, 11000.0)
		var cy := cloud_rng.randf_range(790.0, 1180.0)
		if _near_any_airport(Vector2(cx, cz), 1500.0):
			cy = maxf(cy, 980.0)
		for p in puffs_per_cluster:
			var offset := Vector3(
				cloud_rng.randf_range(-520.0, 520.0),
				cloud_rng.randf_range(-55.0, 75.0),
				cloud_rng.randf_range(-520.0, 520.0)
			)
			var center := Vector3(cx, cy, cz) + offset
			var radius := cloud_rng.randf_range(125.0, 255.0)
			var scale := Vector3(radius * 2.2, radius * 1.25, 1.0)
			transforms.append(Transform3D(Basis.from_scale(scale), center))
			customs.append(Color(cloud_rng.randf(), radius, 0.0, 1.0))
			_cloud_centers.append(center)
			_cloud_radii.append(radius)

	_cloud_material = ShaderMaterial.new()
	_cloud_material.shader = preload("res://shaders/cloud.gdshader")
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = _cloud_material

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_custom_data(i, customs[i])

	_clouds = MultiMeshInstance3D.new()
	_clouds.name = "Clouds"
	_clouds.multimesh = mm
	_clouds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_clouds.extra_cull_margin = 400.0
	add_child(_clouds)


static func _near_any_airport(pos: Vector2, min_dist: float) -> bool:
	for airport in TerrainData.AIRPORTS:
		if pos.distance_to(airport.center) < min_dist:
			return true
	return false


func update_camera_effects(camera: Camera3D, delta: float) -> void:
	if camera == null or _cloud_centers.is_empty():
		cloud_immersion = 0.0
		return
	var cam_pos := camera.global_position
	var max_immersion := 0.0
	if cam_pos.y > 600.0 and cam_pos.y < 1450.0:
		for i in _cloud_centers.size():
			var c := _cloud_centers[i]
			var r := _cloud_radii[i]
			var d_vec := cam_pos - c
			var horiz := sqrt(d_vec.x * d_vec.x + d_vec.z * d_vec.z)
			var vert := absf(d_vec.y)
			if horiz < r * 1.15 and vert < r * 0.72:
				var factor := (1.0 - horiz / (r * 1.15)) * (1.0 - vert / (r * 0.72))
				max_immersion = maxf(max_immersion, clampf(factor * 1.6, 0.0, 1.0))
	var cover_weight := lerpf(0.55, 1.0, _cover)
	var target := max_immersion * cover_weight
	cloud_immersion = move_toward(cloud_immersion, target, delta * (2.6 if target > cloud_immersion else 1.9))


func draw_rain(camera: Camera3D, velocity: Vector3, wind: Vector3) -> void:
	_rain_particles.emitting = _rain > 0.01
	if not _rain_particles.emitting:
		return
	_rain_particles.global_position = camera.global_position + velocity * 0.16 + Vector3.UP * 5.0
	var fall := Vector3(wind.x, -13.0, wind.z)
	_rain_particles.direction = fall.normalized()
	_rain_particles.initial_velocity_min = fall.length() * 0.85
	_rain_particles.initial_velocity_max = fall.length() * 1.15
	_rain_material.albedo_color = Color(0.75, 0.80, 0.86, 0.34 * _rain)
