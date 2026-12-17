extends SceneTree
## 16 family masks + liked board + procedural samples. Red box = outside padding; never cuts ink.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const LIKED := "res://guides/nose_liked_variations_3.png"
const FAMILY_DIR := "res://assets/characters/noses_example/"
const DEFAULT_OUT := "res://Tests/logs/nose_bounding_sheet.png"
const BOX := Color(0.82, 0.1, 0.1, 1.0)
const BADGE_FG := Color(0.55, 0.05, 0.05, 1.0)
const BADGE_BG := Color(1.0, 0.97, 0.82, 1.0)
const BADGE_BORDER := Color(0.35, 0.08, 0.08, 1.0)
const DIGIT_SCALE := 3
## 5×7 bitmap glyphs (5 columns, MSB = left); rows masked to 0x1F.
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
const GRID_COLS := 4
const BOX_PAD := ProceduralNose.INK_BOUNDS_PAD_MAX
const SAMPLE_COLS := 8
const SAMPLE_CELL := 124

func _init() -> void:
	var paths := _output_paths()
	var out_png: String = paths["png"]
	var out_txt: String = paths["manifest"]
	var tile := 220
	var pad_section := 12
	var family_h := tile * GRID_COLS + pad_section
	var ref := Image.load_from_file(ProjectSettings.globalize_path(LIKED))
	var liked_h := ref.get_height() if ref != null else 0
	var sample_h := 280
	var out_w := maxi(tile * GRID_COLS, SAMPLE_COLS * SAMPLE_CELL + 24)
	var out_h := family_h + liked_h + sample_h + pad_section * 2 + 64
	var out := Image.create(out_w, out_h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.94, 0.92, 0.9, 1.0))
	var manifest: PackedStringArray = PackedStringArray([
		"# Report mistakes as: section <1|2|3> nose <1-16>",
		"# 1 = family PNG grid (top), 2 = liked board (middle), 3 = procedural (bottom)",
		"# Row-major: 1-4 top row, 5-8 second row, ... 13-16 bottom row.",
	])

	var y := pad_section + 64
	_paint_section_title(out, Vector2i(6, y - 66), "FAMILY")
	_blit_family_grid(out, Vector2i(0, y), tile, manifest)
	y += tile * GRID_COLS + pad_section

	if ref != null:
		_paint_section_title(out, Vector2i(6, y - 66), "LIKED")
		_blit_ref(out, ref, Vector2i(0, y))
		for idx in ProceduralNose.FAMILY_COUNT:
			var cell_local := ProceduralNose.liked_sheet_crop_rect_for_index(idx + 1)
			var r: Rect2i = ProceduralNose.liked_sheet_ink_rect_for_index(idx + 1, BOX_PAD)
			var cell_bottom := cell_local.position.y + cell_local.size.y
			var box_bottom := r.position.y + r.size.y
			if box_bottom > cell_bottom + BOX_PAD:
				push_warning(
					"liked nose%d box too tall bottom=%d cell_bottom=%d" % [idx + 1, box_bottom, cell_bottom]
				)
			var r_sheet := r
			r.position.y += y
			_stroke_rect_cleared(out, r, BOX, 2, ProceduralNose._is_liked_board_stroke)
			_paint_id_badge(out, r, idx + 1)
			manifest.append(
				"liked %2d  box x=%d y=%d w=%d h=%d" % [idx + 1, r_sheet.position.x, r_sheet.position.y, r_sheet.size.x, r_sheet.size.y]
			)
			print("liked nose%d ink %s" % [idx + 1, r])
		y += liked_h + pad_section

	_paint_section_title(out, Vector2i(6, y - 66), "PROC")
	_blit_sampled_grid(out, Vector2i(0, y), manifest)
	_ensure_parent_dir(out_png)
	out.save_png(out_png)
	_write_manifest(manifest, out_txt)
	print("NOSE_BOUNDING_SHEET %s" % out_png)
	print("NOSE_BOUNDING_MANIFEST %s" % out_txt)
	print("OPEN: zoom the PNG — yellow badges 1-16 on each box; big 1/2/3 = section.")
	quit(0)


func _output_paths() -> Dictionary:
	var png := ProjectSettings.globalize_path(DEFAULT_OUT)
	var args := OS.get_cmdline_args()
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size():
			png = args[i + 1]
	var base := png.get_basename()
	return {"png": png, "manifest": "%s_ids.txt" % base}


func _ensure_parent_dir(abs_png: String) -> void:
	var dir := abs_png.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir)


