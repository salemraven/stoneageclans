extends SceneTree
## An empty chunk waits, then one sheep or goat is due. A wild one already there keeps the counter off.
## Run: godot --path . --headless --skip-single-instance -s res://tools/test_livestock_stock.gd

const Stock = preload("res://scripts/systems/livestock_stock.gd")

var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var chunk := Vector2i.ZERO
	var center := Rect2(624, 724, 800, 600)
	var edges: Array = Stock.unseen_edges(chunk, center)
	if edges.size() == 4:
		_pass("center view leaves every edge unseen")
	else:
		_fail("center view leaves every edge unseen")
	var cover := Rect2(-100, -100, 2300, 2300)
	if Stock.unseen_edges(chunk, cover).is_empty():
		_pass("a view of the whole chunk has no unseen edge")
	else:
		_fail("a view of the whole chunk has no unseen edge")

	var armed: Dictionary = Stock.next_wait(0.0, 0, -1.0, 60.0)
	if not bool(armed["spawn"]) and is_equal_approx(float(armed["until"]), 60.0):
		_pass("an empty chunk starts a 60 second counter")
	else:
		_fail("an empty chunk starts a 60 second counter")
	var waiting: Dictionary = Stock.next_wait(30.0, 0, 60.0, 60.0)
	if not bool(waiting["spawn"]):
		_pass("the counter does not add an animal early")
	else:
		_fail("the counter does not add an animal early")
	var due: Dictionary = Stock.next_wait(60.0, 0, 60.0, 60.0)
	if bool(due["spawn"]):
		_pass("the counter adds one animal when the chunk is still empty")
	else:
		_fail("the counter adds one animal when the chunk is still empty")
	var full: Dictionary = Stock.next_wait(60.0, 1, 60.0, 60.0)
	if not bool(full["spawn"]) and float(full["until"]) < 0.0:
		_pass("one wild animal stops the counter")
	else:
		_fail("one wild animal stops the counter")

	if Stock.kind_for(Vector2i(0, 0)) == "sheep" and Stock.kind_for(Vector2i(1, 0)) == "goat":
		_pass("neighbor chunks do not both start with a sheep")
	else:
		_fail("neighbor chunks do not both start with a sheep")

	var sheep := _body("sheep", Vector2(100, 100), "")
	var owned := _body("sheep", Vector2(200, 100), "home")
	var goat := _body("goat", Vector2(3000, 100), "")
	var deer := _body("deer", Vector2(150, 150), "")
	if Stock.counts_as_wild(sheep, Vector2i.ZERO) and not Stock.counts_as_wild(owned, Vector2i.ZERO):
		_pass("a wild sheep counts and a clan sheep does not")
	else:
		_fail("a wild sheep counts and a clan sheep does not")
	if not Stock.counts_as_wild(goat, Vector2i.ZERO) and Stock.counts_as_wild(goat, Vector2i(1, 0)):
		_pass("a goat counts only in its own chunk")
	else:
		_fail("a goat counts only in its own chunk")
	if not Stock.counts_as_wild(deer, Vector2i.ZERO):
		_pass("a deer is not sheep or goat stock")
	else:
		_fail("a deer is not sheep or goat stock")
	sheep.dead = true
	if not Stock.counts_as_wild(sheep, Vector2i.ZERO):
		_pass("a dead sheep does not count")
	else:
		_fail("a dead sheep does not count")

	print("LIVESTOCK_STOCK_TEST failed=%d" % _failed)
	quit(0 if _failed == 0 else 1)


func _body(kind: String, pos: Vector2, clan: String) -> Stub:
	var body := Stub.new()
	body.npc_type = kind
	body.clan_name = clan
	body.position = pos
	root.add_child(body)
	return body


func _pass(name: String) -> void:
	print("PASS %s" % name)


func _fail(msg: String) -> void:
	_failed += 1
	push_error("LIVESTOCK_STOCK_TEST: %s" % msg)
	print("FAIL %s" % msg)


class Stub extends Node2D:
	var npc_type := ""
	var clan_name := ""
	var dead := false

	func is_dead() -> bool:
		return dead
