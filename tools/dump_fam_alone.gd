extends SceneTree
const PN = preload("res://scripts/characters/procedural_nose.gd")
func _init():
	PN._cache.clear()
	for f in [1,2,3]:
		var img = PN.build_image({"family":f,"width_mul":1.0,"length_mul":1.0,"hook":0.0,"nostril_mul":1.0})
		var path = "res://Tests/logs/fam_alone_%d.png" % f
		img.save_png(path)
		print("saved ", path, " bytes later")
	quit()
