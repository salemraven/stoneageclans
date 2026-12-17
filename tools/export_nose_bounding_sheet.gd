extends SceneTree
## Reference sheet + crop rects + ink bounds + sampled noses — for boundary debugging.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const REF := "res://guides/nose_line_reference.png"
const SCALE := 2
const OUT := "/opt/cursor/artifacts/nose_bounding_sheet.png"

const COLORS := {
	"crop_current": Color(1.0, 0.15, 0.15, 1.0),
	"ink_in_crop": Color(0.1, 0.95, 0.25, 1.0),
	"blob5": Color(0.95, 0.2, 0.95, 1.0),
	"proposed": Color(0.2, 0.55, 1.0, 1.0),
}

func _init() -> void:
	var ref := Image.load_from_file(ProjectSettings.globalize_path(REF))
	if ref == null:
		push_error("missing ref")
		quit(1)
	var rw := ref.get_width() * SCALE
	var rh := ref.get_height() * SCALE + 220
	var out := Image.create(rw, rh, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.94, 0.92, 0.9, 1.0))
	_blit_ref_scaled(out, ref, Vector2i(0, 0), SCALE)
	_draw_current_crop_rects(out, SCALE)
	_draw_ink_bounds_in_crops(out, ref, SCALE)
	var blobs := _five_left_to_right_ink_blobs(ref)
	for i in blobs.size():
		_stroke_rect(out, _scale_rect(blobs[i], SCALE), COLORS.blob5, 2)
		print("blob%d ink %s" % [i + 1, blobs[i]])
	_draw_proposed_from_blobs(out, blobs, SCALE)
	_blit_sampled_strip(out, Vector2i(0, ref.get_height() * SCALE + 12))
	out.save_png(OUT)
	print("NOSE_BOUNDING_SHEET %s" % OUT)
	quit(0)


func _draw_current_crop_rects(out: Image, sc: int) -> void:
	for i in ProceduralNose._REF_CROP_RECTS.size():
		var r: Rect2i = ProceduralNose._REF_CROP_RECTS[i]
		_stroke_rect(out, _scale_rect(r, sc), COLORS.crop_current, maxi(2, sc))
		_label(out, Vector2i(r.position.x * sc + 4, r.position.y * sc - 4), "crop%d" % (i + 1), COLORS.crop_current)


func _draw_ink_bounds_in_crops(out: Image, ref: Image, sc: int) -> void:
	for i in ProceduralNose._REF_CROP_RECTS.size():
		var r: Rect2i = ProceduralNose._REF_CROP_RECTS[i]
		var tight := _ink_bounds_in_region(ref, r)
		if tight.size.x < 1:
			continue
		_stroke_rect(out, _scale_rect(tight, sc), COLORS.ink_in_crop, maxi(1, sc))


func _draw_proposed_from_blobs(out: Image, blobs: Array, sc: int) -> void:
	for i in blobs.size():
		var b: Rect2i = blobs[i]
		var pad := 3
		var prop := Rect2i(
			maxi(0, b.position.x - pad),
			maxi(0, b.position.y - pad),
			b.size.x + pad * 2,
			b.size.y + pad * 2
		)
		_stroke_rect(out, _scale_rect(prop, sc), COLORS.proposed, maxi(2, sc))
		_label(out, Vector2i(prop.position.x * sc, prop.position.y * sc - 6), "use%d" % (i + 1), COLORS.proposed)


func _blit_sampled_strip(out: Image, at: Vector2i) -> void:
	for i in 5:
		var tex := ProceduralNose.texture_for_art_id(str(i + 1))
		var img := tex.get_image()
		var used := img.get_used_rect()
		var cell := 110
		var ox := at.x + i * cell + 8
		var oy := at.y + 8
		_fill_rect(out, Rect2i(ox - 4, oy - 4, cell - 8, 100), Color(0.85, 0.83, 0.8, 1.0))
		_stroke_rect(out, Rect2i(ox - 4, oy - 4, cell - 8, 100), Color(0.4, 0.38, 0.36, 1.0), 1)
		var sc := minf(90.0 / float(maxi(img.get_width(), 1)), 90.0 / float(maxi(img.get_height(), 1)))
		var w := maxi(int(img.get_width() * sc), 1)
		var h := maxi(int(img.get_height() * sc), 1)
		var copy := img.duplicate()
		copy.resize(w, h, Image.INTERPOLATE_NEAREST)
		var bx := ox + (90 - w) / 2
		var by := oy + 4
		for y in h:
			for x in w:
				var c: Color = copy.get_pixel(x, y)
				if c.a < 0.1:
					continue
				out.set_pixel(bx + x, by + y, Color(0.12, 0.1, 0.09, 1.0))
		if used.size.x > 0:
			var ub := Rect2i(bx + int(used.position.x * sc), by + int(used.position.y * sc), int(used.size.x * sc), int(used.size.y * sc))
			_stroke_rect(out, ub, COLORS.ink_in_crop, 1)
		_label(out, Vector2i(ox, oy + 92), "id%d" % (i + 1), Color(0.2, 0.2, 0.2, 1.0))


