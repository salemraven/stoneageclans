extends SceneTree

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")

func _init() -> void:
	for id in ["9", "13"]:
		var tex := ProceduralNose.texture_for_art_id(id)
		tex.get_image().save_png("/opt/cursor/artifacts/nose_debug_%s.png" % id)
	var ref := Image.load_from_file(ProjectSettings.globalize_path("res://guides/nose_line_reference.png"))
	for col in [2, 3]:
		var r: Rect2i = ProceduralNose._REF_CROP_RECTS[col]
		var crop := Image.create(r.size.x, r.size.y, false, Image.FORMAT_RGBA8)
		crop.fill(Color(0.3, 0.28, 0.26, 1.0))
		for y in r.size.y:
			for x in r.size.x:
				var c: Color = ref.get_pixel(r.position.x + x, r.position.y + y)
				var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
				if c.a > 0.25 and lum < 0.72:
					crop.set_pixel(x, y, Color(0, 0, 0, 1))
		crop.save_png("/opt/cursor/artifacts/nose_ref_crop_col%d.png" % col)
	print("nose debug exports done")
	quit(0)