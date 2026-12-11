@tool
extends RefCounted
## 地形数据：高度场生成（山脉 + 峡谷雕刻 + 跑道平整）与高度查询。
## 坐标约定：+X 向东，-Z 向北，Y 向上；海平面 y = 0。

const CELL := 16.0
const CHUNK_CELLS := 64
const CHUNK_COUNT := 32
const N := CHUNK_COUNT * CHUNK_CELLS + 1
const SIZE := (N - 1) * CELL
const HALF := SIZE * 0.5
const FOREST_MASK_SIZE := (N - 1) / 2 + 1
const MAIN_HALF := 8192.0
const MAIN_BOUNDS := MAIN_HALF + 768.0

enum Plant { CONIFER, BROADLEAF, SHRUB }

## 跑道：东西向，位于西南沿海平原
const RUNWAY_CENTER := Vector2(-3300.0, 5000.0)
const RUNWAY_LENGTH := 1300.0
const RUNWAY_WIDTH := 46.0
const RUNWAY_ELEV := 32.0
const NORTH_RUNWAY_CENTER := Vector2(-3250.0, -4350.0)
const NORTH_RUNWAY_ELEV := 440.0
const SUPPLY_OFFSET := -300.0
const SUPPLY_HALF_LENGTH := 120.0
const NORTH_SUPPLY_RADIUS := 550.0

const BAY_ISLAND := Vector2(11300.0, 2050.0)
const BAY_RUNWAY := Vector2(11100.0, 1320.0)
const BAY_ELEV := 24.0
const CLIFF_ISLAND := Vector2(-10880.0, -7950.0)
const CLIFF_RUNWAY := Vector2(-11840.0, -7520.0)
const CLIFF_ELEV := 86.0
const CLIFF_RUNWAY_ANGLE := PI * 0.5
const LIGHTHOUSE := Vector2(-13520.0, -7500.0)

const AIRPORTS := [
	{"label": "南岸", "center": RUNWAY_CENTER, "elevation": RUNWAY_ELEV, "angle": 0.0, "color": Color("#6edbcf"), "supply": true},
	{"label": "北岭", "center": NORTH_RUNWAY_CENTER, "elevation": NORTH_RUNWAY_ELEV, "angle": 0.0, "color": Color("#ffaf59"), "supply": true},
	{"label": "碧湾", "center": BAY_RUNWAY, "elevation": BAY_ELEV, "angle": 0.0, "color": Color("#99e88e"), "supply": false},
	{"label": "云崖", "center": CLIFF_RUNWAY, "elevation": CLIFF_ELEV, "angle": CLIFF_RUNWAY_ANGLE, "color": Color("#dfbdff"), "supply": false},
]

## x/z 坐标、半径和最高点，以米计。
const ISLETS := [
	Vector4(8440, -1520, 470, 112), Vector4(9260, -2070, 600, 206), Vector4(10180, -1510, 285, 118),
	Vector4(14240, 3750, 620, 138), Vector4(14930, 3280, 375, 112), Vector4(15140, 4370, 295, 68),
	Vector4(-8270, -5270, 510, 254), Vector4(-9090, -4930, 355, 154),
	Vector4(-14130, -8100, 355, 238), Vector4(-14250, -8760, 260, 177),
	Vector4(LIGHTHOUSE.x, LIGHTHOUSE.y, 280, 56),
]

## 峡谷横剖面
const RIVER_HALF_WIDTH := 30.0
const BANK_WIDTH := 50.0
const WALL_WIDTH := 330.0
const WALL_HEIGHT := 620.0
const RIVER_BED := -18.0

var heights := PackedFloat32Array()
var progress := 0.0  ## 0..1，供加载界面读取
var mouth := Vector2.ZERO  ## 峡谷南口（入海口）

var _n_mtn := FastNoiseLite.new()
var _n_mass := FastNoiseLite.new()
var _n_warp := FastNoiseLite.new()
var _n_coast := FastNoiseLite.new()
var _n_low := FastNoiseLite.new()
var _n_detail := FastNoiseLite.new()
var _n_wall := FastNoiseLite.new()
var _n_forest := FastNoiseLite.new()
var _mtn_lo := 0.0
var _mtn_hi := 1.0
var _gen_z := 0
var _forest_mask := PackedByteArray()
var _offshore: Dictionary[Rect2, Callable] = {}


