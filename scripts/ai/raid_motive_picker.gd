extends RefCounted
class_name RaidMotivePicker

## Pure raid motive + goal selection (no scene). See bible/raid.md § Next raid.

const ClanFeudScript = preload("res://scripts/ai/clan_feud.gd")

const WHY_BLOOD := "blood"
const WHY_THEFT := "theft"
const WHY_FOOD := "food"
const WHY_THIN := "thin"
const WHY_RESTLESS := "restless"

const GOAL_FOOD := "food"
const GOAL_TAKE_WOMEN := "take_women"
const GOAL_TAKE_ANIMALS := "take_animals"
const GOAL_WEAKEN := "weaken"

const KIND_KILLED := "killed"
const KIND_STOLE := "stole"

const DEFAULT_TUNE := {
	"raid_hunger_days": 1.0,
	## Retired for pressure expiry (grudges stay until answered). Kept so old snapshots don't break.
	"raid_grudge_sec": 600.0,
	"raid_feud_shame_morale": -15.0,
	"raid_feud_embolden_morale": 10.0,
	"raid_restless_quiet_sec": 300.0,
	"raid_restless_quiet_warlike_sec": 120.0,
	"raid_restless_morale": 70.0,
	"raid_restless_morale_warlike": 50.0,
	"raid_restless_pantry_days": 3.0,
	"raid_thin_morale_min": 50.0,
	"raid_thin_enemy_max_fraction": 0.5,
	"raid_motive_min_morale": 30.0,
	"raid_take_women_count": 1,
	"raid_weaken_kills": 2,
	## Odds gate (bible/raid.md). Cutoffs are playtest knobs, not locked numbers.
	"raid_odds_min_score": 0.45,
	"raid_odds_win_weight": 0.55,
	"raid_odds_distance_weight": 0.30,
	"raid_odds_opportunity_weight": 0.15,
	"raid_odds_far_px": 2500.0,
	"raid_odds_win_hard_min": 0.55,
	"raid_odds_win_full_ratio": 1.5,
	"raid_odds_feud_tip": 0.12,
	"raid_odds_shame_meet_factor": 0.65,
	"raid_odds_low_morale": 30.0,
	## Bravery → clan aggression + who marches (locks §4). Playtest knobs.
	"raid_bravery_bold_min": 0.55,
	"raid_bravery_timid_max": 0.40,
	"raid_bravery_leader_weight": 2.0,
}


static func tune_value(tune: Dictionary, key: String) -> Variant:
	if tune.has(key):
		return tune[key]
	return DEFAULT_TUNE.get(key, 0)


static func skip_signature(reason: String, detail: String) -> String:
	if reason == "cooldown":
		return reason
	return reason + "|" + detail


static func cooldown_blocks(now: float, last_raid_end: float, cooldown_sec: float) -> bool:
	return now - last_raid_end < cooldown_sec


