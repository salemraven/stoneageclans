extends RefCounted
class_name ProceduralNose

## Raster nose on HeadPivot (3/4 east). Tint with skin modulate — same idea as procedural eyes.

const TEX_W := 40
const TEX_H := 52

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
	var key := art_id
	if _cache.has(key):
		return _cache[key]
	var params := _preset_for_art_id(art_id)
	var img := _rasterize(params)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func content_width_px(art_id: String) -> float:
	return float(_preset_for_art_id(art_id).get("span_w", float(TEX_W) * 0.55))


static func _preset_for_art_id(art_id: String) -> Dictionary:
	var idx := 1
	if art_id.is_valid_int():
		idx = clampi(int(art_id), 1, 14)
	var t := float(idx - 1) / 13.0
	## 3/4 view: bridge upper-left, bulb forward (lower-right in texture space).
	var span_w := lerpf(14.0, 24.0, t)
	var span_h := lerpf(12.0, 28.0, t)
	var bridge := Vector2(14.0, 12.0)
	var bulb := Vector2(24.0 + lerpf(-2.0, 4.0, t), 30.0 + lerpf(-4.0, 8.0, t))
	var bridge_r := Vector2(lerpf(2.2, 4.0, t), lerpf(5.0, 10.0, t))
	var bulb_r := Vector2(lerpf(4.0, 7.5, t), lerpf(4.5, 8.0, t))
	## Per-id character (rough match to shipped nose variety).
	match idx:
		3:
			span_w = 22.0
			span_h = 14.0
			bridge = Vector2(15.0, 14.0)
			bulb = Vector2(26.0, 22.0)
			bridge_r = Vector2(3.0, 6.0)
			bulb_r = Vector2(7.0, 6.0)
		5:
			span_w = 20.0
			span_h = 16.0
			bridge = Vector2(16.0, 13.0)
			bulb = Vector2(25.0, 24.0)
			bridge_r = Vector2(3.5, 5.5)
			bulb_r = Vector2(6.5, 7.0)
		9:
			span_w = 13.0
			span_h = 26.0
			bridge = Vector2(17.0, 10.0)
			bulb = Vector2(21.0, 34.0)
			bridge_r = Vector2(2.2, 9.0)
			bulb_r = Vector2(3.8, 5.5)
		11:
			span_w = 11.0
			span_h = 22.0
			bridge = Vector2(18.0, 12.0)
			bulb = Vector2(22.0, 30.0)
			bridge_r = Vector2(1.8, 8.0)
			bulb_r = Vector2(3.2, 4.8)
	return {
		"span_w": span_w,
		"span_h": span_h,
		"bridge": bridge,
		"bulb": bulb,
		"bridge_r": bridge_r,
		"bulb_r": bulb_r,
	}


static func _rasterize(p: Dictionary) -> Image:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var bridge: Vector2 = p["bridge"]
	var bulb: Vector2 = p["bulb"]
	var bridge_r: Vector2 = p["bridge_r"]
	var bulb_r: Vector2 = p["bulb_r"]
	for y in TEX_H:
		for x in TEX_W:
			var pt := Vector2(float(x) + 0.5, float(y) + 0.5)
			var a := maxf(
				_ellipse_a(pt, bridge, bridge_r),
				_ellipse_a(pt, bulb, bulb_r)
			)
			if a <= 0.0:
				continue
			var lum := 0.88
			img.set_pixel(x, y, Color(lum, lum, lum, clampf(a, 0.0, 1.0)))
	return img


static func _ellipse_a(p: Vector2, center: Vector2, radii: Vector2) -> float:
	if radii.x < 0.01 or radii.y < 0.01:
		return 0.0
	var q := Vector2((p.x - center.x) / radii.x, (p.y - center.y) / radii.y)
	var edge := 1.0 - q.length()
	if edge <= 0.0:
		return 0.0
	return clampf(edge * minf(radii.x, radii.y) * 0.48, 0.0, 1.0)