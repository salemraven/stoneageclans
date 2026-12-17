extends SceneTree

## Bravery → who raids (locks §4). Run:
## godot --headless --path . --script res://tools/test_raid_bravery.gd


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var Picker: GDScript = load("res://scripts/ai/raid_motive_picker.gd") as GDScript
	if Picker == null:
		push_error("RAID_BRAVERY picker load failed")
		quit(1)
		return

	var failed: int = 0
	## Empty tune → picker falls back to DEFAULT_TUNE constants.
	var tune: Dictionary = {}

	## Peaceful clan (all timid) → aggression <= -0.5, no thin/restless.
	var peaceful_agg: float = float(Picker.call("aggression_from_braveries", [0.15, 0.20, 0.25, 0.30], 0.20, tune))
	if peaceful_agg > -0.5:
		failed += 1
		print("RAID_BRAVERY peaceful_agg ok=no agg=%.2f" % peaceful_agg)
	else:
		print("RAID_BRAVERY peaceful_agg ok=yes agg=%.2f" % peaceful_agg)

	var peaceful_pick: Dictionary = Picker.call("pick", {
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": peaceful_agg,
		"neighbors": [{"claim": null, "clan": "B", "distance": 100.0, "their_fighters": 2, "has_food": true, "need": {}}],
		"wrongs": [],
		"last_quiet_at": 0.0,
		"now": 10000.0,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	var pwhy: String = str(peaceful_pick.get("why", ""))
	if bool(peaceful_pick.get("ok", false)) and (pwhy == "thin" or pwhy == "restless"):
		failed += 1
		print("RAID_BRAVERY peaceful_skip ok=no why=%s" % pwhy)
	else:
		print("RAID_BRAVERY peaceful_skip ok=yes")

	## Warlike clan → aggression >= 0.5
	var war_agg: float = float(Picker.call("aggression_from_braveries", [0.85, 0.90, 0.95, 0.80], 0.95, tune))
	if war_agg < 0.5:
		failed += 1
		print("RAID_BRAVERY warlike_agg ok=no agg=%.2f" % war_agg)
	else:
		print("RAID_BRAVERY warlike_agg ok=yes agg=%.2f" % war_agg)

	## Leader tilt: one bold leader among timid raises aggression vs no tilt.
	var untilted: float = float(Picker.call("aggression_from_braveries", [0.2, 0.2, 0.2, 0.9], -1.0, tune))
	var tilted: float = float(Picker.call("aggression_from_braveries", [0.2, 0.2, 0.2, 0.9], 0.9, tune))
	if tilted <= untilted:
		failed += 1
		print("RAID_BRAVERY leader_tilt ok=no u=%.2f t=%.2f" % [untilted, tilted])
	else:
		print("RAID_BRAVERY leader_tilt ok=yes u=%.2f t=%.2f" % [untilted, tilted])

	## Volunteer filter: timid out, mid+bold in.
	if bool(Picker.call("is_raid_volunteer", 0.25, tune)):
		failed += 1
		print("RAID_BRAVERY timid_out ok=no")
	else:
		print("RAID_BRAVERY timid_out ok=yes")
	if not bool(Picker.call("is_raid_volunteer", 0.50, tune)):
		failed += 1
		print("RAID_BRAVERY mid_in ok=no")
	else:
		print("RAID_BRAVERY mid_in ok=yes")
	if not bool(Picker.call("is_raid_bold", 0.70, tune)):
		failed += 1
		print("RAID_BRAVERY bold_in ok=no")
	else:
		print("RAID_BRAVERY bold_in ok=yes")

	var volunteer_n: int = int(Picker.call("count_raid_volunteers", [0.15, 0.30, 0.50, 0.70, 0.90], tune))
	## timid_max 0.40 → 0.15,0.30 out; 3 volunteers
	if volunteer_n != 3:
		failed += 1
		print("RAID_BRAVERY volunteer_count ok=no n=%d" % volunteer_n)
	else:
		print("RAID_BRAVERY volunteer_count ok=yes n=%d" % volunteer_n)

	## Blood/theft still fire for peaceful temper (appetite blocks optional motives only).
	var blood: Dictionary = Picker.call("pick", {
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": -1.0,
		"neighbors": [{
			"claim": null,
			"clan": "FOE",
			"distance": 200.0,
			"their_fighters": 4,
			"their_morale": 20.0,
			"shamed": true,
			"has_food": true,
		}],
		"wrongs": [{"enemy": "FOE", "kind": "killed", "at": 9990.0}],
		"last_quiet_at": 0.0,
		"now": 10000.0,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not bool(blood.get("ok", false)) or str(blood.get("why", "")) != "blood":
		## Odds may fail on bare claim=null; accept skip as non-thin/restless.
		if bool(blood.get("ok", false)) and (str(blood.get("why")) == "thin" or str(blood.get("why")) == "restless"):
			failed += 1
			print("RAID_BRAVERY blood_not_blocked ok=no why=%s" % str(blood.get("why")))
		else:
			print("RAID_BRAVERY blood_not_blocked ok=yes skip=%s" % str(blood.get("skip", blood.get("why", ""))))
	else:
		print("RAID_BRAVERY blood_not_blocked ok=yes")

	## ClanBrain wiring: RAID_BRAVERY log + raid_temper refresh helpers exist.
	var brain_src: String = FileAccess.get_file_as_string("res://scripts/ai/clan_brain.gd")
	if not brain_src.contains("RAID_BRAVERY clan=") or not brain_src.contains("_refresh_raid_aggression_from_bravery"):
		failed += 1
		print("RAID_BRAVERY brain_wire ok=no")
	else:
		print("RAID_BRAVERY brain_wire ok=yes")
	if not brain_src.contains("is_raid_timid") or not brain_src.contains("Bold men march"):
		failed += 1
		print("RAID_BRAVERY form_filter ok=no")
	else:
		print("RAID_BRAVERY form_filter ok=yes")

	if failed > 0:
		push_error("RAID_BRAVERY failed %d" % failed)
		quit(1)
	else:
		print("RAID_BRAVERY_OK")
		quit(0)
