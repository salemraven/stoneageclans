extends SceneTree
## Real Player mannequin: 3 families × 3 strengths (must look different).
## SKIP_SINGLE_INSTANCE=1 godot --path . --script res://tools/render_procedural_nose_on_faces.gd

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")
const PLAYER_SCENE := "res://scenes/Player.tscn"

const OUT := "res://Tests/logs/procedural_nose_on_faces.png"
const OUT_DESKTOP := "/Users/macbook/Desktop/procedural_nose_on_faces.png"
const CELL := 220
const ZOOM := 4.6

const SKINS: Array[Color] = [
	Color(0.92, 0.76, 0.62, 1.0),
	Color(0.78, 0.58, 0.42, 1.0),
	Color(0.52, 0.36, 0.26, 1.0),
]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var svc = root.get_node_or_null("/root/PlaceholderCardService")
	if svc == null:
		push_error("PlaceholderCardService missing")
		quit(1)
		return

	## Clear bake cache so this run never reuses a stale family texture.
	ProceduralNose._cache.clear()

	var families := [1, 2, 3]
	var strengths := [0.15, 0.5, 0.9]
	var sheet := Image.create(
		8 + strengths.size() * CELL,
		8 + families.size() * CELL,
		false,
		Image.FORMAT_RGBA8
	)
	sheet.fill(Color(0.25, 0.28, 0.22, 1.0))

	var vp := SubViewport.new()
	vp.size = Vector2i(CELL - 8, CELL - 8)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	root.add_child(vp)

	var world := Node2D.new()
	vp.add_child(world)

	var player: Node = (load(PLAYER_SCENE) as PackedScene).instantiate()
	world.add_child(player)
	if player is Node2D:
		(player as Node2D).position = Vector2(float(vp.size.x) * 0.5, float(vp.size.y) * 0.95)
	svc.apply_to_player(player)
	for _i in range(6):
		await process_frame

	var sprite: Sprite2D = player.get_node_or_null("Sprite") as Sprite2D
	var body_visual: Node = sprite.get_node_or_null("BodyVisual") if sprite else null
	var head: Node2D = sprite.get_node_or_null("HeadPivot") as Node2D if sprite else null
	if body_visual == null or head == null:
		push_error("Player missing BodyVisual/HeadPivot after apply_to_player")
		quit(1)
		return

	var cam := Camera2D.new()
	cam.enabled = true
	cam.zoom = Vector2(ZOOM, ZOOM)
	world.add_child(cam)

	var prev_tex: Texture2D = null
	for fi in families.size():
		var family: int = families[fi]
		for si in strengths.size():
			var strength: float = strengths[si]
			var skin: Color = SKINS[si % SKINS.size()]
			var params := {
				"family": family,
				"width_mul": lerpf(0.94, 1.10, strength),
				"length_mul": lerpf(0.97, 1.06, strength),
				"hook": lerpf(-0.02, 0.14, strength),
				"nostril_mul": 1.0,
			}
			var tex: Texture2D = ProceduralNose.texture_for_params(params)
			## Prove each cell gets a distinct bake.
			var key := "%d:%.2f" % [family, strength]
			if prev_tex != null and tex == prev_tex:
				push_error("SAME Texture2D reused for different params %s" % key)
			prev_tex = tex
			print("cell fam=%d strength=%.2f tex_id=%s" % [family, strength, str(tex.get_instance_id())])
			_apply_nose(player, body_visual, tex, skin)
			for _j in range(2):
				await process_frame
			cam.global_position = head.global_position + Vector2(4.0, -22.0)
			vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			await process_frame
			await RenderingServer.frame_post_draw

			var shot: Image = vp.get_texture().get_image()
			if shot == null or shot.get_width() < 2:
				push_error("viewport capture failed (use without --headless)")
				quit(1)
				return
			## Copy immediately — do not keep a live viewport buffer.
			shot.convert(Image.FORMAT_RGBA8)
			var copy := Image.create(shot.get_width(), shot.get_height(), false, Image.FORMAT_RGBA8)
			copy.copy_from(shot)
			sheet.blit_rect(
				copy,
				Rect2i(Vector2i.ZERO, copy.get_size()),
				Vector2i(8 + si * CELL + 4, 8 + fi * CELL + 4)
			)

	sheet.save_png(OUT)
	sheet.save_png(OUT_DESKTOP)
	print("WROTE ", OUT)
	print("WROTE ", OUT_DESKTOP)
	## Also dump raw family masks so you can see 1/2/3 are not clones.
	_dump_family_masks()
	quit(0)


func _dump_family_masks() -> void:
	var strip := Image.create(307 * 3 + 16, 350 + 8, false, Image.FORMAT_RGBA8)
	strip.fill(Color(0.1, 0.1, 0.1, 1.0))
	for f in [1, 2, 3]:
		var img: Image = ProceduralNose.build_image({
			"family": f, "width_mul": 1.0, "length_mul": 1.0, "hook": 0.0, "nostril_mul": 1.0
		})
		## Darken ink for visibility on strip.
		for y in img.get_height():
			for x in img.get_width():
				var c := img.get_pixel(x, y)
				if c.a > 0.05:
					img.set_pixel(x, y, Color(0.15, 0.1, 0.08, c.a))
		strip.blit_rect(img, Rect2i(0, 0, 307, 350), Vector2i(4 + (f - 1) * 307, 4))
	var path := "res://Tests/logs/procedural_nose_families_slot.png"
	strip.save_png(path)
	strip.save_png("/Users/macbook/Desktop/procedural_nose_families_slot.png")
	print("WROTE ", path)


func _apply_nose(player: Node, body_visual: Node, tex: Texture2D, skin: Color) -> void:
	if body_visual.has_method("set_nose_scale_mul"):
		body_visual.call("set_nose_scale_mul", Phenotype.procedural_nose_scale_mul())
	if body_visual.has_method("set_nose_local_px"):
		body_visual.call("set_nose_local_px", Phenotype.procedural_nose_local_px())
	## Force a texture swap even if RID reuse tricks the sprite.
	var head: Node = player.get_node_or_null("Sprite/HeadPivot")
	var nose: Sprite2D = head.get_node_or_null("Nose") as Sprite2D if head else null
	if nose:
		nose.texture = null
	if body_visual.has_method("set_nose_texture"):
		body_visual.call("set_nose_texture", tex)
	if body_visual.has_method("set_procedural_nose_ink"):
		body_visual.call("set_procedural_nose_ink", false)
	var body_spr: Sprite2D = player.get_node_or_null("Sprite/BodyVisual/BodySprite") as Sprite2D
	if body_spr:
		body_spr.modulate = skin
	if head == null:
		return
	var head_spr: Sprite2D = head.get_node_or_null("HeadSprite") as Sprite2D
	if head_spr:
		head_spr.modulate = skin
	var brow: Sprite2D = head.get_node_or_null("Brow") as Sprite2D
	if brow:
		brow.modulate = skin
		brow.visible = true
	nose = head.get_node_or_null("Nose") as Sprite2D
	if nose:
		nose.modulate = skin
		nose.visible = true
	for eye_name in ["EyeLeft", "EyeRight"]:
		var eye: Sprite2D = head.get_node_or_null(eye_name) as Sprite2D
		if eye:
			eye.modulate = Color.WHITE
			eye.visible = true
