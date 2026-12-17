extends SceneTree

const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const MouthTexturePrep = preload("res://scripts/characters/mouth_texture_prep.gd")
const FaceFeatureOverlap = preload("res://scripts/characters/face_feature_overlap.gd")

func _init() -> void:
	var layout := PartsRegistry.get_layout()
	var head_w := PartsRegistry.nose_target_width_on_head_px()
	var gene_max := 1.15
	var nose_fine := layout.nose_scale_mul * gene_max
	var nose_sc := (head_w / float(ProceduralNose.TEX_W)) * nose_fine
	var angry_mouth_sc := layout.get_mouth_scale_for_emotion("angry") * gene_max
	var nose_tex := ProceduralNose.texture_for_art_id("5")
	var mouth_tex := _mouth_tex("angry")
	var align := ProceduralNose.visual_align_offset("5") * nose_sc
	var adj := FaceFeatureOverlap.resolve(
		layout.nose_local_px,
		align,
		nose_sc,
		nose_tex,
		layout.get_mouth_local_for_emotion("angry"),
		angry_mouth_sc,
		mouth_tex
	)
	# Tuned layout at 1.0 genes should not be shoved apart.
	if adj.get("mouth_nudge_y", 0.0) > 0.01 or adj.get("scale_factor", 1.0) < 0.999:
		push_error("guard moved tuned layout nudge=%s scale=%s" % [adj.get("mouth_nudge_y"), adj.get("scale_factor")])
		quit(1)
	# Synthetic overlap must be corrected.
	var bad := FaceFeatureOverlap.resolve(
		layout.nose_local_px,
		align,
		nose_sc,
		nose_tex,
		layout.get_mouth_local_for_emotion("angry") + Vector2(0, -40),
		angry_mouth_sc,
		mouth_tex
	)
	var gap_after: float = bad.get("gap_after", -99.0)
	if gap_after < 0.0:
		push_error("overlap guard failed synthetic: gap_after=%.2f" % gap_after)
		quit(1)
	print("FACE_FEATURE_OVERLAP_PASS tuned_ok synthetic_gap=%.2f" % gap_after)
	quit(0)


func _mouth_tex(emo: String) -> Texture2D:
	var path := "res://assets/characters/mouths_emotion/%s.png" % emo
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.convert(Image.FORMAT_RGBA8)
	MouthTexturePrep.prepare_image(img)
	return ImageTexture.create_from_image(img)