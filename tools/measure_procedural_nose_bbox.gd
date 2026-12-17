extends SceneTree
const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")


func _init() -> void:
	for f in [1, 2, 3]:
		var img: Image = ProceduralNose.build_image({
			"family": f, "width_mul": 1.0, "length_mul": 1.0, "hook": 0.0, "nostril_mul": 1.0
		})
		var x0 := 9999
		var y0 := 9999
		var x1 := -1
		var y1 := -1
		for y in img.get_height():
			for x in img.get_width():
				if img.get_pixel(x, y).a > 0.05:
					x0 = mini(x0, x)
					y0 = mini(y0, y)
					x1 = maxi(x1, x)
					y1 = maxi(y1, y)
		print(
			"fam%d bbox (%d,%d)-(%d,%d) size %dx%d center (%.1f,%.1f) tex %dx%d" % [
				f, x0, y0, x1, y1, x1 - x0 + 1, y1 - y0 + 1,
				float(x0 + x1) * 0.5, float(y0 + y1) * 0.5,
				img.get_width(), img.get_height(),
			]
		)
	quit()
