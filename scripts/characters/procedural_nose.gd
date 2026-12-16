extends RefCounted
class_name ProceduralNose

## Ink-line noses traced from guides/nose_line_reference.png (left profile in file → flip for east-facing heads).

const TEX_W := 64
const TEX_H := 64
const STROKE_RGB := Color(0.50, 0.45, 0.40, 1.0)
const STROKE_HALF := 0.78
const DRAW_ORIGIN := Vector2(6.0, 5.0)
## Fine-tune after bridge anchor (head local px).
const PLACEMENT_BIAS_X := 10.0

enum RefStyle {
	ONE,
	TWO,
	THREE,
	FOUR,
	FIVE,
}

const _GEN_STYLE_TO_ART := {
	"gen_stocky": "1",
	"gen_lanky": "8",
	"gen_wide": "3",
	"gen_narrow": "12",
}

static var _cache: Dictionary = {}
static var _align_cache: Dictionary = {}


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
	var key := "refonly:v4:%s" % art_id
	if _cache.has(key):
		return _cache[key]
	var spec := _spec_for_art_id(art_id)
	var img := _rasterize_style(spec)
	var bridge: Vector2 = spec.get("bridge_anchor", Vector2(TEX_W, TEX_H) * 0.5)
	var center := Vector2(float(TEX_W), float(TEX_H)) * 0.5
	_align_cache[art_id] = center - bridge + Vector2(PLACEMENT_BIAS_X, 0.0)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func visual_align_offset(art_id: String) -> Vector2:
	texture_for_art_id(art_id)
	return _align_cache.get(art_id, Vector2.ZERO)


static func content_width_px(art_id: String) -> float:
	return 22.0


static func _spec_for_art_id(art_id: String) -> Dictionary:
	var idx := 2
	if art_id.is_valid_int():
		idx = clampi(int(art_id), 1, 14)
	var style := _ref_style_for_index(idx)
	var t := float(idx - 1) / 13.0
	var lm := lerpf(0.98, 1.06, t)
	var wm := lerpf(0.97, 1.04, t)
	return {"style": style, "len_mul": lm, "width_mul": wm, "bridge_anchor": Vector2.ZERO}


static func _ref_style_for_index(idx: int) -> int:
	if idx <= 3:
		return RefStyle.ONE if idx == 1 else (RefStyle.TWO if idx == 2 else RefStyle.TWO)
	if idx <= 6:
		return RefStyle.TWO if idx <= 4 else (RefStyle.THREE if idx <= 5 else RefStyle.THREE)
	if idx <= 9:
		return RefStyle.THREE if idx <= 7 else RefStyle.FOUR
	if idx <= 11:
		return RefStyle.FOUR
	return RefStyle.FIVE


static func _rasterize_style(spec: Dictionary) -> Image:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var lm: float = float(spec["len_mul"])
	var wm: float = float(spec["width_mul"])
	var hw := STROKE_HALF
	var col := STROKE_RGB
	match int(spec["style"]):
		RefStyle.ONE:
			_draw_ref_one(img, spec, hw, lm, wm, col)
		RefStyle.TWO:
			_draw_ref_two(img, spec, hw, lm, wm, col)
		RefStyle.THREE:
			_draw_ref_three(img, spec, hw, lm, wm, col)
		RefStyle.FOUR:
			_draw_ref_four(img, spec, hw, lm, wm, col)
		RefStyle.FIVE:
			_draw_ref_five(img, spec, hw, lm, wm, col)
	img.flip_x()
	var ba: Vector2 = spec["bridge_anchor"]
	spec["bridge_anchor"] = Vector2(float(TEX_W) - ba.x, ba.y)
	return img


static func _p(rx: float, ry: float, wm: float, lm: float) -> Vector2:
	return DRAW_ORIGIN + Vector2(rx * wm, ry * lm)


