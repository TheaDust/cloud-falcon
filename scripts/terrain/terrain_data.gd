@tool
extends RefCounted
## 地形数据：高度场生成（山脉 + 峡谷雕刻 + 跑道平整）与高度查询。
## 坐标约定：+X 向东，-Z 向北，Y 向上；海平面 y = 0。

const CELL := 16.0
const CHUNK_CELLS := 128
const CHUNK_COUNT := 60
const N := CHUNK_COUNT * CHUNK_CELLS + 1
const CHUNK_SKIRT_DROP := 40.0
const CHUNK_LOD_STEPS := [2, 4, 8]
const CHUNK_LOD_THRESHOLDS := [4.8, 12.5, 26.5]
const SIZE := (N - 1) * CELL
const HALF := SIZE * 0.5
const FOREST_MASK_SIZE := (N - 1) / 2 + 1
const PLANT_STRIDE := 16
const LUT_SIZE := 512
const LUT_MASK := LUT_SIZE - 1
const MAIN_HALF := 8192.0
const MAIN_BOUNDS := MAIN_HALF + 768.0
const SOUTH_CAPE := Vector2(-6950.0, 8460.0)
const SOUTH_CAPE_RADIUS := Vector2(5420.0, 6650.0)
const CAPE_JUNCTION := Vector2(-4224.0, 5376.0)
const CAPE_TOWN := Vector2(-10368.0, 10496.0)

enum Plant { SPRUCE, BROADLEAF, SHRUB, PINE, LARCH }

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

## 霜原大陆（北）：雪峰、冰川谷与南岸平台
const FROST_ISLAND := Vector2(-3200.0, -15000.0)
const FROST_RADIUS := Vector2(7600.0, 5700.0)
const FROST_NORTH_RADIUS := Vector2(11600.0, 11700.0)
const FROST_TILT := -0.20
const FROST_RUNWAY := Vector2(-260.0, -12000.0)
const FROST_ELEV := 100.0

## 东岭岛（东）：石灰岩喀斯特峰林
const EAST_ISLAND := Vector2(15000.0, -4200.0)
const EAST_RADIUS := Vector2(4900.0, 3700.0)
const EAST_TILT := 0.32
const EAST_RUNWAY := Vector2(13400.0, -3100.0)
const EAST_ELEV := 38.0

## 西陲台地（西）：玄武岩阶地
const WEST_ISLAND := Vector2(-15700.0, 2800.0)
const WEST_RADIUS := Vector2(4500.0, 3400.0)
const WEST_TILT := -0.28
const WEST_RUNWAY := Vector2(-19160.0, 3794.0)
const WEST_ELEV := 88.0
const WEST_RUNWAY_ANGLE := PI * 0.5

## 珊瑚环礁（东南）
const ATOLL := Vector2(12200.0, 14300.0)
const ATOLL_RADIUS := 1900.0

## 火峰岛（东北）：带火山口的锥形火山
const VOLCANO := Vector2(18800.0, -13800.0)
const VOLCANO_RADIUS := 2600.0

## 外围三大新大陆机场与明珠跳板岛
const QINGLAN_RUNWAY := Vector2(31500.0, -5200.0)
const QINGLAN_ELEV := 46.0
const NANYU_RUNWAY := Vector2(11500.0, 36200.0)
const NANYU_ELEV := 28.0
const XIYUAN_RUNWAY := Vector2(-36500.0, -14500.0)
const XIYUAN_ELEV := 140.0
const XIYUAN_RUNWAY_ANGLE := PI * 0.5
const PEARL_ISLAND := Vector2(-6800.0, 20600.0)

## 灯塔群：索引 0 为原云崖灯塔，其余分布于外海主要岬角
const LIGHTHOUSES := [
	{"name": "云崖灯塔", "pos": LIGHTHOUSE},
	{"name": "东岬灯塔", "pos": Vector2(29600.0, 6200.0)},
	{"name": "南屿灯塔", "pos": Vector2(-12000.0, 32500.0)},
	{"name": "西岬灯塔", "pos": Vector2(-41300.0, 24400.0)},
]

const BASE_AIRPORTS := [
	{"label": "南岸", "center": RUNWAY_CENTER, "elevation": RUNWAY_ELEV, "angle": 0.0, "color": Color("#6edbcf"), "supply": true},
	{"label": "北岭", "center": NORTH_RUNWAY_CENTER, "elevation": NORTH_RUNWAY_ELEV, "angle": 0.0, "color": Color("#ffaf59"), "supply": true},
	{"label": "碧湾", "center": BAY_RUNWAY, "elevation": BAY_ELEV, "angle": 0.0, "color": Color("#99e88e"), "supply": false},
	{"label": "云崖", "center": CLIFF_RUNWAY, "elevation": CLIFF_ELEV, "angle": CLIFF_RUNWAY_ANGLE, "color": Color("#dfbdff"), "supply": false},
	{"label": "霜港", "center": FROST_RUNWAY, "elevation": FROST_ELEV, "angle": 0.0, "color": Color("#9fd4ff"), "supply": false},
	{"label": "东港", "center": EAST_RUNWAY, "elevation": EAST_ELEV, "angle": 0.0, "color": Color("#ffd27a"), "supply": false},
	{"label": "西隘", "center": WEST_RUNWAY, "elevation": WEST_ELEV, "angle": WEST_RUNWAY_ANGLE, "color": Color("#f08a6c"), "supply": false},
	{"label": "青岚", "center": QINGLAN_RUNWAY, "elevation": QINGLAN_ELEV, "angle": 0.0, "color": Color("#7ee6b8"), "supply": false},
	{"label": "南屿", "center": NANYU_RUNWAY, "elevation": NANYU_ELEV, "angle": 0.0, "color": Color("#ffd966"), "supply": false},
	{"label": "西原", "center": XIYUAN_RUNWAY, "elevation": XIYUAN_ELEV, "angle": XIYUAN_RUNWAY_ANGLE, "color": Color("#ff968a"), "supply": false},
]
const REGIONAL_AIRPORTS := [
	{"label": "雪湾", "center": Vector2(5696, -35360), "elevation": 152.0, "angle": 0.0, "color": Color("#addfff"), "supply": false},
	{"label": "风岬", "center": Vector2(-35712, 18320), "elevation": 282.0, "angle": PI * 0.5, "color": Color("#ffb781"), "supply": false},
	{"label": "霜岚", "center": Vector2(30496, -24736), "elevation": 170.0, "angle": 0.0, "color": Color("#b8e1ff"), "supply": false},
	{"label": "翠湾", "center": Vector2(26880, 34688), "elevation": 110.0, "angle": PI * 0.5, "color": Color("#a7e5b0"), "supply": false},
]

const AIRPORTS := BASE_AIRPORTS + REGIONAL_AIRPORTS

## 港区沿铁路向内陆延伸。yards 的绝对值为厂区距岸米数，正负指铁路两侧。
const PORTS := [
	{"name": "碧湾", "shore": Vector2(13760, 1920), "axis": Vector2.LEFT, "level": 24.0, "palette": "coastal", "blocks": 7, "yards": [-488, 664, -1000]},
	{"name": "玄浦", "shore": Vector2(-27648, 7872), "axis": Vector2.LEFT, "level": 84.0, "palette": "basalt", "blocks": 10, "yards": [488, -488, 808, -880, 1128, -1200, 1448, -1600]},
	{"name": "南洲", "shore": Vector2(14272, 30784), "axis": Vector2.DOWN, "level": 72.0, "palette": "coastal", "blocks": 9, "yards": [500, 824, -1000, 1144, -1320]},
	{"name": "岚海", "shore": Vector2(30784, 8256), "axis": Vector2.UP, "level": 98.0, "palette": "default", "blocks": 8, "yards": [-480, -800, 950, 1270, 1590, -1740]},
]
const RAIL_END := 2944
const CITY_END := 3008
const QUAY_END := 256
const GRADE_END := 2048


static func port_point(port: Dictionary, along: float, across := 0.0) -> Vector2:
	var axis: Vector2 = port.axis
	return port.shore + axis * along - axis.orthogonal() * across


static func port_height(port: Dictionary, along: float) -> float:
	return lerpf(4.0, port.level, clampf((along - QUAY_END) / (GRADE_END - QUAY_END), 0.0, 1.0))

## 桥梁：a、b 是两岸陆地上的锚点，clearance 是桥面高出两端地形的余量；
## style = "suspension" 悬索桥，"girder" 梁桥，"viaduct" 长桥墩栈桥。
const BRIDGES := [
	{"name": "河口大桥", "a": Vector2(150.0, 6200.0), "b": Vector2(650.0, 6200.0), "clearance": 10.0, "style": "girder"},
	{"name": "碧湾大桥", "a": Vector2(6050.0, 2400.0), "b": Vector2(8750.0, 2300.0), "clearance": 26.0, "style": "suspension"},
	{"name": "东海大桥", "a": Vector2(13200.0, 900.0), "b": Vector2(13100.0, -1100.0), "clearance": 24.0, "style": "suspension"},
	{"name": "峡谷大桥", "a": Vector2(1281.0, 0.0), "b": Vector2(2481.0, 0.0), "clearance": 12.0, "style": "suspension"},
	{"name": "霜港大桥", "a": Vector2(2000.0, -7700.0), "b": Vector2(2000.0, -11000.0), "clearance": 26.0, "style": "suspension"},
	{"name": "西海栈桥", "a": Vector2(-7300.0, 2491.0), "b": Vector2(-11700.0, 2891.0), "clearance": 18.0, "style": "viaduct"},
	{"name": "青岚大桥", "a": Vector2(18800.0, -4200.0), "b": Vector2(22000.0, -5000.0), "clearance": 26.0, "style": "suspension"},
	{"name": "青岚湾大桥", "a": Vector2(29200.0, -2000.0), "b": Vector2(30200.0, 3200.0), "clearance": 28.0, "style": "suspension"},
	{"name": "明珠北桥", "a": Vector2(-6700.0, 14500.0), "b": Vector2(-6750.0, 18900.0), "clearance": 26.0, "style": "suspension"},
	{"name": "明珠南桥", "a": Vector2(-6800.0, 22200.0), "b": Vector2(-6800.0, 24600.0), "clearance": 26.0, "style": "suspension"},
	{"name": "南湾大桥", "a": Vector2(19400.0, 35500.0), "b": Vector2(24200.0, 35800.0), "clearance": 24.0, "style": "suspension"},
	{"name": "玄武大桥", "a": Vector2(-19650.0, 2400.0), "b": Vector2(-22200.0, 4100.0), "clearance": 26.0, "style": "suspension"},
	{"name": "西原峡桥", "a": Vector2(-32200.0, -1600.0), "b": Vector2(-33000.0, -7800.0), "clearance": 28.0, "style": "suspension"},
]

## 公路：经停点序列（世界 x/z）。相邻两点若是同一座桥的两端，这一段由桥面代替。
const ROUTES := [
	{"name": "滨海大道", "stops": [
		Vector2(-3500.0, 4890.0), Vector2(150.0, 6200.0), Vector2(650.0, 6200.0),
		Vector2(6050.0, 2400.0), Vector2(8750.0, 2300.0), Vector2(10600.0, 1200.0),
		Vector2(13200.0, 900.0), Vector2(13100.0, -1100.0), Vector2(12920.0, -3152.0),
	]},
	{"name": "北岭公路", "stops": [
		Vector2(-3540.0, -4402.0), Vector2(1281.0, 0.0), Vector2(2481.0, 0.0),
		Vector2(2000.0, -7700.0), Vector2(2000.0, -11000.0), Vector2(-540.0, -12052.0),
	]},
	{"name": "西线公路", "stops": [
		Vector2(-3850.0, 4930.0), CAPE_JUNCTION, Vector2(-7300.0, 2491.0),
		Vector2(-11700.0, 2891.0), Vector2(-19050.0, 3409.0),
	]},
	{"name": "南岬公路", "stops": [
		CAPE_JUNCTION, Vector2(-4096.0, 8704.0), Vector2(-6528.0, 13568.0),
		Vector2(-8512.0, 12736.0), CAPE_TOWN,
	]},
	{"name": "青岚公路", "stops": [
		Vector2(12920.0, -3152.0), Vector2(18800.0, -4200.0), Vector2(22000.0, -5000.0),
		Vector2(31100.0, -5360.0), Vector2(34600.0, -6400.0), Vector2(38900.0, -16200.0),
		Vector2(31800.0, -25000.0),
	]},
	{"name": "东海湾公路", "stops": [
		Vector2(30600.0, -5360.0), Vector2(29200.0, -2000.0), Vector2(30200.0, 3200.0),
		Vector2(30752, 5248), Vector2(32384, 6400), Vector2(37200.0, 7000.0),
	]},
	{"name": "南溟公路", "stops": [
		Vector2(-6528.0, 13568.0), Vector2(-6700.0, 14500.0), Vector2(-6750.0, 18900.0),
		Vector2(-6800.0, 20600.0), Vector2(-6800.0, 22200.0), Vector2(-6800.0, 24600.0),
		Vector2(-3600.0, 32200.0), Vector2(11100.0, 36040.0), Vector2(15584, 35224), Vector2(19400.0, 35500.0),
		Vector2(24200.0, 35800.0), Vector2(28400.0, 36200.0),
	]},
	{"name": "西原北线", "stops": [
		Vector2(-19050.0, 3409.0), Vector2(-18600.0, 1600.0), Vector2(-19650.0, 2400.0),
		Vector2(-22200.0, 4100.0), Vector2(-25200.0, 4200.0), Vector2(-29600.0, 3200.0),
		Vector2(-32200.0, -1600.0), Vector2(-33000.0, -7800.0), Vector2(-36330.0, -14886.0),
		Vector2(-36200.0, -24800.0),
	]},
	{"name": "西原南线", "stops": [
		Vector2(-29600.0, 3200.0), Vector2(-31744, 6016), Vector2(-34200.0, 12800.0),
		Vector2(-34440, 18466), Vector2(-31400.0, 21000.0),
	]},
	{"name": "雪湾公路", "stops": [
		Vector2(2000.0, -36200.0), Vector2(5500.0, -36500.0), Vector2(9500.0, -36800.0),
	]},
	{"name": "雪湾机场路", "stops": [Vector2(5500, -36500), Vector2(5500, -35520)]},
	{"name": "风岬机场路", "stops": [Vector2(-34440, 18466), Vector2(-35552, 18320)]},
	{"name": "霜岚机场路", "stops": [Vector2(31800, -25000), Vector2(30500, -24896)]},
	{"name": "翠湾机场路", "stops": [Vector2(28400, 36200), Vector2(27040, 34688)]},
	{"name": "碧湾港路", "stops": [Vector2(10752, 1952), Vector2(10112, 1920), Vector2(10600, 1200)]},
	{"name": "玄浦港路", "stops": [Vector2(-30656, 7904), Vector2(-31744, 6016)]},
	{"name": "南洲港路", "stops": [Vector2(14304, 33792), Vector2(15584, 35224)]},
]

## 村镇：中心、半径与建筑数量。
const TOWNS := [
	{"name": "南岸镇", "center": Vector2(-3300.0, 4750.0), "radius": 340.0, "count": 140},
	{"name": "河口镇", "center": Vector2(1000.0, 6050.0), "radius": 260.0, "count": 84},
	{"name": "碧湾镇", "center": Vector2(9800.0, 1500.0), "radius": 260.0, "count": 90},
	{"name": "东港镇", "center": Vector2(12700.0, -2750.0), "radius": 300.0, "count": 110},
	{"name": "霜原镇", "center": Vector2(-260.0, -11000.0), "radius": 280.0, "count": 90},
	{"name": "西隘镇", "center": Vector2(-15000.0, 3200.0), "radius": 250.0, "count": 72},
	{"name": "南岬镇", "center": CAPE_TOWN, "radius": 260.0, "count": 82},
	{"name": "渔村", "center": Vector2(12390.0, 14072.0), "radius": 150.0, "count": 22, "on_road": false},
	{"name": "青岚城", "center": Vector2(31500.0, -5620.0), "radius": 360.0, "count": 160, "palette": "coastal"},
	{"name": "岚谷镇", "center": Vector2(34600.0, -6400.0), "radius": 250.0, "count": 76},
	{"name": "霜岚镇", "center": Vector2(31800.0, -25000.0), "radius": 250.0, "count": 68, "palette": "alpine"},
	{"name": "东岬镇", "center": Vector2(32400.0, 6600.0), "radius": 270.0, "count": 92, "palette": "coastal"},
	{"name": "明珠村", "center": Vector2(-6800.0, 20600.0), "radius": 180.0, "count": 32, "palette": "coastal"},
	{"name": "望海镇", "center": Vector2(-3600.0, 32200.0), "radius": 270.0, "count": 88, "palette": "coastal"},
	{"name": "南屿港", "center": Vector2(11500.0, 35780.0), "radius": 350.0, "count": 145, "palette": "coastal"},
	{"name": "翠湾镇", "center": Vector2(28400.0, 36200.0), "radius": 280.0, "count": 96, "palette": "coastal"},
	{"name": "玄武港", "center": Vector2(-25200.0, 4200.0), "radius": 310.0, "count": 115, "palette": "basalt"},
	{"name": "西原镇", "center": Vector2(-36020.0, -14550.0), "radius": 300.0, "count": 105, "palette": "alpine"},
	{"name": "北湾镇", "center": Vector2(-36200.0, -24800.0), "radius": 240.0, "count": 64, "palette": "basalt"},
	{"name": "风岬镇", "center": Vector2(-31400.0, 21000.0), "radius": 260.0, "count": 82, "palette": "basalt"},
	{"name": "雪湾镇", "center": Vector2(5500.0, -36500.0), "radius": 250.0, "count": 70, "palette": "alpine"},
]

