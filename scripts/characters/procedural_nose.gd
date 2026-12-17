extends RefCounted
class_name ProceduralNose

## Noses sampled from guides/nose_line_reference.png (exact ink), flipped for east-facing heads.

const TEX_W := 64
const TEX_H := 64
const STROKE_RGB := Color(0.50, 0.45, 0.40, 1.0)
const REF_PATH := "res://guides/nose_line_reference.png"
const LIKED_SHEET_PATH := "res://guides/nose_liked_variations_3.png"
const LIKED_SHEET_2_PATH := "res://guides/nose_liked_variations_2.png"
const LIKED2_GRID_COLS := 5
const LIKED2_GRID_ROWS := 4
const LIKED2_COUNT := 20
const FAMILY_DIR := "res://assets/characters/noses_example/"
const LIKED_GRID_COLS := 4
const LIKED_GRID_ROWS := 4
const FAMILY_COUNT := 16
## Max padding outside tight ink bounds (bounding debug / slices).
const INK_BOUNDS_PAD_MAX := 5
const PLACEMENT_BIAS_X := 6.0
const INK_THICKEN_RADIUS := 1
## East-facing profile: tip is +X; keep ink away from texture right edge and from crop right when slicing.
const TIP_MARGIN_TEXTURE_PX := 6
const TIP_MARGIN_CROP_PX := 2
const CANVAS_EDGE_MARGIN := 6.0
const TIP_ANCHOR_MARGIN_RIGHT := 7.0

const _GEN_STYLE_TO_ART := {
	"gen_stocky": "1",
	"gen_lanky": "8",
	"gen_wide": "3",
	"gen_narrow": "12",
}

static var _cache: Dictionary = {}
static var _align_cache: Dictionary = {}
static var _ref_sheet: Image
static var _liked_sheet: Image
static var _liked2_sheet: Image
static var _ref_columns: int = 5
## Non-overlapping columns on guides/nose_line_reference.png (505×127). Previous rects overlapped
## (e.g. col2 started at 98 while col1 ended at 104), which pulled the next nose into the slice.
## Tight per-nose boxes from ink blobs on guides/nose_line_reference.png (see tools/export_nose_bounding_sheet.gd).
const _REF_CROP_RECTS: Array[Rect2i] = [
	Rect2i(64, 21, 48, 92),
	Rect2i(176, 21, 48, 92),
	Rect2i(266, 21, 50, 92),
	Rect2i(352, 21, 50, 92),
	Rect2i(431, 21, 50, 92),
]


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
	var spec := _spec_for_art_id(art_id)
	var key := "family:v1:%s:%.3f:%.3f" % [art_id, spec["len_mul"], spec["width_mul"]]
	if _cache.has(key):
		return _cache[key]
	var built := _build_for_spec(spec)
	_align_cache[art_id] = built["align_offset"]
	var tex := ImageTexture.create_from_image(built["image"])
	_cache[key] = tex
	return tex


static func liked_sheet_crop_rect_for_index(idx: int) -> Rect2i:
	## idx 1–16, row-major on guides/nose_liked_variations_3.png (4×4).
	_ensure_liked_sheet()
	var i := clampi(idx - 1, 0, FAMILY_COUNT - 1)
	var col := i % LIKED_GRID_COLS
	var row := i / LIKED_GRID_COLS
	var w := _liked_sheet.get_width()
	var h := _liked_sheet.get_height()
	var x0 := col * w / LIKED_GRID_COLS
	var x1 := (col + 1) * w / LIKED_GRID_COLS
	var y0 := row * h / LIKED_GRID_ROWS
	var y1 := (row + 1) * h / LIKED_GRID_ROWS
	return Rect2i(x0, y0, x1 - x0, y1 - y0)


static func liked_sheet_ink_rect_for_index(idx: int, pad: int = INK_BOUNDS_PAD_MAX) -> Rect2i:
	## Tight dark strokes in this cell; pad ≤5px but never past the cell edge (no overlap below).
	_ensure_liked_sheet()
	var cell := liked_sheet_crop_rect_for_index(idx)
	pad = clampi(pad, 0, INK_BOUNDS_PAD_MAX)
	var inner := _ink_rect_in_region(_liked_sheet, cell, _is_liked_board_stroke, 0)
	if inner.size.x < 1 or inner.size.y < 1:
		return cell
	return _pad_ink_rect_clamped(inner, pad, cell)


