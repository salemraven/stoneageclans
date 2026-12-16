extends SceneTree

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")

func _init() -> void:
	for id in ["1", "5", "9", "13"]:
		ProceduralNose.texture_for_art_id(id)
		var off := ProceduralNose.visual_align_offset(id)
		print("nose%s align=%s" % [id, off])
	quit(0)