## Reference nose 1 — 3/4: bridge curve, nostril wing, base tick.
static func _draw_ref_one(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := _p(40.0, 10.0, wm, lm)
	spec["bridge_anchor"] = bridge
	var tip := _p(22.0, 25.0, wm, lm)
	_stroke_bezier_tapered(img, bridge, tip, _p(36.0, 22.0, wm, lm), hw, col)
	_stroke_bezier_tapered(
		img, _p(30.0, 23.0, wm, lm), _p(25.0, 27.0, wm, lm), _p(27.0, 26.0, wm, lm), hw * 0.9, col
	)
	_stroke_segment_tapered(img, _p(27.0, 28.0, wm, lm), _p(33.0, 28.0, wm, lm), hw * 0.8, col)


## Reference 2 — steeper 3/4, smaller nostril.
static func _draw_ref_two(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := _p(42.0, 9.0, wm, lm)
	spec["bridge_anchor"] = bridge
	_stroke_bezier_tapered(
		img, bridge, _p(20.0, 27.0, wm, lm), _p(39.0, 17.0, wm, lm), hw, col
	)
	_stroke_bezier_tapered(
		img, _p(29.0, 25.0, wm, lm), _p(26.0, 27.0, wm, lm), _p(27.5, 26.0, wm, lm), hw * 0.75, col
	)


## Reference 3 — long profile arc + tiny base flick.
static func _draw_ref_three(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := _p(44.0, 7.0, wm, lm)
	spec["bridge_anchor"] = bridge
	_stroke_bezier_tapered(
		img, bridge, _p(18.0, 31.0, wm, lm), _p(40.0, 28.0, wm, lm), hw, col
	)
	_stroke_segment_tapered(img, _p(23.0, 29.0, wm, lm), _p(21.0, 30.0, wm, lm), hw * 0.55, col)


## Reference 4 — profile: upper bridge/tip curve + separate lower nostril curve (no sharp V).
static func _draw_ref_four(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := _p(43.0, 8.0, wm, lm)
	spec["bridge_anchor"] = bridge
	var tip := _p(17.0, 21.0, wm, lm)
	_stroke_bezier_tapered(img, bridge, tip, _p(41.0, 11.0, wm, lm), hw, col)
	_stroke_bezier_tapered(
		img, _p(19.0, 21.0, wm, lm), _p(27.0, 31.0, wm, lm), _p(15.0, 28.0, wm, lm), hw * 0.95, col
	)


## Reference 5 — sharper tip, deeper nostril curve (still smooth arcs only).
static func _draw_ref_five(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := _p(45.0, 6.0, wm, lm)
	spec["bridge_anchor"] = bridge
	var tip := _p(15.0, 19.0, wm, lm)
	_stroke_bezier_tapered(img, bridge, tip, _p(43.0, 9.0, wm, lm), hw, col)
	_stroke_bezier_tapered(
		img, _p(17.0, 19.0, wm, lm), _p(25.0, 33.0, wm, lm), _p(13.0, 27.0, wm, lm), hw * 0.92, col
	)


static func _stroke_segment_tapered(
	img: Image, a: Vector2, b: Vector2, half_w: float, col: Color
) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 3.4)), 1)
	for i in steps + 1:
		var t := float(i) / float(steps)
		var taper := 0.35 + 0.65 * sin(t * PI)
		_stamp_disk(img, a.lerp(b, t), half_w * taper, col)


static func _stroke_bezier_tapered(
	img: Image, a: Vector2, b: Vector2, ctrl: Vector2, half_w: float, col: Color
) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 3.8)), 8)
	var prev := a
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		var u := 1.0 - t
		var pt := u * u * a + 2.0 * u * t * ctrl + t * t * b
		var taper := 0.35 + 0.65 * sin(t * PI)
		_stroke_segment_tapered(img, prev, pt, half_w * taper, col)
		prev = pt


static func _stamp_disk(img: Image, center: Vector2, half_w: float, col: Color) -> void:
	var x0 := maxi(int(floorf(center.x - half_w - 1.0)), 0)
	var y0 := maxi(int(floorf(center.y - half_w - 1.0)), 0)
	var x1 := mini(int(ceilf(center.x + half_w + 1.0)), img.get_width() - 1)
	var y1 := mini(int(ceilf(center.y + half_w + 1.0)), img.get_height() - 1)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var d := Vector2(float(x) + 0.5, float(y) + 0.5).distance_to(center)
			if d > half_w + 0.5:
				continue
			var a := col.a * clampf(half_w + 0.5 - d, 0.0, 1.0)
			var cur: Color = img.get_pixel(x, y)
			_blend_px(img, x, y, Color(col.r, col.g, col.b, a), cur)


static func _blend_px(img: Image, x: int, y: int, src: Color, dst: Color) -> void:
	if src.a <= 0.0:
		return
	if dst.a <= 0.0:
		img.set_pixel(x, y, src)
		return
	var a: float = src.a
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