extends Node3D
## 地形节点：驱动数据生成，构建分块网格、植被、水面、跑道与机场附属物。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const Props := preload("res://scripts/terrain/props.gd")
const Runway := preload("res://scripts/terrain/runway.gd")
const RUNWAY_SCENE := preload("res://scenes/airport/runway.tscn")
const AIRPORT_BUILDINGS := preload("res://scenes/airport/airport_buildings.tscn")
const AIRPORT_WALL := preload("res://scenes/airport/wall.tres")
const AIRPORT_ROOF := preload("res://scenes/airport/roof.tres")
const AIRPORT_WINDOW := preload("res://scenes/airport/window.tres")
const AIRPORT_BEACON := preload("res://scenes/airport/beacon.tres")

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
var _lighthouse_rotors: Array[Node3D] = []
var _lighthouse_beam_mat: StandardMaterial3D
var _world_light_clock := 0.0
var _thread_progress := 0.38

var _thread: Thread
var _outer_thread: Thread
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
var _props: Props


func start_build() -> void:
	data = TerrainData.new()
	_run_build()


func _exit_tree() -> void:
	if _outer_thread != null and _outer_thread.is_started():
		_outer_thread.wait_to_finish()
		_outer_thread = null
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
		_thread = null


func runway_spawn(airport_index: int, ground_clearance: float, stagger := 0.0) -> Transform3D:
	var airport: Dictionary = TerrainData.AIRPORTS[airport_index]
	var center: Vector2 = airport.center
	var forward := Vector2.from_angle(airport.angle)
	var point := center + forward * (90.0 - TerrainData.RUNWAY_LENGTH * 0.5 + stagger)
	return Transform3D(Basis.looking_at(Vector3(forward.x, 0.0, forward.y)),
		Vector3(point.x, surface_at(point.x, point.y) + ground_clearance, point.y))


## 地表高度（含跑道和公路路面），供飞机起落架与碰撞使用。
func surface_at(x: float, z: float) -> float:
	var height := data.height_at(x, z)
	if data.on_runway(x, z):
		return height + RUNWAY_SURFACE
	if height >= 0.0:
		var distance := data.road_distance(x, z)
		var shoulder_edge := TerrainData.ROAD_HALF_WIDTH + TerrainData.ROAD_SHOULDER
		if distance < shoulder_edge:
			height += TerrainData.ROAD_LIFT * (1.0 - smoothstep(TerrainData.ROAD_HALF_WIDTH, shoulder_edge, distance))
	return height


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
	# 1. 外围高度带 + 森林遮罩异步预计算，与主线程内海分片生成重叠
	data.generate_begin()
	_outer_thread = Thread.new()
	_outer_thread.start(_outer_prebuild_work)
	while not data.generate_step(256):
		load_progress = data.progress * 0.95
		await get_tree().process_frame
	while _outer_thread.is_alive():
		await get_tree().process_frame
	_outer_thread.wait_to_finish()
	_outer_thread = null
	load_progress = 0.38
	_thread_progress = 0.38

	# 2. 外围地形 + 路网规划与挖填 + 分块网格 + 植被 + 贴图：子线程
	_thread = Thread.new()
	_thread.start(_thread_work)
	while _thread.is_alive():
		load_progress = _thread_progress
		await get_tree().process_frame
	_thread.wait_to_finish()
	_thread = null
	load_progress = 0.72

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
		if added % 96 == 0:
			load_progress = 0.72 + 0.18 * float(idx + 1) / total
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
		if added % 256 == 0:
			load_progress = 0.90 + 0.08 * float(idx + 1) / total
			await get_tree().process_frame

	# 6. 水面、跑道、机场、灯塔
	_add_water()
	for airport in TerrainData.AIRPORTS:
		_airport_windsocks.append(_add_airport(airport))
	if not _runway_mats.is_empty():
		_runway_mat = _runway_mats[0]
	windsock = _airport_windsocks[0]
	_add_lighthouses()

	# 7. 公路、桥梁与村镇
	_props = Props.new()
	_props.name = "Props"
	add_child(_props)
	_props.build(data, _detail_noise_tex, _detail_normal_tex)

	load_progress = 1.0
	loading = false
	build_finished.emit()


