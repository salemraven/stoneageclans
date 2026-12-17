extends SceneTree
## Random layered NPC headshots with procedural example noses + varied face genes.
## Needs a real renderer (NO --headless):
## SKIP_SINGLE_INSTANCE=1 godot --path . --script res://tools/render_random_npc_faces.gd

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")
const BirthEngine = preload("res://scripts/genetics/birth_engine.gd")
const GenomeOps = preload("res://scripts/genetics/genome_ops.gd")
const Catalog = preload("res://scripts/genetics/locus_catalog.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const PLAYER_SCENE := "res://scenes/Player.tscn"

const OUT := "res://Tests/logs/random_npc_faces.png"
const OUT_DESKTOP := "/Users/macbook/Desktop/random_npc_faces.png"
const COLS := 4
const ROWS := 4
const CELL := 200
const ZOOM := 4.4


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	if not Phenotype.USE_PROCEDURAL_NOSE:
		push_error("USE_PROCEDURAL_NOSE is off")
		quit(1)
		return
	var svc = root.get_node_or_null("/root/PlaceholderCardService")
	if svc == null:
		push_error("PlaceholderCardService missing")
		quit(1)
		return

	ProceduralNose._cache.clear()
	ProceduralNose._base_masks.clear()

	var sheet := Image.create(8 + COLS * CELL, 8 + ROWS * CELL, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.22, 0.24, 0.20, 1.0))

	var vp := SubViewport.new()
	vp.size = Vector2i(CELL - 8, CELL - 8)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	root.add_child(vp)
	var world := Node2D.new()
	vp.add_child(world)

	var rng := RandomNumberGenerator.new()
	rng.randomize()

	for row in ROWS:
		for col in COLS:
			var idx: int = row * COLS + col
			var player: Node = (load(PLAYER_SCENE) as PackedScene).instantiate()
			world.add_child(player)
			if player is Node2D:
				(player as Node2D).position = Vector2(float(vp.size.x) * 0.5, float(vp.size.y) * 0.95)

			var genome: Dictionary = GenomeOps.random_founder_genome(rng)
			## Random liked-sheet nose (1–16), not sequential.
			var family: int = rng.randi_range(1, 16)
			_force_nose_family(genome, family, rng)
			BirthEngine.apply_genome(player, genome)

			svc.apply_to_player(player)

			var sprite: Sprite2D = player.get_node_or_null("Sprite") as Sprite2D
			var body_visual: Node = sprite.get_node_or_null("BodyVisual") if sprite else null
			var head: Node2D = sprite.get_node_or_null("HeadPivot") as Node2D if sprite else null
			## Re-assert procedural nose (layout already applied).
			if body_visual:
				var params: Dictionary = Phenotype.nose_params_from_genome(genome)
				player.set_meta("procedural_nose_params", params)
				if body_visual.has_method("set_nose_scale_mul"):
					body_visual.call("set_nose_scale_mul", Phenotype.procedural_nose_scale_mul())
				if body_visual.has_method("set_nose_local_px"):
					body_visual.call("set_nose_local_px", Phenotype.procedural_nose_local_px())
				if body_visual.has_method("set_nose_texture"):
					body_visual.call("set_nose_texture", ProceduralNose.texture_for_params(params))
				if body_visual.has_method("set_procedural_nose_ink"):
					body_visual.call("set_procedural_nose_ink", false)

			var skin: Color = Phenotype.skin_modulate_from_genome(genome)
			if body_visual and body_visual.has_method("apply_preview_skin"):
				body_visual.call("apply_preview_skin", skin)
			if head:
				var nose: Sprite2D = head.get_node_or_null("Nose") as Sprite2D
				if nose:
					nose.modulate = skin
					nose.visible = true
				var head_spr: Sprite2D = head.get_node_or_null("HeadSprite") as Sprite2D
				if head_spr:
					head_spr.modulate = skin
				var brow: Sprite2D = head.get_node_or_null("Brow") as Sprite2D
				if brow:
					brow.modulate = skin
					brow.visible = true
				for eye_name in ["EyeLeft", "EyeRight"]:
					var eye: Sprite2D = head.get_node_or_null(eye_name) as Sprite2D
					if eye:
						eye.modulate = Color.WHITE
						eye.visible = true
				var hair: Sprite2D = head.get_node_or_null("HairFront") as Sprite2D
				if hair:
					var tone: String = Phenotype.hair_tone_from_genome(genome)
					hair.modulate = PartsRegistry.hair_tone_to_color(tone)
				var body_spr: Sprite2D = player.get_node_or_null("Sprite/BodyVisual/BodySprite") as Sprite2D
				if body_spr:
					body_spr.modulate = skin

			for _i in range(5):
				await process_frame

			var cam := Camera2D.new()
			cam.enabled = true
			cam.zoom = Vector2(ZOOM, ZOOM)
			world.add_child(cam)
			if head:
				cam.global_position = head.global_position + Vector2(4.0, -22.0)
			await process_frame
			await RenderingServer.frame_post_draw

			var shot: Image = vp.get_texture().get_image()
			shot.convert(Image.FORMAT_RGBA8)
			var copy := Image.create(shot.get_width(), shot.get_height(), false, Image.FORMAT_RGBA8)
			copy.copy_from(shot)
			sheet.blit_rect(
				copy,
				Rect2i(Vector2i.ZERO, copy.get_size()),
				Vector2i(8 + col * CELL + 4, 8 + row * CELL + 4)
			)
			print("cell %d fam=%d skin=%s hair=%s" % [
				idx, family, str(Phenotype.skin_tone_label(genome)), Phenotype.hair_tone_from_genome(genome)
			])
			cam.queue_free()
			player.queue_free()
			await process_frame

	sheet.save_png(OUT)
	sheet.save_png(OUT_DESKTOP)
	print("WROTE ", OUT)
	print("WROTE ", OUT_DESKTOP)
	quit(0)


func _force_nose_family(genome: Dictionary, family: int, rng: RandomNumberGenerator) -> void:
	var id := str(clampi(family, 1, 16))
	var other := str((family % 16) + 1)
	if rng.randf() < 0.45:
		genome[Catalog.NOSE] = [id, other]
	else:
		genome[Catalog.NOSE] = [id, id]
	genome[Catalog.NOSE_STRENGTH] = [str(rng.randi_range(1, 5)), str(rng.randi_range(1, 5))]
