extends RefCounted
class_name TrackingQuery
## Closest wild NPC beyond sight. One spatial pass. No tracks drawn. No skill.

static func range_px() -> float:
	var cfg := _autoload("NPCConfig")
	if cfg != null and "tracking_range_px" in cfg:
		return float(cfg.get("tracking_range_px"))
	return 3400.0


## Later a personal skill and a partial clan-trait bump change this. It is 1 until those exist.
static func multiplier(_viewer: Node) -> float:
	return 1.0


static func find_range(viewer: Node) -> float:
	return maxf(1.0, range_px() * multiplier(viewer))


static func hold_range(viewer: Node) -> float:
	return resolve_hold_px(find_range(viewer), _hold_config_px() * multiplier(viewer))


## A missing or shorter hold falls back to the find distance. It never becomes zero.
static func resolve_hold_px(find_px: float, hold_px: float) -> float:
	if hold_px <= 0.0:
		return maxf(1.0, find_px)
	return maxf(hold_px, find_px)


## An empty find keeps a trail that is still good. A closer animal inside the find distance replaces it.
static func choose_hold(current: Node, found: Node, current_good: bool) -> Node:
	if found != null and is_instance_valid(found):
		return found
	if current_good and current != null and is_instance_valid(current):
		return current
	return null


static func authority_ok() -> bool:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return true
	var mp := (loop as SceneTree).get_multiplayer()
	if mp == null or not mp.has_multiplayer_peer():
		return true
	return mp.is_server()


static func nearest_herdable(origin: Vector2, viewer: Node) -> Node:
	return _nearest(origin, _filter("FILTER_WILD_HERDABLE", 4), viewer)


static func nearest_prey(origin: Vector2, viewer: Node) -> Node:
	return _nearest(origin, _filter("FILTER_HUNT_PREY", 1), viewer)


static func hold_is_good(origin: Vector2, hold: Variant, herdable: bool, viewer: Node = null) -> bool:
	if not authority_ok():
		return false
	if hold == null or not (hold is Node) or not is_instance_valid(hold):
		return false
	if not (hold is Node2D):
		return false
	if bool(hold.get_meta("is_corpse", false)):
		return false
	if hold.has_method("is_dead") and bool(hold.call("is_dead")):
		return false
	var hc: Node = hold.get_node_or_null("HealthComponent")
	if hc != null and bool(hc.get("is_dead")):
		return false
	var reach := hold_range(viewer)
	if origin.distance_squared_to((hold as Node2D).global_position) > reach * reach:
		return false
	var kind := str(hold.get("npc_type")) if hold.get("npc_type") != null else ""
	if herdable:
		if kind != "woman" and kind != "sheep" and kind != "goat":
			return false
		if _clan_of(hold as Node) != "":
			return false
		if hold.has_method("can_join_clan") and not bool(hold.call("can_join_clan")):
			return false
		return true
	var cfg := _autoload("NPCConfig")
	if cfg == null or not cfg.has_method("is_ai_hunt_prey_type") or not bool(cfg.call("is_ai_hunt_prey_type", kind)):
		return false
	return true


static func _nearest(origin: Vector2, filter: int, viewer: Node) -> Node:
	if not authority_ok():
		return null
	var index := _autoload("HostileEntityIndex")
	if index == null or not index.has_method("get_in_range"):
		return null
	var candidates: Array = index.call("get_in_range", origin, find_range(viewer), filter, viewer)
	var best: Node = null
	var best_d := INF
	for c in candidates:
		if not is_instance_valid(c) or not (c is Node2D):
			continue
		var d: float = origin.distance_squared_to((c as Node2D).global_position)
		if d < best_d:
			best_d = d
			best = c
	return best


static func _hold_config_px() -> float:
	var cfg := _autoload("NPCConfig")
	if cfg != null and "tracking_hold_range_px" in cfg:
		return float(cfg.get("tracking_hold_range_px"))
	return 0.0


static func _autoload(node_name: String) -> Node:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return null
	return (loop as SceneTree).root.get_node_or_null(node_name)


static func _filter(constant_name: String, fallback: int) -> int:
	var index := _autoload("HostileEntityIndex")
	if index != null and constant_name in index:
		return int(index.get(constant_name))
	return fallback


static func _clan_of(n: Node) -> String:
	if n.has_method("get_clan_name"):
		return str(n.call("get_clan_name"))
	if n.get("clan_name") != null:
		return str(n.get("clan_name"))
	return ""
