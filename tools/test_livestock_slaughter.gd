extends SceneTree
## Headless: player livestock slaughter, yields, herder-death clan keep.
## Run: godot --path . --headless -s res://tools/test_livestock_slaughter.gd

const LivestockSlaughterScript = preload("res://scripts/systems/livestock_slaughter.gd")
const CombatAllyCheck = preload("res://scripts/systems/combat_ally_check.gd")

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("=== LIVESTOCK_SLAUGHTER_TEST start ===")
	_test_menu_and_can_cull()
	_test_cull_yields()
	_test_ally()
	_test_herder_death_keeps_joined()
	_test_herder_death_trail()
	print("=== LIVESTOCK_SLAUGHTER_TEST: %d pass, %d fail ===" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_menu_and_can_cull() -> void:
	var claim := _claim("HOME", true)
	var player := _player("HOME")
	var sheep := _sheep("HOME", claim.global_position + Vector2(30, 0))
	var ids: Array = LivestockSlaughterScript.menu_option_ids(sheep, player)
	if ids.has("slaughter") and ids.has("info") and not ids.has("follow") and not ids.has("hunt"):
		_pass("in-claim menu is slaughter and info")
	else:
		_fail("in-claim menu is slaughter and info", str(ids))
	if LivestockSlaughterScript.can_cull(player, sheep):
		_pass("can cull in-claim sheep")
	else:
		_fail("can cull in-claim sheep", "")
	var woman := NPCBase.new()
	woman.npc_type = "woman"
	woman.set_clan_name("HOME", "test")
	woman.global_position = claim.global_position
	root.add_child(woman)
	if not LivestockSlaughterScript.can_cull(player, woman):
		_pass("cannot cull woman")
	else:
		_fail("cannot cull woman", "")
	var other := _sheep("OTHER", claim.global_position + Vector2(10, 0))
	if not LivestockSlaughterScript.can_cull(player, other):
		_pass("cannot cull other clan")
	else:
		_fail("cannot cull other clan", "")
	sheep.global_position = claim.global_position + Vector2(900, 0)
	var far_ids: Array = LivestockSlaughterScript.menu_option_ids(sheep, player)
	if not LivestockSlaughterScript.can_cull(player, sheep) and not far_ids.has("slaughter"):
		_pass("off-claim no cull")
	else:
		_fail("off-claim no cull", str(far_ids))
	_free_all([claim, player, sheep, woman, other])


func _test_cull_yields() -> void:
	var claim := _claim("HOME", true)
	var player := _player("HOME")
	var sheep := _sheep("HOME", claim.global_position + Vector2(12, 0))
	var hc := HealthComponent.new()
	hc.name = "HealthComponent"
	sheep.add_child(hc)
	hc.initialize(sheep)
	if not LivestockSlaughterScript.cull(player, sheep):
		_fail("cull sheep", "returned false")
	elif int(sheep.get_meta("meat_remaining", 0)) == 3 and int(sheep.get_meta("hide_remaining", 0)) == 1 and int(sheep.get_meta("bone_remaining", 0)) == 1:
		_pass("cull yields 3/1/1")
	else:
		_fail("cull yields 3/1/1", "meat=%s hide=%s bone=%s" % [sheep.get_meta("meat_remaining", -1), sheep.get_meta("hide_remaining", -1), sheep.get_meta("bone_remaining", -1)])
	if LivestockSlaughterScript.can_cull(player, sheep):
		_fail("dead sheep cannot cull again", "")
	else:
		_pass("dead sheep cannot cull again")
	_free_all([claim, player, sheep])


func _test_ally() -> void:
	var player := _player("HOME")
	var sheep := NPCBase.new()
	sheep.npc_type = "sheep"
	sheep.set_clan_name("HOME", "test")
	if CombatAllyCheck.is_ally(player, sheep):
		_pass("clan sheep is ally")
	else:
		_fail("clan sheep is ally", "")
	_free_all([player, sheep])


func _test_herder_death_keeps_joined() -> void:
	var claim := _claim("HOME", true)
	var sheep := _sheep("HOME", claim.global_position + Vector2(8, 0))
	var herder := DeadBody.new()
	sheep.is_herded = true
	sheep.herder = herder
	sheep.follow_is_ordered = true
	root.add_child(herder)
	sheep._check_herd_break_distance()
	if sheep.get_clan_name() == "HOME" and sheep.get_my_land_claim() == claim and not sheep.is_herded:
		_pass("joined sheep keeps clan when herder dies")
	else:
		_fail("joined sheep keeps clan when herder dies", "clan=%s herded=%s" % [sheep.get_clan_name(), sheep.is_herded])
	_free_all([claim, sheep, herder])


func _test_herder_death_trail() -> void:
	var sheep := NPCBase.new()
	sheep.npc_type = "sheep"
	sheep.npc_name = "TrailSheep"
	root.add_child(sheep)
	sheep.set_clan_name("", "test")
	var herder := DeadBody.new()
	root.add_child(herder)
	sheep.is_herded = true
	sheep.herder = herder
	sheep._check_herd_break_distance()
	if sheep.get_clan_name() == "" and not sheep.is_herded:
		_pass("trail sheep goes wild when herder dies")
	else:
		_fail("trail sheep goes wild when herder dies", "clan=%s herded=%s" % [sheep.get_clan_name(), sheep.is_herded])
	_free_all([sheep, herder])


func _claim(clan: String, owned: bool) -> LandClaim:
	var claim := LandClaim.new()
	claim.clan_name = clan
	claim.player_owned = owned
	claim.radius = 400.0
	claim.global_position = Vector2(4000, 4000)
	root.add_child(claim)
	return claim


func _player(clan: String) -> Node2D:
	var p := Node2D.new()
	p.set_meta("player_clan_name", clan)
	p.add_to_group("player")
	root.add_child(p)
	return p


func _sheep(clan: String, pos: Vector2) -> NPCBase:
	var sheep := NPCBase.new()
	sheep.npc_type = "sheep"
	sheep.npc_name = "Sheep"
	sheep.global_position = pos
	root.add_child(sheep)
	sheep.set_clan_name(clan, "test")
	return sheep


func _free_all(nodes: Array) -> void:
	for n in nodes:
		if n != null and is_instance_valid(n):
			n.free()


func _pass(label: String, detail: String = "") -> void:
	_passed += 1
	print("  PASS: %s %s" % [label, detail])


func _fail(label: String, detail: String = "") -> void:
	_failed += 1
	print("  FAIL: %s %s" % [label, detail])


class DeadBody extends Node2D:
	func is_dead() -> bool:
		return true
