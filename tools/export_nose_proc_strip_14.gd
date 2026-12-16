extends SceneTree
## Flat strip: procedural nose 1..14 on skin (no head overlap).

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

func _init() -> void:
	var img := Image.create(14 * 88 + 16, 140, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.16, 0.14, 0.12, 1.0))
	var skin := Phenotype.SKIN_MID
	var tint := ProceduralNose.tint_for_skin(skin)
	for i in 14:
		var id := str(i + 1)
		var cx := 8 + i * 88 + 44
		_paint_face_patch(img, Vector2i(cx, 72), 40, skin)
		var tex := ProceduralNose.texture_for_art_id(id)
		_blit_nose(img, tex.get_image(), Vector2i(cx, 72), tint, id)
	var out := "/opt/cursor/artifacts/nose_proc_strip_14.png"
	img.save_png(out)
	print("NOSE_PROC_STRIP_14 saved %s" % out)
	quit(0)


func _paint_face_patch(img: Image, c: Vector2i, r: int, col: Color) -> void:
	for y in img.get_height():
		for x in img.get_width():
			if Vector2(x, y).distance_to(Vector2(c.x, c.y)) <= float(r):
				img.set_pixel(x, y, col)


func _blit_nose(dst: Image, src: Image, center: Vector2i, mod: Color, _id: String) -> void:
	var off := ProceduralNose.visual_align_offset(_id)
	var sc := 1.15
	var ox := int(center.x + off.x * sc - float(src.get_width()) * 0.5)
	var oy := int(center.y + off.y * sc - float(src.get_height()) * 0.5)
	for y in src.get_height():
		for x in src.get_width():
			var c: Color = src.get_pixel(x, y)
			if c.a < 0.04:
				continue
			c = Color(c.r * mod.r, c.g * mod.g, c.b * mod.b, c.a)
			var dx := ox + int(roundf(float(x) * sc))
			var dy := oy + int(roundf(float(y) * sc))
			if dx < 0 or dy < 0 or dx >= dst.get_width() or dy >= dst.get_height():
				continue
			var d: Color = dst.get_pixel(dx, dy)
			var a: float = c.a
			dst.set_pixel(dx, dy, Color(
				d.r * (1.0 - a) + c.r * a,
				d.g * (1.0 - a) + c.g * a,
				d.b * (1.0 - a) + c.b * a,
				1.0
			))