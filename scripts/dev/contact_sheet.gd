extends SceneTree
## 开发用：把若干 PNG 拼成一张联系表，或裁剪放大某一张，方便一次看多张截图。
## 用法：Godot --headless --path . --script res://scripts/dev/contact_sheet.gd -- out.png cols cellw cellh [--crop x,y,w,h] in1.png in2.png ...


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 5:
		print("usage: -- out.png cols cellw cellh [--crop x,y,w,h] in1.png ...")
		quit(1)
		return
	var out_path := args[0]
	var cols := int(args[1])
	var cell_w := int(args[2])
	var cell_h := int(args[3])
	var crop := Rect2i()
	var inputs: Array[String] = []
	var i := 4
	while i < args.size():
		if args[i] == "--crop" and i + 1 < args.size():
			var p := args[i + 1].split(",")
			crop = Rect2i(int(p[0]), int(p[1]), int(p[2]), int(p[3]))
			i += 2
		else:
			inputs.append(args[i])
			i += 1
	var rows := int(ceil(inputs.size() / float(cols)))
	var sheet := Image.create(cols * cell_w, rows * cell_h, false, Image.FORMAT_RGB8)
	sheet.fill(Color(0.1, 0.1, 0.1))
	for k in inputs.size():
		var img := Image.load_from_file(inputs[k])
		if img == null:
			print("cannot load ", inputs[k])
			continue
		img.convert(Image.FORMAT_RGB8)
		if crop.size.x > 0:
			img = img.get_region(crop)
		img.resize(cell_w, cell_h, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(img, Rect2i(0, 0, cell_w, cell_h), Vector2i((k % cols) * cell_w, (k / cols) * cell_h))
	sheet.save_png(out_path)
	print("sheet ", out_path, " ", sheet.get_width(), "x", sheet.get_height())
	quit()