static func liked2_cell_rect_for_index(idx: int) -> Rect2i:
	## idx 1–20, row-major on guides/nose_liked_variations_2.png (5×4).
	_ensure_liked2_sheet()
	var i := clampi(idx - 1, 0, LIKED2_COUNT - 1)
	var col := i % LIKED2_GRID_COLS
	var row := i / LIKED2_GRID_COLS
	var w := _liked2_sheet.get_width()
	var h := _liked2_sheet.get_height()
	var x0 := col * w / LIKED2_GRID_COLS
	var x1 := (col + 1) * w / LIKED2_GRID_COLS
	var y0 := row * h / LIKED2_GRID_ROWS
	var y1 := (row + 1) * h / LIKED2_GRID_ROWS
	return Rect2i(x0, y0, x1 - x0, y1 - y0)


static func liked2_ink_rect_for_index(idx: int, pad: int = INK_BOUNDS_PAD_MAX) -> Rect2i:
	_ensure_liked2_sheet()
	var cell := liked2_cell_rect_for_index(idx)
	pad = clampi(pad, 0, INK_BOUNDS_PAD_MAX)
	var inner := _ink_rect_in_region(_liked2_sheet, cell, _is_liked_board_stroke, 0)
	if inner.size.x < 1 or inner.size.y < 1:
		return cell
	return _pad_ink_rect_clamped(inner, pad, cell)


static func _ensure_liked2_sheet() -> void:
	if _liked2_sheet != null and not _liked2_sheet.is_empty():
		return
	var path := ProjectSettings.globalize_path(LIKED_SHEET_2_PATH)
	_liked2_sheet = Image.load_from_file(path)
	if _liked2_sheet == null or _liked2_sheet.is_empty():
		push_error("ProceduralNose: missing %s" % LIKED_SHEET_2_PATH)
		_liked2_sheet = Image.create(1, 1, false, Image.FORMAT_RGBA8)


static func _pad_ink_rect_clamped(inner: Rect2i, pad: int, clip: Rect2i) -> Rect2i:
	var x0 := maxi(clip.position.x, inner.position.x - pad)
	var y0 := maxi(clip.position.y, inner.position.y - pad)
	var x1 := mini(clip.position.x + clip.size.x - 1, inner.position.x + inner.size.x - 1 + pad)
	var y1 := mini(clip.position.y + clip.size.y - 1, inner.position.y + inner.size.y - 1 + pad)
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)


static func family_mask_ink_rect(idx: int, pad: int = INK_BOUNDS_PAD_MAX) -> Rect2i:
	var path := ProjectSettings.globalize_path("%sfamily_%d.png" % [FAMILY_DIR, idx])
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return Rect2i(0, 0, 1, 1)
	img = img.duplicate()
	img.convert(Image.FORMAT_RGBA8)
	return _ink_rect_in_region(img, Rect2i(0, 0, img.get_width(), img.get_height()), _is_family_ink, pad)


static func _ink_rect_in_region(img: Image, region: Rect2i, is_ink: Callable, pad: int) -> Rect2i:
	pad = clampi(pad, 0, INK_BOUNDS_PAD_MAX)
	var min_x := region.position.x + region.size.x
	var max_x := region.position.x - 1
	var min_y := region.position.y + region.size.y
	var max_y := region.position.y - 1
	var x_end := mini(region.position.x + region.size.x, img.get_width())
	var y_end := mini(region.position.y + region.size.y, img.get_height())
	for y in range(maxi(0, region.position.y), y_end):
		for x in range(maxi(0, region.position.x), x_end):
			if not is_ink.call(img.get_pixel(x, y)):
				continue
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
	if max_x < min_x:
		return region
	min_x = maxi(0, min_x - pad)
	min_y = maxi(0, min_y - pad)
	max_x = mini(img.get_width() - 1, max_x + pad)
	max_y = mini(img.get_height() - 1, max_y + pad)
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)


static func _is_liked_board_stroke(c: Color) -> bool:
	## Black pencil on white board — stroke only (skip gray paper wash).
	if c.a < 0.12:
		return false
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	return lum < 0.58


static func _ensure_liked_sheet() -> void:
	if _liked_sheet != null and not _liked_sheet.is_empty():
		return
	var path := ProjectSettings.globalize_path(LIKED_SHEET_PATH)
	_liked_sheet = Image.load_from_file(path)
	if _liked_sheet == null or _liked_sheet.is_empty():
		push_error("ProceduralNose: missing %s" % LIKED_SHEET_PATH)
		_liked_sheet = Image.create(1, 1, false, Image.FORMAT_RGBA8)


