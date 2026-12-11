extends Node3D
## 地形节点：驱动数据生成，构建分块网格、植被、水面、跑道与机场附属物。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")

signal build_finished

## 跑道面比地形高出的厚度（避免与地形共面）
const RUNWAY_SURFACE := 0.25

var data: TerrainData
var loading := true
var load_progress := 0.0
var minimap_texture: ImageTexture
var windsock: Node3D
var water_wake_strength := 0.0
var _water_material: ShaderMaterial
var _water_flow_offset := Vector2.ZERO
var _water_swell_offset := Vector2.ZERO
var _shore_wave_phase := 0.0
var _airport_windsocks: Array[Node3D] = []
var _runway_light_mat: StandardMaterial3D
var _tower_beacon_mat: StandardMaterial3D
var _papi_units: Array[Dictionary] = []
var _lighthouse_rotor: Node3D
var _lighthouse_beam_mat: StandardMaterial3D
var _world_light_clock := 0.0

var _thread: Thread
var _chunks: Array = []
var _vegetation: Array = []
var _minimap_image: Image
var _terrain_map_image: Image
var _terrain_mat: ShaderMaterial
var _runway_mat: ShaderMaterial
var _runway_mats: Array[ShaderMaterial] = []
var _plant_meshes: Array[ArrayMesh]
var _tree_mat: ShaderMaterial
var _shrub_mat: ShaderMaterial
var _detail_noise_tex: NoiseTexture2D
var _detail_normal_tex: NoiseTexture2D
var _rock_normal_tex: NoiseTexture2D
var _airport_window_mat: StandardMaterial3D


func start_build() -> void:
	data = TerrainData.new()
	_run_build()


## 地表高度（含跑道面厚度），供飞机起落架与碰撞使用
func surface_at(x: float, z: float) -> float:
	return data.height_at(x, z) + (RUNWAY_SURFACE if data.on_runway(x, z) else 0.0)


## 沿线段采样地形，返回第一处遮挡的比例。雷达与对战弹道共用。
func clear_fraction(from: Vector3, to: Vector3) -> float:
	var steps := maxi(1, ceili(Vector2(to.x - from.x, to.z - from.z).length() / (TerrainData.CELL * 0.5)))
	for i in range(1, steps + 1):
		var t := float(i) / steps
		var p := from.lerp(to, t)
		if p.y <= maxf(surface_at(p.x, p.z), 0.0):
			return t - 0.5 / steps
	return 1.0


func _run_build() -> void:
	# 1. 高度场：主线程分片生成（噪声调用无法并行）
	data.generate_begin()
	while not data.generate_step(20):
		load_progress = data.progress * 0.55
		await get_tree().process_frame
	load_progress = 0.55

	# 2. 分块网格数组 + 植被采样 + 贴图：子线程
	_thread = Thread.new()
	_thread.start(_thread_work)
	while _thread.is_alive():
		load_progress = 0.58
		await get_tree().process_frame
	_thread.wait_to_finish()
	_thread = null
	load_progress = 0.7

	# 3. 材质与贴图
	_make_materials()
	minimap_texture = ImageTexture.create_from_image(_minimap_image)

	# 4. 分块网格
	var total := _chunks.size()
	var added := 0
	for idx in total:
		if _chunks[idx].is_empty():
			continue
		_add_chunk(idx)
		added += 1
		if added % 16 == 0:
			load_progress = 0.7 + 0.2 * float(idx + 1) / total
			await get_tree().process_frame

	# 5. 植被
	total = _vegetation.size()
	added = 0
	for idx in total:
		if _vegetation[idx] == null:
			continue
		var plants: Array[PackedFloat32Array] = _vegetation[idx]
		for kind in plants.size():
			_add_plants(idx, kind, plants[kind])
		_vegetation[idx] = []
		added += 1
		if added % 32 == 0:
			load_progress = 0.9 + 0.08 * float(idx + 1) / total
			await get_tree().process_frame

	# 6. 水面、跑道、机场
	_add_water()
	for airport in TerrainData.AIRPORTS:
		_airport_windsocks.append(_add_airport(airport))
	if not _runway_mats.is_empty():
		_runway_mat = _runway_mats[0]
	windsock = _airport_windsocks[0]
	_add_lighthouse()

	load_progress = 1.0
	loading = false
	build_finished.emit()


func _thread_work() -> void:
	data.build_forest_mask()
	_chunks = data.build_all_chunks()
	_vegetation = data.build_all_vegetation(_chunks)
	_minimap_image = data.build_minimap_image(448)
	_terrain_map_image = data.build_terrain_map_image(1024)


