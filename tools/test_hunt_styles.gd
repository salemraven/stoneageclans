extends SceneTree
## Hunt aim, last spear, style pick, and the bravery step-in.
## Run: godot --path . --headless -s res://tools/test_hunt_styles.gd

const WeaponUseScript = preload("res://scripts/combat/weapon_use.gd")
const HuntStyleScript = preload("res://scripts/ai/hunt_style.gd")
const FleePreyScript = preload("res://scripts/npc/states/flee_prey_state.gd")
const ThrowHitScript = preload("res://scripts/combat/throw_hit_resolver.gd")
const ThrownScript = preload("res://scripts/combat/thrown_projectile.gd")

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("=== HUNT_STYLES_TEST start ===")
	_scripts_load()
	_aim()
	_ammo()
	_bravery()
	_styles()
	_ends()
	_flee_heading()
	_spear_break()
	_spear_pickup()
	print("=== HUNT_STYLES_TEST %d passed, %d failed ===" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _scripts_load() -> void:
	var paths: Array[String] = [
		"res://scripts/ai/clan_brain.gd",
		"res://scripts/npc/states/combat_state.gd",
		"res://scripts/npc/states/hunt_state.gd",
		"res://scripts/npc/states/party_state.gd",
		"res://scripts/npc/states/flee_prey_state.gd",
	]
	var ok: bool = true
	for path in paths:
		if load(path) == null:
			ok = false
			_fail("script loads", path)
	if ok:
		_pass("hunt and fight scripts load")


func _aim() -> void:
	var a: float = WeaponUseScript.aim_wait_sec(1)
	var b: float = WeaponUseScript.aim_wait_sec(2)
	if not is_equal_approx(a, b):
		_pass("two hunters do not share an aim time")
	else:
		_fail("two hunters do not share an aim time", "%s %s" % [a, b])
	if a >= 0.75 and a <= 1.15 and b >= 0.75 and b <= 1.15:
		_pass("aim time stays inside the base plus the stagger")
	else:
		_fail("aim time stays inside the base plus the stagger", "%s %s" % [a, b])
	if WeaponUseScript.uses_aim(ResourceData.ResourceType.SPEAR) and not WeaponUseScript.uses_aim(ResourceData.ResourceType.STONE):
		_pass("a stone does not take the aim wait")
	else:
		_fail("a stone does not take the aim wait", "")
	if WeaponUseScript.in_aim_band(600.0, 640.0) and not WeaponUseScript.in_aim_band(700.0, 640.0) and not WeaponUseScript.in_aim_band(400.0, 640.0):
		_pass("the aim clears when the target leaves the band")
	else:
		_fail("the aim clears when the target leaves the band", "")


func _ammo() -> void:
	if WeaponUseScript.throw_ammo(2, 0) == ResourceData.ResourceType.SPEAR:
		_pass("a spare spear is thrown")
	else:
		_fail("a spare spear is thrown", str(WeaponUseScript.throw_ammo(2, 0)))
	if WeaponUseScript.throw_ammo(1, 3) == ResourceData.ResourceType.STONE:
		_pass("stones throw after the spare spears are gone")
	else:
		_fail("stones throw after the spare spears are gone", str(WeaponUseScript.throw_ammo(1, 3)))
	if WeaponUseScript.throw_ammo(1, 0) == ResourceData.ResourceType.NONE:
		_pass("the last spear is not thrown")
	else:
		_fail("the last spear is not thrown", str(WeaponUseScript.throw_ammo(1, 0)))
	if WeaponUseScript.has_thrust(1) and not WeaponUseScript.has_thrust(0):
		_pass("the last spear can still stab")
	else:
		_fail("the last spear can still stab", "")


func _bravery() -> void:
	if not WeaponUseScript.will_close(0.24, 1, "deer", false) and WeaponUseScript.will_close(0.25, 1, "deer", false):
		_pass("deer line is 0.25")
	else:
		_fail("deer line is 0.25", "")
	if not WeaponUseScript.will_close(0.49, 1, "clansman", false) and WeaponUseScript.will_close(0.50, 1, "clansman", false):
		_pass("a person line is 0.50")
	else:
		_fail("a person line is 0.50", "")
	if not WeaponUseScript.will_close(0.69, 1, "mammoth", false) and WeaponUseScript.will_close(0.70, 1, "mammoth", false):
		_pass("mammoth line is 0.70")
	else:
		_fail("mammoth line is 0.70", "")
	if WeaponUseScript.will_close(0.70, 1, "mammoth", false) and WeaponUseScript.will_close(0.90, 1, "mammoth", false):
		_pass("every man at the line steps in")
	else:
		_fail("every man at the line steps in", "")
	var bare := Node2D.new()
	bare.set("bravery", -1.0)
	root.add_child(bare)
	if is_equal_approx(WeaponUseScript.bravery_of(bare), 0.5):
		_pass("a missing bravery roll uses 0.5")
	else:
		_fail("a missing bravery roll uses 0.5", str(WeaponUseScript.bravery_of(bare)))
	bare.add_to_group("player")
	if WeaponUseScript.will_close(0.0, 1, "mammoth", true):
		_pass("the player is not gated by the roll")
	else:
		_fail("the player is not gated by the roll", "")
	if not WeaponUseScript.will_close(1.0, 0, "deer", false):
		_pass("no spear means he cannot step in")
	else:
		_fail("no spear means he cannot step in", "")
	bare.free()
	if not WeaponUseScript.hunter_tires_first(null):
		_pass("a healthy hunter does not tire first")
	else:
		_fail("a healthy hunter does not tire first", "")


func _styles() -> void:
	if HuntStyleScript.pick_style("mammoth", true, 5, 5) == "stalk":
		_pass("a mammoth stays a walk-up")
	else:
		_fail("a mammoth stays a walk-up", HuntStyleScript.pick_style("mammoth", true, 5, 5))
	if HuntStyleScript.pick_style("deer", true, 5, 5) == "run":
		_pass("a wounded deer is a follow even beside a herd")
	else:
		_fail("a wounded deer is a follow even beside a herd", HuntStyleScript.pick_style("deer", true, 5, 5))
	if HuntStyleScript.pick_style("deer", false, 3, 3) == "stalk":
		_pass("deer standing together are still a walk-up")
	else:
		_fail("deer standing together are still a walk-up", HuntStyleScript.pick_style("deer", false, 3, 3))
	if HuntStyleScript.should_stalk("deer", "stalk", 700.0, false, false) and not HuntStyleScript.should_stalk("deer", "stalk", 900.0, false, false):
		_pass("a man crouches only inside the sight")
	else:
		_fail("a man crouches only inside the sight", "")
	if HuntStyleScript.stalk_speed_mult() > 0.4 and HuntStyleScript.stalk_speed_mult() < 0.8:
		_pass("the crouch is slower than the walk")
	else:
		_fail("the crouch is slower than the walk", str(HuntStyleScript.stalk_speed_mult()))
	if not HuntStyleScript.should_stalk("mammoth", "stalk", 400.0, false, false) and not HuntStyleScript.should_stalk("deer", "run", 400.0, false, false):
		_pass("a mammoth and a wounded deer are not a stalk")
	else:
		_fail("a mammoth and a wounded deer are not a stalk", "")
	if not HuntStyleScript.should_stalk("deer", "stalk", 400.0, true, false) and not HuntStyleScript.should_stalk("deer", "stalk", 400.0, false, true):
		_pass("a deer that bolts or is already hit is a chase")
	else:
		_fail("a deer that bolts or is already hit is a chase", "")
	if HuntStyleScript.volley_due(1.0) and not HuntStyleScript.volley_due(0.4):
		_pass("the men in the party throw after a short wait")
	else:
		_fail("the men in the party throw after a short wait", "")
	var behind: Vector2 = HuntStyleScript.behind_leader(Vector2(0, 0), Vector2(100, 0), 28.0)
	if behind.x < 0.0 and behind.distance_to(Vector2(100, 0)) > 100.0:
		_pass("a man stands a step behind the leader")
	else:
		_fail("a man stands a step behind the leader", str(behind))
	if HuntStyleScript.party_form_sec() >= 4.0 and HuntStyleScript.party_form_sec() <= 20.0 and HuntStyleScript.party_slot_px() >= 20.0 and HuntStyleScript.party_slot_px() <= 80.0:
		_pass("the leader waits a short time for the party to form")
	else:
		_fail("the leader waits a short time for the party to form", "")
	if HuntStyleScript.throw_holds_for_party(false) and not HuntStyleScript.throw_holds_for_party(true):
		_pass("the throw waits until the party has formed")
	else:
		_fail("the throw waits until the party has formed", "")
	var grain_holds: bool = HuntStyleScript.bag_holds_for_hunt(int(ResourceData.ResourceType.GRAIN))
	var spear_stays: bool = not HuntStyleScript.bag_holds_for_hunt(int(ResourceData.ResourceType.SPEAR))
	var stone_stays: bool = not HuntStyleScript.bag_holds_for_hunt(int(ResourceData.ResourceType.STONE))
	if grain_holds and spear_stays and stone_stays and HuntStyleScript.party_dump_sec() >= 8.0 and HuntStyleScript.party_dump_sec() <= 45.0:
		_pass("a hunter dumps what he is carrying, and keeps his spear and his stones")
	else:
		_fail("a hunter dumps what he is carrying, and keeps his spear and his stones", "")
	var slack_ok: bool = HuntStyleScript.aim_slack_px() >= 16.0 and HuntStyleScript.aim_slack_px() <= 80.0
	var step_holds: bool = HuntStyleScript.aim_holds_past_range(643.0, 640.0, true)
	var far_clears: bool = not HuntStyleScript.aim_holds_past_range(800.0, 640.0, true)
	var not_started: bool = not HuntStyleScript.aim_holds_past_range(643.0, 640.0, false)
	if slack_ok and step_holds and far_clears and not_started:
		_pass("a step past spear range does not wipe the aim")
	else:
		_fail("a step past spear range does not wipe the aim", "")


func _ends() -> void:
	if not HuntStyleScript.clean_miss(true, false, false, false, false, true):
		_pass("a spear still in the air is not a miss")
	else:
		_fail("a spear still in the air is not a miss", "")
	if HuntStyleScript.clean_miss(true, false, false, false, false):
		_pass("a clean miss ends after contact with no hit")
	else:
		_fail("a clean miss ends after contact with no hit", "")
	if not HuntStyleScript.clean_miss(false, false, false, false, false):
		_pass("walking in from the flag is not a clean miss")
	else:
		_fail("walking in from the flag is not a clean miss", "")
	if not HuntStyleScript.clean_miss(true, true, false, false, false):
		_pass("a hit does not end as a clean miss")
	else:
		_fail("a hit does not end as a clean miss", "")
	if HuntStyleScript.second_deer_leaves(true, false) and not HuntStyleScript.second_deer_leaves(true, true):
		_pass("the second deer is not followed out of spear range")
	else:
		_fail("the second deer is not followed out of spear range", "")
	if HuntStyleScript.allow_extra_deer(false, false) and not HuntStyleScript.allow_extra_deer(true, false) and not HuntStyleScript.allow_extra_deer(false, true):
		_pass("a third deer is ignored")
	else:
		_fail("a third deer is ignored", "")
	if HuntStyleScript.nobody_closes(false, false):
		_pass("no throw and no step-in means they cannot hurt it")
	else:
		_fail("no throw and no step-in means they cannot hurt it", "")
	if not HuntStyleScript.nobody_closes(false, true):
		_pass("one man who will step in keeps the hunt")
	else:
		_fail("one man who will step in keeps the hunt", "")
	if not HuntStyleScript.active_timeout_fires(true, 999.0) and HuntStyleScript.active_timeout_fires(false, 120.1):
		_pass("the no-hit clock does not run after a hit")
	else:
		_fail("the no-hit clock does not run after a hit", "")
	if HuntStyleScript.recruit_timeout_fires(30.1) and not HuntStyleScript.recruit_timeout_fires(29.0):
		_pass("the gather clock reads the config")
	else:
		_fail("the gather clock reads the config", "")
	if is_zero_approx(HuntStyleScript.contact_idle(true, 40.0, 1.0)) and HuntStyleScript.contact_idle(false, 40.0, 1.0) > 40.0:
		_pass("contact time resets while the party can hurt it")
	else:
		_fail("contact time resets while the party can hurt it", "")
	if not HuntStyleScript.contact_timeout_fires(false, 999.0) and HuntStyleScript.contact_timeout_fires(true, 120.0):
		_pass("losing contact after a hit sends them home")
	else:
		_fail("losing contact after a hit sends them home", "")
	if HuntStyleScript.drive_give_up(true, 45.1) and not HuntStyleScript.drive_give_up(false, 90.0):
		_pass("a drive gives up on its own clock")
	else:
		_fail("a drive gives up on its own clock", "")


func _flee_heading() -> void:
	var behind: Array = [Vector2(0, 200)]
	var heading: Vector2 = FleePreyScript.pick_flee_heading(Vector2.ZERO, behind, Vector2.ZERO)
	var open_pt: Vector2 = heading * FleePreyScript.FLEE_HEADING_AHEAD
	var side_pt: Vector2 = Vector2(FleePreyScript.FLEE_HEADING_AHEAD, 0)
	var threat := Vector2(0, 200)
	if open_pt.distance_to(threat) > side_pt.distance_to(threat) and heading.dot(Vector2(0, -1)) > 0.7:
		_pass("the open heading away from the group beats a side heading")
	else:
		_fail("the open heading away from the group beats a side heading", str(heading))
	var with_front: Vector2 = FleePreyScript.pick_flee_heading(Vector2.ZERO, [Vector2(0, 200), Vector2(0, -500)], Vector2.ZERO)
	if heading.dot(Vector2(0, -1)) > with_front.dot(Vector2(0, -1)) + 0.2:
		_pass("a man past the deer is left out of the heading")
	else:
		_fail("a man past the deer is left out of the heading", "%s vs %s" % [heading, with_front])


func _spear_break() -> void:
	var chance: float = 0.35
	var cfg: Node = root.get_node_or_null("NPCConfig") if root else null
	if cfg and cfg.get("spear_break_chance") != null:
		chance = float(cfg.spear_break_chance)
	if ThrowHitScript.spear_breaks(chance - 0.05, chance) and not ThrowHitScript.spear_breaks(chance + 0.05, chance):
		_pass("a spear breaks under the config chance and holds over it")
	else:
		_fail("a spear breaks under the config chance and holds over it", str(chance))


class _SpearCarrier extends Node2D:
	var inventory
	var hotbar


func _spear_on_ground(at: Vector2) -> GroundItem:
	var item := GroundItem.new()
	item.item_type = ResourceData.ResourceType.SPEAR
	item.position = at
	root.add_child(item)
	ThrownScript.register_landed(item)
	return item


func _spear_pickup() -> void:
	if ThrownScript.spear_pickup_allowed("gather") and ThrownScript.spear_pickup_allowed("hunt") and not ThrownScript.spear_pickup_allowed("combat"):
		_pass("a man butchering can take a spear, a man in the fight cannot")
	else:
		_fail("a man butchering can take a spear, a man in the fight cannot", "")
	var carried := _SpearCarrier.new()
	carried.inventory = InventoryData.new(4, true, 20)
	carried.hotbar = InventoryData.new(4, true, 20)
	carried.position = Vector2(100, 100)
	carried.set_meta("hunt_joined", true)
	root.add_child(carried)
	var near := _spear_on_ground(Vector2(110, 100))
	var took: bool = ThrownScript.try_pickup_spear(carried)
	var spears: int = carried.inventory.get_count(ResourceData.ResourceType.SPEAR)
	if took and spears == 1 and near.is_queued_for_deletion():
		_pass("walking onto a spear puts it back in his pack")
	else:
		_fail("walking onto a spear puts it back in his pack", "took=%s spears=%d queued=%s" % [took, spears, near.is_queued_for_deletion()])
	var far := _spear_on_ground(Vector2(400, 100))
	if not ThrownScript.try_pickup_spear(carried) and is_instance_valid(far):
		_pass("a spear he has not walked onto stays on the ground")
	else:
		_fail("a spear he has not walked onto stays on the ground", "")
	var full := _SpearCarrier.new()
	full.inventory = InventoryData.new(1, false, 1)
	full.hotbar = InventoryData.new(1, false, 1)
	full.inventory.add_item(ResourceData.ResourceType.WOOD, 1)
	full.hotbar.add_item(ResourceData.ResourceType.STONE, 1)
	full.position = Vector2(400, 100)
	root.add_child(full)
	if not ThrownScript.try_pickup_spear(full) and is_instance_valid(far):
		_pass("a full pack and a full hand leave the spear")
	else:
		_fail("a full pack and a full hand leave the spear", "")
	if is_instance_valid(far):
		far.queue_free()
	carried.queue_free()
	full.queue_free()


func _pass(msg: String) -> void:
	_passed += 1
	print("PASS ", msg)


func _fail(msg: String, detail: String) -> void:
	_failed += 1
	print("FAIL ", msg, " :: ", detail)