## x/z 坐标、半径和最高点，以米计。
const ISLETS := [
	Vector4(8440, -1520, 470, 112), Vector4(9260, -2070, 600, 206), Vector4(10180, -1510, 285, 118),
	Vector4(14240, 3750, 620, 138), Vector4(14930, 3280, 375, 112), Vector4(15140, 4370, 295, 68),
	Vector4(-8270, -5270, 510, 254), Vector4(-9090, -4930, 355, 154),
	Vector4(-14130, -8100, 355, 238), Vector4(-14250, -8760, 260, 177),
	Vector4(LIGHTHOUSE.x, LIGHTHOUSE.y, 280, 56),
	# 新增岛群：北海峡、东南沙洲、西侧礁石、东北火山链
	Vector4(-13200, -13200, 620, 180), Vector4(-12400, -14100, 420, 120), Vector4(-11900, -12600, 300, 70),
	Vector4(5200, -17800, 520, 210), Vector4(6100, -18600, 330, 95),
	Vector4(8200, 12600, 480, 60), Vector4(9400, 14800, 360, 45), Vector4(8600, 16400, 300, 38),
	Vector4(-9800, 11800, 560, 150), Vector4(-10600, 12900, 380, 90),
	Vector4(17800, 6200, 520, 130), Vector4(18600, 7400, 340, 80),
	Vector4(-20500, -5200, 500, 170), Vector4(-21200, -4300, 320, 90),
	# 岛链：把空旷的海面串成有层次的航标
	Vector4(9800, 12900, 420, 70), Vector4(10900, 15700, 300, 45), Vector4(14200, 12600, 380, 55),
	Vector4(-10800, 4200, 520, 140), Vector4(-11700, 5400, 340, 85), Vector4(-10200, 7200, 420, 110),
	Vector4(9500, -11500, 460, 150), Vector4(10900, -12900, 520, 190), Vector4(12900, -9800, 380, 95),
	Vector4(-6200, 10600, 500, 130), Vector4(-5200, 12200, 360, 80), Vector4(-7300, 13400, 430, 105),
	Vector4(20600, 2600, 460, 120), Vector4(21300, -1300, 340, 75), Vector4(15600, -15400, 420, 140),
]