func _make_materials() -> void:
	var detail := FastNoiseLite.new()
	detail.seed = 5
	detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	detail.frequency = 0.012
	detail.fractal_octaves = 5
	_detail_noise_tex = NoiseTexture2D.new()
	_detail_noise_tex.width = 512
	_detail_noise_tex.height = 512
	_detail_noise_tex.seamless = true
	_detail_noise_tex.generate_mipmaps = true
	_detail_noise_tex.noise = detail

	var bump := FastNoiseLite.new()
	bump.seed = 9
	bump.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	bump.frequency = 0.02
	bump.fractal_octaves = 4
	_detail_normal_tex = NoiseTexture2D.new()
	_detail_normal_tex.width = 512
	_detail_normal_tex.height = 512
	_detail_normal_tex.seamless = true
	_detail_normal_tex.generate_mipmaps = true
	_detail_normal_tex.as_normal_map = true
	_detail_normal_tex.bump_strength = 6.0
	_detail_normal_tex.noise = bump

	var rock_bump := FastNoiseLite.new()
	rock_bump.seed = 31
	rock_bump.noise_type = FastNoiseLite.TYPE_CELLULAR
	rock_bump.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	rock_bump.frequency = 0.026
	rock_bump.fractal_octaves = 3
	_rock_normal_tex = NoiseTexture2D.new()
	_rock_normal_tex.width = 512
	_rock_normal_tex.height = 512
	_rock_normal_tex.seamless = true
	_rock_normal_tex.generate_mipmaps = true
	_rock_normal_tex.as_normal_map = true
	_rock_normal_tex.bump_strength = 8.5
	_rock_normal_tex.noise = rock_bump

	_terrain_mat = ShaderMaterial.new()
	_terrain_mat.shader = preload("res://shaders/terrain.gdshader")
	_terrain_mat.set_shader_parameter("detail_noise", _detail_noise_tex)
	_terrain_mat.set_shader_parameter("detail_normal", _detail_normal_tex)
	_terrain_mat.set_shader_parameter("rock_normal", _rock_normal_tex)
	_terrain_mat.set_shader_parameter("terrain_map", ImageTexture.create_from_image(_terrain_map_image))
	_terrain_mat.set_shader_parameter("world_size", TerrainData.SIZE)

	_plant_meshes = [_build_tree_mesh(), _build_broadleaf_mesh(), _build_shrub_mesh()]
	var foliage_shader := preload("res://shaders/foliage.gdshader")
	_tree_mat = ShaderMaterial.new()
	_tree_mat.shader = foliage_shader
	_tree_mat.set_shader_parameter("detail_noise", _detail_noise_tex)
	_tree_mat.set_shader_parameter("fade_start", 3500.0)
	_tree_mat.set_shader_parameter("fade_end", 4200.0)

	_shrub_mat = ShaderMaterial.new()
	_shrub_mat.shader = foliage_shader
	_shrub_mat.set_shader_parameter("detail_noise", _detail_noise_tex)
	_shrub_mat.set_shader_parameter("fade_start", 1350.0)
	_shrub_mat.set_shader_parameter("fade_end", 1800.0)

	_airport_window_mat = StandardMaterial3D.new()
	_airport_window_mat.albedo_color = Color(0.24, 0.34, 0.44)
	_airport_window_mat.roughness = 0.15
	_airport_window_mat.metallic = 0.3
	_airport_window_mat.emission_enabled = true
	_airport_window_mat.emission = Color(1.0, 0.78, 0.42)
	_airport_window_mat.emission_energy_multiplier = 0.08


func _add_chunk(idx: int) -> void:
	var arr: Array = _chunks[idx]
	var indices: PackedInt32Array = arr[2]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = arr[0]
	arrays[Mesh.ARRAY_NORMAL] = arr[1]
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = "Chunk_%d_%d" % [idx % TerrainData.CHUNK_COUNT, idx / TerrainData.CHUNK_COUNT]
	mi.mesh = mesh
	mi.material_override = _terrain_mat
	add_child(mi)
	_chunks[idx] = []


func _add_plants(idx: int, kind: int, pts: PackedFloat32Array) -> void:
	var count := pts.size() / 5
	if count == 0:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _plant_meshes[kind]
	mm.instance_count = count
	for i in count:
		var o := i * 5
		var s := pts[o + 3]
		var turn := pts[o + 4]
		var basis := Basis(Vector3.UP, turn).scaled(Vector3(s, s * 1.1, s))
		mm.set_instance_transform(i, Transform3D(basis, Vector3(pts[o], pts[o + 1] - 0.3, pts[o + 2])))
		var tint := 0.5 + 0.5 * sin(turn * 4.0)
		mm.set_instance_color(i, Color(0.76, 0.87, 0.96).lerp(Color(1.0, 0.98, 0.78), tint))
	var mmi := MultiMeshInstance3D.new()
	var plant_name: String = ["Conifers", "Broadleaves", "Shrubs"][kind]
	mmi.name = "%s_%d_%d" % [plant_name, idx % TerrainData.CHUNK_COUNT, idx / TerrainData.CHUNK_COUNT]
	mmi.multimesh = mm
	mmi.material_override = _shrub_mat if kind == TerrainData.Plant.SHRUB else _tree_mat
	mmi.visibility_range_end = 1850.0 if kind == TerrainData.Plant.SHRUB else 4250.0
	mmi.visibility_range_end_margin = 0.0
	if kind == TerrainData.Plant.SHRUB:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _build_broadleaf_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(st, 0.0, 5.9, 0.48, 0.20, 6, Color("#64513b"))
	_add_leaf_cluster(st, Vector3(-2.35, 4.9, -0.7), Vector3(3.05, 2.65, 2.65), 0.14, Color("#46673a"))
	_add_leaf_cluster(st, Vector3(2.60, 5.9, 0.5), Vector3(3.40, 2.50, 2.85), 0.53, Color("#557a3b"))
	_add_leaf_cluster(st, Vector3(-0.15, 5.4, 2.0), Vector3(3.25, 2.35, 2.60), 0.32, Color("#5a783c"))
	_add_leaf_cluster(st, Vector3(0.80, 6.6, -1.95), Vector3(3.05, 2.75, 2.7), 0.76, Color("#526e39"))
	_add_leaf_cluster(st, Vector3(-0.75, 7.2, 0.3), Vector3(3.25, 2.80, 2.95), 0.43, Color("#648642"))
	return st.commit()


