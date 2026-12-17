extends RefCounted
class_name RaidRoadAnswer

## A spear that lands on the march. The men named at that hit throw without leaving the march.

const Picker = preload("res://scripts/ai/raid_motive_picker.gd")
const ThrowHitResolver = preload("res://scripts/combat/throw_hit_resolver.gd")


static func begin(npc: Node, attacker: Node) -> void:
	if npc == null or attacker == null or not is_instance_valid(npc) or not is_instance_valid(attacker):
		return
	if not (attacker is Node2D) or not (npc is Node2D):
		return
	if not bool(npc.get_meta("raid_joined", false)):
		return
	var dist: float = (npc as Node2D).global_position.distance_to((attacker as Node2D).global_position)
	if dist > ThrowHitResolver.SPEAR_RANGE_PX:
		return
	_arm(npc, attacker)
	_arm_named_once(npc, attacker)


static func end_answer(npc: Node) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	_end(npc)


static func tick(npc: Node) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	if not bool(npc.get_meta("raid_road_answer", false)):
		return
	var thrower: Node2D = _thrower(npc)
	if thrower == null or _thrower_done(thrower):
		_end(npc)
		return
	var dist: float = (npc as Node2D).global_position.distance_to(thrower.global_position)
	var outside: bool = dist > ThrowHitResolver.SPEAR_RANGE_PX
	var aim_started: bool = npc.has_meta("spear_aim_since")
	if outside:
		if Picker.raid_answer_hold_for_aim(aim_started, true) and not _aim_ready(npc):
			return
		_end(npc)
		return
	_throw_in_place(npc, thrower, dist)


static func _arm_named_once(hit_man: Node, attacker: Node) -> void:
	var leader: Node = _party_leader(hit_man)
	if leader == null or not leader.has_meta("formation_slots"):
		return
	var slots: Dictionary = leader.get_meta("formation_slots")
	if slots.is_empty():
		return
	var count: int = 0
	for row_any in slots.values():
		if row_any is Dictionary:
			count = max(count, int((row_any as Dictionary).get("count", 0)))
	if count <= 0:
		count = slots.size()
	var indexes: Array = []
	if leader == hit_man:
		indexes = Picker.raid_leader_turn_slots(count)
	else:
		var hit_slot: int = _slot_index(slots, hit_man)
		indexes = Picker.raid_follower_turn_slots(count, hit_slot)
	for fid in slots.keys():
		var row: Variant = slots[fid]
		if not (row is Dictionary):
			continue
		var idx: int = int((row as Dictionary).get("slot_index", -1))
		if not indexes.has(idx):
			continue
		var mate: Node = instance_from_id(int(fid)) as Node
		if mate == null or not is_instance_valid(mate) or mate == hit_man:
			continue
		if leader != hit_man and mate == leader:
			continue
		if not bool(mate.get_meta("raid_joined", false)):
			continue
		_arm(mate, attacker)


static func _arm(npc: Node, attacker: Node) -> void:
	if _already_on_other_man(npc, attacker):
		return
	npc.set_meta("raid_road_answer", true)
	npc.set_meta("raid_answer_thrower", attacker.get_instance_id())
	if Picker.raid_road_sets_doorway():
		npc.set_meta("raid_back_to_goal", true)
	var tid: int = EntityRegistry.get_id(attacker) if EntityRegistry else -1
	npc.set("combat_target_id", tid)
	npc.set("combat_target", attacker)
	if "combat_target_id" in npc:
		npc.combat_target_id = tid
	if "combat_target" in npc:
		npc.combat_target = attacker


static func _end(npc: Node) -> void:
	var thrower_id: int = int(npc.get_meta("raid_answer_thrower", 0)) if npc.has_meta("raid_answer_thrower") else 0
	npc.remove_meta("raid_road_answer")
	if npc.has_meta("raid_answer_thrower"):
		npc.remove_meta("raid_answer_thrower")
	if npc.has_meta("spear_aim_since"):
		npc.remove_meta("spear_aim_since")
	WeaponOverlayCombat.set_throw_stance(npc, false)
	var current: Variant = npc.get("combat_target")
	if current is Node and is_instance_valid(current) and (current as Node).get_instance_id() == thrower_id:
		npc.set("combat_target", null)
		npc.set("combat_target_id", -1)
		if "combat_target" in npc:
			npc.combat_target = null
		if "combat_target_id" in npc:
			npc.combat_target_id = -1
		var comp: Node = npc.get_node_or_null("CombatComponent")
		if comp and comp.has_method("clear_target"):
			comp.clear_target()