func _write_manifest(lines: PackedStringArray, path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		for line in lines:
			f.store_line(line)
		f.close()


func _blit_family_grid(dst: Image, at: Vector2i, tile: int, manifest: PackedStringArray) -> void:
	for idx in ProceduralNose.FAMILY_COUNT:
		var path := ProjectSettings.globalize_path("%sfamily_%d.png" % [FAMILY_DIR, idx + 1])
		var src := Image.load_from_file(path)
		if src == null:
			push_warning("missing %s" % path)
			continue
		src = src.duplicate()
		src.convert(Image.FORMAT_RGBA8)
		var col := idx % GRID_COLS
		var row := idx / GRID_COLS
		var ox := at.x + col * tile
		var oy := at.y + row * tile
		_fill(dst, Rect2i(ox, oy, tile, tile), Color(0.98, 0.97, 0.95, 1.0))
		var ink := ProceduralNose.family_mask_ink_rect(idx + 1, 0)
		var sc := minf(float(tile - 20) / float(maxi(ink.size.x, 1)), float(tile - 20) / float(maxi(ink.size.y, 1)))
		var w := maxi(int(ink.size.x * sc), 1)
		var h := maxi(int(ink.size.y * sc), 1)
		var crop := src.get_region(ink)
		crop.resize(w, h, Image.INTERPOLATE_NEAREST)
		var bx := ox + int((tile - w) / 2)
		var by := oy + int((tile - h) / 2)
		for py in h:
			for px in w:
				var c := crop.get_pixel(px, py)
				if not ProceduralNose._is_family_ink(c):
					continue
				dst.set_pixel(bx + px, by + py, c)
		var inner := ProceduralNose._ink_rect_in_region(
			dst, Rect2i(ox, oy, tile, tile), ProceduralNose._is_family_ink, 0
		)
		var box := ProceduralNose._pad_ink_rect_clamped(inner, BOX_PAD, Rect2i(ox, oy, tile, tile))
		_stroke_rect_cleared(dst, box, BOX, 2, ProceduralNose._is_family_ink)
		_paint_id_badge(dst, box, idx + 1)
		manifest.append(
			"family %2d box x=%d y=%d w=%d h=%d" % [idx + 1, box.position.x, box.position.y, box.size.x, box.size.y]
		)
		print("family%d box %s" % [idx + 1, box])


func _blit_ref(dst: Image, src: Image, at: Vector2i) -> void:
	for y in src.get_height():
		for x in src.get_width():
			dst.set_pixel(at.x + x, at.y + y, src.get_pixel(x, y))


func _blit_sampled_grid(out: Image, at: Vector2i, manifest: PackedStringArray) -> void:
	for idx in ProceduralNose.FAMILY_COUNT:
		var tex := ProceduralNose.texture_for_art_id(str(idx + 1))
		var img := tex.get_image()
		var col := idx % SAMPLE_COLS
		var row := idx / SAMPLE_COLS
		var ox := at.x + col * SAMPLE_CELL + 8
		var oy := at.y + row * SAMPLE_CELL + 8
		_fill(out, Rect2i(ox - 2, oy - 2, SAMPLE_CELL - 12, SAMPLE_CELL - 12), Color(0.86, 0.84, 0.82, 1.0))
		var sc := minf(100.0 / float(maxi(img.get_width(), 1)), 100.0 / float(maxi(img.get_height(), 1)))
		var w := maxi(int(img.get_width() * sc), 1)
		var h := maxi(int(img.get_height() * sc), 1)
		var copy := img.duplicate()
		copy.resize(w, h, Image.INTERPOLATE_NEAREST)
		var bx := ox + int((100 - w) / 2)
		var by := oy + 6
		for py in h:
			for px in w:
				if copy.get_pixel(px, py).a < 0.12:
					continue
				out.set_pixel(bx + px, by + py, Color(0.1, 0.09, 0.08, 1.0))
		var ink := ProceduralNose._ink_rect_in_region(
			copy, Rect2i(0, 0, copy.get_width(), copy.get_height()), func(c): return c.a >= 0.12, 0
		)
		var box := ProceduralNose._pad_ink_rect_clamped(
			ink, BOX_PAD, Rect2i(bx, by, w, h)
		)
		_stroke_rect_cleared(out, box, BOX, 1, func(c): return c.a >= 0.12)
		_paint_id_badge(out, box, idx + 1)
		manifest.append(
			"procedural %2d box x=%d y=%d w=%d h=%d" % [idx + 1, box.position.x, box.position.y, box.size.x, box.size.y]
		)


func _texture_ink_rect(img: Image, pad: int) -> Rect2i:
	return ProceduralNose._ink_rect_in_region(
		img, Rect2i(0, 0, img.get_width(), img.get_height()), func(c): return c.a >= 0.12, pad
	)


func _stroke_rect_cleared(img: Image, r: Rect2i, col: Color, t: int, is_ink: Callable) -> void:
	## Draw border only on non-ink pixels so red never sits on a stroke.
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


func _paint_id_badge(img: Image, box: Rect2i, n: int) -> void:
	var text := str(n)
	var digit_w := 5 * DIGIT_SCALE
	var gap := 2
	var text_w := text.length() * digit_w + maxi(text.length() - 1, 0) * gap
	var text_h := 7 * DIGIT_SCALE
	var pad := 5
	var bw := text_w + pad * 2
	var bh := text_h + pad * 2
	var bx := box.position.x
	var by := maxi(0, box.position.y - bh - 2)
	if bx + bw > img.get_width():
		bx = maxi(0, img.get_width() - bw)
	_stroke_rect(img, Rect2i(bx, by, bw, bh), BADGE_BORDER, 1)
	_fill(img, Rect2i(bx + 1, by + 1, bw - 2, bh - 2), BADGE_BG)
	var cx := bx + pad
	for i in text.length():
		var d: int = int(text[i])
		_paint_glyph(img, Vector2i(cx, by + pad), d, DIGIT_SCALE, BADGE_FG)
		cx += digit_w + gap


func _paint_section_title(img: Image, at: Vector2i, title: String) -> void:
	var sec := 1
	match title:
		"FAMILY":
			sec = 1
		"LIKED":
			sec = 2
		"PROC":
			sec = 3
		_:
			sec = 0
	_fill(img, Rect2i(at.x, at.y, 200, 6), Color(0.35, 0.08, 0.08, 1.0))
	if sec > 0:
		_fill(img, Rect2i(at.x + 8, at.y + 10, 52, 52), BADGE_BG)
		_stroke_rect(img, Rect2i(at.x + 8, at.y + 10, 52, 52), BADGE_BORDER, 1)
		_paint_glyph(img, Vector2i(at.x + 20, at.y + 22), sec, 4, BADGE_FG)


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