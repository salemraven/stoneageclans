extends SceneTree
## Five reference nose families × four head builds (same placement pipeline as in-game).
##   godot --path . --headless --script res://tools/render_nose_families_matrix.gd

const TunerBodyVisualScript = preload("res://scripts/tools/tuner_body_visual.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const NOSE_IDS := ["1", "2", "3", "4", "5"]
const COLS := 5
const ROWS := 4
const CELL_W := 160
const CELL_H := 220
const HEAD_VIEW_SCALE := 0.52

const SHEET_W := COLS * CELL_W
const SHEET_H := ROWS * CELL_H + 8


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_path := _out_path()
	await process_frame
	var preview_root := Node2D.new()
	root.add_child(preview_root)
	var row_profiles: Array[Dictionary] = _row_profiles()

	for r in row_profiles.size():
		var p: Dictionary = row_profiles[r]
		for c in NOSE_IDS.size():
			var nose_id: String = NOSE_IDS[c]
			var anchor := Node2D.new()
			anchor.position = Vector2(
				float(c * CELL_W + CELL_W / 2),
				float(r * CELL_H + 175)
			)
			anchor.scale = Vector2(HEAD_VIEW_SCALE, HEAD_VIEW_SCALE)
			preview_root.add_child(anchor)
			_spawn_head(anchor, p, nose_id)

	await process_frame
	await process_frame

	var sheet := Image.create(SHEET_W, SHEET_H, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.14, 0.12, 0.11, 1.0))
	for c in NOSE_IDS.size():
		_chip(sheet, Vector2i(c * CELL_W + 8, 6), "nose %s" % NOSE_IDS[c])
	for r in row_profiles.size():
		_chip(sheet, Vector2i(4, r * CELL_H + 6), str(row_profiles[r]["label"]))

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
	print("NOSE_FAMILIES_MATRIX saved %s" % abs)
	quit(0)


func _spawn_head(anchor: Node2D, p: Dictionary, nose_id: String) -> void:
	var visual: Node2D = TunerBodyVisualScript.new()
	anchor.add_child(visual)
	var layout := PartsRegistry.clone_layout(PartsRegistry.get_layout())
	layout.hair_texture_path = PartsRegistry.hair_texture_path_for_id(int(p["hair_id"]))
	layout.nose_texture_path = Phenotype.nose_texture_path(nose_id)
	layout.nose_scale_mul = 0.7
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


func _row_profiles() -> Array[Dictionary]:
	return [
		{
			"label": "Stocky",
			"head_scale": Vector2(1.12, 0.90),
			"skin": Phenotype.SKIN_MID,
			"hair_id": 1,
			"hair_tone": "DarkBrown",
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
	return "/opt/cursor/artifacts/nose_five_families_four_builds.png"


func _chip(img: Image, origin: Vector2i, _text: String) -> void:
	for x in range(origin.x, origin.x + 72):
		for y in range(origin.y, origin.y + 10):
			if x < img.get_width() and y < img.get_height():
				img.set_pixel(x, y, Color(0.24, 0.21, 0.19, 1.0))


func _z_for(spr: Sprite2D) -> int:
	match spr.name:
		"HeadSprite": return 2
		"Nose": return 3
		"Brow": return 4
		"HairFront", "Hair": return 5
		"EyeLeft", "EyeRight": return 6
		_: return 0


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
	var interp := Image.INTERPOLATE_CUBIC if spr.name != "Nose" else Image.INTERPOLATE_BILINEAR
	var xf := spr.global_transform
	var sc := Vector2(xf.x.length(), xf.y.length())
	var w := maxi(int(roundf(float(piece.get_width()) * sc.x)), 1)
	var h := maxi(int(roundf(float(piece.get_height()) * sc.y)), 1)
	piece.resize(w, h, interp)
	if spr.flip_h:
		piece.flip_x()
	var mod: Color = spr.modulate
	for y in piece.get_height():
		for x in piece.get_width():
			var c: Color = piece.get_pixel(x, y)
			if c.a < 0.02:
				continue
			c = Color(c.r * mod.r, c.g * mod.g, c.b * mod.b, c.a * mod.a)
			piece.set_pixel(x, y, c)
	var pos := spr.global_position
	if spr.centered:
		pos -= Vector2(piece.get_width(), piece.get_height()) * 0.5
	_blend_image(target, piece, Vector2i(int(roundf(pos.x)), int(roundf(pos.y))))


func _blend_image(target: Image, piece: Image, origin: Vector2i) -> void:
	for y in piece.get_height():
		for x in piece.get_width():
			var c: Color = piece.get_pixel(x, y)
			if c.a < 0.02:
				continue
			var dx := origin.x + x
			var dy := origin.y + y
			if dx < 0 or dy < 0 or dx >= target.get_width() or dy >= target.get_height():
				continue
			var dst: Color = target.get_pixel(dx, dy)
			var a: float = c.a
			target.set_pixel(dx, dy, Color(
				dst.r * (1.0 - a) + c.r * a,
				dst.g * (1.0 - a) + c.g * a,
				dst.b * (1.0 - a) + c.b * a,
				1.0
			))