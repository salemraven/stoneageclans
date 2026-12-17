extends SceneTree
## Five emotion mouths after load-time hardening (same path as tuner_body_visual).

const MouthTexturePrep = preload("res://scripts/characters/mouth_texture_prep.gd")
const MOUTH_PATH_FMT := "res://assets/characters/mouths_emotion/%s.png"
const EMOS := ["angry", "fear", "neutral", "sad", "happy"]
const SKIN := Color(0.72, 0.58, 0.46, 1.0)


func _init() -> void:
	var tint := MouthTexturePrep.tint_for_skin(SKIN)
	var out := Image.create(5 * 240 + 24, 280, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.18, 0.16, 0.14, 1.0))
	for i in EMOS.size():
		var path := MOUTH_PATH_FMT % EMOS[i]
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		img.convert(Image.FORMAT_RGBA8)
		MouthTexturePrep.prepare_image(img)
		var cx := 12 + i * 240 + 120
		_paint_patch(out, Vector2i(cx, 140), 78, SKIN)
		_blit_center(out, img, Vector2i(cx, 140), tint)
	var save := "/opt/cursor/artifacts/mouth_only_strip.png"
	out.save_png(save)
	print("MOUTH_ONLY_STRIP saved %s" % save)
	quit(0)


func _paint_patch(dst: Image, c: Vector2i, r: int, col: Color) -> void:
	for y in dst.get_height():
		for x in dst.get_width():
			if Vector2(x, y).distance_to(Vector2(c.x, c.y)) <= float(r):
				dst.set_pixel(x, y, col)


func _blit_center(dst: Image, src: Image, center: Vector2i, mod: Color) -> void:
	var sc := 0.85
	var w := maxi(int(roundf(float(src.get_width()) * sc)), 1)
	var h := maxi(int(roundf(float(src.get_height()) * sc)), 1)
	var s := src.duplicate()
	s.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var ox := center.x - w / 2
	var oy := center.y - h / 2
	for y in h:
		for x in w:
			var c: Color = s.get_pixel(x, y)
			if c.a < 0.5:
				continue
			c = Color(c.r * mod.r, c.g * mod.g, c.b * mod.b, 1.0)
			var dx := ox + x
			var dy := oy + y
			if dx < 0 or dy < 0 or dx >= dst.get_width() or dy >= dst.get_height():
				continue
			dst.set_pixel(dx, dy, c)