## 外围海域岛礁群（避开 (20000, 20000) 与 (-8500, 4900) 测试海域及机场进近区）
const OUTER_ISLETS := [
	# 东北火山外海岛链
	Vector4(21500, -18800, 520, 185), Vector4(22800, -21400, 400, 130), Vector4(24800, -24200, 560, 195),
	Vector4(20200, -25800, 360, 90), Vector4(26400, -17200, 430, 145), Vector4(17800, -24600, 380, 105),
	Vector4(44800, -19500, 560, 175), Vector4(47200, -15200, 420, 115), Vector4(46400, -8800, 480, 155),
	Vector4(44800, 5800, 520, 165), Vector4(47400, 9400, 390, 98), Vector4(42600, 11800, 470, 135),
	# 东南珊瑚外海（远离 (20000, 20000)）
	Vector4(26400, 13200, 480, 82), Vector4(28800, 15600, 360, 58), Vector4(33200, 18200, 440, 78),
	Vector4(36800, 21800, 500, 88), Vector4(40600, 24600, 400, 68), Vector4(42800, 19400, 540, 115),
	Vector4(15800, 25200, 420, 72), Vector4(18600, 26600, 340, 52), Vector4(5200, 24400, 450, 86),
	Vector4(2600, 26800, 320, 54), Vector4(43200, 31500, 500, 125), Vector4(45800, 36800, 380, 82),
	# 西南与南岬外海
	Vector4(-17800, 15600, 520, 155), Vector4(-19600, 18400, 390, 105), Vector4(-14600, 21800, 440, 115),
	Vector4(-16800, 24200, 340, 78), Vector4(-22400, 21200, 490, 135), Vector4(-24200, 24400, 380, 88),
	Vector4(-17800, 37200, 480, 128), Vector4(-20200, 40800, 360, 80), Vector4(-15200, 46800, 500, 130),
	Vector4(-44200, 16200, 540, 175), Vector4(-46400, 19600, 400, 115), Vector4(-44600, 28600, 520, 160),
	Vector4(-46800, 32400, 380, 102), Vector4(-40800, 36800, 460, 138),
	# 西北与西海峡岛礁
	Vector4(-23800, -9600, 480, 150), Vector4(-22400, -12800, 380, 105), Vector4(-25200, -14800, 430, 132),
	Vector4(-20200, -17800, 520, 170), Vector4(-22600, -21400, 400, 120), Vector4(-19400, -25200, 460, 145),
	Vector4(-47600, -12200, 500, 172), Vector4(-49200, -16600, 390, 122), Vector4(-46800, -24400, 560, 195),
	Vector4(-48400, -29200, 410, 130),
	# 远北冰海与两岛海峡礁石
	Vector4(-14800, -31600, 480, 158), Vector4(-11400, -33200, 380, 112), Vector4(-4600, -32800, 440, 128),
	Vector4(1800, -30800, 460, 138), Vector4(9600, -30400, 530, 165), Vector4(14200, -32600, 390, 108),
	Vector4(19800, -35400, 580, 205), Vector4(22600, -38200, 430, 135), Vector4(-23400, -38200, 500, 162),
	Vector4(11400, -47600, 470, 150), Vector4(-4800, -46400, 430, 132), Vector4(-17600, -46200, 460, 145),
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
var _n_spire := FastNoiseLite.new()
var _mtn_lo := 0.0
var _mtn_hi := 1.0
var _gen_z := 0
var _forest_mask := PackedByteArray()
var _offshore: Dictionary[Rect2, Callable] = {}
var _offshore_items: Array[Dictionary] = []
var _inner_z_lo := 0
var _inner_z_hi := N
var _outer_bands: Array = []
var _outer_regions: Array[Dictionary] = []
var _lut_coast := PackedByteArray()
var _lut_mtn := PackedByteArray()
var _lut_ridge := PackedByteArray()
var _lut_detail := PackedByteArray()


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

	# 喀斯特峰林：一簇簇孤峰
	_n_spire.seed = 71
	_n_spire.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_spire.frequency = 0.0023
	_n_spire.fractal_octaves = 2

	mouth = Vector2(canyon_x(6600.0), 6600.0)
	_calibrate()
	var bay_bounds := Vector2(3710.0, 3460.0)
	var cliff_bounds := Vector2(2570.0, 3140.0)
	_register_offshore(Rect2(BAY_ISLAND - bay_bounds, bay_bounds * 2.0), _bay_height, 0)
	_register_offshore(Rect2(CLIFF_ISLAND - cliff_bounds, cliff_bounds * 2.0), _cliff_height, 1)
	for islet: Vector4 in ISLETS:
		var center := Vector2(islet.x, islet.y)
		var extent := Vector2.ONE * islet.z * 1.34
		var b := Rect2(center - extent, extent * 2.0)
		_offshore[b] = _islet_height.bind(center, islet.z, islet.w)
		_offshore_items.append({"bounds": b, "kind": 2, "center": center, "radius": islet.z, "peak": islet.w})
	_register_offshore(Rect2(SOUTH_CAPE - Vector2(7000.0, 8300.0), Vector2(14000.0, 16600.0)), _south_cape_height, 3)
	_register_offshore(Rect2(-18000.0, -29100.0, 29000.0, 21800.0), _frost_height, 4)
	_register_offshore(Rect2(EAST_ISLAND - EAST_RADIUS * 1.32, EAST_RADIUS * 2.64), _east_height, 5)
	_register_offshore(Rect2(WEST_ISLAND - WEST_RADIUS * 1.32, WEST_RADIUS * 2.64), _west_height, 6)
	_register_offshore(Rect2(ATOLL - Vector2.ONE * ATOLL_RADIUS * 1.45, Vector2.ONE * ATOLL_RADIUS * 2.90), _atoll_height, 7)
	_register_offshore(Rect2(VOLCANO - Vector2.ONE * VOLCANO_RADIUS * 1.22, Vector2.ONE * VOLCANO_RADIUS * 2.44), _volcano_height, 8)
	var z_min := -MAIN_BOUNDS
	var z_max := MAIN_BOUNDS
	for b: Rect2 in _offshore:
		z_min = minf(z_min, b.position.y)
		z_max = maxf(z_max, b.end.y)
	_inner_z_lo = maxi(int(floorf((z_min + HALF) / CELL)), 0)
	_inner_z_hi = mini(ceili((z_max + HALF) / CELL) + 1, N)

	_init_luts()
	_outer_regions = [
		{"id": 0, "rect": Rect2(19500.0, -42000.0, 31000.0, 56000.0)},
		{"id": 1, "rect": Rect2(-18000.0, 23200.0, 61500.0, 26500.0)},
		{"id": 2, "rect": Rect2(-51000.0, -35500.0, 31200.0, 70500.0)},
		{"id": 3, "rect": Rect2(-21500.0, -49500.0, 39500.0, 20000.0)},
		{"id": 4, "rect": Rect2(-10300.0, 17500.0, 7000.0, 6200.0)},
	]


func _init_luts() -> void:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = 103
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.frequency = 0.008
	n.fractal_octaves = 3
	_lut_coast = n.get_seamless_image(LUT_SIZE, LUT_SIZE).get_data()

	n.seed = 207
	n.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	n.frequency = 0.010
	n.fractal_octaves = 3
	n.fractal_gain = 0.45
	_lut_mtn = n.get_seamless_image(LUT_SIZE, LUT_SIZE).get_data()

	n.seed = 311
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.frequency = 0.012
	n.fractal_octaves = 3
	_lut_ridge = n.get_seamless_image(LUT_SIZE, LUT_SIZE).get_data()

	n.seed = 419
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.frequency = 0.024
	n.fractal_octaves = 2
	_lut_detail = n.get_seamless_image(LUT_SIZE, LUT_SIZE).get_data()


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
	var single := PackedFloat32Array([0.0])
	for reg: Dictionary in _outer_regions:
		if (reg.rect as Rect2).has_point(p):
			_eval_outer_span(int(reg.id), z, x, 1, 0.0, _lut_coast, _lut_mtn, _lut_ridge, _lut_detail, single)
			h = maxf(h, single[0])
	for islet: Vector4 in OUTER_ISLETS:
		var reach := islet.z * 1.34
		if absf(x - islet.x) <= reach and absf(z - islet.y) <= reach:
			_eval_islet_span(z, x, 1, 0.0, islet.x, islet.y, islet.z, islet.w, _lut_detail, single)
			h = maxf(h, single[0])
	return h


static func _eval_islet_span(wz: float, x_start: float, count: int, step_x: float, cx: float, cz: float, radius: float, peak: float, lut_d: PackedByteArray, out_h: PackedFloat32Array) -> void:
	const INV_D := 1.0 / 4096.0
	const SCALE_D := LUT_SIZE * INV_D
	const LUT_SCALE := 2.0 / 255.0
	var inv_r := 1.0 / radius
	var qz := (wz - cz) * inv_r * 1.18
	var qz2 := qz * qz
	var top_end := lerpf(0.83, 0.24, smoothstep(135.0, 240.0, peak))
	var fy := wz * SCALE_D
	var fly := floorf(fy)
	var j0 := int(fly) & LUT_MASK
	var ty := fy - fly
	var ra := j0 * LUT_SIZE
	var rb := ((j0 + 1) & LUT_MASK) * LUT_SIZE
	for k in count:
		var wx0 := x_start + k * step_x
		var qx := (wx0 - cx) * inv_r
		var edge_raw := 1.0 - sqrt(qx * qx + qz2)
		if edge_raw < -0.32:
			out_h[k] = -45.0
			continue
		var fx := wx0 * SCALE_D
		var flx := floorf(fx)
		var i0 := int(flx) & LUT_MASK
		var tx := fx - flx
		var i1 := (i0 + 1) & LUT_MASK
		var d_val := lerpf(lerpf(float(lut_d[ra + i0]), float(lut_d[ra + i1]), tx), lerpf(float(lut_d[rb + i0]), float(lut_d[rb + i1]), tx), ty) * LUT_SCALE - 1.0
		var edge := edge_raw + 0.14 * d_val
		var top := smoothstep(0.0, top_end, edge)
		out_h[k] = maxf(-45.0, minf(0.0, edge) * 250.0) + peak * top


static func _eval_outer_span(id: int, wz: float, x_start: float, count: int, step_x: float, lut_c: PackedByteArray, lut_m: PackedByteArray, lut_r: PackedByteArray, lut_d: PackedByteArray, out_h: PackedFloat32Array) -> void:
	const INV_C := 1.0 / 16000.0
	const INV_W := 1.0 / 9200.0
	const INV_M := 1.0 / 18000.0
	const INV_R := 1.0 / 15000.0
	const INV_D := 1.0 / 4096.0
	const SCALE_C := LUT_SIZE * INV_C
	const SCALE_W := LUT_SIZE * INV_W
	const SCALE_W_ROT := 0.7 * SCALE_W
	const SCALE_M := LUT_SIZE * INV_M
	const SCALE_R := LUT_SIZE * INV_R
	const SCALE_D := LUT_SIZE * INV_D
	const LUT_SCALE := 2.0 / 255.0

	# 预先计算各区域椭圆的 sin/cos 与常数，避免在像素循环中调用任何 GDScript 函数
	var fyc := wz * SCALE_C
	var flcy := floorf(fyc)
	var j0c := int(flcy) & LUT_MASK
	var tyc := fyc - flcy
	var rac := j0c * LUT_SIZE
	var rbc := ((j0c + 1) & LUT_MASK) * LUT_SIZE

	var fyd := wz * SCALE_D
	var fldy := floorf(fyd)
	var j0d := int(fldy) & LUT_MASK
	var tyd := fyd - fldy
	var rad := j0d * LUT_SIZE
	var rbd := ((j0d + 1) & LUT_MASK) * LUT_SIZE

	match id:
		0:
			# 青岚大陆（东 & 东北）：石灰岩群峰、青岚湾与北方高寒峡湾
			var c_main := cos(0.24); var s_main := sin(0.24)
			var c_west := cos(-0.06); var s_west := sin(-0.06)
			var c_south := cos(-0.28); var s_south := sin(-0.28)
			var c_isth := cos(-0.15); var s_isth := sin(-0.15)
			var c_north := cos(-0.30); var s_north := sin(-0.30)
			var dz_main := wz + 2500.0
			var dz_west := wz + 5200.0
			var dz_south := wz - 5200.0
			var dz_isth := wz + 15800.0
			var dz_north := wz + 29500.0
			var b1_z := (wz - 800.0) / 2600.0; var b1_z2 := b1_z * b1_z
			var b2_z := (wz + 27000.0) / 2400.0; var b2_z2 := b2_z * b2_z
			var b3_z := (wz + 35800.0) / 3600.0; var b3_z2 := b3_z * b3_z
			var b4_z := (wz + 2200.0) / 3200.0; var b4_z2 := b4_z * b4_z
			var sp_z := (wz + 3000.0) / 9200.0; var sp_z2 := sp_z * sp_z
			var nm_z := (wz + 29500.0) / 6000.0; var nm_z2 := nm_z * nm_z
			var sm_z := (wz - 5600.0) / 2600.0; var sm_z2 := sm_z * sm_z
			var vs_z := (wz - 5600.0) / 3800.0; var vs_z2 := vs_z * vs_z
			var va_z := (wz + 6200.0) / 2800.0; var va_z2 := va_z * va_z
			var vn_z := (wz + 25000.0) / 2600.0; var vn_z2 := vn_z * vn_z
			var rw_sz := wz - QINGLAN_RUNWAY.y
			for k in count:
				var wx0 := x_start + k * step_x
				var dx := wx0 - 36200.0
				var qx := (dx * c_main - dz_main * s_main) / 9600.0
				var qz := (dx * s_main + dz_main * c_main) / 8400.0
				var e_main := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 - 25400.0
				qx = (dx * c_west - dz_west * s_west) / 4600.0
				qz = (dx * s_west + dz_west * c_west) / 2400.0
				var e_west := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 - 33500.0
				qx = (dx * c_south - dz_south * s_south) / 5700.0
				qz = (dx * s_south + dz_south * c_south) / 3800.0
				var e_south := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 - 38600.0
				qx = (dx * c_isth - dz_isth * s_isth) / 3800.0
				qz = (dx * s_isth + dz_isth * c_isth) / 7200.0
				var e_isth := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 - 33500.0
				qx = (dx * c_north - dz_north * s_north) / 8100.0
				qz = (dx * s_north + dz_north * c_north) / 6600.0
				var e_north := 1.0 - sqrt(qx * qx + qz * qz)

				var sm := maxf(0.28 - absf(e_main - e_west), 0.0) / 0.28
				var edge_raw := maxf(e_main, e_west) + sm * sm * 0.07
				sm = maxf(0.22 - absf(edge_raw - e_south), 0.0) / 0.22
				edge_raw = maxf(edge_raw, e_south) + sm * sm * 0.055
				sm = maxf(0.26 - absf(edge_raw - e_isth), 0.0) / 0.26
				edge_raw = maxf(edge_raw, e_isth) + sm * sm * 0.065
				sm = maxf(0.26 - absf(edge_raw - e_north), 0.0) / 0.26
				edge_raw = maxf(edge_raw, e_north) + sm * sm * 0.065
				if edge_raw < -0.38:
					out_h[k] = -45.0
					continue

				var fxc := wx0 * SCALE_C
				var flcx := floorf(fxc)
				var i0c := int(flcx) & LUT_MASK
				var txc := fxc - flcx
				var i1c := (i0c + 1) & LUT_MASK
				var c_val := lerpf(lerpf(float(lut_c[rac + i0c]), float(lut_c[rac + i1c]), txc), lerpf(float(lut_c[rbc + i0c]), float(lut_c[rbc + i1c]), txc), tyc) * LUT_SCALE - 1.0

				var fxw := (wx0 - wz) * SCALE_W_ROT
				var fyw := (wx0 + wz) * SCALE_W_ROT
				var flwx := floorf(fxw); var flwy := floorf(fyw)
				var i0w := int(flwx) & LUT_MASK; var j0w := int(flwy) & LUT_MASK
				var txw := fxw - flwx; var tyw := fyw - flwy
				var raw := j0w * LUT_SIZE; var rbw := ((j0w + 1) & LUT_MASK) * LUT_SIZE; var i1w := (i0w + 1) & LUT_MASK
				var w_val := lerpf(lerpf(float(lut_r[raw + i0w]), float(lut_r[raw + i1w]), txw), lerpf(float(lut_r[rbw + i0w]), float(lut_r[rbw + i1w]), txw), tyw) * LUT_SCALE - 1.0

				var bx := (wx0 - 29500.0) / 4800.0
				var edge_mid := edge_raw + 0.16 * c_val + 0.13 * w_val - 0.50 * smoothstep(1.0, 0.0, sqrt(bx * bx + b1_z2))
				bx = (wx0 - 27200.0) / 4200.0
				edge_mid -= 0.44 * smoothstep(1.0, 0.0, sqrt(bx * bx + b2_z2))
				bx = (wx0 - 34800.0) / 2800.0
				edge_mid -= 0.40 * smoothstep(1.0, 0.0, sqrt(bx * bx + b3_z2))
				bx = (wx0 - 43200.0) / 3800.0
				edge_mid -= 0.42 * smoothstep(1.0, 0.0, sqrt(bx * bx + b4_z2))
				if edge_mid < -0.18:
					out_h[k] = maxf(-45.0, edge_mid * 430.0)
					continue

				var fxd := wx0 * SCALE_D
				var fldx := floorf(fxd)
				var i0d := int(fldx) & LUT_MASK
				var txd := fxd - fldx
				var i1d := (i0d + 1) & LUT_MASK
				var d_val := lerpf(lerpf(float(lut_d[rad + i0d]), float(lut_d[rad + i1d]), txd), lerpf(float(lut_d[rbd + i0d]), float(lut_d[rbd + i1d]), txd), tyd) * LUT_SCALE - 1.0
				var edge := edge_mid + 0.045 * d_val
				if edge < -0.10:
					out_h[k] = maxf(-45.0, edge * 430.0)
					continue

				var wx := wx0 + c_val * 650.0
				var wz_w := wz + w_val * 650.0
				var fxm := wx * SCALE_M; var fym := wz_w * SCALE_M
				var flmx := floorf(fxm); var flmy := floorf(fym)
				var i0m := int(flmx) & LUT_MASK; var j0m := int(flmy) & LUT_MASK
				var txm := fxm - flmx; var tym := fym - flmy
				var ram := j0m * LUT_SIZE; var rbm := ((j0m + 1) & LUT_MASK) * LUT_SIZE; var i1m := (i0m + 1) & LUT_MASK
				var m_val := lerpf(lerpf(float(lut_m[ram + i0m]), float(lut_m[ram + i1m]), txm), lerpf(float(lut_m[rbm + i0m]), float(lut_m[rbm + i1m]), txm), tym) * LUT_SCALE - 1.0

				var fxr := wx * SCALE_R; var fyr := wz_w * SCALE_R
				var flrx := floorf(fxr); var flry := floorf(fyr)
				var i0r := int(flrx) & LUT_MASK; var j0r := int(flry) & LUT_MASK
				var txr := fxr - flrx; var tyr := fyr - flry
				var rar := j0r * LUT_SIZE; var rbr := ((j0r + 1) & LUT_MASK) * LUT_SIZE; var i1r := (i0r + 1) & LUT_MASK
				var r_val := lerpf(lerpf(float(lut_r[rar + i0r]), float(lut_r[rar + i1r]), txr), lerpf(float(lut_r[rbr + i0r]), float(lut_r[rbr + i1r]), txr), tyr) * LUT_SCALE - 1.0

				var mtn := clampf(m_val * 0.5 + 0.5, 0.0, 1.0)
				mtn = 0.65 * mtn * sqrt(mtn) + 0.35 * (r_val * 0.5 + 0.5)
				var upland := smoothstep(-0.35, 0.45, r_val)
				var upper := smoothstep(0.0, 0.22, edge)
				var hx := (wx0 - 38800.0) / 6500.0
				var spine := smoothstep(1.0, 0.0, sqrt(hx * hx + sp_z2))
				hx = (wx0 - 34800.0) / 6500.0
				var north_mtn := smoothstep(1.0, 0.0, sqrt(hx * hx + nm_z2))
				hx = (wx0 - 35400.0) / 3400.0
				var south_mtn := smoothstep(1.0, 0.0, sqrt(hx * hx + sm_z2))
				hx = (wx0 - 34200.0) / 4800.0
				var valley := 1.0 - 0.72 * smoothstep(1.0, 0.0, sqrt(hx * hx + va_z2))
				hx = (wx0 - 31800.0) / 3800.0
				valley *= 1.0 - 0.72 * smoothstep(1.0, 0.0, sqrt(hx * hx + vn_z2))
				hx = (wx0 - 32400.0) / 4600.0
				valley *= 1.0 - 0.78 * smoothstep(1.0, 0.0, sqrt(hx * hx + vs_z2))
				var peaks := (spine * 1100.0 + north_mtn * 1180.0 + south_mtn * 340.0) * (0.35 + 0.65 * mtn) * valley
				var hills := (140.0 + 320.0 * upland) * mtn * valley
				var h := minf(edge, 0.14) * 320.0 + (34.0 + peaks + hills + 22.0 * d_val) * upper
				var sx := wx0 - QINGLAN_RUNWAY.x
				var beyond := maxf(absf(sx) - RUNWAY_LENGTH * 0.5, 0.0)
				var apron_d := sqrt(beyond * beyond + rw_sz * rw_sz)
				h = lerpf(h, QINGLAN_ELEV, smoothstep(660.0, 210.0, apron_d))
				var rw_vw := 88.0 + beyond * 0.08
				var v_blend := smoothstep(rw_vw + 440.0, rw_vw, absf(rw_sz)) * smoothstep(2100.0, 1550.0, beyond)
				out_h[k] = lerpf(h, minf(h, QINGLAN_ELEV + beyond * 0.025), v_blend)
		1:
			# 南屿大陆（南 & 东南）：阳光海湾、南岭双峰与翠湾半岛
			if wz <= 23200.0:
				for k in count:
					out_h[k] = -45.0
				return
			var c_wp := cos(-0.24); var s_wp := sin(-0.24)
			var c_cm := cos(0.10); var s_cm := sin(0.10)
			var c_ep := cos(0.16); var s_ep := sin(0.16)
			var dz_wp := wz - 35500.0
			var dz_nn := wz - 27600.0
			var dz_cm := wz - 38000.0
			var dz_ep := wz - 37600.0
			var b1_z := (wz - 29400.0) / 2800.0; var b1_z2 := b1_z * b1_z
			var b2_z := (wz - 35500.0) / 5200.0; var b2_z2 := b2_z * b2_z
			var b3_z := (wz - 43800.0) / 2800.0; var b3_z2 := b3_z * b3_z
			var b4_z := (wz - 45800.0) / 2800.0; var b4_z2 := b4_z * b4_z
			var b5_z := (wz - 39800.0) / 3200.0; var b5_z2 := b5_z * b5_z
			var b6_z := (wz - 44200.0) / 2600.0; var b6_z2 := b6_z * b6_z
			var tw_z := (wz - 42500.0) / 4200.0; var tw_z2 := tw_z * tw_z
			var te_z := (wz - 42200.0) / 4000.0; var te_z2 := te_z * te_z
			var wh_z := (wz - 37800.0) / 4400.0; var wh_z2 := wh_z * wh_z
			var eh_z := (wz - 39600.0) / 3800.0; var eh_z2 := eh_z * eh_z
			var plain_fade := smoothstep(33500.0, 39500.0, wz)
			var north_blend := smoothstep(23200.0, 24200.0, wz)
			var rw_sz := wz - NANYU_RUNWAY.y
			for k in count:
				var wx0 := x_start + k * step_x
				var dx := wx0 + 6000.0
				var qx := (dx * c_wp - dz_wp * s_wp) / 8000.0
				var qz := (dx * s_wp + dz_wp * c_wp) / 6200.0
				var e_wp := 1.0 - sqrt(qx * qx + qz * qz)
				qx = (wx0 + 6800.0) / 2900.0
				qz = dz_nn / 3800.0
				var e_nn := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 - 11000.0
				qx = (dx * c_cm - dz_cm * s_cm) / 10600.0
				qz = (dx * s_cm + dz_cm * c_cm) / 6800.0
				var e_cm := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 - 31200.0
				qx = (dx * c_ep - dz_ep * s_ep) / 8200.0
				qz = (dx * s_ep + dz_ep * c_ep) / 6600.0
				var e_ep := 1.0 - sqrt(qx * qx + qz * qz)

				var sm := maxf(0.24 - absf(e_wp - e_nn), 0.0) / 0.24
				var edge_raw := maxf(e_wp, e_nn) + sm * sm * 0.06
				sm = maxf(0.32 - absf(edge_raw - e_cm), 0.0) / 0.32
				edge_raw = maxf(edge_raw, e_cm) + sm * sm * 0.09
				sm = maxf(0.14 - absf(edge_raw - e_ep), 0.0) / 0.14
				edge_raw = maxf(edge_raw, e_ep) + sm * sm * 0.035
				if edge_raw < -0.38:
					out_h[k] = -45.0
					continue

				var fxc := wx0 * SCALE_C
				var flcx := floorf(fxc)
				var i0c := int(flcx) & LUT_MASK
				var txc := fxc - flcx
				var i1c := (i0c + 1) & LUT_MASK
				var c_val := lerpf(lerpf(float(lut_c[rac + i0c]), float(lut_c[rac + i1c]), txc), lerpf(float(lut_c[rbc + i0c]), float(lut_c[rbc + i1c]), txc), tyc) * LUT_SCALE - 1.0

				var fxw := (wx0 - wz) * SCALE_W_ROT
				var fyw := (wx0 + wz) * SCALE_W_ROT
				var flwx := floorf(fxw); var flwy := floorf(fyw)
				var i0w := int(flwx) & LUT_MASK; var j0w := int(flwy) & LUT_MASK
				var txw := fxw - flwx; var tyw := fyw - flwy
				var raw := j0w * LUT_SIZE; var rbw := ((j0w + 1) & LUT_MASK) * LUT_SIZE; var i1w := (i0w + 1) & LUT_MASK
				var w_val := lerpf(lerpf(float(lut_r[raw + i0w]), float(lut_r[raw + i1w]), txw), lerpf(float(lut_r[rbw + i0w]), float(lut_r[rbw + i1w]), txw), tyw) * LUT_SCALE - 1.0

				var bx := (wx0 - 10800.0) / 5200.0
				var edge_mid := edge_raw + 0.16 * c_val + 0.13 * w_val - 0.46 * smoothstep(1.0, 0.0, sqrt(bx * bx + b1_z2))
				bx = (wx0 - 21600.0) / 2400.0
				edge_mid -= 0.75 * smoothstep(1.0, 0.0, sqrt(bx * bx + b2_z2))
				bx = (wx0 - 34200.0) / 4400.0
				edge_mid -= 0.38 * smoothstep(1.0, 0.0, sqrt(bx * bx + b3_z2))
				bx = (wx0 - 10500.0) / 4800.0
				edge_mid -= 0.45 * smoothstep(1.0, 0.0, sqrt(bx * bx + b4_z2))
				bx = (wx0 + 11800.0) / 3600.0
				edge_mid -= 0.42 * smoothstep(1.0, 0.0, sqrt(bx * bx + b5_z2))
				bx = (wx0 - 33800.0) / 4200.0
				edge_mid -= 0.36 * smoothstep(1.0, 0.0, sqrt(bx * bx + b6_z2))
				if edge_mid < -0.18:
					out_h[k] = maxf(-45.0, edge_mid * 360.0)
					continue

				var fxd := wx0 * SCALE_D
				var fldx := floorf(fxd)
				var i0d := int(fldx) & LUT_MASK
				var txd := fxd - fldx
				var i1d := (i0d + 1) & LUT_MASK
				var d_val := lerpf(lerpf(float(lut_d[rad + i0d]), float(lut_d[rad + i1d]), txd), lerpf(float(lut_d[rbd + i0d]), float(lut_d[rbd + i1d]), txd), tyd) * LUT_SCALE - 1.0
				var edge := edge_mid + 0.045 * d_val
				if edge < -0.12:
					out_h[k] = maxf(-45.0, edge * 360.0)
					continue

				var wx := wx0 + c_val * 650.0
				var wz_w := wz + w_val * 650.0
				var fxm := wx * SCALE_M; var fym := wz_w * SCALE_M
				var flmx := floorf(fxm); var flmy := floorf(fym)
				var i0m := int(flmx) & LUT_MASK; var j0m := int(flmy) & LUT_MASK
				var txm := fxm - flmx; var tym := fym - flmy
				var ram := j0m * LUT_SIZE; var rbm := ((j0m + 1) & LUT_MASK) * LUT_SIZE; var i1m := (i0m + 1) & LUT_MASK
				var m_val := lerpf(lerpf(float(lut_m[ram + i0m]), float(lut_m[ram + i1m]), txm), lerpf(float(lut_m[rbm + i0m]), float(lut_m[rbm + i1m]), txm), tym) * LUT_SCALE - 1.0

				var fxr := wx * SCALE_R; var fyr := wz_w * SCALE_R
				var flrx := floorf(fxr); var flry := floorf(fyr)
				var i0r := int(flrx) & LUT_MASK; var j0r := int(flry) & LUT_MASK
				var txr := fxr - flrx; var tyr := fyr - flry
				var rar := j0r * LUT_SIZE; var rbr := ((j0r + 1) & LUT_MASK) * LUT_SIZE; var i1r := (i0r + 1) & LUT_MASK
				var r_val := lerpf(lerpf(float(lut_r[rar + i0r]), float(lut_r[rar + i1r]), txr), lerpf(float(lut_r[rbr + i0r]), float(lut_r[rbr + i1r]), txr), tyr) * LUT_SCALE - 1.0

				var mtn := clampf(m_val * 0.5 + 0.5, 0.0, 1.0)
				mtn = 0.65 * mtn * sqrt(mtn) + 0.35 * (r_val * 0.5 + 0.5)
				var upland := smoothstep(-0.35, 0.45, r_val)
				var upper := smoothstep(0.0, 0.20, edge)
				var hx := (wx0 - 8200.0) / 5200.0
				var twin_w := smoothstep(1.0, 0.0, sqrt(hx * hx + tw_z2))
				hx = (wx0 - 15600.0) / 5200.0
				var twin_e := smoothstep(1.0, 0.0, sqrt(hx * hx + te_z2))
				hx = (wx0 + 9400.0) / 4800.0
				var west_h := smoothstep(1.0, 0.0, sqrt(hx * hx + wh_z2))
				hx = (wx0 - 34200.0) / 4600.0
				var east_h := smoothstep(1.0, 0.0, sqrt(hx * hx + eh_z2))
				var peaks := (twin_w * 1020.0 + twin_e * 1080.0 + west_h * 620.0 + east_h * 580.0) * (0.35 + 0.65 * mtn) * (0.25 + 0.75 * plain_fade)
				var hills := (90.0 + 230.0 * upland) * mtn * (0.35 + 0.65 * plain_fade)
				var h := minf(edge, 0.14) * 280.0 + (26.0 + peaks + hills + 18.0 * d_val) * upper
				h = lerpf(-45.0, h, north_blend)
				var sx := wx0 - NANYU_RUNWAY.x
				var beyond := maxf(absf(sx) - RUNWAY_LENGTH * 0.5, 0.0)
				var apron_d := sqrt(beyond * beyond + rw_sz * rw_sz)
				h = lerpf(h, NANYU_ELEV, smoothstep(640.0, 200.0, apron_d))
				var rw_vw := 88.0 + beyond * 0.08
				var v_blend := smoothstep(rw_vw + 440.0, rw_vw, absf(rw_sz)) * smoothstep(2100.0, 1550.0, beyond)
				out_h[k] = lerpf(h, minf(h, NANYU_ELEV + beyond * 0.025), v_blend)
		2:
			# 西原大陆（西 & 西北 & 西南）：玄武岩阶地、西原冰川谷与风岬高地
			var c_mid := cos(-0.22); var s_mid := sin(-0.22)
			var c_ec := cos(0.08); var s_ec := sin(0.08)
			var c_nw := cos(0.20); var s_nw := sin(0.20)
			var c_sn := cos(-0.05); var s_sn := sin(-0.05)
			var c_sc := cos(0.26); var s_sc := sin(0.26)
			var dz_mid := wz - 4200.0
			var dz_ec := wz - 4200.0
			var dz_nw := wz + 17500.0
			var dz_sn := wz - 13800.0
			var dz_sc := wz - 23200.0
			var b1_z := (wz + 4800.0) / 2500.0; var b1_z2 := b1_z * b1_z
			var b2_z := (wz + 24500.0) / 3200.0; var b2_z2 := b2_z * b2_z
			var b3_z := (wz - 14500.0) / 3000.0; var b3_z2 := b3_z * b3_z
			var nwe_z := (wz + 16500.0) / 8800.0; var nwe_z2 := nwe_z * nwe_z
			var nww_z := (wz + 17200.0) / 9600.0; var nww_z2 := nww_z * nww_z
			var swh_z := (wz - 24200.0) / 4600.0; var swh_z2 := swh_z * swh_z
			var plat_z := smoothstep(-7500.0, -1500.0, wz) * smoothstep(12500.0, 6800.0, wz)
			var nw_peak_fade := smoothstep(-9500.0, -2500.0, wz)
			var rw_sx := wz - XIYUAN_RUNWAY.y
			var rw_beyond := maxf(absf(rw_sx) - RUNWAY_LENGTH * 0.5, 0.0)
			var rw_vw := 88.0 + rw_beyond * 0.08
			for k in count:
				var wx0 := x_start + k * step_x
				var dx := wx0 + 34800.0
				var qx := (dx * c_mid - dz_mid * s_mid) / 8200.0
				var qz := (dx * s_mid + dz_mid * c_mid) / 6900.0
				var e_mid := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 + 25800.0
				qx = (dx * c_ec - dz_ec * s_ec) / 4600.0
				qz = (dx * s_ec + dz_ec * c_ec) / 2500.0
				var e_ec := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 + 36800.0
				qx = (dx * c_nw - dz_nw * s_nw) / 9400.0
				qz = (dx * s_nw + dz_nw * c_nw) / 11400.0
				var e_nw := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 + 36200.0
				qx = (dx * c_sn - dz_sn * s_sn) / 3900.0
				qz = (dx * s_sn + dz_sn * c_sn) / 5000.0
				var e_sn := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 + 34800.0
				qx = (dx * c_sc - dz_sc * s_sc) / 7800.0
				qz = (dx * s_sc + dz_sc * c_sc) / 7400.0
				var e_sc := 1.0 - sqrt(qx * qx + qz * qz)

				var sm := maxf(0.25 - absf(e_mid - e_ec), 0.0) / 0.25
				var edge_raw := maxf(e_mid, e_ec) + sm * sm * 0.0625
				sm = maxf(0.20 - absf(edge_raw - e_nw), 0.0) / 0.20
				edge_raw = maxf(edge_raw, e_nw) + sm * sm * 0.05
				sm = maxf(0.24 - absf(edge_raw - e_sn), 0.0) / 0.24
				edge_raw = maxf(edge_raw, e_sn) + sm * sm * 0.06
				sm = maxf(0.25 - absf(edge_raw - e_sc), 0.0) / 0.25
				edge_raw = maxf(edge_raw, e_sc) + sm * sm * 0.0625
				if edge_raw < -0.38:
					out_h[k] = -45.0
					continue

				var fxc := wx0 * SCALE_C
				var flcx := floorf(fxc)
				var i0c := int(flcx) & LUT_MASK
				var txc := fxc - flcx
				var i1c := (i0c + 1) & LUT_MASK
				var c_val := lerpf(lerpf(float(lut_c[rac + i0c]), float(lut_c[rac + i1c]), txc), lerpf(float(lut_c[rbc + i0c]), float(lut_c[rbc + i1c]), txc), tyc) * LUT_SCALE - 1.0

				var fxw := (wx0 - wz) * SCALE_W_ROT
				var fyw := (wx0 + wz) * SCALE_W_ROT
				var flwx := floorf(fxw); var flwy := floorf(fyw)
				var i0w := int(flwx) & LUT_MASK; var j0w := int(flwy) & LUT_MASK
				var txw := fxw - flwx; var tyw := fyw - flwy
				var raw := j0w * LUT_SIZE; var rbw := ((j0w + 1) & LUT_MASK) * LUT_SIZE; var i1w := (i0w + 1) & LUT_MASK
				var w_val := lerpf(lerpf(float(lut_r[raw + i0w]), float(lut_r[raw + i1w]), txw), lerpf(float(lut_r[rbw + i0w]), float(lut_r[rbw + i1w]), txw), tyw) * LUT_SCALE - 1.0

				var bx := (wx0 + 30200.0) / 6500.0
				var edge_mid := edge_raw + 0.16 * c_val + 0.13 * w_val - 0.75 * smoothstep(1.0, 0.0, sqrt(bx * bx + b1_z2))
				bx = (wx0 + 44200.0) / 4200.0
				edge_mid -= 0.44 * smoothstep(1.0, 0.0, sqrt(bx * bx + b2_z2))
				bx = (wx0 + 42200.0) / 4600.0
				edge_mid -= 0.38 * smoothstep(1.0, 0.0, sqrt(bx * bx + b3_z2))
				if edge_mid < -0.18:
					out_h[k] = maxf(-45.0, edge_mid * 430.0)
					continue

				var fxd := wx0 * SCALE_D
				var fldx := floorf(fxd)
				var i0d := int(fldx) & LUT_MASK
				var txd := fxd - fldx
				var i1d := (i0d + 1) & LUT_MASK
				var d_val := lerpf(lerpf(float(lut_d[rad + i0d]), float(lut_d[rad + i1d]), txd), lerpf(float(lut_d[rbd + i0d]), float(lut_d[rbd + i1d]), txd), tyd) * LUT_SCALE - 1.0
				var edge := edge_mid + 0.045 * d_val
				if edge < -0.10:
					out_h[k] = maxf(-45.0, edge * 430.0)
					continue

				var wx := wx0 + c_val * 650.0
				var wz_w := wz + w_val * 650.0
				var fxm := wx * SCALE_M; var fym := wz_w * SCALE_M
				var flmx := floorf(fxm); var flmy := floorf(fym)
				var i0m := int(flmx) & LUT_MASK; var j0m := int(flmy) & LUT_MASK
				var txm := fxm - flmx; var tym := fym - flmy
				var ram := j0m * LUT_SIZE; var rbm := ((j0m + 1) & LUT_MASK) * LUT_SIZE; var i1m := (i0m + 1) & LUT_MASK
				var m_val := lerpf(lerpf(float(lut_m[ram + i0m]), float(lut_m[ram + i1m]), txm), lerpf(float(lut_m[rbm + i0m]), float(lut_m[rbm + i1m]), txm), tym) * LUT_SCALE - 1.0

				var fxr := wx * SCALE_R; var fyr := wz_w * SCALE_R
				var flrx := floorf(fxr); var flry := floorf(fyr)
				var i0r := int(flrx) & LUT_MASK; var j0r := int(flry) & LUT_MASK
				var txr := fxr - flrx; var tyr := fyr - flry
				var rar := j0r * LUT_SIZE; var rbr := ((j0r + 1) & LUT_MASK) * LUT_SIZE; var i1r := (i0r + 1) & LUT_MASK
				var r_val := lerpf(lerpf(float(lut_r[rar + i0r]), float(lut_r[rar + i1r]), txr), lerpf(float(lut_r[rbr + i0r]), float(lut_r[rbr + i1r]), txr), tyr) * LUT_SCALE - 1.0

				var mtn := clampf(m_val * 0.5 + 0.5, 0.0, 1.0)
				mtn = 0.65 * mtn * sqrt(mtn) + 0.35 * (r_val * 0.5 + 0.5)
				var upland := smoothstep(-0.35, 0.45, r_val)
				var upper := smoothstep(0.0, 0.18, edge)
				var wall := edge + 0.04 * d_val
				var mesa := 195.0 * smoothstep(0.28, 0.42, wall) + 185.0 * smoothstep(0.52, 0.66, wall)
				var plat_mask := plat_z * smoothstep(-32200.0, -35600.0, wx0)
				var east_ramp := smoothstep(-21400.0, -28200.0, wx0) * lerpf(1.0, 0.35, smoothstep(-27000.0, -30500.0, wx0) * smoothstep(-33800.0, -31000.0, wx0) * plat_z)
				var hx := (wx0 + 30200.0) / 4800.0
				var nw_east := smoothstep(1.0, 0.0, sqrt(hx * hx + nwe_z2))
				hx = (wx0 + 42800.0) / 5400.0
				var nw_west := smoothstep(1.0, 0.0, sqrt(hx * hx + nww_z2))
				hx = (wx0 + 38200.0) / 4800.0
				var sw_high := smoothstep(1.0, 0.0, sqrt(hx * hx + swh_z2))
				var peaks := (nw_east * 1150.0 + nw_west * 1240.0 + sw_high * 520.0) * (0.38 + 0.62 * mtn)
				var valley_cut := smoothstep(1400.0, 4800.0, absf(wx0 + 36500.0))
				var h := minf(edge, 0.14) * 260.0 + (28.0 + mesa * plat_mask + peaks * lerpf(valley_cut, 1.0, nw_peak_fade) + (110.0 + 210.0 * upland) * mtn * east_ramp + 20.0 * d_val) * upper
				var sz := -(wx0 - XIYUAN_RUNWAY.x)
				var apron_d := sqrt(rw_beyond * rw_beyond + sz * sz)
				h = lerpf(h, XIYUAN_ELEV, smoothstep(640.0, 210.0, apron_d))
				var v_blend := smoothstep(rw_vw + 440.0, rw_vw, absf(sz)) * smoothstep(2100.0, 1550.0, rw_beyond)
				out_h[k] = lerpf(h, minf(h, XIYUAN_ELEV + rw_beyond * 0.025), v_blend)
		3:
			# 北溟雪岛（远北）：雪岭岛与冰崖岛
			var c_se := cos(-0.24); var s_se := sin(-0.24)
			var c_iw := cos(0.32); var s_iw := sin(0.32)
			var dz_se := wz + 39500.0
			var dz_iw := wz + 39800.0
			var b1_z := (wz + 33400.0) / 2200.0; var b1_z2 := b1_z * b1_z
			var b2_z := (wz + 45200.0) / 2600.0; var b2_z2 := b2_z * b2_z
			var b3_z := (wz + 43200.0) / 2400.0; var b3_z2 := b3_z * b3_z
			var p1_z := (wz + 40500.0) / 4400.0; var p1_z2 := p1_z * p1_z
			var p2_z := (wz + 39000.0) / 4200.0; var p2_z2 := p2_z * p2_z
			var pw_z := (wz + 39800.0) / 3400.0; var pw_z2 := pw_z * pw_z
			var va_z := (wz + 36500.0) / 2200.0; var va_z2 := va_z * va_z
			for k in count:
				var wx0 := x_start + k * step_x
				var dx := wx0 - 5500.0
				var qx := (dx * c_se - dz_se * s_se) / 8300.0
				var qz := (dx * s_se + dz_se * c_se) / 6300.0
				var e_se := 1.0 - sqrt(qx * qx + qz * qz)
				dx = wx0 + 13500.0
				qx = (dx * c_iw - dz_iw * s_iw) / 5000.0
				qz = (dx * s_iw + dz_iw * c_iw) / 4100.0
				var e_iw := 1.0 - sqrt(qx * qx + qz * qz)
				var edge_raw := maxf(e_se, e_iw)
				if edge_raw < -0.38:
					out_h[k] = -45.0
					continue

				var fxc := wx0 * SCALE_C
				var flcx := floorf(fxc)
				var i0c := int(flcx) & LUT_MASK
				var txc := fxc - flcx
				var i1c := (i0c + 1) & LUT_MASK
				var c_val := lerpf(lerpf(float(lut_c[rac + i0c]), float(lut_c[rac + i1c]), txc), lerpf(float(lut_c[rbc + i0c]), float(lut_c[rbc + i1c]), txc), tyc) * LUT_SCALE - 1.0

				var fxw := (wx0 - wz) * SCALE_W_ROT
				var fyw := (wx0 + wz) * SCALE_W_ROT
				var flwx := floorf(fxw); var flwy := floorf(fyw)
				var i0w := int(flwx) & LUT_MASK; var j0w := int(flwy) & LUT_MASK
				var txw := fxw - flwx; var tyw := fyw - flwy
				var raw := j0w * LUT_SIZE; var rbw := ((j0w + 1) & LUT_MASK) * LUT_SIZE; var i1w := (i0w + 1) & LUT_MASK
				var w_val := lerpf(lerpf(float(lut_r[raw + i0w]), float(lut_r[raw + i1w]), txw), lerpf(float(lut_r[rbw + i0w]), float(lut_r[rbw + i1w]), txw), tyw) * LUT_SCALE - 1.0

				var bx := (wx0 - 5500.0) / 3200.0
				var edge_mid := edge_raw + 0.16 * c_val + 0.13 * w_val - 0.46 * smoothstep(1.0, 0.0, sqrt(bx * bx + b1_z2))
				bx = (wx0 - 8200.0) / 3000.0
				edge_mid -= 0.42 * smoothstep(1.0, 0.0, sqrt(bx * bx + b2_z2))
				bx = (wx0 + 15200.0) / 2600.0
				edge_mid -= 0.42 * smoothstep(1.0, 0.0, sqrt(bx * bx + b3_z2))
				if edge_mid < -0.18:
					out_h[k] = maxf(-45.0, edge_mid * 430.0)
					continue

				var fxd := wx0 * SCALE_D
				var fldx := floorf(fxd)
				var i0d := int(fldx) & LUT_MASK
				var txd := fxd - fldx
				var i1d := (i0d + 1) & LUT_MASK
				var d_val := lerpf(lerpf(float(lut_d[rad + i0d]), float(lut_d[rad + i1d]), txd), lerpf(float(lut_d[rbd + i0d]), float(lut_d[rbd + i1d]), txd), tyd) * LUT_SCALE - 1.0
				var edge := edge_mid + 0.045 * d_val
				if edge < -0.10:
					out_h[k] = maxf(-45.0, edge * 430.0)
					continue

				var wx := wx0 + c_val * 650.0
				var wz_w := wz + w_val * 650.0
				var fxm := wx * SCALE_M; var fym := wz_w * SCALE_M
				var flmx := floorf(fxm); var flmy := floorf(fym)
				var i0m := int(flmx) & LUT_MASK; var j0m := int(flmy) & LUT_MASK
				var txm := fxm - flmx; var tym := fym - flmy
				var ram := j0m * LUT_SIZE; var rbm := ((j0m + 1) & LUT_MASK) * LUT_SIZE; var i1m := (i0m + 1) & LUT_MASK
				var m_val := lerpf(lerpf(float(lut_m[ram + i0m]), float(lut_m[ram + i1m]), txm), lerpf(float(lut_m[rbm + i0m]), float(lut_m[rbm + i1m]), txm), tym) * LUT_SCALE - 1.0

				var fxr := wx * SCALE_R; var fyr := wz_w * SCALE_R
				var flrx := floorf(fxr); var flry := floorf(fyr)
				var i0r := int(flrx) & LUT_MASK; var j0r := int(flry) & LUT_MASK
				var txr := fxr - flrx; var tyr := fyr - flry
				var rar := j0r * LUT_SIZE; var rbr := ((j0r + 1) & LUT_MASK) * LUT_SIZE; var i1r := (i0r + 1) & LUT_MASK
				var r_val := lerpf(lerpf(float(lut_r[rar + i0r]), float(lut_r[rar + i1r]), txr), lerpf(float(lut_r[rbr + i0r]), float(lut_r[rbr + i1r]), txr), tyr) * LUT_SCALE - 1.0

				var mtn := clampf(m_val * 0.5 + 0.5, 0.0, 1.0)
				mtn = 0.65 * mtn * sqrt(mtn) + 0.35 * (r_val * 0.5 + 0.5)
				var upland := smoothstep(-0.35, 0.45, r_val)
				var upper := smoothstep(0.0, 0.22, edge)
				var hx := (wx0 - 4000.0) / 5200.0
				var e_peak1 := smoothstep(1.0, 0.0, sqrt(hx * hx + p1_z2))
				hx = (wx0 - 10200.0) / 4400.0
				var e_peak2 := smoothstep(1.0, 0.0, sqrt(hx * hx + p2_z2))
				hx = (wx0 + 13500.0) / 4000.0
				var w_peak := smoothstep(1.0, 0.0, sqrt(hx * hx + pw_z2))
				hx = (wx0 - 5500.0) / 5000.0
				var valley := 1.0 - 0.65 * smoothstep(1.0, 0.0, sqrt(hx * hx + va_z2))
				var peaks := (e_peak1 * 1280.0 + e_peak2 * 1100.0 + w_peak * 1000.0) * (0.40 + 0.60 * mtn) * valley
				out_h[k] = minf(edge, 0.14) * 350.0 + (46.0 + peaks + (130.0 + 260.0 * upland) * mtn * valley + 24.0 * d_val) * upper
		4:
			# 明珠岛（南岬与南屿大陆之间的跳板岛）
			var c_p := cos(0.15); var s_p := sin(0.15)
			var dz_p := wz - PEARL_ISLAND.y
			var hz_p := (wz - (PEARL_ISLAND.y + 100.0)) / 1350.0; var hz_p2 := hz_p * hz_p
			for k in count:
				var wx0 := x_start + k * step_x
				var dx := wx0 - PEARL_ISLAND.x
				var qx := (dx * c_p - dz_p * s_p) / 2300.0
				var qz := (dx * s_p + dz_p * c_p) / 2000.0
				var edge_raw := 1.0 - sqrt(qx * qx + qz * qz)
				if edge_raw < -0.38:
					out_h[k] = -45.0
					continue
				var fxc := wx0 * SCALE_C
				var flcx := floorf(fxc)
				var i0c := int(flcx) & LUT_MASK
				var txc := fxc - flcx
				var i1c := (i0c + 1) & LUT_MASK
				var c_val := lerpf(lerpf(float(lut_c[rac + i0c]), float(lut_c[rac + i1c]), txc), lerpf(float(lut_c[rbc + i0c]), float(lut_c[rbc + i1c]), txc), tyc) * LUT_SCALE - 1.0

				var fxw := (wx0 - wz) * SCALE_W_ROT
				var fyw := (wx0 + wz) * SCALE_W_ROT
				var flwx := floorf(fxw); var flwy := floorf(fyw)
				var i0w := int(flwx) & LUT_MASK; var j0w := int(flwy) & LUT_MASK
				var txw := fxw - flwx; var tyw := fyw - flwy
				var raw := j0w * LUT_SIZE; var rbw := ((j0w + 1) & LUT_MASK) * LUT_SIZE; var i1w := (i0w + 1) & LUT_MASK
				var w_val := lerpf(lerpf(float(lut_r[raw + i0w]), float(lut_r[raw + i1w]), txw), lerpf(float(lut_r[rbw + i0w]), float(lut_r[rbw + i1w]), txw), tyw) * LUT_SCALE - 1.0

				var edge_mid := edge_raw + 0.12 * c_val + 0.09 * w_val
				if edge_mid < -0.18:
					out_h[k] = maxf(-45.0, edge_mid * 360.0)
					continue

				var fxd := wx0 * SCALE_D
				var fldx := floorf(fxd)
				var i0d := int(fldx) & LUT_MASK
				var txd := fxd - fldx
				var i1d := (i0d + 1) & LUT_MASK
				var d_val := lerpf(lerpf(float(lut_d[rad + i0d]), float(lut_d[rad + i1d]), txd), lerpf(float(lut_d[rbd + i0d]), float(lut_d[rbd + i1d]), txd), tyd) * LUT_SCALE - 1.0
				var edge := edge_mid + 0.035 * d_val
				if edge < -0.10:
					out_h[k] = maxf(-45.0, edge * 360.0)
					continue

				var wx := wx0 + c_val * 650.0
				var wz_w := wz + w_val * 650.0
				var fxm := wx * SCALE_M; var fym := wz_w * SCALE_M
				var flmx := floorf(fxm); var flmy := floorf(fym)
				var i0m := int(flmx) & LUT_MASK; var j0m := int(flmy) & LUT_MASK
				var txm := fxm - flmx; var tym := fym - flmy
				var ram := j0m * LUT_SIZE; var rbm := ((j0m + 1) & LUT_MASK) * LUT_SIZE; var i1m := (i0m + 1) & LUT_MASK
				var m_val := lerpf(lerpf(float(lut_m[ram + i0m]), float(lut_m[ram + i1m]), txm), lerpf(float(lut_m[rbm + i0m]), float(lut_m[rbm + i1m]), txm), tym) * LUT_SCALE - 1.0

				var mtn := clampf(m_val * 0.5 + 0.5, 0.0, 1.0)
				var upper := smoothstep(0.0, 0.22, edge)
				var hx := (wx0 - (PEARL_ISLAND.x - 650.0)) / 1450.0
				var hill := 190.0 * smoothstep(1.0, 0.0, sqrt(hx * hx + hz_p2)) * (0.55 + 0.45 * mtn)
				var h := minf(edge, 0.16) * 240.0 + (20.0 + hill + 14.0 * d_val) * upper
				out_h[k] = lerpf(h, 24.0, smoothstep(550.0, 180.0, absf(wx0 - PEARL_ISLAND.x)))


func _main_height(x: float, z: float, cx: float) -> float:
	# 1. 海岸线遮罩：1 = 内陆，0 = 海
	var r := sqrt(x * x + z * z) / MAIN_HALF
	if r > 1.09:
		return -45.0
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
	var outer0 := 1.0 - (q / Vector2(2520.0, 2350.0)).length()
	if outer0 < -0.56:
		return -45.0
	var coastal_noise := _n_coast.get_noise_2d(p.x, p.y)
	var reef_noise := _n_wall.get_noise_2d(p.x, p.y)
	var outer := outer0 + 0.20 * coastal_noise + 0.060 * reef_noise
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
	var edge0 := 1.0 - (q / Vector2(2060.0, 2530.0)).length()
	if edge0 < -0.32:
		return -45.0
	var rough := _n_wall.get_noise_2d(p.x, p.y)
	var edge := edge0 + 0.16 * _n_coast.get_noise_2d(p.x, p.y) + 0.026 * rough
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
	var edge0 := 1.0 - (q * Vector2(1.0, 1.18)).length()
	if edge0 < -0.33:
		return -45.0
	var edge := edge0 + 0.14 * _n_wall.get_noise_2d(p.x, p.y)
	var top := smoothstep(0.0, lerpf(0.83, 0.24, smoothstep(135.0, 240.0, peak)), edge)
	return maxf(-45.0, minf(0.0, edge) * 250.0) + peak * top


func _register_offshore(bounds: Rect2, height: Callable, kind: int) -> void:
	_offshore[bounds] = height
	_offshore_items.append({"bounds": bounds, "kind": kind})


func _add_region(center: Vector2, extent: Vector2, height: Callable) -> void:
	_offshore[Rect2(center - extent, extent * 2.0)] = height


## 海岸线扰动：两个尺度叠加，让岛岸有海湾和岬角
func _coast_wobble(p: Vector2) -> float:
	return 0.10 * _n_coast.get_noise_2d(p.x, p.y) + 0.11 * _n_low.get_noise_2d(p.x * 2.3 + 4000.0, p.y * 2.3 - 1500.0)


## 南岬与主大陆西南山麓相接，西岸海湾夹在沿海山脊之间。
func _south_cape_height(p: Vector2) -> float:
	var join := 5510.0 + 660.0 * sin((p.x + 7050.0) / 1550.0) + 480.0 * _n_coast.get_noise_2d(p.x, 5450.0)
	if p.y < join:
		return -45.0
	var q := (p - SOUTH_CAPE).rotated(-0.25) / SOUTH_CAPE_RADIUS
	var edge0 := 1.0 - q.length()
	if edge0 < -0.53:
		return -45.0
	var edge := edge0 + _coast_wobble(p)
	edge -= 0.38 * _hill(q - Vector2(-0.79, 0.24), Vector2(0.53, 0.39))
	edge += 0.20 * _hill(q - Vector2(0.19, 0.85), Vector2(0.45, 0.35))
	if edge < -0.11:
		return -45.0
	var ridge := 940.0 * _hill(q - Vector2(-0.26, -0.29), Vector2(0.57, 0.59))
	ridge += 710.0 * _hill(q - Vector2(0.07, 0.36), Vector2(0.46, 0.51))
	var rough := 58.0 * _n_wall.get_noise_2d(p.x, p.y) + 16.0 * _n_detail.get_noise_2d(p.x, p.y)
	var h := minf(edge, 0.20) * 260.0 + (34.0 + ridge + rough) * smoothstep(0.0, 0.24, edge)
	return lerpf(-45.0, h, smoothstep(join, join + 1450.0, p.y))


## 霜原大陆：连绵雪峰与冰川谷地，南岸海湾旁留出机场平台
func _frost_height(p: Vector2) -> float:
	var offset := (p - FROST_ISLAND).rotated(-FROST_TILT)
	var north := smoothstep(0.0, 4300.0, -offset.y)
	var q := offset / FROST_RADIUS.lerp(FROST_NORTH_RADIUS, north)
	var edge0 := 1.0 - q.length()
	if edge0 < -0.55:
		return -45.0
	var edge := edge0 + _coast_wobble(p)
	edge -= 0.16 * _hill(q - Vector2(0.06, 0.74), Vector2(0.30, 0.26))
	edge += 0.22 * _hill(q - Vector2(-0.74, -0.40), Vector2(0.34, 0.30))
	edge -= 0.43 * _hill(q - Vector2(0.18, -0.82), Vector2(0.26, 0.43))
	if edge < -0.10:
		return maxf(-45.0, edge * 430.0)
	var upper := smoothstep(0.0, 0.24, edge)
	var peaks := 1480.0 * _hill(q - Vector2(-0.20, -0.18), Vector2(0.46, 0.60))
	peaks += 1040.0 * _hill(q - Vector2(0.36, 0.06), Vector2(0.34, 0.40))
	peaks += 640.0 * _hill(q - Vector2(-0.46, 0.20), Vector2(0.26, 0.30))
	peaks += 990.0 * _hill(q - Vector2(-0.41, -0.65), Vector2(0.29, 0.34))
	peaks += 1050.0 * _hill(q - Vector2(0.43, -0.62), Vector2(0.26, 0.36))
	var rough := 140.0 * _n_wall.get_noise_2d(p.x, p.y) + 80.0 * _n_detail.get_noise_2d(p.x, p.y)
	var h := minf(edge, 0.15) * 360.0 + (48.0 + peaks + rough) * upper
	var strip := p - FROST_RUNWAY
	h = lerpf(h, FROST_ELEV, smoothstep(640.0, 210.0, _apron_distance(strip)))
	return _approach_valley(h, strip, FROST_ELEV)


## 东岭岛：石灰岩峰林，西岸海湾与机场平原
func _east_height(p: Vector2) -> float:
	var q := (p - EAST_ISLAND).rotated(-EAST_TILT) / EAST_RADIUS
	var edge0 := 1.0 - q.length()
	if edge0 < -0.51:
		return -45.0
	var edge := edge0 + _coast_wobble(p)
	edge -= 0.20 * _hill(q - Vector2(-0.70, 0.14), Vector2(0.34, 0.44))
	edge += 0.20 * _hill(q - Vector2(0.30, 0.84), Vector2(0.30, 0.30))
	if edge < -0.09:
		return maxf(-45.0, edge * 430.0)
	var upper := smoothstep(0.0, 0.20, edge)
	var spire := clampf(_n_spire.get_noise_2d(p.x, p.y) * 1.45, 0.0, 1.0)
	var hills := 420.0 * _hill(q - Vector2(0.24, -0.20), Vector2(0.46, 0.52))
	var cluster := smoothstep(-0.24, 0.34, _n_low.get_noise_2d(p.x + 7800.0, p.y))
	var spires := spire * spire * lerpf(170.0, 585.0, cluster)
	var rough := 70.0 * _n_wall.get_noise_2d(p.x, p.y) + 40.0 * _n_detail.get_noise_2d(p.x, p.y)
	var h := minf(edge, 0.14) * 320.0 + (36.0 + hills + spires + rough) * upper
	var strip := p - EAST_RUNWAY
	h = lerpf(h, EAST_ELEV, smoothstep(600.0, 200.0, _apron_distance(strip)))
	return _approach_valley(h, strip, EAST_ELEV)


## 西陲台地：两级玄武岩阶地，西侧低地是机场
func _west_height(p: Vector2) -> float:
	var q := (p - WEST_ISLAND).rotated(-WEST_TILT) / WEST_RADIUS
	var edge0 := 1.0 - q.length()
	if edge0 < -0.51:
		return -45.0
	var edge := edge0 + _coast_wobble(p)
	edge -= 0.14 * _hill(q - Vector2(0.62, -0.34), Vector2(0.30, 0.36))
	edge += 0.20 * _hill(q - Vector2(0.40, 0.80), Vector2(0.30, 0.30))
	if edge < -0.09:
		return maxf(-45.0, edge * 430.0)
	var upper := smoothstep(0.0, 0.16, edge)
	var wall := edge + 0.05 * _n_wall.get_noise_2d(p.x, p.y)
	var mesa := 360.0 * smoothstep(0.34, 0.42, wall) + 300.0 * smoothstep(0.56, 0.64, wall)
	var rough := 46.0 * _n_wall.get_noise_2d(p.x, p.y) + 24.0 * _n_detail.get_noise_2d(p.x, p.y)
	var h := minf(edge, 0.14) * 330.0 + (40.0 + mesa + rough) * upper
	var strip := (p - WEST_RUNWAY).rotated(-WEST_RUNWAY_ANGLE)
	return lerpf(h, WEST_ELEV, smoothstep(560.0, 190.0, _apron_distance(strip)))


## 珊瑚环礁：沙岛分布在礁脊上，潮道连通潟湖与外海。
func _atoll_height(p: Vector2) -> float:
	var q := (p - ATOLL).rotated(-0.32) / Vector2(ATOLL_RADIUS, ATOLL_RADIUS * 0.84)
	var wobble := _n_coast.get_noise_2d(p.x, p.y)
	var ripple := _n_wall.get_noise_2d(p.x, p.y)
	var r := (q * Vector2(1.0, 1.0 + q.x * 0.18)).length() + wobble * 0.13
	var ridge := 0.78 + q.y * 0.060
	var width := 0.16 + wobble * 0.11
	var shape := 1.0 - absf(r - ridge) / width
	var water := lerpf(-9.0 + 4.0 * wobble, -45.0, smoothstep(0.82, 1.31, r))
	var sand := -4.5 + (20.0 + 11.0 * wobble) * smoothstep(0.12, 0.82, shape + 0.22 * ripple)
	var passages := _hill(q - Vector2(0.72, -0.31), Vector2(0.27, 0.29))
	passages += _hill(q - Vector2(-0.54, 0.60), Vector2(0.32, 0.28))
	passages += _hill(q - Vector2(-0.57, -0.54), Vector2(0.27, 0.23))
	var h := lerpf(water, sand - 24.0 * passages, smoothstep(-0.50, 0.31, shape))
	return h + 34.0 * _hill(q - Vector2(0.06, -0.16), Vector2(0.29, 0.23))


## 火峰岛：锥形火山，山顶火山口
func _volcano_height(p: Vector2) -> float:
	var q := (p - VOLCANO) / VOLCANO_RADIUS
	var d := q.length()
	var edge := 1.0 - d + 0.10 * _n_coast.get_noise_2d(p.x, p.y)
	if edge < -0.09:
		return maxf(-45.0, edge * 430.0)
	var cone := pow(clampf(edge, 0.0, 1.0), 1.6) * 1650.0
	var crater := smoothstep(0.16, 0.05, d) * 430.0
	var rough := 90.0 * _n_wall.get_noise_2d(p.x, p.y) * smoothstep(0.0, 0.30, edge)
	return minf(edge, 0.10) * 300.0 + cone - crater + rough


static func _hill(offset: Vector2, size: Vector2) -> float:
	return smoothstep(1.0, 0.0, (offset / size).length())


static func _apron_distance(strip: Vector2) -> float:
	return Vector2(maxf(absf(strip.x) - RUNWAY_LENGTH * 0.5, 0.0), strip.y).length()


## 沿进近轴压低山脊，保留低于进近面的原地形与海面。
static func _approach_valley(height: float, strip: Vector2, elevation: float) -> float:
	var beyond := maxf(absf(strip.x) - RUNWAY_LENGTH * 0.5, 0.0)
	var width := 88.0 + beyond * 0.08
	var blend := smoothstep(width + 440.0, width, absf(strip.y)) * smoothstep(2100.0, 1550.0, beyond)
	return lerpf(height, minf(height, elevation + beyond * 0.025), blend)


static func _island_airport_clearance(strip: Vector2) -> bool:
	return _apron_distance(strip) < 180.0 or (absf(strip.x) < RUNWAY_LENGTH * 0.5 + 540.0 and absf(strip.y) < 68.0)


static func _north_apron_distance(x: float, z: float) -> float:
	return _apron_distance(Vector2(x, z) - NORTH_RUNWAY_CENTER)


## 跑道本体（公路寻路时不可穿越）
static func _runway_solid(p: Vector2) -> bool:
	for airport in AIRPORTS:
		var strip: Vector2 = (p - airport.center).rotated(-airport.angle)
		if absf(strip.x) < RUNWAY_LENGTH * 0.5 + 40.0 and absf(strip.y) < RUNWAY_WIDTH * 0.5 + 20.0:
			return true
	return false


## 任意机场跑道及其两侧净空带
static func airport_clearance(p: Vector2) -> bool:
	for airport in AIRPORTS:
		var strip: Vector2 = (p - airport.center).rotated(-airport.angle)
		if absf(strip.x) < RUNWAY_LENGTH * 0.5 + 130.0 and absf(strip.y) < RUNWAY_WIDTH * 0.5 + 75.0:
			return true
		var beyond := absf(strip.x) - RUNWAY_LENGTH * 0.5
		if beyond > 0.0 and beyond < 1500.0 and absf(strip.y) < 55.0 + beyond * 0.045:
			return true
	return false


# ───────────────────────── 生成 ─────────────────────────
# 实测（Godot 4.7.1）：子线程里调用对象方法会争用引擎内部的锁，把共享 Packed 数组
# 作为参数传给函数会争用引用计数——两者都会让多线程比单线程更慢。
# 所以：高度场在主线程分片生成（噪声调用无法并行）；分块网格与树木采样是纯
# GDScript 运算，用自管线程并行，并且只通过本地变量引用共享数组。

## 用自管线程并行执行 callable(i)，i ∈ [0, count)
static func parallel_for(count: int, callable: Callable, max_threads: int = 14) -> void:
	var n_threads := mini(clampi(OS.get_processor_count() / 2, 2, max_threads), count)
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
	_gen_z = _inner_z_lo


## 在主线程分片生成高度场；返回是否全部完成
func generate_step(rows: int) -> bool:
	var z_end := mini(_gen_z + rows, _inner_z_hi)
	for z in range(_gen_z, z_end):
		_gen_row(z)
	_gen_z = z_end
	progress = 0.4 * float(_gen_z - _inner_z_lo) / maxf(float(_inner_z_hi - _inner_z_lo), 1.0)
	return _gen_z >= _inner_z_hi


func generate() -> void:
	generate_begin()
	var th := Thread.new()
	th.start(compute_outer_bands.bind(10))
	while not generate_step(256):
		pass
	th.wait_to_finish()
	merge_outer_bands()


func _gen_row(z: int) -> void:
	var wz := z * CELL - HALF
	var base := z * N
	if absf(wz) <= MAIN_BOUNDS:
		var cx := canyon_x(wz)
		var x0 := maxi(int((HALF - MAIN_BOUNDS) / CELL), 0)
		var x1 := mini(int((HALF + MAIN_BOUNDS) / CELL) + 1, N)
		for x in range(x0, x1):
			heights[base + x] = _main_height(x * CELL - HALF, wz, cx)
	for item: Dictionary in _offshore_items:
		var bounds: Rect2 = item.bounds
		if wz < bounds.position.y or wz >= bounds.end.y:
			continue
		var x0 := maxi(ceili((bounds.position.x + HALF) / CELL), 0)
		var x1 := mini(ceili((bounds.end.x + HALF) / CELL), N)
		var kind: int = item.kind
		match kind:
			0:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _bay_height(Vector2(x * CELL - HALF, wz)))
			1:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _cliff_height(Vector2(x * CELL - HALF, wz)))
			2:
				var icenter: Vector2 = item.center
				var irad: float = item.radius
				var ipeak: float = item.peak
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _islet_height(Vector2(x * CELL - HALF, wz), icenter, irad, ipeak))
			3:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _south_cape_height(Vector2(x * CELL - HALF, wz)))
			4:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _frost_height(Vector2(x * CELL - HALF, wz)))
			5:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _east_height(Vector2(x * CELL - HALF, wz)))
			6:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _west_height(Vector2(x * CELL - HALF, wz)))
			7:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _atoll_height(Vector2(x * CELL - HALF, wz)))
			8:
				for x in range(x0, x1):
					heights[base + x] = maxf(heights[base + x], _volcano_height(Vector2(x * CELL - HALF, wz)))