func _build_shrub_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_leaf_cluster(st, Vector3(-1.22, 0.72, -0.42), Vector3(1.9, 1.07, 1.5), 0.12, Color("#506839"))
	_add_leaf_cluster(st, Vector3(1.20, 0.79, -0.1), Vector3(2.2, 1.13, 1.8), 0.41, Color("#658144"))
	_add_leaf_cluster(st, Vector3(-0.4, 1.06, 0.98), Vector3(1.65, 1.38, 1.7), 0.69, Color("#708749"))
	return st.commit()


func _add_leaf_cluster(st: SurfaceTool, center: Vector3, size: Vector3, twist: float, color: Color) -> void:
	const SIDES := 6
	var lower := PackedVector3Array()
	var upper := PackedVector3Array()
	for i in SIDES:
		var angle := TAU * i / SIDES + twist
		var spread := 0.87 + 0.17 * sin(i * 2.3 + twist * 7.0)
		var lift := 0.16 * sin(i * 3.1 + twist * 9.0)
		lower.append(center + size * Vector3(cos(angle) * spread, -0.28 + lift, sin(angle) * spread))
		angle += PI / SIDES
		upper.append(center + size * Vector3(cos(angle) * 0.76, 0.46 - lift, sin(angle) * 0.76))
	var top := center + size * Vector3(0.13, 1.0, -0.14)
	var bottom := center - Vector3.UP * size.y
	for i in SIDES:
		var next := (i + 1) % SIDES
		var tint := color.lightened(0.055 * sin(i * 1.9 + twist * 8.0))
		_tri(st, upper[i], top, upper[next], tint.lightened(0.04))
		_tri(st, lower[i], upper[i], lower[next], tint)
		_tri(st, lower[next], upper[i], upper[next], tint)
		_tri(st, bottom, lower[i], lower[next], tint.darkened(0.30))


## 针叶树使用错开的枝梢轮廓和不同深浅的树冠层。
func _build_tree_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(st, 0.0, 2.4, 0.26, 0.16, 5, Color(0.30, 0.22, 0.15))
	_add_crown(st, 2.15, 5.1, 2.12, 0.0, Color("#304c32"))
	_add_crown(st, 3.55, 6.5, 1.80, 0.39, Color("#38583a"))
	_add_crown(st, 4.8, 7.9, 1.45, 0.14, Color("#415f3a"))
	_add_crown(st, 6.05, 9.4, 1.02, 0.48, Color("#506e42"))
	return st.commit()


func _add_crown(st: SurfaceTool, base: float, top: float, radius: float, twist: float, color: Color) -> void:
	var edge := PackedVector3Array()
	for i in 12:
		var angle := TAU * i / 12.0 + twist
		var reach := radius * (0.92 + 0.12 * sin(i * 2.6 + base)) if i % 2 == 0 else radius * 0.55
		var height := base + 0.21 * sin(i * 1.7 + top) + (0.30 if i % 2 == 1 else 0.0)
		edge.append(Vector3(cos(angle) * reach, height, sin(angle) * reach))
	for i in edge.size():
		var next := edge[(i + 1) % edge.size()]
		var tint := color.lightened(0.028 * sin(i * 1.73 + top))
		_tri(st, edge[i], Vector3(0.05, top, -0.06), next, tint)
		_tri(st, Vector3(0, base + 0.28, 0), edge[i], next, color.darkened(0.24))


func _add_cone(st: SurfaceTool, y0: float, y1: float, r0: float, r1: float, sides: int, col: Color) -> void:
	for i in sides:
		var a0 := TAU * float(i) / sides
		var a1 := TAU * float(i + 1) / sides
		var p0 := Vector3(cos(a0) * r0, y0, sin(a0) * r0)
		var p1 := Vector3(cos(a1) * r0, y0, sin(a1) * r0)
		var q0 := Vector3(cos(a0) * r1, y1, sin(a0) * r1)
		var q1 := Vector3(cos(a1) * r1, y1, sin(a1) * r1)
		# 侧面（从外侧看顺时针）
		_tri(st, p0, q0, p1, col)
		if r1 > 0.001:
			_tri(st, p1, q0, q1, col)
		else:
			_tri(st, p1, q0, q1, col)
		# 底面
		_tri(st, Vector3(0, y0, 0), p0, p1, col.darkened(0.3))


func _tri(st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, col: Color) -> void:
	var n := (v2 - v0).cross(v1 - v0).normalized()
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v0)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v1)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v2)


func _add_water() -> void:
	var ripple := FastNoiseLite.new()
	ripple.seed = 77
	ripple.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	ripple.frequency = 0.02
	ripple.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 5.0
	tex.noise = ripple
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/water.gdshader")
	_water_material = mat
	mat.set_shader_parameter("ripple", tex)
	var height_image := Image.create_from_data(TerrainData.N, TerrainData.N, false, Image.FORMAT_RF, data.heights.to_byte_array())
	mat.set_shader_parameter("terrain_height", ImageTexture.create_from_image(height_image))
	mat.set_shader_parameter("world_size", TerrainData.SIZE)
	var plane := PlaneMesh.new()
	plane.size = Vector2(600000.0, 600000.0)
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	mi.mesh = plane
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func update_water_wake(position: Vector3, velocity: Vector3, delta: float, flying: bool) -> void:
	var target := 0.0
	if flying and position.y > 0.0 and position.y < 32.0:
		var motion := Vector2(velocity.x, velocity.z)
		var speed := motion.length()
		var depth := -surface_at(position.x, position.z)
		var proximity := 1.0 - smoothstep(2.5, 32.0, position.y)
		target = proximity * smoothstep(10.0, 50.0, speed) * smoothstep(0.0, 1.6, depth)
		if target > 0.0:
			var direction := motion / speed
			_water_material.set_shader_parameter("wake_path", Vector4(position.x, position.z, direction.x, direction.y))
			_water_material.set_shader_parameter("wake_length", clampf(speed * 2.25, 38.0, 180.0))
	if target > 0.0 or water_wake_strength > 0.0:
		var response := 6.0 if target > water_wake_strength else 4.0
		water_wake_strength = lerpf(water_wake_strength, target, 1.0 - exp(-delta * response))
		if target == 0.0 and water_wake_strength < 0.001:
			water_wake_strength = 0.0
		_water_material.set_shader_parameter("wake_strength", water_wake_strength)


