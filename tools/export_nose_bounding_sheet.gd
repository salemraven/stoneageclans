extends SceneTree
## Reference + one crop box per nose (_REF_CROP_RECTS) + sampled strip.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const REF := "res://guides/nose_line_reference.png"
const SCALE := 2
const OUT := "/opt/cursor/artifacts/nose_bounding_sheet.png"
const BOX_COLOR := Color(0.85, 0.12, 0.12, 1.0)

func _init() -> void:
	var ref := Image.load_from_file(ProjectSettings.globalize_path(REF))
	if ref == null:
		push_error("missing ref")
		quit(1)
	var rw := ref.get_width() * SCALE
	var rh := ref.get_height() * SCALE + 200
	var out := Image.create(rw, rh, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.94, 0.92, 0.9, 1.0))
	_blit_ref_scaled(out, ref, Vector2i(0, 0), SCALE)
	for i in ProceduralNose._REF_CROP_RECTS.size():
		var r: Rect2i = ProceduralNose._REF_CROP_RECTS[i]
		_stroke_rect(out, _scale_rect(r, SCALE), BOX_COLOR, maxi(2, SCALE))
		print("crop%d %s" % [i + 1, r])
	_blit_sampled_strip(out, Vector2i(0, ref.get_height() * SCALE + 16))
	out.save_png(OUT)
	print("NOSE_BOUNDING_SHEET %s" % OUT)
	quit(0)


func _blit_sampled_strip(out: Image, at: Vector2i) -> void:
	for i in 5:
		var tex := ProceduralNose.texture_for_art_id(str(i + 1))
		var img := tex.get_image()
		var cell := 110
		var ox := at.x + i * cell + 8
		var oy := at.y + 8
		_fill_rect(out, Rect2i(ox - 4, oy - 4, cell - 8, 96), Color(0.85, 0.83, 0.8, 1.0))
		var sc := minf(88.0 / float(maxi(img.get_width(), 1)), 88.0 / float(maxi(img.get_height(), 1)))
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
		for j in 40:
			out.set_pixel(ox + j, oy + 88, Color(0.25, 0.25, 0.25, 1.0))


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