## 预计算外围五大区域与外围岛礁的条带数据（纯只读，可与主线程内海生成并行）
func compute_outer_bands(max_threads: int = 10) -> void:
	const BANDS := 14
	var band_rows := ceili(float(N) / BANDS)
	var bands: Array = []
	bands.resize(BANDS)
	var reg_ids := PackedInt32Array()
	var reg_rects: Array[Rect2] = []
	for reg: Dictionary in _outer_regions:
		reg_ids.append(int(reg.id))
		reg_rects.append(reg.rect as Rect2)
	parallel_for(BANDS, _outer_band_job.bind(bands, band_rows, reg_ids, reg_rects), max_threads)
	_outer_bands = bands


## 将预计算的外围条带合并到主高度场
func merge_outer_bands() -> void:
	var hs := heights
	for band_items in _outer_bands:
		if band_items == null:
			continue
		for item: Array in band_items:
			var base: int = item[0]
			var run: PackedFloat32Array = item[1]
			for k in run.size():
				hs[base + k] = maxf(hs[base + k], run[k])
	_outer_bands.clear()
	_grade_sites()


## 只处理新机场与港区覆盖的栅格，避免在全图逐点查找场址。
func _grade_sites() -> void:
	for airport: Dictionary in REGIONAL_AIRPORTS:
		var axis := Vector2.RIGHT.rotated(airport.angle)
		for x in range(-2752, 2753, 16):
			for z in range(-704, 705, 16):
				var strip := Vector2(x, z)
				var p: Vector2 = airport.center + axis * x - axis.orthogonal() * z
				var idx := roundi((p.y + HALF) / CELL) * N + roundi((p.x + HALF) / CELL)
				var h := lerpf(heights[idx], airport.elevation, smoothstep(624.0, 192.0, _apron_distance(strip)))
				heights[idx] = _approach_valley(h, strip, airport.elevation)
	for port: Dictionary in PORTS:
		for x in range(-384, CITY_END + 432, 16):
			# 岸墙外挖出港池，陆侧缓坡接入站场。
			var grade := lerpf(-14.0, port_height(port, x), smoothstep(-64.0, -16.0, x))
			for z in range(-640, 641, 16):
				var p := port_point(port, x, z)
				var idx := roundi((p.y + HALF) / CELL) * N + roundi((p.x + HALF) / CELL)
				var blend := smoothstep(512.0, 336.0, absf(z)) * smoothstep(CITY_END + 416.0, CITY_END + 32.0, x) * smoothstep(-384.0, -224.0, x)
				heights[idx] = lerpf(heights[idx], grade, blend)