func _outer_prebuild_work() -> void:
	data.compute_outer_bands(10)
	data.build_forest_mask()


func _thread_work() -> void:
	data.merge_outer_bands()
	_thread_progress = 0.44
	data.plan_routes()
	_thread_progress = 0.48
	data.carve_routes()
	_thread_progress = 0.52
	data.build_clear_mask()
	_thread_progress = 0.56
	_chunks = data.build_all_chunks()
	_thread_progress = 0.62
	_vegetation = data.build_all_vegetation(_chunks)
	_thread_progress = 0.68
	_minimap_image = data.build_minimap_image(560)
	_thread_progress = 0.70
	_terrain_map_image = data.build_terrain_map_image(1024)
	data.release_build_buffers()
	_thread_progress = 0.72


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
	_terrain_mat.set_shader_parameter("atoll_center", TerrainData.ATOLL)
	_terrain_mat.set_shader_parameter("volcano_center", TerrainData.VOLCANO)

	_plant_meshes = [_build_spruce_mesh(), _build_broadleaf_mesh(), _build_shrub_mesh(), _build_pine_mesh(), _build_larch_mesh()]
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

	_airport_window_mat = AIRPORT_WINDOW.duplicate()
	_tower_beacon_mat = AIRPORT_BEACON.duplicate()
	# 无光照材质的发光属性不会随 duplicate() 复制。
	_tower_beacon_mat.emission_enabled = AIRPORT_BEACON.emission_enabled
	_tower_beacon_mat.emission = AIRPORT_BEACON.emission
	_tower_beacon_mat.emission_energy_multiplier = AIRPORT_BEACON.emission_energy_multiplier


func _add_chunk(idx: int) -> void:
	var arr: Array = _chunks[idx]
	var indices: PackedInt32Array = arr[2]
	var lods: Dictionary = arr[3] if arr.size() > 3 else {}
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = arr[0]
	arrays[Mesh.ARRAY_NORMAL] = arr[1]
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	var mi := MeshInstance3D.new()
	mi.name = "Chunk_%d_%d" % [idx % TerrainData.CHUNK_COUNT, idx / TerrainData.CHUNK_COUNT]
	mi.mesh = mesh
	mi.material_override = _terrain_mat
	add_child(mi)
	_chunks[idx] = []


func _add_plants(idx: int, kind: int, pts: PackedFloat32Array) -> void:
	var count := pts.size() / TerrainData.PLANT_STRIDE
	if count == 0:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _plant_meshes[kind]
	mm.instance_count = count
	mm.buffer = pts
	var mmi := MultiMeshInstance3D.new()
	var plant_name: String = ["Spruces", "Broadleaves", "Shrubs", "Pines", "Larches"][kind]
	mmi.name = "%s_%d_%d" % [plant_name, idx % TerrainData.CHUNK_COUNT, idx / TerrainData.CHUNK_COUNT]
	mmi.multimesh = mm
	mmi.material_override = _shrub_mat if kind == TerrainData.Plant.SHRUB else _tree_mat
	mmi.visibility_range_end = 1850.0 if kind == TerrainData.Plant.SHRUB else 4250.0
	mmi.visibility_range_end_margin = 0.0
	if kind == TerrainData.Plant.SHRUB:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _build_plant_lod_mesh(lod0_st: SurfaceTool, lod_entries: Array) -> ArrayMesh:
	var base_arrays := lod0_st.commit_to_arrays()
	var verts: PackedVector3Array = base_arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = base_arrays[Mesh.ARRAY_NORMAL]
	var cols: PackedColorArray = base_arrays[Mesh.ARRAY_COLOR]
	var lod0_idx := PackedInt32Array()
	lod0_idx.resize(verts.size())
	for i in verts.size():
		lod0_idx[i] = i
	var lods := {}
	for entry: Array in lod_entries:
		var threshold := float(entry[0])
		var lod_st: SurfaceTool = entry[1]
		var lod_arrays := lod_st.commit_to_arrays()
		var lv: PackedVector3Array = lod_arrays[Mesh.ARRAY_VERTEX]
		var ln: PackedVector3Array = lod_arrays[Mesh.ARRAY_NORMAL]
		var lc: PackedColorArray = lod_arrays[Mesh.ARRAY_COLOR]
		var base := verts.size()
		verts.append_array(lv)
		norms.append_array(ln)
		cols.append_array(lc)
		var lidx := PackedInt32Array()
		lidx.resize(lv.size())
		for k in lv.size():
			lidx[k] = base + k
		lods[threshold] = lidx
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = lod0_idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	return mesh


