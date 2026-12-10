extends SceneTree
## 开发用：把飞机模型放在中性环境里从几个角度截图，检查建模与法线朝向。
## 运行：Godot --path . --resolution 1280x720 --script res://scripts/dev/model_shots.gd
## 环境变量 SHOT_DIR 指定输出目录。


class FakeData extends RefCounted:
	func normal_at(_x: float, _z: float, _eps: float = 6.0) -> Vector3:
		return Vector3.UP

	func on_runway(_x: float, _z: float, _margin: float = 0.0) -> bool:
		return true


class FakeTerrain extends Node3D:
	var data := FakeData.new()

	func surface_at(_x: float, _z: float) -> float:
		return 0.0


const Aircraft := preload("res://scripts/aircraft/aircraft.gd")
const AircraftModel := preload("res://scripts/aircraft/aircraft_model.gd")

var _cam: Camera3D
var _ac: Aircraft


func _initialize() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.60, 0.67, 0.74)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.80, 0.84, 0.90)
	env.ambient_light_energy = 0.75
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.basis = Basis.looking_at(Vector3(-0.45, -0.78, -0.42), Vector3.UP)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	root.add_child(sun)

	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400.0, 400.0)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.34, 0.36, 0.38)
	gm.roughness = 0.95
	ground.material_override = gm
	root.add_child(ground)

	var terrain := FakeTerrain.new()
	root.add_child(terrain)
	_ac = Aircraft.new()
	_ac.terrain = terrain
	root.add_child(_ac)
	_ac.reset_to(Transform3D(Basis.IDENTITY, Vector3(0.0, Aircraft.REST_HEIGHT, 0.0)), 0.0)
	var model := AircraftModel.new()
	model.aircraft = _ac
	_ac.add_child(model)

	_cam = Camera3D.new()
	_cam.far = 500.0
	_cam.near = 0.1
	_cam.fov = 50.0
	root.add_child(_cam)
	_cam.current = true
	_run.call_deferred()


func _run() -> void:
	# 等飞机在地面上停稳
	for i in 90:
		await process_frame
	var dir := OS.get_environment("SHOT_DIR")
	var shots := [
		["front_left", Vector3(-6.5, 2.0, -7.5), Vector3(0.0, 0.1, 0.0), 0.0],
		["rear_right", Vector3(6.0, 1.6, 7.5), Vector3(0.0, 0.1, 0.5), 0.0],
		["side", Vector3(-12.0, 0.6, 0.9), Vector3(0.0, 0.0, 0.9), 0.0],
		["top", Vector3(0.0, 17.0, 0.9), Vector3(0.0, 0.0, 0.9), 0.0],
		["chase", Vector3(0.0, 3.4, 13.0), Vector3(0.0, 2.4, -40.0), 0.7],
	]
	var i := 0
	for s: Array in shots:
		i += 1
		_ac.throttle = s[3]
		_cam.global_position = s[1]
		if s[0] == "top":
			_cam.basis = Basis.looking_at((s[2] as Vector3) - (s[1] as Vector3), Vector3(0.0, 0.0, -1.0))
		else:
			_cam.look_at(s[2], Vector3.UP)
		for f in 60:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		img.save_png("%s/model_%02d_%s.png" % [dir, i, s[0]])
		print("shot ", s[0])
	quit()
