extends RefCounted
class_name WeaponUse

## Throw and close ask the same two questions.
## Today's spear can be thrown and can stab. The last one stays for the step-in.
## A later javelin would be thrown even when it is the last. A later heavy spear would never be thrown.
## Every clansman at or above the line steps in. There is no cap of one.

const SPEAR := ResourceData.ResourceType.SPEAR
const STONE := ResourceData.ResourceType.STONE
const NONE := ResourceData.ResourceType.NONE


static func _cfg() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null("NPCConfig")
	return null


static func _num(key: String, fallback: float) -> float:
	var cfg := _cfg()
	if cfg != null and key in cfg:
		return float(cfg.get(key))
	return fallback


static func can_throw(item_type: int) -> bool:
	return item_type == SPEAR or item_type == STONE


static func can_thrust(item_type: int) -> bool:
	return item_type == SPEAR


static func uses_aim(item_type: int) -> bool:
	return item_type == SPEAR


## The aim timer is only valid inside this band. Outside it, the wait starts over.
static func in_aim_band(distance: float, throw_range: float) -> bool:
	if throw_range <= 0.0:
		return false
	return distance <= throw_range and distance >= throw_range * 0.85


static func throw_ammo(spear_count: int, stone_count: int) -> int:
	if can_throw(SPEAR):
		if can_thrust(SPEAR):
			if spear_count > 1:
				return SPEAR
		elif spear_count > 0:
			return SPEAR
	if stone_count > 0 and can_throw(STONE):
		return STONE
	return NONE


static func has_thrust(spear_count: int) -> bool:
	return spear_count > 0 and can_thrust(SPEAR)


static func item_count(npc: Node, item_type: int) -> int:
	if npc == null:
		return 0
	var n: int = 0
	var inv: Variant = npc.get("inventory")
	if inv != null and inv.has_method("get_count"):
		n += int(inv.call("get_count", item_type))
	var hb: Variant = npc.get("hotbar")
	if hb != null and hb.has_method("get_count"):
		n += int(hb.call("get_count", item_type))
	return n


static func bravery_of(npc: Node) -> float:
	var fallback: float = _num("flee_default_bravery", 0.5)
	if npc == null:
		return fallback
	var bvar: Variant = npc.get("bravery")
	if bvar == null:
		return fallback
	var bf: float = float(bvar)
	if bf < 0.0:
		return fallback
	return clampf(bf, 0.0, 1.0)


static func thrust_line_for_type(prey_type: String) -> float:
	if prey_type == "deer":
		return _num("deer_thrust_bravery", 0.25)
	if prey_type == "mammoth":
		return _num("mammoth_thrust_bravery", 0.70)
	return _num("raid_thrust_bravery", 0.50)


static func prey_type_of(target: Node) -> String:
	if target == null:
		return ""
	if target.is_in_group("player"):
		return "clansman"
	return str(target.get("npc_type")) if target.get("npc_type") != null else ""


## Bravery is the existing 0-1 roll. The player is not gated by it.
## spear_count and bravery are passed in so a fight and a test share one rule.
static func will_close(bravery: float, spear_count: int, prey_type: String, is_player: bool) -> bool:
	if not has_thrust(spear_count):
		return false
	if is_player:
		return true
	return bravery >= thrust_line_for_type(prey_type)


static func will_step_in(npc: Node, target: Node) -> bool:
	if npc == null or target == null or not is_instance_valid(target):
		return false
	var spears: int = item_count(npc, SPEAR)
	var player: bool = npc.is_in_group("player")
	return will_close(bravery_of(npc), spears, prey_type_of(target), player)


static func aim_wait_sec(instance_id: int) -> float:
	var base: float = _num("spear_aim_sec", 0.75)
	var spread: float = _num("spear_aim_stagger_sec", 0.4)
	var bucket: int = absi(instance_id) % 997
	return base + (float(bucket) / 997.0) * spread


## Later a sick or old hunter tires first. That debuff is not built. Healthy hunters do not.
static func hunter_tires_first(_hunter: Node) -> bool:
	return false
