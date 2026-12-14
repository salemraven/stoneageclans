extends SceneTree
## JPG gray noses → trim, grayscale, transparent PNG for skin modulate in game.

const JOBS := [
	["gen_nose_stocky", "gen_stocky.png"],
	["gen_nose_lanky", "gen_lanky.png"],
	["gen_nose_wide", "gen_wide.png"],
	["gen_nose_narrow", "gen_narrow.png"],
]


func _init() -> void:
	for job in JOBS:
		_import_one(str(job[0]), str(job[1]))
	quit(0)


func _import_one(stem: String, out_name: String) -> void:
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
			## Drop backdrop and near-white JPG artifacts — nose paint only.
			if c.r < 0.10 and c.g < 0.10 and c.b < 0.10:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			if gray > 0.88:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			## Neutral gray mask: in-game modulate = skin color (see apply_preview_skin).
			var a := c.a
			if gray < 0.18:
				a = clampf(gray * 3.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(gray, gray, gray, a))
	var used := img.get_used_rect()
	if used.size.x > 0 and used.size.y > 0:
		img = img.get_region(used)
	var target_w := mini(maxi(used.size.x, 1), 72)
	var target_h := mini(maxi(used.size.y, 1), 72)
	if img.get_width() != target_w or img.get_height() != target_h:
		img.resize(target_w, target_h, Image.INTERPOLATE_LANCZOS)
	img.save_png(ProjectSettings.globalize_path(out))
	print("wrote ", out, " size=", img.get_size())