func _init() -> void:
	_n_mtn.seed = 20261115
	_n_mtn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_mtn.frequency = 0.00030
	_n_mtn.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_n_mtn.fractal_octaves = 4
	_n_mtn.fractal_gain = 0.46
	_n_mtn.fractal_lacunarity = 2.0

	# 掺入一层平滑分形，压掉脊状噪声的针尖感
	_n_mass.seed = 91
	_n_mass.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_mass.frequency = 0.00085
	_n_mass.fractal_octaves = 3

	_n_warp.seed = 11
	_n_warp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_warp.frequency = 0.00035
	_n_warp.fractal_octaves = 2

	_n_coast.seed = 23
	_n_coast.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_coast.frequency = 0.00022
	_n_coast.fractal_octaves = 3

	_n_low.seed = 37
	_n_low.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_low.frequency = 0.00016
	_n_low.fractal_octaves = 2

	_n_detail.seed = 41
	_n_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_detail.frequency = 0.006
	_n_detail.fractal_octaves = 2

	_n_wall.seed = 53
	_n_wall.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_wall.frequency = 0.0032
	_n_wall.fractal_octaves = 3

	_n_forest.seed = 67
	_n_forest.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_forest.frequency = 0.0011
	_n_forest.fractal_octaves = 3

	mouth = Vector2(canyon_x(6600.0), 6600.0)
	_calibrate()
	var bay_bounds := Vector2(3710.0, 3460.0)
	var cliff_bounds := Vector2(2570.0, 3140.0)
	_offshore[Rect2(BAY_ISLAND - bay_bounds, bay_bounds * 2.0)] = _bay_height
	_offshore[Rect2(CLIFF_ISLAND - cliff_bounds, cliff_bounds * 2.0)] = _cliff_height
	for islet: Vector4 in ISLETS:
		var center := Vector2(islet.x, islet.y)
		var extent := Vector2.ONE * islet.z * 1.34
		_offshore[Rect2(center - extent, extent * 2.0)] = _islet_height.bind(center, islet.z, islet.w)


## 标定山体噪声的取值范围（不同分形设置的输出分布差异很大，用分位数归一化）
func _calibrate() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var samples := PackedFloat32Array()
	samples.resize(16000)
	for i in samples.size():
		samples[i] = _mountain_raw(rng.randf_range(-MAIN_HALF, MAIN_HALF), rng.randf_range(-MAIN_HALF, MAIN_HALF))
	samples.sort()
	_mtn_lo = samples[int(samples.size() * 0.03)]
	_mtn_hi = samples[int(samples.size() * 0.995)]


## 山体原始噪声（域扭曲后的脊状分形 + 平滑分形）
func _mountain_raw(x: float, z: float) -> float:
	var wx := x + _n_warp.get_noise_2d(x, z) * 700.0
	var wz := z + _n_warp.get_noise_2d(x + 9137.0, z - 4211.0) * 700.0
	return _n_mtn.get_noise_2d(wx, wz) + 0.30 * _n_mass.get_noise_2d(wx, wz)


# ───────────────────────── 峡谷中心线 ─────────────────────────

## 峡谷中心线 x = f(z)，自南向北蜿蜒
static func canyon_x(z: float) -> float:
	return 900.0 + 1100.0 * sin(z / 2100.0 + 0.6) + 380.0 * sin(z / 820.0 + 2.1) + 110.0 * sin(z / 330.0 + 0.3)


static func canyon_dx(z: float) -> float:
	return 1100.0 / 2100.0 * cos(z / 2100.0 + 0.6) + 380.0 / 820.0 * cos(z / 820.0 + 2.1) + 110.0 / 330.0 * cos(z / 330.0 + 0.3)


static func canyon_ddx(z: float) -> float:
	var a := z / 2100.0 + 0.6
	var b := z / 820.0 + 2.1
	var c := z / 330.0 + 0.3
	return -1100.0 / (2100.0 * 2100.0) * sin(a) - 380.0 / (820.0 * 820.0) * sin(b) - 110.0 / (330.0 * 330.0) * sin(c)


## 点 (x, z) 到峡谷中心线的距离。
## 远点用一阶近似，近点用一次牛顿迭代修正。cx：所在行的中心线 x。
static func canyon_distance(x: float, z: float, cx: float = NAN) -> float:
	if is_nan(cx):
		cx = canyon_x(z)
	var off := x - cx
	var d1 := canyon_dx(z)
	if absf(off) > 1100.0:
		return absf(off) / sqrt(1.0 + d1 * d1)
	var zc := z + off * d1 / maxf(d1 * d1 - off * canyon_ddx(z) + 1.0, 0.25)
	var f := canyon_x(zc) - x
	return sqrt(f * f + (zc - z) * (zc - z))


## 峡谷横剖面：河床 → 河岸 → 阶地状崖壁
static func canyon_profile(d: float) -> float:
	if d <= RIVER_HALF_WIDTH:
		return RIVER_BED
	var bank := smoothstep(RIVER_HALF_WIDTH, RIVER_HALF_WIDTH + BANK_WIDTH, d)
	var t := maxf(d - RIVER_HALF_WIDTH - BANK_WIDTH, 0.0) / WALL_WIDTH
	var wall := 6.0 + WALL_HEIGHT * (0.08 * t + 0.92 * t * t)
	wall = lerpf(wall, roundf(wall / 58.0) * 58.0, 0.5)  # 岩层阶地
	return lerpf(RIVER_BED, wall, bank)


