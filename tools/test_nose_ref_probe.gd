extends SceneTree

func _init() -> void:
	var path := ProjectSettings.globalize_path("res://guides/nose_line_reference.png")
	var img := Image.load_from_file(path)
	print("ref_size=%dx%d" % [img.get_width(), img.get_height()])
	for col in 5:
		var x0 := col * img.get_width() / 5
		var x1 := (col + 1) * img.get_width() / 5
		var minp := Vector2i(9999, 9999)
		var maxp := Vector2i(-1, -1)
		for y in img.get_height():
			for x in range(x0, x1):
				var c: Color = img.get_pixel(x, y)
				if c.a < 0.5:
					continue
				if c.r > 0.55 and c.g > 0.55 and c.b > 0.55:
					continue
				minp.x = mini(minp.x, x)
				minp.y = mini(minp.y, y)
				maxp.x = maxi(maxp.x, x)
				maxp.y = maxi(maxp.y, y)
		print("col%d bbox %s..%s" % [col, minp, maxp])
	quit(0)