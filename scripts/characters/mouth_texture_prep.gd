extends RefCounted
class_name MouthTexturePrep

## Vector-like mouths: supersampled ink + wide distance AA, then downscale (smooth, not jagged).

const OUTLINE_GREY := 144.0 / 255.0


static func tint_for_skin(skin: Color) -> Color:
	return Color(
		clampf(skin.r * 0.38, 0.06, 0.62),
		clampf(skin.g * 0.34, 0.05, 0.56),
		clampf(skin.b * 0.30, 0.05, 0.50),
		1.0
	)
const SUPER := 2
const AA_RADIUS_HI := 3.4
const SEARCH_HI := 6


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
	var hi_w := w * SUPER
	var hi_h := h * SUPER
	var src_hi := img.duplicate()
	src_hi.resize(hi_w, hi_h, Image.INTERPOLATE_LANCZOS)
	var out_hi := _vector_alpha_image(src_hi, hi_w, hi_h)
	_blur_alpha_box(out_hi, 1)
	out_hi.resize(w, h, Image.INTERPOLATE_LANCZOS)
	for y in h:
		for x in w:
			img.set_pixel(x, y, out_hi.get_pixel(x, y))


static func _vector_alpha_image(src_hi: Image, w: int, h: int) -> Image:
	var core := PackedByteArray()
	core.resize(w * h)
	for y in h:
		for x in w:
			core[y * w + x] = 1 if _is_ink(src_hi.get_pixel(x, y)) else 0
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0, 0, 0, 0))
	var g := OUTLINE_GREY
	var r_aa := AA_RADIUS_HI
	var r_search := SEARCH_HI
	for y in h:
		for x in w:
			if core[y * w + x] != 0:
				out.set_pixel(x, y, Color(g, g, g, 1.0))
				continue
			var best := r_aa + 1.0
			for dy in range(-r_search, r_search + 1):
				for dx in range(-r_search, r_search + 1):
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					if core[ny * w + nx] == 0:
						continue
					best = minf(best, sqrt(float(dx * dx + dy * dy)))
			if best > r_aa:
				continue
			var t: float = 1.0 - clampf(best / r_aa, 0.0, 1.0)
			# Softer than smoothstep — closer to vector rasterizer gamma.
			var a: float = pow(t, 0.72)
			out.set_pixel(x, y, Color(g, g, g, a))
	return out


static func _blur_alpha_box(img: Image, radius: int) -> void:
	if radius <= 0:
		return
	var src := img.duplicate()
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var sum := 0.0
			var n := 0
			for dy in range(-radius, radius + 1):
				for dx in range(-radius, radius + 1):
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					sum += src.get_pixel(nx, ny).a
					n += 1
			if n == 0:
				continue
			var c: Color = src.get_pixel(x, y)
			if c.a < 0.001 and sum / float(n) < 0.02:
				continue
			var a: float = sum / float(n)
			img.set_pixel(x, y, Color(c.r, c.g, c.b, a))


static func _is_ink(c: Color) -> bool:
	if c.a < 0.10:
		return false
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	return lum < 0.80 and c.a > 0.18