# ───────────────────────── 高度函数 ─────────────────────────

static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _smax(a: float, b: float, k: float) -> float:
	var hh := maxf(k - absf(a - b), 0.0) / k
	return maxf(a, b) + hh * hh * k * 0.25


## 到「机场—峡谷南口」低地走廊的距离
func _lowland_distance(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var a := RUNWAY_CENTER - Vector2(RUNWAY_LENGTH * 0.5, 0.0)
	var b := RUNWAY_CENTER + Vector2(RUNWAY_LENGTH * 0.5, 0.0)
	return minf(_seg_dist(p, a, b), _seg_dist(p, b, mouth))


## 任意世界坐标处的地形高度（解析式）。
func sample_height(x: float, z: float) -> float:
	var h := -45.0
	if absf(x) <= MAIN_BOUNDS and absf(z) <= MAIN_BOUNDS:
		h = _main_height(x, z, canyon_x(z))
	var p := Vector2(x, z)
	for bounds in _offshore:
		if bounds.has_point(p):
			h = maxf(h, _offshore[bounds].call(p))
	return h


func _main_height(x: float, z: float, cx: float) -> float:
	# 1. 海岸线遮罩：1 = 内陆，0 = 海
	var r := sqrt(x * x + z * z) / MAIN_HALF
	var coast := smoothstep(1.0, 0.62, r + _n_coast.get_noise_2d(x, z) * 0.085)
	if coast <= 0.0:
		return -45.0

	# 2. 山脉
	var n := _mountain_raw(x, z)
	var m := clampf((n - _mtn_lo) / (_mtn_hi - _mtn_lo), 0.0, 1.0)
	m = m * sqrt(sqrt(m))
	var upland := smoothstep(-0.25, 0.30, _n_low.get_noise_2d(x, z))
	var mtn := 40.0 + m * (160.0 + 1250.0 * upland) + _n_detail.get_noise_2d(x, z) * 14.0
	var h := coast * mtn - (1.0 - coast) * 45.0

	# 3. 抬高峡谷两岸山体（入海口一带逐渐消失）
	var d := 1.0e9
	if absf(x - cx) < 2600.0:
		d = canyon_distance(x, z, cx) + _n_wall.get_noise_2d(x, z) * 38.0
		var fade := smoothstep(5700.0, 4700.0, z) * smoothstep(-5700.0, -4700.0, z)
		var rim := coast * coast * (420.0 + 420.0 * m) * smoothstep(2400.0, 700.0, d) * fade
		h = _smax(h, rim, 120.0)

	# 4. 机场与出海通道：压平成低地
	if x > -5600.0 and x < mouth.x + 1600.0 and z > 3400.0:
		var plain := smoothstep(1500.0, 350.0, _lowland_distance(x, z))
		h = lerpf(h, RUNWAY_ELEV, plain)

	# 5. 沿峡谷剖面下切
	if d < 2000.0:
		h = minf(h, canyon_profile(d))
	# 北岭机场位于两道山脊之间的台地。
	if z < -2550.0 and z > -6200.0 and x > -6300.0 and x < -950.0:
		var east_ridge := Vector2((x + 1450.0) / 475.0, (z + 4200.0) / 1520.0)
		var west_ridge := Vector2((x + 5330.0) / 780.0, (z + 4470.0) / 1500.0)
		h += 520.0 * (1.0 - smoothstep(0.0, 1.0, east_ridge.length_squared()))
		h += 350.0 * (1.0 - smoothstep(0.0, 1.0, west_ridge.length_squared()))
		h = lerpf(h, NORTH_RUNWAY_ELEV, smoothstep(980.0, 320.0, _north_apron_distance(x, z)))
	return h


## 碧湾：东南侧的浅湾从海岸切入，北岸是海蚀残丘和林地。
func _bay_height(p: Vector2) -> float:
	var q := p - BAY_ISLAND
	var coastal_noise := _n_coast.get_noise_2d(p.x, p.y)
	var reef_noise := _n_wall.get_noise_2d(p.x, p.y)
	var outer := 1.0 - (q / Vector2(2520.0, 2350.0)).length()
	outer += 0.20 * coastal_noise + 0.060 * reef_noise
	var inner := ((q - Vector2(720.0, 1800.0)) / Vector2(1330.0, 1520.0)).length() - 1.0
	inner += 0.13 * _n_mass.get_noise_2d(p.x, p.y) - 0.035 * reef_noise
	var edge := minf(outer, inner)
	if edge < 0.0:
		var offshore_depth := -45.0 * clampf(-edge / (0.20 + 0.085 * coastal_noise), 0.0, 1.0)
		var lagoon_depth := -(17.0 + 5.0 * reef_noise) * smoothstep(0.0, 0.66, -edge)
		var shelter := smoothstep(-0.12, 0.19, outer)
		return lerpf(offshore_depth, lagoon_depth, shelter)
	var hills := 328.0 * _hill(q - Vector2(-380, -1530), Vector2(1450, 720))
	hills += 418.0 * _hill(q - Vector2(1160, -1460), Vector2(985, 680))
	hills += 195.0 * _hill(q - Vector2(-1630, 570), Vector2(570, 1040))
	var h := 76.0 * minf(edge, 0.56) + (hills + 39.0 * reef_noise) * smoothstep(0.04, 0.20, edge)
	return lerpf(h, BAY_ELEV, smoothstep(595.0, 180.0, _apron_distance(p - BAY_RUNWAY)))


## 云崖：海蚀断崖围住草甸，东侧起伏的山脊留出西海岸的机场平台。
func _cliff_height(p: Vector2) -> float:
	var q := p - CLIFF_ISLAND
	var edge := 1.0 - (q / Vector2(2060.0, 2530.0)).length()
	var rough := _n_wall.get_noise_2d(p.x, p.y)
	edge += 0.16 * _n_coast.get_noise_2d(p.x, p.y) + 0.026 * rough
	edge -= 0.17 * _hill(q - Vector2(-1450, 1280), Vector2(790, 1180))
	if edge < -0.10:
		return maxf(-45.0, edge * 370.0)
	var upper := smoothstep(0.0, 0.19, edge)
	var ridge := 480.0 * _hill(q - Vector2(440, -985), Vector2(1280, 1050))
	ridge += 350.0 * _hill(q - Vector2(810, 835), Vector2(1010, 1250))
	var headland := smoothstep(-400.0, -1380.0, q.x) * (1.0 - smoothstep(0.15, 0.32, edge))
	var cliff := (152.0 + 37.0 * rough) * headland * smoothstep(0.0, 0.047, edge)
	var detail := 58.0 * rough + 20.0 * _n_detail.get_noise_2d(p.x, p.y)
	var h := minf(edge, 0.15) * 370.0 + (32.0 + ridge + detail) * upper + cliff
	var strip := (p - CLIFF_RUNWAY).rotated(-CLIFF_RUNWAY_ANGLE)
	h = lerpf(h, CLIFF_ELEV, smoothstep(520.0, 180.0, _apron_distance(strip)))
	# 断崖留出南北进近通道，通道两侧逐渐接回原有海岸线。
	var beyond := maxf(absf(strip.x) - RUNWAY_LENGTH * 0.5, 0.0)
	var approach_height := CLIFF_ELEV + 0.022 * beyond
	return lerpf(h, minf(h, approach_height), smoothstep(320.0, 75.0, absf(strip.y)))


func _islet_height(p: Vector2, center: Vector2, radius: float, peak: float) -> float:
	var q := (p - center) / radius
	var edge := 1.0 - (q * Vector2(1.0, 1.18)).length() + 0.14 * _n_wall.get_noise_2d(p.x, p.y)
	var top := smoothstep(0.0, lerpf(0.83, 0.24, smoothstep(135.0, 240.0, peak)), edge)
	return maxf(-45.0, minf(0.0, edge) * 250.0) + peak * top


static func _hill(offset: Vector2, size: Vector2) -> float:
	return smoothstep(1.0, 0.0, (offset / size).length())


static func _apron_distance(strip: Vector2) -> float:
	return Vector2(maxf(absf(strip.x) - RUNWAY_LENGTH * 0.5, 0.0), strip.y).length()


static func _island_airport_clearance(strip: Vector2) -> bool:
	return _apron_distance(strip) < 180.0 or (absf(strip.x) < RUNWAY_LENGTH * 0.5 + 540.0 and absf(strip.y) < 68.0)


static func _north_apron_distance(x: float, z: float) -> float:
	return _apron_distance(Vector2(x, z) - NORTH_RUNWAY_CENTER)


# ───────────────────────── 生成 ─────────────────────────
# 实测（Godot 4.7.1）：子线程里调用对象方法会争用引擎内部的锁，把共享 Packed 数组
# 作为参数传给函数会争用引用计数——两者都会让多线程比单线程更慢。
# 所以：高度场在主线程分片生成（噪声调用无法并行）；分块网格与树木采样是纯
# GDScript 运算，用自管线程并行，并且只通过本地变量引用共享数组。

## 用自管线程并行执行 callable(i)，i ∈ [0, count)
static func parallel_for(count: int, callable: Callable) -> void:
	var n_threads := mini(clampi(OS.get_processor_count() / 2, 2, 14), count)
	var per := int(ceil(float(count) / n_threads))
	var threads: Array[Thread] = []
	for t in n_threads:
		var lo := t * per
		var hi := mini(lo + per, count)
		if lo >= hi:
			break
		var th := Thread.new()
		th.start(_run_range.bind(callable, lo, hi))
		threads.append(th)
	for th in threads:
		th.wait_to_finish()


static func _run_range(callable: Callable, lo: int, hi: int) -> void:
	for i in range(lo, hi):
		callable.call(i)


func generate_begin() -> void:
	heights = PackedFloat32Array()
	heights.resize(N * N)
	heights.fill(-45.0)
	_gen_z = 0


## 在主线程分片生成高度场；返回是否全部完成
func generate_step(rows: int) -> bool:
	var z_end := mini(_gen_z + rows, N)
	for z in range(_gen_z, z_end):
		_gen_row(z)
	_gen_z = z_end
	progress = 0.4 * float(_gen_z) / N
	return _gen_z >= N


func generate() -> void:
	generate_begin()
	while not generate_step(64):
		pass


func _gen_row(z: int) -> void:
	var wz := z * CELL - HALF
	var base := z * N
	if absf(wz) <= MAIN_BOUNDS:
		var cx := canyon_x(wz)
		for x in range(int((HALF - MAIN_BOUNDS) / CELL), int((HALF + MAIN_BOUNDS) / CELL) + 1):
			heights[base + x] = _main_height(x * CELL - HALF, wz, cx)
	for bounds in _offshore:
		if wz < bounds.position.y or wz >= bounds.end.y:
			continue
		var sample: Callable = _offshore[bounds]
		for x in range(ceili((bounds.position.x + HALF) / CELL), ceili((bounds.end.x + HALF) / CELL)):
			heights[base + x] = maxf(heights[base + x], sample.call(Vector2(x * CELL - HALF, wz)))


## 全部分块的网格数组（多线程）
func build_all_chunks() -> Array:
	var out: Array = []
	out.resize(CHUNK_COUNT * CHUNK_COUNT)
	parallel_for(out.size(), _chunk_job.bind(out))
	return out


func _chunk_job(idx: int, out: Array) -> void:
	out[idx] = _build_chunk(idx)


## 分块顶点/法线/索引（世界坐标），在子线程中调用
func _build_chunk(idx: int) -> Array:
	var hs := heights
	var cx := idx % CHUNK_COUNT
	var cz := idx / CHUNK_COUNT
	var side := CHUNK_CELLS + 1
	var bx := cx * CHUNK_CELLS
	var bz := cz * CHUNK_CELLS
	var indices := PackedInt32Array()
	for j in CHUNK_CELLS:
		var r0 := (bz + j) * N + bx
		for i in CHUNK_CELLS:
			# 深水格无需地形网格。
			if maxf(maxf(hs[r0 + i], hs[r0 + i + 1]), maxf(hs[r0 + i + N], hs[r0 + i + N + 1])) < -28.0:
				continue
			var a := j * side + i
			var c := a + side
			indices.append_array(PackedInt32Array([a, a + 1, c + 1, a, c + 1, c]))
	if indices.is_empty():
		return []
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	verts.resize(side * side)
	norms.resize(side * side)
	var k := 0
	for j in side:
		var iz := bz + j
		var zu := maxi(iz - 1, 0) * N
		var zd := mini(iz + 1, N - 1) * N
		for i in side:
			var ix := bx + i
			var row := iz * N + ix
			verts[k] = Vector3(ix * CELL - HALF, hs[row], iz * CELL - HALF)
			var hl := hs[iz * N + maxi(ix - 1, 0)]
			var hr := hs[iz * N + mini(ix + 1, N - 1)]
			norms[k] = Vector3(hl - hr, 2.0 * CELL, hs[zu + ix] - hs[zd + ix]).normalized()
			k += 1
	return [verts, norms, indices]


## 森林密度遮罩：8 位，每两个地形格采样一次（纯数据，子线程里只读）
func build_forest_mask() -> void:
	var n := FastNoiseLite.new()
	n.seed = _n_forest.seed
	n.noise_type = _n_forest.noise_type
	n.fractal_type = _n_forest.fractal_type
	n.fractal_octaves = _n_forest.fractal_octaves
	n.frequency = _n_forest.frequency * (SIZE / (FOREST_MASK_SIZE - 1))
	_forest_mask = n.get_image(FOREST_MASK_SIZE, FOREST_MASK_SIZE).get_data()


## 全部分块的植被采样点（多线程）
func build_all_vegetation(chunks: Array) -> Array:
	var out: Array = []
	out.resize(chunks.size())
	var populated: Array[int] = []
	for idx in chunks.size():
		if not chunks[idx].is_empty():
			populated.append(idx)
	parallel_for(populated.size(), _vegetation_job.bind(out, populated))
	return out


func _vegetation_job(i: int, out: Array, populated: Array[int]) -> void:
	var idx := populated[i]
	out[idx] = _build_vegetation(idx)


## 每个植被类型各有一组分块采样点，每点记录 [x, y, z, 缩放, 朝向]。
func _build_vegetation(idx: int) -> Array[PackedFloat32Array]:
	var conifers := PackedFloat32Array()
	var broadleaves := PackedFloat32Array()
	var shrubs := PackedFloat32Array()
	var hs := heights
	var forest := _forest_mask
	var cx := idx % CHUNK_COUNT
	var cz := idx / CHUNK_COUNT
	var x0 := cx * CHUNK_CELLS * CELL - HALF
	var z0 := cz * CHUNK_CELLS * CELL - HALF
	# 纯 GDScript 的 xorshift32（子线程里调用对象方法会很慢）
	var state := ((cx * 73856093) ^ (cz * 19349663) ^ 0x9E3779B9) & 0xFFFFFFFF
	if state == 0:
		state = 1
	var mask_scale := float(FOREST_MASK_SIZE - 1) / (N - 1)
	for j in CHUNK_CELLS:
		for i in CHUNK_CELLS:
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var tx := float(state) / 4294967296.0
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var tz := float(state) / 4294967296.0
			var ix := cx * CHUNK_CELLS + i
			var iz := cz * CHUNK_CELLS + j
			# 直接用落点所在三角形的坡度和高度。
			var i00 := iz * N + ix
			var h00 := hs[i00]
			var h11 := hs[i00 + N + 1]
			var sx: float
			var sz: float
			if tx > tz:
				sx = hs[i00 + 1] - h00
				sz = h11 - hs[i00 + 1]
			else:
				sx = h11 - hs[i00 + N]
				sz = hs[i00 + N] - h00
			var h := h00 + sx * tx + sz * tz
			if h < 2.8 or h > 600.0:
				continue
			var normal_y := CELL / sqrt(sx * sx + CELL * CELL + sz * sz)
			var density := float(forest[int((iz + tz) * mask_scale) * FOREST_MASK_SIZE + int((ix + tx) * mask_scale)])
			var lowland := 1.0 - smoothstep(95.0, 310.0, h)
			var grove := smoothstep(66.0, 136.0, density)
			var upland_trees := 0.36 * smoothstep(103.0, 121.0, density)
			var lowland_trees := 0.91 * grove * smoothstep(4.5, 11.0, h)
			var tree_chance := lerpf(upland_trees, lowland_trees, lowland) if normal_y >= 0.78 else 0.0
			var shrub_chance := lowland * lerpf(0.62, 0.30, grove) * smoothstep(0.66, 0.85, normal_y) * smoothstep(2.8, 5.0, h)
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var roll := float(state) / 4294967296.0
			if roll >= tree_chance + shrub_chance:
				continue
			var x := x0 + (i + tx) * CELL
			var z := z0 + (j + tz) * CELL
			# 跑道净空
			if x > -5600.0 and x < mouth.x + 1600.0 and z > 3400.0 and _lowland_distance(x, z) < 230.0:
				continue
			if absf(z - NORTH_RUNWAY_CENTER.y) < 230.0 and _north_apron_distance(x, z) < 230.0:
				continue
			if x > 9000.0 and _island_airport_clearance(Vector2(x, z) - BAY_RUNWAY):
				continue
			if x < -10000.0 and _island_airport_clearance((Vector2(x, z) - CLIFF_RUNWAY).rotated(-CLIFF_RUNWAY_ANGLE)):
				continue
			if x < -13000.0 and Vector2(x, z).distance_squared_to(LIGHTHOUSE) < 26.0 * 26.0:
				continue
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var size_roll := float(state) / 4294967296.0
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var rot := TAU * float(state) / 4294967296.0
			if roll >= tree_chance:
				shrubs.append_array(PackedFloat32Array([x, h, z, lerpf(0.66, 1.50, size_roll), rot]))
			elif roll < tree_chance * lowland * 0.79:
				broadleaves.append_array(PackedFloat32Array([x, h, z, lerpf(0.74, 1.46, size_roll), rot]))
			else:
				conifers.append_array(PackedFloat32Array([x, h, z, lerpf(0.75, 1.60, size_roll), rot]))
	return [conifers, broadleaves, shrubs]


# ───────────────────────── 查询 ─────────────────────────

## 高度查询：与网格三角剖分完全一致的分片线性插值
func height_at(x: float, z: float) -> float:
	var fx := clampf((x + HALF) / CELL, 0.0, N - 1.001)
	var fz := clampf((z + HALF) / CELL, 0.0, N - 1.001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var i00 := iz * N + ix
	var h00 := heights[i00]
	var h10 := heights[i00 + 1]
	var h01 := heights[i00 + N]
	var h11 := heights[i00 + N + 1]
	if tx > tz:
		return h00 + (h10 - h00) * tx + (h11 - h10) * tz
	return h00 + (h11 - h01) * tx + (h01 - h00) * tz


func normal_at(x: float, z: float, eps: float = 6.0) -> Vector3:
	var hx := height_at(x + eps, z) - height_at(x - eps, z)
	var hz := height_at(x, z + eps) - height_at(x, z - eps)
	return Vector3(-hx, 2.0 * eps, -hz).normalized()


func runway_a() -> Vector2:
	return RUNWAY_CENTER - Vector2(RUNWAY_LENGTH * 0.5, 0.0)


func runway_b() -> Vector2:
	return RUNWAY_CENTER + Vector2(RUNWAY_LENGTH * 0.5, 0.0)


func on_runway(x: float, z: float, margin: float = 0.0) -> bool:
	var p := Vector2(x, z)
	for airport in AIRPORTS:
		var strip: Vector2 = (p - airport.center).rotated(-airport.angle)
		if absf(strip.y) <= RUNWAY_WIDTH * 0.5 + margin and absf(strip.x) <= RUNWAY_LENGTH * 0.5 + margin:
			return true
	return false


static func supply_center(airport: Vector2) -> Vector2:
	return airport + Vector2(SUPPLY_OFFSET, 0.0)


# ───────────────────────── 贴图 ─────────────────────────

## 小地图底图
func build_minimap_image(size: int = 320) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	for j in size:
		var z := (j + 0.5) / size * SIZE - HALF
		for i in size:
			var x := (i + 0.5) / size * SIZE - HALF
			var h := height_at(x, z)
			var col: Color
			if h <= 0.0:
				col = Color(0.08, 0.19, 0.30).lerp(Color(0.15, 0.31, 0.44), clampf(1.0 + h / 30.0, 0.0, 1.0))
			else:
				var t := clampf(h / 1300.0, 0.0, 1.0)
				col = Color(0.29, 0.40, 0.24).lerp(Color(0.50, 0.46, 0.38), smoothstep(0.0, 0.5, t)).lerp(Color(0.92, 0.93, 0.95), smoothstep(0.62, 0.9, t))
				var hx := height_at(x + 48.0, z) - height_at(x - 48.0, z)
				var hz := height_at(x, z + 48.0) - height_at(x, z - 48.0)
				var shade := clampf(0.5 - (hx + hz) * 0.011, 0.0, 1.0)
				col = Color(col.r * (0.62 + 0.76 * shade), col.g * (0.62 + 0.76 * shade), col.b * (0.62 + 0.76 * shade))
			img.set_pixel(i, j, col)
	return img


## 峡谷遮罩（着色器用来把崖壁染成红褐色砂岩）
func build_canyon_mask_image(size: int = 256) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_L8)
	for j in size:
		var z := (j + 0.5) / size * SIZE - HALF
		for i in size:
			var x := (i + 0.5) / size * SIZE - HALF
			var v := 0.0
			if absf(z) < MAIN_HALF and absf(x - canyon_x(z)) < 1200.0:
				v = smoothstep(620.0, 380.0, canyon_distance(x, z))
			img.set_pixel(i, j, Color(v, v, v))
	return img


## 四通道烘焙地质图（RGBA8，多线程分带构建）：
## R = 峡谷砂岩遮罩，G = 多尺度曲率（0.5 平地，>0.5 山脊，<0.5 沟谷），
## B = 8 向地平线天空自遮蔽 AO，A = 同步对齐植被的森林密度遮罩。
func build_terrain_map_image(size: int = 1024) -> Image:
	const BANDS := 16
	var band_rows := ceili(float(size) / BANDS)
	var bands: Array = []
	bands.resize(BANDS)
	parallel_for(BANDS, _terrain_map_band_job.bind(bands, size, band_rows))
	var full := PackedByteArray()
	full.resize(size * size * 4)
	var offset := 0
	for b in BANDS:
		var chunk: PackedByteArray = bands[b]
		if chunk.is_empty():
			continue
		for k in chunk.size():
			full[offset + k] = chunk[k]
		offset += chunk.size()
	return Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, full)