## 并行生成外围五大区域与外围岛礁，并合并到主高度场
func generate_outer() -> void:
	if _outer_bands.is_empty():
		compute_outer_bands()
	merge_outer_bands()


func _outer_band_job(band: int, out_bands: Array, band_rows: int, reg_ids: PackedInt32Array, reg_rects: Array[Rect2]) -> void:
	var j0 := band * band_rows
	var j1 := mini(j0 + band_rows, N)
	if j0 >= j1:
		out_bands[band] = []
		return
	var lut_c := _lut_coast
	var lut_m := _lut_mtn
	var lut_r := _lut_ridge
	var lut_d := _lut_detail
	var band_out: Array = []
	var wz_lo := j0 * CELL - HALF
	var wz_hi := (j1 - 1) * CELL - HALF
	var active_regs: Array[int] = []
	for r in reg_rects.size():
		var rect := reg_rects[r]
		if wz_hi >= rect.position.y and wz_lo < rect.end.y:
			active_regs.append(r)
	var active_islets: Array[Vector4] = []
	for islet: Vector4 in OUTER_ISLETS:
		var reach := islet.z * 1.34
		if wz_hi >= islet.y - reach and wz_lo <= islet.y + reach:
			active_islets.append(islet)
	if active_regs.is_empty() and active_islets.is_empty():
		out_bands[band] = []
		return

	var span_buf := PackedFloat32Array()
	for iz in range(j0, j1):
		var wz := iz * CELL - HALF
		var row_base := iz * N
		for r in active_regs:
			var rect := reg_rects[r]
			if wz < rect.position.y or wz >= rect.end.y:
				continue
			var rid := reg_ids[r]
			var x0 := maxi(ceili((rect.position.x + HALF) / CELL), 0)
			var x1 := mini(ceili((rect.end.x + HALF) / CELL), N)
			var span_len := x1 - x0
			if span_len <= 0:
				continue
			if span_buf.size() < span_len:
				span_buf.resize(span_len)
			_eval_outer_span(rid, wz, x0 * CELL - HALF, span_len, CELL, lut_c, lut_m, lut_r, lut_d, span_buf)
			var run_start := -1
			for k in span_len:
				if span_buf[k] > -44.99:
					if run_start < 0:
						run_start = k
				elif run_start >= 0:
					band_out.append([row_base + x0 + run_start, span_buf.slice(run_start, k)])
					run_start = -1
			if run_start >= 0:
				band_out.append([row_base + x0 + run_start, span_buf.slice(run_start, span_len)])

		for islet: Vector4 in active_islets:
			var reach := islet.z * 1.34
			if wz < islet.y - reach or wz > islet.y + reach:
				continue
			var x0 := maxi(ceili((islet.x - reach + HALF) / CELL), 0)
			var x1 := mini(ceili((islet.x + reach + HALF) / CELL), N)
			var span_len := x1 - x0
			if span_len <= 0:
				continue
			if span_buf.size() < span_len:
				span_buf.resize(span_len)
			_eval_islet_span(wz, x0 * CELL - HALF, span_len, CELL, islet.x, islet.y, islet.z, islet.w, lut_d, span_buf)
			var run_start := -1
			for k in span_len:
				if span_buf[k] > -44.99:
					if run_start < 0:
						run_start = k
				elif run_start >= 0:
					band_out.append([row_base + x0 + run_start, span_buf.slice(run_start, k)])
					run_start = -1
			if run_start >= 0:
				band_out.append([row_base + x0 + run_start, span_buf.slice(run_start, span_len)])
	out_bands[band] = band_out


