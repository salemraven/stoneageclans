extends SceneTree
## All 14 genetics nose ids on the same head build (placement check).
##   godot --path . --headless --script res://tools/render_nose_gallery_on_faces.gd

const TunerBodyVisualScript = preload("res://scripts/tools/tuner_body_visual.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const COLS := 7
const ROWS := 2
const CELL_W := 148
const CELL_H := 230
const HEAD_Y := 188
const HEAD_VIEW_SCALE := 0.44

const SHEET_W := COLS * CELL_W + 8
const SHEET_H := ROWS * CELL_H + 28


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_path := _out_path()
	await process_frame
	var preview_root := Node2D.new()
	root.add_child(preview_root)

	for nose_id in range(1, 15):
		var idx := nose_id - 1
		var col := idx % COLS
		var row := idx / COLS
		var anchor := Node2D.new()
		anchor.position = Vector2(
			float(col * CELL_W + CELL_W / 2),
			float(row * CELL_H + HEAD_Y)
		)
		anchor.scale = Vector2(HEAD_VIEW_SCALE, HEAD_VIEW_SCALE)
		preview_root.add_child(anchor)

		var visual: Node2D = TunerBodyVisualScript.new()
		anchor.add_child(visual)

		var layout := PartsRegistry.clone_layout(PartsRegistry.get_layout())
		layout.hair_texture_path = PartsRegistry.hair_texture_path_for_id(1)
		layout.nose_texture_path = Phenotype.nose_texture_path(str(nose_id))
		layout.nose_scale_mul = 0.7
		layout.brow_texture_path = Phenotype.brow_texture_path("4")
		layout.eye_scale_mul = 0.95
		layout.eye_aspect = 1.0
		layout.pupil_color = Color(0.40, 0.26, 0.12, 1.0)

		visual.call("apply_layout", visual, layout)
		visual.call("set_clothing_layer_visible", false)
		var body_spr: Sprite2D = visual.call("get_body_sprite") as Sprite2D
		if body_spr:
			body_spr.visible = false
		visual.call("apply_body_build_scale", Vector2.ONE, Vector2(1.08, 0.94))
		visual.call("apply_preview_skin", Phenotype.SKIN_MID)
		var hair_col := PartsRegistry.hair_tone_to_color("DarkBrown")
		var brow: Sprite2D = visual.call("get_brow_sprite") as Sprite2D
		if brow:
			brow.modulate = hair_col
		visual.call("set_eye_scale_mul", 0.95)
		visual.call("freeze_eyes_for_preview")
		var hair: Sprite2D = visual.call("get_hair_sprite") as Sprite2D
		if hair:
			hair.modulate = hair_col

	await process_frame
	await process_frame

	var sheet := Image.create(SHEET_W, SHEET_H, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.14, 0.12, 0.11, 1.0))
	for nose_id in range(1, 15):
		var idx := nose_id - 1
		var col := idx % COLS
		var row := idx / COLS
		_paint_label(sheet, Vector2i(col * CELL_W + 6, row * CELL_H + 4), "nose %d" % nose_id)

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
	print("NOSE_GALLERY_14 saved %s" % abs)
	quit(0)


func _out_path() -> String:
	var args := OS.get_cmdline_args()
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size():
			return args[i + 1]
	return "/opt/cursor/artifacts/nose_gallery_14_on_faces.png"


func _paint_label(img: Image, origin: Vector2i, _text: String) -> void:
	# Tiny id chip — dark bar + light tick (no font in headless)
	for x in range(origin.x, origin.x + 52):
		for y in range(origin.y, origin.y + 10):
			if x < img.get_width() and y < img.get_height():
				img.set_pixel(x, y, Color(0.22, 0.20, 0.18, 1.0))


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
	for y in piece.get_height():
		for x in piece.get_width():
			var c: Color = piece.get_pixel(x, y)
			if c.a < 0.02:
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