func clear_water_wake() -> void:
	water_wake_strength = 0.0
	_water_material.set_shader_parameter("wake_strength", 0.0)


func _add_airport(airport: Dictionary) -> Node3D:
	var site := Node3D.new()
	site.name = airport.label + "机场"
	site.position = Vector3(airport.center.x, airport.elevation, airport.center.y)
	site.rotation.y = -airport.angle
	add_child(site)
	var y := RUNWAY_SURFACE

	# 跑道专用材质（支持按跑道朝向绘制 09/27 或 18/36 番号）
	var rw_mat := ShaderMaterial.new()
	rw_mat.shader = preload("res://shaders/runway.gdshader")
	rw_mat.set_shader_parameter("length_m", TerrainData.RUNWAY_LENGTH)
	rw_mat.set_shader_parameter("width_m", TerrainData.RUNWAY_WIDTH)
	rw_mat.set_shader_parameter("detail_noise", _detail_noise_tex)
	rw_mat.set_shader_parameter("detail_normal", _detail_normal_tex)
	var is_ns: bool = absf(float(airport.angle)) > 0.4
	rw_mat.set_shader_parameter("heading_a", 18 if is_ns else 9)
	rw_mat.set_shader_parameter("heading_b", 36 if is_ns else 27)
	_runway_mats.append(rw_mat)

	# 碎石路肩（高密度细砾石质感，柔化跑道边缘）
	var shoulder_mat := StandardMaterial3D.new()
	shoulder_mat.albedo_color = Color(0.32, 0.31, 0.28)
	shoulder_mat.albedo_texture = _detail_noise_tex
	shoulder_mat.uv1_scale = Vector3(26.0, 260.0, 1.0)
	shoulder_mat.normal_enabled = true
	shoulder_mat.normal_texture = _detail_normal_tex
	shoulder_mat.normal_scale = 0.45
	shoulder_mat.roughness = 0.98
	var shoulder_plane := PlaneMesh.new()
	shoulder_plane.size = Vector2(TerrainData.RUNWAY_WIDTH + 18.0, TerrainData.RUNWAY_LENGTH + 44.0)
	var shoulder := MeshInstance3D.new()
	shoulder.name = "RunwayShoulder"
	shoulder.mesh = shoulder_plane
	shoulder.material_override = shoulder_mat
	shoulder.position.y = y - 0.04
	shoulder.rotation.y = PI * 0.5
	shoulder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(shoulder)

	# 跑道面
	var plane := PlaneMesh.new()
	plane.size = Vector2(TerrainData.RUNWAY_WIDTH, TerrainData.RUNWAY_LENGTH)
	var rw := MeshInstance3D.new()
	rw.name = "Runway"
	rw.mesh = plane
	rw.material_override = rw_mat
	rw.position.y = y
	rw.rotation.y = PI * 0.5  # PlaneMesh 的 Y 轴（UV.y）转到世界 X 方向
	rw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(rw)
	_add_runway_lights(site, y)

	# 停机坪与两条联络滑行道（避开西端 PAPI，保持跑道表面无遮挡）
	var apron_mat := StandardMaterial3D.new()
	apron_mat.albedo_color = Color(0.24, 0.25, 0.26)
	apron_mat.albedo_texture = _detail_noise_tex
	apron_mat.uv1_scale = Vector3(18.0, 6.0, 1.0)
	apron_mat.roughness = 0.90
	var apron_plane := PlaneMesh.new()
	apron_plane.size = Vector2(140.0, 32.0)
	var apron := MeshInstance3D.new()
	apron.name = "Apron"
	apron.mesh = apron_plane
	apron.material_override = apron_mat
	apron.position = Vector3(-385.0, y - 0.02, -52.0)
	apron.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(apron)

	var taxi_line_mat := StandardMaterial3D.new()
	taxi_line_mat.albedo_color = Color(0.84, 0.66, 0.22)
	taxi_line_mat.roughness = 0.72
	var apron_line := _box(site, Vector3(126.0, 0.015, 0.45), taxi_line_mat)
	apron_line.position = Vector3(-385.0, y - 0.012, -48.0)
	apron_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	for tx: float in [-430.0, -330.0]:
		var tw_mesh := PlaneMesh.new()
		tw_mesh.size = Vector2(16.0, 16.0)
		var tw := MeshInstance3D.new()
		tw.mesh = tw_mesh
		tw.material_override = apron_mat
		tw.position = Vector3(tx, y - 0.02, -30.0)
		tw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		site.add_child(tw)
		var tw_line := _box(site, Vector3(0.45, 0.015, 25.0), taxi_line_mat)
		tw_line.position = Vector3(tx, y - 0.012, -35.5)
		tw_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 机库、塔台与油罐/雷达设施（装饰）
	var wall := StandardMaterial3D.new()
	wall.albedo_color = Color(0.73, 0.75, 0.77)
	wall.roughness = 0.85
	var trim := StandardMaterial3D.new()
	trim.albedo_color = Color(0.24, 0.27, 0.30)
	trim.roughness = 0.68
	var roof := StandardMaterial3D.new()
	roof.albedo_color = Color(0.28, 0.34, 0.41) if airport.supply else (airport.color as Color).darkened(0.46)
	roof.roughness = 0.68

	for i in 3:
		var hx := -430.0 + i * 44.0
		var hz := -78.0
		var plinth := _box(site, Vector3(35.2, 0.7, 27.2), trim)
		plinth.position = Vector3(hx, 0.35, hz)
		var hangar := _box(site, Vector3(34.0, 10.6, 26.0), wall)
		hangar.position = Vector3(hx, 5.6, hz)
		var eave := _box(site, Vector3(36.2, 1.0, 28.0), roof)
		eave.position = Vector3(hx, 11.4, hz)
		var roof_mid := _box(site, Vector3(35.0, 0.9, 21.0), roof)
		roof_mid.position = Vector3(hx, 12.2, hz)
		var roof_ridge := _box(site, Vector3(33.8, 0.9, 11.0), trim)
		roof_ridge.position = Vector3(hx, 12.9, hz)
		# 面向机坪的机库大门与夜间门口灯带
		var door_frame := _box(site, Vector3(22.0, 8.2, 0.45), trim)
		door_frame.position = Vector3(hx, 4.4, hz + 13.0)
		for leaf: float in [-5.3, 5.3]:
			var door := _box(site, Vector3(10.0, 7.6, 0.55), wall)
			door.position = Vector3(hx + leaf, 4.2, hz + 13.05)
		var door_light := _box(site, Vector3(18.0, 0.42, 0.28), _airport_window_mat)
		door_light.position = Vector3(hx, 8.85, hz + 13.15)
		door_light.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 控制塔台：底座 + 塔柱 + 挑台 + 透光观测窗与四角框架 + 屋顶雷达天线
	var tower_base := _box(site, Vector3(9.4, 2.4, 9.4), trim)
	tower_base.position = Vector3(-470.0, 1.2, -70.0)
	var tower := _box(site, Vector3(6.8, 16.0, 6.8), wall)
	tower.position = Vector3(-470.0, 10.0, -70.0)
	var collar := _box(site, Vector3(10.8, 1.0, 10.8), trim)
	collar.position = Vector3(-470.0, 18.2, -70.0)
	var cab_glow := _box(site, Vector3(9.3, 2.3, 9.3), _airport_window_mat)
	cab_glow.position = Vector3(-470.0, 19.85, -70.0)
	cab_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cab_sill := _box(site, Vector3(9.8, 0.45, 9.8), trim)
	cab_sill.position = Vector3(-470.0, 18.9, -70.0)
	for sx: float in [-4.65, 4.65]:
		for sz: float in [-4.65, 4.65]:
			var mullion := _box(site, Vector3(0.48, 2.6, 0.48), trim)
			mullion.position = Vector3(-470.0 + sx, 19.9, -70.0 + sz)
	var cab_roof := _box(site, Vector3(11.0, 1.3, 11.0), roof)
	cab_roof.position = Vector3(-470.0, 21.8, -70.0)
	var radar_mast := _box(site, Vector3(0.4, 1.8, 0.4), trim)
	radar_mast.position = Vector3(-472.5, 23.2, -72.0)
	var radar_bar := _box(site, Vector3(2.8, 0.45, 0.4), wall)
	radar_bar.position = Vector3(-472.5, 24.1, -72.0)
	_add_tower_beacon(site, Vector3(-470.0, 22.8, -70.0))

	# 储油罐（双卧式白罐）
	var tank_mesh := CylinderMesh.new()
	tank_mesh.top_radius = 2.4
	tank_mesh.bottom_radius = 2.4
	tank_mesh.height = 10.0
	tank_mesh.radial_segments = 14
	for tz: float in [-74.5, -81.5]:
		var cradle := _box(site, Vector3(7.6, 1.4, 2.6), trim)
		cradle.position = Vector3(-302.0, 0.7, tz)
		var tank := MeshInstance3D.new()
		tank.mesh = tank_mesh
		tank.material_override = wall
		tank.position = Vector3(-302.0, 3.2, tz)
		tank.rotation.z = PI * 0.5
		site.add_child(tank)

	# 气象雷达罩与机坪高杆照明灯
	var radome_base := _box(site, Vector3(5.2, 3.6, 5.2), trim)
	radome_base.position = Vector3(-485.0, 1.8, -74.0)
	var radome := MeshInstance3D.new()
	var dome_mesh := SphereMesh.new()
	dome_mesh.radius = 2.9
	dome_mesh.height = 5.4
	radome.mesh = dome_mesh
	radome.material_override = wall
	radome.position = Vector3(-485.0, 5.2, -74.0)
	site.add_child(radome)

	for lx: float in [-442.0, -386.0, -330.0]:
		var light_pole := _box(site, Vector3(0.32, 11.5, 0.32), trim)
		light_pole.position = Vector3(lx, 5.75, -63.5)
		var lamp_head := _box(site, Vector3(1.8, 0.45, 0.9), _airport_window_mat)
		lamp_head.position = Vector3(lx, 11.6, -63.0)
		lamp_head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 风向袋
	var pole := _box(site, Vector3(0.3, 9.0, 0.3), wall)
	pole.position = Vector3(-300.0, 4.5, 45.0)
	var bag := Node3D.new()
	bag.name = "Windsock"
	bag.position = pole.position + Vector3.UP * 4.5
	site.add_child(bag)
	var sock_mat := StandardMaterial3D.new()
	sock_mat.albedo_color = Color(0.90, 0.38, 0.20)
	sock_mat.roughness = 0.8
	var sock := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.25
	cm.bottom_radius = 0.6
	cm.height = 3.2
	sock.mesh = cm
	sock.material_override = sock_mat
	sock.position.z = -cm.height * 0.5
	sock.rotation.x = -PI * 0.5
	bag.add_child(sock)

	if not airport.supply:
		return bag
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.albedo_color = airport.color
	var half_length := TerrainData.SUPPLY_HALF_LENGTH
	var half_width := TerrainData.RUNWAY_WIDTH * 0.5 - 4.0
	for side in [-1.0, 1.0]:
		var stripe := _box(site, Vector3(2.0 * half_length, 0.02, 1.2), paint)
		stripe.position = Vector3(TerrainData.SUPPLY_OFFSET, y + 0.02, half_width * side)
		var threshold := _box(site, Vector3(2.0, 0.02, half_width * 2.0), paint)
		threshold.position = Vector3(TerrainData.SUPPLY_OFFSET + half_length * side, y + 0.02, 0.0)
	return bag