## 全部分块的网格数组（多线程）
func build_all_chunks() -> Array:
	var out: Array = []
	out.resize(CHUNK_COUNT * CHUNK_COUNT)
	parallel_for(out.size(), _chunk_job.bind(out))
	return out


func _chunk_job(idx: int, out: Array) -> void:
	out[idx] = _build_chunk(idx)


## 分块范围是否与任何陆地相交（远海分块直接跳过，省掉整片深水扫描）
func _chunk_has_land(cx: int, cz: int) -> bool:
	var span := CHUNK_CELLS * CELL
	var rect := Rect2(cx * span - HALF, cz * span - HALF, span, span)
	if rect.intersects(Rect2(-MAIN_BOUNDS, -MAIN_BOUNDS, MAIN_BOUNDS * 2.0, MAIN_BOUNDS * 2.0)):
		return true
	for bounds in _offshore:
		if rect.intersects(bounds):
			return true
	for reg: Dictionary in _outer_regions:
		if rect.intersects(reg.rect as Rect2):
			return true
	for islet: Vector4 in OUTER_ISLETS:
		var extent := Vector2.ONE * islet.z * 1.34
		if rect.intersects(Rect2(Vector2(islet.x, islet.y) - extent, extent * 2.0)):
			return true
	return false


## 分块顶点/法线/索引（世界坐标），在子线程中调用
func _build_chunk(idx: int) -> Array:
	var hs := heights
	var cx := idx % CHUNK_COUNT
	var cz := idx / CHUNK_COUNT
	if not _chunk_has_land(cx, cz):
		return []
	var side := CHUNK_CELLS + 1
	var bx := cx * CHUNK_CELLS
	var bz := cz * CHUNK_CELLS
	var indices := PackedInt32Array()
	indices.resize(CHUNK_CELLS * CHUNK_CELLS * 6 + CHUNK_CELLS * 4 * 6)
	var ni := 0
	for j in CHUNK_CELLS:
		var r0 := (bz + j) * N + bx
		for i in CHUNK_CELLS:
			# 水面不透明：整格都在海平面以下的地形看不见，不必生成网格。
			if maxf(maxf(hs[r0 + i], hs[r0 + i + 1]), maxf(hs[r0 + i + N], hs[r0 + i + N + 1])) < -1.0:
				continue
			var a := j * side + i
			var c := a + side
			indices[ni] = a
			indices[ni + 1] = a + 1
			indices[ni + 2] = c + 1
			indices[ni + 3] = a
			indices[ni + 4] = c + 1
			indices[ni + 5] = c
			ni += 6
	if ni == 0:
		return []
	ni = _append_chunk_skirts(hs, bx, bz, 1, side, indices, ni)
	indices.resize(ni)
	var grid_count := side * side
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	verts.resize(grid_count + side * 4)
	norms.resize(grid_count + side * 4)
	var k := 0
	for j in side:
		var iz := bz + j
		var zu := maxi(iz - 1, 0) * N
		var zd := mini(iz + 1, N - 1) * N
		for i in side:
			var ix := bx + i
			var row := iz * N + ix
			var hv := hs[row]
			verts[k] = Vector3(ix * CELL - HALF, hv, iz * CELL - HALF)
			if hv <= -44.5:
				norms[k] = Vector3.UP
			else:
				var hl := hs[iz * N + maxi(ix - 1, 0)]
				var hr := hs[iz * N + mini(ix + 1, N - 1)]
				norms[k] = Vector3(hl - hr, 2.0 * CELL, hs[zu + ix] - hs[zd + ix]).normalized()
			k += 1
	var north_base := grid_count
	var south_base := grid_count + side
	var west_base := grid_count + side * 2
	var east_base := grid_count + side * 3
	var skirt_drop := Vector3(0.0, CHUNK_SKIRT_DROP, 0.0)
	for i in side:
		verts[north_base + i] = verts[i] - skirt_drop
		norms[north_base + i] = norms[i]
		var s_src := CHUNK_CELLS * side + i
		verts[south_base + i] = verts[s_src] - skirt_drop
		norms[south_base + i] = norms[s_src]
	for j in side:
		var w_src := j * side
		verts[west_base + j] = verts[w_src] - skirt_drop
		norms[west_base + j] = norms[w_src]
		var e_src := j * side + CHUNK_CELLS
		verts[east_base + j] = verts[e_src] - skirt_drop
		norms[east_base + j] = norms[e_src]
	var lods := {}
	var prev_count := indices.size()
	for lod_i in CHUNK_LOD_STEPS.size():
		var lod_indices := _build_chunk_lod_indices(hs, bx, bz, int(CHUNK_LOD_STEPS[lod_i]), side)
		if not lod_indices.is_empty() and lod_indices.size() < prev_count:
			lods[float(CHUNK_LOD_THRESHOLDS[lod_i])] = lod_indices
			prev_count = lod_indices.size()
	return [verts, norms, indices, lods]


