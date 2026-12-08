extends RefCounted
## Each loaded chunk keeps a few living deer. Missing ones walk in from an edge the camera cannot see.
## A west-east migration herd is a separate spawn and does not count toward this stock.

const EDGE_STRIP := 160.0
const OUTSIDE := 36.0
const INTERIOR := 720.0
const ARRIVE := 48.0

static var _wait_until: Dictionary = {}
static var _stocked: Dictionary = {}


static func on_chunk_loaded(main: Node, chunk: Vector2i) -> void:
	if _watch_owns_deer():
		return
	_ensure(main, chunk, true)


static func tick(main: Node) -> void:
	if _watch_owns_deer():
		return
	var cm: Node = main.get_node_or_null("/root/ChunkManager")
	if cm == null or not cm.has_method("get_loaded_chunk_coords"):
		return
	var loaded: Array = cm.call("get_loaded_chunk_coords")
	for chunk in loaded:
		if chunk is Vector2i:
			_ensure(main, chunk, not _stocked.has(chunk))


static func _watch_owns_deer() -> bool:
	var cfg: Node = _autoload("DebugConfig")
	return cfg != null and str(cfg.get("hunt_watch_style")) != ""


static func per_chunk() -> int:
	var cfg: Node = _autoload("BalanceConfig")
	if cfg == null:
		return 4
	return maxi(1, int(cfg.get("deer_per_chunk")))


static func unseen_edges(chunk: Vector2i, view: Rect2) -> Array:
	var size := _chunk_size()
	if size <= 1.0:
		return []
	var origin := Vector2(chunk) * size
	var strips := {
		"west": Rect2(origin.x, origin.y, EDGE_STRIP, size),
		"east": Rect2(origin.x + size - EDGE_STRIP, origin.y, EDGE_STRIP, size),
		"north": Rect2(origin.x, origin.y, size, EDGE_STRIP),
		"south": Rect2(origin.x, origin.y + size - EDGE_STRIP, size, EDGE_STRIP),
	}
	var open: Array = []
	for side in strips.keys():
		if not view.intersects(strips[side]):
			open.append(side)
	return open


static func _ensure(main: Node, chunk: Vector2i, initial: bool) -> void:
	var have := _count(main, chunk)
	var need := per_chunk()
	if have >= need:
		_wait_until.erase(chunk)
		_stocked[chunk] = true
		return
	var now := Time.get_ticks_msec() / 1000.0
	if not initial:
		if not _wait_until.has(chunk):
			_wait_until[chunk] = now + _refill_sec()
			return
		if now < float(_wait_until[chunk]):
			return
	var view := _camera_view(main)
	if view.size == Vector2.ZERO:
		return
	var edges := unseen_edges(chunk, view)
	if edges.is_empty():
		return
	var side := str(edges[randi() % edges.size()])
	var missing := need - have
	for i in missing:
		_spawn(main, chunk, side, i, missing)
	_wait_until.erase(chunk)
	_stocked[chunk] = true


static func _refill_sec() -> float:
	var cfg: Node = _autoload("BalanceConfig")
	if cfg == null:
		return 45.0
	return maxf(1.0, float(cfg.get("deer_stock_refill_sec")))


static func _count(main: Node, chunk: Vector2i) -> int:
	var n := 0
	var tree := main.get_tree()
	if tree == null:
		return 0
	for npc in tree.get_nodes_in_group("npcs"):
		if _is_stock_deer(npc, chunk):
			n += 1
	return n


static func _is_stock_deer(npc: Node, chunk: Vector2i) -> bool:
	if npc == null or not is_instance_valid(npc):
		return false
	if str(npc.get("npc_type")) != "deer":
		return false
	if not npc.has_meta("deer_stock_chunk"):
		return false
	var home: Variant = npc.get_meta("deer_stock_chunk")
	if not (home is Vector2i) or (home as Vector2i) != chunk:
		return false
	if npc.has_method("is_dead") and bool(npc.call("is_dead")):
		return false
	return true


static func _camera_view(main: Node) -> Rect2:
	var cam: Camera2D = main.get("camera") as Camera2D
	if cam == null or not is_instance_valid(cam):
		return Rect2()
	var vp := cam.get_viewport()
	if vp == null:
		return Rect2()
	var screen := vp.get_visible_rect().size
	var zoom := cam.zoom
	var world_size := Vector2(screen.x / maxf(zoom.x, 0.05), screen.y / maxf(zoom.y, 0.05))
	var center := cam.get_screen_center_position()
	return Rect2(center - world_size * 0.5, world_size)


static func _chunk_size() -> float:
	var cu := _autoload("ChunkUtils")
	if cu == null or cu.get_script() == null:
		return 2048.0
	var constants: Dictionary = cu.get_script().get_script_constant_map()
	return float(constants.get("CHUNK_SIZE", 2048.0))


static func _spawn(main: Node, chunk: Vector2i, side: String, index: int, total: int) -> void:
	var parent: Node = main.get("world_objects")
	if parent == null:
		return
	var scene: PackedScene = load("res://scenes/NPC.tscn") as PackedScene
	if scene == null:
		return
	var npc: Node = scene.instantiate()
	if npc == null:
		return
	var size := _chunk_size()
	var origin := Vector2(chunk) * size
	var along := randf_range(220.0, size - 220.0)
	along += float(index - total / 2) * 40.0
	along = clampf(along, 180.0, size - 180.0)
	var pos := Vector2.ZERO
	var goal := Vector2.ZERO
	match side:
		"west":
			pos = Vector2(origin.x - OUTSIDE, origin.y + along)
			goal = Vector2(origin.x + INTERIOR, origin.y + along)
		"east":
			pos = Vector2(origin.x + size + OUTSIDE, origin.y + along)
			goal = Vector2(origin.x + size - INTERIOR, origin.y + along)
		"north":
			pos = Vector2(origin.x + along, origin.y - OUTSIDE)
			goal = Vector2(origin.x + along, origin.y + INTERIOR)
		"south":
			pos = Vector2(origin.x + along, origin.y + size + OUTSIDE)
			goal = Vector2(origin.x + along, origin.y + size - INTERIOR)
		_:
			npc.free()
			return
	var margin := 400.0
	goal.x = clampf(goal.x, origin.x + margin, origin.x + size - margin)
	goal.y = clampf(goal.y, origin.y + margin, origin.y + size - margin)
	npc.set("npc_name", "Deer %d,%d-%d" % [chunk.x, chunk.y, index])
	npc.set("npc_type", "deer")
	npc.set("traits", [])
	parent.add_child(npc)
	if npc is Node2D:
		(npc as Node2D).global_position = pos
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	var assets: Node = _autoload("AssetRegistry")
	if sprite and assets and assets.has_method("get_deer_sprite"):
		var tex: Texture2D = assets.call("get_deer_sprite")
		if tex:
			sprite.texture = tex
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.visible = true
			if npc.has_method("apply_sprite_offset_for_texture"):
				npc.call("apply_sprite_offset_for_texture")
	if npc.has_method("begin_deer_stock_entry"):
		npc.call("begin_deer_stock_entry", chunk, goal)
	npc.set("spawn_position", pos)
	npc.visible = true


static func _autoload(node_name: String) -> Node:
	var tree := Engine.get_main_loop()
	if tree == null or not (tree is SceneTree):
		return null
	return (tree as SceneTree).root.get_node_or_null(node_name)
