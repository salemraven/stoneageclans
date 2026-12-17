extends SceneTree

const REF := "res://guides/nose_line_reference.png"

func _init() -> void:
	var path := ProjectSettings.globalize_path(REF)
	var im := Image.load_from_file(path)
	print("size ", im.get_width(), "x", im.get_height())
	var w := im.get_width()
	var h := im.get_height()
	var col_ink := PackedInt32Array()
	col_ink.resize(w)
	for y in h:
		for x in w:
			if _is_ink(im.get_pixel(x, y)):
				col_ink[x] += 1
	var gaps: Array[Vector3i] = []
	var in_gap := false
	var gap_start := 0
	for x in w:
		if col_ink[x] == 0:
			if not in_gap:
				in_gap = true
				gap_start = x
		else:
			if in_gap and x - gap_start >= 8:
				gaps.append(Vector3i(gap_start, x - 1, x - gap_start))
			in_gap = false
	print("major_gaps ", gaps)
	var segments: Array[Vector2i] = []
	var prev := 0
	for g in gaps:
		var gs := g.x
		if gs > prev:
			segments.append(Vector2i(prev, gs - 1))
		prev = g.y + 1
	if prev < w:
		segments.append(Vector2i(prev, w - 1))
	print("segments ", segments)
	for i in segments.size():
		var x0 := segments[i].x
		var x1 := segments[i].y
		var min_x := w
		var max_x := 0
		var min_y := h
		var max_y := 0
		for y in h:
			for x in range(x0, x1 + 1):
				if _is_ink(im.get_pixel(x, y)):
					min_x = mini(min_x, x)
					max_x = maxi(max_x, x)
					min_y = mini(min_y, y)
					max_y = maxi(max_y, y)
		if max_x >= min_x:
			var pad := 2
			print(
				"nose%d Rect2i(%d, %d, %d, %d) pad segment %d..%d"
				% [
					i + 1,
					maxi(0, min_x - pad),
					maxi(0, min_y - pad),
					(max_x - min_x + 1) + pad * 2,
					(max_y - min_y + 1) + pad * 2,
					x0,
					x1,
				]
			)
	var cols := [Vector2i(36, 105), Vector2i(108, 197), Vector2i(198, 306), Vector2i(308, 396), Vector2i(399, 488)]
	print("--- fixed 5 columns ---")
	for i in cols.size():
		var x0: int = cols[i].x
		var x1: int = cols[i].y
		var min_y := h
		var max_y := 0
		for y in h:
			for x in range(x0, x1 + 1):
				if _is_ink(im.get_pixel(x, y)):
					min_y = mini(min_y, y)
					max_y = maxi(max_y, y)
		var pad := 3
		print("col%d Rect2i(%d, %d, %d, %d)" % [i + 1, x0, maxi(0, min_y - pad), x1 - x0 + 1, max_y - min_y + 1 + pad * 2])
	quit(0)


func _is_ink(c: Color) -> bool:
	if c.a < 0.25:
		return false
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	return lum < 0.72