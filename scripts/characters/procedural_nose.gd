extends RefCounted
class_name ProceduralNose

## Liked-sheet noses (no warp / no reshape).
## Masks are head-outline grey RGB(144,144,144) + soft alpha so `skin` modulate
## matches the NPC head/body outline when skin color is applied.
## Thickness/smooth baked into family PNGs (soft dilate + blur on sheet-3 crops).
## Source: guides/nose_liked_variations_3.png → assets/characters/noses_example/family_N.png

const TEX_W := 256
const TEX_H := 256

## Same mid-grey as head1/body1 outline strokes (144).
const OUTLINE_GREY := 144.0 / 255.0

const FAMILY_COUNT := 16
const FAMILY_FULL := 1
const FAMILY_TIGHT := 2
const FAMILY_SIMPLE := 3

## Kept for call-site compat; unused — we do not generate / warp anymore.
const WIDTH_MIN := 1.0
const WIDTH_MAX := 1.0
const LENGTH_MIN := 1.0
const LENGTH_MAX := 1.0
const HOOK_MIN := 0.0
const HOOK_MAX := 0.0
const LINE_THICKEN_PX := 0.0

const _MASK_FMT := "res://assets/characters/noses_example/family_%d.png"

static var _cache: Dictionary = {}
static var _base_masks: Dictionary = {}


static func texture_for_params(params: Dictionary) -> Texture2D:
	var key := _cache_key(params)
	if _cache.has(key):
		return _cache[key]
	var img := build_image(params)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func texture_for_variant(
	family: int,
	_width_mul: float = 1.0,
	_length_mul: float = 1.0,
	_hook: float = 0.0,
	_tip_round: float = 1.0,
	_nostril_mul: float = 1.0
) -> Texture2D:
	return texture_for_params({"family": clampi(family, 1, FAMILY_COUNT)})


static func build_image(params: Dictionary) -> Image:
	var family: int = clampi(int(params.get("family", FAMILY_FULL)), 1, FAMILY_COUNT)
	var base := _base_mask(family)
	if base == null:
		var empty := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
		empty.fill(Color(0, 0, 0, 0))
		return empty
	## As-is — no warp, no thicken.
	return base.duplicate()


static func _cache_key(params: Dictionary) -> String:
	return "pn:liked3:grey144:%d" % int(params.get("family", 1))


static func _base_mask(family: int) -> Image:
	if _base_masks.has(family):
		return _base_masks[family]
	var path := _MASK_FMT % family
	if not FileAccess.file_exists(path):
		push_error("ProceduralNose: missing example mask %s" % path)
		return null
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		push_error("ProceduralNose: failed to load %s" % path)
		return null
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != TEX_W or img.get_height() != TEX_H:
		img.resize(TEX_W, TEX_H, Image.INTERPOLATE_BILINEAR)
	_base_masks[family] = img
	return img


## Grey-outline art uses the same skin modulate as the head — do not darken further.
static func tint_for_skin(skin: Color) -> Color:
	return skin
