extends SceneTree
## Four head-only previews (layered mannequin). CPU capture matches engine draw order.
##   godot --path . --headless --script res://tools/render_four_profile_preview.gd

const TunerBodyVisualScript = preload("res://scripts/tools/tuner_body_visual.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

## Procedural line families (see guides/nose_line_reference.png): broad, curve, soft hook, sharp hook
const NOSE_PATHS := [
	"res://assets/characters/Noses/nose1.png",
	"res://assets/characters/Noses/nose5.png",
	"res://assets/characters/Noses/nose9.png",
	"res://assets/characters/Noses/nose13.png",
]

const SHEET_W := 800
const SHEET_H := 400
const HEAD_ANCHORS := [
	Vector2(100, 350),
	Vector2(300, 350),
	Vector2(500, 350),
	Vector2(700, 350),
]
const HEAD_VIEW_SCALE := 0.55


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_path := _out_path()
	await process_frame
	var preview_root := Node2D.new()
	root.add_child(preview_root)

	var profiles: Array[Dictionary] = _profiles()
	for i in profiles.size():
		var p: Dictionary = profiles[i]
		var anchor := Node2D.new()
		anchor.position = HEAD_ANCHORS[i]
		anchor.scale = Vector2(HEAD_VIEW_SCALE, HEAD_VIEW_SCALE)
		preview_root.add_child(anchor)

		var visual: Node2D = TunerBodyVisualScript.new()
		anchor.add_child(visual)

		var layout := PartsRegistry.clone_layout(PartsRegistry.get_layout())
		layout.hair_texture_path = PartsRegistry.hair_texture_path_for_id(int(p["hair_id"]))
		layout.nose_texture_path = str(p["nose_path"])
		layout.nose_scale_mul = 1.0  ## Fine-tune × auto_nose_scale_mul in TunerBodyVisual
		layout.brow_texture_path = Phenotype.brow_texture_path(str(p["brow_id"]))
		layout.eye_scale_mul = float(p["eye_scale_mul"])
		layout.eye_aspect = float(p["eye_aspect"])
		layout.pupil_color = p["pupil_color"] as Color

		visual.call("apply_layout", visual, layout)
		visual.call("set_clothing_layer_visible", false)
		var body_spr: Sprite2D = visual.call("get_body_sprite") as Sprite2D
		if body_spr:
			body_spr.visible = false
		visual.call("apply_body_build_scale", Vector2.ONE, p["head_scale"] as Vector2)
		visual.call("apply_preview_skin", p["skin"] as Color)
		var hair_col: Color = PartsRegistry.hair_tone_to_color(str(p["hair_tone"]))
		var brow: Sprite2D = visual.call("get_brow_sprite") as Sprite2D
		if brow:
			brow.modulate = hair_col
		visual.call("set_eye_scale_mul", float(p["eye_scale_mul"]))
		visual.call("freeze_eyes_for_preview")
		var hair: Sprite2D = visual.call("get_hair_sprite") as Sprite2D
		if hair:
			hair.modulate = hair_col

	await process_frame
	await process_frame

	var sheet := Image.create(SHEET_W, SHEET_H, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.16, 0.14, 0.12, 1.0))
	var order: Array[Dictionary] = []
	_gather_drawables(preview_root, order)
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["z"]) < int(b["z"]))
	for item in order:
		_draw_sprite(sheet, item)

	var abs := out_path
	if abs.begins_with("res://"):
		abs = ProjectSettings.globalize_path(abs)
	if sheet.save_png(abs) != OK:
		push_error("save failed: %s" % abs)
		quit(1)
		return
	print("FOUR_HEAD_PREVIEW saved %s" % abs)
	quit(0)