static func pick(ctx: Dictionary) -> Dictionary:
	## Returns {ok:true, why, goal, target} or {ok:false, skip, detail}.
	var living: int = int(ctx.get("living_fighters", 0))
	if living < 6:
		return {"ok": false, "skip": "too_few", "detail": "living=%d need=6" % living}
	if bool(ctx.get("alert", false)):
		return {"ok": false, "skip": "alert", "detail": str(ctx.get("alert_detail", ""))}
	if bool(ctx.get("hunting", false)):
		return {"ok": false, "skip": "hunting", "detail": ""}
	if not bool(ctx.get("cooldown_ok", true)):
		return {"ok": false, "skip": "cooldown", "detail": ""}
	if bool(ctx.get("trade_blocked", false)):
		return {"ok": false, "skip": "trade", "detail": ""}

	var neighbors: Array = ctx.get("neighbors", []) as Array
	if neighbors.is_empty():
		return {"ok": false, "skip": "no_target", "detail": "neighbors=0"}

	var tune: Dictionary = ctx.get("tune", {}) as Dictionary
	var morale: float = float(ctx.get("morale", 50.0))
	var motive_min: float = float(tune_value(tune, "raid_motive_min_morale"))
	var temper: float = float(ctx.get("temper", 0.0))
	var now: float = float(ctx.get("now", 0.0))
	var food_days: float = float(ctx.get("food_days", 99.0))
	var feud_lines: Dictionary = _feud_lines_from_ctx(ctx)
	var last_quiet: float = float(ctx.get("last_quiet_at", 0.0))
	var stamped: String = str(ctx.get("stamped_rival", ""))
	if stamped == "":
		stamped = ClanFeudScript.stamped_rival(feud_lines)

	## Odds gate replaces the blunt "never larger" skip. Bigger camps can pass when weak /
	## shamed / short of home defenders; long marches and suicide fights still fail.
	## Open blood/theft (or stamped rival) tips close calls only.
	var legal: Array = []
	var any_hard_fail: bool = false
	for n in neighbors:
		if n is not Dictionary:
			continue
		var clan_id: String = str(n.get("clan", ""))
		var feud_tip: bool = ClanFeudScript.neighbor_has_open_wrong(feud_lines, clan_id) or clan_id == stamped
		var gate: Dictionary = evaluate_odds_gate(ctx, n, tune, feud_tip)
		if bool(gate.get("ok", false)):
			legal.append(n)
		elif bool(gate.get("hard", false)):
			any_hard_fail = true

	if legal.is_empty():
		var detail: String = "living=%d" % living
		if any_hard_fail:
			detail += " hard"
		return {"ok": false, "skip": "bad_odds", "detail": detail}

	# 1 blood — worst open score among beatable neighbors (not timer; not most-recent wrong)
	if morale >= motive_min:
		var blood: Dictionary = _pick_blood_target(ctx, feud_lines, neighbors, tune)
		if blood.get("ok", false):
			return {
				"ok": true,
				"why": WHY_BLOOD,
				"goal": GOAL_WEAKEN,
				"target": blood.get("target"),
				"target_clan": blood.get("target_clan", ""),
			}

	# 2 theft — open until answered; no timer expiry
	if morale >= motive_min:
		var theft: Dictionary = _pick_theft_target(ctx, feud_lines, neighbors, tune)
		if theft.get("ok", false):
			var g: String = str(theft.get("goal", GOAL_TAKE_WOMEN))
			var trow: Dictionary = _neighbor_row_for_clan(neighbors, str(theft.get("target_clan", "")))
			if not _neighbor_has_goal_prize(trow, g):
				return {"ok": false, "skip": "no_prize", "detail": "theft goal=%s" % g}
			return {
				"ok": true,
				"why": WHY_THEFT,
				"goal": g,
				"target": theft.get("target"),
				"target_clan": theft.get("target_clan", ""),
			}

	# 3 food
	if morale >= motive_min:
		var hunger: float = float(tune_value(tune, "raid_hunger_days"))
		if food_days < hunger:
			var food_n: Dictionary = _closest_with_prize(legal, GOAL_FOOD)
			if food_n.is_empty():
				return {"ok": false, "skip": "no_prize", "detail": "food"}
			return {
				"ok": true,
				"why": WHY_FOOD,
				"goal": GOAL_FOOD,
				"target": food_n.get("claim"),
				"target_clan": str(food_n.get("clan", "")),
			}

	# 4 thin (optional by temper)
	if morale >= float(tune_value(tune, "raid_thin_morale_min")) and not _temper_peaceful(temper):
		var our_need: String = str(ctx.get("our_need", "food"))
		var thin_hit: Dictionary = _pick_thin_target(legal, living, tune, our_need)
		if thin_hit.get("ok", false):
			return {
				"ok": true,
				"why": WHY_THIN,
				"goal": thin_hit.get("goal", GOAL_FOOD),
				"target": thin_hit.get("target"),
				"target_clan": thin_hit.get("target_clan", ""),
			}
		if bool(thin_hit.get("had_thin_neighbor", false)) and str(thin_hit.get("goal", "")) == "":
			return {"ok": false, "skip": "no_prize", "detail": "thin need=%s" % our_need}

	# 5 restless
	if not _temper_peaceful(temper):
		var restless: Dictionary = _restless_ok(food_days, morale, temper, last_quiet, now, tune)
		if restless.get("ok", false):
			var closest_r: Dictionary = _closest_legal(legal)
			if not closest_r.is_empty():
				return {
					"ok": true,
					"why": WHY_RESTLESS,
					"goal": GOAL_WEAKEN,
					"target": closest_r.get("claim"),
					"target_clan": str(closest_r.get("clan", "")),
				}

	return {"ok": false, "skip": "no_motive", "detail": ""}


