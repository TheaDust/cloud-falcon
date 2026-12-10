extends SceneTree
## 开发用：验证多线程访问共享 Packed 数组 / 共享对象时的争用来源。

var hs := PackedFloat32Array()
var shared_noise := FastNoiseLite.new()
var sink := 0.0


static func read_via_param(arr: PackedFloat32Array, i: int) -> float:
	return arr[i]


func _direct(lo: int, hi: int) -> void:
	var a := hs
	var s := 0.0
	for i in range(lo, hi):
		s += a[i]
	sink = s * 0.0


func _via_param(lo: int, hi: int) -> void:
	var s := 0.0
	for i in range(lo, hi):
		s += read_via_param(hs, i)
	sink = s * 0.0


func _via_local_param(lo: int, hi: int) -> void:
	var a := hs
	var s := 0.0
	for i in range(lo, hi):
		s += read_via_param(a, i)
	sink = s * 0.0


func _via_lambda(lo: int, hi: int) -> void:
	var a := hs
	var f := func(i: int) -> float: return a[i]
	var s := 0.0
	for i in range(lo, hi):
		s += f.call(i)
	sink = s * 0.0


func _shared_noise(lo: int, hi: int) -> void:
	var s := 0.0
	for i in range(lo, hi):
		s += shared_noise.get_noise_2d(i * 0.1, i * 0.2)
	sink = s * 0.0


func _private_noise(lo: int, hi: int) -> void:
	var n := FastNoiseLite.new()
	n.frequency = 0.0004
	n.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	n.fractal_octaves = 5
	var s := 0.0
	for i in range(lo, hi):
		s += n.get_noise_2d(i * 0.1, i * 0.2)
	sink = s * 0.0


func _init() -> void:
	hs.resize(4000000)
	for i in hs.size():
		hs[i] = i * 0.5
	var tests := {
		"direct local": _direct,
		"param shared": _via_param,
		"param local": _via_local_param,
		"lambda local": _via_lambda,
		"shared noise": _shared_noise,
		"private noise": _private_noise,
	}
	for name in tests:
		for nt in [1, 8, 14]:
			var per: int = hs.size() / nt
			var ths: Array[Thread] = []
			var t0 := Time.get_ticks_usec()
			var fn: Callable = tests[name]
			for t in nt:
				var th := Thread.new()
				th.start(fn.bind(t * per, (t + 1) * per))
				ths.append(th)
			for th in ths:
				th.wait_to_finish()
			print(name, " threads=", nt, " ms=", (Time.get_ticks_usec() - t0) / 1000)
	quit()