func _build_broadleaf_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(st, 0.0, 5.9, 0.48, 0.20, 6, Color("#64513b"))
	_add_leaf_cluster(st, Vector3(-2.35, 4.9, -0.7), Vector3(3.05, 2.65, 2.65), 0.14, Color("#46673a"))
	_add_leaf_cluster(st, Vector3(2.60, 5.9, 0.5), Vector3(3.40, 2.50, 2.85), 0.53, Color("#557a3b"))
	_add_leaf_cluster(st, Vector3(-0.15, 5.4, 2.0), Vector3(3.25, 2.35, 2.60), 0.32, Color("#5a783c"))
	_add_leaf_cluster(st, Vector3(0.80, 6.6, -1.95), Vector3(3.05, 2.75, 2.7), 0.76, Color("#526e39"))
	_add_leaf_cluster(st, Vector3(-0.75, 7.2, 0.3), Vector3(3.25, 2.80, 2.95), 0.43, Color("#648642"))

	var lod1 := SurfaceTool.new()
	lod1.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(lod1, 0.0, 5.5, 0.48, 0.20, 4, Color("#64513b"), false)
	_add_leaf_cluster(lod1, Vector3(0.2, 6.1, 0.0), Vector3(4.7, 3.6, 4.2), 0.28, Color("#54773b"), 5)

	var lod2 := SurfaceTool.new()
	lod2.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(lod2, 0.0, 5.0, 0.46, 0.0, 4, Color("#64513b"), false)
	_add_bipyramid(lod2, Vector3(0.2, 6.1, 0.0), Vector3(4.7, 3.7, 4.2), Color("#5b7e3e"), Color("#3c552a"), 4)

	return _build_plant_lod_mesh(st, [[0.60, lod1], [1.45, lod2]])


func _build_shrub_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_leaf_cluster(st, Vector3(-1.22, 0.72, -0.42), Vector3(1.9, 1.07, 1.5), 0.12, Color("#506839"))
	_add_leaf_cluster(st, Vector3(1.20, 0.79, -0.1), Vector3(2.2, 1.13, 1.8), 0.41, Color("#658144"))
	_add_leaf_cluster(st, Vector3(-0.4, 1.06, 0.98), Vector3(1.65, 1.38, 1.7), 0.69, Color("#708749"))

	var lod1 := SurfaceTool.new()
	lod1.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shrub_col := Color("#607c43")
	_add_bipyramid(lod1, Vector3(0.0, 0.9, 0.1), Vector3(3.0, 1.35, 2.1), shrub_col.lightened(0.04), shrub_col.darkened(0.28), 4)

	return _build_plant_lod_mesh(st, [[0.40, lod1]])


func _add_leaf_cluster(st: SurfaceTool, center: Vector3, size: Vector3, twist: float, color: Color, sides: int = 6) -> void:
	var lower := PackedVector3Array()
	var upper := PackedVector3Array()
	for i in sides:
		var angle := TAU * i / sides + twist
		var spread := 0.87 + 0.17 * sin(i * 2.3 + twist * 7.0)
		var lift := 0.16 * sin(i * 3.1 + twist * 9.0)
		lower.append(center + size * Vector3(cos(angle) * spread, -0.28 + lift, sin(angle) * spread))
		angle += PI / sides
		upper.append(center + size * Vector3(cos(angle) * 0.76, 0.46 - lift, sin(angle) * 0.76))
	var top := center + size * Vector3(0.13, 1.0, -0.14)
	var bottom := center - Vector3.UP * size.y
	for i in sides:
		var next := (i + 1) % sides
		var tint := color.lightened(0.055 * sin(i * 1.9 + twist * 8.0))
		_tri(st, upper[i], top, upper[next], tint.lightened(0.04))
		_tri(st, lower[i], upper[i], lower[next], tint)
		_tri(st, lower[next], upper[i], upper[next], tint)
		_tri(st, bottom, lower[i], lower[next], tint.darkened(0.30))