func _terrain_map_band_job(band: int, out_bands: Array, size: int, band_rows: int) -> void:
	var j0 := band * band_rows
	var j1 := mini(j0 + band_rows, size)
	if j0 >= j1:
		out_bands[band] = PackedByteArray()
		return
	var hs := heights
	var forest := _forest_mask
	var has_forest := forest.size() == FOREST_MASK_SIZE * FOREST_MASK_SIZE
	var buf := PackedByteArray()
	buf.resize((j1 - j0) * size * 4)
	var n_max := N - 1
	var step_f := float(n_max) / float(size)
	var fstep := float(FOREST_MASK_SIZE - 1) / float(size)
	# 8 方向与 3 组采样半径（3, 9, 22 格 = 48, 144, 352 m）的整数格偏移及距离倒数
	const AO_DX := [
		3, 2, 0, -2, -3, -2, 0, 2,
		9, 6, 0, -6, -9, -6, 0, 6,
		22, 16, 0, -16, -22, -16, 0, 16,
	]
	const AO_DZ := [
		0, 2, 3, 2, 0, -2, -3, -2,
		0, 6, 9, 6, 0, -6, -9, -6,
		0, 16, 22, 16, 0, -16, -22, -16,
	]
	var inv_dist := PackedFloat32Array()
	inv_dist.resize(24)
	for k in 24:
		var dx := float(AO_DX[k]) * CELL
		var dz := float(AO_DZ[k]) * CELL
		inv_dist[k] = 1.0 / sqrt(dx * dx + dz * dz)

	var p := 0
	for j in range(j0, j1):
		var wz := (j + 0.5) / float(size) * SIZE - HALF
		var iz := clampi(int((j + 0.5) * step_f), 0, n_max)
		var row_base := iz * N
		var in_canyon_z := absf(wz) < MAIN_HALF
		var cx := canyon_x(wz) if in_canyon_z else 0.0
		var iz_p2 := mini(iz + 2, n_max) * N
		var iz_m2 := maxi(iz - 2, 0) * N
		var iz_p4 := mini(iz + 4, n_max) * N
		var iz_m4 := maxi(iz - 4, 0) * N
		var fj0 := clampi(int(j * fstep), 0, FOREST_MASK_SIZE - 1)
		var fj1 := mini(fj0 + 1, FOREST_MASK_SIZE - 1)
		for i in size:
			var ix := clampi(int((i + 0.5) * step_f), 0, n_max)
			var h_c := hs[row_base + ix]
			if h_c <= -26.0:
				buf[p] = 0
				buf[p + 1] = 128
				buf[p + 2] = 255
				buf[p + 3] = 0
				p += 4
				continue

			# R：峡谷遮罩
			var wx := (i + 0.5) / float(size) * SIZE - HALF
			var cm := 0.0
			if in_canyon_z and absf(wx - cx) < 1200.0:
				cm = smoothstep(620.0, 380.0, canyon_distance(wx, wz, cx))

			# G：多尺度曲率（r=2 正交 + r=4√2 对角）
			var ix_m2 := maxi(ix - 2, 0)
			var ix_p2 := mini(ix + 2, n_max)
			var ix_m4 := maxi(ix - 4, 0)
			var ix_p4 := mini(ix + 4, n_max)
			var avg2 := 0.25 * (hs[row_base + ix_m2] + hs[row_base + ix_p2] + hs[iz_m2 + ix] + hs[iz_p2 + ix])
			var avg6 := 0.25 * (hs[iz_m4 + ix_m4] + hs[iz_m4 + ix_p4] + hs[iz_p4 + ix_m4] + hs[iz_p4 + ix_p4])
			var lap := (h_c - avg2) * 0.55 + (h_c - avg6) * 0.45
			var curv := clampf(0.5 + lap / 42.0, 0.0, 1.0)

			# B：8 方向地平线天空 AO
			var sky_sum := 0.0
			for d in 8:
				var sx0 := clampi(ix + AO_DX[d], 0, n_max)
				var sz0 := clampi(iz + AO_DZ[d], 0, n_max)
				var t0 := maxf(0.0, (hs[sz0 * N + sx0] - h_c) * inv_dist[d])
				var sx1 := clampi(ix + AO_DX[d + 8], 0, n_max)
				var sz1 := clampi(iz + AO_DZ[d + 8], 0, n_max)
				var t1 := maxf(0.0, (hs[sz1 * N + sx1] - h_c) * inv_dist[d + 8])
				var sx2 := clampi(ix + AO_DX[d + 16], 0, n_max)
				var sz2 := clampi(iz + AO_DZ[d + 16], 0, n_max)
				var t2 := maxf(0.0, (hs[sz2 * N + sx2] - h_c) * inv_dist[d + 16])
				var max_tan := maxf(t0, maxf(t1, t2))
				sky_sum += 1.0 / sqrt(1.0 + max_tan * max_tan)
			var sky_ao := clampf(sky_sum * 0.125, 0.0, 1.0)

			# A：对齐树木分布的森林密度（2x2 均值）
			var f_val := 0
			if has_forest:
				var fi0 := clampi(int(i * fstep), 0, FOREST_MASK_SIZE - 1)
				var fi1 := mini(fi0 + 1, FOREST_MASK_SIZE - 1)
				var f00 := int(forest[fj0 * FOREST_MASK_SIZE + fi0])
				var f10 := int(forest[fj0 * FOREST_MASK_SIZE + fi1])
				var f01 := int(forest[fj1 * FOREST_MASK_SIZE + fi0])
				var f11 := int(forest[fj1 * FOREST_MASK_SIZE + fi1])
				f_val = clampi((f00 + f10 + f01 + f11 + 2) >> 2, 0, 255)

			buf[p] = clampi(int(cm * 255.0 + 0.5), 0, 255)
			buf[p + 1] = clampi(int(curv * 255.0 + 0.5), 0, 255)
			buf[p + 2] = clampi(int(sky_ao * 255.0 + 0.5), 0, 255)
			buf[p + 3] = f_val
			p += 4
	out_bands[band] = buf
