extends SceneTree
## Headless: composite four layered mannequin profiles (Prompt A in guides/character_art_generation_prompt.md).
## Usage:
##   godot --path . --headless --script res://tools/render_four_profile_preview.gd
##   godot ... -- --out /opt/cursor/artifacts/four_profile_preview.png

const TunerBodyVisualScript = preload("res://scripts/tools/tuner_body_visual.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const SHEET_W := 800
const SHEET_H := 300
const FOOT_Y := 260
const FOOT_ANCHORS := [Vector2(100, FOOT_Y), Vector2(300, FOOT_Y), Vector2(500, FOOT_Y), Vector2(700, FOOT_Y)]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_path := _out_path()
	await process_frame
	var preview_root := Node2D.new()
	preview_root.name = "PreviewRoot"
	root.add_child(preview_root)

	var profiles: Array[Dictionary] = _profiles()
	for i in profiles.size():
		var p: Dictionary = profiles[i]
		var anchor := Node2D.new()
		anchor.name = "Anchor_%d" % i
		anchor.position = FOOT_ANCHORS[i]
		## Shrink for composite — full-res hair sheets are too heavy to tint pixel-wise in GDScript.
		anchor.scale = Vector2(0.14, 0.14)
		preview_root.add_child(anchor)

		var visual: Node2D = TunerBodyVisualScript.new()
		visual.name = "BodyVisual"
		anchor.add_child(visual)

		var layout := PartsRegistry.clone_layout(PartsRegistry.get_layout())
		layout.hair_texture_path = PartsRegistry.hair_texture_path_for_id(int(p["hair_id"]))
		layout.nose_texture_path = Phenotype.nose_texture_path(str(p["nose_id"]))
		layout.nose_scale_mul = float(p.get("nose_scale_mul", 0.9))
		layout.brow_texture_path = Phenotype.brow_texture_path(str(p["brow_id"]))
		layout.eye_scale_mul = float(p["eye_scale_mul"])
		layout.eye_aspect = float(p["eye_aspect"])
		layout.pupil_color = p["pupil_color"] as Color

		visual.call("apply_layout", visual, layout)
		visual.call("set_clothing_layer_visible", false)
		visual.call(
			"apply_body_build_scale",
			p["body_scale"] as Vector2,
			Vector2.ONE
		)
		visual.call("apply_preview_skin", p["skin"] as Color)
		var hair: Sprite2D = visual.call("get_hair_sprite") as Sprite2D
		if hair:
			hair.modulate = PartsRegistry.hair_tone_to_color(str(p["hair_tone"]))

	await process_frame
	await process_frame

	var sheet := Image.create(SHEET_W, SHEET_H, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.16, 0.14, 0.12, 1.0))
	_capture_tree(preview_root, sheet)

	var abs := out_path
	if abs.begins_with("res://"):
		abs = ProjectSettings.globalize_path(abs)
	var err := sheet.save_png(abs)
	if err != OK:
		push_error("save failed %d path %s" % [err, abs])
		quit(1)
		return
	print("FOUR_PROFILE_PREVIEW saved %s size %s" % [abs, sheet.get_size()])
	for i in profiles.size():
		var p: Dictionary = profiles[i]
		print(
			"  [%d] %s body=%s hair=%s tone=%s nose=%s brow=%s eye=%.2f/%.2f pupil=%s"
			% [
				i + 1,
				p["label"],
				p["body_scale"],
				p["hair_id"],
				p["hair_tone"],
				p["nose_id"],
				p["brow_id"],
				p["eye_scale_mul"],
				p["eye_aspect"],
				p["pupil_color"],
			]
		)
	quit(0)


func _profiles() -> Array[Dictionary]:
	return [
		{
			"label": "Stocky",
			"body_scale": Vector2(1.18, 0.82),
			"skin": Phenotype.SKIN_MID,
			"hair_id": 1,
			"hair_tone": "DarkBrown",
			"nose_id": "2",
			"brow_id": "4",
			"eye_scale_mul": 0.88,
			"eye_aspect": 1.06,
			"pupil_color": Color(0.45, 0.24, 0.10, 1.0),
		},
		{
			"label": "Lanky",
			"body_scale": Vector2(0.84, 1.18),
			"skin": Phenotype.SKIN_LIGHT,
			"hair_id": 7,
			"hair_tone": "Black",
			"nose_id": "10",
			"brow_id": "8",
			"eye_scale_mul": 1.12,
			"eye_aspect": 0.94,
			"pupil_color": Color(0.62, 0.40, 0.14, 1.0),
		},
		{
			"label": "Wide",
			"body_scale": Vector2(1.20, 1.00),
			"skin": Phenotype.SKIN_DARK,
			"hair_id": 12,
			"hair_tone": "Auburn",
			"nose_id": "15",
			"nose_scale_mul": 0.24,
			"brow_id": "4",
			"eye_scale_mul": 1.00,
			"eye_aspect": 1.08,
			"pupil_color": Color(0.28, 0.42, 0.78, 1.0),
		},
		{
			"label": "Narrow",
			"body_scale": Vector2(0.80, 1.05),
			"skin": Phenotype.SKIN_MID.lerp(Phenotype.SKIN_DARK, 0.55),
			"hair_id": 4,
			"hair_tone": "Gray",
			"nose_id": "16",
			"nose_scale_mul": 0.24,
			"brow_id": "12",
			"eye_scale_mul": 0.85,
			"eye_aspect": 0.92,
			"pupil_color": Color(0.16, 0.42, 0.24, 1.0),
		},
	]