## 云杉用错开的枝梢形成深绿尖塔状树冠。
func _build_spruce_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(st, 0.0, 2.4, 0.26, 0.16, 5, Color(0.30, 0.22, 0.15))
	_add_crown(st, 2.15, 5.1, 2.12, 0.0, Color("#304c32"))
	_add_crown(st, 3.55, 6.5, 1.80, 0.39, Color("#38583a"))
	_add_crown(st, 4.8, 7.9, 1.45, 0.14, Color("#415f3a"))
	_add_crown(st, 6.05, 9.4, 1.02, 0.48, Color("#506e42"))

	var lod1 := SurfaceTool.new()
	lod1.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(lod1, 0.0, 2.4, 0.26, 0.16, 4, Color(0.30, 0.22, 0.15), false)
	_add_simple_cone(lod1, 2.15, 6.4, 2.0, 5, Color("#365538"), 0.15)
	_add_simple_cone(lod1, 5.0, 9.4, 1.35, 5, Color("#4c6b40"), 0.48)

	var lod2 := SurfaceTool.new()
	lod2.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_simple_cone(lod2, 1.5, 9.4, 1.95, 5, Color("#3d5d3b"), 0.2)

	return _build_plant_lod_mesh(st, [[0.60, lod1], [1.45, lod2]])


## 海岸松露出长树干，宽冠向一侧伸展。
func _build_pine_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(st, 0.0, 7.4, 0.36, 0.14, 6, Color("#745540"))
	_add_leaf_cluster(st, Vector3(-1.9, 6.4, 0.2), Vector3(2.9, 1.30, 2.35), 0.29, Color("#3e6336"))
	_add_leaf_cluster(st, Vector3(2.3, 7.3, 0.85), Vector3(3.7, 1.65, 2.95), 0.61, Color("#4f7339"))
	_add_leaf_cluster(st, Vector3(0.6, 8.3, -1.0), Vector3(3.0, 1.55, 2.6), 0.13, Color("#607d41"))

	var lod1 := SurfaceTool.new()
	lod1.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(lod1, 0.0, 7.2, 0.36, 0.14, 4, Color("#745540"), false)
	_add_leaf_cluster(lod1, Vector3(0.5, 7.4, 0.1), Vector3(4.8, 2.2, 3.4), 0.35, Color("#4f7339"), 4)

	var lod2 := SurfaceTool.new()
	lod2.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(lod2, 0.0, 7.0, 0.36, 0.0, 4, Color("#745540"), false)
	var pine_col := Color("#53763c")
	_add_bipyramid(lod2, Vector3(0.5, 7.4, 0.1), Vector3(4.8, 2.2, 3.4), pine_col.lightened(0.04), pine_col.darkened(0.28), 4)

	return _build_plant_lod_mesh(st, [[0.60, lod1], [1.45, lod2]])


## 落叶松用疏朗的细塔冠和偏暖的枝叶区别于云杉。
func _build_larch_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(st, 0.0, 9.6, 0.25, 0.055, 5, Color("#71573c"))
	_add_crown(st, 3.9, 6.55, 1.85, 0.38, Color("#687343"))
	_add_crown(st, 5.7, 8.30, 1.55, 0.02, Color("#7d8341"))
	_add_crown(st, 7.45, 11.2, 1.08, 0.46, Color("#96904c"))

	var lod1 := SurfaceTool.new()
	lod1.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_cone(lod1, 0.0, 4.5, 0.25, 0.14, 4, Color("#71573c"), false)
	_add_simple_cone(lod1, 3.9, 7.8, 1.85, 4, Color("#737b42"), 0.20)
	_add_simple_cone(lod1, 6.5, 11.2, 1.30, 4, Color("#928d4b"), 0.48)

	var lod2 := SurfaceTool.new()
	lod2.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_simple_cone(lod2, 3.2, 11.2, 1.75, 5, Color("#7e8244"), 0.2)

	return _build_plant_lod_mesh(st, [[0.60, lod1], [1.45, lod2]])


