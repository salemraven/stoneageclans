extends SceneTree

func _init() -> void:
	var ref := Image.load_from_file(ProjectSettings.globalize_path("res://guides/nose_line_reference.png"))
	var rects := [
		Rect2i(34, 22, 70, 88),
		Rect2i(98, 22, 106, 88),
		Rect2i(198, 22, 108, 88),
		Rect2i(298, 22, 102, 88),
		Rect2i(403, 22, 85, 88),
	]
	for i in rects.size():
		var r: Rect2i = rects[i]
		var minx := 9999
		var maxx := -1
		var sumx := 0.0
		var n := 0
		for y in r.size.y:
			for x in r.size.x:
				var c: Color = ref.get_pixel(r.position.x + x, r.position.y + y)
				var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
				if c.a > 0.25 and lum < 0.72:
					minx = mini(minx, x)
					maxx = maxi(maxx, x)
					sumx += float(x)
					n += 1
		var tip_side := "low-x (left)" if sumx / float(n) < float(r.size.x) * 0.5 else "high-x (right)"
		print("nose%d tip_toward=%s minx=%d maxx=%d" % [i + 1, tip_side, minx, maxx])
	quit(0)