## Odds gate: winnability, distance, opportunity. Feud tips close calls only.
## Returns {ok, score, hard, detail, win_ratio}.
static func evaluate_odds_gate(
	ctx: Dictionary,
	neighbor: Dictionary,
	tune: Dictionary = {},
	feud_tip: bool = false
) -> Dictionary:
	if neighbor.is_empty():
		return {"ok": false, "hard": true, "score": 0.0, "detail": "empty", "win_ratio": 0.0}

	var living: int = int(ctx.get("living_fighters", 0))
	var sendable: int = int(ctx.get("sendable", living))
	if sendable <= 0:
		sendable = living
	var meet: float = expected_defenders(neighbor, tune)
	var win_ratio: float = float(sendable) / maxf(1.0, meet)
	var hard_min: float = float(tune_value(tune, "raid_odds_win_hard_min"))
	## Hard no: feud cannot force a suicide march.
	if win_ratio < hard_min:
		return {
			"ok": false,
			"hard": true,
			"score": 0.0,
			"detail": "win=%.2f<%.2f" % [win_ratio, hard_min],
			"win_ratio": win_ratio,
		}

	var win_full: float = maxf(float(tune_value(tune, "raid_odds_win_full_ratio")), 0.01)
	var win_score: float = clampf(win_ratio / win_full, 0.0, 1.0)
	var far_px: float = maxf(float(tune_value(tune, "raid_odds_far_px")), 1.0)
	var distance: float = float(neighbor.get("distance", 0.0))
	var dist_score: float = clampf(1.0 - (distance / far_px), 0.0, 1.0)
	var opp_score: float = _opportunity_score(neighbor, sendable, meet, tune)

	var w_win: float = float(tune_value(tune, "raid_odds_win_weight"))
	var w_dist: float = float(tune_value(tune, "raid_odds_distance_weight"))
	var w_opp: float = float(tune_value(tune, "raid_odds_opportunity_weight"))
	var w_sum: float = maxf(w_win + w_dist + w_opp, 0.01)
	var score: float = (w_win * win_score + w_dist * dist_score + w_opp * opp_score) / w_sum

	## Close call: beatable but not clearly stronger — feud may tip.
	var close_call: bool = win_ratio < 1.0
	if feud_tip and close_call:
		score += float(tune_value(tune, "raid_odds_feud_tip"))

	var cutoff: float = float(tune_value(tune, "raid_odds_min_score"))
	if score >= cutoff:
		return {
			"ok": true,
			"hard": false,
			"score": score,
			"detail": "score=%.2f win=%.2f dist=%.0f" % [score, win_ratio, distance],
			"win_ratio": win_ratio,
		}
	return {
		"ok": false,
		"hard": false,
		"score": score,
		"detail": "score=%.2f<%.2f win=%.2f" % [score, cutoff, win_ratio],
		"win_ratio": win_ratio,
	}


static func expected_defenders(neighbor: Dictionary, tune: Dictionary = {}) -> float:
	var their: float = float(neighbor.get("their_fighters", 999))
	var away: float = maxf(float(neighbor.get("their_away", 0)), 0.0)
	var meet: float = maxf(0.0, their - away)
	var their_morale: float = float(neighbor.get("their_morale", 50.0))
	var shamed: bool = bool(neighbor.get("shamed", false))
	var low_morale: float = float(tune_value(tune, "raid_odds_low_morale"))
	if shamed or their_morale < low_morale:
		meet *= float(tune_value(tune, "raid_odds_shame_meet_factor"))
	return meet


static func _opportunity_score(
	neighbor: Dictionary,
	sendable: int,
	meet: float,
	tune: Dictionary
) -> float:
	var opp: float = 0.0
	if (
		bool(neighbor.get("has_food", false))
		or bool(neighbor.get("has_woman", false))
		or bool(neighbor.get("has_animal", false))
	):
		opp += 0.35
	if meet < float(sendable):
		opp += 0.35
	var their_morale: float = float(neighbor.get("their_morale", 50.0))
	var low_morale: float = float(tune_value(tune, "raid_odds_low_morale"))
	if bool(neighbor.get("shamed", false)) or their_morale < low_morale:
		opp += 0.2
	if float(neighbor.get("their_away", 0)) > 0.0:
		opp += 0.1
	return clampf(opp, 0.0, 1.0)