func _five_left_to_right_ink_blobs(ref: Image) -> Array:
	var comps := _all_ink_components(ref)
	comps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["min_x"]) < int(b["min_x"]))
	# Merge tiny fragments into nearest neighbor by x
	var merged: Array[Dictionary] = []
	for c in comps:
		if float(c["mass"]) < 12.0 and merged.size() > 0:
			var last: Dictionary = merged[merged.size() - 1]
			if int(c["min_x"]) - int(last["max_x"]) < 24:
				_merge_comp(last, c)
				merged[merged.size() - 1] = last
				continue
		merged.append(c)
	if merged.size() <= 5:
		return _comps_to_rects(merged)
	merged.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["mass"]) > float(b["mass"]))
	merged.resize(5)
	merged.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["min_x"]) < int(b["min_x"]))
	return _comps_to_rects(merged)


func _comps_to_rects(comps: Array) -> Array:
	var rects: Array = []
	for c in comps:
		rects.append(Rect2i(int(c["min_x"]), int(c["min_y"]), int(c["max_x"]) - int(c["min_x"]) + 1, int(c["max_y"]) - int(c["min_y"]) + 1))
	return rects


func _merge_comp(into: Dictionary, other: Dictionary) -> void:
	into["min_x"] = mini(int(into["min_x"]), int(other["min_x"]))
	into["max_x"] = maxi(int(into["max_x"]), int(other["max_x"]))
	into["min_y"] = mini(int(into["min_y"]), int(other["min_y"]))
	into["max_y"] = maxi(int(into["max_y"]), int(other["max_y"]))
	into["mass"] = float(into["mass"]) + float(other["mass"])


func _all_ink_components(img: Image) -> Array:
	var w := img.get_width()
	var h := img.get_height()
	var visited := PackedByteArray()
	visited.resize(w * h)
	var out: Array = []
	for y in h:
		for x in w:
			if visited[y * w + x] != 0:
				continue
			if not _is_ink(img.get_pixel(x, y)):
				continue
			var comp := _flood(img, visited, x, y)
			if float(comp["mass"]) > 6.0:
				out.append(comp)
	return out


func _flood(img: Image, visited: PackedByteArray, sx: int, sy: int) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var stack: Array[Vector2i] = [Vector2i(sx, sy)]
	var mass := 0.0
	var min_x := sx
	var max_x := sx
	var min_y := sy
	var max_y := sy
	while stack.size() > 0:
		var p: Vector2i = stack.pop_back()
		var idx := p.y * w + p.x
		if visited[idx]:
			continue
		if not _is_ink(img.get_pixel(p.x, p.y)):
			continue
		visited[idx] = 1
		mass += 1.0
		min_x = mini(min_x, p.x)
		max_x = maxi(max_x, p.x)
		min_y = mini(min_y, p.y)
		max_y = maxi(max_y, p.y)
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = p.x + d.x
			var ny: int = p.y + d.y
			if nx < 0 or ny < 0 or nx >= w or ny >= h:
				continue
			stack.append(Vector2i(nx, ny))
	return {"mass": mass, "min_x": min_x, "max_x": max_x, "min_y": min_y, "max_y": max_y}


func _ink_bounds_in_region(ref: Image, r: Rect2i) -> Rect2i:
	var min_x := r.size.x
	var max_x := 0
	var min_y := r.size.y
	var max_y := 0
	for y in r.size.y:
		for x in r.size.x:
			if not _is_ink(ref.get_pixel(r.position.x + x, r.position.y + y)):
				continue
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
	if max_x < min_x:
		return Rect2i()
	return Rect2i(r.position.x + min_x, r.position.y + min_y, max_x - min_x + 1, max_y - min_y + 1)


func _blit_ref_scaled(dst: Image, src: Image, at: Vector2i, sc: int) -> void:
	var copy := src.duplicate()
	copy.resize(src.get_width() * sc, src.get_height() * sc, Image.INTERPOLATE_NEAREST)
	for y in copy.get_height():
		for x in copy.get_width():
			dst.set_pixel(at.x + x, at.y + y, copy.get_pixel(x, y))


func _scale_rect(r: Rect2i, sc: int) -> Rect2i:
	return Rect2i(r.position.x * sc, r.position.y * sc, r.size.x * sc, r.size.y * sc)


func _stroke_rect(img: Image, r: Rect2i, col: Color, t: int) -> void:
	for i in t:
		var rr := Rect2i(r.position.x + i, r.position.y + i, r.size.x - i * 2, r.size.y - i * 2)
		if rr.size.x < 1 or rr.size.y < 1:
			break
		for x in range(rr.position.x, rr.position.x + rr.size.x):
			img.set_pixel(x, rr.position.y, col)
			img.set_pixel(x, rr.position.y + rr.size.y - 1, col)
		for y in range(rr.position.y, rr.position.y + rr.size.y):
			img.set_pixel(rr.position.x, y, col)
			img.set_pixel(rr.position.x + rr.size.x - 1, y, col)


func _fill_rect(img: Image, r: Rect2i, col: Color) -> void:
	for y in r.size.y:
		for x in r.size.x:
			var px := r.position.x + x
			var py := r.position.y + y
			if px >= 0 and py >= 0 and px < img.get_width() and py < img.get_height():
				img.set_pixel(px, py, col)


func _label(img: Image, pos: Vector2i, _text: String, col: Color) -> void:
	for i in 20:
		img.set_pixel(pos.x + i, pos.y, col)


func _is_ink(c: Color) -> bool:
	if c.a < 0.25:
		return false
	return (c.r * 0.299 + c.g * 0.587 + c.b * 0.114) < 0.72