func _add_runway_lights(site: Node3D, elevation: float) -> void:
	var lamp := SphereMesh.new()
	lamp.radius = 0.21
	lamp.height = 0.42
	lamp.radial_segments = 8
	lamp.rings = 4
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.93, 0.96, 1.0)
	material.emission_enabled = true
	material.emission = Color(0.78, 0.87, 1.0)
	material.emission_energy_multiplier = 1.4
	lamp.material = material

	const PAIR_COUNT := 24
	var lamps := MultiMesh.new()
	lamps.transform_format = MultiMesh.TRANSFORM_3D
	lamps.mesh = lamp
	lamps.instance_count = PAIR_COUNT * 2
	var half_length := TerrainData.RUNWAY_LENGTH * 0.5 - 8.0
	var edge := TerrainData.RUNWAY_WIDTH * 0.5 + 0.8
	for i in PAIR_COUNT:
		var x := lerpf(-half_length, half_length, float(i) / (PAIR_COUNT - 1))
		var left := Vector3(x, elevation + 0.22, -edge)
		var right := Vector3(x, elevation + 0.22, edge)
		lamps.set_instance_transform(i * 2, Transform3D(Basis.IDENTITY, left))
		lamps.set_instance_transform(i * 2 + 1, Transform3D(Basis.IDENTITY, right))
	var lights := MultiMeshInstance3D.new()
	lights.name = "RunwayEdgeLights"
	lights.multimesh = lamps
	lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(lights)
	_runway_light_mat = material
	_add_papi_units(site, elevation)


