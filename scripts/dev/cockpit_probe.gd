extends SceneTree
## 开发用：把飞机模型放到座舱机位，逐个网格计算屏幕投影范围，定位挡住视线的部件。
## 运行：Godot --headless --path . --script res://scripts/dev/cockpit_probe.gd

const AircraftModel := preload("res://scripts/aircraft/aircraft_model.gd")
const Cockpit := preload("res://scripts/aircraft/cockpit.gd")

const FOV := 83.0
const NEAR := 0.12
const W := 1600.0
const H := 900.0


var _m: AircraftModel
var _cam: Camera3D


func _initialize() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	_m = AircraftModel.new()
	holder.add_child(_m)
	_cam = Camera3D.new()
	_cam.position = Cockpit.EYE
	_cam.rotation.x = atan(-0.07)
	_cam.fov = FOV
	_cam.near = NEAR
	holder.add_child(_cam)
	_cam.current = true
	_run.call_deferred()


func _run() -> void:
	await process_frame
	# 飞行中的状态：桨盘显示、桨叶隐藏
	_m._disc.visible = true
	_m._blades.visible = false
	_report(_m, _cam, "座舱盖显示")
	_m.hide_canopy = true
	print("hide_canopy=", _m.hide_canopy, "  canopy.visible=", _m._canopy.visible)
	_report(_m, _cam, "座舱盖隐藏")
	quit()


func _report(node: Node, cam: Camera3D, title: String) -> void:
	print("=== ", title, " ===")
	var inv := cam.global_transform.affine_inverse()
	var k := (H * 0.5) / tan(deg_to_rad(FOV * 0.5))
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var path := str(node.get_path_to(mi))
			if not mi.is_visible_in_tree():
				print("  %-22s 隐藏" % path)
				continue
			var xf := inv * mi.global_transform
			var lo := Vector2(1e9, 1e9)
			var hi := Vector2(-1e9, -1e9)
			var front := 0
			var total := 0
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var pts := PackedVector3Array(verts)
				var idx = arr[Mesh.ARRAY_INDEX]
				if idx != null and idx.size() >= 3:
					var index: PackedInt32Array = idx
					for i in range(0, index.size() - 2, 3):
						pts.append((verts[index[i]] + verts[index[i + 1]] + verts[index[i + 2]]) / 3.0)
				for v in pts:
					total += 1
					var c := xf * v
					if c.z > -NEAR:
						continue
					front += 1
					var sx := W * 0.5 + c.x / -c.z * k
					var sy := H * 0.5 - c.y / -c.z * k
					lo.x = minf(lo.x, sx)
					lo.y = minf(lo.y, sy)
					hi.x = maxf(hi.x, sx)
					hi.y = maxf(hi.y, sy)
			if front == 0:
				print("  %-22s 无近平面外的采样（共 %d）" % [path, total])
			else:
				print("  %-22s 屏幕 x[%5.0f, %5.0f] y[%5.0f, %5.0f]  可见采样 %d/%d" % [path, lo.x, hi.x, lo.y, hi.y, front, total])
