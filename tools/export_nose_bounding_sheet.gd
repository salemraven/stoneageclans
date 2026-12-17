extends SceneTree
## 4×4 liked sheet (16 noses): one crop box per cell + sampled row.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const LIKED := "res://guides/nose_liked_variations_3.png"
const SCALE := 1
const OUT := "/opt/cursor/artifacts/nose_bounding_sheet.png"
const BOX := Color(0.82, 0.1, 0.1, 1.0)

func _init() -> void:
	var ref := Image.load_from_file(ProjectSettings.globalize_path(LIKED))
	if ref == null:
		push_error("missing liked sheet")
		quit(1)
	var top_h := ref.get_height() * SCALE
	var bottom_h := 280
	var out := Image.create(ref.get_width() * SCALE, top_h + bottom_h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.94, 0.92, 0.9, 1.0))
	_blit_ref(out, ref, Vector2i(0, 0), SCALE)
	for idx in ProceduralNose.FAMILY_COUNT:
		var r: Rect2i = ProceduralNose.liked_sheet_crop_rect_for_index(idx + 1)
		_stroke_rect(out, _scale_rect(r, SCALE), BOX, 2)
		_label_num(out, r, SCALE, idx + 1)
		print("nose%d cell %s" % [idx + 1, r])
	_blit_sampled_grid(out, Vector2i(0, top_h + 8))
	out.save_png(OUT)
	print("NOSE_BOUNDING_SHEET %s (16 cells)" % OUT)
	quit(0)


func _blit_ref(dst: Image, src: Image, at: Vector2i, sc: int) -> void:
	if sc == 1:
		for y in src.get_height():
			for x in src.get_width():
				dst.set_pixel(at.x + x, at.y + y, src.get_pixel(x, y))
		return
	var copy := src.duplicate()
	copy.resize(src.get_width() * sc, src.get_height() * sc, Image.INTERPOLATE_NEAREST)
	for y in copy.get_height():
		for x in copy.get_width():
			dst.set_pixel(at.x + x, at.y + y, copy.get_pixel(x, y))


func _blit_sampled_grid(out: Image, at: Vector2i) -> void:
	var cols := 8
	var cell := 124
	for idx in ProceduralNose.FAMILY_COUNT:
		var tex := ProceduralNose.texture_for_art_id(str(idx + 1))
		var img := tex.get_image()
		var col := idx % cols
		var row := idx / cols
		var ox := at.x + col * cell + 8
		var oy := at.y + row * cell + 8
		_fill(out, Rect2i(ox - 2, oy - 2, cell - 12, cell - 12), Color(0.86, 0.84, 0.82, 1.0))
		var sc := minf(100.0 / float(maxi(img.get_width(), 1)), 100.0 / float(maxi(img.get_height(), 1)))
		var w := maxi(int(img.get_width() * sc), 1)
		var h := maxi(int(img.get_height() * sc), 1)
		var copy := img.duplicate()
		copy.resize(w, h, Image.INTERPOLATE_NEAREST)
		var bx := ox + int((100 - w) / 2)
		var by := oy + 6
		for y in h:
			for x in w:
				if copy.get_pixel(x, y).a < 0.12:
					continue
				out.set_pixel(bx + x, by + y, Color(0.1, 0.09, 0.08, 1.0))


func _label_num(img: Image, r: Rect2i, sc: int, n: int) -> void:
	var p := Vector2i(r.position.x * sc + 4, r.position.y * sc + 4)
	for i in 20:
		img.set_pixel(p.x + i, p.y, BOX)


func _scale_rect(r: Rect2i, sc: int) -> Rect2i:
	return Rect2i(r.position.x * sc, r.position.y * sc, r.size.x * sc, r.size.y * sc)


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