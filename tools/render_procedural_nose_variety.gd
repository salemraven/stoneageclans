extends SceneTree
## Headless variety sheet from ProceduralNose (traced crops 1–3).
## SKIP_SINGLE_INSTANCE=1 godot --headless --path . --script res://tools/render_procedural_nose_variety.gd

const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const OUT := "res://Tests/logs/procedural_nose_variety_godot.png"
const OUT_DESKTOP := "/Users/macbook/Desktop/procedural_nose_variety.png"


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	ProceduralNose._cache.clear()
	ProceduralNose._base_masks.clear()
	var columns: Array = [
		{"name": "base", "width_mul": 1.0, "length_mul": 1.0, "hook": 0.0, "nostril_mul": 1.0},
		{"name": "wide", "width_mul": 1.1, "length_mul": 0.98, "hook": 0.0, "nostril_mul": 1.05},
		{"name": "longer", "width_mul": 0.98, "length_mul": 1.08, "hook": 0.02, "nostril_mul": 0.95},
		{"name": "hook", "width_mul": 1.0, "length_mul": 1.02, "hook": 0.08, "nostril_mul": 1.0},
		{"name": "narrow", "width_mul": 0.94, "length_mul": 1.02, "hook": 0.03, "nostril_mul": 0.92},
		{"name": "soft", "width_mul": 1.04, "length_mul": 0.97, "hook": -0.02, "nostril_mul": 1.02},
	]
	var cell := 140
	var nose_px := 120
	var left := 8
	var top := 8
	var sheet_w := left + columns.size() * cell + 8
	var sheet_h := top + 3 * cell + 8
	var sheet := Image.create(sheet_w, sheet_h, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.96, 0.94, 0.90, 1.0))
	var skin := Color(0.94, 0.90, 0.84, 1.0)
	var ink := Color(0.12, 0.10, 0.09, 1.0)
	for family in range(1, 4):
		for ci in columns.size():
			var col: Dictionary = columns[ci]
			var params := {
				"family": family,
				"width_mul": float(col["width_mul"]),
				"length_mul": float(col["length_mul"]),
				"hook": float(col["hook"]),
				"nostril_mul": float(col["nostril_mul"]),
			}
			var nose: Image = ProceduralNose.build_image(params)
			var cell_img := Image.create(cell - 8, cell - 8, false, Image.FORMAT_RGBA8)
			cell_img.fill(skin)
			var scaled := nose.duplicate()
			scaled.resize(nose_px, nose_px, Image.INTERPOLATE_BILINEAR)
			var ox: int = (cell - 8 - nose_px) / 2
			var oy: int = (cell - 8 - nose_px) / 2
			for y in scaled.get_height():
				for x in scaled.get_width():
					var c: Color = scaled.get_pixel(x, y)
					if c.a <= 0.02:
						continue
					## Premultiply-ish over skin with example alpha.
					var a := c.a
					var dst := cell_img.get_pixel(ox + x, oy + y)
					cell_img.set_pixel(
						ox + x,
						oy + y,
						Color(
							lerpf(dst.r, ink.r, a),
							lerpf(dst.g, ink.g, a),
							lerpf(dst.b, ink.b, a),
							1.0
						)
					)
			sheet.blit_rect(cell_img, Rect2i(0, 0, cell - 8, cell - 8), Vector2i(left + ci * cell + 4, top + (family - 1) * cell + 4))
	sheet.save_png(OUT)
	sheet.save_png(OUT_DESKTOP)
	print("WROTE ", OUT)
	print("WROTE ", OUT_DESKTOP)
	## Side-by-side: example crop | procedural base for families 1–3.
	_write_example_compare()
	quit()


func _write_example_compare() -> void:
	var cell := 220
	var sheet := Image.create(8 + 2 * cell, 8 + 3 * cell, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.96, 0.94, 0.90, 1.0))
	var ink := Color(0.12, 0.10, 0.09, 1.0)
	for family in range(1, 4):
		var src_path := "res://Tests/logs/example_src_fam%d.png" % family
		if FileAccess.file_exists(src_path):
			var ref_img := Image.load_from_file(ProjectSettings.globalize_path(src_path))
			if ref_img:
				ref_img.convert(Image.FORMAT_RGBA8)
				var fitted := _fit_into(ref_img, cell - 12, cell - 12, Color(1, 1, 1, 1))
				sheet.blit_rect(fitted, Rect2i(0, 0, cell - 12, cell - 12), Vector2i(10, 10 + (family - 1) * cell))
		var nose: Image = ProceduralNose.build_image({
			"family": family, "width_mul": 1.0, "length_mul": 1.0, "hook": 0.0, "nostril_mul": 1.0
		})
		var cell_img := Image.create(cell - 12, cell - 12, false, Image.FORMAT_RGBA8)
		cell_img.fill(Color(1, 1, 1, 1))
		var scaled := nose.duplicate()
		var side: int = cell - 28
		scaled.resize(side, side, Image.INTERPOLATE_BILINEAR)
		var ox: int = ((cell - 12) - side) / 2
		var oy: int = ((cell - 12) - side) / 2
		for y in scaled.get_height():
			for x in scaled.get_width():
				var c: Color = scaled.get_pixel(x, y)
				if c.a <= 0.02:
					continue
				var a := c.a
				var dst := cell_img.get_pixel(ox + x, oy + y)
				cell_img.set_pixel(
					ox + x,
					oy + y,
					Color(lerpf(dst.r, ink.r, a), lerpf(dst.g, ink.g, a), lerpf(dst.b, ink.b, a), 1.0)
				)
		sheet.blit_rect(cell_img, Rect2i(0, 0, cell - 12, cell - 12), Vector2i(10 + cell, 10 + (family - 1) * cell))
	var path := "res://Tests/logs/nose_example_vs_bake.png"
	sheet.save_png(path)
	sheet.save_png("/Users/macbook/Desktop/nose_example_vs_bake.png")
	print("WROTE ", path)


func _fit_into(src: Image, w: int, h: int, fill: Color) -> Image:
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	out.fill(fill)
	var sx := float(w) / float(src.get_width())
	var sy := float(h) / float(src.get_height())
	var s := minf(sx, sy)
	var dw := maxi(1, int(src.get_width() * s))
	var dh := maxi(1, int(src.get_height() * s))
	var scaled := src.duplicate()
	scaled.resize(dw, dh, Image.INTERPOLATE_NEAREST)
	var ox: int = (w - dw) / 2
	var oy: int = (h - dh) / 2
	out.blit_rect(scaled, Rect2i(0, 0, dw, dh), Vector2i(ox, oy))
	return out
