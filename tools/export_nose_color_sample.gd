extends SceneTree
## Shows procedural nose stroke at 1× and after × typical skin modulates.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const SKINS := [
	{"label": "light", "color": Phenotype.SKIN_LIGHT},
	{"label": "mid", "color": Phenotype.SKIN_MID},
	{"label": "dark", "color": Phenotype.SKIN_DARK},
]


func _init() -> void:
	var img := Image.create(520, 160, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.18, 0.16, 1.0))
	var raw := ProceduralNose.texture_for_art_id("5").get_image()
	_blit_centered(img, raw, Vector2i(70, 80), Color.WHITE, "raw gray in texture")
	var x := 200
	for s in SKINS:
		var col: Color = s["color"]
		_draw_skin_patch(img, Vector2i(x, 80), 100, col)
		_blit_centered(img, raw, Vector2i(x, 80), col, "× %s" % s["label"])
		x += 120
	var out := "/opt/cursor/artifacts/nose_color_sample.png"
	if img.save_png(out) == OK:
		print("saved %s" % out)
	quit(0)


func _draw_skin_patch(img: Image, c: Vector2i, radius: int, skin: Color) -> void:
	for y in img.get_height():
		for x in img.get_width():
			if Vector2(x, y).distance_to(Vector2(c.x, c.y)) <= float(radius):
				img.set_pixel(x, y, skin)


func _blit_centered(dst: Image, src: Image, center: Vector2i, mod: Color, _label: String) -> void:
	var ox := center.x - src.get_width() / 2
	var oy := center.y - src.get_height() / 2
	for y in src.get_height():
		for x in src.get_width():
			var c: Color = src.get_pixel(x, y)
			if c.a < 0.05:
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