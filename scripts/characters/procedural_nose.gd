extends RefCounted
class_name ProceduralNose

## Ink-line noses for east-facing 3/4 heads (tip toward +X). Shapes mirror guides/nose_line_reference.png.

const TEX_W := 64
const TEX_H := 64
const STROKE_RGB := Color(0.50, 0.45, 0.40, 1.0)
const STROKE_HALF := 0.88
## Nudge ink right after bridge anchoring (layout point = between eyes).
const PLACEMENT_BIAS_X := 10.0

enum Style {
	BROAD,
	CURVE,
	SOFT_PROFILE,
	HOOK,
	SHARP_HOOK,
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
	var key := "refeast:v3:%s" % art_id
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


## Shift sprite so the bridge root (between eyes) sits on `nose_local_px`.
static func visual_align_offset(art_id: String) -> Vector2:
	texture_for_art_id(art_id)
	return _align_cache.get(art_id, Vector2.ZERO)


static func content_width_px(art_id: String) -> float:
	return 20.0


static func _spec_for_art_id(art_id: String) -> Dictionary:
	var idx := 2
	if art_id.is_valid_int():
		idx = clampi(int(art_id), 1, 14)
	var style := _style_for_index(idx)
	var t := float(idx - 1) / 13.0
	var lm := lerpf(0.96, 1.08, t)
	var wm := lerpf(0.94, 1.06, t)
	match idx:
		1, 3, 5:
			style = Style.BROAD
			wm = 1.04
		8, 9:
			style = Style.CURVE
			lm = 1.10
		12, 13, 14:
			style = Style.SHARP_HOOK
			lm = 1.06
	return {"style": style, "len_mul": lm, "width_mul": wm, "bridge_anchor": Vector2.ZERO}


static func _style_for_index(idx: int) -> int:
	if idx <= 3:
		return Style.BROAD
	if idx <= 6:
		return Style.CURVE
	if idx <= 9:
		return Style.SOFT_PROFILE
	if idx <= 11:
		return Style.HOOK
	return Style.SHARP_HOOK


static func _rasterize_style(spec: Dictionary) -> Image:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var lm: float = float(spec["len_mul"])
	var wm: float = float(spec["width_mul"])
	var hw := STROKE_HALF
	var col := STROKE_RGB
	match int(spec["style"]):
		Style.BROAD:
			_draw_ref_broad(img, spec, hw, lm, wm, col)
		Style.CURVE:
			_draw_ref_curve(img, spec, hw, lm, wm, col)
		Style.SOFT_PROFILE:
			_draw_ref_soft_profile(img, spec, hw, lm, wm, col)
		Style.HOOK:
			_draw_ref_hook(img, spec, hw, lm, wm, col)
		Style.SHARP_HOOK:
			_draw_ref_sharp_hook(img, spec, hw, lm, wm, col)
	return img


## Ref nose 1 (mirrored): bridge top, round tip right, nostril wing, base tick.
static func _draw_ref_broad(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := Vector2(11.0, 9.0 * lm)
	spec["bridge_anchor"] = bridge
	_stroke_bezier_tapered(
		img, bridge, Vector2(26.0 * wm, 21.0 * lm), Vector2(24.0 * wm, 8.0 * lm), hw, col
	)
	_stroke_bezier_tapered(
		img,
		Vector2(17.0 * wm, 17.0 * lm),
		Vector2(22.0 * wm, 22.0 * lm),
		Vector2(19.0 * wm, 19.0 * lm),
		hw * 0.85,
		col
	)
	_stroke_segment_tapered(
		img,
		Vector2(15.0 * wm, 23.0 * lm),
		Vector2(23.0 * wm, 23.0 * lm),
		hw * 0.75,
		col
	)


## Ref 2: steeper 3/4 + smaller nostril wing.
static func _draw_ref_curve(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := Vector2(12.0, 8.0 * lm)
	spec["bridge_anchor"] = bridge
	_stroke_bezier_tapered(
		img, bridge, Vector2(28.0 * wm, 24.0 * lm), Vector2(27.0 * wm, 9.0 * lm), hw, col
	)
	_stroke_segment_tapered(
		img,
		Vector2(18.0 * wm, 19.0 * lm),
		Vector2(21.0 * wm, 21.0 * lm),
		hw * 0.65,
		col
	)


## Ref 3: long profile arc only.
static func _draw_ref_soft_profile(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := Vector2(13.0, 7.0 * lm)
	spec["bridge_anchor"] = bridge
	_stroke_bezier_tapered(
		img, bridge, Vector2(30.0 * wm, 28.0 * lm), Vector2(31.0 * wm, 11.0 * lm), hw, col
	)
	_stroke_segment_tapered(
		img,
		Vector2(22.0 * wm, 26.0 * lm),
		Vector2(18.0 * wm, 27.5 * lm),
		hw * 0.55,
		col
	)


## Ref 4: sharp profile — bridge out to tip, hook back to base.
static func _draw_ref_hook(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := Vector2(14.0, 7.0 * lm)
	spec["bridge_anchor"] = bridge
	var tip := Vector2(30.0 * wm, 17.0 * lm)
	var base := Vector2(19.0 * wm, 27.0 * lm)
	_stroke_bezier_tapered(img, bridge, tip, Vector2(26.0 * wm, 7.0 * lm), hw, col)
	_stroke_bezier_tapered(img, tip, base, Vector2(28.0 * wm, 24.0 * lm), hw * 0.92, col)


## Ref 5: longer straight bridge, sharp tip, deep hook.
static func _draw_ref_sharp_hook(img: Image, spec: Dictionary, hw: float, lm: float, wm: float, col: Color) -> void:
	var bridge := Vector2(15.0, 6.0 * lm)
	spec["bridge_anchor"] = bridge
	var knee := Vector2(22.0 * wm, 12.0 * lm)
	var tip := Vector2(31.0 * wm, 17.0 * lm)
	var base := Vector2(18.0 * wm, 29.0 * lm)
	_stroke_segment_tapered(img, bridge, knee, hw, col)
	_stroke_bezier_tapered(img, knee, tip, Vector2(28.0 * wm, 9.0 * lm), hw, col)
	_stroke_bezier_tapered(img, tip, base, Vector2(29.0 * wm, 25.0 * lm), hw * 0.9, col)


static func _stroke_segment_tapered(
	img: Image, a: Vector2, b: Vector2, half_w: float, col: Color
) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 3.2)), 1)
	for i in steps + 1:
		var t := float(i) / float(steps)
		var taper := 0.45 + 0.55 * sin(t * PI)
		_stamp_disk(img, a.lerp(b, t), half_w * taper, col)


static func _stroke_bezier_tapered(
	img: Image, a: Vector2, b: Vector2, ctrl: Vector2, half_w: float, col: Color
) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 3.6)), 6)
	var prev := a
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		var u := 1.0 - t
		var pt := u * u * a + 2.0 * u * t * ctrl + t * t * b
		var taper := 0.45 + 0.55 * sin(t * PI)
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