static func _build_chunk_lod_indices(hs: PackedFloat32Array, bx: int, bz: int, step: int, side: int) -> PackedInt32Array:
	@warning_ignore("integer_division")
	var cells := CHUNK_CELLS / step
	var indices := PackedInt32Array()
	indices.resize(cells * cells * 6 + cells * 4 * 6)
	var ni := 0
	for j in range(0, CHUNK_CELLS, step):
		var r0 := (bz + j) * N + bx
		var r1 := (bz + j + step) * N + bx
		for i in range(0, CHUNK_CELLS, step):
			if maxf(maxf(hs[r0 + i], hs[r0 + i + step]), maxf(hs[r1 + i], hs[r1 + i + step])) < -1.0:
				continue
			var a := j * side + i
			var c := a + step * side
			indices[ni] = a
			indices[ni + 1] = a + step
			indices[ni + 2] = c + step
			indices[ni + 3] = a
			indices[ni + 4] = c + step
			indices[ni + 5] = c
			ni += 6
	if ni == 0:
		return PackedInt32Array()
	ni = _append_chunk_skirts(hs, bx, bz, step, side, indices, ni)
	indices.resize(ni)
	return indices


static func _append_chunk_skirts(hs: PackedFloat32Array, bx: int, bz: int, step: int, side: int, indices: PackedInt32Array, ni: int) -> int:
	var grid_count := side * side
	var north_base := grid_count
	var south_base := grid_count + side
	var west_base := grid_count + side * 2
	var east_base := grid_count + side * 3
	var r_north := bz * N + bx
	var r_south := (bz + CHUNK_CELLS) * N + bx
	for i in range(0, CHUNK_CELLS, step):
		if maxf(hs[r_north + i], hs[r_north + i + step]) >= -1.0:
			var t0 := i
			var t1 := i + step
			var b0 := north_base + i
			var b1 := north_base + i + step
			indices[ni] = t1
			indices[ni + 1] = t0
			indices[ni + 2] = b0
			indices[ni + 3] = t1
			indices[ni + 4] = b0
			indices[ni + 5] = b1
			ni += 6
		if maxf(hs[r_south + i], hs[r_south + i + step]) >= -1.0:
			var t0 := CHUNK_CELLS * side + i
			var t1 := t0 + step
			var b0 := south_base + i
			var b1 := south_base + i + step
			indices[ni] = t0
			indices[ni + 1] = t1
			indices[ni + 2] = b1
			indices[ni + 3] = t0
			indices[ni + 4] = b1
			indices[ni + 5] = b0
			ni += 6
	for j in range(0, CHUNK_CELLS, step):
		var r0 := (bz + j) * N + bx
		var r1 := (bz + j + step) * N + bx
		if maxf(hs[r0], hs[r1]) >= -1.0:
			var t0 := j * side
			var t1 := (j + step) * side
			var b0 := west_base + j
			var b1 := west_base + j + step
			indices[ni] = t0
			indices[ni + 1] = t1
			indices[ni + 2] = b1
			indices[ni + 3] = t0
			indices[ni + 4] = b1
			indices[ni + 5] = b0
			ni += 6
		if maxf(hs[r0 + CHUNK_CELLS], hs[r1 + CHUNK_CELLS]) >= -1.0:
			var t0 := j * side + CHUNK_CELLS
			var t1 := (j + step) * side + CHUNK_CELLS
			var b0 := east_base + j
			var b1 := east_base + j + step
			indices[ni] = t1
			indices[ni + 1] = t0
			indices[ni + 2] = b0
			indices[ni + 3] = t1
			indices[ni + 4] = b0
			indices[ni + 5] = b1
			ni += 6
	return ni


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
	var cap := 2048
	var tmp_pts := PackedFloat32Array()
	tmp_pts.resize(cap * PLANT_STRIDE)
	var tmp_kinds := PackedByteArray()
	tmp_kinds.resize(cap)
	var counts := PackedInt32Array([0, 0, 0, 0, 0])
	var n_pts := 0
	var hs := heights
	var forest := _forest_mask
	var clear := _clear_mask
	var cx := idx % CHUNK_COUNT
	var cz := idx / CHUNK_COUNT
	var x0 := cx * CHUNK_CELLS * CELL - HALF
	var z0 := cz * CHUNK_CELLS * CELL - HALF
	# 纯 GDScript 的 xorshift32（子线程里调用对象方法会很慢）
	var state := ((cx * 73856093) ^ (cz * 19349663) ^ 0x9E3779B9) & 0xFFFFFFFF
	if state == 0:
		state = 1
	var mask_scale := float(FOREST_MASK_SIZE - 1) / (N - 1)
	var chunk_span := CHUNK_CELLS * CELL
	var chunk_rect := Rect2(x0 - 200.0, z0 - 200.0, chunk_span + 400.0, chunk_span + 400.0)
	var has_lowland := chunk_rect.intersects(Rect2(-5800.0, 3200.0, mouth.x + 7600.0, 4200.0))
	var has_north := chunk_rect.intersects(Rect2(NORTH_RUNWAY_CENTER - Vector2(1200.0, 500.0), Vector2(2400.0, 1000.0)))
	var local_airports: Array[Dictionary] = []
	for airport: Dictionary in AIRPORTS:
		var c: Vector2 = airport.center
		if chunk_rect.intersects(Rect2(c - Vector2(2300.0, 2300.0), Vector2(4600.0, 4600.0))):
			local_airports.append(airport)
	var local_lh: Array[Vector2] = []
	for lh: Dictionary in LIGHTHOUSES:
		var lp: Vector2 = lh.pos
		if chunk_rect.has_point(lp):
			local_lh.append(lp)
	var has_clear := clear.size() == N * N
	for j in CHUNK_CELLS:
		var cold := smoothstep(-7800.0, -13300.0, z0 + j * CELL)
		var treeline := lerpf(600.0, 870.0, cold)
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
			if h < 2.8 or h > treeline:
				continue
			var normal_y := CELL / sqrt(sx * sx + CELL * CELL + sz * sz)
			var fx := int((ix + tx) * mask_scale)
			var fz := int((iz + tz) * mask_scale)
			var density := float(forest[fz * FOREST_MASK_SIZE + fx])
			var lowland := 1.0 - smoothstep(95.0, 310.0, h)
			var grove := smoothstep(66.0, 136.0, density)
			var upland_trees := lerpf(0.36, 0.62, cold) * smoothstep(103.0, 121.0, density)
			upland_trees *= smoothstep(treeline, treeline - 150.0, h)
			var lowland_trees := 0.91 * grove * smoothstep(4.5, 11.0, h)
			var tree_chance := lerpf(upland_trees, lowland_trees, lowland) if normal_y >= 0.78 else 0.0
			var shrub_chance := lowland * lerpf(0.62, 0.30, grove) * smoothstep(0.66, 0.85, normal_y) * smoothstep(2.8, 5.0, h)
			shrub_chance *= lerpf(1.0, 0.66, cold)
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var roll := float(state) / 4294967296.0
			if roll >= tree_chance + shrub_chance:
				continue
			if has_clear and clear[iz * N + ix] != 0:
				continue
			var x := x0 + (i + tx) * CELL
			var z := z0 + (j + tz) * CELL
			if not local_airports.is_empty():
				var blocked := false
				for airport: Dictionary in local_airports:
					var strip := (Vector2(x, z) - (airport.center as Vector2)).rotated(-float(airport.angle))
					var beyond := absf(strip.x) - RUNWAY_LENGTH * 0.5
					if (absf(strip.x) < RUNWAY_LENGTH * 0.5 + 540.0 and absf(strip.y) < 98.0) or (beyond > 0.0 and beyond < 1500.0 and absf(strip.y) < 55.0 + beyond * 0.045):
						blocked = true
						break
				if blocked:
					continue
			if has_lowland and x > -5600.0 and x < mouth.x + 1600.0 and z > 3400.0 and _lowland_distance(x, z) < 230.0:
				continue
			if has_north and absf(z - NORTH_RUNWAY_CENTER.y) < 230.0 and _north_apron_distance(x, z) < 230.0:
				continue
			if not local_lh.is_empty():
				var near_lh := false
				for lp: Vector2 in local_lh:
					if (x - lp.x) * (x - lp.x) + (z - lp.y) * (z - lp.y) < 28.0 * 28.0:
						near_lh = true
						break
				if near_lh:
					continue
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var size_roll := float(state) / 4294967296.0
			state ^= (state << 13) & 0xFFFFFFFF
			state ^= state >> 17
			state ^= (state << 5) & 0xFFFFFFFF
			var rot := TAU * float(state) / 4294967296.0
			var kind_idx: int
			var scale_xz: float
			if roll >= tree_chance:
				kind_idx = Plant.SHRUB
				scale_xz = lerpf(0.66, 1.50, size_roll)
			else:
				# 错开同一张噪声遮罩的采样位置，让树种成片变化，不跟树冠疏密锁在一起。
				var stand := smoothstep(88.0, 148.0, float(forest[mini(fz + 19, FOREST_MASK_SIZE - 1) * FOREST_MASK_SIZE + maxi(fx - 27, 0)]))
				var pine_share := (1.0 - cold) * smoothstep(430.0, 70.0, h) * stand * 0.83
				var larch_share := cold * smoothstep(170.0, 430.0, h) * stand * 0.88
				var broadleaf_share := (1.0 - pine_share - larch_share) * lowland * lerpf(0.79, 0.05, cold)
				var species := roll / tree_chance
				if species < pine_share:
					kind_idx = Plant.PINE
					scale_xz = lerpf(0.79, 1.48, size_roll)
				elif species < pine_share + larch_share:
					kind_idx = Plant.LARCH
					scale_xz = lerpf(0.78, 1.45, size_roll)
				elif species < pine_share + larch_share + broadleaf_share:
					kind_idx = Plant.BROADLEAF
					scale_xz = lerpf(0.74, 1.46, size_roll)
				else:
					kind_idx = Plant.SPRUCE
					scale_xz = lerpf(0.75, 1.60, size_roll)
			var scale_y := scale_xz * 1.1
			var cs := cos(rot) * scale_xz
			var sn := sin(rot) * scale_xz
			var tint := 0.5 + 0.5 * sin(rot * 4.0)
			var cr := lerpf(0.76, 1.0, tint)
			var cg := lerpf(0.87, 0.98, tint)
			var cb := lerpf(0.96, 0.78, tint)
			if n_pts >= cap:
				cap *= 2
				tmp_pts.resize(cap * PLANT_STRIDE)
				tmp_kinds.resize(cap)
			var off := n_pts * PLANT_STRIDE
			tmp_pts[off] = cs
			tmp_pts[off + 1] = 0.0
			tmp_pts[off + 2] = sn
			tmp_pts[off + 3] = x
			tmp_pts[off + 4] = 0.0
			tmp_pts[off + 5] = scale_y
			tmp_pts[off + 6] = 0.0
			tmp_pts[off + 7] = h - 0.3
			tmp_pts[off + 8] = -sn
			tmp_pts[off + 9] = 0.0
			tmp_pts[off + 10] = cs
			tmp_pts[off + 11] = z
			tmp_pts[off + 12] = cr
			tmp_pts[off + 13] = cg
			tmp_pts[off + 14] = cb
			tmp_pts[off + 15] = 1.0
			tmp_kinds[n_pts] = kind_idx
			counts[kind_idx] += 1
			n_pts += 1
	var out: Array[PackedFloat32Array] = []
	out.resize(5)
	for k_spec in 5:
		var arr := PackedFloat32Array()
		var cnt := counts[k_spec]
		if cnt > 0:
			arr.resize(cnt * PLANT_STRIDE)
			var wi := 0
			for p in n_pts:
				if tmp_kinds[p] == k_spec:
					var ri := p * PLANT_STRIDE
					arr[wi] = tmp_pts[ri]
					arr[wi + 1] = tmp_pts[ri + 1]
					arr[wi + 2] = tmp_pts[ri + 2]
					arr[wi + 3] = tmp_pts[ri + 3]
					arr[wi + 4] = tmp_pts[ri + 4]
					arr[wi + 5] = tmp_pts[ri + 5]
					arr[wi + 6] = tmp_pts[ri + 6]
					arr[wi + 7] = tmp_pts[ri + 7]
					arr[wi + 8] = tmp_pts[ri + 8]
					arr[wi + 9] = tmp_pts[ri + 9]
					arr[wi + 10] = tmp_pts[ri + 10]
					arr[wi + 11] = tmp_pts[ri + 11]
					arr[wi + 12] = tmp_pts[ri + 12]
					arr[wi + 13] = tmp_pts[ri + 13]
					arr[wi + 14] = tmp_pts[ri + 14]
					arr[wi + 15] = tmp_pts[ri + 15]
					wi += PLANT_STRIDE
		out[k_spec] = arr
	return out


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


# ───────────────────────── 路线 ─────────────────────────

const ROAD_HALF_WIDTH := 7.0
const ROAD_SHOULDER := 3.5
const ROAD_LIFT := 0.72
const ROAD_CELL := 32.0
const NAV_STEP := 128.0
const CARVE_INNER := 19.0
## 上坡一侧（挖方）的全挖半径。路肩外缘 10.5 米内的地形格，四角离路中线最远 33 米，
## 这些格点必须全部落到路基高度，否则山坡会从路面边缘穿出来。
const CARVE_CUT := 34.0
const CARVE_OUTER := 52.0
## 挖方一侧的过渡带要宽到两三个地形格，否则边坡会沿网格锯齿状起伏
const CARVE_OUTER_CUT := 76.0

## 路线展开：每段陆路一条点列，桥段单独列出
var route_segments: Array = []
var town_sites: Array = []
var _nav: AStarGrid2D
var _clear_mask := PackedByteArray()
var _road_edges: Dictionary[Vector2i, Array] = {}


static func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * (2.0 * p1 + (p2 - p0) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (3.0 * p1 - p0 - 3.0 * p2 + p3) * t3)