static func _build_for_spec(spec: Dictionary) -> Dictionary:
	var idx: int = int(spec.get("idx", 2))
	if idx >= 1 and idx <= FAMILY_COUNT and _family_png_exists(idx):
		return _build_from_family(idx, float(spec["width_mul"]), float(spec["len_mul"]))
	return _build_from_reference(spec)


static func visual_align_offset(art_id: String) -> Vector2:
	texture_for_art_id(art_id)
	return _align_cache.get(art_id, Vector2.ZERO)


## White-mask textures tint through this (darker than skin, same warmth).
static func tint_for_skin(skin: Color) -> Color:
	return Color(
		clampf(skin.r * 0.38, 0.06, 0.62),
		clampf(skin.g * 0.34, 0.05, 0.56),
		clampf(skin.b * 0.30, 0.05, 0.50),
		1.0
	)


static func content_width_px(art_id: String) -> float:
	var spec := _spec_for_art_id(art_id)
	var built := _build_for_spec(spec)
	return _ink_width_px(built["image"])


static func _spec_for_art_id(art_id: String) -> Dictionary:
	var idx := 2
	if art_id.is_valid_int():
		idx = clampi(int(art_id), 1, FAMILY_COUNT)
	var col := (idx - 1) % _ref_columns
	var lm := 1.0
	var wm := 1.0
	return {"column": col, "len_mul": lm, "width_mul": wm, "idx": idx}


static func _family_png_exists(idx: int) -> bool:
	return FileAccess.file_exists("%sfamily_%d.png" % [FAMILY_DIR, idx])


static func _ensure_ref_sheet() -> void:
	if _ref_sheet != null and not _ref_sheet.is_empty():
		return
	var path := ProjectSettings.globalize_path(REF_PATH)
	_ref_sheet = Image.load_from_file(path)
	if _ref_sheet == null or _ref_sheet.is_empty():
		push_error("ProceduralNose: missing %s" % REF_PATH)
		_ref_sheet = Image.create(1, 1, false, Image.FORMAT_RGBA8)


static func _build_from_family(idx: int, wm: float, lm: float) -> Dictionary:
	var path := ProjectSettings.globalize_path("%sfamily_%d.png" % [FAMILY_DIR, idx])
	var src := Image.load_from_file(path)
	if src == null or src.is_empty():
		push_error("ProceduralNose: missing family %d" % idx)
		return {"image": _blank_tex_image(), "align_offset": Vector2.ZERO}
	var crop := _extract_family_ink(src)
	crop = _trim_to_ink_bounds_asymmetric(crop, 6, 6, 6)
	_thicken_ink(crop, INK_THICKEN_RADIUS)
	var scale_mul := Vector2(wm, lm)
	var fitted := _fit_to_canvas(crop, scale_mul, false)
	var bridge_crop := _bridge_point_in_crop(crop)
	var bridge_tex: Vector2 = fitted["offset"] + Vector2(
		bridge_crop.x * fitted["dst_size"].x / float(maxi(crop.get_width(), 1)),
		bridge_crop.y * fitted["dst_size"].y / float(maxi(crop.get_height(), 1))
	)
	var center := Vector2(float(TEX_W), float(TEX_H)) * 0.5
	var align: Vector2 = center - bridge_tex + Vector2(PLACEMENT_BIAS_X, 0.0)
	return {"image": fitted["image"], "align_offset": align}


static func _extract_family_ink(src: Image) -> Image:
	src = src.duplicate()
	src.convert(Image.FORMAT_RGBA8)
	var out := Image.create(src.get_width(), src.get_height(), false, Image.FORMAT_RGBA8)
	out.fill(Color(0, 0, 0, 0))
	for y in src.get_height():
		for x in src.get_width():
			if not _is_family_ink(src.get_pixel(x, y)):
				continue
			out.set_pixel(x, y, Color(1, 1, 1, 1))
	return out


static func _is_family_ink(c: Color) -> bool:
	## Every visible mark on family PNGs (gray brush on black, including dark antialias).
	if c.a < 0.08:
		return false
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	return lum >= 0.035