static func _feud_lines_from_ctx(ctx: Dictionary) -> Dictionary:
	var raw: Variant = ctx.get("feud_lines", {})
	if raw is Dictionary and not (raw as Dictionary).is_empty():
		return raw
	## Soft migrate: old wrongs arrays (no timer) → temporary feud lines for this pick.
	var wrongs: Array = ctx.get("wrongs", []) as Array
	if wrongs.is_empty():
		return {}
	var lines: Dictionary = {}
	for w in wrongs:
		if w is not Dictionary:
			continue
		var enemy: String = str(w.get("enemy", ""))
		if enemy == "":
			continue
		var kind: String = str(w.get("kind", ""))
		var at: float = float(w.get("at", 0.0))
		if kind == KIND_KILLED:
			lines = ClanFeudScript.open_blood(lines, enemy, at)
		elif kind == KIND_STOLE:
			var goal: String = str(w.get("stole_goal", w.get("goal", GOAL_TAKE_WOMEN)))
			lines = ClanFeudScript.open_theft(lines, enemy, at, goal)
	return lines


static func _temper_peaceful(temper: float) -> bool:
	return temper <= -0.5


static func _temper_warlike(temper: float) -> bool:
	return temper >= 0.5


## Map mean Bravery (0–1) → aggression temper (-1 peaceful … +1 warlike).
static func bravery_to_aggression(avg_bravery: float) -> float:
	return clampf((avg_bravery - 0.5) * 2.0, -1.0, 1.0)


## Clan raid appetite from fighter Bravery cores, tilted by the leader (locks §4).
## `leader_bravery` < 0 means no extra leader tilt (leader already in `values` or unknown).
static func aggression_from_braveries(values: Array, leader_bravery: float = -1.0, tune: Dictionary = {}) -> float:
	if values.is_empty():
		return 0.0
	var leader_w: float = maxf(1.0, float(tune_value(tune, "raid_bravery_leader_weight")))
	var sum: float = 0.0
	var wsum: float = 0.0
	for v in values:
		sum += clampf(float(v), 0.0, 1.0)
		wsum += 1.0
	if leader_bravery >= 0.0:
		## Leader already counted once in values; add (weight-1) more.
		sum += clampf(leader_bravery, 0.0, 1.0) * (leader_w - 1.0)
		wsum += leader_w - 1.0
	return bravery_to_aggression(sum / maxf(wsum, 1.0))


static func is_raid_bold(bravery: float, tune: Dictionary = {}) -> bool:
	return bravery >= float(tune_value(tune, "raid_bravery_bold_min"))


static func is_raid_timid(bravery: float, tune: Dictionary = {}) -> bool:
	return bravery <= float(tune_value(tune, "raid_bravery_timid_max"))


## Timid stay home; mid + bold may march.
static func is_raid_volunteer(bravery: float, tune: Dictionary = {}) -> bool:
	return not is_raid_timid(bravery, tune)


static func count_raid_volunteers(braveries: Array, tune: Dictionary = {}) -> int:
	var n: int = 0
	for v in braveries:
		if is_raid_volunteer(float(v), tune):
			n += 1
	return n


static func _pick_blood_target(
	ctx: Dictionary,
	feud_lines: Dictionary,
	neighbors: Array,
	tune: Dictionary
) -> Dictionary:
	## March the worst open score among neighbors that pass the odds gate.
	## If the stamped rival fails the gate, skip them — do not suicide.
	var beatable: Array = []
	for n in neighbors:
		if n is not Dictionary:
			continue
		var clan: String = str(n.get("clan", ""))
		var line: Dictionary = ClanFeudScript.get_line(feud_lines, clan)
		if not bool(line.get("blood_open", false)):
			continue
		var gate: Dictionary = evaluate_odds_gate(ctx, n, tune, true)
		if bool(gate.get("ok", false)):
			beatable.append(clan)
	var chosen: String = ClanFeudScript.pick_worst_beatable_blood(feud_lines, beatable)
	if chosen == "":
		return {"ok": false}
	var row: Dictionary = _neighbor_row_for_clan(neighbors, chosen)
	if row.is_empty():
		return {"ok": false}
	return {"ok": true, "target": row.get("claim"), "target_clan": chosen, "goal": GOAL_WEAKEN}


