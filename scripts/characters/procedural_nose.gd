extends RefCounted
class_name ProceduralNose

## 3/4 east-facing nose: simple “>” stroke (two legs meeting at the tip). Tint = texture gray × skin modulate.

const TEX_W := 40
const TEX_H := 52
## Baked stroke; × skin modulate reads like head/hair outline dark gray-brown (not black).
## × skin modulate → ~outline dark brown on mid skin (see nose_color_sample.png).
const STROKE_RGB := Color(0.48, 0.44, 0.40, 1.0)

const _GEN_STYLE_TO_ART := {
	"gen_stocky": "5",
	"gen_lanky": "9",
	"gen_wide": "3",
	"gen_narrow": "11",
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
	var key := "chevron:v3:%s" % art_id
	if _cache.has(key):
		return _cache[key]
	var params := _preset_for_art_id(art_id)
	var img := _rasterize_chevron(params)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func content_width_px(art_id: String) -> float:
	var p := _preset_for_art_id(art_id)
	var tip: Vector2 = p["tip"]
	var top: Vector2 = p["top"]
	return maxf(tip.x - minf(top.x, tip.x), 8.0)


static func _preset_for_art_id(art_id: String) -> Dictionary:
	var idx := 2
	if art_id.is_valid_int():
		idx = clampi(int(art_id), 1, 14)
	var t := float(idx - 1) / 13.0
	var tip_x := lerpf(24.0, 32.0, t)
	var spread := lerpf(8.0, 14.0, t)
	var tip_y := 22.0
	var top := Vector2(12.0, tip_y - spread * 0.55)
	var bot := Vector2(12.0, tip_y + spread * 0.75)
	var stroke := lerpf(1.35, 2.2, t)
	var bulge := lerpf(0.0, 3.5, t)
	match idx:
		3:
			tip_x = 30.0
			spread = 13.0
			stroke = 1.75
			bulge = 1.0
		5:
			tip_x = 27.0
			spread = 11.0
			stroke = 1.55
			bulge = 4.0
		9:
			tip_x = 33.0
			spread = 9.0
			top = Vector2(14.0, 10.0)
			bot = Vector2(15.0, 38.0)
			stroke = 1.5
			bulge = 2.0
		11:
			tip_x = 31.0
			spread = 7.0
			stroke = 1.25
			bulge = 0.5
	return {
		"tip": Vector2(tip_x, tip_y),
		"top": top,
		"bot": bot,
		"stroke": stroke,
		"bulge": bulge,
	}


static func _rasterize_chevron(p: Dictionary) -> Image:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var tip: Vector2 = p["tip"]
	var top: Vector2 = p["top"]
	var bot: Vector2 = p["bot"]
	var half_w: float = float(p["stroke"]) * 0.5
	var bulge: float = float(p["bulge"])
	var col := STROKE_RGB
	if bulge > 0.1:
		_stroke_bezier(img, top, tip, _outward_ctrl(top, tip, bulge), half_w, col)
		_stroke_bezier(img, tip, bot, _outward_ctrl(tip, bot, bulge), half_w, col)
	else:
		_stroke_segment(img, top, tip, half_w, col)
		_stroke_segment(img, tip, bot, half_w, col)
	return img


static func _outward_ctrl(a: Vector2, b: Vector2, bulge: float) -> Vector2:
	var mid := (a + b) * 0.5
	var dir := (b - a).normalized()
	var n := Vector2(-dir.y, dir.x)
	return mid + n * bulge


static func _stroke_segment(img: Image, a: Vector2, b: Vector2, half_w: float, col: Color) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 2.0)), 1)
	for i in steps + 1:
		var t := float(i) / float(steps)
		_stamp_disk(img, a.lerp(b, t), half_w, col)


static func _stroke_bezier(img: Image, a: Vector2, b: Vector2, ctrl: Vector2, half_w: float, col: Color) -> void:
	var steps := maxi(int(ceilf(a.distance_to(b) * 2.5)), 4)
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
	var r := half_w + 0.75
	var x0 := maxi(int(floorf(center.x - r)), 0)
	var y0 := maxi(int(floorf(center.y - r)), 0)
	var x1 := mini(int(ceilf(center.x + r)), w - 1)
	var y1 := mini(int(ceilf(center.y + r)), h - 1)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var d := Vector2(float(x) + 0.5, float(y) + 0.5).distance_to(center)
			if d > half_w + 0.65:
				continue
			var a := col.a * clampf(half_w + 0.65 - d, 0.0, 1.0)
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