extends SceneTree

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")

func _init() -> void:
	ProceduralNose.texture_for_art_id("2")
	var sc := PartsRegistry.nose_target_width_on_head_px() / float(ProceduralNose.TEX_W) * 0.7
	var off := ProceduralNose.visual_align_offset("2") * sc
	print("nose2_align_scaled=%s" % off)
	print("pin_if_visual_stored=%s" % (Vector2(51.63, -162.61) - off))
	quit(0)