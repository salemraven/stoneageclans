extends SceneTree
## AI nose JPGs → grayscale masks (no halo) sized for auto_nose_scale_mul in PartsRegistry.

const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")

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
	var raw := Image.load_from_file(jpg)
	if raw == null:
		push_error("missing %s" % jpg)
		return
	var img: Image = PartsRegistry.normalize_nose_image_for_import(raw)
	var halo: int = _count_halo_pixels(img)
	if halo > 8:
		push_warning("%s still has %d halo pixels — re-export art" % [out_name, halo])
	img.save_png(ProjectSettings.globalize_path(out))
	print("wrote %s size=%s halo_px=%d target_head_w=%.1f" % [
		out,
		img.get_size(),
		halo,
		PartsRegistry.nose_target_width_on_head_px(),
	])


func _count_halo_pixels(img: Image) -> int:
	var n := 0
	for y in img.get_height():
		for x in img.get_width():
			var c: Color = img.get_pixel(x, y)
			if c.a < 0.1:
				continue
			if c.r > 0.62 and c.g > 0.62 and c.b > 0.62:
				n += 1
	return n