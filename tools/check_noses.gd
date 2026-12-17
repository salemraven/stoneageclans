extends SceneTree
## One command: column boxes + bleed + ref vs sampled PNGs → Tests/logs/nose_check/

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const REF := "res://guides/nose_line_reference.png"
const OUT_DIR := "res://Tests/logs/nose_check"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var ok := true
	ok = _check_family_tips() and ok
	ok = _export_column_crops() and ok
	ok = _export_ref_vs_sampled() and ok
	ok = _export_five_on_tan() and ok
	if not ok:
		push_error("NOSE_CHECK_FAIL see %s" % OUT_DIR)
		quit(1)
	print("NOSE_CHECK_PASS open %s" % OUT_DIR)
	quit(0)


func _check_family_tips() -> bool:
	var pass_all := true
	for id in range(1, ProceduralNose.FAMILY_COUNT + 1):
		var sid := str(id)
		if not ProceduralNose.tip_margin_ok(sid):
			push_error("family %s tip margin %d" % [sid, ProceduralNose.tip_margin_right_px(sid)])
			pass_all = false
		else:
			print("family%d tip_r=%d ok" % [id, ProceduralNose.tip_margin_right_px(sid)])
	return pass_all


func _export_column_crops() -> bool:
	var ref := Image.load_from_file(ProjectSettings.globalize_path(REF))
	if ref == null:
		push_error("missing reference png")
		return false
	var pass_all := true
	for col in ProceduralNose._REF_CROP_RECTS.size():
		var r: Rect2i = ProceduralNose._REF_CROP_RECTS[col]
		var crop := _ink_crop(ref, r)
		crop.save_png(OUT_DIR + "/crop_col%d.png" % (col + 1))
		var specks := _left_specks(crop)
		var max_x := _ink_max_x(crop)
		var raw_tip_margin := r.size.x - 1 - max_x
		var tip_margin := ProceduralNose.tip_margin_right_px(str(col + 1))
		var line := "col%d box=%s ink=%d left_specks=%d raw_tip_r=%d tex_tip_r=%d" % [
			col + 1, r, _ink_n(crop), specks, raw_tip_margin, tip_margin
		]
		if specks > 2:
			push_error(line + " BLEED?")
			pass_all = false
		elif not ProceduralNose.tip_margin_ok(str(col + 1)):
			push_error(line + " TIP_CLIP?")
			pass_all = false
		else:
			print(line + " ok")
	return pass_all


func _ink_max_x(img: Image) -> int:
	var max_x := -1
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.2:
				max_x = maxi(max_x, x)
	return max_x


func _export_ref_vs_sampled() -> bool:
	var ref := Image.load_from_file(ProjectSettings.globalize_path(REF))
	var out := Image.create(520, 150, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.92, 0.9, 0.88, 1))
	var strip := ref.duplicate()
	strip.resize(505, 56, Image.INTERPOLATE_BILINEAR)
	for y in 56:
		for x in 505:
			out.set_pixel(x, y + 4, strip.get_pixel(x, y))
	for i in 5:
		var sampled := ProceduralNose.texture_for_art_id(str(i + 1)).get_image()
		_blit_center(out, sampled, Vector2i(52 + i * 100, 115), 44)
	out.save_png(OUT_DIR + "/ref_vs_sampled.png")
	return true


func _blit_center(dst: Image, src: Image, c: Vector2i, max_s: int) -> void:
	var s := src.duplicate()
	var sc := minf(float(max_s) / float(maxi(s.get_width(), 1)), float(max_s) / float(maxi(s.get_height(), 1)))
	var w := maxi(int(roundf(float(s.get_width()) * sc)), 1)
	var h := maxi(int(roundf(float(s.get_height()) * sc)), 1)
	s.resize(w, h, Image.INTERPOLATE_NEAREST)
	var ox := c.x - w / 2
	var oy := c.y - h / 2
	for y in h:
		for x in w:
			var cpx: Color = s.get_pixel(x, y)
			if cpx.a < 0.08:
				continue
			var dx := ox + x
			var dy := oy + y
			if dx < 0 or dy < 0 or dx >= dst.get_width() or dy >= dst.get_height():
				continue
			dst.set_pixel(dx, dy, Color(0.12, 0.1, 0.09, 1.0))


func _export_five_on_tan() -> bool:
	var h := 80
	var out := Image.create(5 * 90, h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.12, 0.11, 0.10, 1))
	for i in 5:
		var tex := ProceduralNose.texture_for_art_id(str(i + 1))
		_blit_fit(out, tex.get_image(), Vector2i(i * 90 + 4, 4), 82)
	out.save_png(OUT_DIR + "/sampled_1_to_5.png")
	return true


func _ink_crop(ref: Image, r: Rect2i) -> Image:
	var crop := Image.create(r.size.x, r.size.y, false, Image.FORMAT_RGBA8)
	crop.fill(Color(0, 0, 0, 0))
	for y in r.size.y:
		for x in r.size.x:
			if _is_ink(ref.get_pixel(r.position.x + x, r.position.y + y)):
				crop.set_pixel(x, y, Color(0, 0, 0, 1))
	return crop


func _blit_fit(dst: Image, src: Image, at: Vector2i, max_w: int) -> void:
	if src == null or src.is_empty():
		return
	var scale := float(max_w) / float(maxi(src.get_width(), 1))
	var tw := maxi(int(src.get_width() * scale), 1)
	var th := maxi(int(src.get_height() * scale), 1)
	var copy := src.duplicate()
	copy.resize(tw, th, Image.INTERPOLATE_NEAREST)
	for y in th:
		for x in tw:
			if at.x + x >= dst.get_width() or at.y + y >= dst.get_height():
				continue
			var c: Color = copy.get_pixel(x, y)
			if c.a < 0.1:
				continue
			dst.set_pixel(at.x + x, at.y + y, Color(1, 1, 1, 1) if c.a > 0.5 else c)


func _is_ink(c: Color) -> bool:
	if c.a < 0.25:
		return false
	return (c.r * 0.299 + c.g * 0.587 + c.b * 0.114) < 0.72


func _ink_n(img: Image) -> int:
	var n := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.2:
				n += 1
	return n


func _left_specks(img: Image) -> int:
	var w := img.get_width()
	var margin := w / 5
	var visited := PackedByteArray()
	visited.resize(w * img.get_height())
	var specks := 0
	for y in img.get_height():
		for x in margin:
			if img.get_pixel(x, y).a < 0.2:
				continue
			var idx := y * w + x
			if visited[idx]:
				continue
			var mass := _flood(img, visited, x, y)
			if mass > 0 and mass < 12:
				specks += 1
	return specks


func _flood(img: Image, visited: PackedByteArray, sx: int, sy: int) -> int:
	var w := img.get_width()
	var h := img.get_height()
	var stack: Array[Vector2i] = [Vector2i(sx, sy)]
	var mass := 0
	while not stack.is_empty():
		var p: Vector2i = stack.pop_back()
		var idx: int = p.y * w + p.x
		if visited[idx]:
			continue
		if img.get_pixel(p.x, p.y).a < 0.2:
			continue
		visited[idx] = 1
		mass += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = p.x + d.x
			var ny: int = p.y + d.y
			if nx < 0 or ny < 0 or nx >= w or ny >= h:
				continue
			stack.append(Vector2i(nx, ny))
	return mass