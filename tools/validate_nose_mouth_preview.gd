extends SceneTree
## Fails fast if nose reference crops bleed or sampled textures look empty/clipped.

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const MouthTexturePrep = preload("res://scripts/characters/mouth_texture_prep.gd")

func _init() -> void:
	var ok := true
	ok = _check_nose_columns() and ok
	ok = _check_nose_samples() and ok
	ok = _check_mouth_samples() and ok
	if not ok:
		push_error("VALIDATE_NOSE_MOUTH_FAIL")
		quit(1)
	print("VALIDATE_NOSE_MOUTH_PASS")
	quit(0)


func _check_nose_columns() -> bool:
	var ref_path := ProjectSettings.globalize_path("res://guides/nose_line_reference.png")
	var ref := Image.load_from_file(ref_path)
	if ref == null or ref.is_empty():
		push_error("missing nose reference")
		return false
	var pass_all := true
	for col in ProceduralNose._REF_CROP_RECTS.size():
		var region: Rect2i = ProceduralNose._REF_CROP_RECTS[col]
		var crop := _raw_crop_ink(ref, region)
		if _ink_pixel_count(crop) < 40:
			push_error("col %d crop too little ink (%d px)" % [col + 1, _ink_pixel_count(crop)])
			pass_all = false
		if _disconnected_left_specks(crop) > 2:
			push_error("col %d has %d disconnected left specks (neighbor bleed?)" % [col + 1, _disconnected_left_specks(crop)])
			pass_all = false
		var bounds := _ink_bounds(crop)
		if bounds.size.y < int(float(crop.get_height()) * 0.55):
			push_error("col %d vertical ink clipped (height %d / %d)" % [col + 1, bounds.size.y, crop.get_height()])
			pass_all = false
	return pass_all


func _check_nose_samples() -> bool:
	var pass_all := true
	for id in range(1, 6):
		var sid := str(id)
		ProceduralNose._cache.clear()
		var tex := ProceduralNose.texture_for_art_id(sid)
		var img := tex.get_image()
		var n := _ink_pixel_count(img)
		if n < 25:
			push_error("nose %s sampled almost empty (%d)" % [sid, n])
			pass_all = false
		if not ProceduralNose.tip_margin_ok(sid):
			push_error(
				"nose %s tip margin %d < %d"
				% [sid, ProceduralNose.tip_margin_right_px(sid), ProceduralNose.TIP_MARGIN_TEXTURE_PX]
			)
			pass_all = false
	return pass_all


func _check_mouth_samples() -> bool:
	for emo in ["angry", "fear", "neutral", "sad", "happy"]:
		var path := "res://assets/characters/mouths_emotion/%s.png" % emo
		var tex := MouthTexturePrep.texture_from_path(path)
		if tex == null:
			push_error("missing mouth %s" % emo)
			return false
		if _ink_pixel_count(tex.get_image()) < 20:
			push_error("mouth %s empty after prep" % emo)
			return false
	return true


func _raw_crop_ink(ref: Image, region: Rect2i) -> Image:
	var crop := Image.create(region.size.x, region.size.y, false, Image.FORMAT_RGBA8)
	crop.fill(Color(0, 0, 0, 0))
	for cy in region.size.y:
		for cx in region.size.x:
			var src: Color = ref.get_pixel(region.position.x + cx, region.position.y + cy)
			var lum := src.r * 0.299 + src.g * 0.587 + src.b * 0.114
			if src.a > 0.25 and lum < 0.72:
				crop.set_pixel(cx, cy, Color(1, 1, 1, 1))
	return crop


func _ink_pixel_count(img: Image) -> int:
	var n := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.15:
				n += 1
	return n


func _ink_bounds(img: Image) -> Rect2i:
	var min_x := img.get_width()
	var max_x := 0
	var min_y := img.get_height()
	var max_y := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a < 0.15:
				continue
			min_x = mini(min_x, x)
			max_x = maxi(max_x, x)
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
	if max_x < min_x:
		return Rect2i()
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)


func _disconnected_left_specks(crop: Image) -> int:
	var w := crop.get_width()
	var strip := maxi(3, w / 12)
	var comps := _components(crop)
	if comps.is_empty():
		return 0
	comps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["mass"]) > float(b["mass"]))
	var main: Dictionary = comps[0]
	var main_min_x: int = int(main["min_x"])
	var specks := 0
	for i in range(1, comps.size()):
		var c: Dictionary = comps[i]
		if float(c["mass"]) < 6.0 and int(c["max_x"]) < main_min_x and int(c["max_x"]) < strip:
			specks += 1
	return specks


func _components(img: Image) -> Array[Dictionary]:
	var w := img.get_width()
	var h := img.get_height()
	var vis := PackedByteArray()
	vis.resize(w * h)
	var out: Array[Dictionary] = []
	for y in h:
		for x in w:
			if vis[y * w + x] != 0 or img.get_pixel(x, y).a < 0.12:
				continue
			var comp := _flood(img, vis, x, y)
			if comp["mass"] > 0.5:
				out.append(comp)
	return out


func _flood(img: Image, vis: PackedByteArray, sx: int, sy: int) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var stack: Array[Vector2i] = [Vector2i(sx, sy)]
	var mass := 0.0
	var min_x := sx
	var max_x := sx
	var min_y := sy
	var max_y := sy
	while stack.size() > 0:
		var p: Vector2i = stack.pop_back()
		var idx := p.y * w + p.x
		if vis[idx] != 0 or img.get_pixel(p.x, p.y).a < 0.12:
			continue
		vis[idx] = 1
		mass += 1.0
		min_x = mini(min_x, p.x)
		max_x = maxi(max_x, p.x)
		min_y = mini(min_y, p.y)
		max_y = maxi(max_y, p.y)
		for n in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = p.x + n.x
			var ny: int = p.y + n.y
			if nx >= 0 and ny >= 0 and nx < w and ny < h:
				stack.append(Vector2i(nx, ny))
	return {"mass": mass, "min_x": min_x, "max_x": max_x, "min_y": min_y, "max_y": max_y}