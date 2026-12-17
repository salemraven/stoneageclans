extends RefCounted
class_name FaceFeatureOverlap

## Keeps nose ink above mouth ink in head-local space when genetics or emotion scales grow features.
## Layout pins from the tuner stay the source of truth; runtime only nudges mouth down and/or shrinks draw scale.

## Only fix when ink overlaps (negative gap). Tuner can place features close.
const MIN_GAP_AFTER_FIX_PX := 6.0
const MAX_MOUTH_NUDGE_Y := 14.0
const MIN_DRAW_SCALE_FACTOR := 0.70


static func ink_bounds_centered(tex: Texture2D) -> Rect2:
	if tex == null:
		return Rect2()
	var img := tex.get_image()
	if img == null or img.is_empty():
		return Rect2()
	var used := img.get_used_rect()
	if used.size == Vector2i.ZERO:
		return Rect2()
	var center := Vector2(img.get_width(), img.get_height()) * 0.5
	return Rect2(Vector2(used.position) - center, Vector2(used.size))


static func resolve(
	nose_pin: Vector2,
	nose_align: Vector2,
	nose_scale: float,
	nose_tex: Texture2D,
	mouth_pin: Vector2,
	mouth_scale: float,
	mouth_tex: Texture2D
) -> Dictionary:
	var nose_bounds := ink_bounds_centered(nose_tex)
	var mouth_bounds := ink_bounds_centered(mouth_tex)
	var ns := maxf(nose_scale, 0.05)
	var ms := maxf(mouth_scale, 0.05)
	var nose_draw := nose_pin + nose_align
	var mouth_draw := mouth_pin

	var nose_bottom := nose_draw.y + (nose_bounds.position.y + nose_bounds.size.y) * ns
	var mouth_top := mouth_draw.y + mouth_bounds.position.y * ms
	var gap := mouth_top - nose_bottom

	var mouth_nudge_y := 0.0
	var scale_factor := 1.0
	if gap >= 0.0:
		return {
			"mouth_nudge_y": 0.0,
			"scale_factor": 1.0,
			"gap_before": gap,
			"gap_after": gap,
		}

	var deficit := MIN_GAP_AFTER_FIX_PX - gap
	mouth_nudge_y = minf(deficit, MAX_MOUTH_NUDGE_Y)
	mouth_draw.y += mouth_nudge_y
	mouth_top = mouth_draw.y + mouth_bounds.position.y * ms
	gap = mouth_top - nose_bottom

	if gap < MIN_GAP_AFTER_FIX_PX:
		for _i in 12:
			if gap >= MIN_GAP_AFTER_FIX_PX:
				break
			var need := MIN_GAP_AFTER_FIX_PX - gap
			var mouth_span := mouth_bounds.size.y * ms
			var nose_span := nose_bounds.size.y * ns
			var combined := maxf(mouth_span + nose_span, 1.0)
			var step := clampf(need / combined, 0.02, 0.12)
			scale_factor = maxf(MIN_DRAW_SCALE_FACTOR, scale_factor * (1.0 - step))
			ms = maxf(mouth_scale * scale_factor, 0.05)
			ns = maxf(nose_scale * scale_factor, 0.05)
			nose_bottom = nose_draw.y + (nose_bounds.position.y + nose_bounds.size.y) * ns
			mouth_top = mouth_draw.y + mouth_bounds.position.y * ms
			gap = mouth_top - nose_bottom

	return {
		"mouth_nudge_y": mouth_nudge_y,
		"scale_factor": scale_factor,
		"nose_scale": ns,
		"mouth_scale": ms,
		"gap_before": mouth_pin.y + mouth_bounds.position.y * maxf(mouth_scale, 0.05) - (nose_draw.y + (nose_bounds.position.y + nose_bounds.size.y) * maxf(nose_scale, 0.05)),
		"gap_after": gap,
	}