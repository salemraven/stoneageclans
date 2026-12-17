extends SceneTree
## Five NPC headshots — one emotion mouth each — locked layout + genetic nose/mouth scale.
## SKIP_SINGLE_INSTANCE=1 godot --path . --script res://tools/render_emotion_mouth_faces.gd

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")
const BirthEngine = preload("res://scripts/genetics/birth_engine.gd")
const GenomeOps = preload("res://scripts/genetics/genome_ops.gd")
const Catalog = preload("res://scripts/genetics/locus_catalog.gd")
const PLAYER_SCENE := "res://scenes/Player.tscn"

const OUT := "res://Tests/logs/emotion_mouth_faces.png"
const OUT_DESKTOP := "/Users/macbook/Desktop/emotion_mouth_faces.png"

const EMOTIONS: Array[String] = ["angry", "fear", "neutral", "sad", "happy"]

const COLS := 5
const ROWS := 1
const CELL := 220
const LABEL_H := 36
const ZOOM := 4.5


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var svc = root.get_node_or_null("/root/PlaceholderCardService")
	if svc == null:
		push_error("PlaceholderCardService missing")
		quit(1)
		return

	ProceduralNose._cache.clear()
	ProceduralNose._base_masks.clear()

	var sheet_w := 8 + COLS * CELL
	var sheet_h := 8 + ROWS * CELL + LABEL_H
	var sheet := Image.create(sheet_w, sheet_h, false, Image.FORMAT_RGBA8)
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

	for col in COLS:
		var emotion: String = EMOTIONS[col]
		var player: Node = (load(PLAYER_SCENE) as PackedScene).instantiate()
		world.add_child(player)
		if player is Node2D:
			(player as Node2D).position = Vector2(float(vp.size.x) * 0.5, float(vp.size.y) * 0.95)

		var genome: Dictionary = GenomeOps.random_founder_genome(rng)
		var family: int = rng.randi_range(1, 16)
		_force_nose_family(genome, family, rng)
		_demo_mouth_nose_size_genes(genome, col)
		BirthEngine.apply_genome(player, genome)
		svc.apply_to_player(player)

		var sprite: Sprite2D = player.get_node_or_null("Sprite") as Sprite2D
		var body_visual: Node = sprite.get_node_or_null("BodyVisual") if sprite else null
		var head: Node2D = sprite.get_node_or_null("HeadPivot") as Node2D if sprite else null

		if body_visual and body_visual.has_method("set_mouth_emotion"):
			body_visual.call("set_mouth_emotion", emotion)
		if body_visual and body_visual.has_method("set_mouth_visible"):
			body_visual.call("set_mouth_visible", true)

		for _i in range(6):
			await process_frame

		var cam := Camera2D.new()
		cam.enabled = true
		cam.zoom = Vector2(ZOOM, ZOOM)
		world.add_child(cam)
		if head:
			cam.global_position = head.global_position + Vector2(4.0, -18.0)
		await process_frame
		await RenderingServer.frame_post_draw

		var shot: Image = vp.get_texture().get_image()
		shot.convert(Image.FORMAT_RGBA8)
		var copy := Image.create(shot.get_width(), shot.get_height(), false, Image.FORMAT_RGBA8)
		copy.copy_from(shot)
		sheet.blit_rect(
			copy,
			Rect2i(Vector2i.ZERO, copy.get_size()),
			Vector2i(8 + col * CELL + 4, 8)
		)
		var snap: Dictionary = Phenotype.debug_snapshot(genome)
		print(
			"cell %d emotion=%s nose_f=%d mouth_f=%.2f nose_s=%.3f mouth_s=%.3f"
			% [
				col,
				emotion,
				family,
				float(snap.get("mouth_size_gene_factor", 1.0)),
				float(snap.get("nose_scale_mul", 0.0)),
				float(snap.get("mouth_scale_mul", 0.0)),
			]
		)
		cam.queue_free()
		player.queue_free()
		await process_frame

	sheet.save_png(OUT)
	sheet.save_png(OUT_DESKTOP)
	print("WROTE ", OUT)
	quit(0)


func _demo_mouth_nose_size_genes(genome: Dictionary, col: int) -> void:
	## Spread gene factors across the sheet so size inheritance is visible.
	var nose_big := "N" if col <= 2 else "n"
	var mouth_big := "M" if col >= 2 else "m"
	for lid in Catalog.nose_size_locus_ids():
		genome[lid] = [nose_big, nose_big]
	for lid in Catalog.mouth_size_locus_ids():
		genome[lid] = [mouth_big, mouth_big]


func _force_nose_family(genome: Dictionary, family: int, rng: RandomNumberGenerator) -> void:
	var id := str(clampi(family, 1, 16))
	var other := str((family % 16) + 1)
	if rng.randf() < 0.45:
		genome[Catalog.NOSE] = [id, other]
	else:
		genome[Catalog.NOSE] = [id, id]
	genome[Catalog.NOSE_STRENGTH] = [str(rng.randi_range(1, 5)), str(rng.randi_range(1, 5))]