func _add_papi_units(site: Node3D, elevation: float) -> void:
	# 跑道两端进近左侧各安装一组四灯 PAPI（标准 3° 下滑道对应两白两红）。
	var housing_mat := StandardMaterial3D.new()
	housing_mat.albedo_color = Color("#1d2327")
	housing_mat.roughness = 0.85
	var lamp_mesh := SphereMesh.new()
	lamp_mesh.radius = 0.72
	lamp_mesh.height = 0.95
	lamp_mesh.radial_segments = 10
	lamp_mesh.rings = 5
	var end_x := TerrainData.RUNWAY_LENGTH * 0.5 - 180.0
	var side_z := TerrainData.RUNWAY_WIDTH * 0.5 + 12.0
	for dir_sign: float in [-1.0, 1.0]:
		var group_pos := Vector3(dir_sign * end_x, elevation + 0.62, dir_sign * side_z)
		var group := Node3D.new()
		group.name = "PAPI_%s" % ("West" if dir_sign < 0.0 else "East")
		group.position = group_pos
		site.add_child(group)
		var mats: Array[StandardMaterial3D] = []
		for i in 4:
			var lateral := (i - 1.5) * 3.0 * dir_sign
			var box := _box(group, Vector3(1.5, 0.95, 1.7), housing_mat)
			box.position = Vector3(0.0, 0.0, lateral)
			box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var lamp := MeshInstance3D.new()
			lamp.mesh = lamp_mesh
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_color = Color(0.25, 0.25, 0.25)
			m.emission_enabled = true
			m.emission = Color(0.25, 0.25, 0.25)
			m.emission_energy_multiplier = 0.0
			lamp.material_override = m
			lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			lamp.position = Vector3(dir_sign * 0.45, 0.08, lateral)
			group.add_child(lamp)
			mats.append(m)
		# approach_from 指向跑道外侧（进近来向）
		var approach_from := Vector3(dir_sign, 0.0, 0.0)
		_papi_units.append({
			"node": group,
			"approach_from": approach_from,
			"mats": mats,
		})


func _add_tower_beacon(site: Node3D, pos: Vector3) -> void:
	if _tower_beacon_mat == null:
		_tower_beacon_mat = StandardMaterial3D.new()
		_tower_beacon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_tower_beacon_mat.albedo_color = Color(1.0, 0.22, 0.14)
		_tower_beacon_mat.emission_enabled = true
		_tower_beacon_mat.emission = Color(1.0, 0.18, 0.12)
		_tower_beacon_mat.emission_energy_multiplier = 2.6
	var sm := SphereMesh.new()
	sm.radius = 0.42
	sm.height = 0.84
	sm.radial_segments = 8
	sm.rings = 4
	var beacon := MeshInstance3D.new()
	beacon.name = "TowerBeacon"
	beacon.mesh = sm
	beacon.material_override = _tower_beacon_mat
	beacon.position = pos
	beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	site.add_child(beacon)


