extends SceneTree
## Joined sheep stop crossing. The herder keeps the lead until the living animals are inside the claim.
## Run: godot --path . --headless --skip-single-instance -s res://tools/test_herd_home.gd

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	print("=== HERD_HOME_TEST start ===")
	await process_frame
	var scene: PackedScene = load("res://scenes/NPC.tscn") as PackedScene
	if scene == null:
		_fail("NPC scene missing")
		print("HERD_HOME_TEST passed=%d failed=%d" % [_passed, _failed])
		quit(1)
		return
	var world := Node2D.new()
	root.add_child(world)
	var claim := LandClaim.new()
	claim.clan_name = "home"
	claim.player_owned = true
	claim.radius = 400.0
	claim.position = Vector2.ZERO
	world.add_child(claim)

	var sheep: Node = scene.instantiate()
	sheep.set("npc_type", "sheep")
	sheep.set("npc_name", "WOOL")
	sheep.set("migration_entry_side", 1)
	sheep.set("migration_exit_x", 8000.0)
	world.add_child(sheep)
	sheep.global_position = Vector2(900, 0)
	sheep.set("migration_exit_x", -20000.0)
	var woman: Node = scene.instantiate()
	woman.set("npc_type", "woman")
	woman.set("npc_name", "WILD")
	woman.set("migration_entry_side", 1)
	world.add_child(woman)
	woman.global_position = Vector2(40, 40)
	for _i in 4:
		await process_frame

	sheep.call("refresh_migration")
	woman.call("refresh_migration")
	if bool(sheep.get("migration_active")) and int(sheep.get("migration_entry_side")) == 1 and str(sheep.call("get_clan_name")) == "":
		_pass("wild sheep with a crossing is migrating")
	else:
		_fail("wild sheep with a crossing is migrating")
	if not bool(woman.get("migration_active")):
		_pass("a woman does not take a sheep crossing")
	else:
		_fail("a woman does not take a sheep crossing")

	sheep.global_position = Vector2(180, 0)
	if not bool(sheep.call("_try_join_clan_from_claim")):
		_fail("sheep inside the claim joins")
	elif str(sheep.get("clan_name")) == "home" and not bool(sheep.get("migration_active")) and int(sheep.get("migration_entry_side")) == 1:
		_pass("joined sheep stops and keeps the crossing")
	else:
		_fail("joined sheep stops and keeps the crossing")

	sheep.global_position = Vector2(900, 0)
	sheep.call("become_wild")
	for _i in 3:
		await process_frame
	if str(sheep.call("get_clan_name")) == "" and bool(sheep.get("migration_active")) and int(sheep.get("migration_entry_side")) == 1:
		_pass("going wild starts the stored crossing")
	else:
		_fail("going wild starts the stored crossing (clan=%s migr=%s)" % [str(sheep.call("get_clan_name")), str(sheep.get("migration_active"))])
	sheep.global_position = Vector2(180, 0)

	var man: Node = scene.instantiate()
	man.set("npc_type", "clansman")
	man.set("npc_name", "HERDER")
	world.add_child(man)
	man.global_position = Vector2(80, 0)
	man.call("set_clan_name", "home", "herd_home_test")
	for _i in 3:
		await process_frame
	sheep.call("_start_herd", man)
	if bool(sheep.get("is_herded")) and not bool(sheep.get("migration_active")):
		_pass("a herded sheep is not crossing")
	else:
		_fail("a herded sheep is not crossing")

	var goat: Node = scene.instantiate()
	goat.set("npc_type", "goat")
	goat.set("npc_name", "MILK")
	goat.set("migration_entry_side", -1)
	goat.set("migration_exit_x", 20000.0)
	world.add_child(goat)
	goat.global_position = Vector2(900, 0)
	for _i in 3:
		await process_frame
	goat.call("_start_herd", man)
	_fill_bag(man)
	var fsm: Node = man.get_node_or_null("FSM")
	if fsm == null or not fsm.has_method("change_state"):
		_fail("herder FSM missing")
		_finish()
		return
	fsm.change_state("herd_wildnpc")
	var herd: Node = fsm._get_state("herd_wildnpc")
	herd.search_start_time = Time.get_ticks_msec() / 1000.0
	herd.update(0.1)
	var state_name := str(fsm.get_current_state_name())
	if state_name == "herd_wildnpc" and bool(goat.get("is_herded")) and str(sheep.get("clan_name")) == "home" and not bool(sheep.get("migration_active")):
		_pass("one animal outside keeps the lead")
	else:
		_fail("one animal outside keeps the lead (state=%s goat_herded=%s sheep_clan=%s sheep_migr=%s)" % [
			state_name, str(goat.get("is_herded")), str(sheep.get("clan_name")), str(sheep.get("migration_active"))
		])

	var now: float = Time.get_ticks_msec() / 1000.0
	man.set_meta("herd_stuck_id", goat.get_instance_id())
	man.set_meta("herd_stuck_gap", 500.0)
	man.set_meta("herd_stuck_since", now - 9.0)
	herd.update(0.1)
	if not bool(goat.get("is_herded")) and str(goat.get("clan_name")) == "" and bool(goat.get("migration_active")) and int(goat.get("migration_entry_side")) == -1:
		_pass("a stuck goat is dropped and starts its crossing")
	else:
		_fail("a stuck goat is dropped and starts its crossing")
	if str(sheep.call("get_clan_name")) == "home" and not bool(sheep.get("migration_active")) and int(sheep.get("migration_entry_side")) == 1:
		_pass("dropping the stuck goat keeps the joined sheep")
	else:
		_fail("dropping the stuck goat keeps the joined sheep (clan=%s migr=%s state=%s)" % [
			str(sheep.call("get_clan_name")), str(sheep.get("migration_active")), str(fsm.get_current_state_name())
		])

	var late: Node = scene.instantiate()
	late.set("npc_type", "sheep")
	late.set("npc_name", "LATE")
	late.set("migration_entry_side", 1)
	late.set("migration_exit_x", 8000.0)
	world.add_child(late)
	late.global_position = Vector2(120, 0)
	late.set("migration_exit_x", -20000.0)
	for _i in 3:
		await process_frame
	late.call("_start_herd", man)
	if str(fsm.get_current_state_name()) != "herd_wildnpc":
		fsm.change_state("herd_wildnpc")
		herd = fsm._get_state("herd_wildnpc")
	herd.search_start_time = Time.get_ticks_msec() / 1000.0
	herd.update(0.1)
	if str(late.get("clan_name")) == "home" and not bool(late.get("migration_active")) and int(late.get("migration_entry_side")) == 1:
		_pass("an animal inside the claim joins before the herder lets go")
	else:
		_fail("an animal inside the claim joins before the herder lets go")
	if str(fsm.get_current_state_name()) == "wander" and bool(man.get_meta("moving_to_deposit", false)):
		_pass("a full bag deposits once every living animal is home")
	else:
		_fail("a full bag deposits once every living animal is home (state=%s)" % str(fsm.get_current_state_name()))

	var stray: Node = scene.instantiate()
	stray.set("npc_type", "goat")
	stray.set("npc_name", "STRAY")
	stray.set("migration_entry_side", 1)
	world.add_child(stray)
	stray.global_position = Vector2(700, 0)
	stray.set("migration_exit_x", -20000.0)
	for _i in 3:
		await process_frame
	stray.call("_start_herd", man)
	fsm.change_state("herd_wildnpc")
	herd = fsm._get_state("herd_wildnpc")
	claim.queue_free()
	await process_frame
	herd.update(0.1)
	if not bool(stray.get("is_herded")) and str(stray.get("clan_name")) == "" and bool(stray.get("migration_active")):
		_pass("a lost flag drops the lead and the crossing starts")
	else:
		_fail("a lost flag drops the lead and the crossing starts")

	_finish()


func _fill_bag(man: Node) -> void:
	var inv = man.get("inventory")
	if inv == null:
		return
	var slots: int = int(inv.slot_count)
	var need := int(ceil(float(slots) * 0.5))
	for i in range(need):
		inv.set_slot(i, {"type": ResourceData.ResourceType.BERRIES, "quantity": 1})


func _finish() -> void:
	print("HERD_HOME_TEST passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _pass(name: String) -> void:
	_passed += 1
	print("PASS %s" % name)


func _fail(msg: String) -> void:
	_failed += 1
	push_error("HERD_HOME_TEST: %s" % msg)
	print("FAIL %s" % msg)