func _out_path() -> String:
	var args := OS.get_cmdline_args()
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size():
			return args[i + 1]
	return "/opt/cursor/artifacts/four_profile_preview.png"


func _capture_tree(node: Node, target: Image) -> void:
	var layers: Array[Dictionary] = []
	_collect_sprites(node, layers)
	layers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["z"]) < int(b["z"]))
	for layer in layers:
		_blit_layer(target, layer)


func _collect_sprites(node: Node, layers: Array[Dictionary]) -> void:
	if node is Sprite2D:
		var spr := node as Sprite2D
		if spr.texture and spr.visible:
			var z := 0
			match spr.name:
				"BodySprite":
					z = 1
				"HeadSprite":
					z = 2
				"Nose":
					z = 3
				"Brow":
					z = 4
				"HairFront", "Hair":
					z = 5
				"EyeLeft", "EyeRight":
					z = 6
				"Pupil":
					z = 7
			layers.append({"sprite": spr, "z": z})
	for child in node.get_children():
		_collect_sprites(child, layers)


func _blit_layer(target: Image, layer: Dictionary) -> void:
	var spr: Sprite2D = layer["sprite"]
	var tex := spr.texture
	var piece := _texture_to_image(tex)
	if piece == null or piece.is_empty():
		return
	if spr.flip_h:
		piece.flip_x()
	if spr.flip_v:
		piece.flip_y()
	var xf := spr.global_transform
	var scale := Vector2(xf.x.length(), xf.y.length())
	var w := maxi(int(roundf(piece.get_width() * absf(scale.x))), 1)
	var h := maxi(int(roundf(piece.get_height() * absf(scale.y))), 1)
	if w != piece.get_width() or h != piece.get_height():
		piece.resize(w, h, Image.INTERPOLATE_NEAREST)
	if absf(spr.global_rotation) > 0.001:
		piece.rotate(spr.global_rotation)
		w = piece.get_width()
		h = piece.get_height()
	var mod: Color = spr.modulate
	if mod != Color.WHITE:
		var px := w * h
		if px > 120_000:
			push_warning("Skip CPU tint on large layer %s (%d px)" % [spr.name, px])
		else:
			for y in h:
				for x in w:
					var c := piece.get_pixel(x, y)
					if c.a < 0.01:
						continue
					c.r *= mod.r
					c.g *= mod.g
					c.b *= mod.b
					c.a *= mod.a
					piece.set_pixel(x, y, c)
	var pos := spr.global_position
	if spr.centered:
		pos -= Vector2(w, h) * 0.5
	else:
		pos -= spr.offset * scale
	var blit := Vector2i(int(roundf(pos.x)), int(roundf(pos.y)))
	_paste_alpha(target, piece, blit)


func _paste_alpha(target: Image, piece: Image, origin: Vector2i) -> void:
	var tw := target.get_width()
	var th := target.get_height()
	var pw := piece.get_width()
	var ph := piece.get_height()
	for y in ph:
		for x in pw:
			var c := piece.get_pixel(x, y)
			if c.a < 0.04:
				continue
			var dx := origin.x + x
			var dy := origin.y + y
			if dx < 0 or dy < 0 or dx >= tw or dy >= th:
				continue
			if c.a >= 0.98:
				target.set_pixel(dx, dy, c)
			else:
				var base := target.get_pixel(dx, dy)
				var a := c.a
				target.set_pixel(
					dx,
					dy,
					Color(
						base.r * (1.0 - a) + c.r * a,
						base.g * (1.0 - a) + c.g * a,
						base.b * (1.0 - a) + c.b * a,
						clampf(base.a + a * (1.0 - base.a), 0.0, 1.0)
					)
				)


func _texture_to_image(tex: Texture2D) -> Image:
	if tex == null:
		return null
	var img := tex.get_image()
	return img if img != null and not img.is_empty() else null