func update_world_lighting(camera_pos: Vector3, daylight: float, delta: float) -> void:
	_world_light_clock += delta
	var night := clampf(1.0 - daylight, 0.0, 1.0)
	if _runway_light_mat != null:
		_runway_light_mat.emission_energy_multiplier = lerpf(1.1, 3.0, night)
	if _tower_beacon_mat != null:
		var pulse := 0.5 + 0.5 * sin(_world_light_clock * TAU / 1.2)
		var energy := lerpf(0.6, 3.2, night) * smoothstep(0.35, 0.85, pulse)
		_tower_beacon_mat.emission_energy_multiplier = energy
	if _airport_window_mat != null:
		_airport_window_mat.emission_energy_multiplier = lerpf(0.08, 2.2, night)
	if _lighthouse_rotor != null:
		_lighthouse_rotor.rotation.y = fmod(_lighthouse_rotor.rotation.y + 0.45 * delta, TAU)
		var beam_vis := smoothstep(0.12, 0.65, night)
		_lighthouse_rotor.visible = beam_vis > 0.01
		if _lighthouse_beam_mat != null and _lighthouse_rotor.visible:
			_lighthouse_beam_mat.albedo_color = Color(1.0, 0.88, 0.62, 0.24 * beam_vis)
	_update_papi_lights(camera_pos, night)


func _update_papi_lights(camera_pos: Vector3, night: float) -> void:
	const THRESHOLDS := [2.50, 2.83, 3.17, 3.50]
	const WHITE_COL := Color(0.98, 0.99, 1.0)
	const RED_COL := Color(1.0, 0.22, 0.16)
	var active_energy := lerpf(3.0, 4.6, night)
	for unit: Dictionary in _papi_units:
		var node: Node3D = unit.node
		var mats: Array[StandardMaterial3D] = unit.mats
		var origin := node.global_position
		var offset := camera_pos - origin
		var approach_dir := (node.global_basis * (unit.approach_from as Vector3)).normalized()
		var horiz_vec := Vector3(offset.x, 0.0, offset.z)
		var forward_dist := horiz_vec.dot(approach_dir)
		var horiz_dist := horiz_vec.length()
		if forward_dist <= 30.0 or horiz_dist > 5500.0 or offset.y < -5.0:
			for m in mats:
				m.emission_energy_multiplier = 0.15
				m.albedo_color = Color(0.20, 0.20, 0.22)
			continue
		var angle_deg := rad_to_deg(atan2(offset.y, maxf(forward_dist, 1.0)))
		for i in 4:
			var is_white: bool = angle_deg >= float(THRESHOLDS[i])
			var col := WHITE_COL if is_white else RED_COL
			mats[i].albedo_color = col
			mats[i].emission = col
			mats[i].emission_energy_multiplier = active_energy


func update_airport_weather(wind_at: Callable, wetness: float) -> void:
	for sock in _airport_windsocks:
		sock.global_basis = _windsock_basis(wind_at.call(sock.global_position, 9.0))
	for rw_mat in _runway_mats:
		rw_mat.set_shader_parameter("wetness", wetness)


func bind_weather(weather: Node) -> void:
	if weather == null:
		return
	var cloud_tex: Texture2D = weather.get("cloud_coverage_texture")
	if cloud_tex == null:
		return
	if _terrain_mat != null:
		_terrain_mat.set_shader_parameter("cloud_coverage_tex", cloud_tex)
	if _water_material != null:
		_water_material.set_shader_parameter("cloud_coverage_tex", cloud_tex)
	if _tree_mat != null:
		_tree_mat.set_shader_parameter("cloud_coverage_tex", cloud_tex)
	if _shrub_mat != null:
		_shrub_mat.set_shader_parameter("cloud_coverage_tex", cloud_tex)
	for rw_mat in _runway_mats:
		rw_mat.set_shader_parameter("cloud_coverage_tex", cloud_tex)


func update_weather_visuals(weather: Node, delta := 0.0) -> void:
	if weather == null:
		return
	var cloud_offset: Vector2 = weather.cloud_wind_offset()
	var cloud_cov: float = weather.cloud_cover_param()
	var sun_d: Vector3 = weather.get("sun_direction")
	var sun_c: Color = weather.get("sun_color")
	var day: float = weather.get("daylight")
	var wet: float = weather.get("runway_wetness")
	var rain: float = weather.get("rain_intensity")
	var wind3: Vector3 = weather.current_wind()
	var wind2 := Vector2(wind3.x, wind3.z)
	var wind_spd := wind2.length()
	var gust: float = weather.gust_strength()

	if _terrain_mat != null:
		_terrain_mat.set_shader_parameter("cloud_wind_offset", cloud_offset)
		_terrain_mat.set_shader_parameter("cloud_cover", cloud_cov)
		_terrain_mat.set_shader_parameter("sun_dir", sun_d)
		_terrain_mat.set_shader_parameter("wetness", wet)
		_terrain_mat.set_shader_parameter("daylight", day)

	if _water_material != null:
		# 只推进当前帧的位移，换风时保留已走过的波纹相位。
		var chop := clampf(wind_spd / 10.0, 0.0, 1.0)
		var wind_dir := wind2.normalized() if wind_spd > 0.1 else Vector2(0.707, 0.707)
		_water_flow_offset = (_water_flow_offset + (Vector2(0.010, 0.006) + wind_dir * (0.012 * chop)) * delta).posmod(1.0)
		_water_swell_offset = (_water_swell_offset - wind_dir * (0.014 + 0.028 * chop) * delta).posmod(1.0)
		_shore_wave_phase = fposmod(_shore_wave_phase + (1.55 + 0.7 * chop) * delta, TAU)
		_water_material.set_shader_parameter("flow_offset", _water_flow_offset)
		_water_material.set_shader_parameter("swell_offset", _water_swell_offset)
		_water_material.set_shader_parameter("shore_wave_phase", _shore_wave_phase)
		_water_material.set_shader_parameter("wind_speed", wind_spd)
		_water_material.set_shader_parameter("rain_intensity", rain)
		_water_material.set_shader_parameter("sun_dir", sun_d)
		_water_material.set_shader_parameter("sun_color", sun_c)
		_water_material.set_shader_parameter("daylight", day)
		_water_material.set_shader_parameter("cloud_wind_offset", cloud_offset)
		_water_material.set_shader_parameter("cloud_cover", cloud_cov)

	for fm: ShaderMaterial in [_tree_mat, _shrub_mat]:
		if fm == null:
			continue
		fm.set_shader_parameter("cloud_wind_offset", cloud_offset)
		fm.set_shader_parameter("cloud_cover", cloud_cov)
		fm.set_shader_parameter("sun_dir", sun_d)
		fm.set_shader_parameter("wind_vec", wind2)
		fm.set_shader_parameter("gust_strength", gust)
		fm.set_shader_parameter("wetness", wet)
		fm.set_shader_parameter("daylight", day)

	for rw_mat in _runway_mats:
		rw_mat.set_shader_parameter("cloud_wind_offset", cloud_offset)
		rw_mat.set_shader_parameter("cloud_cover", cloud_cov)
		rw_mat.set_shader_parameter("sun_dir", sun_d)