static func _build_from_reference(spec: Dictionary) -> Dictionary:
	_ensure_ref_sheet()
	var col: int = int(spec["column"])
	var idx: int = int(spec.get("idx", 1))
	var lm: float = float(spec["len_mul"])
	var wm: float = float(spec["width_mul"])

	var region: Rect2i = _REF_CROP_RECTS[col]
	var crop := Image.create(region.size.x, region.size.y, false, Image.FORMAT_RGBA8)
	crop.fill(Color(0, 0, 0, 0))
	for cy in region.size.y:
		for cx in region.size.x:
			var src: Color = _ref_sheet.get_pixel(region.position.x + cx, region.position.y + cy)
			if _is_ink(src):
				crop.set_pixel(cx, cy, _ink_to_stroke(src))
	crop = _trim_to_ink_bounds_asymmetric(crop, 2, TIP_MARGIN_CROP_PX, 2)
	var span_before := _ink_span_px(crop)
	if idx == 13:
		_prune_nose13_extraneous_left(crop)
	_prune_neighbor_bleed_left(crop)
	if idx > 5:
		_prune_detached_left_margin(crop, 0.18)
	_drop_left_edge_specks(crop)
	crop = _trim_to_ink_bounds_asymmetric(crop, 2, TIP_MARGIN_CROP_PX + 2, 4)
	var span_after := _ink_span_px(crop)
	if span_after.y - span_after.x < int(float(span_before.y - span_before.x) * 0.88):
		push_warning(
			"ProceduralNose col %d ink span narrowed %d -> %d (check tip)"
			% [col, span_before.y - span_before.x, span_after.y - span_after.x]
		)
	_thicken_ink(crop, INK_THICKEN_RADIUS)

	# Reference crops point toward +X; bridge sits on upper-left ink in each crop.
	var bridge_crop := _bridge_point_in_crop(crop)
	var scale_mul := Vector2(wm, lm)
	var fitted := _fit_to_canvas(crop, scale_mul, true)
	var bridge_tex: Vector2 = fitted["offset"] + Vector2(
		bridge_crop.x * fitted["dst_size"].x / float(crop.get_width()),
		bridge_crop.y * fitted["dst_size"].y / float(crop.get_height())
	)

	var center := Vector2(float(TEX_W), float(TEX_H)) * 0.5
	var align: Vector2 = center - bridge_tex + Vector2(PLACEMENT_BIAS_X, 0.0)
	return {"image": fitted["image"], "align_offset": align}


static func _is_ink(c: Color) -> bool:
	if c.a < 0.25:
		return false
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	return lum < 0.72


static func _ink_to_stroke(c: Color) -> Color:
	var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	var a := clampf((0.82 - lum) / 0.82, 0.0, 1.0)
	if a < 0.06:
		return Color(0, 0, 0, 0)
	a = clampf(pow(a, 0.72) * 1.08, 0.0, 1.0)
	return Color(1.0, 1.0, 1.0, a)


## nose13: keep main profile + optional bottom tick; drop mid-left nostril arc only.
static func _prune_nose13_extraneous_left(img: Image) -> void:
	var comps := _ink_components(img)
	if comps.size() <= 1:
		return
	comps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["mass"]) > float(b["mass"]))
	var main: Dictionary = comps[0]
	var bridge_x: int = int(main["min_x"])
	var h := img.get_height()
	for i in range(1, comps.size()):
		var c: Dictionary = comps[i]
		var max_x: int = int(c["max_x"])
		var max_y: int = int(c["max_y"])
		var keep_tick := max_y >= int(float(h) * 0.76) and float(c["mass"]) < float(main["mass"]) * 0.2
		if keep_tick:
			continue
		if max_x < bridge_x + 10:
			for pt in c["pixels"]:
				img.set_pixel(pt.x, pt.y, Color(0, 0, 0, 0))


static func _drop_left_edge_specks(img: Image) -> void:
	for c in _ink_components(img):
		var light := float(c["mass"]) < 4.0
		var far_left := int(c["max_x"]) < img.get_width() / 5
		if light and far_left:
			for pt in c["pixels"]:
				img.set_pixel(pt.x, pt.y, Color(0, 0, 0, 0))


## Delete specks that sit on the far left and do not touch the main profile stroke.
## Ink in the left strip that does not touch the main stroke (previous column tail).
static func _prune_detached_left_margin(img: Image, margin_frac: float) -> void:
	var comps := _ink_components(img)
	if comps.is_empty():
		return
	comps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["mass"]) > float(b["mass"]))
	var main: Dictionary = comps[0]
	var touch := PackedByteArray()
	touch.resize(img.get_width() * img.get_height())
	var main_set := {}
	for pt in main["pixels"]:
		main_set[Vector2i(pt.x, pt.y)] = true
		touch[pt.y * img.get_width() + pt.x] = 1
	# Dilate main mask 3px for touching allowance.
	for _pass in 3:
		var next := touch.duplicate()
		var w := img.get_width()
		var h := img.get_height()
		for y in h:
			for x in w:
				if touch[y * w + x] == 0:
					continue
				for n in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nx: int = x + n.x
					var ny: int = y + n.y
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					next[ny * w + nx] = 1
		touch = next
	var cut_x := int(float(img.get_width()) * margin_frac)
	for y in img.get_height():
		for x in cut_x:
			var idx := y * img.get_width() + x
			if img.get_pixel(x, y).a < 0.10:
				continue
			if touch[idx] == 0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))