## 路线加密：Catmull-Rom 样条，按固定步长取点
static func smooth_route(points: Array, step: float = 12.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	if points.size() < 2:
		return out
	for i in points.size() - 1:
		var p0: Vector2 = points[maxi(i - 1, 0)]
		var p1: Vector2 = points[i]
		var p2: Vector2 = points[i + 1]
		var p3: Vector2 = points[mini(i + 2, points.size() - 1)]
		var n := maxi(1, ceili(p1.distance_to(p2) / step))
		for k in n:
			out.append(_catmull(p0, p1, p2, p3, float(k) / n))
	out.append(points[points.size() - 1])
	# 样条在寻路网格的折角处会甩出小回环，再做几遍 1-2-1 平滑把弯道收圆（端点不动）
	for _pass in 3:
		var s := out.duplicate()
		for i in range(1, out.size() - 1):
			s[i] = out[i - 1] * 0.25 + out[i] * 0.5 + out[i + 1] * 0.25
		out = s
	return out


## 两个陆上经停点之间的路径：粗网格 A*（坡度加权、避开水面），再样条加密
func route_path(a: Vector2, b: Vector2) -> PackedVector2Array:
	if _nav == null:
		_build_nav()
	var ids := _nav.get_id_path(_nav_cell(a), _nav_cell(b))
	if ids.is_empty():
		push_warning("路线无解：%s -> %s  起止格 %s %s" % [a, b, _nav_cell(a), _nav_cell(b)])
		return PackedVector2Array([a, b])
	var pts: Array = []
	for id: Vector2i in ids:
		pts.append(Vector2(id.x * NAV_STEP - HALF, id.y * NAV_STEP - HALF))
	pts[0] = a
	pts[pts.size() - 1] = b
	return smooth_route(pts, 12.0)


func _nav_cell(p: Vector2) -> Vector2i:
	var n := int(SIZE / NAV_STEP)
	var cell := Vector2i(clampi(roundi((p.x + HALF) / NAV_STEP), 0, n - 1), clampi(roundi((p.y + HALF) / NAV_STEP), 0, n - 1))
	if _nav == null or not _nav.is_point_solid(cell):
		return cell
	# 端点落在禁行格（水面、跑道、陡崖）时，就近换一个可通行格
	var best := cell
	var best_d := 1e9
	for dz in range(-3, 4):
		for dx in range(-3, 4):
			var c := Vector2i(clampi(cell.x + dx, 0, n - 1), clampi(cell.y + dz, 0, n - 1))
			if _nav.is_point_solid(c):
				continue
			var d := Vector2(c - cell).length_squared()
			if d < best_d:
				best_d = d
				best = c
	return best


func _build_nav() -> void:
	var n := int(SIZE / NAV_STEP)
	var step := int(NAV_STEP / CELL)
	var row_step := step * N
	_nav = AStarGrid2D.new()
	_nav.region = Rect2i(0, 0, n, n)
	_nav.cell_size = Vector2(NAV_STEP, NAV_STEP)
	_nav.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_nav.update()
	var hs := heights
	for iz in n:
		var row := iz * row_step
		for ix in n:
			var i := row + ix * step
			var h := hs[i]
			var cell := Vector2i(ix, iz)
			if h < 2.0:
				_nav.set_point_solid(cell, true)
				continue
			# 缓坡几乎不惩罚，陡坡代价陡增：公路尽量走平缓处，但不会被山体逼出大绕路
			var down := absf(hs[i + row_step] - h)
			var rough := maxf(absf(hs[i + step] - h), maxf(down, absf(hs[i + row_step + step] - h) * 0.7071))
			if ix > 0:
				rough = maxf(rough, absf(hs[i + row_step - step] - h) * 0.7071)
			rough /= NAV_STEP
			var steep := maxf(rough - 0.25, 0.0)
			_nav.set_point_weight_scale(cell, 1.0 + 10.0 * rough + 1500.0 * steep * steep)
	# 站前大道从内陆端出城，公路寻路避开铁路和街区。
	for port: Dictionary in PORTS:
		for x in range(0, CITY_END - 80, 64):
			for z in range(-352, 353, 64):
				var cell := Vector2i((port_point(port, x, z) + Vector2.ONE * HALF) / NAV_STEP)
				_nav.set_point_solid(cell, true)
	# 跑道本体禁行（只在各机场周边逐格判断）
	var reach := RUNWAY_LENGTH * 0.5 + 40.0 + NAV_STEP
	for airport: Dictionary in AIRPORTS:
		var center: Vector2 = airport.center
		var ix0 := clampi(int((center.x - reach + HALF) / NAV_STEP), 0, n - 1)
		var ix1 := clampi(int((center.x + reach + HALF) / NAV_STEP) + 1, 0, n - 1)
		var iz0 := clampi(int((center.y - reach + HALF) / NAV_STEP), 0, n - 1)
		var iz1 := clampi(int((center.y + reach + HALF) / NAV_STEP) + 1, 0, n - 1)
		for iz in range(iz0, iz1 + 1):
			for ix in range(ix0, ix1 + 1):
				if _runway_solid(Vector2(ix * NAV_STEP - HALF, iz * NAV_STEP - HALF)):
					_nav.set_point_solid(Vector2i(ix, iz), true)


## 样条平滑可能把路甩进海里：把落水点拉回上一个陆上点
func _keep_on_land(path: PackedVector2Array) -> PackedVector2Array:
	var out := path.duplicate()
	for i in out.size():
		if height_at(out[i].x, out[i].y) >= 2.0:
			continue
		if i > 0:
			out[i] = out[i - 1]
		else:
			out[i] = out[mini(1, out.size() - 1)]
	return out


## 去掉贴得太近的点，避免路面出现退化段
static func _dedupe(path: PackedVector2Array, min_step: float = 4.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in path:
		if out.is_empty() or out[out.size() - 1].distance_to(p) >= min_step:
			out.append(p)
	# 端点必须保留：它要与桥头或下一段路面相接
	if not path.is_empty():
		var last := path[path.size() - 1]
		if out[out.size() - 1].distance_to(last) > 0.01:
			out[out.size() - 1] = last
	return out


## 路面纵断面：沿线取地形高度后平滑，再限制最大纵坡（相当于挖方与填方）
func _road_profile(path: PackedVector2Array, pin_a: float, pin_b: float) -> PackedFloat32Array:
	var n := path.size()
	var h := PackedFloat32Array()
	h.resize(n)
	for i in n:
		h[i] = maxf(height_at(path[i].x, path[i].y), 2.0)
	if n < 2:
		return h
	for _pass in 4:
		var s := PackedFloat32Array()
		s.resize(n)
		for i in n:
			var acc := 0.0
			var cnt := 0
			for k in range(maxi(i - 6, 0), mini(i + 6, n - 1) + 1):
				acc += h[k]
				cnt += 1
			s[i] = acc / cnt
		h = s
		for i in range(1, n):
			var step := maxf(path[i].distance_to(path[i - 1]), 1.0)
			h[i] = clampf(h[i], h[i - 1] - 0.12 * step, h[i - 1] + 0.12 * step)
		for i in range(n - 2, -1, -1):
			var step := maxf(path[i + 1].distance_to(path[i]), 1.0)
			h[i] = clampf(h[i], h[i + 1] - 0.12 * step, h[i + 1] + 0.12 * step)
	# 两端对齐到桥面或路面端头高程：固定端头后各做一遍纵坡限制。
	# 不用「平滑过渡叠加」的办法：过渡坡会叠在原有坡道上，端头出现 30% 的陡坎。
	var cum := PackedFloat32Array()
	cum.resize(n)
	for i in range(1, n):
		cum[i] = cum[i - 1] + path[i].distance_to(path[i - 1])
	var total := cum[n - 1]
	h[0] = pin_a
	for i in range(1, n):
		var step := maxf(path[i].distance_to(path[i - 1]), 1.0)
		h[i] = clampf(h[i], h[i - 1] - 0.12 * step, h[i - 1] + 0.12 * step)
	h[n - 1] = pin_b
	for i in range(n - 2, -1, -1):
		var step := maxf(path[i + 1].distance_to(path[i]), 1.0)
		h[i] = clampf(h[i], h[i + 1] - 0.12 * step, h[i + 1] + 0.12 * step)
	# 路段太短、两端高差按 12% 接不上时，把差值沿路均摊
	var miss := pin_a - h[0]
	if absf(miss) > 0.01:
		for i in n:
			h[i] += miss * (1.0 - cum[i] / maxf(total, 1.0))
	return h


## 把地形挖填到路基：路中线两侧 CARVE_INNER 米内与路面同高，CARVE_OUTER 米外回到原地形。
## 路面边缘 10.5 米内的地形格，四角离路中线最远 33 米，所以高出路基的格点要按 CARVE_CUT
## 全挖，路面所在的地形格四角才都落在路基上，山坡不会从路面边缘穿出来。
func _carve_roads() -> void:
	var original: Dictionary[int, float] = {}
	var best_d: Dictionary[int, float] = {}
	var best_h: Dictionary[int, float] = {}
	for segment: Dictionary in route_segments:
		var path: PackedVector2Array = segment.path
		var profile: PackedFloat32Array = segment.profile
		for i in path.size() - 1:
			var a := path[i]
			var b := path[i + 1]
			var ab := b - a
			var len2 := ab.length_squared()
			if len2 < 0.01:
				continue
			var x0 := maxi(int((minf(a.x, b.x) - CARVE_OUTER_CUT + HALF) / CELL), 0)
			var x1 := mini(int((maxf(a.x, b.x) + CARVE_OUTER_CUT + HALF) / CELL) + 1, N - 1)
			var z0 := maxi(int((minf(a.y, b.y) - CARVE_OUTER_CUT + HALF) / CELL), 0)
			var z1 := mini(int((maxf(a.y, b.y) + CARVE_OUTER_CUT + HALF) / CELL) + 1, N - 1)
			for iz in range(z0, z1 + 1):
				var pz := iz * CELL - HALF
				for ix in range(x0, x1 + 1):
					var p := Vector2(ix * CELL - HALF, pz)
					var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
					var d := p.distance_to(a + ab * t)
					if d >= CARVE_OUTER_CUT:
						continue
					var idx := iz * N + ix
					if not best_d.has(idx) or d < best_d[idx]:
						if not original.has(idx):
							original[idx] = heights[idx]
						best_d[idx] = d
						best_h[idx] = lerpf(profile[i], profile[i + 1], t)
	for idx: int in best_d:
		var iz_c := idx / N
		var ix_c := idx % N
		if on_runway(ix_c * CELL - HALF, iz_c * CELL - HALF, 24.0):
			continue
		# 原来就高出路基的格点（挖方）要挖得远一些、边坡放缓，低的（填方）保持窄路堤
		var cut := original[idx] > best_h[idx]
		var inner := CARVE_CUT if cut else CARVE_INNER
		var outer := CARVE_OUTER_CUT if cut else CARVE_OUTER
		heights[idx] = lerpf(original[idx], best_h[idx], smoothstep(outer, inner, best_d[idx]))


static func _bridge_between(a: Vector2, b: Vector2) -> Variant:
	for bridge: Dictionary in BRIDGES:
		if (bridge.a == a and bridge.b == b) or (bridge.a == b and bridge.b == a):
			return bridge
	return null


## 经停点若同时是某座桥的锚点，路面端头要抬到桥面高度
func _deck_pin(p: Vector2) -> float:
	var h := height_at(p.x, p.y)
	for bridge: Dictionary in BRIDGES:
		if bridge.a == p or bridge.b == p:
			return h + float(bridge.clearance)
	return h


## 展开全部路线：陆路段求路径并算出路面纵断面，桥段留空
func plan_routes() -> void:
	route_segments = []
	for r in ROUTES.size():
		var stops: Array = ROUTES[r].stops
		for i in stops.size() - 1:
			var a: Vector2 = stops[i]
			var b: Vector2 = stops[i + 1]
			var bridge: Variant = _bridge_between(a, b)
			if bridge != null:
				route_segments.append({"route": r, "a": a, "b": b, "path": PackedVector2Array(), "profile": PackedFloat32Array(), "bridge": bridge})
				continue
			var path := _dedupe(_keep_on_land(route_path(a, b)))
			var profile := _road_profile(path, _deck_pin(a), _deck_pin(b))
			route_segments.append({"route": r, "a": a, "b": b, "path": path, "profile": profile, "bridge": null})
	_index_road_edges()


static func _road_cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / ROAD_CELL), floori(p.y / ROAD_CELL))


func _index_road_edges() -> void:
	_road_edges.clear()
	var padding := Vector2.ONE * (ROAD_HALF_WIDTH + ROAD_SHOULDER)
	for segment: Dictionary in route_segments:
		var path: PackedVector2Array = segment.path
		for i in path.size() - 1:
			var a := path[i]
			var b := path[i + 1]
			var first := _road_cell(a.min(b) - padding)
			var last := _road_cell(a.max(b) + padding)
			var edge := Vector4(a.x, a.y, b.x, b.y)
			for z in range(first.y, last.y + 1):
				for x in range(first.x, last.x + 1):
					var cell := Vector2i(x, z)
					if not _road_edges.has(cell):
						_road_edges[cell] = []
					_road_edges[cell].append(edge)


## 供路面和路肩查询；超出相邻路段的索引范围时返回 INF。
func road_distance(x: float, z: float) -> float:
	var point := Vector2(x, z)
	var cell := _road_cell(point)
	if not _road_edges.has(cell):
		return INF
	var distance_sq := INF
	for edge: Vector4 in _road_edges[cell]:
		var nearest := Geometry2D.get_closest_point_to_segment(point, Vector2(edge.x, edge.y), Vector2(edge.z, edge.w))
		distance_sq = minf(distance_sq, point.distance_squared_to(nearest))
	return sqrt(distance_sq)


func on_road(x: float, z: float) -> bool:
	return road_distance(x, z) <= ROAD_HALF_WIDTH


## 村镇落位并把地形挖填到路基（改写高度场，必须在生成网格之前完成）
func carve_routes() -> void:
	_place_towns()
	_carve_roads()


func build_routes() -> void:
	plan_routes()
	carve_routes()


## 村镇落位：吸附到最近的公路上（on_road = false 的保持原位，如孤岛渔村）
func _place_towns() -> void:
	town_sites = []
	for town: Dictionary in TOWNS:
		var c: Vector2 = town.center
		var best := c
		if town.get("on_road", true):
			var best_d := 1e18
			for segment: Dictionary in route_segments:
				for p: Vector2 in segment.path:
					var d := p.distance_squared_to(c)
					if d < best_d:
						best_d = d
						best = p
		town_sites.append({"name": town.name, "center": best, "radius": town.radius, "count": town.count, "palette": town.get("palette", "default")})


func release_build_buffers() -> void:
	_nav = null
	_clear_mask = PackedByteArray()
	_forest_mask = PackedByteArray()


## 道路与村镇占位（1 = 不长植被），与高度场同分辨率
func build_clear_mask() -> void:
	_clear_mask = PackedByteArray()
	_clear_mask.resize(N * N)
	_clear_mask.fill(0)
	for port: Dictionary in PORTS:
		for x in range(-32, CITY_END + 1, 32):
			var half_width := 320 if x <= QUAY_END or x >= CITY_END - int(port.blocks) * 96 else 48
			for z in range(-half_width, half_width + 1, 32):
				_stamp(port_point(port, x, z), 1)
		for yard: int in port.yards:
			for x in range(-128, 129, 32):
				for z in range(48, 289, 32):
					_stamp(port_point(port, absi(yard) + x, signi(yard) * z), 1)
	for segment: Dictionary in route_segments:
		for p: Vector2 in segment.path:
			_stamp(p, 2)
	for town: Dictionary in town_sites:
		var c: Vector2 = town.center
		var steps := ceili(float(town.radius) / 16.0)
		for j in range(-steps, steps + 1):
			for i in range(-steps, steps + 1):
				var off := Vector2(i, j) * 16.0
				if off.length() <= float(town.radius):
					_stamp(c + off, 1)


func _stamp(p: Vector2, radius: int) -> void:
	var cx := int((p.x + HALF) / CELL)
	var cz := int((p.y + HALF) / CELL)
	for dz in range(-radius, radius + 1):
		var iz := cz + dz
		if iz < 0 or iz >= N:
			continue
		for dx in range(-radius, radius + 1):
			var ix := cx + dx
			if ix < 0 or ix >= N:
				continue
			_clear_mask[iz * N + ix] = 1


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
	for segment: Dictionary in route_segments:
		var path: PackedVector2Array = segment.path
		for p in path:
			_mark_minimap_point(img, p, Color("#91a38a"))
	for bridge: Dictionary in BRIDGES:
		var a: Vector2 = bridge.a
		var b: Vector2 = bridge.b
		var steps := ceili(a.distance_to(b) * size * 2.0 / SIZE)
		for i in steps + 1:
			_mark_minimap_point(img, a.lerp(b, float(i) / steps), Color("#efbc76"))
	for port: Dictionary in PORTS:
		for x in range(0, RAIL_END, 16):
			_mark_minimap_point(img, port_point(port, x), Color("#e7c58d"))
		for x in range(CITY_END - int(port.blocks) * 96, CITY_END, 32):
			for z in range(-288, 289, 32):
				_mark_minimap_point(img, port_point(port, x, z), Color("#d7c5a4"))
		_mark_minimap_point(img, port.shore, Color("#75dded"))
	return img


static func _mark_minimap_point(img: Image, p: Vector2, color: Color) -> void:
	var w := img.get_width()
	var pixel := Vector2i((p + Vector2.ONE * HALF) * (w / SIZE))
	pixel.x = clampi(pixel.x, 0, w - 1)
	pixel.y = clampi(pixel.y, 0, img.get_height() - 1)
	img.set_pixelv(pixel, color)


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