func _add_simple_cone(st: SurfaceTool, base: float, top: float, radius: float, sides: int, color: Color, twist: float = 0.0) -> void:
	var edge := PackedVector3Array()
	edge.resize(sides)
	for i in sides:
		var angle := TAU * i / sides + twist
		edge[i] = Vector3(cos(angle) * radius, base, sin(angle) * radius)
	var apex := Vector3(0.0, top, 0.0)
	var base_center := Vector3(0.0, base + 0.2, 0.0)
	var under := color.darkened(0.24)
	for i in sides:
		var next := edge[(i + 1) % sides]
		_tri(st, edge[i], apex, next, color)
		_tri(st, base_center, edge[i], next, under)


func _add_bipyramid(st: SurfaceTool, center: Vector3, size: Vector3, top_color: Color, bottom_color: Color, sides: int = 4, twist: float = 0.35) -> void:
	var ring := PackedVector3Array()
	ring.resize(sides)
	for i in sides:
		var angle := TAU * i / sides + twist
		ring[i] = center + Vector3(cos(angle) * size.x, 0.0, sin(angle) * size.z)
	var top := center + Vector3(0.0, size.y, 0.0)
	var bottom := center - Vector3(0.0, size.y, 0.0)
	for i in sides:
		var next := ring[(i + 1) % sides]
		_tri(st, ring[i], top, next, top_color)
		_tri(st, bottom, ring[i], next, bottom_color)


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


func _add_cone(st: SurfaceTool, y0: float, y1: float, r0: float, r1: float, sides: int, col: Color, include_bottom: bool = true) -> void:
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
		# 底面
		if include_bottom:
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

	var runway: Runway = RUNWAY_SCENE.instantiate()
	runway.position.y = y
	_runway_mats.append(runway.configure(airport.angle, _detail_noise_tex, _detail_normal_tex))
	site.add_child(runway)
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

	_add_airport_buildings(site, airport)

	# 风向袋
	var pole := _box(site, Vector3(0.3, 9.0, 0.3), AIRPORT_WALL)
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

	return bag


func _add_runway_lights(site: Node3D, elevation: float) -> void:
	if _runway_light_mat == null:
		_runway_light_mat = StandardMaterial3D.new()
		_runway_light_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_runway_light_mat.albedo_color = Color(0.93, 0.96, 1.0)
		_runway_light_mat.emission_enabled = true
		_runway_light_mat.emission = Color(0.78, 0.87, 1.0)
		_runway_light_mat.emission_energy_multiplier = 1.4
	var lamp := SphereMesh.new()
	lamp.radius = 0.21
	lamp.height = 0.42
	lamp.radial_segments = 8
	lamp.rings = 4
	lamp.material = _runway_light_mat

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


func _add_airport_buildings(site: Node3D, airport: Dictionary) -> void:
	var buildings := AIRPORT_BUILDINGS.instantiate()
	var roof: StandardMaterial3D = AIRPORT_ROOF.duplicate()
	if not airport.supply:
		roof.albedo_color = (airport.color as Color).darkened(0.46)

	# 使用当前机场的屋顶配色，并让灯光共用地形管理的材质。
	var materials := {
		AIRPORT_ROOF: roof,
		AIRPORT_WINDOW: _airport_window_mat,
		AIRPORT_BEACON: _tower_beacon_mat,
	}
	for part: MeshInstance3D in buildings.find_children("*", "MeshInstance3D", true, false):
		if materials.has(part.material_override):
			part.material_override = materials[part.material_override]
	site.add_child(buildings)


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
	if _props != null:
		_props.set_night(night)
	if not _lighthouse_rotors.is_empty():
		var beam_vis := smoothstep(0.12, 0.65, night)
		var show_beam := beam_vis > 0.01
		if _lighthouse_beam_mat != null and show_beam:
			_lighthouse_beam_mat.albedo_color = Color(1.0, 0.88, 0.62, 0.24 * beam_vis)
		for rotor: Node3D in _lighthouse_rotors:
			rotor.rotation.y = fmod(rotor.rotation.y + 0.45 * delta, TAU)
			rotor.visible = show_beam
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


