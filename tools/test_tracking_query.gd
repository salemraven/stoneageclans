extends SceneTree
## Tracking beyond sight. Run: godot --path . --headless -s res://tools/test_tracking_query.gd

const TrackingQueryScript = preload("res://scripts/systems/tracking_query.gd")

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("=== TRACKING_QUERY_TEST start ===")
	var viewer := TrackBody.new()
	viewer.npc_type = "clansman"
	viewer.position = Vector2.ZERO
	root.add_child(viewer)
	var near := _animal("sheep", Vector2(2500, 0), "")
	var far := _animal("sheep", Vector2(5000, 0), "")
	var owned := _animal("sheep", Vector2(400, 0), "home")
	var deer := _animal("deer", Vector2(2000, 0), "")
	var herd := TrackingQueryScript.nearest_herdable(Vector2.ZERO, viewer)
	if herd == near:
		_pass("in-range sheep is the herd target")
	else:
		_fail("in-range sheep is the herd target", str(herd))
	if herd != far and herd != owned and herd != deer:
		_pass("far, clanned, and deer are not the herd target")
	else:
		_fail("far, clanned, and deer are not the herd target", str(herd))
	var prey := TrackingQueryScript.nearest_prey(Vector2.ZERO, viewer)
	if prey == deer:
		_pass("in-range deer is the hunt target")
	else:
		_fail("in-range deer is the hunt target", str(prey))
	if prey != near:
		_pass("sheep is not hunt prey")
	else:
		_fail("sheep is not hunt prey", str(prey))
	var dead := _animal("sheep", Vector2(100, 0), "")
	dead.get_node("HealthComponent").is_dead = true
	if not TrackingQueryScript.hold_is_good(Vector2.ZERO, dead, true):
		_pass("dead hold is dropped")
	else:
		_fail("dead hold is dropped", "")
	var gone := _animal("goat", Vector2(300, 0), "")
	var index := root.get_node_or_null("HostileEntityIndex")
	if index:
		index.unregister(gone)
	gone.free()
	if not TrackingQueryScript.hold_is_good(Vector2.ZERO, gone, true):
		_pass("freed hold is dropped")
	else:
		_fail("freed hold is dropped", "")
	var trailed := _animal("sheep", Vector2(4000, 0), "")
	if TrackingQueryScript.nearest_herdable(Vector2.ZERO, viewer) != trailed:
		_pass("past the find distance is not a new target")
	else:
		_fail("past the find distance is not a new target", str(trailed))
	if TrackingQueryScript.hold_is_good(Vector2.ZERO, trailed, true, viewer):
		_pass("inside the hold distance the trail stays")
	else:
		_fail("inside the hold distance the trail stays", "")
	var too_far := _animal("goat", Vector2(5200, 0), "")
	if not TrackingQueryScript.hold_is_good(Vector2.ZERO, too_far, true, viewer):
		_pass("past the hold distance the trail drops")
	else:
		_fail("past the hold distance the trail drops", "")
	var joined := _animal("sheep", Vector2(2000, 0), "home")
	if not TrackingQueryScript.hold_is_good(Vector2.ZERO, joined, true, viewer):
		_pass("a clanned animal inside the hold distance drops")
	else:
		_fail("a clanned animal inside the hold distance drops", "")
	if TrackingQueryScript.choose_hold(trailed, null, true) == trailed:
		_pass("an empty re-pick keeps a good hold")
	else:
		_fail("an empty re-pick keeps a good hold", "")
	if TrackingQueryScript.choose_hold(trailed, near, true) == near:
		_pass("a closer animal inside the find distance replaces the hold")
	else:
		_fail("a closer animal inside the find distance replaces the hold", "")
	if is_equal_approx(TrackingQueryScript.multiplier(viewer), 1.0):
		_pass("the multiplier is 1")
	else:
		_fail("the multiplier is 1", str(TrackingQueryScript.multiplier(viewer)))
	if is_equal_approx(TrackingQueryScript.resolve_hold_px(3400.0, 1000.0), 3400.0) and is_equal_approx(TrackingQueryScript.resolve_hold_px(3400.0, 0.0), 3400.0):
		_pass("a short or missing hold stays at least the find distance")
	else:
		_fail("a short or missing hold stays at least the find distance", "")
	print("TRACKING_QUERY_TEST passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _animal(kind: String, pos: Vector2, clan: String) -> TrackBody:
	var body := TrackBody.new()
	body.npc_type = kind
	body.clan_name = clan
	body.position = pos
	var hc := HealthComponent.new()
	hc.name = "HealthComponent"
	body.add_child(hc)
	root.add_child(body)
	var index := root.get_node_or_null("HostileEntityIndex")
	if index:
		index.register(body)
	return body


func _pass(name: String) -> void:
	_passed += 1
	print("PASS %s" % name)


func _fail(name: String, detail: String) -> void:
	_failed += 1
	print("FAIL %s %s" % [name, detail])


class TrackBody extends Node2D:
	var npc_type: String = ""
	var clan_name: String = ""
