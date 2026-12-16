extends SceneTree

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")

func _init() -> void:
	print("sample start")
	var tex := ProceduralNose.texture_for_art_id("3")
	var img := tex.get_image()
	img.save_png("/opt/cursor/artifacts/nose_ref_sample_3.png")
	print("w=", ProceduralNose.content_width_px("3"), " align=", ProceduralNose.visual_align_offset("3"))
	print("sample done")
	quit(0)