static func _prune_neighbor_bleed_left(img: Image) -> void:
	var comps := _ink_components(img)
	if comps.size() <= 1:
		return
	comps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["mass"]) > float(b["mass"]))
	var main: Dictionary = comps[0]
	var main_min_x: int = int(main["min_x"])
	var main_max_y: int = int(main["max_y"])
	for i in range(1, comps.size()):
		var c: Dictionary = comps[i]
		var tiny := float(c["mass"]) < 8.0
		var far_left := int(c["max_x"]) < main_min_x - 2
		if tiny and far_left:
			for pt in c["pixels"]:
				img.set_pixel(pt.x, pt.y, Color(0, 0, 0, 0))
			continue
		# Disconnected sliver entirely left of the bridge (neighbor column bleed), not a nostril wing.
		var on_tip_side := int(c["min_x"]) >= int(main["max_x"]) - 4
		if on_tip_side:
			continue
		var left_sliver := int(c["max_x"]) < main_min_x + 2 and int(c["min_y"]) < main_max_y - 12
		var not_bottom_tick := int(c["max_y"]) < int(float(img.get_height()) * 0.72)
		if left_sliver and not_bottom_tick and float(c["mass"]) < float(main["mass"]) * 0.35:
			for pt in c["pixels"]:
				img.set_pixel(pt.x, pt.y, Color(0, 0, 0, 0))


static func _trim_to_ink_bounds(img: Image, pad: int) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var min_x := w
	var max_x := 0
	var min_y := h
	var max_y := 0
	for y in h:
		for x in w:
			if img.get_pixel(x, y).a < 0.10:
				continue
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
	if max_x < min_x:
		return img
	min_x = maxi(0, min_x - pad)
	min_y = maxi(0, min_y - pad)
	max_x = mini(w - 1, max_x + pad)
	max_y = mini(h - 1, max_y + pad)
	return img.get_region(Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1))


static func _ink_components(img: Image) -> Array[Dictionary]:
	var w := img.get_width()
	var h := img.get_height()
	var visited := PackedByteArray()
	visited.resize(w * h)
	var out: Array[Dictionary] = []
	for y in h:
		for x in w:
			if visited[y * w + x] != 0:
				continue
			if img.get_pixel(x, y).a < 0.12:
				continue
			var comp := _flood_component(img, visited, x, y)
			if comp["mass"] > 0.5:
				out.append(comp)
	return out


static func _flood_component(img: Image, visited: PackedByteArray, sx: int, sy: int) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var stack: Array[Vector2i] = [Vector2i(sx, sy)]
	var pixels: Array[Vector2i] = []
	var mass := 0.0
	var sum_x := 0.0
	var min_x := sx
	var max_x := sx
	var min_y := sy
	var max_y := sy
	while stack.size() > 0:
		var p: Vector2i = stack.pop_back()
		var idx := p.y * w + p.x
		if visited[idx] != 0:
			continue
		if img.get_pixel(p.x, p.y).a < 0.12:
			continue
		visited[idx] = 1
		pixels.append(p)
		var a: float = img.get_pixel(p.x, p.y).a
		mass += a
		sum_x += float(p.x) * a
		min_x = mini(min_x, p.x)
		max_x = maxi(max_x, p.x)
		min_y = mini(min_y, p.y)
		max_y = maxi(max_y, p.y)
		for n in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = p.x + n.x
			var ny: int = p.y + n.y
			if nx < 0 or ny < 0 or nx >= w or ny >= h:
				continue
			stack.append(Vector2i(nx, ny))
	return {
		"mass": mass,
		"sum_x": sum_x,
		"min_x": min_x,
		"max_x": max_x,
		"min_y": min_y,
		"max_y": max_y,
		"pixels": pixels,
	}


