extends SceneTree

## Brain loot rule, no world. Run:
## godot --headless --path . --script res://tools/hunt_loot_verify.gd

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var brain_script = load("res://scripts/ai/clan_brain.gd")
	var brain = brain_script.new()
	var man := Node.new()
	root.add_child(man)
	man.set_meta("hunt_joined", true)
	var failed: int = 0
	if brain.is_hunt_looting():
		failed += 1
		print("HUNT_LOOT idle looting ok=no")
	else:
		print("HUNT_LOOT idle looting ok=yes")
	brain.hunt_intent["state"] = brain.HuntIntentState.ACTIVE
	if not brain.should_npc_hunt(man):
		failed += 1
		print("HUNT_LOOT active joined ok=no")
	else:
		print("HUNT_LOOT active joined ok=yes")
	brain.hunt_intent["state"] = brain.HuntIntentState.LOOTING
	if not brain.is_hunt_looting() or brain.should_npc_hunt(man):
		failed += 1
		print("HUNT_LOOT looting blocks joined ok=no")
	else:
		print("HUNT_LOOT looting blocks joined ok=yes")
	var stall_sec: float = brain._loot_stall_sec()
	var retreat_sec: float = brain._retreat_complete_sec()
	var cfg: Node = root.get_node_or_null("NPCConfig")
	if cfg == null or not is_equal_approx(stall_sec, float(cfg.hunt_loot_stall_sec)) or not is_equal_approx(retreat_sec, float(cfg.hunt_retreat_complete_sec)):
		failed += 1
		print("HUNT_LOOT clocks read config ok=no")
	else:
		print("HUNT_LOOT clocks read config ok=yes")
	if brain_script.retreat_complete(retreat_sec, retreat_sec) or not brain_script.retreat_complete(retreat_sec + 0.01, retreat_sec):
		failed += 1
		print("HUNT_LOOT retreat clock ok=no")
	else:
		print("HUNT_LOOT retreat clock ok=yes")
	if brain_script.loot_yield_stalled(5, 5, 10.0, 10.0 + stall_sec - 0.1, stall_sec):
		failed += 1
		print("HUNT_LOOT stall waits ok=no")
	else:
		print("HUNT_LOOT stall waits ok=yes")
	if not brain_script.loot_yield_stalled(5, 5, 10.0, 10.0 + stall_sec, stall_sec):
		failed += 1
		print("HUNT_LOOT stall fires ok=no")
	else:
		print("HUNT_LOOT stall fires ok=yes")
	if brain_script.loot_yield_stalled(4, 5, 10.0, 100.0, stall_sec):
		failed += 1
		print("HUNT_LOOT slice resets stall ok=no")
	else:
		print("HUNT_LOOT slice resets stall ok=yes")
	if brain_script.loot_yield_stalled(0, 0, 10.0, 100.0, stall_sec):
		failed += 1
		print("HUNT_LOOT empty is complete ok=no")
	else:
		print("HUNT_LOOT empty is complete ok=yes")
	var claim := Node2D.new()
	var corpse := Node2D.new()
	root.add_child(claim)
	root.add_child(corpse)
	corpse.set_meta("meat_remaining", 4)
	var jobs = load("res://scripts/systems/corpse_job_service.gd")
	jobs.register_site(claim, corpse)
	brain.territory = claim
	brain.hunt_intent["start_time"] = 1.0
	brain._complete_hunt("loot_stalled", true)
	if brain.is_hunting() or not jobs.is_site_active(claim) or int(corpse.get_meta("meat_remaining")) != 4:
		failed += 1
		print("HUNT_LOOT stall keeps carcass ok=no")
	else:
		print("HUNT_LOOT stall keeps carcass ok=yes")
	var flag := Node2D.new()
	var deer := Node2D.new()
	var near_a := Node2D.new()
	var near_b := Node2D.new()
	root.add_child(flag)
	root.add_child(deer)
	root.add_child(near_a)
	root.add_child(near_b)
	flag.position = Vector2.ZERO
	deer.position = Vector2(400, 0)
	near_a.position = Vector2(20, 0)
	near_b.position = Vector2(40, 0)
	flag.set_meta("hunt_party_leader", near_a)
	flag.set_meta("hunt_party_followers", [near_b])
	brain.territory = flag
	brain.hunt_intent["style"] = "drive"
	if brain._place_drive_waiters(deer):
		failed += 1
		print("HUNT_LOOT short party stays normal ok=no")
	elif near_a.has_meta("hunt_drive_quiet") or near_b.has_meta("hunt_drive_quiet"):
		failed += 1
		print("HUNT_LOOT short party stays normal ok=no")
	else:
		brain.hunt_intent["style"] = "stalk"
		print("HUNT_LOOT short party stays normal ok=yes")
	var far_man := Node2D.new()
	root.add_child(far_man)
	far_man.position = Vector2(80, 0)
	flag.set_meta("hunt_party_followers", [near_b, far_man])
	if not brain._place_drive_waiters(deer):
		failed += 1
		print("HUNT_LOOT three men can go past ok=no")
	elif not (near_b.has_meta("hunt_drive_quiet") or far_man.has_meta("hunt_drive_quiet")):
		failed += 1
		print("HUNT_LOOT three men can go past ok=no")
	elif bool(near_a.get_meta("hunt_drive_quiet", false)):
		failed += 1
		print("HUNT_LOOT three men can go past ok=no")
	else:
		print("HUNT_LOOT three men can go past ok=yes")
	near_a.queue_free()
	near_b.queue_free()
	far_man.queue_free()
	flag.queue_free()
	deer.queue_free()
	man.queue_free()
	claim.queue_free()
	corpse.queue_free()
	if failed > 0:
		push_error("HUNT_LOOT failed %d" % failed)
		quit(1)
	else:
		print("HUNT_LOOT_OK")
		quit(0)
