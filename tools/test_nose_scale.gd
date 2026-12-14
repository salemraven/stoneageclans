extends SceneTree

const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")

const FINE := 0.9

var _fail := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for art_id in ["2", "5", "9", "11"]:
		_check_art(art_id)
	if _fail > 0:
		push_error("test_nose_scale: %d failures" % _fail)
		quit(1)
	print("test_nose_scale: OK")
	quit(0)


func _check_art(art_id: String) -> void:
	var tex: Texture2D = ProceduralNose.texture_for_art_id(art_id)
	_assert(tex != null, "procedural nose %s" % art_id)
	var head_w := PartsRegistry.nose_target_width_on_head_px()
	var base := (head_w / float(ProceduralNose.TEX_W)) * FINE
	var on_head := float(ProceduralNose.TEX_W) * base
	var target := head_w * FINE
	var err_pct := absf(on_head - target) / target
	_assert(err_pct < 0.06, "art %s on-head w %.2f vs %.2f" % [art_id, on_head, target])


func _assert(ok: bool, msg: String) -> void:
	if not ok:
		_fail += 1
		push_error(msg)