static func _throw_in_place(npc: Node, thrower: Node2D, dist: float) -> void:
	var spears: int = WeaponUse.item_count(npc, WeaponUse.SPEAR)
	var stones: int = WeaponUse.item_count(npc, WeaponUse.STONE)
	var ammo: int = WeaponUse.throw_ammo(spears, stones)
	if ammo == WeaponUse.NONE:
		WeaponOverlayCombat.set_throw_stance(npc, false)
		return
	var throw_range: float = ThrowHitResolver.throw_range_px_for(ammo)
	if dist > throw_range:
		return
	var comp: Node = npc.get_node_or_null("CombatComponent")
	if comp == null:
		return
	npc.set_meta("pending_throw_item", ammo)
	WeaponOverlayCombat.set_throw_stance(npc, true)
	var aim: Vector2 = thrower.global_position - (npc as Node2D).global_position
	if aim.length_squared() < 0.0001:
		aim = Vector2.RIGHT
	aim = aim.normalized()
	if WeaponUse.uses_aim(ammo) and not _aim_ready(npc):
		return
	var state_now: int = int(comp.get("state"))
	var now_ms: int = Time.get_ticks_msec()
	if state_now == CombatComponent.CombatState.WINDUP or state_now == CombatComponent.CombatState.RECOVERY:
		return
	var threw: bool = false
	if state_now == CombatComponent.CombatState.READY and comp.has_method("commit_strike"):
		var last_ms: int = int(npc.get_meta("last_attack_request_time", 0))
		if now_ms - last_ms >= 220:
			comp.commit_strike(aim)
			npc.set_meta("last_attack_request_time", now_ms)
			threw = true
	elif state_now == CombatComponent.CombatState.IDLE and comp.has_method("enter_ready") and comp.has_method("commit_strike"):
		comp.enter_ready(aim)
		comp.commit_strike(aim)
		npc.set_meta("last_attack_request_time", now_ms)
		threw = true
	if not threw:
		return
	if bool(npc.get_meta("raid_approach_counting", false)):
		npc.set_meta("raid_approach_loosed", int(npc.get_meta("raid_approach_loosed", 0)) + 1)
	if npc.has_meta("spear_aim_since"):
		var aim_sec: float = (now_ms / 1000.0) - float(npc.get_meta("spear_aim_since"))
		var kind: String = "spear" if ammo == WeaponUse.SPEAR else "stone"
		print("NPC_THROW name=%s ammo=%s target=%s aim_sec=%.2f" % [
			str(npc.get("npc_name")), kind, str(thrower.get("npc_name")), aim_sec
		])
		npc.remove_meta("spear_aim_since")
	else:
		var kind_now: String = "spear" if ammo == WeaponUse.SPEAR else "stone"
		print("NPC_THROW name=%s ammo=%s target=%s aim_sec=-1.00" % [
			str(npc.get("npc_name")), kind_now, str(thrower.get("npc_name"))
		])


static func _aim_ready(npc: Node) -> bool:
	var now_s: float = Time.get_ticks_msec() / 1000.0
	if not npc.has_meta("spear_aim_since"):
		npc.set_meta("spear_aim_since", now_s)
		return false
	return now_s - float(npc.get_meta("spear_aim_since")) >= WeaponUse.aim_wait_sec(npc.get_instance_id())


static func _already_on_other_man(npc: Node, attacker: Node) -> bool:
	var current: Variant = npc.get("combat_target")
	if not (current is Node) or not is_instance_valid(current) or current == attacker:
		return false
	return _living_person(current as Node)


static func _living_person(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if body.has_method("is_dead") and bool(body.call("is_dead")):
		return false
	if body.is_in_group("player"):
		return true
	var kind: String = str(body.get("npc_type")) if body.get("npc_type") != null else ""
	return kind == "caveman" or kind == "clansman" or kind == "woman"


static func _thrower(npc: Node) -> Node2D:
	if not npc.has_meta("raid_answer_thrower"):
		return null
	var found: Variant = instance_from_id(int(npc.get_meta("raid_answer_thrower")))
	if found is Node2D and is_instance_valid(found):
		return found as Node2D
	return null


static func _thrower_done(thrower: Node2D) -> bool:
	if thrower.has_method("is_dead") and bool(thrower.call("is_dead")):
		return true
	var fsm: Node = thrower.get("fsm") as Node
	if fsm != null and fsm.has_method("get_current_state_name") and str(fsm.get_current_state_name()) == "flee_combat":
		return true
	return false


static func _party_leader(npc: Node) -> Node:
	var claim: Node = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
	if claim != null and claim.has_meta("raid_party_leader") and claim.get_meta("raid_party_leader") == npc:
		return npc
	var herder: Variant = npc.get("herder")
	if herder is Node and is_instance_valid(herder):
		return herder as Node
	return npc


static func _slot_index(slots: Dictionary, npc: Node) -> int:
	var row: Variant = slots.get(npc.get_instance_id(), {})
	if row is Dictionary:
		return int((row as Dictionary).get("slot_index", -1))
	return -1
