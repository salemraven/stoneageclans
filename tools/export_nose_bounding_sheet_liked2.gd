extends SceneTree
## Liked board sheet 2 (5×4, 20 noses): same layout rules as family bounding sheet.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const LIKED2 := "res://guides/nose_liked_variations_2.png"
const DEFAULT_OUT := "res://Tests/logs/nose_bounding_sheet_liked2.png"
const BOX := Color(0.82, 0.1, 0.1, 1.0)
const BADGE_FG := Color(0.55, 0.05, 0.05, 1.0)
const BADGE_BG := Color(1.0, 0.97, 0.82, 1.0)
const BADGE_BORDER := Color(0.35, 0.08, 0.08, 1.0)
const DIGIT_SCALE := 3
const GRID_COLS := 5
const GRID_ROWS := 4
const NOSE_COUNT := 20
const BOX_PAD := ProceduralNose.INK_BOUNDS_PAD_MAX
## Ignore pencil specks near cell edge (neighbor bleed on the 5×4 scan).
const INK_RADIUS_FRAC := 0.44
const _GLYPH_5X7: Dictionary = {
	0: [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
	1: [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
	2: [0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F],
	3: [0x0E, 0x11, 0x01, 0x06, 0x01, 0x11, 0x0E],
	4: [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
	5: [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
	6: [0x0E, 0x10, 0x10, 0x1E, 0x11, 0x11, 0x0E],
	7: [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
	8: [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
	9: [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
}


func _init() -> void:
	var paths := _output_paths()
	var out_png: String = paths["png"]
	var out_txt: String = paths["manifest"]
	var src := Image.load_from_file(ProjectSettings.globalize_path(LIKED2))
	if src == null or src.is_empty():
		push_error("missing liked sheet 2")
		quit(1)
	src = src.duplicate()
	src.convert(Image.FORMAT_RGBA8)
	var margin := 12
	var tile := 188
	var out_w := margin * 2 + tile * GRID_COLS
	var out_h := margin * 2 + tile * GRID_ROWS
	var out := Image.create(out_w, out_h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.94, 0.92, 0.9, 1.0))
	var manifest: PackedStringArray = PackedStringArray([
		"# nose_liked_variations_2.png — ids 1-20 row-major (5 wide). Report: nose <1-20>",
	])
	var grid_at := Vector2i(margin, margin)
	var ok := true
	for idx in NOSE_COUNT:
		var nose_id := idx + 1
		var col := idx % GRID_COLS
		var row := idx / GRID_COLS
		var ox := grid_at.x + col * tile
		var oy := grid_at.y + row * tile
		_fill(out, Rect2i(ox, oy, tile, tile), Color(0.98, 0.97, 0.95, 1.0))
		var cell := ProceduralNose.liked2_cell_rect_for_index(nose_id)
		var blit := _blit_cell(out, src, cell, ox, oy, tile)
		if blit.is_empty():
			ok = false
			push_error("empty cell nose %d" % nose_id)
			continue
		var inner := Rect2i(blit["x"], blit["y"], blit["w"], blit["h"])
		var box := ProceduralNose._pad_ink_rect_clamped(inner, BOX_PAD, Rect2i(ox, oy, tile, tile))
		_stroke_rect_cleared(out, box, BOX, 2, _is_dst_stroke)
		_paint_id_badge_inset(out, Vector2i(ox + 6, oy + 6), nose_id)
		manifest.append("nose %2d  box x=%d y=%d w=%d h=%d" % [nose_id, box.position.x, box.position.y, box.size.x, box.size.y])
	if not _verify_labels(out, grid_at, tile):
		ok = false
		push_error("LABEL_VERIFY_FAIL")
	_ensure_parent_dir(out_png)
	out.save_png(out_png)
	_write_manifest(manifest, out_txt)
	print("NOSE_BOUNDING_SHEET_LIKED2 %s ids=1..20 ok=%s" % [out_png, ok])
	quit(0 if ok else 1)


func _blit_cell(dst: Image, src: Image, cell: Rect2i, ox: int, oy: int, tile: int) -> Dictionary:
	## Same as family sheet: cream tile + stroke pixels only; bounds from drawn ink.
	var cw := cell.size.x
	var ch := cell.size.y
	var ccx := float(cw) * 0.5
	var ccy := float(ch) * 0.5
	var rad := INK_RADIUS_FRAC * float(mini(cw, ch))
	var sc := minf(float(tile - 12) / float(maxi(cw, 1)), float(tile - 12) / float(maxi(ch, 1)))
	var bw := maxi(int(float(cw) * sc), 1)
	var bh := maxi(int(float(ch) * sc), 1)
	var bx := ox + int((tile - bw) / 2)
	var by := oy + int((tile - bh) / 2)
	var min_x := bx + bw
	var max_x := bx
	var min_y := by + bh
	var max_y := by
	for ly in ch:
		for lx in cw:
			var dx_local := float(lx) - ccx
			var dy_local := float(ly) - ccy
			if dx_local * dx_local + dy_local * dy_local > rad * rad:
				continue
			var c := src.get_pixel(cell.position.x + lx, cell.position.y + ly)
			if not ProceduralNose._is_liked_board_stroke(c):
				continue
			var px_dst := bx + int(float(lx) * sc)
			var py_dst := by + int(float(ly) * sc)
			dst.set_pixel(px_dst, py_dst, c)
			min_x = mini(min_x, px_dst)
			max_x = maxi(max_x, px_dst)
			min_y = mini(min_y, py_dst)
			max_y = maxi(max_y, py_dst)
	if max_x < min_x:
		return {}
	return {"x": min_x, "y": min_y, "w": max_x - min_x + 1, "h": max_y - min_y + 1}


func _paint_id_badge_inset(img: Image, top_left: Vector2i, n: int) -> void:
	var text := str(n)
	var digit_w := 5 * DIGIT_SCALE
	var gap := 2
	var text_w := text.length() * digit_w + maxi(text.length() - 1, 0) * gap
	var text_h := 7 * DIGIT_SCALE
	var pad := 4
	var bw := text_w + pad * 2
	var bh := text_h + pad * 2
	var bx := clampi(top_left.x, 0, maxi(0, img.get_width() - bw))
	var by := clampi(top_left.y, 0, maxi(0, img.get_height() - bh))
	_stroke_rect(img, Rect2i(bx, by, bw, bh), BADGE_BORDER, 1)
	_fill(img, Rect2i(bx + 1, by + 1, bw - 2, bh - 2), BADGE_BG)
	var cx := bx + pad
	for i in text.length():
		var d: int = int(text[i])
		_paint_glyph(img, Vector2i(cx, by + pad), d, DIGIT_SCALE, BADGE_FG)
		cx += digit_w + gap


func _verify_labels(img: Image, grid_at: Vector2i, tile: int) -> bool:
	for idx in NOSE_COUNT:
		var px := grid_at.x + (idx % GRID_COLS) * tile + 10
		var py := grid_at.y + (idx / GRID_COLS) * tile + 10
		if not _pixel_near_color(img, Vector2i(px, py), BADGE_BG, 28):
			push_error("no badge at nose %d" % (idx + 1))
			return false
	return true


func _pixel_near_color(img: Image, origin: Vector2i, want: Color, radius: int) -> bool:
	for dy in radius:
		for dx in radius:
			var p := Vector2i(origin.x + dx, origin.y + dy)
			if p.x < 0 or p.y < 0 or p.x >= img.get_width() or p.y >= img.get_height():
				continue
			if _colors_close(img.get_pixel(p.x, p.y), want):
				return true
	return false


func _colors_close(a: Color, b: Color, tol: float = 0.04) -> bool:
	return absf(a.r - b.r) <= tol and absf(a.g - b.g) <= tol and absf(a.b - b.b) <= tol


func _output_paths() -> Dictionary:
	var png := ProjectSettings.globalize_path(DEFAULT_OUT)
	var args := OS.get_cmdline_args()
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size():
			png = args[i + 1]
	return {"png": png, "manifest": "%s_ids.txt" % png.get_basename()}


func _ensure_parent_dir(abs_png: String) -> void:
	DirAccess.make_dir_recursive_absolute(abs_png.get_base_dir())


func _write_manifest(lines: PackedStringArray, path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		for line in lines:
			f.store_line(line)
		f.close()


func _is_dst_stroke(c: Color) -> bool:
	if c.r > 0.92 and c.g > 0.91:
		return false
	return ProceduralNose._is_liked_board_stroke(c)


func _stroke_rect_cleared(img: Image, r: Rect2i, col: Color, t: int, is_ink: Callable) -> void:
	for i in t:
		var rr := Rect2i(r.position.x + i, r.position.y + i, r.size.x - i * 2, r.size.y - i * 2)
		if rr.size.x < 1 or rr.size.y < 1:
			break
		var x1 := mini(rr.position.x + rr.size.x, img.get_width())
		var y1 := mini(rr.position.y + rr.size.y, img.get_height())
		for x in range(rr.position.x, x1):
			_paint_if_clear(img, Vector2i(x, rr.position.y), col, is_ink)
			_paint_if_clear(img, Vector2i(x, y1 - 1), col, is_ink)
		for y in range(rr.position.y, y1):
			_paint_if_clear(img, Vector2i(rr.position.x, y), col, is_ink)
			_paint_if_clear(img, Vector2i(x1 - 1, y), col, is_ink)


func _paint_if_clear(img: Image, p: Vector2i, col: Color, is_ink: Callable) -> void:
	if p.x < 0 or p.y < 0 or p.x >= img.get_width() or p.y >= img.get_height():
		return
	if is_ink.call(img.get_pixel(p.x, p.y)):
		return
	img.set_pixel(p.x, p.y, col)


func _paint_glyph(img: Image, at: Vector2i, digit: int, scale: int, col: Color) -> void:
	if not _GLYPH_5X7.has(digit):
		return
	var rows: Array = _GLYPH_5X7[digit]
	for row in rows.size():
		var bits: int = int(rows[row]) & 0x1F
		for col_i in 5:
			if (bits >> (4 - col_i)) & 1 == 0:
				continue
			for sy in scale:
				for sx in scale:
					var p := Vector2i(at.x + col_i * scale + sx, at.y + row * scale + sy)
					if p.x >= 0 and p.y >= 0 and p.x < img.get_width() and p.y < img.get_height():
						img.set_pixel(p.x, p.y, col)


func _stroke_rect(img: Image, r: Rect2i, col: Color, t: int) -> void:
	for i in t:
		var rr := Rect2i(r.position.x + i, r.position.y + i, r.size.x - i * 2, r.size.y - i * 2)
		if rr.size.x < 1 or rr.size.y < 1:
			break
		var x1 := mini(rr.position.x + rr.size.x, img.get_width())
		var y1 := mini(rr.position.y + rr.size.y, img.get_height())
		for x in range(rr.position.x, x1):
			if rr.position.y >= 0 and rr.position.y < img.get_height():
				img.set_pixel(x, rr.position.y, col)
			if y1 - 1 >= 0 and y1 - 1 < img.get_height():
				img.set_pixel(x, y1 - 1, col)
		for y in range(rr.position.y, y1):
			if rr.position.x >= 0 and rr.position.x < img.get_width():
				img.set_pixel(rr.position.x, y, col)
			if x1 - 1 >= 0 and x1 - 1 < img.get_width():
				img.set_pixel(x1 - 1, y, col)


func _fill(img: Image, r: Rect2i, col: Color) -> void:
	for y in r.size.y:
		for x in r.size.x:
			var px := r.position.x + x
			var py := r.position.y + y
			if px >= 0 and py >= 0 and px < img.get_width() and py < img.get_height():
				img.set_pixel(px, py, col)