func update_airport_weather(weather: Node) -> void:
	for sock in _airport_windsocks:
		sock.global_basis = _windsock_basis(weather.wind_at(sock.global_position, 9.0))
	for i in _runway_mats.size():
		_runway_mats[i].set_shader_parameter("wetness", weather.airport_wetness(i))
	if _props != null:
		_props.road_material.set_shader_parameter("wetness", weather.surface_wetness)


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
	if _props != null:
		_props.road_material.set_shader_parameter("cloud_coverage_tex", cloud_tex)


func update_weather_visuals(weather: Node, delta := 0.0) -> void:
	if weather == null:
		return
	var cloud_offset: Vector2 = weather.cloud_wind_offset()
	var cloud_cov: float = weather.cloud_cover_param()
	var sun_d: Vector3 = weather.get("sun_direction")
	var sun_c: Color = weather.get("sun_color")
	var day: float = weather.get("daylight")
	var wet: float = weather.surface_wetness
	var rain := minf(weather.global_rain_intensity, 1.0)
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
	if _props != null:
		var road := _props.road_material
		road.set_shader_parameter("cloud_wind_offset", cloud_offset)
		road.set_shader_parameter("cloud_cover", cloud_cov)
		road.set_shader_parameter("sun_dir", sun_d)
		road.set_shader_parameter("wetness", wet)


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


func _add_lighthouses() -> void:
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
	var beam_mesh := st.commit()

	_lighthouse_beam_mat = StandardMaterial3D.new()
	_lighthouse_beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lighthouse_beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lighthouse_beam_mat.vertex_color_use_as_albedo = true
	_lighthouse_beam_mat.albedo_color = Color(1.0, 0.88, 0.62, 0.0)
	_lighthouse_beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_lighthouse_beam_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED

	_lighthouse_rotors.clear()
	for idx in TerrainData.LIGHTHOUSES.size():
		var lh: Dictionary = TerrainData.LIGHTHOUSES[idx]
		var p: Vector2 = lh.pos
		var tower := Node3D.new()
		tower.name = lh.name
		tower.position = Vector3(p.x, data.height_at(p.x, p.y) - 1.0, p.y)
		add_child(tower)
		_add_lighthouse_section(tower, 5.4, 4.4, 4.0, 1.0, iron)
		for i in 4:
			_add_lighthouse_section(tower, 4.2 - 0.32 * i, 3.88 - 0.32 * i, 5.0, 5.5 + 5.0 * i, cream if i % 2 == 0 else brick)
		_add_lighthouse_section(tower, 3.9, 3.9, 1.2, 23.6, iron)
		_add_lighthouse_section(tower, 2.1, 2.1, 3.1, 25.6, lamp)
		_add_lighthouse_section(tower, 3.4, 0.25, 2.6, 28.3, iron)
		var rotor := _add_lighthouse_beams(tower, 25.6, beam_mesh)
		rotor.rotation.y = idx * 1.3
		_lighthouse_rotors.append(rotor)
	if not _lighthouse_rotors.is_empty():
		_lighthouse_rotor = _lighthouse_rotors[0]


func _add_lighthouse_beams(tower: Node3D, y: float, mesh: ArrayMesh) -> Node3D:
	var rotor := Node3D.new()
	rotor.name = "LighthouseRotor"
	rotor.position = Vector3(0.0, y, 0.0)
	tower.add_child(rotor)
	for dir: float in [-1.0, 1.0]:
		var beam := MeshInstance3D.new()
		beam.mesh = mesh
		beam.material_override = _lighthouse_beam_mat
		beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if dir < 0.0:
			beam.rotation.y = PI
		rotor.add_child(beam)
	return rotor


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