func _windsock_basis(wind: Vector3) -> Basis:
	var horizontal := Vector3(wind.x, 0.0, wind.z)
	var speed := horizontal.length()
	var direction := horizontal.normalized() if speed > 0.05 else Vector3.RIGHT
	direction.y = -lerpf(3.0, 0.08, smoothstep(0.0, 8.0, speed))
	return Basis.looking_at(direction)


func _box(parent: Node3D, size: Vector3, mat: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_lighthouse() -> void:
	var p := TerrainData.LIGHTHOUSE
	var tower := Node3D.new()
	tower.name = "云崖灯塔"
	tower.position = Vector3(p.x, data.height_at(p.x, p.y) - 1.0, p.y)
	add_child(tower)
	var cream := StandardMaterial3D.new()
	cream.albedo_color = Color("#e9e5d2")
	var brick := StandardMaterial3D.new()
	brick.albedo_color = Color("#a43d30")
	var iron := StandardMaterial3D.new()
	iron.albedo_color = Color("#233940")
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color("#ffce86")
	lamp.emission_enabled = true
	lamp.emission = Color("#ffad51")
	lamp.emission_energy_multiplier = 2.1
	_add_lighthouse_section(tower, 5.4, 4.4, 4.0, 1.0, iron)
	for i in 4:
		_add_lighthouse_section(tower, 4.2 - 0.32 * i, 3.88 - 0.32 * i, 5.0, 5.5 + 5.0 * i, cream if i % 2 == 0 else brick)
	_add_lighthouse_section(tower, 3.9, 3.9, 1.2, 23.6, iron)
	_add_lighthouse_section(tower, 2.1, 2.1, 3.1, 25.6, lamp)
	_add_lighthouse_section(tower, 3.4, 0.25, 2.6, 28.3, iron)
	_add_lighthouse_beams(tower, 25.6)


func _add_lighthouse_beams(tower: Node3D, y: float) -> void:
	_lighthouse_rotor = Node3D.new()
	_lighthouse_rotor.name = "LighthouseRotor"
	_lighthouse_rotor.position = Vector3(0.0, y, 0.0)
	tower.add_child(_lighthouse_rotor)

	var beam_len := 240.0
	var r_near := 0.9
	var r_far := 12.0
	var sides := 14
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in sides:
		var a0 := TAU * float(i) / sides
		var a1 := TAU * float(i + 1) / sides
		var n0 := Vector3(cos(a0) * r_near, sin(a0) * r_near, 0.0)
		var n1 := Vector3(cos(a1) * r_near, sin(a1) * r_near, 0.0)
		var f0 := Vector3(cos(a0) * r_far, sin(a0) * r_far, -beam_len)
		var f1 := Vector3(cos(a1) * r_far, sin(a1) * r_far, -beam_len)
		var c_near := Color(1.0, 1.0, 1.0, 1.0)
		var c_far := Color(1.0, 1.0, 1.0, 0.0)
		st.set_color(c_near); st.add_vertex(n0)
		st.set_color(c_far); st.add_vertex(f1)
		st.set_color(c_near); st.add_vertex(n1)
		st.set_color(c_near); st.add_vertex(n0)
		st.set_color(c_far); st.add_vertex(f0)
		st.set_color(c_far); st.add_vertex(f1)
	var mesh := st.commit()

	_lighthouse_beam_mat = StandardMaterial3D.new()
	_lighthouse_beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lighthouse_beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lighthouse_beam_mat.vertex_color_use_as_albedo = true
	_lighthouse_beam_mat.albedo_color = Color(1.0, 0.88, 0.62, 0.0)
	_lighthouse_beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_lighthouse_beam_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED

	for dir: float in [-1.0, 1.0]:
		var beam := MeshInstance3D.new()
		beam.mesh = mesh
		beam.material_override = _lighthouse_beam_mat
		beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if dir < 0.0:
			beam.rotation.y = PI
		_lighthouse_rotor.add_child(beam)


func _add_lighthouse_section(tower: Node3D, bottom: float, top: float, height: float, y: float, material: Material) -> void:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.radial_segments = 16
	mesh.height = height
	var section := MeshInstance3D.new()
	section.mesh = mesh
	section.material_override = material
	section.position.y = y
	tower.add_child(section)
