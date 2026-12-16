extends SceneTree

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")

func _init() -> void:
	var ref := Image.load_from_file(ProjectSettings.globalize_path("res://guides/nose_line_reference.png"))
	var out := Image.create(520, 160, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.92, 0.9, 0.88, 1.0))
	_blit_scaled(out, ref, Vector2i(0, 10), Vector2i(505, 70))
	for i in 5:
		var id := str(i)
		var tex := ProceduralNose.texture_for_art_id(id)
		var slice := tex.get_image()
		_blit_center(out, slice, Vector2i(50 + i * 100, 120), 48)
	out.save_png("/opt/cursor/artifacts/nose_ref_vs_sampled.png")
	print("saved nose_ref_vs_sampled.png")
	quit(0)


func _blit_scaled(dst: Image, src: Image, at: Vector2i, size: Vector2i) -> void:
	var s := src.duplicate()
	s.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	for y in size.y:
		for x in size.x:
			dst.set_pixel(at.x + x, at.y + y, s.get_pixel(x, y))


func _blit_center(dst: Image, src: Image, c: Vector2i, max_s: int) -> void:
	var s := src.duplicate()
	var sc := minf(float(max_s) / float(s.get_width()), float(max_s) / float(s.get_height()))
	var w := maxi(int(roundf(float(s.get_width()) * sc)), 1)
	var h := maxi(int(roundf(float(s.get_height()) * sc)), 1)
	s.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var ox := c.x - w / 2
	var oy := c.y - h / 2
	for y in h:
		for x in w:
			var cpx: Color = s.get_pixel(x, y)
			if cpx.a < 0.02:
				continue
			var dx := ox + x
			var dy := oy + y
			if dx < 0 or dy < 0 or dx >= dst.get_width() or dy >= dst.get_height():
				continue
			dst.set_pixel(dx, dy, cpx)