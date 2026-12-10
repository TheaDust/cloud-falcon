extends SceneTree
## 开发用：剖析地形生成（单线程 vs 线程池）。

const TerrainData := preload("res://scripts/terrain/terrain_data.gd")


func _init() -> void:
	var d := TerrainData.new()
	var n := 20000
	var t0 := Time.get_ticks_usec()
	var acc := 0.0
	for i in n:
		acc += d.sample_height(-6000.0 + i * 0.6, -6000.0 + (i % 200) * 60.0)
	var t1 := Time.get_ticks_usec()
	print("full sample: ", float(t1 - t0) / n, " us/sample")

	# 单线程跑完整高度场
	t0 = Time.get_ticks_usec()
	var rows: Array = []
	rows.resize(TerrainData.N)
	for z in TerrainData.N:
		d._gen_row(z, rows)
	t1 = Time.get_ticks_usec()
	print("single-thread generate: ", (t1 - t0) / 1000, " ms")

	# 线程池
	for run in 3:
		t0 = Time.get_ticks_usec()
		var task := WorkerThreadPool.add_group_task(d._gen_row.bind(rows), TerrainData.N, -1, true)
		WorkerThreadPool.wait_for_group_task_completion(task)
		t1 = Time.get_ticks_usec()
		print("pool generate #", run, ": ", (t1 - t0) / 1000, " ms")

	# 固定 8 个任务
	t0 = Time.get_ticks_usec()
	var task2 := WorkerThreadPool.add_group_task(d._gen_row.bind(rows), TerrainData.N, 8, true)
	WorkerThreadPool.wait_for_group_task_completion(task2)
	t1 = Time.get_ticks_usec()
	print("pool generate (8 tasks): ", (t1 - t0) / 1000, " ms")
	quit()
