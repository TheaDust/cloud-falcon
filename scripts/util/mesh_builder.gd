extends RefCounted
## 程序化建模小工具：超椭圆截面环、蒙皮放样、NACA 对称翼型的翼面。
##
## 绕序约定：每「行」内的点按逆时针排列（从行进方向的反方向看），行序列沿行进方向推进时，
## 生成的三角形从外侧看是顺时针（Godot 的正面）。反手系时传 flip = true。

## 超椭圆截面环：XY 平面内逆时针（从 +Z 看）。
static func ring(center: Vector3, rx: float, ry: float, n: int, power: float = 2.0) -> PackedVector3Array:
	var pts := PackedVector3Array()
	pts.resize(n)
	var e := 2.0 / power
	for j in n:
		var a := TAU * float(j) / n
		var c := cos(a)
		var s := sin(a)
		pts[j] = center + Vector3(rx * signf(c) * pow(absf(c), e), ry * signf(s) * pow(absf(s), e), 0.0)
	return pts


## 粒子用的柔边方片（径向渐变贴图）
static func soft_quad() -> QuadMesh:
	var tex := GradientTexture2D.new()
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	tex.gradient = g
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	q.material = soft_material()
	return q


## 粒子用的无光照、始终朝向相机、颜色取自粒子渐变的材质
static func soft_material() -> StandardMaterial3D:
	var tex := GradientTexture2D.new()
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	tex.gradient = g
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = tex
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return m


static func _tri3(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color) -> void:
	st.set_color(ca)
	st.add_vertex(a)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_color(cc)
	st.add_vertex(c)


static func _reversed(arr: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(arr.size())
	for i in arr.size():
		out[i] = arr[arr.size() - 1 - i]
	return out


## 扇形封口。reversed = false 时法线朝「行行进方向的反方向」……即与 strip 的起始端一致。
static func cap(st: SurfaceTool, pts: PackedVector3Array, color: Color, reversed: bool, smooth: int = 3) -> void:
	st.set_smooth_group(smooth)
	var c := Vector3.ZERO
	for p in pts:
		c += p
	c /= pts.size()
	var n := pts.size()
	for j in n:
		var p0 := pts[j]
		var p1 := pts[(j + 1) % n]
		if reversed:
			_tri3(st, c, p1, p0, color, color, color)
		else:
			_tri3(st, c, p0, p1, color, color, color)


## 把一串「行」（每行点数相同）连成蒙皮。
## closed：每行首尾相接成环；cap_start / cap_end：两端用扇形封口（仅 closed 时有效）。
static func strip(st: SurfaceTool, rows: Array, colors: Array, closed: bool, cap_start: bool, cap_end: bool, flip: bool = false, smooth: int = 0) -> void:
	st.set_smooth_group(smooth)
	var n: int = (rows[0] as PackedVector3Array).size()
	var segs := n if closed else n - 1
	for i in rows.size() - 1:
		var a: PackedVector3Array = rows[i]
		var b: PackedVector3Array = rows[i + 1]
		var ca: Color = colors[i]
		var cb: Color = colors[i + 1]
		for j in segs:
			var j2 := (j + 1) % n
			var a0 := a[j]
			var a1 := a[j2]
			var b0 := b[j]
			var b1 := b[j2]
			if flip:
				_tri3(st, a0, a1, b1, ca, ca, cb)
				_tri3(st, a0, b1, b0, ca, cb, cb)
			else:
				_tri3(st, a0, b1, a1, ca, cb, ca)
				_tri3(st, a0, b0, b1, ca, cb, cb)
	if closed:
		if cap_start:
			cap(st, rows[0], colors[0], not flip)
		if cap_end:
			cap(st, rows[rows.size() - 1], colors[colors.size() - 1], flip)


## 翼面。stations：根 → 梢，每项 {le: 前缘点, chord: 弦长, t: 相对厚度, c: 颜色}。
## 弦向固定为 +Z，up 为厚度方向；flip 用于右翼这类反手系（行进方向 = +X）。
static func wing(st: SurfaceTool, stations: Array, up: Vector3, flip: bool, k: int = 12) -> Array:
	var lower_rows := []
	var upper_rows := []
	var colors := []
	for s: Dictionary in stations:
		var le: Vector3 = s.le
		var chord: float = s.chord
		var tr: float = s.t
		var lower := PackedVector3Array()
		var upper := PackedVector3Array()
		for i in k:
			var x := 0.5 * (1.0 - cos(PI * i / (k - 1)))  # 余弦分布：前缘更密
			var yt := 5.0 * tr * (0.2969 * sqrt(x) - 0.1260 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1036 * x * x * x * x)
			lower.append(le + Vector3(0.0, 0.0, x * chord) - up * (yt * chord))
			upper.append(le + Vector3(0.0, 0.0, x * chord) + up * (yt * chord))
		lower_rows.append(lower)
		upper_rows.append(_reversed(upper))
		colors.append(s.c)
	# 下表面：前缘 → 后缘；上表面：后缘 → 前缘。分属不同平滑组，后缘保持锐利。
	strip(st, lower_rows, colors, false, false, false, flip, 1)
	strip(st, upper_rows, colors, false, false, false, flip, 2)
	# 翼尖封口
	var last: int = stations.size() - 1
	var loop := PackedVector3Array()
	loop.append_array(lower_rows[last])
	var up_last: PackedVector3Array = upper_rows[last]
	for i in range(1, up_last.size() - 1):
		loop.append(up_last[i])
	cap(st, loop, colors[last], flip)
	return upper_rows
