extends RefCounted
## When a loaded chunk has no wild sheep and no wild goat, wait, then one walks in from an edge the camera cannot see.
## The next empty stretch brings the other kind. A west-east crossing herd counts while it is still in the chunk.

const EDGE_STRIP := 160.0
const OUTSIDE := 36.0
const INTERIOR := 720.0
const ARRIVE := 48.0

static var _wait_until: Dictionary = {}
static var _spawn_sheep_next: Dictionary = {}


static func on_chunk_loaded(main: Node, chunk: Vector2i) -> void:
	_arm_if_empty(main, chunk)


static func tick(main: Node) -> void:
	var cm: Node = main.get_node_or_null("/root/ChunkManager")
	if cm == null or not cm.has_method("get_loaded_chunk_coords"):
		return
	var loaded: Array = cm.call("get_loaded_chunk_coords")
	for chunk in loaded:
		if chunk is Vector2i:
			_arm_if_empty(main, chunk)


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


## armed_until below 0 means the counter is not running.
static func next_wait(now: float, wild_count: int, armed_until: float, interval: float) -> Dictionary:
	if wild_count > 0:
		return {"until": -1.0, "spawn": false}
	if armed_until < 0.0:
		return {"until": now + interval, "spawn": false}
	if now < armed_until:
		return {"until": armed_until, "spawn": false}
	return {"until": armed_until, "spawn": true}


static func kind_for(chunk: Vector2i) -> String:
	if not _spawn_sheep_next.has(chunk):
		_spawn_sheep_next[chunk] = (chunk.x + chunk.y) % 2 == 0
	return "sheep" if bool(_spawn_sheep_next[chunk]) else "goat"


static func counts_as_wild(npc: Node, chunk: Vector2i) -> bool:
	if npc == null or not is_instance_valid(npc):
		return false
	var kind := str(npc.get("npc_type")).to_lower()
	if kind != "sheep" and kind != "goat":
		return false
	if npc.has_method("is_dead") and bool(npc.call("is_dead")):
		return false
	var clan := ""
	if npc.has_method("get_clan_name"):
		clan = str(npc.call("get_clan_name")).strip_edges()
	elif npc.get("clan_name") != null:
		clan = str(npc.get("clan_name")).strip_edges()
	if clan != "":
		return false
	if not (npc is Node2D):
		return false
	return _chunk_of((npc as Node2D).global_position) == chunk


static func _arm_if_empty(main: Node, chunk: Vector2i) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var armed := float(_wait_until.get(chunk, -1.0))
	var step: Dictionary = next_wait(now, _count(main, chunk), armed, _interval())
	_wait_until[chunk] = float(step["until"])
	if not bool(step["spawn"]):
		return
	var view := _camera_view(main)
	if view.size == Vector2.ZERO:
		return
	var edges := unseen_edges(chunk, view)
	if edges.is_empty():
		return
	var side := str(edges[randi() % edges.size()])
	if _spawn(main, chunk, side, kind_for(chunk)):
		_spawn_sheep_next[chunk] = kind_for(chunk) == "goat"
		_wait_until[chunk] = -1.0


static func _interval() -> float:
	var cfg: Node = _autoload("BalanceConfig")
	if cfg == null:
		return 60.0
	return maxf(1.0, float(cfg.get("sheep_goat_respawn_interval_sec")))


static func _count(main: Node, chunk: Vector2i) -> int:
	var tree := main.get_tree()
	if tree == null:
		return 0
	var n := 0
	for npc in tree.get_nodes_in_group("npcs"):
		if counts_as_wild(npc, chunk):
			n += 1
	return n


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


static func _chunk_of(pos: Vector2) -> Vector2i:
	var size := _chunk_size()
	return Vector2i(floori(pos.x / size), floori(pos.y / size))


static func _spawn(main: Node, chunk: Vector2i, side: String, kind: String) -> bool:
	var parent: Node = main.get("world_objects")
	if parent == null:
		return false
	var scene: PackedScene = load("res://scenes/NPC.tscn") as PackedScene
	if scene == null:
		return false
	var npc: Node = scene.instantiate()
	if npc == null:
		return false
	var size := _chunk_size()
	var origin := Vector2(chunk) * size
	var along := randf_range(220.0, size - 220.0)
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
			return false
	var margin := 400.0
	goal.x = clampf(goal.x, origin.x + margin, origin.x + size - margin)
	goal.y = clampf(goal.y, origin.y + margin, origin.y + size - margin)
	var label := "Sheep" if kind == "sheep" else "Goat"
	npc.set("npc_name", "%s %d,%d" % [label, chunk.x, chunk.y])
	npc.set("npc_type", kind)
	npc.set("traits", [])
	parent.add_child(npc)
	if npc is Node2D:
		(npc as Node2D).global_position = pos
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	var assets: Node = _autoload("AssetRegistry")
	var sprite_fn := "get_sheep_sprite" if kind == "sheep" else "get_goat_sprite"
	if sprite and assets and assets.has_method(sprite_fn):
		var tex: Texture2D = assets.call(sprite_fn)
		if tex:
			sprite.texture = tex
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.visible = true
			if npc.has_method("apply_sprite_offset_for_texture"):
				npc.call("apply_sprite_offset_for_texture")
	if npc.has_method("begin_livestock_stock_entry"):
		npc.call("begin_livestock_stock_entry", chunk, goal)
	npc.set("spawn_position", pos)
	npc.visible = true
	return true


static func _autoload(node_name: String) -> Node:
	var tree := Engine.get_main_loop()
	if tree == null or not (tree is SceneTree):
		return null
	return (tree as SceneTree).root.get_node_or_null(node_name)
