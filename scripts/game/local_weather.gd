extends Node3D
## 每片天气独立漂移和消散，下一次生成时重新在整个地图内选址。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const VolumeShader := preload("res://shaders/local_weather.gdshader")
const RAIN_RADIUS := 2000.0
const STORM_RADIUS := 2450.0
const FADE_SECONDS := 25.0
const MAP_AREA_KM2 := TerrainData.SIZE * TerrainData.SIZE / 1e6
enum Layer { CLOUD, RAIN, MIST }


class Cell:
	var center: Vector2
	var velocity: Vector2
	var age: float
	var lifetime: float
	var strength := 1.0
	var cloud: MeshInstance3D
	var shaft: MeshInstance3D

	func update() -> void:
		cloud.position = Vector3(center.x, cloud.position.y, center.y)
		if shaft:
			shaft.position = Vector3(center.x, shaft.position.y, center.y)
		var fade := smoothstep(0.0, FADE_SECONDS, minf(age, lifetime - age))
		if strength != fade:
			strength = fade
			cloud.set_instance_shader_parameter("strength", fade)
			if shaft:
				shaft.set_instance_shader_parameter("strength", fade)


var _showers: Array[Cell]
var _storms: Array[Cell]
var _low_clouds: Array[Cell]
var _mist: Array[Cell]
var _cells: Array[Cell] = []
var _materials: Array[ShaderMaterial] = []
var _bolt: MeshInstance3D
var _bolt_mesh := ImmediateMesh.new()
var _rng := RandomNumberGenerator.new()
var _next_flash := 0.0
var _flash := 0.0
var _flashing_storm: Cell
var _detail_texture: Texture2D


func build(detail_texture: Texture2D) -> void:
	_detail_texture = detail_texture
	_low_clouds = _populate(roundi(MAP_AREA_KM2 / 160.0),
		_volume(620, Vector3(2380, 445, 1670), Color("#e3e9ee"), 0.0048))
	_showers = _populate(roundi(MAP_AREA_KM2 / 200.0),
		_volume(1030, Vector3(2390, 490, 2070), Color("#a7b2bf"), 0.0052),
		_volume(40, Vector3(RAIN_RADIUS, 1100, RAIN_RADIUS), Color("#8396a9"), 0.00085, Layer.RAIN))
	_storms = _populate(roundi(MAP_AREA_KM2 / 400.0),
		_volume(1630, Vector3(2850, 1160, 2500), Color("#68778d"), 0.0065),
		_volume(30, Vector3(STORM_RADIUS, 1270, STORM_RADIUS), Color("#56687b"), 0.0013, Layer.RAIN))
	_mist = _populate(roundi(MAP_AREA_KM2 / 260.0),
		_volume(32, Vector3(2560, 138, 1380), Color("#bdced6"), 0.00068, Layer.MIST))

	var bolt_material := StandardMaterial3D.new()
	bolt_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bolt_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	bolt_material.albedo_color = Color(1.9, 2.1, 2.8)
	_bolt = MeshInstance3D.new()
	_bolt.name = "Lightning"
	_bolt.mesh = _bolt_mesh
	_bolt.material_override = bolt_material
	_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bolt.hide()
	add_child(_bolt)
	randomize_layout()


func randomize_layout() -> void:
	for cell in _cells:
		_spawn(cell, true)
	_next_flash = _rng.randf_range(7.0, 22.0)


func _volume(height: float, radii: Vector3, tint: Color, density: float, layer := Layer.CLOUD) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(2, 2, 2)
	var material := ShaderMaterial.new()
	material.shader = VolumeShader
	material.render_priority = -8
	material.set_shader_parameter("detail_tex", _detail_texture)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("density", density)
	material.set_shader_parameter("layer", layer)
	_materials.append(material)
	var volume := MeshInstance3D.new()
	volume.mesh = mesh
	volume.material_override = material
	volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	volume.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	volume.visibility_range_end = 24000.0
	volume.position.y = height
	volume.scale = radii
	return volume


func _populate(count: int, cloud: MeshInstance3D, shaft: MeshInstance3D = null) -> Array[Cell]:
	var group: Array[Cell] = []
	# 外观独立于天气布局的随机序列，漂移时纹理跟着云团走。
	var shape_rng := RandomNumberGenerator.new()
	shape_rng.seed = int(cloud.position.y)
	var radii := cloud.scale
	var altitude := cloud.position.y
	for i in count:
		var cell := Cell.new()
		cell.cloud = cloud if i == 0 else cloud.duplicate()
		var offset := Vector2(shape_rng.randf(), shape_rng.randf())
		cell.cloud.set_instance_shader_parameter("noise_offset", offset)
		var variation := 0.10 if shaft else 0.28
		var size := radii
		for axis in 3:
			size[axis] *= shape_rng.randf_range(1.0 - variation, 1.0 + variation)
		if shape_rng.randf() < 0.5:
			size = Vector3(size.z, size.y, size.x)
		cell.cloud.scale = size
		if not shaft:
			cell.cloud.position.y = altitude * shape_rng.randf_range(0.76, 1.28)
		add_child(cell.cloud)
		if shaft:
			cell.shaft = shaft if i == 0 else shaft.duplicate()
			cell.shaft.set_instance_shader_parameter("noise_offset", offset)
			add_child(cell.shaft)
		group.append(cell)
	_cells.append_array(group)
	return group


