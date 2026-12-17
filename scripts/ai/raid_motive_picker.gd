extends RefCounted
class_name RaidMotivePicker

## Pure raid motive + goal selection (no scene). See bible/raid.md § Next raid.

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
	"raid_grudge_sec": 600.0,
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
	"raid_home_stall_sec": 120.0,
	"raid_approach_throws": 2,
	"raid_return_dist_mult": 1.6,
	"raid_return_speed_mult": 0.7,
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

	var legal: Array = []
	for n in neighbors:
		if n is Dictionary:
			var their: int = int(n.get("their_fighters", 999))
			if their <= living:
				legal.append(n)

	if legal.is_empty():
		return {"ok": false, "skip": "outnumbered", "detail": "living=%d" % living}

	var tune: Dictionary = ctx.get("tune", {}) as Dictionary
	var morale: float = float(ctx.get("morale", 50.0))
	var motive_min: float = float(tune_value(tune, "raid_motive_min_morale"))
	var temper: float = float(ctx.get("temper", 0.0))
	var now: float = float(ctx.get("now", 0.0))
	var food_days: float = float(ctx.get("food_days", 99.0))
	var wrongs: Array = ctx.get("wrongs", []) as Array
	var last_quiet: float = float(ctx.get("last_quiet_at", 0.0))
	var grudge_sec: float = float(tune_value(tune, "raid_grudge_sec"))

	# 1 blood
	if morale >= motive_min:
		var blood: Dictionary = _pick_grudge_target(wrongs, KIND_KILLED, grudge_sec, now, living, neighbors)
		if blood.get("ok", false):
			return {
				"ok": true,
				"why": WHY_BLOOD,
				"goal": GOAL_WEAKEN,
				"target": blood.get("target"),
				"target_clan": blood.get("target_clan", ""),
			}

	# 2 theft
	if morale >= motive_min:
		var theft: Dictionary = _pick_grudge_target(wrongs, KIND_STOLE, grudge_sec, now, living, neighbors)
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


static func _temper_peaceful(temper: float) -> bool:
	return temper <= -0.5


static func _temper_warlike(temper: float) -> bool:
	return temper >= 0.5


static func _pick_grudge_target(
	wrongs: Array,
	kind: String,
	grudge_sec: float,
	now: float,
	living: int,
	neighbors: Array
) -> Dictionary:
	var best_at: float = -INF
	var best_clan: String = ""
	var best_goal: String = GOAL_TAKE_WOMEN
	for w in wrongs:
		if w is not Dictionary:
			continue
		if str(w.get("kind", "")) != kind:
			continue
		var at: float = float(w.get("at", 0.0))
		if now - at > grudge_sec:
			continue
		var enemy: String = str(w.get("enemy", ""))
		if enemy == "":
			continue
		if at > best_at:
			best_at = at
			best_clan = enemy
			if w.has("goal"):
				best_goal = str(w.get("goal"))
			elif kind == KIND_STOLE:
				best_goal = str(w.get("stole_goal", GOAL_TAKE_WOMEN))
	if best_clan == "":
		return {"ok": false}
	for n in neighbors:
		if n is not Dictionary:
			continue
		if str(n.get("clan", "")) != best_clan:
			continue
		var their: int = int(n.get("their_fighters", 999))
		if their > living:
			return {"ok": false}
		return {"ok": true, "target": n.get("claim"), "target_clan": best_clan, "goal": best_goal}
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


const BRAIN_RECRUITING := 1
const BRAIN_ACTIVE := 2
const BRAIN_RETREATING := 3

enum March { FORM_HOLD, FORM_WALK, MARCH, WORK, HOME }


## One step for the leader. The brain state wins. He does not keep a second march.
static func march_step(brain_state: int, inside_home: bool, inside_enemy: bool) -> int:
	if brain_state == BRAIN_RETREATING:
		return March.HOME
	if brain_state == BRAIN_ACTIVE:
		return March.WORK if inside_enemy else March.MARCH
	return March.FORM_HOLD if inside_home else March.FORM_WALK


## Empty runs only while a foe is the target. Full is the charge. A push fills a man who was already near the top.
static func meter_runs(meter: float, flight_line: float, has_foe: bool) -> bool:
	return has_foe and meter < flight_line


static func meter_charges(meter: float, charge_at: float) -> bool:
	return meter >= charge_at


static func charge_push_fills(meter: float, push: float, charge_at: float) -> bool:
	return meter < charge_at and meter + push >= charge_at


## They hold and throw while a defender is in spear range and the volley is not done.
static func approach_holds(defender_in_spear: bool, throws_done: int, throw_cap: int) -> bool:
	return defender_in_spear and throws_done < throw_cap


static func approach_step_point(stop: Vector2, edge: Vector2) -> Vector2:
	return stop.lerp(edge, 0.5)


## Inside the land claim, only a man who is attacking the party is the fight.
static func defender_is_attacking(target_is_party_member: bool) -> bool:
	return target_is_party_member


## Slow on the way home only when they are carrying someone or what they took.
static func return_is_slow(carrying: bool, goal_is_kills: bool, failed_empty: bool) -> bool:
	if goal_is_kills:
		return false
	if failed_empty:
		return false
	return carrying


