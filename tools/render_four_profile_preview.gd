extends SceneTree
## Headless: four **head-only** genetics previews (same head1, different head_scale / face / hair).
## Noses: AI gray PNGs tinted via apply_preview_skin (same as in-game nose modulate).
## Usage:
##   godot --path . --headless --script res://tools/render_four_profile_preview.gd

const TunerBodyVisualScript = preload("res://scripts/tools/tuner_body_visual.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const NOSE_PATHS := [
	"res://assets/characters/Noses/gen_stocky.png",
	"res://assets/characters/Noses/gen_lanky.png",
	"res://assets/characters/Noses/gen_wide.png",
	"res://assets/characters/Noses/gen_narrow.png",
]

const SHEET_W := 800
const SHEET_H := 360
const HEAD_ANCHORS := [Vector2(110, 300), Vector2(310, 300), Vector2(510, 300), Vector2(710, 300)]
const HEAD_VIEW_SCALE := 0.38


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
		anchor.position = HEAD_ANCHORS[i]
		anchor.scale = Vector2(HEAD_VIEW_SCALE, HEAD_VIEW_SCALE)
		preview_root.add_child(anchor)

		var visual: Node2D = TunerBodyVisualScript.new()
		visual.name = "BodyVisual"
		anchor.add_child(visual)

		var layout := PartsRegistry.clone_layout(PartsRegistry.get_layout())
		layout.hair_texture_path = PartsRegistry.hair_texture_path_for_id(int(p["hair_id"]))
		layout.nose_texture_path = str(p["nose_path"])
		layout.nose_scale_mul = 0.9
		layout.brow_texture_path = Phenotype.brow_texture_path(str(p["brow_id"]))
		layout.eye_scale_mul = float(p["eye_scale_mul"])
		layout.eye_aspect = float(p["eye_aspect"])
		layout.pupil_color = p["pupil_color"] as Color

		visual.call("apply_layout", visual, layout)
		visual.call("set_clothing_layer_visible", false)
		var body_spr: Sprite2D = visual.call("get_body_sprite") as Sprite2D
		if body_spr:
			body_spr.visible = false
		## Four skull builds on one head PNG — height / width on HeadPivot only.
		visual.call("apply_body_build_scale", Vector2.ONE, p["head_scale"] as Vector2)
		visual.call("apply_preview_skin", p["skin"] as Color)
		visual.call("set_eye_scale_mul", float(p["eye_scale_mul"]))
		visual.call("freeze_eyes_for_preview")
		var hair: Sprite2D = visual.call("get_hair_sprite") as Sprite2D
		if hair:
			hair.modulate = PartsRegistry.hair_tone_to_color(str(p["hair_tone"]))

	await process_frame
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
	print("FOUR_HEAD_PREVIEW saved %s size %s" % [abs, sheet.get_size()])
	for i in profiles.size():
		var p: Dictionary = profiles[i]
		print(
			"  [%d] %s head_scale=%s hair=%s tone=%s nose=%s brow=%s eye=%.2f/%.2f pupil=%s skin=%s"
			% [
				i + 1,
				p["label"],
				p["head_scale"],
				p["hair_id"],
				p["hair_tone"],
				p["nose_path"],
				p["brow_id"],
				p["eye_scale_mul"],
				p["eye_aspect"],
				p["pupil_color"],
				p["skin"],
			]
		)
	quit(0)


func _profiles() -> Array[Dictionary]:
	return [
		{
			"label": "Stocky skull",
			"head_scale": Vector2(1.12, 0.90),
			"skin": Phenotype.SKIN_MID,
			"hair_id": 1,
			"hair_tone": "DarkBrown",
			"nose_path": NOSE_PATHS[0],
			"brow_id": "4",
			"eye_scale_mul": 0.88,
			"eye_aspect": 1.06,
			"pupil_color": Color(0.45, 0.24, 0.10, 1.0),
		},
		{
			"label": "Tall skull",
			"head_scale": Vector2(0.92, 1.14),
			"skin": Phenotype.SKIN_LIGHT,
			"hair_id": 7,
			"hair_tone": "Black",
			"nose_path": NOSE_PATHS[1],
			"brow_id": "8",
			"eye_scale_mul": 1.12,
			"eye_aspect": 0.94,
			"pupil_color": Color(0.62, 0.40, 0.14, 1.0),
		},
		{
			"label": "Wide skull",
			"head_scale": Vector2(1.18, 1.02),
			"skin": Phenotype.SKIN_DARK,
			"hair_id": 12,
			"hair_tone": "Auburn",
			"nose_path": NOSE_PATHS[2],
			"brow_id": "4",
			"eye_scale_mul": 1.00,
			"eye_aspect": 1.08,
			"pupil_color": Color(0.28, 0.42, 0.78, 1.0),
		},
		{
			"label": "Narrow skull",
			"head_scale": Vector2(0.86, 1.06),
			"skin": Phenotype.SKIN_MID.lerp(Phenotype.SKIN_DARK, 0.55),
			"hair_id": 4,
			"hair_tone": "Gray",
			"nose_path": NOSE_PATHS[3],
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
	return "/opt/cursor/artifacts/four_head_profile_preview.png"


func _capture_tree(node: Node, target: Image) -> void:
	var layers: Array[Dictionary] = []
	_collect_sprites(node, layers)
	layers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["z"]) < int(b["z"]))
	for layer in layers:
		_blit_layer(target, layer)


func _collect_sprites(node: Node, layers: Array[Dictionary]) -> void:
	if node is Sprite2D:
		var spr := node as Sprite2D
		if spr.name == "BodySprite" or spr.name == "HideClothing":
			return
		if spr.texture and spr.visible:
			var z := 0
			match spr.name:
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
			if spr.name in ["EyeLeft", "EyeRight"]:
				## Sclera stays white; skin modulate must not tint procedural eyes in captures.
				spr.modulate = Color.WHITE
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
		if px <= 120_000:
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