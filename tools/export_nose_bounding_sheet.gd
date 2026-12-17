extends SceneTree
## 16 family masks + liked board + procedural samples. Red box = outside padding; never cuts ink.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const LIKED := "res://guides/nose_liked_variations_3.png"
const FAMILY_DIR := "res://assets/characters/noses_example/"
const OUT := "/opt/cursor/artifacts/nose_bounding_sheet.png"
const BOX := Color(0.82, 0.1, 0.1, 1.0)
const GRID_COLS := 4
const BOX_PAD := ProceduralNose.INK_BOUNDS_PAD_MAX
const SAMPLE_COLS := 8
const SAMPLE_CELL := 124

func _init() -> void:
	var tile := 220
	var pad_section := 12
	var family_h := tile * GRID_COLS + pad_section
	var ref := Image.load_from_file(ProjectSettings.globalize_path(LIKED))
	var liked_h := ref.get_height() if ref != null else 0
	var sample_h := 280
	var out_w := maxi(tile * GRID_COLS, SAMPLE_COLS * SAMPLE_CELL + 24)
	var out_h := family_h + liked_h + sample_h + pad_section * 2
	var out := Image.create(out_w, out_h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.94, 0.92, 0.9, 1.0))

	var y := pad_section
	_blit_family_grid(out, Vector2i(0, y), tile)
	y += tile * GRID_COLS + pad_section

	if ref != null:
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
			r.position.y += y
			_stroke_rect_cleared(out, r, BOX, 2, ProceduralNose._is_liked_board_stroke)
			_label_num(out, r, idx + 1)
			print("liked nose%d ink %s" % [idx + 1, r])
		y += liked_h + pad_section

	_blit_sampled_grid(out, Vector2i(0, y))
	out.save_png(OUT)
	print("NOSE_BOUNDING_SHEET %s (16 families + liked ink boxes + samples)" % OUT)
	quit(0)


func _blit_family_grid(dst: Image, at: Vector2i, tile: int) -> void:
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
		_label_num(dst, box, idx + 1)
		print("family%d box %s" % [idx + 1, box])


func _blit_ref(dst: Image, src: Image, at: Vector2i) -> void:
	for y in src.get_height():
		for x in src.get_width():
			dst.set_pixel(at.x + x, at.y + y, src.get_pixel(x, y))


func _blit_sampled_grid(out: Image, at: Vector2i) -> void:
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
		var region := Rect2i(bx, by, w, h)
		var box := _texture_ink_rect(copy, BOX_PAD)
		box.position += Vector2i(bx, by)
		_stroke_rect_cleared(out, box, BOX, 1, func(c): return c.a >= 0.12)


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


func _label_num(img: Image, r: Rect2i, n: int) -> void:
	var p := Vector2i(r.position.x + 4, r.position.y + 4)
	for i in 20:
		if p.x + i < img.get_width() and p.y < img.get_height():
			img.set_pixel(p.x + i, p.y, BOX)


func _fill(img: Image, r: Rect2i, col: Color) -> void:
	for y in r.size.y:
		for x in r.size.x:
			var px := r.position.x + x
			var py := r.position.y + y
			if px >= 0 and py >= 0 and px < img.get_width() and py < img.get_height():
				img.set_pixel(px, py, col)