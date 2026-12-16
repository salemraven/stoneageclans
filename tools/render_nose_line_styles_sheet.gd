extends SceneTree
## Five procedural line-nose families on mid skin circles + four-head strip optional.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const IDS := ["1", "5", "8", "11", "14"]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var img := Image.create(640, 200, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.18, 0.16, 0.14, 1.0))
	var skin := Phenotype.SKIN_MID
	var x := 64
	for id in IDS:
		_paint_circle(img, Vector2i(x, 100), 52, skin)
		var tex := ProceduralNose.texture_for_art_id(id)
		_blit_tex(img, tex.get_image(), Vector2i(x, 100), skin)
		x += 120
	var out := "/opt/cursor/artifacts/nose_line_styles_sheet.png"
	img.save_png(out)
	print("NOSE_LINE_STYLES saved %s" % out)
	quit(0)


func _paint_circle(img: Image, c: Vector2i, radius: int, col: Color) -> void:
	for y in img.get_height():
		for x in img.get_width():
			if Vector2(x, y).distance_to(Vector2(c.x, c.y)) <= float(radius):
				img.set_pixel(x, y, col)


func _blit_tex(dst: Image, src: Image, center: Vector2i, mod: Color) -> void:
	var ox := center.x - src.get_width() / 2
	var oy := center.y - src.get_height() / 2
	for y in src.get_height():
		for x in src.get_width():
			var c: Color = src.get_pixel(x, y)
			if c.a < 0.04:
				continue
			c = Color(c.r * mod.r, c.g * mod.g, c.b * mod.b, c.a * mod.a)
			var dx := ox + x
			var dy := oy + y
			if dx < 0 or dy < 0 or dx >= dst.get_width() or dy >= dst.get_height():
				continue
			var d: Color = dst.get_pixel(dx, dy)
			var a: float = c.a
			dst.set_pixel(
				dx,
				dy,
				Color(
					d.r * (1.0 - a) + c.r * a,
					d.g * (1.0 - a) + c.g * a,
					d.b * (1.0 - a) + c.b * a,
					1.0
				)
			)