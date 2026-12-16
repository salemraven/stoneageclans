extends RefCounted
class_name ProceduralNose

## Simple ink-line noses (3/4 east). Style family × skin modulate. Ref: guides/nose_line_reference.png

const TEX_W := 48
const TEX_H := 56
const STROKE_RGB := Color(0.50, 0.45, 0.40, 1.0)

enum Style {
	BROAD,      ## curved bridge + nostril wing + base tick
	CURVE,      ## long soft profile curve + nostril dash
	SOFT_HOOK,  ## single curved profile
	HOOK,       ## angled > profile
	SHARP_HOOK, ## longer sharper hook
}

const _GEN_STYLE_TO_ART := {
	"gen_stocky": "1",
	"gen_lanky": "8",
	"gen_wide": "3",
	"gen_narrow": "12",
}

static var _cache: Dictionary = {}


static func art_id_from_texture_path(path: String) -> String:
	if path.is_empty():
		return "2"
	var base := path.get_file().get_basename()
	if base.begins_with("nose") and base.length() > 4:
		var id := base.trim_prefix("nose")
		if id.is_valid_int():
			return id
	if _GEN_STYLE_TO_ART.has(base):
		return str(_GEN_STYLE_TO_ART[base])
	if base.is_valid_int():
		return base
	return "2"


static func texture_for_art_id(art_id: String) -> Texture2D:
	var key := "line:%s" % art_id
	if _cache.has(key):
		return _cache[key]
	var spec := _spec_for_art_id(art_id)
	var img := _rasterize_style(spec)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func content_width_px(art_id: String) -> float:
	return float(_spec_for_art_id(art_id).get("span_w", 14.0))


static func _style_for_index(idx: int) -> int:
	if idx <= 3:
		return Style.BROAD
	if idx <= 6:
		return Style.CURVE
	if idx <= 9:
		return Style.SOFT_HOOK
	if idx <= 11:
		return Style.HOOK
	return Style.SHARP_HOOK


static func _spec_for_art_id(art_id: String) -> Dictionary:
	var idx := 2
	if art_id.is_valid_int():
		idx = clampi(int(art_id), 1, 14)
	var style: int = _style_for_index(idx)
	var t := float(idx - 1) / 13.0
	var stroke := lerpf(1.15, 1.65, t)
	var len_mul := lerpf(0.92, 1.12, t)
	var width_mul := lerpf(0.88, 1.14, t)
	match idx:
		1, 3, 5:
			style = Style.BROAD
			width_mul = lerpf(1.05, 1.18, float(idx) / 5.0)
		8, 9:
			style = Style.CURVE
			len_mul = 1.15
		12:
			style = Style.SHARP_HOOK
			len_mul = 1.08
	return {
		"style": style,
		"stroke": stroke,
		"len_mul": len_mul,
		"width_mul": width_mul,
		"span_w": 12.0 * width_mul + 8.0,
	}


static func _rasterize_style(spec: Dictionary) -> Image:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var half_w: float = float(spec["stroke"]) * 0.5
	var lm: float = float(spec["len_mul"])
	var wm: float = float(spec["width_mul"])
	var col := STROKE_RGB
	match int(spec["style"]):
		Style.BROAD:
			_draw_broad(img, half_w, lm, wm, col)
		Style.CURVE:
			_draw_curve(img, half_w, lm, wm, col)
		Style.SOFT_HOOK:
			_draw_soft_hook(img, half_w, lm, wm, col)
		Style.HOOK:
			_draw_hook(img, half_w, lm, wm, col)
		Style.SHARP_HOOK:
			_draw_sharp_hook(img, half_w, lm, wm, col)
	return img


static func _draw_broad(img: Image, half_w: float, lm: float, wm: float, col: Color) -> void:
	var cx := 22.0
	var cy := 24.0
	_stroke_bezier(
		img,
		Vector2(cx - 6.0 * wm, cy - 10.0 * lm),
		Vector2(cx + 8.0 * wm, cy + 2.0 * lm),
		Vector2(cx - 2.0 * wm, cy - 2.0),
		half_w,
		col
	)
	_stroke_bezier(
		img,
		Vector2(cx + 6.0 * wm, cy + 2.0 * lm),
		Vector2(cx + 2.0 * wm, cy + 10.0 * lm),
		Vector2(cx + 10.0 * wm, cy + 6.0 * lm),
		half_w,
		col
	)
	_stroke_segment(
		img,
		Vector2(cx - 4.0 * wm, cy + 11.0 * lm),
		Vector2(cx + 5.0 * wm, cy + 11.0 * lm),
		half_w * 0.85,
		col
	)
	_stroke_bezier(
		img,
		Vector2(cx + 8.0 * wm, cy + 2.0 * lm),
		Vector2(cx + 4.0 * wm, cy + 8.0 * lm),
		Vector2(cx + 12.0 * wm, cy + 10.0 * lm),
		half_w * 0.9,
		col
	)