func _profiles() -> Array[Dictionary]:
	return [
		{
			"label": "Stocky",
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
			"label": "Tall",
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
			"label": "Wide",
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
			"label": "Narrow",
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


func _z_for(spr: Sprite2D) -> int:
	match spr.name:
		"HeadSprite":
			return 2
		"Nose":
			return 3
		"Brow":
			return 4
		"HairFront", "Hair":
			return 5
		"EyeLeft", "EyeRight":
			return 6
		"Pupil":
			return 7
		_:
			return 0


func _gather_drawables(node: Node, out: Array[Dictionary]) -> void:
	if node is Sprite2D:
		var spr := node as Sprite2D
		if spr.name in ["BodySprite", "HideClothing", "Pupil"]:
			return
		if spr.visible and spr.texture:
			out.append({"sprite": spr, "z": _z_for(spr)})
	for child in node.get_children():
		_gather_drawables(child, out)


func _draw_sprite(target: Image, item: Dictionary) -> void:
	var spr: Sprite2D = item["sprite"]
	var piece := spr.texture.get_image()
	if piece == null or piece.is_empty():
		return
	piece = piece.duplicate()
	var is_eye: bool = spr.name in ["EyeLeft", "EyeRight"]
	var interp := Image.INTERPOLATE_CUBIC
	if spr.name == "Nose":
		interp = Image.INTERPOLATE_BILINEAR
	var xf := spr.global_transform
	var sc := Vector2(xf.x.length(), xf.y.length())
	var w := maxi(int(roundf(float(piece.get_width()) * sc.x)), 1)
	var h := maxi(int(roundf(float(piece.get_height()) * sc.y)), 1)
	piece.resize(w, h, interp)
	if spr.flip_h:
		piece.flip_x()
	if absf(spr.global_rotation) > 0.001:
		piece.rotate(spr.global_rotation)
	var mod: Color = spr.modulate
	var alpha_cut := 0.02
	for y in piece.get_height():
		for x in piece.get_width():
			var c: Color = piece.get_pixel(x, y)
			if c.a < alpha_cut:
				continue
			c = Color(c.r * mod.r, c.g * mod.g, c.b * mod.b, c.a * mod.a)
			piece.set_pixel(x, y, c)
	if is_eye:
		_stamp_pupil_on_eye_piece(spr, piece, sc, interp)
	var pos := spr.global_position
	if spr.centered:
		pos -= Vector2(piece.get_width(), piece.get_height()) * 0.5
	var ox := int(roundf(pos.x))
	var oy := int(roundf(pos.y))
	_blend_image(target, piece, Vector2i(ox, oy))


func _stamp_pupil_on_eye_piece(eye: Sprite2D, eye_piece: Image, eye_sc: Vector2, interp: Image.Interpolation) -> void:
	var pupil := eye.get_node_or_null("Pupil") as Sprite2D
	if pupil == null or not pupil.visible or pupil.texture == null:
		return
	var pup := pupil.texture.get_image().duplicate()
	var psc := pupil.scale * eye_sc
	var pw := maxi(int(roundf(float(pup.get_width()) * psc.x)), 1)
	var ph := maxi(int(roundf(float(pup.get_height()) * psc.y)), 1)
	pup.resize(pw, ph, interp)
	var pm: Color = pupil.modulate
	for y in pup.get_height():
		for x in pup.get_width():
			var c: Color = pup.get_pixel(x, y)
			if c.a < 0.02:
				continue
			c = Color(c.r * pm.r, c.g * pm.g, c.b * pm.b, c.a * pm.a)
			pup.set_pixel(x, y, c)
	var offset := pupil.position * eye_sc
	var cx := int(roundf(float(eye_piece.get_width()) * 0.5 + offset.x))
	var cy := int(roundf(float(eye_piece.get_height()) * 0.5 + offset.y))
	for y in pup.get_height():
		for x in pup.get_width():
			var c: Color = pup.get_pixel(x, y)
			if c.a < 0.02:
				continue
			var dx: int = cx - pw / 2 + x
			var dy: int = cy - ph / 2 + y
			if dx < 0 or dy < 0 or dx >= eye_piece.get_width() or dy >= eye_piece.get_height():
				continue
			var dst: Color = eye_piece.get_pixel(dx, dy)
			var a: float = c.a
			eye_piece.set_pixel(
				dx,
				dy,
				Color(
					dst.r * (1.0 - a) + c.r * a,
					dst.g * (1.0 - a) + c.g * a,
					dst.b * (1.0 - a) + c.b * a,
					clampf(dst.a + a * (1.0 - dst.a), 0.0, 1.0)
				)
			)


func _blend_image(target: Image, piece: Image, origin: Vector2i) -> void:
	var tw := target.get_width()
	var th := target.get_height()
	for y in piece.get_height():
		for x in piece.get_width():
			var c: Color = piece.get_pixel(x, y)
			if c.a < 0.02:
				continue
			var dx := origin.x + x
			var dy := origin.y + y
			if dx < 0 or dy < 0 or dx >= tw or dy >= th:
				continue
			var dst: Color = target.get_pixel(dx, dy)
			var a: float = c.a
			target.set_pixel(
				dx,
				dy,
				Color(
					dst.r * (1.0 - a) + c.r * a,
					dst.g * (1.0 - a) + c.g * a,
					dst.b * (1.0 - a) + c.b * a,
					clampf(dst.a + a * (1.0 - dst.a), 0.0, 1.0)
				)
			)