static func _thicken_ink(img: Image, radius: int) -> void:
	if radius <= 0:
		return
	var src := img.duplicate()
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var best := 0.0
			for dy in range(-radius, radius + 1):
				for dx in range(-radius, radius + 1):
					var sx := x + dx
					var sy := y + dy
					if sx < 0 or sy < 0 or sx >= w or sy >= h:
						continue
					best = maxf(best, src.get_pixel(sx, sy).a)
			if best > 0.02:
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, clampf(best * 1.05, 0.0, 1.0)))


static func _bridge_point_in_crop(crop: Image) -> Vector2:
	var w := crop.get_width()
	var h := crop.get_height()
	var y_cut := maxi(int(float(h) * 0.38), 1)
	var best := Vector2.ZERO
	var found := false
	for y in y_cut:
		for x in w:
			if crop.get_pixel(x, y).a < 0.15:
				continue
			if not found or x < best.x or (x == best.x and y < best.y):
				best = Vector2(float(x) + 0.5, float(y) + 0.5)
				found = true
	if not found:
		return Vector2(float(w) * 0.25, float(h) * 0.2)
	return best


static func _fit_to_canvas(crop: Image, scale_mul: Vector2, tip_anchor_right: bool = true) -> Dictionary:
	var out := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	out.fill(Color(0, 0, 0, 0))
	var margin := CANVAS_EDGE_MARGIN
	var avail := Vector2(float(TEX_W) - margin * 2.0, float(TEX_H) - margin * 2.0)
	var cw := float(crop.get_width())
	var ch := float(crop.get_height())
	var fit := minf(avail.x / (cw * scale_mul.x), avail.y / (ch * scale_mul.y))
	var dst_w := maxi(int(roundf(cw * fit * scale_mul.x)), 1)
	var dst_h := maxi(int(roundf(ch * fit * scale_mul.y)), 1)
	var resized := crop.duplicate()
	resized.resize(dst_w, dst_h, Image.INTERPOLATE_NEAREST)
	var ox: int
	if tip_anchor_right:
		ox = int(roundf(float(TEX_W) - TIP_ANCHOR_MARGIN_RIGHT - float(dst_w)))
		ox = clampi(ox, int(CANVAS_EDGE_MARGIN), maxi(int(CANVAS_EDGE_MARGIN), int(TEX_W - CANVAS_EDGE_MARGIN) - dst_w))
	else:
		ox = int((TEX_W - dst_w) / 2)
	var oy := int((TEX_H - dst_h) / 2)
	for y in dst_h:
		for x in dst_w:
			var ink_a: float = resized.get_pixel(x, y).a
			if ink_a < 0.02:
				continue
			out.set_pixel(ox + x, oy + y, resized.get_pixel(x, y))
	return {
		"image": out,
		"offset": Vector2(float(ox), float(oy)),
		"dst_size": Vector2(float(dst_w), float(dst_h)),
	}


static func tip_margin_right_px(art_id: String) -> int:
	var tex := texture_for_art_id(art_id)
	var img := tex.get_image() if tex != null else null
	if img == null or img.is_empty():
		return -1
	var max_x := _ink_max_x(img)
	if max_x < 0:
		return -1
	return img.get_width() - 1 - max_x


static func tip_margin_ok(art_id: String) -> bool:
	return tip_margin_right_px(art_id) >= TIP_MARGIN_TEXTURE_PX


static func _ink_max_x(img: Image) -> int:
	var span := _ink_span_px(img)
	return span.y if span.x >= 0 else -1


static func _ink_span_px(img: Image) -> Vector2i:
	var min_x := img.get_width()
	var max_x := -1
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a < 0.12:
				continue
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
	if max_x < min_x:
		return Vector2i(-1, -1)
	return Vector2i(min_x, max_x)


static func _trim_to_ink_bounds_asymmetric(img: Image, pad_left: int, pad_right: int, pad_y: int) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var min_x := w
	var max_x := 0
	var min_y := h
	var max_y := 0
	for y in h:
		for x in w:
			if img.get_pixel(x, y).a < 0.10:
				continue
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
	if max_x < min_x:
		return img
	min_x = maxi(0, min_x - pad_left)
	max_x = mini(w - 1, max_x + pad_right)
	min_y = maxi(0, min_y - pad_y)
	max_y = mini(h - 1, max_y + pad_y)
	return img.get_region(Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1))


static func _ink_width_px(img: Image) -> float:
	var minx := TEX_W
	var maxx := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.12:
				minx = mini(minx, x)
				maxx = maxi(maxx, x)
	if maxx < minx:
		return 20.0
	return float(maxx - minx + 1)


static func _blank_tex_image() -> Image:
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	return img