static func _pick_theft_target(
	ctx: Dictionary,
	feud_lines: Dictionary,
	neighbors: Array,
	tune: Dictionary
) -> Dictionary:
	## Prefer stamped rival if they hold an open theft; else oldest open theft that passes odds.
	var stamped: String = str(ctx.get("stamped_rival", ""))
	if stamped == "":
		stamped = ClanFeudScript.stamped_rival(feud_lines)
	var candidates: Array = ClanFeudScript.open_theft_clans(feud_lines)
	if candidates.is_empty():
		return {"ok": false}
	## Prefer stamped rival, then oldest open theft.
	var ordered: Array = []
	if stamped != "" and candidates.has(stamped):
		ordered.append(stamped)
	var rest: Array = []
	for clan_key in candidates:
		var clan: String = str(clan_key)
		if clan == stamped:
			continue
		rest.append(clan)
	## Oldest theft_at first among the rest.
	while not rest.is_empty():
		var oldest_i: int = 0
		var oldest_at: float = float(
			ClanFeudScript.get_line(feud_lines, str(rest[0])).get("theft_at", 0.0)
		)
		for i in range(1, rest.size()):
			var at_i: float = float(
				ClanFeudScript.get_line(feud_lines, str(rest[i])).get("theft_at", 0.0)
			)
			if at_i < oldest_at:
				oldest_at = at_i
				oldest_i = i
		ordered.append(str(rest[oldest_i]))
		rest.remove_at(oldest_i)
	for clan_key in ordered:
		var clan: String = str(clan_key)
		var row: Dictionary = _neighbor_row_for_clan(neighbors, clan)
		if row.is_empty():
			continue
		var gate: Dictionary = evaluate_odds_gate(ctx, row, tune, true)
		if not bool(gate.get("ok", false)):
			continue
		var line: Dictionary = ClanFeudScript.get_line(feud_lines, clan)
		var goal: String = str(line.get("theft_goal", GOAL_TAKE_WOMEN))
		return {"ok": true, "target": row.get("claim"), "target_clan": clan, "goal": goal}
	return {"ok": false}


static func _closest_legal(legal: Array) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	for n in legal:
		if n is not Dictionary:
			continue
		var d: float = float(n.get("distance", INF))
		if d < best_d:
			best_d = d
			best = n
	return best


static func _neighbor_row_for_clan(neighbors: Array, clan: String) -> Dictionary:
	for n in neighbors:
		if n is Dictionary and str(n.get("clan", "")) == clan:
			return n
	return {}


static func _neighbor_has_goal_prize(row: Dictionary, goal: String) -> bool:
	if row is not Dictionary:
		return false
	match goal:
		GOAL_TAKE_WOMEN:
			return bool(row.get("has_woman", false))
		GOAL_TAKE_ANIMALS:
			return bool(row.get("has_animal", false))
		GOAL_FOOD:
			return bool(row.get("has_food", false))
		_:
			return true


static func _closest_with_prize(legal: Array, goal: String) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	for n in legal:
		if n is not Dictionary:
			continue
		if not _neighbor_has_goal_prize(n, goal):
			continue
		var d: float = float(n.get("distance", INF))
		if d < best_d:
			best_d = d
			best = n
	return best


static func _pick_thin_target(legal: Array, living: int, tune: Dictionary, our_need: String) -> Dictionary:
	var frac: float = float(tune_value(tune, "raid_thin_enemy_max_fraction"))
	var best: Dictionary = {}
	var best_their: int = 999
	var had_thin: bool = false
	for n in legal:
		if n is not Dictionary:
			continue
		var their: int = int(n.get("their_fighters", 999))
		if float(their) > float(living) * frac:
			continue
		had_thin = true
		var goal: String = resolve_thin_goal_for_need(n, our_need)
		if goal == "":
			continue
		if their < best_their:
			best_their = their
			best = n
	if best.is_empty():
		return {"ok": false, "had_thin_neighbor": had_thin, "goal": ""}
	var goal_best: String = resolve_thin_goal_for_need(best, our_need)
	if goal_best == "":
		return {"ok": false, "had_thin_neighbor": had_thin, "goal": ""}
	return {
		"ok": true,
		"target": best.get("claim"),
		"target_clan": str(best.get("clan", "")),
		"goal": goal_best,
		"had_thin_neighbor": had_thin,
	}


