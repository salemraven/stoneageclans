extends SceneTree

## Raid motive + goal rules, no world. Run:
## godot --headless --path . --script res://tools/raid_motive_verify.gd

const Picker = preload("res://scripts/ai/raid_motive_picker.gd")
const Feud = preload("res://scripts/ai/clan_feud.gd")

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failed: int = 0
	var tune: Dictionary = Picker.DEFAULT_TUNE.duplicate()
	var now: float = 1000.0

	# Hunger beats restless (food fires while restless would need 3+ pantry days).
	var hungry: Dictionary = Picker.pick({
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 0.5,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "B", "distance": 100.0, "their_fighters": 4, "has_food": true, "has_woman": false, "has_animal": false}],
		"wrongs": [],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not hungry.get("ok") or str(hungry.get("why")) != Picker.WHY_FOOD:
		failed += 1
		print("RAID_MOTIVE hungry ok=no why=%s" % str(hungry.get("why", "?")))
	else:
		print("RAID_MOTIVE hungry ok=yes")

	# Suicide-size grudge still fails the odds gate (feud cannot force it).
	var blood: Dictionary = Picker.pick({
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "BIG", "distance": 100.0, "their_fighters": 20, "need": {}}],
		"wrongs": [{"enemy": "BIG", "kind": Picker.KIND_KILLED, "at": now - 10.0}],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if blood.get("ok") and str(blood.get("why")) == Picker.WHY_BLOOD:
		failed += 1
		print("RAID_MOTIVE blood_vs_big ok=no")
	else:
		print("RAID_MOTIVE blood_vs_big ok=yes")
	if blood.get("ok") or str(blood.get("skip", "")) != "bad_odds":
		failed += 1
		print("RAID_MOTIVE blood_vs_big_skip ok=no skip=%s" % str(blood.get("skip")))
	else:
		print("RAID_MOTIVE blood_vs_big_skip ok=yes")

	# Larger but shamed / empty-of-defenders camp can pass the odds gate for blood.
	var blood_shamed: Dictionary = Picker.pick({
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{
			"claim": null,
			"clan": "BIG",
			"distance": 200.0,
			"their_fighters": 12,
			"their_away": 6,
			"their_morale": 20.0,
			"shamed": true,
			"has_food": false,
		}],
		"wrongs": [{"enemy": "BIG", "kind": Picker.KIND_KILLED, "at": now - 10.0}],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not blood_shamed.get("ok") or str(blood_shamed.get("why")) != Picker.WHY_BLOOD:
		failed += 1
		print("RAID_MOTIVE blood_shamed_big ok=no skip=%s" % str(blood_shamed.get("skip", blood_shamed.get("why", "?"))))
	else:
		print("RAID_MOTIVE blood_shamed_big ok=yes")

	# Far equal-size camp fails distance weight even when raw size matches.
	var far_gate: Dictionary = Picker.evaluate_odds_gate(
		{"living_fighters": 8, "sendable": 6},
		{"clan": "FAR", "distance": 4000.0, "their_fighters": 6, "has_food": true},
		tune,
		false
	)
	if far_gate.get("ok"):
		failed += 1
		print("RAID_MOTIVE far_odds ok=no")
	else:
		print("RAID_MOTIVE far_odds ok=yes")

	# Close call: feud tip can pass where no-feud fails.
	var close_row: Dictionary = {
		"clan": "CLOSE",
		"distance": 400.0,
		"their_fighters": 9,
		"has_food": true,
	}
	var close_ctx: Dictionary = {"living_fighters": 8, "sendable": 6}
	var close_no_feud: Dictionary = Picker.evaluate_odds_gate(close_ctx, close_row, tune, false)
	var close_feud: Dictionary = Picker.evaluate_odds_gate(close_ctx, close_row, tune, true)
	if close_no_feud.get("ok") and not close_feud.get("ok"):
		failed += 1
		print("RAID_MOTIVE feud_tip_order ok=no")
	elif (not close_no_feud.get("ok")) and close_feud.get("ok"):
		print("RAID_MOTIVE feud_tip ok=yes")
	elif close_no_feud.get("ok") and close_feud.get("ok"):
		## Both pass is fine if the base score was already over cutoff; tip still must raise score.
		if float(close_feud.get("score", 0.0)) <= float(close_no_feud.get("score", 0.0)):
			failed += 1
			print("RAID_MOTIVE feud_tip_score ok=no")
		else:
			print("RAID_MOTIVE feud_tip ok=yes")
	else:
		## Both fail: tip did not create a suicide march — still OK if hard.
		if bool(close_no_feud.get("hard", false)):
			print("RAID_MOTIVE feud_tip ok=yes")
		else:
			failed += 1
			print("RAID_MOTIVE feud_tip ok=no both_fail")

	# Peaceful temper skips thin and restless.
	var peaceful: Dictionary = Picker.pick({
		"living_fighters": 8,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": -1.0,
		"neighbors": [{"claim": null, "clan": "B", "distance": 100.0, "their_fighters": 2, "need": {"women": true}}],
		"wrongs": [],
		"last_quiet_at": 0.0,
		"now": now + 10000.0,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if peaceful.get("ok") and (str(peaceful.get("why")) == Picker.WHY_THIN or str(peaceful.get("why")) == Picker.WHY_RESTLESS):
		failed += 1
		print("RAID_MOTIVE peaceful ok=no why=%s" % str(peaceful.get("why")))
	else:
		print("RAID_MOTIVE peaceful ok=yes")

	# Sheltered woman not raidable until building is gone.
	var woman := Node.new()
	woman.set_meta("assigned_building", Node.new())
	if Picker.prize_raidable(woman, true, true):
		failed += 1
		print("RAID_MOTIVE sheltered ok=no")
	else:
		print("RAID_MOTIVE sheltered ok=yes")
	if not Picker.prize_raidable(woman, true, false):
		failed += 1
		print("RAID_MOTIVE loose_after_hut ok=no")
	else:
		print("RAID_MOTIVE loose_after_hut ok=yes")
	woman.free()

	# Two kills complete weaken.
	if not Picker.is_weaken_goal_done(2, tune):
		failed += 1
		print("RAID_MOTIVE weaken_two ok=no")
	else:
		print("RAID_MOTIVE weaken_two ok=yes")
	if Picker.is_weaken_goal_done(1, tune):
		failed += 1
		print("RAID_MOTIVE weaken_one ok=no")
	else:
		print("RAID_MOTIVE weaken_one ok=yes")

	# Bag not full and store has food => food goal not done (legacy 2-arg helper removed; use 3-arg).
	if Picker.is_food_goal_done(true, false, true):
		failed += 1
		print("RAID_MOTIVE food_partial ok=no")
	else:
		print("RAID_MOTIVE food_partial ok=yes")
	if Picker.is_food_goal_done(false, false, true):
		failed += 1
		print("RAID_MOTIVE food_before_arrive ok=no")
	else:
		print("RAID_MOTIVE food_before_arrive ok=yes")

	if Picker.skip_signature("cooldown", "sec=30") != Picker.skip_signature("cooldown", "sec=25"):
		failed += 1
		print("RAID_MOTIVE cooldown_sig ok=no")
	else:
		print("RAID_MOTIVE cooldown_sig ok=yes")
	if not Picker.skip_signature("short_handed", "free=1") == "short_handed|free=1":
		failed += 1
		print("RAID_MOTIVE other_sig ok=no")
	else:
		print("RAID_MOTIVE other_sig ok=yes")

	if not Picker.cooldown_blocks(100.0, 50.0, 60.0):
		failed += 1
		print("RAID_MOTIVE cooldown_10s ok=no")
	else:
		print("RAID_MOTIVE cooldown_10s ok=yes")
	if Picker.cooldown_blocks(120.0, 50.0, 60.0):
		failed += 1
		print("RAID_MOTIVE cooldown_61s ok=no")
	else:
		print("RAID_MOTIVE cooldown_61s ok=yes")

	var theft: Dictionary = Picker.pick({
		"living_fighters": 8,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "V", "distance": 100.0, "their_fighters": 4, "has_woman": true, "has_animal": false, "has_food": true}],
		"wrongs": [{"enemy": "V", "kind": Picker.KIND_STOLE, "at": now - 10.0, "stole_goal": Picker.GOAL_TAKE_WOMEN}],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not theft.get("ok") or str(theft.get("why")) != Picker.WHY_THEFT:
		failed += 1
		print("RAID_MOTIVE theft ok=no")
	else:
		print("RAID_MOTIVE theft ok=yes")

	var theft_no_prize: Dictionary = Picker.pick({
		"living_fighters": 8,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "V", "distance": 100.0, "their_fighters": 4, "has_woman": false, "has_animal": false, "has_food": true}],
		"wrongs": [{"enemy": "V", "kind": Picker.KIND_STOLE, "at": now - 10.0, "stole_goal": Picker.GOAL_TAKE_WOMEN}],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if str(theft_no_prize.get("skip", "")) != "no_prize":
		failed += 1
		print("RAID_MOTIVE theft_no_prize ok=no skip=%s" % str(theft_no_prize.get("skip")))
	else:
		print("RAID_MOTIVE theft_no_prize ok=yes")

	var hungry_no_food: Dictionary = Picker.pick({
		"living_fighters": 8,
		"food_days": 0.5,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "B", "distance": 100.0, "their_fighters": 4, "has_food": false, "has_woman": false, "has_animal": false}],
		"wrongs": [],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if str(hungry_no_food.get("skip", "")) != "no_prize":
		failed += 1
		print("RAID_MOTIVE hungry_no_food ok=no")
	else:
		print("RAID_MOTIVE hungry_no_food ok=yes")

	var thin_anim: Dictionary = Picker.pick({
		"living_fighters": 8,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"our_need": "women",
		"neighbors": [{"claim": null, "clan": "B", "distance": 100.0, "their_fighters": 2, "has_woman": false, "has_animal": true, "has_food": false}],
		"wrongs": [],
		"last_quiet_at": 0.0,
		"now": now + 10000.0,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not thin_anim.get("ok") or str(thin_anim.get("goal")) != Picker.GOAL_TAKE_ANIMALS:
		failed += 1
		print("RAID_MOTIVE thin_fallback ok=no goal=%s" % str(thin_anim.get("goal")))
	else:
		print("RAID_MOTIVE thin_fallback ok=yes")

	# Empty enemy wrong does not pick theft (grudge filter).
	var wrong_empty: Dictionary = Picker.pick({
		"living_fighters": 8,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "V", "distance": 100.0, "their_fighters": 4, "has_woman": true, "has_food": true}],
		"wrongs": [{"enemy": "", "kind": Picker.KIND_STOLE, "at": now - 10.0}],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if wrong_empty.get("ok") and str(wrong_empty.get("why")) == Picker.WHY_THEFT:
		failed += 1
		print("RAID_MOTIVE empty_wrong ok=no")
	else:
		print("RAID_MOTIVE empty_wrong ok=yes")

	# Capture prize state machine
	var pen_one_joined: Dictionary = Picker.evaluate_capture_prizes([
		{"state": "pending"}, {"state": "joined"},
	])
	if pen_one_joined.get("done") or pen_one_joined.get("failed"):
		failed += 1
		print("RAID_MOTIVE pen_partial ok=no")
	else:
		print("RAID_MOTIVE pen_partial ok=yes")
	var pen_done: Dictionary = Picker.evaluate_capture_prizes([
		{"state": "joined"}, {"state": "joined"},
	])
	if not pen_done.get("done", false):
		failed += 1
		print("RAID_MOTIVE pen_two ok=no")
	else:
		print("RAID_MOTIVE pen_two ok=yes")
	var pen_fail: Dictionary = Picker.evaluate_capture_prizes([{"state": "lost"}, {"state": "lost"}])
	if not pen_fail.get("failed", false) or pen_fail.get("done", false):
		failed += 1
		print("RAID_MOTIVE pen_fail ok=no")
	else:
		print("RAID_MOTIVE pen_fail ok=yes")
	if not Picker.prize_follow_lost(true, false) or Picker.prize_follow_lost(true, true):
		failed += 1
		print("RAID_MOTIVE prize_follow_lost ok=no")
	else:
		print("RAID_MOTIVE prize_follow_lost ok=yes")

	if Picker.is_food_goal_done(false, true, false):
		failed += 1
		print("RAID_MOTIVE food_all_full_before_arrive ok=no")
	else:
		print("RAID_MOTIVE food_all_full_before_arrive ok=yes")
	if not Picker.is_food_goal_done(true, true, true):
		failed += 1
		print("RAID_MOTIVE food_all_full_after ok=no")
	else:
		print("RAID_MOTIVE food_all_full_after ok=yes")

	var brain_src: String = FileAccess.get_file_as_string("res://scripts/ai/clan_brain.gd")
	if brain_src.contains("_try_raid_herd_loose_prizes") and brain_src.split("set(\"is_herded\"").size() > 1:
		var herd_fn_start: int = brain_src.find("func _try_raid_herd_loose_prizes")
		if herd_fn_start >= 0:
			var chunk: String = brain_src.substr(herd_fn_start, 800)
			if chunk.contains("set(\"is_herded\""):
				failed += 1
				print("RAID_MOTIVE no_direct_herd ok=no")
			else:
				print("RAID_MOTIVE no_direct_herd ok=yes")
		else:
			print("RAID_MOTIVE no_direct_herd ok=yes")
	else:
		print("RAID_MOTIVE no_direct_herd ok=yes")

	# --- Feud / grudges until answered (step 2) ---
	# Old timer must NOT clear blood (grudge from hours ago still marches).
	var old_blood: Dictionary = Picker.pick({
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [{"claim": null, "clan": "OLD", "distance": 100.0, "their_fighters": 4}],
		"wrongs": [{"enemy": "OLD", "kind": Picker.KIND_KILLED, "at": now - 99999.0}],
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not old_blood.get("ok") or str(old_blood.get("why")) != Picker.WHY_BLOOD:
		failed += 1
		print("RAID_MOTIVE blood_no_timer ok=no")
	else:
		print("RAID_MOTIVE blood_no_timer ok=yes")

	# Worst open score among beatable bloods (not most-recent wrong).
	var feud_lines: Dictionary = {}
	feud_lines = Feud.open_blood(feud_lines, "MILD", 100.0)
	feud_lines = Feud.record_death_pair(feud_lines, "MILD", "a", "b", 100.0, false)
	feud_lines = Feud.open_blood(feud_lines, "WORST", 200.0)
	feud_lines = Feud.record_death_pair(feud_lines, "WORST", "c", "d", 200.0, false)
	feud_lines = Feud.record_death_pair(feud_lines, "WORST", "e", "f", 210.0, false)
	feud_lines = Feud.record_death_pair(feud_lines, "WORST", "g", "h", 220.0, false)
	## WORST score = 3, MILD = 1
	if Feud.score(Feud.get_line(feud_lines, "WORST")) <= Feud.score(Feud.get_line(feud_lines, "MILD")):
		failed += 1
		print("RAID_MOTIVE feud_score ok=no")
	else:
		print("RAID_MOTIVE feud_score ok=yes")
	if Feud.stamped_rival(feud_lines) != "WORST":
		failed += 1
		print("RAID_MOTIVE stamped ok=no rival=%s" % Feud.stamped_rival(feud_lines))
	else:
		print("RAID_MOTIVE stamped ok=yes")

	var worst_pick: Dictionary = Picker.pick({
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [
			{"claim": null, "clan": "MILD", "distance": 50.0, "their_fighters": 3},
			{"claim": null, "clan": "WORST", "distance": 80.0, "their_fighters": 4},
		],
		"feud_lines": feud_lines,
		"stamped_rival": "WORST",
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not worst_pick.get("ok") or str(worst_pick.get("target_clan")) != "WORST":
		failed += 1
		print("RAID_MOTIVE worst_blood ok=no clan=%s" % str(worst_pick.get("target_clan", "?")))
	else:
		print("RAID_MOTIVE worst_blood ok=yes")

	# Stamped rival fails odds → march a different beatable blood, not suicide.
	var skip_stamp: Dictionary = Picker.pick({
		"living_fighters": 8,
		"sendable": 6,
		"food_days": 5.0,
		"morale": 80.0,
		"temper": 0.0,
		"neighbors": [
			{"claim": null, "clan": "MILD", "distance": 50.0, "their_fighters": 3},
			{"claim": null, "clan": "WORST", "distance": 80.0, "their_fighters": 40},
		],
		"feud_lines": feud_lines,
		"stamped_rival": "WORST",
		"last_quiet_at": 0.0,
		"now": now,
		"tune": tune,
		"alert": false,
		"hunting": false,
		"cooldown_ok": true,
		"trade_blocked": false,
	})
	if not skip_stamp.get("ok") or str(skip_stamp.get("target_clan")) != "MILD":
		failed += 1
		print("RAID_MOTIVE skip_stamp_suicide ok=no clan=%s" % str(skip_stamp.get("target_clan", skip_stamp.get("skip", "?"))))
	else:
		print("RAID_MOTIVE skip_stamp_suicide ok=yes")

	# Answer oldest blood (not the stamped one if older differs).
	var ans_lines: Dictionary = {}
	ans_lines = Feud.open_blood(ans_lines, "OLD", 10.0)
	ans_lines = Feud.open_blood(ans_lines, "NEW", 90.0)
	ans_lines = Feud.record_death_pair(ans_lines, "NEW", "x", "y", 90.0, false)
	ans_lines = Feud.record_death_pair(ans_lines, "NEW", "x2", "y2", 91.0, false)
	var answered: Dictionary = Feud.answer_oldest_blood(ans_lines)
	if not bool(answered.get("answered")) or str(answered.get("clan")) != "OLD":
		failed += 1
		print("RAID_MOTIVE answer_oldest ok=no clan=%s" % str(answered.get("clan")))
	else:
		print("RAID_MOTIVE answer_oldest ok=yes")
	if bool(Feud.get_line(answered.get("lines", {}), "OLD").get("blood_open", true)):
		failed += 1
		print("RAID_MOTIVE answer_cleared ok=no")
	else:
		print("RAID_MOTIVE answer_cleared ok=yes")

	# Death pairs keep last 3; counts stay.
	var pair_lines: Dictionary = {}
	for i in range(5):
		pair_lines = Feud.record_death_pair(pair_lines, "R", "v%d" % i, "k%d" % i, float(i), false)
	var pairs: Array = Feud.get_line(pair_lines, "R").get("death_pairs", [])
	if pairs.size() != 3 or int(Feud.get_line(pair_lines, "R").get("kills_by_them", 0)) != 5:
		failed += 1
		print("RAID_MOTIVE death_pairs ok=no n=%d kills=%d" % [
			pairs.size(), int(Feud.get_line(pair_lines, "R").get("kills_by_them", 0))
		])
	else:
		print("RAID_MOTIVE death_pairs ok=yes")

	if failed > 0:
		push_error("RAID_MOTIVE failed %d" % failed)
		quit(1)
	else:
		print("RAID_MOTIVE_OK")
		quit(0)
