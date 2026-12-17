extends SceneTree
## Measure where old nose2 content lands vs eyes on the real Player mannequin.
## SKIP_SINGLE_INSTANCE=1 godot --path . --script res://tools/measure_nose_slot.gd

const PLAYER_SCENE := "res://scenes/Player.tscn"
const OUT := "res://Tests/logs/nose_slot_reference.png"


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var svc = root.get_node_or_null("/root/PlaceholderCardService")
	var player: Node = (load(PLAYER_SCENE) as PackedScene).instantiate()
	root.add_child(player)
	svc.apply_to_player(player)
	for _i in range(6):
		await process_frame

	var sprite: Sprite2D = player.get_node("Sprite") as Sprite2D
	var head: Node2D = sprite.get_node("HeadPivot") as Node2D
	var bv: Node = sprite.get_node("BodyVisual")
	## Swap to OLD nose2 for the slot measurement (ignore procedural).
	var old_tex: Texture2D = load("res://assets/characters/Noses/nose2.png") as Texture2D
	bv.call("set_procedural_nose_ink", false)
	bv.call("set_nose_scale_mul", 0.9)
	bv.call("set_nose_local_px", Vector2(19.81, -147.61))
	bv.call("set_nose_texture", old_tex)
	var nose: Sprite2D = head.get_node("Nose") as Sprite2D
	nose.modulate = Color(0.78, 0.58, 0.42, 1.0)
	var eye_l: Sprite2D = head.get_node("EyeLeft") as Sprite2D
	var eye_r: Sprite2D = head.get_node("EyeRight") as Sprite2D
	var brow: Sprite2D = head.get_node_or_null("Brow") as Sprite2D
	await process_frame

	print("=== NOSE SLOT ===")
	print("nose_local_px layout: ", bv.call("nose_local_px"))
	print("nose_scale_mul: ", bv.call("nose_scale_mul"))
	print("nose.position: ", nose.position, " scale:", nose.scale, " tex:", nose.texture.get_width(), "x", nose.texture.get_height())
	print("eyeL.position: ", eye_l.position, " scale:", eye_l.scale)
	print("eyeR.position: ", eye_r.position, " scale:", eye_r.scale)
	if brow:
		print("brow.position: ", brow.position, " scale:", brow.scale)

	## Content center of nose2 in sprite-local → head-local.
	var img: Image = nose.texture.get_image()
	img.convert(Image.FORMAT_RGBA8)
	var x0 := 9999
	var y0 := 9999
	var x1 := -1
	var y1 := -1
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.08 and (c.r + c.g + c.b) > 0.12:
				x0 = mini(x0, x)
				y0 = mini(y0, y)
				x1 = maxi(x1, x)
				y1 = maxi(y1, y)
	var content_center_tex := Vector2(float(x0 + x1) * 0.5, float(y0 + y1) * 0.5)
	var tex_center := Vector2(float(img.get_width()), float(img.get_height())) * 0.5
	var content_offset_tex := content_center_tex - tex_center
	## Sprite2D centered: tex pixel p maps to local (p - tex_center) * scale
	var content_in_nose_local := content_offset_tex * nose.scale.x
	var content_in_head := nose.position + content_in_nose_local
	var content_size_head := Vector2(float(x1 - x0 + 1), float(y1 - y0 + 1)) * nose.scale.x
	print("nose2 content bbox tex: ", Vector2(x0, y0), " .. ", Vector2(x1, y1))
	print("nose2 content center head-local: ", content_in_head)
	print("nose2 content size head-local: ", content_size_head)
	print("mid eyes head-local: ", (eye_l.position + eye_r.position) * 0.5)
	print("delta content_center - mid_eyes: ", content_in_head - (eye_l.position + eye_r.position) * 0.5)
	## What sprite.position a centered 64x64 mask needs so its center == content_in_head
	print("target sprite.pos for centered 64 mask: ", content_in_head)
	print("target scale for 64 mask to match content w: ", content_size_head.x / 64.0)
	print("target scale for 64 mask to match content h: ", content_size_head.y / 64.0)

	## Capture zoomed head with OLD nose for visual reference.
	var vp := SubViewport.new()
	vp.size = Vector2i(280, 280)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	root.add_child(vp)
	var world := Node2D.new()
	vp.add_child(world)
	player.get_parent().remove_child(player)
	world.add_child(player)
	(player as Node2D).position = Vector2(140, 250)
	var cam := Camera2D.new()
	cam.enabled = true
	cam.zoom = Vector2(4.6, 4.6)
	world.add_child(cam)
	await process_frame
	cam.global_position = head.global_position + Vector2(4.0, -22.0)
	await process_frame
	await RenderingServer.frame_post_draw
	var shot := vp.get_texture().get_image()
	shot.convert(Image.FORMAT_RGBA8)
	shot.save_png(OUT)
	print("WROTE ", OUT)
	quit(0)
