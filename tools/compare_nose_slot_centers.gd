extends SceneTree
const PN = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")
const OUT := "res://Tests/logs/nose_slot_old_vs_proc.png"


func _init() -> void:
	call_deferred("go")


func go() -> void:
	await process_frame
	var svc = root.get_node("/root/PlaceholderCardService")
	var player = load("res://scenes/Player.tscn").instantiate()
	root.add_child(player)
	svc.apply_to_player(player)
	for i in 6:
		await process_frame
	var head: Node2D = player.get_node("Sprite/HeadPivot")
	var bv: Node = player.get_node("Sprite/BodyVisual")
	var eye_l: Sprite2D = head.get_node("EyeLeft")
	var eye_r: Sprite2D = head.get_node("EyeRight")
	print("eyeL ", eye_l.position, " eyeR ", eye_r.position, " mid ", (eye_l.position + eye_r.position) * 0.5)

	bv.call("set_procedural_nose_ink", false)
	bv.call("set_nose_scale_mul", 0.9)
	bv.call("set_nose_local_px", Vector2(19.81, -147.61))
	bv.call("set_nose_texture", load("res://assets/characters/Noses/nose2.png"))
	var nose: Sprite2D = head.get_node("Nose")
	nose.modulate = Color(0.78, 0.58, 0.42, 1.0)
	await process_frame
	print("OLD content ", _content_center(nose), " pos ", nose.position, " sc ", nose.scale, " size ", _content_size(nose))

	bv.call("set_nose_scale_mul", Phenotype.procedural_nose_scale_mul())
	bv.call("set_nose_local_px", Phenotype.procedural_nose_local_px())
	bv.call("set_nose_texture", PN.texture_for_params({
		"family": 1, "width_mul": 1.0, "length_mul": 1.0, "hook": 0.0, "nostril_mul": 1.0
	}))
	bv.call("set_procedural_nose_ink", true)
	nose.modulate = PN.tint_for_skin(Color(0.78, 0.58, 0.42, 1.0))
	await process_frame
	print("PROC scale_mul ", Phenotype.procedural_nose_scale_mul(), " local ", Phenotype.procedural_nose_local_px())
	print("PROC content ", _content_center(nose), " pos ", nose.position, " sc ", nose.scale, " size ", _content_size(nose))

	## Side-by-side capture: old | proc
	var sheet := Image.create(560, 280, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.15, 0.14, 0.12, 1.0))
	var vp := SubViewport.new()
	vp.size = Vector2i(260, 260)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	root.add_child(vp)
	var world := Node2D.new()
	vp.add_child(world)
	player.get_parent().remove_child(player)
	world.add_child(player)
	(player as Node2D).position = Vector2(130, 240)
	var cam := Camera2D.new()
	cam.enabled = true
	cam.zoom = Vector2(4.6, 4.6)
	world.add_child(cam)
	cam.global_position = head.global_position + Vector2(4, -22)

	## proc shot
	await process_frame
	await RenderingServer.frame_post_draw
	var proc_shot := vp.get_texture().get_image()
	proc_shot.convert(Image.FORMAT_RGBA8)
	sheet.blit_rect(proc_shot, Rect2i(0, 0, 260, 260), Vector2i(290, 10))

	## old shot
	bv.call("set_procedural_nose_ink", false)
	bv.call("set_nose_scale_mul", 0.9)
	bv.call("set_nose_local_px", Vector2(19.81, -147.61))
	bv.call("set_nose_texture", load("res://assets/characters/Noses/nose2.png"))
	nose.modulate = Color(0.78, 0.58, 0.42, 1.0)
	await process_frame
	await RenderingServer.frame_post_draw
	var old_shot := vp.get_texture().get_image()
	old_shot.convert(Image.FORMAT_RGBA8)
	sheet.blit_rect(old_shot, Rect2i(0, 0, 260, 260), Vector2i(10, 10))

	sheet.save_png(OUT)
	print("WROTE ", OUT)
	quit()


func _content_center(nose: Sprite2D) -> Vector2:
	var img := nose.texture.get_image()
	img.convert(Image.FORMAT_RGBA8)
	var x0 := 9999
	var y0 := 9999
	var x1 := -1
	var y1 := -1
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.05 and (c.r + c.g + c.b) > 0.05:
				x0 = mini(x0, x)
				y0 = mini(y0, y)
				x1 = maxi(x1, x)
				y1 = maxi(y1, y)
	var cc := Vector2(float(x0 + x1) * 0.5, float(y0 + y1) * 0.5)
	var tc := Vector2(float(img.get_width()), float(img.get_height())) * 0.5
	return nose.position + (cc - tc) * nose.scale.x


func _content_size(nose: Sprite2D) -> Vector2:
	var img := nose.texture.get_image()
	img.convert(Image.FORMAT_RGBA8)
	var x0 := 9999
	var y0 := 9999
	var x1 := -1
	var y1 := -1
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.05 and (c.r + c.g + c.b) > 0.05:
				x0 = mini(x0, x)
				y0 = mini(y0, y)
				x1 = maxi(x1, x)
				y1 = maxi(y1, y)
	return Vector2(float(x1 - x0 + 1), float(y1 - y0 + 1)) * nose.scale.x
