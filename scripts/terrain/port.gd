extends RefCounted
## 在港口局部坐标内批量生成固定设施。X 从岸墙指向市区，Z 沿岸线。
const TerrainData := preload("res://scripts/terrain/terrain_data.gd")
const STEEL := Color("#465361")
const SLAB := Color("#a19988")
const OXIDE := Color("#984939")
const IVORY := Color("#e7dcc5")
const ASPHALT := Color("#525356")
const OCHRE := Color("#d58c36")

var boxes: Array = []
var drums: Array = []
var tracks: Array = []
var site: Dictionary


func _init(port: Dictionary) -> void:
	site = port
	_build_quay()
	_build_railway()
	_build_works()
	_build_streets()


func _box(pos: Vector3, size: Vector3, color: Color, angle := 0.0) -> void:
	boxes.append([Transform3D(Basis(Vector3.BACK, angle).scaled_local(size), pos), color])


func _drum(pos: Vector3, diameter: float, height: float, color: Color) -> void:
	drums.append([Transform3D(Basis.from_scale(Vector3(diameter, height, diameter)), pos), color])


func _build_quay() -> void:
	_box(Vector3(100, 0, 0), Vector3(264, 8.8, 624), SLAB)
	for z in [-216, -80, 96, 232]:
		_box(Vector3(-111, 0, z), Vector3(166, 8.6, 34), SLAB)
		for x in [-155, -66]:
			# 四脚门吊、横梁、司机室和吊钩。
			for dx in [-8, 8]:
				for dz in [-10, 10]:
					_box(Vector3(x + dx, 18, z + dz), Vector3(2, 28, 2), OCHRE)
				_box(Vector3(x + dx, 32, z - 6), Vector3(2.5, 3, 50), OCHRE)
			_box(Vector3(x, 33, z - 12), Vector3(18, 3, 5), STEEL)
			_box(Vector3(x, 29, z - 12), Vector3(5, 5, 5), IVORY)
			_box(Vector3(x, 22, z - 12), Vector3(0.5, 10, 0.5), STEEL)
			_box(Vector3(x, 17, z - 12), Vector3(5, 1, 2), OXIDE)
		for i in 6:
			for j in 3:
				_box(Vector3(12 + i * 14, 7, z - 20 + j * 9), Vector3(12, 5.2, 7), [STEEL, OXIDE, OCHRE][(i + j) % 3])
	# 靠泊的货轮，分段收窄船首和船尾。
	for z in [-114, 198]:
		_box(Vector3(-112, 1, z), Vector3(110, 10, 22), STEEL)
		for side in [-1, 1]:
			for i in 4:
				_box(Vector3(-112 + side * (58 + i * 5), 1, z), Vector3(5.5, 9.8, 20 - i * 4), STEEL)
		_box(Vector3(-112, 6, z), Vector3(114, 1, 21), OXIDE)
		_box(Vector3(-74, 12, z), Vector3(20, 12, 17), IVORY)
		_box(Vector3(-74, 17, z), Vector3(22, 2, 18), STEEL)
		_drum(Vector3(-63, 17, z), 5, 13, OXIDE)
		for x in [-153, -128, -103]:
			_box(Vector3(x, 8, z), Vector3(21, 3, 17), SLAB)


func _build_railway() -> void:
	# 轨道和并行公路共享坡折点，轨枕由材质绘制。
	var breaks := [0, TerrainData.QUAY_END, TerrainData.GRADE_END, TerrainData.RAIL_END]
	for i in breaks.size() - 1:
		var start: float = breaks[i]
		var end: float = breaks[i + 1]
		var a := TerrainData.port_height(site, start)
		var b := TerrainData.port_height(site, end)
		var angle := atan2(b - a, end - start)
		var length := Vector2(end - start, b - a).length()
		var c := Vector3((start + end) * 0.5, (a + b) * 0.5, 0)
		_box(c + Vector3(0, 0.05, -32), Vector3(length, 1.2, 16), ASPHALT, angle)
		for edge in [-39, -25]:
			_box(c + Vector3(0, 0.69, edge), Vector3(length, 0.06, 0.27), IVORY, angle)
		for z in [-4, 4]:
			var size := Vector3(length, 1.6, 7.8)
			var basis := Basis(Vector3.BACK, angle).scaled_local(size)
			tracks.append([Transform3D(basis, c + Vector3(0, 0.1, z)), Color.WHITE, Color(length, 0, 0, 0)])
	_box(Vector3(2976, site.level + 0.05, -32), Vector3(64, 1.2, 16), ASPHALT)
	# 终点站的岛式站台、顶棚与货列。
	for z in [-13, 13]:
		_box(Vector3(2610, site.level + 0.7, z), Vector3(300, 1.5, 10), SLAB)
		for i in 10:
			_box(Vector3(2480 + i * 28, site.level + 4, z), Vector3(1, 7, 1), STEEL)
		_box(Vector3(2610, site.level + 8, z), Vector3(280, 1.2, 10), STEEL)
	for i in 13:
		var p := Vector3(2470 + i * 16, site.level, 4)
		_box(p + Vector3.UP * 1.7, Vector3(15.8, 1.6, 3.2), STEEL)
		_box(p + Vector3.UP * 4, Vector3(14.8, 3.4, 3.6), [OXIDE, STEEL, SLAB][i % 3])


func _build_works() -> void:
	var slope := atan2(site.level - 4.0, TerrainData.GRADE_END - TerrainData.QUAY_END)
	for yard: int in site.yards:
		var x := absi(yard)
		var side := signi(yard)
		var h := TerrainData.port_height(site, x)
		_box(Vector3(x, h, side * 154), Vector3(246, 1, 224), SLAB, slope)
		_box(Vector3(x + 112, TerrainData.port_height(site, x + 112), side * 29 - 15), Vector3(14, 1.15, 88), ASPHALT, slope)
		for i in 3:
			var tx := x - 78 + i * 78
			var p := Vector3(tx, TerrainData.port_height(site, tx), side * 224)
			_drum(p + Vector3.UP * 11, 44, 28, IVORY)
			_drum(p + Vector3.UP * 21, 44.5, 3, OXIDE)
			_drum(p + Vector3.UP * 25, 46, 1.5, STEEL)
		if side < 0 or x > 1200:
			for i in 2:
				var tx := x - 88 + i * 36
				var p := Vector3(tx, TerrainData.port_height(site, tx), side * 174)
				_drum(p + Vector3.UP * 33, 12, 72, OXIDE)
				for j in 3:
					_drum(p + Vector3.UP * (42 + j * 10), 12.2, 4, IVORY)
				_drum(p + Vector3.UP * 70, 13, 2, STEEL)


func _build_streets() -> void:
	var end := TerrainData.CITY_END
	var length: int = site.blocks * 96
	var h: float = site.level
	for i: int in site.blocks + 1:
		var x := end - i * 96
		_box(Vector3(x, h, -171), Vector3(12, 0.88, 278), ASPHALT)
		var start := 120 if absf(x - 2608) < 96 else 28
		_box(Vector3(x, h, (310 + start) * 0.5), Vector3(12, 0.88, 310 - start), ASPHALT)
	_box(Vector3(2608, h, 69), Vector3(274, 0.6, 96), SLAB)
	for z in [-304, -214, -124, 28, 120, 212, 304]:
		_box(Vector3(end - length * 0.5, h, z), Vector3(length, 1.0, 12), ASPHALT)
	_box(Vector3(end, h, 0), Vector3(16, 1.1, 60), ASPHALT)