static func resolve_thin_goal_for_need(neighbor: Dictionary, our_need: String) -> String:
	match our_need:
		"women":
			if bool(neighbor.get("has_woman", false)):
				return GOAL_TAKE_WOMEN
			if bool(neighbor.get("has_animal", false)):
				return GOAL_TAKE_ANIMALS
			if bool(neighbor.get("has_food", false)):
				return GOAL_FOOD
		"animals":
			if bool(neighbor.get("has_animal", false)):
				return GOAL_TAKE_ANIMALS
			if bool(neighbor.get("has_food", false)):
				return GOAL_FOOD
		_:
			if bool(neighbor.get("has_food", false)):
				return GOAL_FOOD
	return ""


static func resolve_thin_goal(neighbor: Dictionary, ctx: Dictionary) -> String:
	return resolve_thin_goal_for_need(neighbor, str(ctx.get("our_need", "food")))


static func _restless_ok(
	food_days: float,
	morale: float,
	temper: float,
	last_quiet: float,
	now: float,
	tune: Dictionary
) -> Dictionary:
	var pantry_need: float = float(tune_value(tune, "raid_restless_pantry_days"))
	if food_days < pantry_need:
		return {"ok": false}
	var morale_need: float = float(tune_value(tune, "raid_restless_morale"))
	var quiet_need: float = float(tune_value(tune, "raid_restless_quiet_sec"))
	if _temper_warlike(temper):
		morale_need = float(tune_value(tune, "raid_restless_morale_warlike"))
		quiet_need = float(tune_value(tune, "raid_restless_quiet_warlike_sec"))
	if morale < morale_need:
		return {"ok": false}
	if now - last_quiet < quiet_need:
		return {"ok": false}
	return {"ok": true}


## --- Goal completion helpers (unit tests) ---

static func is_weaken_goal_done(enemy_kills: int, tune: Dictionary = {}) -> bool:
	var need: int = int(tune_value(tune, "raid_weaken_kills"))
	return enemy_kills >= need


static func is_food_goal_done(
	arrived: bool,
	all_in_range_bags_full: bool,
	enemy_store_has_food: bool
) -> bool:
	if not arrived:
		return false
	if all_in_range_bags_full:
		return true
	return not enemy_store_has_food


static func is_capture_goal_done(captures: int, goal: String, tune: Dictionary = {}) -> bool:
	if goal == GOAL_TAKE_WOMEN:
		return captures >= int(tune_value(tune, "raid_take_women_count"))
	if goal == GOAL_TAKE_ANIMALS:
		return captures >= 1
	return false


static func evaluate_capture_prizes(states: Array) -> Dictionary:
	var pending: int = 0
	var joined: int = 0
	for entry in states:
		if entry is not Dictionary:
			continue
		match str(entry.get("state", "")):
			"pending":
				pending += 1
			"joined":
				joined += 1
	if pending > 0:
		return {"done": false, "failed": false}
	if joined > 0:
		return {"done": true, "failed": false}
	return {"done": false, "failed": true}


static func apply_prize_state(states: Array, prize_id: int, new_state: String, why: String = "") -> Dictionary:
	var out: Array = []
	var events: Array = []
	for entry in states:
		if entry is not Dictionary:
			continue
		var e: Dictionary = entry.duplicate()
		if int(e.get("prize_id", 0)) == prize_id and str(e.get("state", "")) != new_state:
			e["state"] = new_state
			events.append({"prize_id": prize_id, "state": new_state, "why": why, "name": str(e.get("name", ""))})
		out.append(e)
	return {"states": out, "events": events}


static func npc_is_sheltered(npc: Node) -> bool:
	if npc == null:
		return false
	var tree: SceneTree = npc.get_tree() if npc.is_inside_tree() else null
	if tree:
		var occ = tree.root.get_node_or_null("OccupationSystem")
		if occ and occ.has_method("get_workplace"):
			var wp: Node = occ.get_workplace(npc)
			if wp != null and is_instance_valid(wp):
				return true
	if npc.get("assigned_building") != null:
		var b: Variant = npc.get("assigned_building")
		if b is Node and is_instance_valid(b):
			return true
	if npc.has_meta("assigned_building"):
		return true
	return false


static func prize_raidable(npc: Node, building_must_be_gone: bool, building_still_up: bool) -> bool:
	if npc == null:
		return false
	if building_must_be_gone and building_still_up:
		return false
	if building_still_up and npc_is_sheltered(npc):
		return false
	return true
