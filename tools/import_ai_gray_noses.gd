extends SceneTree
## JPG gray noses → trim, grayscale mask sized like nose2, for skin modulate in game.

const JOBS := [
	["gen_nose_stocky", "gen_stocky.png"],
	["gen_nose_lanky", "gen_lanky.png"],
	["gen_nose_wide", "gen_wide.png"],
	["gen_nose_narrow", "gen_narrow.png"],
]

const REF_NOSE := "res://assets/characters/Noses/nose2.png"


func _init() -> void:
	var target := _reference_nose_size()
	for job in JOBS:
		_import_one(str(job[0]), str(job[1]), target)
	quit(0)


func _reference_nose_size() -> Vector2i:
	## nose2.png has a light JPEG-style halo in the file — cap to in-game read size.
	return Vector2i(44, 52)


func _import_one(stem: String, out_name: String, target: Vector2i) -> void:
	var jpg := "/opt/cursor/artifacts/assets/%s.jpg" % stem
	var out := "res://assets/characters/Noses/%s" % out_name
	var img := Image.load_from_file(jpg)
	if img == null:
		push_error("missing %s" % jpg)
		return
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var gray := (c.r + c.g + c.b) / 3.0
			if c.r < 0.10 and c.g < 0.10 and c.b < 0.10:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			if gray > 0.82:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var a := c.a
			if gray < 0.22:
				a = clampf((0.35 - gray) * 4.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(gray, gray, gray, a))
	var used := img.get_used_rect()
	if used.size.x > 0 and used.size.y > 0:
		img = img.get_region(used)
	_remove_fringe_halo(img)
	var tw := maxi(target.x, 8)
	var th := maxi(target.y, 8)
	img.resize(tw, th, Image.INTERPOLATE_LANCZOS)
	img.save_png(ProjectSettings.globalize_path(out))
	print("wrote ", out, " size=", img.get_size(), " ref=", target)


func _remove_fringe_halo(img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for _pass in 2:
		var copy := img.duplicate()
		for y in h:
			for x in w:
				var c: Color = copy.get_pixel(x, y)
				if c.a < 0.05:
					continue
				if c.r > 0.72 and c.g > 0.72 and c.b > 0.72:
					img.set_pixel(x, y, Color(0, 0, 0, 0))