## Home is the land claim. The stall is only for a party that never arrives.
static func raid_home_done(inside_home: bool, elapsed: float, stall_sec: float) -> bool:
	if inside_home:
		return true
	return elapsed >= maxf(stall_sec, 0.0)


static func on_formed_party(is_leader: bool, is_follower: bool) -> bool:
	return is_leader or is_follower


## A man already on the raid does not enter the herding state, even with someone in hand.
static func raid_member_may_herd(raid_joined: bool) -> bool:
	return not raid_joined


## Follow, a hunt, a raid, or the party state. He is walking with others.
static func in_a_party(follow_ordered: bool, hunt_joined: bool, raid_joined: bool, state_is_party: bool) -> bool:
	return follow_ordered or hunt_joined or raid_joined or state_is_party


## A man in a party does not pick up a wild woman, sheep, or goat. The raid prize is the one exception.
static func may_herd_wild(in_party: bool, capture_attach: bool) -> bool:
	if capture_attach:
		return true
	return not in_party


## Taken, then the follow broke, and she has not joined. That prize is lost.
static func prize_follow_lost(capture_taken: bool, is_herded: bool) -> bool:
	return capture_taken and not is_herded


## Every pending prize is already following. The hut is finished, so the walk home starts.
static func walk_home_with_prize(pending: int, in_hand: int) -> bool:
	return pending > 0 and in_hand == pending


## He is inside his land claim and she is still following. Do not finish a step ahead of her.
static func home_waits_for_prize(inside_home: bool, prize_still_following: bool) -> bool:
	return inside_home and prize_still_following


## The camp alert does not step down while an enemy fighter can still hit the land claim.
static func alert_holds_for_intruder(intruder_inside: bool) -> bool:
	return intruder_inside


## A spear reaches the circle when he is within spear range of its edge, not only of the center.
static func spear_reaches_claim(dist_to_center: float, claim_radius: float, spear_range: float) -> bool:
	return dist_to_center <= claim_radius + spear_range


## Proximity does not pick the next man for someone already on the raid.
## The raid state still names the one interrupt at the camp.
static func raid_may_seek_man(on_raid: bool) -> bool:
	return not on_raid


## A hit is answered unless he is already on a living man. The leg does not spend it.
static func raid_may_answer_hit(on_raid: bool, already_on_a_man: bool) -> bool:
	if not on_raid:
		return true
	return not already_on_a_man


## The leader has no slot. Slot 0 is an end of the arc once the file has ends.
## One man behind him is the whole file, so he turns.
static func raid_leader_turn_slots(slot_count: int) -> Array:
	var out: Array = []
	if slot_count <= 0:
		return out
	if slot_count <= 2:
		for i in range(slot_count):
			out.append(i)
		return out
	var mid: int = int((slot_count - 1) / 2)
	var lo: int = max(0, mid - 1)
	var hi: int = mini(slot_count - 1, mid + 1)
	for i in range(lo, hi + 1):
		out.append(i)
	return out


## The slots beside the man who was hit. The leader is not a slot, so he is not in this list.
static func raid_follower_turn_slots(slot_count: int, hit_slot: int) -> Array:
	var out: Array = []
	if slot_count <= 0 or hit_slot < 0 or hit_slot >= slot_count:
		return out
	var lo: int = max(0, hit_slot - 1)
	var hi: int = mini(slot_count - 1, hit_slot + 1)
	for i in range(lo, hi + 1):
		out.append(i)
	return out


## A throw on the road does not spend the doorway scan.
static func raid_road_sets_doorway() -> bool:
	return false


## An aim that has started is not dropped on the first frame past spear range.
static func raid_answer_hold_for_aim(aim_started: bool, outside_spear: bool) -> bool:
	return aim_started and outside_spear


## The fighter remembered while someone was in hand is dropped once he is outside the land claim.
static func herder_drops_remembered(remembered: bool, inside_claim: bool) -> bool:
	return remembered and not inside_claim


## A man left on his land claim fights only a man who is already inside it.
static func posted_may_fight(posted: bool, inside_claim: bool) -> bool:
	return (not posted) or inside_claim


## A man on the raid, and a man posted at home for it, does not start a building.
static func raid_may_build(on_raid: bool, posted_home: bool) -> bool:
	return (not on_raid) and (not posted_home)


## Her old clan dying does not take the follow off a prize who is already walking home.
static func prize_kept_when_clan_dies(capture_taken: bool) -> bool:
	return capture_taken


## The join step is this prize entering the raider's land claim. Another herd does not count.
static func capture_join_is_prize(line: String, prize_name: String, attacker_clan: String) -> bool:
	if prize_name == "" or attacker_clan == "":
		return false
	var want := "NPC %s joined clan %s (entered herder's land claim)" % [prize_name, attacker_clan]
	return line == want


## A food raid stops when the inventory has no room. The deposit line does not.
static func food_carry_stops(has_room: bool) -> bool:
	return not has_room


static func is_food_goal_done(
	arrived: bool,
	all_in_range_no_room: bool,
	enemy_store_has_food: bool
) -> bool:
	if not arrived:
		return false
	if all_in_range_no_room:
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
