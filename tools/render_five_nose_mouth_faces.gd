extends SceneTree
## Five faces: nose ids 1–5 + emotions angry,fear,neutral,sad,happy. Run validate first.

const TunerBodyVisual = preload("res://scripts/tools/tuner_body_visual.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

const NOSES := ["1", "2", "3", "4", "5"]
const MOUTHS := ["angry", "fear", "neutral", "sad", "happy"]
const CELL := 200
const OUT := "/opt/cursor/artifacts/five_nose_mouth_faces.png"

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var root2d := Node2D.new()
	root.add_child(root2d)
	for i in 5:
		var anchor := Node2D.new()
		anchor.position = Vector2(float(i * CELL + CELL / 2), 175.0)
		anchor.scale = Vector2(0.52, 0.52)
		root2d.add_child(anchor)
		var visual: Node2D = TunerBodyVisual.new()
		anchor.add_child(visual)
		var layout := PartsRegistry.clone_layout(PartsRegistry.get_layout())
		layout.hair_texture_path = PartsRegistry.hair_texture_path_for_id(1 + i)
		layout.nose_texture_path = Phenotype.nose_texture_path(NOSES[i])
		layout.nose_scale_mul = 0.7
		layout.brow_texture_path = Phenotype.brow_texture_path("4")
		layout.mouth_visible = true
		layout.mouth_emotion = MOUTHS[i]
		visual.call("apply_layout", visual, layout)
		visual.call("set_clothing_layer_visible", false)
		var body: Sprite2D = visual.call("get_body_sprite") as Sprite2D
		if body:
			body.visible = false
		visual.call("apply_body_build_scale", Vector2.ONE, Vector2(1.06, 0.98))
		visual.call("apply_preview_skin", Phenotype.SKIN_MID)
		visual.call("set_mouth_emotion", MOUTHS[i])
		visual.call("set_mouth_visible", true)
		visual.call("freeze_eyes_for_preview")
		var hair: Sprite2D = visual.call("get_hair_sprite") as Sprite2D
		if hair:
			hair.modulate = PartsRegistry.hair_tone_to_color("DarkBrown")
	await process_frame
	await process_frame
	var sheet := Image.create(5 * CELL, 240, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.14, 0.12, 0.11, 1.0))
	var order: Array = []
	_gather(root2d, order)
	for spr in order:
		_stamp(sheet, spr as Sprite2D)
	sheet.save_png(OUT)
	print("FIVE_NOSE_MOUTH_FACES saved %s" % OUT)
	quit(0)


func _gather(n: Node, out: Array) -> void:
	if n is Sprite2D and n.name not in ["BodySprite", "Pupil"]:
		if (n as Sprite2D).visible and (n as Sprite2D).texture:
			out.append(n)
	for c in n.get_children():
		_gather(c, out)


func _stamp(target: Image, spr: Sprite2D) -> void:
	var piece := spr.texture.get_image().duplicate()
	var interp := Image.INTERPOLATE_BILINEAR if spr.name in ["Mouth", "Nose"] else Image.INTERPOLATE_CUBIC
	var sc := Vector2(spr.global_transform.x.length(), spr.global_transform.y.length())
	var w := maxi(int(roundf(piece.get_width() * sc.x)), 1)
	var h := maxi(int(roundf(piece.get_height() * sc.y)), 1)
	piece.resize(w, h, interp)
	if spr.flip_h:
		piece.flip_x()
	var mod: Color = spr.modulate
	for y in piece.get_height():
		for x in piece.get_width():
			var c: Color = piece.get_pixel(x, y)
			if c.a < 0.05:
				continue
			c = Color(c.r * mod.r, c.g * mod.g, c.b * mod.b, c.a * mod.a)
			piece.set_pixel(x, y, c)
	var pos := spr.global_position - Vector2(w, h) * 0.5 if spr.centered else spr.global_position
	var ox := int(roundf(pos.x))
	var oy := int(roundf(pos.y))
	for y in h:
		for x in w:
			var c: Color = piece.get_pixel(x, y)
			if c.a < 0.05:
				continue
			var dx := ox + x
			var dy := oy + y
			if dx < 0 or dy < 0 or dx >= target.get_width() or dy >= target.get_height():
				continue
			var d: Color = target.get_pixel(dx, dy)
			var a: float = c.a
			target.set_pixel(dx, dy, Color(d.r * (1.0 - a) + c.r * a, d.g * (1.0 - a) + c.g * a, d.b * (1.0 - a) + c.b * a, 1.0))