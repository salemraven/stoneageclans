extends SceneTree

const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const Phenotype = preload("res://scripts/genetics/phenotype.gd")

var _fail := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var nose2 := Phenotype.nose_texture_path("2")
	var tex: Texture2D = load(nose2) as Texture2D
	_assert(tex != null, "nose2 loads")
	var fine := 0.9
	var mul := PartsRegistry.auto_nose_scale_mul(tex, fine)
	var on_head := PartsRegistry.nose_content_width_px(tex) * mul
	var target := PartsRegistry.nose_target_width_on_head_px() * fine
	var err_pct := absf(on_head - target) / target
	_assert(err_pct < 0.08, "nose2 on-head width %.1f vs target %.1f (mul=%.3f)" % [on_head, target, mul])
	for path in [
		"res://assets/characters/Noses/gen_stocky.png",
		"res://assets/characters/Noses/gen_lanky.png",
	]:
		if not FileAccess.file_exists(path):
			continue
		var g: Texture2D = load(path) as Texture2D
		if g == null:
			continue
		var gmul := PartsRegistry.auto_nose_scale_mul(g, fine)
		var gon := PartsRegistry.nose_content_width_px(g) * gmul
		var gerr := absf(gon - target) / target
		_assert(gerr < 0.12, "gen nose on-head %.1f vs %.1f path %s" % [gon, target, path])
	if _fail > 0:
		push_error("test_nose_scale: %d failures" % _fail)
		quit(1)
	print("test_nose_scale: OK")
	quit(0)


func _assert(ok: bool, msg: String) -> void:
	if not ok:
		_fail += 1
		push_error(msg)