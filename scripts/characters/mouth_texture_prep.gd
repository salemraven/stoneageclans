extends RefCounted
class_name MouthTexturePrep

## Vector-like mouths: solid ink core + short alpha falloff (not fuzzy brush, not jagged nearest).

const OUTLINE_GREY := 144.0 / 255.0
const AA_RADIUS := 1.28
const SEARCH_R := 2


static func texture_from_path(path: String) -> Texture2D:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	prepare_image(img)
	return ImageTexture.create_from_image(img)


static func prepare_image(img: Image) -> void:
	if img == null or img.is_empty():
		return
	var w := img.get_width()
	var h := img.get_height()
	var core := PackedByteArray()
	core.resize(w * h)
	for y in h:
		for x in w:
			core[y * w + x] = 1 if _is_ink(img.get_pixel(x, y)) else 0
	var g := OUTLINE_GREY
	for y in h:
		for x in w:
			if core[y * w + x] != 0:
				img.set_pixel(x, y, Color(g, g, g, 1.0))
				continue
			var best := AA_RADIUS + 1.0
			for dy in range(-SEARCH_R, SEARCH_R + 1):
				for dx in range(-SEARCH_R, SEARCH_R + 1):
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					if core[ny * w + nx] == 0:
						continue
					best = minf(best, sqrt(float(dx * dx + dy * dy)))
			if best > AA_RADIUS:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				var t: float = 1.0 - clampf(best / AA_RADIUS, 0.0, 1.0)
				var a: float = t * t * (3.0 - 2.0 * t)
				img.set_pixel(x, y, Color(g, g, g, a))


static func _is_ink(c: Color) -> bool:
	if c.a < 0.14:
		return false
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	return lum < 0.78