static func _draw_curve(img: Image, half_w: float, lm: float, wm: float, col: Color) -> void:
	var cx := 20.0
	var cy := 22.0
	_stroke_bezier(
		img,
		Vector2(cx - 4.0 * wm, cy - 12.0 * lm),
		Vector2(cx + 10.0 * wm, cy + 10.0 * lm),
		Vector2(cx + 2.0 * wm, cy - 4.0 * lm),
		half_w,
		col
	)
	_stroke_segment(
		img,
		Vector2(cx + 2.0 * wm, cy + 4.0 * lm),
		Vector2(cx + 6.0 * wm, cy + 6.0 * lm),
		half_w * 0.75,
		col
	)


static func _draw_soft_hook(img: Image, half_w: float, lm: float, wm: float, col: Color) -> void:
	var cx := 18.0
	_stroke_bezier(
		img,
		Vector2(cx, 10.0 * lm),
		Vector2(cx + 12.0 * wm, 28.0 * lm),
		Vector2(cx + 14.0 * wm, 14.0 * lm),
		half_w,
		col
	)
	_stroke_segment(img, Vector2(cx + 8.0 * wm, 26.0 * lm), Vector2(cx + 4.0 * wm, 28.0 * lm), half_w * 0.8, col)


static func _draw_hook(img: Image, half_w: float, lm: float, wm: float, col: Color) -> void:
	var top := Vector2(16.0, 10.0 * lm)
	var tip := Vector2(16.0 + 14.0 * wm, 20.0 * lm)
	var base := Vector2(16.0 + 4.0 * wm, 30.0 * lm)
	_stroke_bezier(img, top, tip, Vector2(16.0 + 10.0 * wm, 8.0 * lm), half_w, col)
	_stroke_bezier(img, tip, base, Vector2(16.0 + 16.0 * wm, 26.0 * lm), half_w, col)


static func _draw_sharp_hook(img: Image, half_w: float, lm: float, wm: float, col: Color) -> void:
	var top := Vector2(18.0, 8.0 * lm)
	var mid := Vector2(18.0 + 12.0 * wm, 14.0 * lm)
	var tip := Vector2(18.0 + 15.0 * wm, 22.0 * lm)
	var base := Vector2(18.0 + 6.0 * wm, 32.0 * lm)
	_stroke_segment(img, top, mid, half_w, col)
	_stroke_bezier(img, mid, tip, Vector2(18.0 + 16.0 * wm, 16.0 * lm), half_w, col)
	_stroke_bezier(img, tip, base, Vector2(18.0 + 18.0 * wm, 28.0 * lm), half_w * 0.95, col)


static func _stroke_segment(img: Image, a: Vector2, b: Vector2, half_w: float, col: Color) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 2.5)), 1)
	for i in steps + 1:
		var t := float(i) / float(steps)
		_stamp_disk(img, a.lerp(b, t), half_w, col)


static func _stroke_bezier(img: Image, a: Vector2, b: Vector2, ctrl: Vector2, half_w: float, col: Color) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 3.0)), 4)
	var prev := a
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		var u := 1.0 - t
		var pt := u * u * a + 2.0 * u * t * ctrl + t * t * b
		_stroke_segment(img, prev, pt, half_w, col)
		prev = pt


static func _stamp_disk(img: Image, center: Vector2, half_w: float, col: Color) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var x0 := maxi(int(floorf(center.x - half_w - 1.0)), 0)
	var y0 := maxi(int(floorf(center.y - half_w - 1.0)), 0)
	var x1 := mini(int(ceilf(center.x + half_w + 1.0)), w - 1)
	var y1 := mini(int(ceilf(center.y + half_w + 1.0)), h - 1)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var d := Vector2(float(x) + 0.5, float(y) + 0.5).distance_to(center)
			if d > half_w + 0.55:
				continue
			var a := col.a * clampf(half_w + 0.55 - d, 0.0, 1.0)
			var cur: Color = img.get_pixel(x, y)
			_blend_px(img, x, y, Color(col.r, col.g, col.b, a), cur)


static func _blend_px(img: Image, x: int, y: int, src: Color, dst: Color) -> void:
	var a: float = src.a
	if a <= 0.0:
		return
	if dst.a <= 0.0:
		img.set_pixel(x, y, src)
		return
	img.set_pixel(
		x,
		y,
		Color(
			dst.r * (1.0 - a) + src.r * a,
			dst.g * (1.0 - a) + src.g * a,
			dst.b * (1.0 - a) + src.b * a,
			clampf(dst.a + a * (1.0 - dst.a), 0.0, 1.0)
		)
	)