func _spawn(cell: Cell, initial := false) -> void:
	var half := TerrainData.HALF
	# 仅初始布局给起飞留出空间，后续天气可以经过或生成在任意机场。
	while true:
		cell.center = Vector2(_rng.randf_range(-half, half), _rng.randf_range(-half, half))
		if not initial or not _near_airport(cell.center):
			break
	cell.lifetime = _rng.randf_range(180.0, 420.0)
	cell.age = _rng.randf_range(FADE_SECONDS, cell.lifetime - FADE_SECONDS) if initial else 0.0
	cell.velocity = Vector2.from_angle(_rng.randf_range(0.0, TAU)) * _rng.randf_range(6.0, 18.0)
	var end := cell.center + cell.velocity * (cell.lifetime - cell.age)
	if absf(end.x) > half:
		cell.velocity.x *= -1.0
	if absf(end.y) > half:
		cell.velocity.y *= -1.0
	cell.update()


func _near_airport(center: Vector2) -> bool:
	for airport in TerrainData.AIRPORTS:
		if center.distance_squared_to(airport.center) < 4500.0 * 4500.0:
			return true
	return false


func advance(delta: float) -> void:
	for cell in _cells:
		cell.age += delta
		if cell.age >= cell.lifetime:
			_spawn(cell)
		else:
			cell.center += cell.velocity * delta
			cell.update()

	_next_flash -= delta
	if _next_flash <= 0.0:
		_next_flash = _rng.randf_range(8.0, 25.0)
		_flashing_storm = _nearest_storm()
		if _flashing_storm:
			_flash = 0.20
			_draw_lightning(_flashing_storm.center)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta)
		_bolt.visible = _flash > 0.10
		_flashing_storm.cloud.set_instance_shader_parameter("flash", _flash * 5.0)
		_flashing_storm.shaft.set_instance_shader_parameter("flash", _flash * 2.6)


func _nearest_storm() -> Cell:
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return null
	var eye := Vector2(camera.global_position.x, camera.global_position.z)
	var nearest: Cell
	var best := 18000.0 * 18000.0
	for storm in _storms:
		var distance := eye.distance_squared_to(storm.center)
		if storm.strength > 0.6 and distance < best:
			nearest = storm
			best = distance
	return nearest


func update_light(daylight: float, fog_color: Color, fog_density: float, sunlight: Color, sun_dir: Vector3) -> void:
	for material in _materials:
		material.set_shader_parameter("daylight", daylight)
		material.set_shader_parameter("fog_color", fog_color)
		material.set_shader_parameter("fog_density", fog_density)
		material.set_shader_parameter("sunlight", sunlight)
		material.set_shader_parameter("sun_dir", sun_dir)
	var mist_material := _mist[0].cloud.material_override as ShaderMaterial
	mist_material.set_shader_parameter("density", 0.00068 * lerpf(1.0, 0.56, daylight))


func _draw_lightning(center: Vector2) -> void:
	var start := Vector3(center.x + _rng.randf_range(-610.0, 610.0), 1420.0, center.y + _rng.randf_range(-610.0, 610.0))
	_bolt_mesh.clear_surfaces()
	_bolt_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := start
	for i in range(1, 9):
		var b := a + Vector3(_rng.randf_range(-115.0, 115.0), -178.0, _rng.randf_range(-115.0, 115.0))
		var width := lerpf(8.0, 2.0, i / 8.0)
		for axis in [Vector3.RIGHT, Vector3.BACK]:
			var edge: Vector3 = axis * width
			for point in [a - edge, a + edge, b + edge, a - edge, b + edge, b - edge]:
				_bolt_mesh.surface_add_vertex(point)
		a = b
	_bolt_mesh.surface_end()


func _intensity(group: Array[Cell], xz: Vector2, inner: float, radius: float) -> float:
	var value := 0.0
	for cell in group:
		var d2 := xz.distance_squared_to(cell.center)
		if d2 < radius * radius:
			value = maxf(value, cell.strength * (1.0 - smoothstep(inner, radius, sqrt(d2))))
	return value


func rain_at(point: Vector3) -> float:
	var xz := Vector2(point.x, point.z)
	var shower := 0.86 * _intensity(_showers, xz, 450.0, RAIN_RADIUS)
	shower *= 1.0 - smoothstep(710.0, 1120.0, point.y)
	var downpour := 1.45 * _intensity(_storms, xz, 570.0, STORM_RADIUS)
	downpour *= 1.0 - smoothstep(850.0, 1270.0, point.y)
	return maxf(shower, downpour)


func storm_at(point: Vector3) -> float:
	var strength := _intensity(_storms, Vector2(point.x, point.z), 540.0, STORM_RADIUS)
	return strength * (1.0 - smoothstep(1800.0, 2800.0, point.y))


func _immersion(group: Array[Cell], point: Vector3) -> float:
	var value := 0.0
	for cell in group:
		var local := (point - cell.cloud.position) / cell.cloud.scale
		value = maxf(value, cell.strength * (1.0 - smoothstep(0.30, 1.0, local.length_squared())))
	return value


func cloud_at(point: Vector3) -> float:
	return _immersion(_low_clouds, point)


func label_at(point: Vector3) -> String:
	if storm_at(point) > 0.22:
		return "局部雷暴"
	if rain_at(point) > 0.16:
		return "局部阵雨"
	if cloud_at(point) > 0.18:
		return "低云"
	if _immersion(_mist, point) > 0.18:
		return "局部薄雾"
	return ""
