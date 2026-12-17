# ClanBrain - AI Controller for NPC Clans
# Phase 3 Part C: Strategic decision-making for clans
#
# Responsibilities:
# - Evaluate clan state periodically (every 5-10 seconds)
# - Track resources, clan members, and threats
# - Set defense vs gather ratios
# - Make strategic decisions (defend, raid, expand)
# - Coordinate clan members through assignments
#
# Key principle: ClanBrain sets INTENT, NPCs react. No micromanagement.
#
# === Tuning Guide ===
# - EVALUATION_INTERVAL: How often the brain thinks (5s default, lower = more responsive but more CPU)
# - THREAT_CACHE_INTERVAL: How often enemy strength is recalculated (30s default)
# - BASE/MIN/MAX_DEFENSE_RATIO: Scales defender count under INTRUDER+ (with 3:1 baseline = n/4)
# - MIN_RAID_PARTY_SIZE: Minimum raiders needed to start raid (2 default)
# - RAID_COOLDOWN: Time between raids (60s default)
# - NEIGHBOR_MIN / NEIGHBOR_MAX: Always track the 3 closest camps. Slots 4–10 fill only when that camp is near.

class_name ClanBrain
extends RefCounted

const CorpseJobs = preload("res://scripts/systems/corpse_job_service.gd")
const CorpseHarvestScript = preload("res://scripts/systems/corpse_harvest.gd")
const ProductionChainScript = preload("res://scripts/data/production_chain.gd")
const HutCarryScript = preload("res://scripts/buildings/hut_carry.gd")
const HutSpecialtyBrainScript = preload("res://scripts/buildings/hut_specialty.gd")
const SettlementRosterScript = preload("res://scripts/systems/settlement_roster.gd")
const SettlementSimTickScript = preload("res://scripts/systems/settlement_sim_tick.gd")
const SettlementPartyScript = preload("res://scripts/systems/settlement_party.gd")
const AbstractGatherScript = preload("res://scripts/systems/abstract_gather.gd")
const DormantCampProgressScript = preload("res://scripts/systems/dormant_camp_progress.gd")
const ClanFoodBufferScript = preload("res://scripts/systems/clan_food_buffer.gd")
const RaidMotivePickerScript = preload("res://scripts/ai/raid_motive_picker.gd")
const ClanFeudScript = preload("res://scripts/ai/clan_feud.gd")
const HuntStyleScript = preload("res://scripts/ai/hunt_style.gd")
const WeaponUseScript = preload("res://scripts/combat/weapon_use.gd")
const ThrowHitResolverScript = preload("res://scripts/combat/throw_hit_resolver.gd")
const ThrownProjectileScript = preload("res://scripts/combat/thrown_projectile.gd")
const HostileIndexScript = preload("res://scripts/systems/hostile_entity_index.gd")

# === Signals for UI/Visual Feedback ===
# Note: RefCounted doesn't support signals directly, but territory can emit them
# These are documented for future UI integration

# === Configuration ===
const EVALUATION_INTERVAL: float = 5.0  # Seconds between state evaluations
const THREAT_CACHE_INTERVAL: float = 30.0  # Seconds between enemy threat re-evaluation
## Always the closest camps, even if far. Extra slots only when a camp is near the nearest neighbor.
const NEIGHBOR_MIN: int = 3
const NEIGHBOR_MAX: int = 10
const NEIGHBOR_NEAR_FACTOR: float = 3.0

# Defense ratio bounds
const BASE_DEFENSE_RATIO: float = 0.2  # 20% default defense
const MIN_DEFENSE_RATIO: float = 0.1  # 10% minimum defense
const MAX_DEFENSE_RATIO: float = 0.6  # 60% maximum defense

# Resource thresholds
const CRITICAL_RESOURCE_THRESHOLD: float = 0.2  # 20% of target = critical

# Minimum land claim stock before allowing defenders (prioritize gathering first)
const MIN_STONE_FOR_DEFEND: int = 10
const MIN_WOOD_FOR_DEFEND: int = 10
const MIN_FOOD_FOR_DEFEND: int = 10  # Total of berries + grain + bread

## When AI clan has fewer than this many fighters, survival mode: no raids/hunts, gather/herd only.
const SURVIVAL_MODE_THRESHOLD: int = 2

# === Core State ===
var clan_name: String = ""
var territory: Node2D = null  # LandClaim or Campfire (group land_claims)
var is_dormant: bool = false
var _dormant_eval_timer: float = 0.0
var roster: RefCounted = null  # SettlementRoster while warm/dormant
var _settlement_accum: float = 0.0
var _record_births: int = 0
var _session_edible_gathered: int = 0
var _session_hunts: int = 0
var _session_raids: int = 0
var _record_party: Dictionary = {}
var _settlement_tick_count: int = 0
var _clock_was_awake: Dictionary = {}
var _dead_member_ids: Dictionary = {}
var _preg_timer_seen: Dictionary = {}
## "settled" = full Land Claim AI; "nomadic" = higher herd/search/gather, lower defense (player nomad phase)
var brain_mode: String = "settled"
## When true (AI clans): prioritize herd/gather — scale defender quota down until population reaches PRODUCTIVITY_DEFEND_CAP_POPULATION.
var productivity_mode: bool = true
const PRODUCTIVITY_DEFEND_CAP_POPULATION: int = 8

# === Cached References ===
var clan_members: Array = []  # All NPCs in this clan (cavemen, clansmen, women, animals)
var cavemen: Array = []  # Cavemen and clansmen only (fighters/workers)
var nearby_enemy_claims: Array = []  # Neighbor camps. See get_neighbor_claims().
var _neighbor_log_sig: String = ""
## One snapshot of `get_nodes_in_group("npcs")` per evaluation cycle (avoid repeated full scans).
var _npc_snapshot: Array = []

# === Strategic Pressures (0.0 – 1.0) ===
var defend_pressure: float = 0.2  # How much to prioritize defense
var search_pressure: float = 0.5  # How much to prioritize searching for wild NPCs (higher = more cavemen herd; 0.5 = ~half of cavemen can herd)
var gather_pressure: float = 0.6  # How much to prioritize gathering

# === Threat Intelligence ===
var threat_level: float = 0.0  # Overall threat (0.0 = safe, 1.0 = critical)
var cached_threats: Dictionary = {}  # LandClaim -> { score: float, last_updated: float }

# === Resource Status ===
var resource_status: Dictionary = {
	"wood": { "current": 0, "target": 50, "critical": 10 },
	"stone": { "current": 0, "target": 30, "critical": 5 },
	"fiber": { "current": 0, "target": 20, "critical": 5 },
	"berries": { "current": 0, "target": 20, "critical": 5 }
}

# === Clan Metrics (evaluated each cycle, drives quota/weight updates) ===
var clan_metrics: Dictionary = {
	"population": 0,           # Total clan members (cavemen + clansmen + women + animals)
	"breeding_females": 0,     # Women in clan
	"food_total": 0,           # Food items in claim (berries, grain, bread, meat, milk, etc.)
	"food_days_buffer": 0.0,   # Proxy: food_total / max(1, population * food_per_capita_per_sim_day)
	"calories_in_storage": 0,
	"calories_daily_need": 0,
	"calories_days_buffer": 0.0,
	"meat_count": 0,           # MEAT in claim inventory (hunt pressure)
	"hide_count": 0,           # HIDE in claim inventory (hunt pressure)
	"herd_value": 0,           # Women + sheep + goats in clan
	"building_count": 0,       # Buildings (non-claim) with same clan_name
	"recent_losses": 0         # From territory meta "recent_herd_losses" (future: increment on herd steal)
}
## Fallback when BalanceConfig absent — keep in sync with balance_config.gd default.
const FOOD_PER_DAY_PROXY_FALLBACK: float = 5.0
## Rolling productivity samples (food/herd value delta per second between eval cycles).
var _prev_food_total_sample: int = 0
var _prev_herd_value_sample: int = 0
var _productivity_sample_time: float = 0.0

# === Economic Priority Weights (0.0–1.0, stored on territory for FSM/job selection) ===
var economic_priority_weights: Dictionary = {
	"food_weight": 1.0,
	"resource_weight": 0.8,
	"build_weight": 0.5,
	"herd_weight": 0.7
}

# === Production Economy (WorkRequests — Tier 1 campfire + Tier 2 land claim) ===
var abundance_ratios: Dictionary = {}
var work_requests: Array[Dictionary] = []
var _next_work_request_id: int = 1
var _allocation_eval_counter: int = 0

# === Milestone Build Requests (visible AI construction — clansman walks up and builds) ===
## Parallel to work_requests but for milestone buildings (oven, drying rack, farm, dairy, living hut).
var build_requests: Array[Dictionary] = []
var _next_build_request_id: int = 1

# === Alert System ===
enum AlertLevel { NONE, INTRUDER, SKIRMISH, RAID }
## Single source of truth for herd vs gather/hunt workforce split (logged on territory + JSONL).
enum WorkforceMode { GROWTH, BALANCED, STARVING }
var alert_level: AlertLevel = AlertLevel.NONE
var alert_decay_timer: float = 0.0
var workforce_mode: WorkforceMode = WorkforceMode.GROWTH
const ALERT_DECAY_TIME: float = 10.0  # Seconds before alert decays

# === Strategic State ===
enum StrategicState { PEACEFUL, DEFENSIVE, AGGRESSIVE, RAIDING, RECOVERING }
var strategic_state: StrategicState = StrategicState.PEACEFUL

# === Raid Personality Stats (Data-Driven) ===
# These are clan traits that affect raid behavior - tunable per-clan
var raid_aggression: float = 0.5      # 0.0-1.0: How willing to fight (hostile clans higher)
var raid_risk_tolerance: float = 0.3  # 0.0-1.0: Casualties tolerated before retreat
var raid_organization: float = 0.5    # 0.0-1.0: How tightly raiders stick together
var raid_loot_focus: float = 0.5      # 0.0=burn/kill, 1.0=steal resources
## AI clans only: fighters (cavemen+clansmen) &lt; SURVIVAL_MODE_THRESHOLD — skip hunt/raid; focus gather/herd.
var _is_survival_mode: bool = false

# === Raid Trigger Thresholds ===
var raid_hunger_threshold: float = 0.3     # Food ratio below this increases raid desire
var raid_population_pressure: float = 0.7  # Population pressure weight in raid scoring
var raid_opportunity_weight: float = 0.4   # Weight for weak enemy opportunity

# === Player Emergency Defend ===
# When player clicks DEFEND on land claim dropdown = last resort. Keep everyone defending
# until PLAYER_EMERGENCY_DEFEND_COOLDOWN seconds have passed since the last intrusion.
var player_emergency_defend: bool = false
var last_intrusion_time: float = 0.0  # Time.get_ticks_msec()/1000.0 when last enemy entered
const PLAYER_EMERGENCY_DEFEND_COOLDOWN: float = 30.0  # Seconds with no intrusion before releasing (testing value)

# === Timers ===
var _evaluation_timer: float = 0.0
var _threat_cache_timer: float = 0.0
var _last_evaluation_time: float = 0.0

# === Initialization ===

func _init(claim: Node2D = null) -> void:
	if claim:
		initialize(claim)

func set_mode(mode: String) -> void:
	brain_mode = mode if mode == "nomadic" or mode == "settled" else "settled"


func initialize(claim: Node2D) -> void:
	"""Initialize ClanBrain for a territory node (LandClaim flag or Campfire)."""
	territory = claim
	clan_name = claim.clan_name if claim else ""
	if claim is Campfire:
		brain_mode = "nomadic"
	elif territory and territory.get_meta("start_in_nomadic_brain", false):
		brain_mode = "nomadic"
		territory.remove_meta("start_in_nomadic_brain")
	
	# Initial state
	var ws: int = 0
	if SimRng and SimRng.has_method("get_world_seed"):
		ws = int(SimRng.get_world_seed())
	var stagger_rng: RandomNumberGenerator = SimRng.make_scoped_rng(ws, hash(clan_name))
	_evaluation_timer = stagger_rng.randf_range(0.0, EVALUATION_INTERVAL)  # Stagger evaluations
	_threat_cache_timer = stagger_rng.randf_range(0.0, THREAT_CACHE_INTERVAL)
	
	# Run one full evaluation immediately so quotas/weights are set from frame 0 (no 0-5s delay)
	_evaluate_clan_state()
	_update_land_claim_ratios()
	
	print("🧠 ClanBrain initialized for clan: %s" % clan_name)
	_prev_food_total_sample = 0
	_prev_herd_value_sample = 0
	_productivity_sample_time = Time.get_ticks_msec() / 1000.0

# === Main Update Loop ===

func _is_server_authoritative() -> bool:
	"""Multiplayer: only server simulates ClanBrain. Single-player: always true."""
	if not territory or not territory.is_inside_tree():
		return true
	var mp: MultiplayerAPI = territory.get_multiplayer()
	if mp == null or not mp.has_multiplayer_peer():
		return true
	return mp.is_server()

func update(delta: float) -> void:
	"""Called periodically by the land claim or a manager. Updates clan state."""
	if is_dormant:
		return
	if not territory or not is_instance_valid(territory):
		return
	if not _is_server_authoritative():
		return
	
	var is_player_clan: bool = territory.get("player_owned") == true
	
	# One record clock for every member whose physics is off, near or far.
	# Bodies are created only when the player character is in sim-wake range or clansmen enter the claim.
	if _camp_needs_materialize():
		materialize_clan_for_combat()
	_tick_settlement_clock(delta)
	_advance_field_trips(delta)

	# Update alert decay
	_update_alert_decay(delta)
	
	# Phase 3: Update active hunt / raid — skip for player clans and AI survival mode
	if SettlementPartyScript.scores_auto_hunt(is_player_clan) and not _is_survival_mode:
		_update_hunt(delta)
	if SettlementPartyScript.scores_auto_hunt(is_player_clan) and not _is_survival_mode:
		_update_raid(delta)
	
	# Periodic state evaluation
	_evaluation_timer += delta
	if _evaluation_timer >= EVALUATION_INTERVAL:
		_evaluation_timer = 0.0
		_evaluate_clan_state()
		if not is_player_clan:
			_make_strategic_decisions()
		_update_land_claim_ratios()
	
	_threat_cache_timer += delta
	if _threat_cache_timer >= THREAT_CACHE_INTERVAL:
		_threat_cache_timer = 0.0
		_refresh_nearby_enemies()
		_refresh_threat_cache()

func _log_player_dormant_refused() -> void:
	if _player_dormant_refused:
		return
	_player_dormant_refused = true
	var pi := _get_playtest_instrumentor()
	if pi and pi.has_method("camp_dormant_refused"):
		pi.call("camp_dormant_refused", clan_name)


## Player camp is always live. An AI camp is live only when someone must walk:
## wake range, combat, party, or an intruder. A haul errand does not count.
## An empty member list is asleep. The 2400px claim circle is not this switch.
func should_run_live_sim() -> bool:
	if territory == null or not is_instance_valid(territory):
		return true
	if territory.get("player_owned") == true:
		return true
	if _claim_has_intruder():
		return true
	if _eval_watch_keeps_camp_live():
		return true
	_refresh_clan_members()
	var saw_person := false
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		if npc.is_in_group("player"):
			return true
		var health: Node = npc.get_node_or_null("HealthComponent")
		if health and health.get("is_dead") == true:
			continue
		saw_person = true
		if bool(npc.get_meta("hunt_joined", false)):
			return true
		if _member_requires_live_camp(npc):
			return true
	return false


func _eval_watch_keeps_camp_live() -> bool:
	var dc: Node = null
	if territory and territory.is_inside_tree():
		dc = territory.get_tree().root.get_node_or_null("DebugConfig")
	if dc == null:
		return false
	var hunt_watch := str(dc.get("hunt_watch_style")) != ""
	if not (bool(dc.get("enable_eval_camp")) or bool(dc.get("enable_eval_ai_arena")) or bool(dc.get("enable_ai_combat_observe")) or hunt_watch):
		return false
	var interest: Node = territory.get_tree().root.get_node_or_null("WorldInterestManager")
	if interest == null or not interest.has_method("is_claim_active"):
		return true
	return bool(interest.call("is_claim_active", territory))


func _member_requires_live_camp(npc: Node) -> bool:
	var target: Variant = npc.get("combat_target")
	if target != null and is_instance_valid(target):
		return true
	if npc.get("is_agro") == true:
		return true
	if EntityRegistry and territory and territory.get_tree():
		var main: Node = territory.get_tree().get_first_node_in_group("main")
		if main and main.has_method("_get_party_follower_network_ids"):
			var nid: int = EntityRegistry.get_network_id(npc)
			if nid > 0:
				for id in main.call("_get_party_follower_network_ids") as Array:
					if int(id) == nid:
						return true
	if npc is Node2D and _position_in_sim_wake((npc as Node2D).global_position):
		return true
	return false


func _position_in_sim_wake(pos: Vector2) -> bool:
	if territory == null or territory.get_tree() == null:
		return false
	var main: Node = territory.get_tree().get_first_node_in_group("main")
	var player: Node2D = main.get("player") as Node2D if main and main.get("player") != null else null
	var radius: float = 1200.0
	if WorldGenConfig:
		radius = float(WorldGenConfig.sim_wake_player_radius_px)
	if player and is_instance_valid(player) and player.global_position.distance_to(pos) <= radius:
		return true
	if main:
		for p in main.get_tree().get_nodes_in_group("player"):
			if is_instance_valid(p) and p is Node2D and p != player:
				if (p as Node2D).global_position.distance_to(pos) <= radius:
					return true
	return false


## One branch. Live brain and walking bodies, or asleep brain and the roster. Never both.
func tick_sim(delta: float) -> void:
	if should_run_live_sim():
		if is_dormant:
			set_dormant(false)
		update(delta)
	else:
		if not is_dormant:
			_refresh_clan_members()
			set_dormant(true)
		dormant_update(delta)


func set_dormant(value: bool) -> void:
	if value and territory != null and territory.get("player_owned") == true:
		_log_player_dormant_refused()
		return
	var was_dormant: bool = is_dormant
	is_dormant = value
	if value and not was_dormant:
		work_requests.clear()
		_refresh_clan_members()
		AbstractGatherScript.snapshot_gather_carryover(territory, clan_members)
		if roster == null:
			_snapshot_roster_for_dormant()
			_remember_clock_edges()
		else:
			_copy_awake_bodies_onto_record()
		var pi_d := _get_playtest_instrumentor()
		if pi_d and pi_d.is_enabled():
			var pop_d: int = roster.call("get_population") if roster else 0
			if pi_d.has_method("settlement_claim_dormant"):
				pi_d.settlement_claim_dormant(clan_name, pop_d, _get_dormant_eval_interval())
		_park_outside_trips()
	elif not value and was_dormant:
		_dormant_eval_timer = 0.0
		var pi_w := _get_playtest_instrumentor()
		if pi_w and pi_w.is_enabled() and pi_w.has_method("settlement_claim_wake"):
			var pop_w: int = roster.call("get_population") if roster else 0
			pi_w.settlement_claim_wake(clan_name, pop_w)
	elif not value:
		_dormant_eval_timer = 0.0


func _get_dormant_eval_interval() -> float:
	if WorldGenConfig:
		return maxf(WorldGenConfig.settlement_tick_interval_sec, 1.0)
	return 30.0


func _snapshot_roster_for_dormant() -> void:
	if not territory or not is_instance_valid(territory):
		return
	_begin_evaluation_snapshot()
	_refresh_clan_members()
	if roster == null:
		roster = SettlementRosterScript.new()
	var leader_npc: Node = territory.get("owner_npc") if territory.get("owner_npc") != null else null
	var sleep_records: Array = []
	if NPCSleepManager and NPCSleepManager.has_method("get_sleeping_for_clan"):
		sleep_records = NPCSleepManager.call("get_sleeping_for_clan", clan_name) as Array
	(roster as RefCounted).snapshot_from_live_npcs(clan_members, clan_name, leader_npc, sleep_records)
	if territory:
		territory.set_meta("settlement_roster_pop", roster.call("get_population"))
	var pi = _get_playtest_instrumentor()
	if pi and pi.is_enabled() and pi.has_method("settlement_roster_snapshot"):
		pi.settlement_roster_snapshot(clan_name, roster.get("members").size(), roster.call("get_population"), true)
		if pi.has_method("settlement_roster_detail"):
			pi.settlement_roster_detail(clan_name, _roster_member_summaries(), true)


func _roster_member_summaries() -> Array:
	var out: Array = []
	if roster == null:
		return out
	for m in roster.get("members"):
		if not (m is Dictionary):
			continue
		var rec: Dictionary = m as Dictionary
		var preg: float = float(rec.get("pregnancy_timer", -1.0))
		var row: Dictionary = {
			"name": str(rec.get("name", "?")),
			"type": str(rec.get("type", "?")),
			"alive": bool(rec.get("alive", false)),
			"age": snappedf(float(rec.get("age", 0.0)), 0.1),
		}
		if preg >= 0.0:
			row["pregnant"] = true
			row["pregnancy_timer"] = snappedf(preg, 0.1)
		var growth: float = float(rec.get("growth_timer", -1.0))
		if growth >= 0.0:
			row["growth_timer"] = snappedf(growth, 0.1)
		var absent: int = int(rec.get("father_absent_ticks", 0))
		if absent > 0:
			row["father_absent_ticks"] = absent
		out.append(row)
	return out


func dormant_update(delta: float, alert_delta: float = -1.0) -> void:
	"""Record tick while this claim is outside player interest. Same clock as the asleep branch of update.
	alert_delta is the frame, when delta is a catch-up of owed seconds. A long gap must not clear an alert."""
	if not is_dormant:
		return
	if not territory or not is_instance_valid(territory):
		return
	if not _is_server_authoritative():
		return
	if not _player_in_sim_wake():
		_resolve_parked_trips()
	var decay_dt := delta if alert_delta < 0.0 else alert_delta
	_update_alert_decay(decay_dt)
	if _camp_needs_materialize():
		materialize_clan_for_combat()
	_tick_settlement_clock(delta)


func capture_record_after_productive_start() -> void:
	## Women and pregnancies exist. Replace any one-man snapshot. Do not wake the camp.
	_dead_member_ids.clear()
	_clock_was_awake.clear()
	_preg_timer_seen.clear()
	_settlement_accum = 0.0
	_snapshot_roster_for_dormant()
	_remember_clock_edges()
	_emit_record_log("spawn", 0.0)


func note_body_sleeping(npc: Node) -> void:
	## Chunk unload must not keep a second copy of a clan person. The record already has them.
	if npc == null or not is_instance_valid(npc):
		return
	if roster == null:
		roster = SettlementRosterScript.new()
		roster.clan_name = clan_name
	var mid: int = SettlementRosterScript.read_member_id(npc)
	if mid != 0 and _dead_member_ids.has(mid):
		return
	var asleep: bool = npc.has_method("is_sim_dormant") and bool(npc.call("is_sim_dormant"))
	var known: bool = mid != 0 and not (roster as RefCounted).find_member(mid).is_empty()
	if asleep and known:
		return
	var leader_npc: Node = territory.get("owner_npc") if territory and territory.get("owner_npc") != null else null
	(roster as RefCounted).upsert_from_live_npc(npc, leader_npc, _dead_member_ids)


func forget_dead_member(npc: Node) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	var mid: int = SettlementRosterScript.read_member_id(npc)
	if mid == 0:
		return
	_dead_member_ids[mid] = true
	_clock_was_awake.erase(mid)
	if roster:
		roster.call("kill_member", mid)


func settlement_clock_is_paused() -> bool:
	return _nomad_pauses_record()


func record_counts() -> Dictionary:
	var women := 0
	var pregnant := 0
	var babies := 0
	var clansmen := 0
	var away_people := 0
	var ids: PackedStringArray = PackedStringArray()
	if roster:
		for m in roster.get("members"):
			if not (m is Dictionary):
				continue
			var rec: Dictionary = m as Dictionary
			if not bool(rec.get("alive", false)):
				continue
			if not SettlementRosterScript.is_person_type(str(rec.get("type", ""))):
				continue
			if bool(rec.get("away", false)):
				away_people += 1
			ids.append(str(int(rec.get("id", 0))))
			match str(rec.get("type", "")):
				"woman":
					women += 1
					if float(rec.get("pregnancy_timer", -1.0)) > 0.0:
						pregnant += 1
				"baby":
					babies += 1
				"clansman":
					clansmen += 1
	return {
		"women": women,
		"pregnant": pregnant,
		"babies": babies,
		"clansmen": clansmen,
		"births": _record_births,
		"away": away_people,
		"member_ids": ",".join(ids),
		"tick_count": _settlement_tick_count,
	}


var _last_settlement_slices: int = 0
var _player_dormant_refused: bool = false
var _herd_slots: Array = []
var _dormant_milestones: Array = []
const MATERIALIZE_PER_CALL := 4


func _tick_settlement_clock(delta: float) -> void:
	_last_settlement_slices = 0
	if not territory or not is_instance_valid(territory):
		return
	if not _is_server_authoritative():
		return
	if _nomad_pauses_record():
		return
	if roster == null and (is_dormant or _clan_actors_all_sim_dormant()):
		_snapshot_roster_for_dormant()
		_remember_clock_edges()
	if roster == null or not territory.inventory:
		return
	var settlement_roster: RefCounted = roster
	if int(settlement_roster.call("get_population")) <= 0:
		return
	var awake: Dictionary = _sim_awake_member_ids()
	_handoff_member_clocks(awake)
	var asleep: int = _asleep_living_count(awake)
	if asleep <= 0:
		return
	if is_dormant:
		_advance_asleep_people(delta)
	_settlement_accum += delta
	var interval: float = _get_dormant_eval_interval()
	var steps := 0
	while _settlement_accum >= interval and steps < 4:
		_settlement_accum -= interval
		# People clocks already ran on this delta while the camp is asleep.
		_run_settlement_slice(interval, awake, asleep, not is_dormant)
		steps += 1
	_last_settlement_slices = steps


func _advance_asleep_people(delta: float) -> void:
	## Herd trips, hut timers, pregnancy, and baby growth use real seconds.
	## The 30s settlement slice must not run them again.
	if not is_dormant or roster == null or territory == null or not territory.inventory:
		return
	var elapsed := delta
	var sandbox: Node = _sandbox_settings()
	if sandbox and sandbox.has_method("scale_ai_time"):
		elapsed = sandbox.scale_ai_time(territory.get("player_owned") == true, elapsed)
	if elapsed <= 0.0:
		return
	DormantCampProgressScript.advance(self, elapsed)
	var events: Dictionary = SettlementSimTickScript.tick_people(
		territory,
		roster,
		elapsed,
		workforce_mode == WorkforceMode.STARVING,
		_sim_awake_member_ids(),
		_player_father_is_alive()
	)
	_record_births += int(events.get("births", []).size())


func _run_settlement_slice(elapsed: float, awake: Dictionary, asleep: int, include_people: bool = true) -> void:
	if roster == null or territory == null or not territory.inventory:
		return
	var sandbox: Node = _sandbox_settings()
	if sandbox and sandbox.has_method("scale_ai_time"):
		elapsed = sandbox.scale_ai_time(territory.get("player_owned") == true, elapsed)
	if include_people and is_dormant:
		DormantCampProgressScript.advance(self, elapsed)
	var settlement_roster: RefCounted = roster
	var timers_before: Dictionary = _pregnancy_timers()
	_refresh_dormant_food_metrics(settlement_roster)
	var pop_before: int = settlement_roster.call("get_population")
	var food_before: int = _count_claim_food(territory.inventory)
	var wood_before: int = territory.inventory.get_count(ResourceData.ResourceType.WOOD)
	var pi = _get_playtest_instrumentor()
	if pi and pi.is_enabled() and pi.has_method("settlement_tick_started"):
		pi.settlement_tick_started(clan_name, pop_before, food_before, wood_before)
	var chunk_coords: Vector2i = Vector2i.ZERO
	if ChunkUtils and territory is Node2D:
		chunk_coords = ChunkUtils.get_chunk_coords((territory as Node2D).global_position)
	var clan_starving: bool = workforce_mode == WorkforceMode.STARVING
	var hunt_state: int = int(hunt_intent.get("state", HuntIntentState.NONE))
	var slice_id := int(floor(Time.get_ticks_msec() / 1000.0 / maxf(elapsed, 1.0)))
	var events: Dictionary = SettlementSimTickScript.tick(
		territory,
		settlement_roster,
		elapsed,
		chunk_coords,
		clan_starving,
		hunt_state,
		true,
		awake,
		_player_father_is_alive(),
		slice_id,
		include_people
	)
	_record_births += int(events.get("births", []).size())
	_note_session_edible(events)
	_advance_record_party(elapsed)
	_settlement_tick_count += 1
	_log_settlement_events(events, pop_before, food_before)
	_audit_tick_clean(events, timers_before, awake)
	var pop_after: int = settlement_roster.call("get_population")
	var food_after: int = _count_claim_food(territory.inventory)
	_refresh_dormant_food_metrics(settlement_roster)
	if pi and pi.is_enabled() and pi.has_method("settlement_tick_completed"):
		pi.settlement_tick_completed(clan_name, pop_before, pop_after, food_before, food_after)
	if pi and pi.is_enabled() and pi.has_method("settlement_tick_food_delta"):
		pi.settlement_tick_food_delta(
			clan_name,
			pop_after,
			food_before,
			food_after,
			_count_settlement_food_gathered(events),
			int(events.get("fed", []).size()),
			float(clan_metrics.get("food_days_buffer", 0.0)),
			WorkforceMode.keys()[workforce_mode]
		)
	if territory:
		territory.set_meta("settlement_roster_pop", pop_after)
	_emit_tick_log(elapsed, asleep, awake.size(), true)
	_emit_record_log("tick", elapsed)
	_write_record_places()


func _record_home_fighters() -> int:
	if roster == null:
		return cavemen.size()
	return SettlementPartyScript.home_fighter_count(roster)


func _advance_field_trips(delta: float) -> void:
	if territory == null or not is_instance_valid(territory):
		return
	var player_pos := Vector2.INF
	var wake_r := 1200.0
	if WorldGenConfig:
		wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
	var tree: SceneTree = territory.get_tree()
	var main: Node = tree.get_first_node_in_group("main") if tree else null
	var player: Node2D = main.get("player") as Node2D if main and main.get("player") != null else null
	if player != null and is_instance_valid(player):
		player_pos = player.global_position
	SettlementPartyScript.advance_field_trips(territory, delta, player_pos, wake_r)


func _advance_record_party(elapsed: float) -> void:
	if territory != null and territory.get("player_owned") == true:
		return
	if _record_home_fighters() < 2 and _record_party.is_empty():
		return
	var watching := _player_in_sim_wake() or _claim_has_intruder()
	if not _record_party.is_empty() and str(_record_party.get("phase", "")) != "done":
		if str(_record_party.get("kind", "")) == "raid":
			_advance_record_raid(elapsed, watching)
		elif watching:
			var wake_r := 1200.0
			if WorldGenConfig:
				wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
			SettlementPartyScript.wake_party_on_circle(territory, roster, _record_party, wake_r)
		else:
			SettlementPartyScript.advance(_record_party, roster, territory.inventory if territory else null, elapsed, false)
			if bool(_record_party.get("resolved", false)):
				_session_hunts = maxi(_session_hunts, 1)
		if str(_record_party.get("phase", "")) == "done":
			_record_party = {}
		return
	if watching:
		return
	var chunk := Vector2i.ZERO
	if ChunkUtils and territory is Node2D:
		chunk = ChunkUtils.get_chunk_coords((territory as Node2D).global_position)
	var meat := 0
	if territory and territory.inventory:
		meat = territory.inventory.get_count(ResourceData.ResourceType.MEAT)
		meat += territory.inventory.get_count(ResourceData.ResourceType.COOKED_MEAT)
	var thresh := 2
	if WorldGenConfig:
		thresh = int(WorldGenConfig.abstract_hunt_meat_threshold)
	if meat < thresh:
		var hunt := SettlementPartyScript.begin_hunt(roster, chunk, territory.inventory if territory else null, _record_party)
		if not hunt.is_empty():
			_record_party = hunt
			_session_hunts += 1
			SettlementPartyScript.advance(_record_party, roster, territory.inventory, elapsed, false)
			if str(_record_party.get("phase", "")) == "done":
				_record_party = {}
			return
	if _record_home_fighters() < 6:
		return
	_try_begin_record_raid()


func _try_begin_record_raid() -> void:
	if not is_dormant and _asleep_living_count(_sim_awake_member_ids()) <= 0:
		return
	_refresh_nearby_enemies()
	var neighbors: Array = []
	for claim in nearby_enemy_claims:
		if not is_instance_valid(claim):
			continue
		var their := 0
		var brain = claim.get("clan_brain") if claim.get("clan_brain") != null else null
		if brain and brain.has_method("_record_home_fighters"):
			their = int(brain.call("_record_home_fighters"))
		var food := 0
		if claim.get("inventory"):
			food = _count_claim_food(claim.inventory)
		var odds_bits: Dictionary = _enemy_claim_odds_flags(claim)
		var clan_label: String = str(claim.get("clan_name"))
		neighbors.append({
			"claim": claim,
			"clan": clan_label,
			"their_fighters": their,
			"their_away": int(odds_bits.get("their_away", 0)),
			"their_morale": float(odds_bits.get("their_morale", 50.0)),
			"shamed": bool(odds_bits.get("shamed", false)),
			"has_food": food > 0,
			"distance": territory.global_position.distance_to(claim.global_position) if territory is Node2D else 0.0,
			"name": clan_label,
		})
	var living_home: int = _record_home_fighters()
	var guard_home: int = mini(2, living_home)
	_refresh_stamped_rival()
	_refresh_raid_aggression_from_bravery()
	var sendable_home: int = mini(
		maxi(0, living_home - guard_home),
		_count_raid_volunteers_free()
	)
	var picked: Dictionary = RaidMotivePickerScript.pick({
		"living_fighters": living_home,
		"sendable": sendable_home,
		"cooldown_ok": true,
		"hunting": false,
		"neighbors": neighbors,
		"food_days": float(clan_metrics.get("food_days_buffer", 0.0)),
		"morale": float(clan_metrics.get("morale", 50.0)),
		"temper": raid_temper,
		"tune": _raid_tune_snapshot(),
		"feud_lines": _feud_lines.duplicate(true),
		"stamped_rival": _stamped_rival,
		"wrongs": ClanFeudScript.wrongs_from_lines(_feud_lines),
	})
	if not bool(picked.get("ok", false)):
		return
	if str(picked.get("why", "")) != "food":
		return
	var target: Node = picked.get("target", null)
	if target == null or not is_instance_valid(target):
		return
	var sent: Array = []
	if roster:
		var guard := mini(2, SettlementPartyScript.home_fighter_count(roster))
		var used := 0
		for m in roster.get("members"):
			if not (m is Dictionary):
				continue
			var rec: Dictionary = m as Dictionary
			if not bool(rec.get("alive", false)) or bool(rec.get("away", false)):
				continue
			if str(rec.get("type", "")) not in ["clansman", "caveman", "leader"]:
				continue
			if used < guard:
				used += 1
				continue
			sent.append(int(rec.get("id", 0)))
			if sent.size() >= 4:
				break
	if sent.size() < 2:
		return
	SettlementPartyScript.mark_away(roster, sent, true)
	var distance := 0.0
	if territory is Node2D and target is Node2D:
		distance = (territory as Node2D).global_position.distance_to((target as Node2D).global_position)
	_record_party = {
		"kind": "raid",
		"phase": "out",
		"why": "food",
		"member_ids": sent,
		"target": target,
		"travel_left": distance / SettlementPartyScript.MARCH_PX_PER_SEC,
		"travel_total": distance / SettlementPartyScript.MARCH_PX_PER_SEC,
		"resolved": false,
		"materialized": false,
		"bundle": 0,
		"bundle_start": 0,
	}
	_session_raids += 1


func _advance_record_raid(elapsed: float, watching: bool) -> void:
	if watching:
		var wake_r := 1200.0
		if WorldGenConfig:
			wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
		SettlementPartyScript.wake_party_on_circle(territory, roster, _record_party, wake_r)
		_record_party["materialized"] = true
		return
	if bool(_record_party.get("materialized", false)):
		return
	_record_party["travel_left"] = float(_record_party.get("travel_left", 0.0)) - elapsed
	if float(_record_party.get("travel_left", 0.0)) > 0.0 or bool(_record_party.get("resolved", false)):
		if bool(_record_party.get("resolved", false)) and float(_record_party.get("travel_left", 0.0)) <= 0.0:
			SettlementPartyScript.mark_away(roster, _record_party.get("member_ids", []), false)
			_record_party["phase"] = "done"
		return
	var target: Node = _record_party.get("target", null)
	if target and is_instance_valid(target) and territory and territory.inventory and target.get("inventory"):
		var moved: int = SettlementPartyScript.resolve_food_once(territory.inventory, target.inventory, _record_party)
		if moved > 0:
			target.set_meta("settlement_raid_loss", moved)
	else:
		_record_party["resolved"] = true
	_record_party["phase"] = "back"
	_record_party["travel_left"] = float(_record_party.get("travel_total", 0.0))


func _nomad_pauses_record() -> bool:
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if npc.has_meta("nomad_pregnancy_frozen"):
			return true
	if territory == null or not is_instance_valid(territory):
		return false
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return false
	var clan_key: String = str(clan_name).strip_edges().to_lower()
	for node in tree.get_nodes_in_group("campfires"):
		if node == null or not is_instance_valid(node):
			continue
		if str(node.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		if int(node.get("nomad_state")) != 0:
			return true
	return false


func _player_father_is_alive() -> bool:
	if territory == null or territory.get("player_owned") != true:
		return false
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return false
	var main: Node = tree.get_first_node_in_group("main")
	var player: Node = main.get("player") if main else null
	if player == null or not is_instance_valid(player):
		return false
	var hc: Node = player.get_node_or_null("HealthComponent")
	if hc and hc.get("is_dead") == true:
		return false
	return true


func _park_outside_trips() -> void:
	if roster == null or territory == null or not is_instance_valid(territory):
		return
	var chunks: Array = []
	if territory.has_meta("away_trip_chunks"):
		var stored_chunks: Variant = territory.get_meta("away_trip_chunks")
		if stored_chunks is Array:
			chunks = stored_chunks
	var trips: Array = []
	if territory.has_meta("away_trips"):
		var stored_trips: Variant = territory.get_meta("away_trips")
		if stored_trips is Array:
			trips = stored_trips
	var home: Vector2i = ChunkUtils.get_chunk_coords((territory as Node2D).global_position)
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if npc.has_method("is_dead") and npc.is_dead():
			continue
		var kind: String = str(npc.get_meta("next_job_kind", ""))
		if kind != "chunk" and kind != "hunt":
			continue
		var here: Vector2i = ChunkUtils.get_chunk_coords(npc.global_position)
		if here == home and kind != "chunk":
			continue
		var trip_chunk: Vector2i = here
		var key: String = str(npc.get_meta("next_job_chunk", ""))
		if not key.is_empty():
			var parts: PackedStringArray = key.split(",")
			if parts.size() == 2:
				trip_chunk = Vector2i(int(parts[0]), int(parts[1]))
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid == 0:
			continue
		SettlementPartyScript.mark_away(roster, [mid], true)
		if trip_chunk not in chunks:
			chunks.append(trip_chunk)
		trips.append({"id": mid, "chunk": trip_chunk, "resolved": false})
	territory.set_meta("away_trip_chunks", chunks)
	territory.set_meta("away_trips", trips)


func _resolve_parked_trips() -> void:
	if roster == null or territory == null or not is_instance_valid(territory):
		return
	if not territory.has_meta("away_trips"):
		return
	var stored: Variant = territory.get_meta("away_trips")
	if not (stored is Array):
		return
	var trips: Array = stored
	var blocked: Array = []
	for trip_v in trips:
		if not (trip_v is Dictionary):
			continue
		var trip: Dictionary = trip_v
		if bool(trip.get("resolved", false)):
			continue
		var mid: int = int(trip.get("id", 0))
		var chunk: Vector2i = trip.get("chunk", Vector2i.ZERO) as Vector2i
		var body: Node = null
		for npc in clan_members:
			if npc and is_instance_valid(npc) and SettlementRosterScript.read_member_id(npc) == mid:
				body = npc
				break
		SettlementPartyScript.resolve_unwatched_trip(territory, roster, mid, chunk, body)
		trip["resolved"] = true
	for trip_v in trips:
		if trip_v is Dictionary and not bool((trip_v as Dictionary).get("resolved", false)):
			blocked.append((trip_v as Dictionary).get("chunk", Vector2i.ZERO))
	territory.set_meta("away_trips", trips)
	territory.set_meta("away_trip_chunks", blocked)


func _player_in_sim_wake() -> bool:
	if territory == null or not (territory is Node2D):
		return false
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return false
	var main: Node = tree.get_first_node_in_group("main")
	var player: Node2D = main.get("player") as Node2D if main and main.get("player") != null else null
	if player == null or not is_instance_valid(player):
		return false
	var radius: float = 1200.0
	if WorldGenConfig:
		radius = float(WorldGenConfig.sim_wake_player_radius_px)
	return player.global_position.distance_to((territory as Node2D).global_position) <= radius


func _claim_has_intruder() -> bool:
	return territory != null and territory.has_method("has_village_intruder") and bool(territory.call("has_village_intruder"))


func _own_claim_radius() -> float:
	if territory != null and territory.get("radius") != null:
		return float(territory.get("radius"))
	return 400.0


func _intruder_still_inside() -> bool:
	## The zone list can be empty while a fighter is still standing in the circle.
	return _enemy_fighter_within(_own_claim_radius())


func _enemy_fighter_can_hit_claim() -> bool:
	## A spear reaches past the circle. Hold while that spear can still reach the land claim.
	var reach: float = _own_claim_radius() + ThrowHitResolverScript.SPEAR_RANGE_PX
	return _enemy_fighter_within(reach)


func _enemy_fighter_within(reach: float) -> bool:
	if _claim_has_intruder() and reach + 0.01 >= _own_claim_radius():
		return true
	if territory == null or not is_instance_valid(territory) or not (territory is Node2D):
		return false
	if not territory.has_method("_is_enemy_of_claim"):
		return false
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return false
	var origin: Vector2 = (territory as Node2D).global_position
	for body in tree.get_nodes_in_group("npcs"):
		if body == null or not is_instance_valid(body) or not (body is Node2D):
			continue
		if body.has_method("is_dead") and bool(body.call("is_dead")):
			continue
		var health: Node = body.get_node_or_null("HealthComponent")
		if health != null and bool(health.get("is_dead")):
			continue
		if not bool(territory.call("_is_enemy_of_claim", body)):
			continue
		if origin.distance_to((body as Node2D).global_position) <= reach:
			return true
	return false


func _camp_needs_materialize() -> bool:
	## Bodies are only created when someone is actually here and the people are still asleep.
	if _claim_has_intruder():
		return true
	if not _player_in_sim_wake():
		return false
	if is_dormant:
		return true
	if roster == null:
		return _clan_actors_all_sim_dormant()
	return _asleep_living_count(_sim_awake_member_ids()) > 0


func _sim_awake_member_ids() -> Dictionary:
	var out: Dictionary = {}
	_refresh_clan_members()
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		if npc.has_method("is_sim_dormant") and bool(npc.call("is_sim_dormant")):
			continue
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid != 0:
			out[mid] = true
	return out


func _asleep_living_count(awake: Dictionary) -> int:
	if roster == null:
		return 0
	var count := 0
	for mid in (roster as RefCounted).call("living_person_ids"):
		if not awake.has(int(mid)):
			count += 1
	return count


func _remember_clock_edges() -> void:
	_refresh_clan_members()
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid == 0:
			continue
		var awake: bool = not (npc.has_method("is_sim_dormant") and bool(npc.call("is_sim_dormant")))
		_clock_was_awake[mid] = awake


func _copy_awake_bodies_onto_record() -> void:
	if roster == null:
		return
	var leader_npc: Node = territory.get("owner_npc") if territory and territory.get("owner_npc") != null else null
	_refresh_clan_members()
	var copied: PackedStringArray = PackedStringArray()
	var kept: PackedStringArray = PackedStringArray()
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid != 0 and _dead_member_ids.has(mid):
			continue
		var awake: bool = not (npc.has_method("is_sim_dormant") and bool(npc.call("is_sim_dormant")))
		if awake:
			(roster as RefCounted).upsert_from_live_npc(npc, leader_npc, _dead_member_ids)
			if mid != 0:
				copied.append(str(mid))
		elif mid != 0:
			kept.append(str(mid))
	if copied.size() > 0:
		_emit_handoff_log(",".join(copied), ",".join(kept))
	_remember_clock_edges()


func _handoff_member_clocks(awake: Dictionary) -> void:
	if roster == null:
		return
	var leader_npc: Node = territory.get("owner_npc") if territory and territory.get("owner_npc") != null else null
	_refresh_clan_members()
	var copied: PackedStringArray = PackedStringArray()
	var kept: PackedStringArray = PackedStringArray()
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid == 0 or _dead_member_ids.has(mid):
			continue
		var now_awake: bool = awake.has(mid)
		var seen: bool = _clock_was_awake.has(mid)
		var was_awake: bool = bool(_clock_was_awake.get(mid, false))
		if now_awake and not was_awake and seen:
			_apply_record_member_to_npc(npc)
		elif not now_awake and was_awake:
			(roster as RefCounted).upsert_from_live_npc(npc, leader_npc, _dead_member_ids)
			copied.append(str(mid))
		elif not now_awake and seen:
			kept.append(str(mid))
		_clock_was_awake[mid] = now_awake
	if copied.size() > 0:
		_emit_handoff_log(",".join(copied), ",".join(kept))


func _apply_record_member_to_npc(npc: Node) -> void:
	if roster == null or npc == null or not is_instance_valid(npc):
		return
	var mid: int = SettlementRosterScript.read_member_id(npc)
	var rec: Dictionary = (roster as RefCounted).find_member(mid)
	if rec.is_empty() or not bool(rec.get("alive", false)):
		return
	var fallback: Vector2 = territory.global_position if territory is Node2D else Vector2.ZERO
	var spawn_data: Dictionary = roster.call("to_spawn_data", rec, fallback) as Dictionary
	if npc.has_method("apply_sleep_data"):
		npc.call("apply_sleep_data", spawn_data)


func _pregnancy_timers() -> Dictionary:
	var out: Dictionary = {}
	if roster == null:
		return out
	for m in roster.get("members"):
		if m is Dictionary:
			out[int((m as Dictionary).get("id", 0))] = float((m as Dictionary).get("pregnancy_timer", -1.0))
	return out


func _audit_tick_clean(events: Dictionary, timers_before: Dictionary, awake: Dictionary) -> void:
	var seen: Dictionary = {}
	if roster:
		for m in roster.get("members"):
			if not (m is Dictionary):
				continue
			var rec: Dictionary = m as Dictionary
			if not bool(rec.get("alive", false)):
				continue
			var mid: int = int(rec.get("id", 0))
			if seen.has(mid):
				_emit_dirty("duplicate_member_id", str(mid))
			seen[mid] = true
			if awake.has(mid):
				var before_awake: float = float(timers_before.get(mid, -1.0))
				var after_awake: float = float(rec.get("pregnancy_timer", -1.0))
				if before_awake > 0.0 and absf(after_awake - before_awake) > 0.05:
					_emit_dirty("awake_member_ticked", str(mid))
			var before: float = float(_preg_timer_seen.get(mid, -1.0))
			var after: float = float(rec.get("pregnancy_timer", -1.0))
			if before > 0.0 and after > before + 0.05:
				_emit_dirty("pregnancy_timer_backward", str(mid))
			_preg_timer_seen[mid] = after
	for birth_evt in events.get("births", []):
		if birth_evt is Dictionary:
			var baby_id: int = int((birth_evt as Dictionary).get("baby_id", 0))
			if baby_id != 0 and not seen.has(baby_id):
				_emit_dirty("birth_missing_on_record", str(baby_id))


var _combat_materialize_at: float = -1.0


func materialize_clan_for_combat() -> void:
	## Player character in sim-wake range, or hostile clansmen inside the claim.
	if not territory or not is_instance_valid(territory):
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	var missing_before := _unspawned_people()
	if missing_before.is_empty() and _combat_materialize_at >= 0.0 and now - _combat_materialize_at < 0.5:
		_wake_clan_actors()
		return
	_discard_clan_people_from_sleep_list()
	if roster == null:
		_snapshot_roster_for_dormant()
		_remember_clock_edges()
	var batch: Dictionary = _materialize_people_from_record()
	var still: Array = _unspawned_people()
	if still.is_empty():
		_combat_materialize_at = now
	_wake_clan_actors()
	_remember_clock_edges()
	var pi := _get_playtest_instrumentor()
	if pi and pi.has_method("camp_materialize"):
		pi.call(
			"camp_materialize",
			clan_name,
			int(batch.get("spawned", 0)),
			still.size(),
			int(batch.get("babies_waiting", 0)),
			int(batch.get("hut_fallback", 0))
		)


func _discard_clan_people_from_sleep_list() -> void:
	if NPCSleepManager and NPCSleepManager.has_method("discard_people_for_clan"):
		NPCSleepManager.call("discard_people_for_clan", clan_name)


func _materialize_people_from_record() -> Dictionary:
	if roster == null or not territory or not is_instance_valid(territory):
		return {}
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return {}
	var main: Node = tree.get_first_node_in_group("main")
	var parent: Node = main.get("npcs_container") if main and main.get("npcs_container") != null else territory.get_parent()
	var fallback: Vector2 = territory.global_position if territory is Node2D else Vector2.ZERO
	var herd_before: int = _herd_count()
	var living: Dictionary = {}
	for mid in (roster as RefCounted).call("living_person_ids"):
		living[int(mid)] = (roster as RefCounted).find_member(int(mid))
	var live_by_id: Dictionary = {}
	var duplicate_ids: PackedStringArray = PackedStringArray()
	var removed := 0
	var clan_key: String = str(clan_name).strip_edges().to_lower()
	for npc in tree.get_nodes_in_group("npcs"):
		if npc == null or not is_instance_valid(npc):
			continue
		if str(npc.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid == 0 or not living.has(mid):
			if not living.is_empty():
				removed += 1
				npc.queue_free()
			continue
		var listed: Dictionary = living[mid] as Dictionary
		if bool(listed.get("away", false)):
			live_by_id[mid] = npc
			continue
		if live_by_id.has(mid):
			duplicate_ids.append(str(mid))
			removed += 1
			npc.queue_free()
			continue
		live_by_id[mid] = npc
	var spawned := 0
	var babies_waiting := 0
	var hut_fallback := 0
	var missing: PackedStringArray = PackedStringArray()
	var order: Array = _materialize_order(living)
	for mid in order:
		var rec: Dictionary = living[mid] as Dictionary
		if not SettlementPartyScript.should_spawn_at_claim(rec):
			continue
		var body: Node = live_by_id.get(mid, null) as Node
		if body and is_instance_valid(body):
			var spawn_data: Dictionary = roster.call("to_spawn_data", rec, fallback) as Dictionary
			if body.has_method("apply_sleep_data"):
				body.call("apply_sleep_data", spawn_data)
			_emit_materialize_member(int(mid), rec, true)
			continue
		if str(rec.get("type", "")) == "baby" and not _mother_is_present(rec, live_by_id, living):
			babies_waiting += 1
			continue
		if spawned >= MATERIALIZE_PER_CALL:
			missing.append(str(int(mid)))
			continue
		var spawn_data_new: Dictionary = roster.call("to_spawn_data", rec, fallback) as Dictionary
		if main and parent is Node2D and main.has_method("spawn_npc_from_sleep_data"):
			main.call("spawn_npc_from_sleep_data", spawn_data_new, parent)
			spawned += 1
			body = _find_spawned_member(tree, int(mid))
			if body:
				live_by_id[int(mid)] = body
				hut_fallback += _bind_saved_hut(body, rec)
			_emit_materialize_member(int(mid), rec, true)
		else:
			missing.append(str(int(mid)))
	var herd_after: int = _herd_count()
	_emit_materialize_log(spawned, removed, ",".join(missing), ",".join(duplicate_ids), herd_before, herd_after)
	if not missing.is_empty() or not duplicate_ids.is_empty() or herd_after != herd_before:
		if herd_after != herd_before:
			_emit_dirty("herd_changed", "%d->%d" % [herd_before, herd_after])
	return {"spawned": spawned, "babies_waiting": babies_waiting, "hut_fallback": hut_fallback}


func _unspawned_people() -> Array:
	var out: Array = []
	if roster == null or territory == null or not is_instance_valid(territory):
		return out
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return out
	var live: Dictionary = {}
	var clan_key: String = str(clan_name).strip_edges().to_lower()
	for npc in tree.get_nodes_in_group("npcs"):
		if npc == null or not is_instance_valid(npc) or npc.is_queued_for_deletion():
			continue
		if str(npc.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		var mid: int = SettlementRosterScript.read_member_id(npc)
		if mid != 0:
			live[mid] = true
	for mid in (roster as RefCounted).call("living_person_ids"):
		var rec: Dictionary = (roster as RefCounted).find_member(int(mid))
		if rec.is_empty() or not SettlementPartyScript.should_spawn_at_claim(rec):
			continue
		if not live.has(int(mid)):
			out.append(int(mid))
	return out


func _materialize_order(living: Dictionary) -> Array:
	var adults: Array = []
	var babies: Array = []
	for mid in living.keys():
		var rec: Dictionary = living[mid] as Dictionary
		if str(rec.get("type", "")) == "baby":
			babies.append(mid)
		else:
			adults.append(mid)
	adults.append_array(babies)
	return adults


func _mother_is_present(rec: Dictionary, live_by_id: Dictionary, living: Dictionary) -> bool:
	var mother_id: int = int(rec.get("mother_id", 0))
	if mother_id != 0 and live_by_id.has(mother_id) and is_instance_valid(live_by_id[mother_id]):
		return true
	var mother_name := str(rec.get("mother_name", ""))
	if mother_name == "":
		return false
	for mid in living.keys():
		var other: Dictionary = living[mid] as Dictionary
		if str(other.get("name", "")) != mother_name:
			continue
		return live_by_id.has(mid) and is_instance_valid(live_by_id[mid])
	return false


func _find_spawned_member(tree: SceneTree, member_id: int) -> Node:
	if tree == null:
		return null
	for npc in tree.get_nodes_in_group("npcs"):
		if npc and is_instance_valid(npc) and SettlementRosterScript.read_member_id(npc) == member_id:
			return npc
	return null


func _bind_saved_hut(body: Node, rec: Dictionary) -> int:
	if str(rec.get("type", "")) != "woman" or body == null or OccupationSystem == null:
		return 0
	if not OccupationSystem.has_method("force_assign"):
		return 0
	var hut := _hut_by_net_id(str(rec.get("home_hut_id", "")))
	var fallback := 0
	if hut == null:
		hut = _free_living_hut()
		fallback = 1 if hut != null else 0
	if hut != null:
		OccupationSystem.call("force_assign", body, hut, 0, "woman")
	return fallback


func _hut_by_net_id(hut_net_id: String) -> Node:
	if hut_net_id == "" or ClaimBuildingIndex == null or territory == null:
		return null
	for building in ClaimBuildingIndex.get_buildings_in_claim(territory):
		if building and is_instance_valid(building) and str(building.get_meta("hut_net_id", "")) == hut_net_id:
			return building
	return null


func _free_living_hut() -> Node:
	if ClaimBuildingIndex == null or territory == null:
		return null
	for building in ClaimBuildingIndex.get_buildings_in_claim(territory):
		if building == null or not is_instance_valid(building):
			continue
		if int(building.get("building_type")) != int(ResourceData.ResourceType.LIVING_HUT):
			continue
		if building.has_method("is_occupied") and bool(building.call("is_occupied")):
			continue
		return building
	return null


func _write_record_places() -> void:
	if roster == null or territory == null or not (territory is Node2D):
		return
	var center: Vector2 = (territory as Node2D).global_position
	var radius: float = float(territory.get("radius")) if territory.get("radius") != null else 400.0
	var fighters: Array = []
	var women: Array = []
	var babies: Array = []
	for member in roster.members:
		if not (member is Dictionary):
			continue
		var rec: Dictionary = member as Dictionary
		if not bool(rec.get("alive", false)) or bool(rec.get("away", false)):
			continue
		match str(rec.get("type", "")):
			"woman":
				women.append(rec)
			"baby":
				babies.append(rec)
			"clansman", "caveman", "leader":
				fighters.append(rec)
	var defender_n := 0
	if fighters.size() >= 2:
		defender_n = maxi(1, int(fighters.size() / 4.0))
	var hut_at: Dictionary = {}
	if ClaimBuildingIndex:
		for building in ClaimBuildingIndex.get_buildings_in_claim(territory):
			if building and is_instance_valid(building) and building.has_meta("hut_net_id"):
				hut_at[str(building.get_meta("hut_net_id"))] = building
	for i in fighters.size():
		var rec: Dictionary = fighters[i] as Dictionary
		var angle := TAU * float(i) / float(maxi(fighters.size(), 1))
		if i < defender_n:
			rec["place_role"] = "defender"
			rec["position"] = center + Vector2(cos(angle), sin(angle)) * radius * 0.9
		else:
			rec["place_role"] = "gatherer"
			rec["position"] = center + Vector2(cos(angle), sin(angle)) * 900.0
	for rec in women:
		var row: Dictionary = rec as Dictionary
		row["place_role"] = "woman"
		var hut: Node = hut_at.get(str(row.get("home_hut_id", "")), null) as Node
		if hut is Node2D:
			row["position"] = (hut as Node2D).global_position + Vector2(16, 0)
		else:
			row["position"] = center + Vector2(48, 0)
	for rec in babies:
		var row: Dictionary = rec as Dictionary
		row["place_role"] = "baby"
		var mother_pos: Vector2 = center
		var mother_id: int = int(row.get("mother_id", 0))
		var placed := false
		for woman in women:
			var w: Dictionary = woman as Dictionary
			if int(w.get("id", 0)) == mother_id or (mother_id == 0 and str(w.get("name", "")) == str(row.get("mother_name", "")) and str(row.get("mother_name", "")) != ""):
				mother_pos = w.get("position", center) as Vector2
				placed = true
				break
		row["position"] = mother_pos + Vector2(12, 8) if placed else center + Vector2(48, 12)


func _herd_count() -> int:
	if territory == null or not is_instance_valid(territory):
		return 0
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return 0
	var clan_key: String = str(clan_name).strip_edges().to_lower()
	var count := 0
	for npc in tree.get_nodes_in_group("npcs"):
		if npc == null or not is_instance_valid(npc):
			continue
		if str(npc.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		var ntype: String = str(npc.get("npc_type"))
		if ntype == "sheep" or ntype == "goat":
			count += 1
	return count


func _wake_clan_actors() -> void:
	if not territory or not is_instance_valid(territory):
		return
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return
	var clan_key: String = str(clan_name).strip_edges().to_lower()
	for npc in tree.get_nodes_in_group("npcs"):
		if npc == null or not is_instance_valid(npc):
			continue
		if str(npc.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		if npc.has_method("set_sim_dormant"):
			npc.call("set_sim_dormant", false)
		if HostileEntityIndex:
			HostileEntityIndex.register(npc)


func _clan_actors_all_sim_dormant() -> bool:
	_refresh_clan_members()
	if clan_members.is_empty():
		return false
	var saw_actor := false
	for npc in clan_members:
		if npc == null or not is_instance_valid(npc):
			continue
		if not SettlementRosterScript.is_person_type(str(npc.get("npc_type"))):
			continue
		if npc.is_in_group("player"):
			return false
		if not npc.has_method("is_sim_dormant"):
			return false
		saw_actor = true
		if not bool(npc.call("is_sim_dormant")):
			return false
	return saw_actor


func _session_log_enabled() -> bool:
	if territory == null or not is_instance_valid(territory):
		return false
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return false
	var main: Node = tree.get_first_node_in_group("main")
	return main != null and main.has_method("_session_ai_clan_instrument_active") and bool(main.call("_session_ai_clan_instrument_active"))


func _emit_record_log(tag: String, elapsed: float) -> void:
	if not _session_log_enabled():
		return
	var counts: Dictionary = record_counts()
	var food_total := 0
	if territory and territory.inventory:
		food_total = _count_claim_food(territory.inventory)
	print(
		"AI_CLAN_RECORD tag=%s clan=%s brain_dormant=%d elapsed=%.2f women=%d pregnant=%d babies=%d clansmen=%d births=%d food_total=%d member_ids=%s"
		% [
			tag,
			clan_name,
			1 if is_dormant else 0,
			elapsed,
			int(counts.get("women", 0)),
			int(counts.get("pregnant", 0)),
			int(counts.get("babies", 0)),
			int(counts.get("clansmen", 0)),
			int(counts.get("births", 0)),
			food_total,
			str(counts.get("member_ids", "")),
		]
	)


func _emit_tick_log(elapsed: float, asleep: int, awake: int, hunt: bool) -> void:
	if not _session_log_enabled():
		return
	print(
		"AI_CLAN_TICK clan=%s elapsed=%.2f asleep=%d awake=%d hunt=%d"
		% [clan_name, elapsed, asleep, awake, 1 if hunt else 0]
	)


func _emit_materialize_log(spawned: int, removed: int, missing_ids: String, duplicate_ids: String, herd_before: int, herd_after: int) -> void:
	if not _session_log_enabled():
		return
	print(
		"AI_CLAN_MATERIALIZE clan=%s spawned=%d removed=%d missing_ids=%s duplicate_ids=%s herd_before=%d herd_after=%d"
		% [clan_name, spawned, removed, missing_ids, duplicate_ids, herd_before, herd_after]
	)


func _emit_materialize_member(member_id: int, rec: Dictionary, copied: bool) -> void:
	if not _session_log_enabled():
		return
	print(
		"AI_CLAN_MATERIALIZE_MEMBER clan=%s member_id=%d age=%.1f hunger=%.1f pregnancy_timer=%.1f copied=%d"
		% [
			clan_name,
			member_id,
			float(rec.get("age", 0.0)),
			float(rec.get("hunger", 0.0)),
			float(rec.get("pregnancy_timer", -1.0)),
			1 if copied else 0,
		]
	)


func _emit_handoff_log(copied_ids: String, kept_ids: String) -> void:
	if not _session_log_enabled():
		return
	print("AI_CLAN_HANDOFF clan=%s copied_ids=%s kept_ids=%s" % [clan_name, copied_ids, kept_ids])


func _emit_dirty(reason: String, detail: String) -> void:
	print("AI_CLAN_DIRTY clan=%s reason=%s detail=%s" % [clan_name, reason, detail])
func _refresh_dormant_food_metrics(settlement_roster: RefCounted) -> void:
	if not territory or not territory.inventory or settlement_roster == null:
		return
	clan_metrics["population"] = int(settlement_roster.call("get_population"))
	var pantry: Dictionary = ClanFoodBufferScript.compute(territory, settlement_roster, [])
	clan_metrics["food_total"] = int(pantry.get("food_total", 0))
	clan_metrics["calories_in_storage"] = int(pantry.get("calories_in_storage", 0))
	clan_metrics["calories_daily_need"] = int(pantry.get("calories_daily_need", 0))
	clan_metrics["food_days_buffer"] = float(pantry.get("pantry_days", 0.0))
	clan_metrics["calories_days_buffer"] = clan_metrics["food_days_buffer"]
	ClanFoodBufferScript.publish_to_claim(territory, pantry)
	_publish_workforce_mode()


func _note_session_edible(events: Dictionary) -> void:
	const EDIBLE: Array[String] = ["berries", "grain", "nuts", "bugs"]
	for gathered in events.get("gathered", []):
		if not (gathered is Dictionary):
			continue
		var key: String = str((gathered as Dictionary).get("resource_key", ""))
		if key in EDIBLE:
			_session_edible_gathered += int((gathered as Dictionary).get("count", 0))


func session_activity() -> Dictionary:
	var away := 0
	if roster:
		for m in roster.get("members"):
			if m is Dictionary and bool((m as Dictionary).get("alive", false)) and bool((m as Dictionary).get("away", false)):
				away += 1
	return {
		"edible": _session_edible_gathered,
		"hunts": _session_hunts,
		"raids": _session_raids,
		"away": away,
		"party": str(_record_party.get("kind", "")),
	}


func _count_settlement_food_gathered(events: Dictionary) -> int:
	const FOOD_KEYS: Array[String] = ["berries", "grain", "nuts", "bugs", "fiber"]
	var total := 0
	for gathered in events.get("gathered", []):
		if not (gathered is Dictionary):
			continue
		var g: Dictionary = gathered as Dictionary
		var key: String = str(g.get("resource_key", ""))
		if key in FOOD_KEYS:
			total += int(g.get("count", 0))
	for produced in events.get("produced", []):
		if not (produced is Dictionary):
			continue
		var p: Dictionary = produced as Dictionary
		var item_type: int = int(p.get("item_type", -1))
		if item_type in ResourceData.EDIBLE_FOOD_TYPES:
			total += int(p.get("count", 1))
	var hunt: Dictionary = events.get("hunt", {}) as Dictionary
	if bool(hunt.get("hunted", false)):
		var loot: Dictionary = hunt.get("loot", {}) as Dictionary
		total += int(loot.get("meat", 0))
	return total


func _count_claim_food(inventory: InventoryData) -> int:
	return ClanFoodBufferScript.count_edible_items(inventory)


func _log_settlement_events(events: Dictionary, _pop_before: int, _food_before: int) -> void:
	if territory and is_instance_valid(territory):
		var main_b: Node = territory.get_tree().get_first_node_in_group("main") if territory.get_tree() else null
		if main_b and main_b.has_method("register_session_ai_clan_repro"):
			for birth_evt in events.get("births", []):
				if birth_evt is Dictionary:
					var born: Dictionary = birth_evt as Dictionary
					main_b.register_session_ai_clan_repro(clan_name, "birth", str(born.get("mother_name", "?")), {
						"baby": str(born.get("baby_name", "?")),
						"baby_id": int(born.get("baby_id", 0)),
						"source": "settlement",
					})
	var pi = _get_playtest_instrumentor()
	if not pi or not pi.is_enabled():
		return
	for fed in events.get("fed", []):
		if fed is Dictionary and pi.has_method("settlement_member_fed"):
			pi.settlement_member_fed(clan_name, int(fed.get("id", -1)), str(fed.get("type", "?")), int(fed.get("calories", 0)))
	for died in events.get("died", []):
		if died is Dictionary and pi.has_method("settlement_member_starved"):
			pi.settlement_member_starved(clan_name, int(died.get("id", -1)), str(died.get("type", "?")), str(died.get("name", "")))
	for produced in events.get("produced", []):
		if produced is Dictionary and pi.has_method("settlement_passive_produced"):
			pi.settlement_passive_produced(
				clan_name,
				str(produced.get("building_type", "?")),
				int(produced.get("item_type", -1)),
				int(produced.get("count", 1))
			)
	var wood_burned: int = int(events.get("burned_wood", 0))
	if wood_burned > 0 and pi.has_method("settlement_wood_burned"):
		pi.settlement_wood_burned(clan_name, wood_burned)
	var biome: String = str(events.get("biome", ""))
	for gathered in events.get("gathered", []):
		if gathered is Dictionary and pi.has_method("settlement_gather_completed"):
			var g: Dictionary = gathered as Dictionary
			pi.settlement_gather_completed(
				clan_name,
				str(g.get("resource_key", "?")),
				int(g.get("count", 0)),
				biome,
				bool(g.get("carryover", false))
			)
	for dep in events.get("depleted", []):
		if dep is Dictionary and pi.has_method("settlement_chunk_depleted"):
			var d: Dictionary = dep as Dictionary
			pi.settlement_chunk_depleted(
				Vector2i(int(d.get("chunk_x", 0)), int(d.get("chunk_y", 0))),
				str(d.get("resource_key", "?")),
				int(d.get("remaining", 0))
			)
	for produced in events.get("produced", []):
		if produced is Dictionary and str((produced as Dictionary).get("building_type", "")) == "oven":
			if pi.has_method("settlement_oven_produced"):
				pi.settlement_oven_produced(clan_name, int((produced as Dictionary).get("count", 1)))
	var hunt: Dictionary = events.get("hunt", {}) as Dictionary
	if not hunt.is_empty():
		if bool(hunt.get("hunted", false)):
			var loot: Dictionary = hunt.get("loot", {}) as Dictionary
			if pi.has_method("settlement_hunt_completed"):
				pi.settlement_hunt_completed(
					clan_name,
					str(hunt.get("prey_type", "?")),
					int(loot.get("meat", 0)),
					int(loot.get("hide", 0)),
					int(loot.get("bone", 0))
				)
			if pi.has_method("settlement_prey_despawned"):
				pi.settlement_prey_despawned(
					clan_name,
					str(hunt.get("prey_type", "?")),
					int(hunt.get("chunk_x", 0)),
					int(hunt.get("chunk_y", 0))
				)
		elif pi.has_method("settlement_hunt_skipped") and not str(hunt.get("skip_reason", "")).is_empty():
			pi.settlement_hunt_skipped(clan_name, str(hunt.get("skip_reason", "")))
	var slaughter: Dictionary = events.get("slaughter", {}) as Dictionary
	if not slaughter.is_empty():
		if bool(slaughter.get("slaughtered", false)):
			var s_loot: Dictionary = slaughter.get("loot", {}) as Dictionary
			if pi.has_method("settlement_slaughter_completed"):
				pi.settlement_slaughter_completed(
					clan_name,
					str(slaughter.get("animal_type", "?")),
					str(slaughter.get("animal_name", "?")),
					int(s_loot.get("meat", 0)),
					int(s_loot.get("hide", 0)),
					int(s_loot.get("bone", 0))
				)
		elif pi.has_method("settlement_slaughter_skipped") and not str(slaughter.get("skip_reason", "")).is_empty():
			pi.settlement_slaughter_skipped(clan_name, str(slaughter.get("skip_reason", "")))
	for regen in events.get("regen", []):
		if regen is Dictionary and pi.has_method("settlement_regen_completed"):
			var r: Dictionary = regen as Dictionary
			pi.settlement_regen_completed(
				clan_name,
				str(r.get("resource_key", "?")),
				int(r.get("before", 0)),
				int(r.get("after", 0)),
				int(r.get("cap", 0))
			)
	for birth in events.get("births", []):
		if not (birth is Dictionary):
			continue
		var b: Dictionary = birth as Dictionary
		if pi and pi.has_method("settlement_birth"):
			pi.settlement_birth(
				clan_name,
				str(b.get("mother_name", "?")),
				str(b.get("baby_name", "?")),
				str(b.get("father_name", "?"))
			)
	for started in events.get("pregnancies_started", []):
		if started is Dictionary and pi.has_method("settlement_pregnancy_started"):
			var s: Dictionary = started as Dictionary
			pi.settlement_pregnancy_started(
				clan_name,
				str(s.get("mother_name", "?")),
				str(s.get("father_name", "?"))
			)
	for cancelled in events.get("pregnancies_cancelled", []):
		if cancelled is Dictionary and pi.has_method("settlement_pregnancy_cancelled"):
			var c: Dictionary = cancelled as Dictionary
			pi.settlement_pregnancy_cancelled(
				clan_name,
				str(c.get("mother_name", "?")),
				str(c.get("reason", "?"))
			)
	for blocked in events.get("births_blocked", []):
		if blocked is Dictionary and pi.has_method("settlement_birth_blocked"):
			var bl: Dictionary = blocked as Dictionary
			pi.settlement_birth_blocked(
				clan_name,
				str(bl.get("mother_name", "?")),
				str(bl.get("reason", "?"))
			)
	for grew in events.get("grew_up", []):
		if grew is Dictionary and pi.has_method("settlement_baby_grew"):
			pi.settlement_baby_grew(clan_name, str((grew as Dictionary).get("name", "?")))
	for reassigned in events.get("husband_reassigned", []):
		if reassigned is Dictionary and pi.has_method("settlement_husband_reassigned"):
			var r: Dictionary = reassigned as Dictionary
			pi.settlement_husband_reassigned(
				clan_name,
				str(r.get("mother_name", "?")),
				str(r.get("old_father_name", "?")),
				str(r.get("new_father_name", "?")),
				str(r.get("reason", "?"))
			)

# === State Evaluation ===

const MIN_CLANSMEN_FOR_BRAIN: int = 2  # Defender/searcher assignments only when 2+ cavemen (single caveman stays free to herd/gather)
## No defender quota until this many cavemen/clansmen (everyone works first). RAID + player emergency defend bypass.
const MIN_FIGHTERS_BEFORE_DEFEND: int = 4

func _evaluate_clan_state() -> void:
	"""Evaluate the current state of the clan."""
	_last_evaluation_time = Time.get_ticks_msec() / 1000.0
	
	_begin_evaluation_snapshot()
	# Refresh cached data
	_refresh_clan_members()
	_update_survival_mode()
	_refresh_resource_status()
	
	# Metric-driven: populate clan_metrics and economic weights
	_evaluate_metrics()
	_update_productivity_rates()
	_update_economic_weights()
	
	var is_player_clan: bool = territory and territory.get("player_owned") == true
	var in_emergency: bool = player_emergency_defend or alert_level >= AlertLevel.RAID
	
	_refresh_nearby_enemies()
	
	# Milestone buildings: AI territories (campfire + land claim)
	if not is_player_clan:
		_evaluate_milestone_buildings()
	
	# ClanBrain assignments: single caveman stays free EXCEPT during emergency (player or NPC)
	if cavemen.size() < MIN_CLANSMEN_FOR_BRAIN and not in_emergency:
		if territory:
			territory.set_meta("breeding_females", clan_metrics["breeding_females"])
			territory.set_meta("defender_quota", 0)
			var to_evict: Array = []
			for d in territory.assigned_defenders:
				if is_instance_valid(d):
					to_evict.append(d)
			for d in to_evict:
				d.set("defend_target", null)
				territory.remove_defender(d)
			territory._prune_defenders()
			# Player camp: every grown man may go get a wife. The human is not in that list.
			# AI: sons only. The founding caveman is not an extra herder.
			if is_player_clan:
				territory.set_meta("searcher_quota", maxi(cavemen.size(), 0))
				territory.set_meta("max_active_herders", maxi(cavemen.size(), 0))
				territory.set_meta("defenders_can_search", cavemen.size() > 0)
			elif cavemen.size() == 1:
				var sons: int = _pace_herder_count()
				territory.set_meta("searcher_quota", sons)
				territory.set_meta("max_active_herders", sons)
				territory.set_meta("defenders_can_search", sons > 0)
			else:
				territory.set_meta("searcher_quota", 0)
				territory.set_meta("defenders_can_search", false)
			territory._prune_searchers()
		# Production economy still runs for woman-only / single-fighter clans (harness + early game).
		_evaluate_resource_allocation()
		# Log evaluation even for small clans (instrumentation)
		_log_evaluation_snapshot()
		_clan_brain_debug_print()
		if OS.is_debug_build():
			_assert_clan_brain_invariants()
		return
	
	# Threat + pressures: same neighbor/threat bookkeeping for player and AI (NPC raids still gated elsewhere)
	_calculate_threat_level()
	_update_pressures()
	
	# Phase 2: Update defender assignments
	_update_defender_assignments()
	
	# Phase 4: Update searcher assignments
	_update_searcher_assignments()
	
	# Production economy: abundance + work requests (campfire Tier 1 + land claim Tier 2)
	_evaluate_resource_allocation()
	
	# Instrumentation: log full evaluation snapshot
	_log_evaluation_snapshot()
	_clan_brain_debug_print()
	
	if OS.is_debug_build():
		_assert_clan_brain_invariants()
		_assert_work_request_invariants()

func _update_survival_mode() -> void:
	"""Low fighter count: skip offensive brain (hunt/raid in update + strategies); max herd/search via quota paths."""
	if not territory:
		return
	if territory.get("player_owned") == true:
		if territory.has_meta("survival_mode"):
			territory.remove_meta("survival_mode")
		_is_survival_mode = false
		return
	var pop: int = _record_home_fighters() if roster != null else cavemen.size()
	var want: bool = pop > 0 and pop < SURVIVAL_MODE_THRESHOLD
	if want == _is_survival_mode:
		territory.set_meta("survival_mode", want)
		return
	_is_survival_mode = want
	territory.set_meta("survival_mode", want)
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("survival_mode_changed"):
			pi.survival_mode_changed(clan_name, want, pop)
	if want:
		if is_hunting():
			_cancel_hunt("survival_mode")
		if is_raiding():
			_cancel_raid("survival_mode")

func _assert_clan_brain_invariants() -> void:
	if not OS.is_debug_build() or not territory:
		return
	var dq: int = int(territory.get_meta("defender_quota", 0))
	var sq: int = int(territory.get_meta("searcher_quota", 0))
	var n: int = cavemen.size()
	if dq < 0 or sq < 0:
		_report_clan_brain_invariant_failed("negative quota defender=%d searcher=%d" % [dq, sq])
	if dq > n:
		_report_clan_brain_invariant_failed("defender_quota(%d) > cavemen(%d)" % [dq, n])
	if sq > n:
		_report_clan_brain_invariant_failed("searcher_quota(%d) > cavemen(%d)" % [sq, n])
	if dq + sq > n:
		_report_clan_brain_invariant_failed("defender_quota+searcher_quota(%d+%d) > cavemen(%d)" % [dq, sq, n])
	for d in territory.assigned_defenders:
		if not is_instance_valid(d):
			_report_clan_brain_invariant_failed("invalid Node ref in assigned_defenders")
			break

func _report_clan_brain_invariant_failed(message: String) -> void:
	push_error("ClanBrain invariant failed (%s): %s" % [clan_name, message])
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("clan_brain_invariant_failed"):
			pi.clan_brain_invariant_failed(clan_name, message)

func _begin_evaluation_snapshot() -> void:
	_npc_snapshot.clear()
	if not territory or not territory.get_tree():
		return
	_npc_snapshot = territory.get_tree().get_nodes_in_group("npcs")

func _update_productivity_rates() -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	if _productivity_sample_time <= 0.0:
		_productivity_sample_time = now
		_prev_food_total_sample = clan_metrics.get("food_total", 0)
		_prev_herd_value_sample = clan_metrics.get("herd_value", 0)
		return
	var dt: float = now - _productivity_sample_time
	if dt < 0.25:
		return
	var ft: int = clan_metrics.get("food_total", 0)
	var hv: int = clan_metrics.get("herd_value", 0)
	var food_rate: float = float(ft - _prev_food_total_sample) / dt
	var herd_rate: float = float(hv - _prev_herd_value_sample) / dt
	_prev_food_total_sample = ft
	_prev_herd_value_sample = hv
	_productivity_sample_time = now
	if not territory:
		return
	var tree = territory.get_tree() if territory else null
	if not tree:
		return
	var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("productivity_report"):
		pi.productivity_report(
			clan_name,
			food_rate,
			herd_rate,
			clan_metrics.get("population", 0),
			clan_metrics.get("food_days_buffer", 0.0),
			clan_metrics.get("calories_in_storage", 0),
			clan_metrics.get("calories_daily_need", 0),
			clan_metrics.get("calories_days_buffer", 0.0)
		)

func _clan_brain_debug_print() -> void:
	var tree = territory.get_tree() if territory else null
	if not tree:
		return
	var dc = tree.root.get_node_or_null("DebugConfig")
	if not dc or dc.get("clan_brain_debug") != true:
		return
	print("[ClanBrainDebug] %s strat=%s alert=%s cave=%d hunt=%s raid=%s aoh=%d" % [
		clan_name,
		StrategicState.keys()[strategic_state],
		AlertLevel.keys()[alert_level],
		cavemen.size(),
		HuntIntentState.keys()[hunt_intent["state"]],
		RaidState.keys()[raid_intent["state"]],
		territory.get_huntables_in_aoh().size() if territory and territory.has_method("get_huntables_in_aoh") else 0
	])

func _log_evaluation_snapshot() -> void:
	"""Log comprehensive ClanBrain state for debugging."""
	var tree = territory.get_tree() if territory else null
	if not tree:
		return
	var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
	if not pi or not pi.is_enabled() or not pi.has_method("clan_brain_eval"):
		return
	
	var territory_class: String = "Node2D"
	if territory:
		if territory is LandClaim:
			territory_class = "LandClaim"
		elif territory is Campfire:
			territory_class = "Campfire"
	var nearby_enemy_campfires: int = 0
	for _ne in nearby_enemy_claims:
		if _ne is Campfire:
			nearby_enemy_campfires += 1
	var freeze_reason: String = ""
	if territory and territory.has_meta("defender_quota_freeze_reason"):
		freeze_reason = str(territory.get_meta("defender_quota_freeze_reason"))
	var pref_ratio: float = 0.0
	if territory and territory.get("player_defend_ratio") != null:
		pref_ratio = clampf(float(territory.get("player_defend_ratio")), 0.0, 1.0)
	var metrics: Dictionary = {
		"strategic_state": StrategicState.keys()[strategic_state],
		"alert_level": AlertLevel.keys()[alert_level],
		"threat_level": snappedf(threat_level, 0.01),
		"cavemen": cavemen.size(),
		"clan_members": clan_members.size(),
		"breeding_females": clan_metrics.get("breeding_females", 0),
		"food_total": clan_metrics.get("food_total", 0),
		"food_days_buffer": snappedf(clan_metrics.get("food_days_buffer", 0.0), 0.1),
		"calories_in_storage": clan_metrics.get("calories_in_storage", 0),
		"calories_daily_need": clan_metrics.get("calories_daily_need", 0),
		"calories_days_buffer": snappedf(clan_metrics.get("calories_days_buffer", 0.0), 0.1),
		"defender_quota": territory.get_meta("defender_quota", 0) if territory else 0,
		"defender_count": get_current_defender_count(),
		"searcher_quota": territory.get_meta("searcher_quota", 0) if territory else 0,
		"searcher_count": get_current_searcher_count(),
		"defend_pressure": snappedf(defend_pressure, 0.01),
		"search_pressure": snappedf(search_pressure, 0.01),
		"gather_pressure": snappedf(gather_pressure, 0.01),
		"raid_state": RaidState.keys()[raid_intent["state"]],
		"raid_pressure": snappedf(_raid_pressure, 0.01),
		"hunt_state": HuntIntentState.keys()[hunt_intent["state"]],
		"huntables_in_aoh": territory.get_huntables_in_aoh().size() if territory and territory.has_method("get_huntables_in_aoh") else 0,
		"productivity_mode": productivity_mode,
		"nearby_enemies": nearby_enemy_claims.size(),
		"nearby_enemy_campfires": nearby_enemy_campfires,
		"territory_class": territory_class,
		"brain_mode": brain_mode,
		"player_owned": territory.get("player_owned") == true if territory else false,
		"player_defend_ratio": snappedf(pref_ratio, 0.01),
		"defender_quota_freeze_reason": freeze_reason,
		"survival_mode": _is_survival_mode,
		"work_requests_pending": _count_work_requests_by_state("PENDING"),
		"work_requests_active": _count_work_requests_by_state("CLAIMED") + _count_work_requests_by_state("IN_PROGRESS"),
		"build_requests_pending": _count_build_requests_by_state("PENDING"),
		"build_requests_active": _count_build_requests_by_state("CLAIMED") + _count_build_requests_by_state("IN_PROGRESS"),
		"workforce_mode": WorkforceMode.keys()[workforce_mode],
		"gather_count": _count_fighters_in_fsm("gather"),
		"combat_count": _count_fighters_in_fsm("combat"),
		"wander_count": _count_fighters_in_fsm("wander"),
	}
	pi.clan_brain_eval(clan_name, metrics)


func _count_fighters_in_fsm(state_name: String) -> int:
	var n: int = 0
	for c in cavemen:
		if c == null or not is_instance_valid(c):
			continue
		var fsm_n: Node = c.get_node_or_null("FSM")
		if fsm_n and str(fsm_n.get("current_state_name")) == state_name:
			n += 1
	return n

func recount_fighters_for_proof() -> void:
	_npc_snapshot.clear()
	_refresh_clan_members()


func _refresh_clan_members() -> void:
	"""Refresh the list of clan members."""
	clan_members.clear()
	cavemen.clear()
	
	if not territory:
		return
	
	var main = territory.get_tree().get_first_node_in_group("main") if territory.get_tree() else null
	if not main:
		return
	
	var all_npcs: Array = _npc_snapshot
	if all_npcs.is_empty() and territory.get_tree():
		all_npcs = territory.get_tree().get_nodes_in_group("npcs")
	
	for npc in all_npcs:
		if not is_instance_valid(npc):
			continue
		
		# Get NPC's clan name
		var npc_clan: String = ""
		if npc.has_method("get_clan_name"):
			npc_clan = npc.get_clan_name()
		else:
			var clan_prop = npc.get("clan_name")
			npc_clan = clan_prop as String if clan_prop != null else ""
		
		# Check if NPC belongs to this clan (case-insensitive so babies aren't excluded by casing)
		if npc_clan.to_lower() == clan_name.to_lower():
			clan_members.append(npc)
			
			# Track cavemen/clansmen separately (fighters/workers)
			var npc_type: String = npc.get("npc_type") if "npc_type" in npc else ""
			if npc_type == "caveman" or npc_type == "clansman":
				cavemen.append(npc)


func _food_per_capita_per_sim_day() -> float:
	if BalanceConfig and BalanceConfig.has_method("get_food_per_capita_per_sim_day"):
		return BalanceConfig.get_food_per_capita_per_sim_day()
	return FOOD_PER_DAY_PROXY_FALLBACK


func _food_buffer_target_days() -> float:
	if ClanBrainTuningConfig:
		return ClanBrainTuningConfig.get_food_buffer_target_days()
	if BalanceConfig:
		return maxf(float(BalanceConfig.clan_food_buffer_target_days), 0.25)
	return 1.0


func _food_buffer_critical_days() -> float:
	if ClanBrainTuningConfig:
		return ClanBrainTuningConfig.get_food_buffer_critical_days()
	if BalanceConfig:
		return maxf(float(BalanceConfig.clan_food_buffer_critical_days), 0.1)
	return 0.5


func _compute_workforce_mode() -> WorkforceMode:
	var fdb: float = clan_metrics.get("food_days_buffer", 99.0)
	if fdb < _food_buffer_critical_days():
		return WorkforceMode.STARVING
	if fdb < _food_buffer_target_days():
		return WorkforceMode.BALANCED
	return WorkforceMode.GROWTH


func _publish_workforce_mode() -> void:
	workforce_mode = _compute_workforce_mode()
	if not territory:
		return
	territory.set_meta("workforce_mode", WorkforceMode.keys()[workforce_mode])
	territory.set_meta("food_buffer_critical", workforce_mode == WorkforceMode.STARVING)


func _workforce_searcher_cap(n_fighters: int) -> int:
	if n_fighters <= 0:
		return 0
	match workforce_mode:
		WorkforceMode.STARVING:
			var frac: float = 0.34
			if ClanBrainTuningConfig:
				frac = float(ClanBrainTuningConfig.starving_max_searcher_fraction)
			return maxi(1, int(ceil(float(n_fighters) * frac)))
		WorkforceMode.BALANCED:
			var frac_b: float = 0.67
			if ClanBrainTuningConfig:
				frac_b = float(ClanBrainTuningConfig.balanced_max_searcher_fraction)
			return maxi(1, int(ceil(float(n_fighters) * frac_b)))
	return n_fighters


func _workforce_herder_cap(base_cap: int, n_fighters: int) -> int:
	if n_fighters <= 0:
		return 0
	var tuning: Node = ClanBrainTuningConfig if ClanBrainTuningConfig else null
	match workforce_mode:
		WorkforceMode.STARVING:
			var frac: float = 0.25
			if tuning:
				frac = float(tuning.starving_max_herder_fraction)
			return mini(base_cap, maxi(1, int(ceil(float(n_fighters) * frac))))
		WorkforceMode.BALANCED:
			return mini(base_cap, maxi(2, n_fighters / 3))
	return base_cap


func _refresh_resource_status() -> void:
	"""Refresh resource counts from land claim inventory."""
	if not territory or not territory.inventory:
		return
	
	# Scale berry storage target with population (simulation-aligned).
	var pop_for_targets: int = maxi(1, clan_members.size())
	if BalanceConfig and BalanceConfig.has_method("get_berries_storage_target"):
		resource_status["berries"]["target"] = BalanceConfig.get_berries_storage_target(pop_for_targets)
	else:
		resource_status["berries"]["target"] = maxi(8, int(pop_for_targets * 0.45))
	resource_status["berries"]["critical"] = maxi(3, resource_status["berries"]["target"] / 4)
	
	# Reset current counts
	for key in resource_status:
		resource_status[key]["current"] = 0
	
	# Count resources in land claim inventory
	var inventory = territory.inventory
	for i in range(inventory.slot_count):
		var slot = inventory.slots[i] if i < inventory.slots.size() else null
		if slot == null:
			continue
		
		var item_type = slot.get("item_type")
		var count: int = slot.get("count", 0)
		
		if item_type == null or count <= 0:
			continue
		
		# Map ResourceType to our tracking keys
		var resource_name: String = _get_resource_name(item_type)
		if resource_name in resource_status:
			resource_status[resource_name]["current"] += count

func _get_resource_name(item_type) -> String:
	"""Convert ResourceData.ResourceType to string key."""
	# ResourceType enum values (from resource_data.gd)
	match item_type:
		0: return "wood"  # WOOD
		1: return "stone"  # STONE
		2: return "fiber"  # FIBER
		3: return "berries"  # BERRIES
		_: return ""

func _evaluate_metrics() -> void:
	"""Populate clan_metrics from clan_members, resources, buildings."""
	clan_metrics["population"] = clan_members.size()
	clan_metrics["breeding_females"] = 0
	clan_metrics["herd_value"] = 0
	
	for npc in clan_members:
		if not is_instance_valid(npc):
			continue
		var nt: String = npc.get("npc_type") if npc.get("npc_type") != null else ""
		if nt == "woman":
			clan_metrics["breeding_females"] += 1
			clan_metrics["herd_value"] += 1
		elif nt == "sheep" or nt == "goat":
			clan_metrics["herd_value"] += 1
	
	if territory and territory.inventory and territory.inventory.has_method("get_count"):
		var inv = territory.inventory
		clan_metrics["meat_count"] = inv.get_count(ResourceData.ResourceType.MEAT)
		clan_metrics["hide_count"] = inv.get_count(ResourceData.ResourceType.HIDE)
	else:
		clan_metrics["meat_count"] = 0
		clan_metrics["hide_count"] = 0

	var pantry: Dictionary = ClanFoodBufferScript.compute(territory, null, clan_members)
	clan_metrics["food_total"] = int(pantry.get("food_total", 0))
	clan_metrics["calories_in_storage"] = int(pantry.get("calories_in_storage", 0))
	clan_metrics["calories_daily_need"] = int(pantry.get("calories_daily_need", 0))
	clan_metrics["food_days_buffer"] = float(pantry.get("pantry_days", 0.0))
	clan_metrics["calories_days_buffer"] = clan_metrics["food_days_buffer"]
	if territory:
		ClanFoodBufferScript.publish_to_claim(territory, pantry)
	_publish_workforce_mode()
	
	clan_metrics["building_count"] = 0
	if territory and territory.get_tree():
		for bld in territory.get_tree().get_nodes_in_group("buildings"):
			if not is_instance_valid(bld) or bld == territory:
				continue
			var bc: String = bld.get("clan_name") if "clan_name" in bld else ""
			if bc == clan_name:
				clan_metrics["building_count"] += 1
	
	clan_metrics["recent_losses"] = territory.get_meta("recent_herd_losses", 0) if territory else 0


func _get_player_node() -> Node:
	if not territory or not territory.is_inside_tree():
		return null
	return territory.get_tree().get_first_node_in_group("player")

func _count_clansmen() -> int:
	var n: int = 0
	for m in clan_members:
		if not is_instance_valid(m):
			continue
		if str(m.get("npc_type")) == "clansman":
			n += 1
	return n

func _update_economic_weights() -> void:
	"""Adjust economic_priority_weights - population maxing: herd first, food when critical."""
	var bf: int = clan_metrics["breeding_females"]
	var fdb: float = clan_metrics["food_days_buffer"]
	var pop: int = clan_metrics["population"]
	var clansmen_count: int = _count_clansmen()
	var target_days: float = _food_buffer_target_days()
	var critical_days: float = _food_buffer_critical_days()
	
	# Base: herd dominates, gather supports
	economic_priority_weights["food_weight"] = 1.0
	economic_priority_weights["herd_weight"] = 0.8
	economic_priority_weights["resource_weight"] = 0.6
	economic_priority_weights["build_weight"] = 0.5
	
	# Early clan: breed + gather before long-range mega-herd loops (avoids 26-min dead starts).
	if clansmen_count == 0:
		economic_priority_weights["herd_weight"] = minf(economic_priority_weights["herd_weight"], 0.75)
		economic_priority_weights["build_weight"] = maxf(economic_priority_weights["build_weight"], 0.85)
		economic_priority_weights["food_weight"] = maxf(economic_priority_weights["food_weight"], 1.15)
	if pop <= 2 and bf >= 1 and clansmen_count > 0:
		economic_priority_weights["herd_weight"] = minf(economic_priority_weights["herd_weight"], 0.85)
	
	# Herd-first tiers by breeding females (skip while no clansmen — early cap above must stick).
	if clansmen_count > 0:
		if bf < 3:
			economic_priority_weights["herd_weight"] = maxf(economic_priority_weights["herd_weight"], 1.5)
		if bf < 2:
			economic_priority_weights["herd_weight"] = maxf(economic_priority_weights["herd_weight"], 1.2)
		if bf == 0 and pop >= 1:
			economic_priority_weights["herd_weight"] = maxf(economic_priority_weights["herd_weight"], 1.4)
	# Food when buffer low (simulation-tuned thresholds from BalanceConfig)
	if fdb < target_days:
		economic_priority_weights["food_weight"] = maxf(economic_priority_weights["food_weight"], 1.35)
	if fdb < critical_days * 2.0:
		economic_priority_weights["food_weight"] = maxf(economic_priority_weights["food_weight"], 1.45)
	if fdb < critical_days:
		economic_priority_weights["food_weight"] = maxf(economic_priority_weights["food_weight"], 1.6)
		economic_priority_weights["herd_weight"] = minf(economic_priority_weights["herd_weight"], 1.0)
	
	if brain_mode == "nomadic":
		economic_priority_weights["herd_weight"] *= 1.35
		economic_priority_weights["resource_weight"] *= 1.15
		economic_priority_weights["build_weight"] *= 0.45
	
	if territory:
		territory.set_meta("economic_priority_weights", economic_priority_weights.duplicate())

func get_neighbor_claims() -> Array:
	## Camps this clan knows for raid, defense, and later trade. Same list, one reader.
	return nearby_enemy_claims


static func neighbor_keep_count(sorted_distances: Array) -> int:
	## First NEIGHBOR_MIN are always kept. Further camps count only inside NEIGHBOR_NEAR_FACTOR times the nearest, and never past NEIGHBOR_MAX.
	if sorted_distances.is_empty():
		return 0
	var nearest: float = maxf(float(sorted_distances[0]), 1.0)
	var near_limit: float = nearest * NEIGHBOR_NEAR_FACTOR
	var kept: int = 0
	for dist in sorted_distances:
		if kept >= NEIGHBOR_MAX:
			break
		if kept >= NEIGHBOR_MIN and float(dist) > near_limit:
			break
		kept += 1
	return kept


func _refresh_nearby_enemies(skip: Node = null) -> void:
	"""Rebuild the neighbor list. A camp that is leaving the tree is skipped."""
	nearby_enemy_claims.clear()
	
	if not territory:
		return
	
	var claim_pos: Vector2 = territory.global_position
	
	# Use cached land claims from main if available
	var main = territory.get_tree().get_first_node_in_group("main") if territory.get_tree() else null
	var all_claims: Array = []
	var ranked: Array[Dictionary] = []
	
	if main and main.has_method("get_cached_land_claims"):
		all_claims = main.get_cached_land_claims()
	else:
		all_claims = territory.get_tree().get_nodes_in_group("land_claims") if territory.get_tree() else []
	
	for claim in all_claims:
		if not is_instance_valid(claim) or claim == territory or claim == skip:
			continue
		if claim.is_queued_for_deletion():
			continue
		# Enemy territory: any node in land_claims with clan_name + radius (flags and campfires)
		var claim_clan: String = claim.get("clan_name") if "clan_name" in claim else ""
		if claim_clan == clan_name or claim_clan == "":
			continue
		
		var distance: float = claim_pos.distance_to(claim.global_position)
		ranked.append({"claim": claim, "distance": distance})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["distance"]) < float(b["distance"])
	)
	var distances: Array = []
	for row in ranked:
		distances.append(float(row["distance"]))
	var keep: int = neighbor_keep_count(distances)
	for i in keep:
		nearby_enemy_claims.append(ranked[i]["claim"])
	var names: PackedStringArray = PackedStringArray()
	for neighbor in nearby_enemy_claims:
		names.append(str(neighbor.get("clan_name")))
	var sig: String = ",".join(names)
	if sig == _neighbor_log_sig:
		return
	_neighbor_log_sig = sig
	var nearest: float = distances[0] if not distances.is_empty() else 0.0
	print("NEIGHBOR clan=%s count=%d nearest=%.0f names=%s" % [clan_name, names.size(), nearest, sig])

func _refresh_threat_cache() -> void:
	"""Refresh cached threat scores for enemy claims (expensive, done less often)."""
	cached_threats.clear()
	var current_time: float = Time.get_ticks_msec() / 1000.0
	
	for enemy_claim in nearby_enemy_claims:
		if not is_instance_valid(enemy_claim):
			continue
		
		var threat_score: float = _evaluate_enemy_threat(enemy_claim)
		cached_threats[enemy_claim] = {
			"score": threat_score,
			"last_updated": current_time
		}

func _evaluate_enemy_threat(enemy_claim: Node2D) -> float:
	"""Evaluate threat level from a single enemy clan."""
	if not territory or not is_instance_valid(enemy_claim):
		return 0.0
	
	var threat: float = 0.0
	var claim_pos: Vector2 = territory.global_position
	var enemy_pos: Vector2 = enemy_claim.global_position
	
	# Closest neighbor is the full distance threat. Farther neighbors in the same short list matter less, but they are not ignored.
	var distance: float = claim_pos.distance_to(enemy_pos)
	var nearest: float = _nearest_neighbor_distance()
	var distance_factor: float = clampf(nearest / maxf(distance, 1.0), 0.35, 1.0)
	threat += distance_factor * 0.4
	
	# Enemy strength factor (count their cavemen)
	var enemy_strength: int = _count_enemy_fighters(enemy_claim)
	var our_strength: int = cavemen.size()
	var strength_ratio: float = float(enemy_strength) / maxf(1.0, float(our_strength))
	threat += clampf(strength_ratio * 0.3, 0.0, 0.3)
	
	# Enemy defense count factor
	var enemy_defenders: int = enemy_claim.assigned_defenders.size() if enemy_claim else 0
	threat += clampf(float(enemy_defenders) / maxf(1.0, float(enemy_strength)) * 0.2, 0.0, 0.2)
	
	# Activity factor (are they raiding us?) - check alert level
	if alert_level >= AlertLevel.SKIRMISH:
		threat += 0.1
	
	return clampf(threat, 0.0, 1.0)

func _count_enemy_fighters(enemy_claim: Node2D) -> int:
	"""Count cavemen/clansmen in an enemy clan."""
	if not enemy_claim:
		return 0
	
	var enemy_clan: String = enemy_claim.get("clan_name") if "clan_name" in enemy_claim else ""
	if enemy_clan == "":
		return 0
	
	var count: int = 0
	var all_npcs: Array = _npc_snapshot
	if all_npcs.is_empty() and territory and territory.get_tree():
		all_npcs = territory.get_tree().get_nodes_in_group("npcs")
	
	for npc in all_npcs:
		if not is_instance_valid(npc):
			continue
		
		var npc_clan: String = ""
		if npc.has_method("get_clan_name"):
			npc_clan = npc.get_clan_name()
		else:
			var clan_prop = npc.get("clan_name")
			npc_clan = clan_prop as String if clan_prop != null else ""
		
		if npc_clan != enemy_clan:
			continue
		
		var npc_type: String = npc.get("npc_type") if "npc_type" in npc else ""
		if npc_type == "caveman" or npc_type == "clansman":
			if npc.has_method("is_dead") and npc.is_dead():
				continue
			count += 1
	
	return count

func _calculate_threat_level() -> void:
	"""Calculate overall threat level from all sources."""
	threat_level = 0.0
	
	# Sum threat from all nearby enemies
	for enemy_claim in nearby_enemy_claims:
		if not is_instance_valid(enemy_claim):
			continue
		
		var threat: float = 0.0
		if enemy_claim in cached_threats:
			threat = cached_threats[enemy_claim].get("score", 0.0)
		else:
			threat = _evaluate_enemy_threat(enemy_claim)
		
		threat_level += threat
	
	# Alert level increases threat
	match alert_level:
		AlertLevel.INTRUDER:
			threat_level += 0.1
		AlertLevel.SKIRMISH:
			threat_level += 0.3
		AlertLevel.RAID:
			threat_level += 0.5
	
	threat_level = clampf(threat_level, 0.0, 1.0)

func _update_pressures() -> void:
	"""Update strategic pressures - population maxing: search dominates, gather supports."""
	# Base pressures: search primary, gather support only
	defend_pressure = BASE_DEFENSE_RATIO
	search_pressure = 0.5
	gather_pressure = 0.35  # Support only - feed the population
	
	# Adjust for threat level
	defend_pressure += threat_level * 0.4
	
	# Adjust for resource needs
	var resource_urgency: float = _calculate_resource_urgency()
	gather_pressure += resource_urgency * 0.2
	
	# Metric-driven: boost search when we need women (population maxing)
	var bf: int = clan_metrics["breeding_females"]
	if bf < 4:
		search_pressure = maxf(search_pressure, 0.7)
	if bf < 2:
		search_pressure += 0.25
	if bf == 0 and clan_metrics["population"] >= 1:
		search_pressure += 0.2
	# Metric-driven: gather only when food critical
	var fdb: float = clan_metrics["food_days_buffer"]
	var target_days: float = _food_buffer_target_days()
	var critical_days: float = _food_buffer_critical_days()
	if fdb < target_days:
		gather_pressure += 0.2
	if fdb < critical_days * 2.0:
		gather_pressure += 0.15
	if fdb < critical_days:
		gather_pressure += 0.2
		search_pressure = minf(search_pressure, 0.55)
	
	# Normalize pressures
	var total: float = defend_pressure + search_pressure + gather_pressure
	if total > 0:
		defend_pressure /= total
		search_pressure /= total
		gather_pressure /= total
	
	# Clamp defense to bounds
	defend_pressure = clampf(defend_pressure, MIN_DEFENSE_RATIO, MAX_DEFENSE_RATIO)
	
	if brain_mode == "nomadic":
		defend_pressure *= 0.55
		search_pressure *= 1.2
		gather_pressure *= 1.1
		var t2: float = defend_pressure + search_pressure + gather_pressure
		if t2 > 0.0:
			defend_pressure /= t2
			search_pressure /= t2
			gather_pressure /= t2
		defend_pressure = clampf(defend_pressure, MIN_DEFENSE_RATIO, MAX_DEFENSE_RATIO)

func _calculate_resource_urgency() -> float:
	"""Calculate how urgently we need resources (0.0 = fine, 1.0 = critical)."""
	var urgency: float = 0.0
	var count: int = 0
	
	for key in resource_status:
		var status = resource_status[key]
		var current: int = status["current"]
		var target: int = status["target"]
		var critical: int = status["critical"]
		
		if current < critical:
			urgency += 1.0
		elif current < target:
			urgency += 0.5 * (1.0 - float(current) / float(target))
		
		count += 1
	
	return clampf(urgency / maxf(1.0, float(count)), 0.0, 1.0)

func _calculate_food_ratio() -> float:
	"""Calculate food availability ratio (0.0 = starving, 1.0 = fully stocked).
	Uses clan_metrics['food_total'] which includes berries, grain, bread, mushrooms, bugs, nuts, meat, milk."""
	var food_total: int = clan_metrics.get("food_total", 0)
	var population: int = maxi(1, clan_metrics.get("population", 1))
	# Target: food_days at target_days when claim holds target_days × per_capita × population
	var per_day: float = _food_per_capita_per_sim_day()
	var target_days: float = _food_buffer_target_days()
	var target: int = int(ceil(float(population) * per_day * target_days))
	if target <= 0:
		return 1.0
	var ratio: float = clampf(float(food_total) / float(target), 0.0, 1.0)
	
	# Instrumentation: log food ratio calculation
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("clan_brain_food_ratio"):
			pi.clan_brain_food_ratio(clan_name, food_total, population, target, ratio)
	
	return ratio

# === Strategic Decisions ===

func _make_strategic_decisions() -> void:
	"""Make high-level strategic decisions based on current state."""
	var previous_state: StrategicState = strategic_state
	
	# Don't change state while raiding (unless under attack)
	if strategic_state == StrategicState.RAIDING and alert_level < AlertLevel.SKIRMISH:
		return
	
	# Don't change state while recovering (give time to rebuild)
	if strategic_state == StrategicState.RECOVERING:
		var time_since_raid: float = (Time.get_ticks_msec() / 1000.0) - _last_raid_time
		if time_since_raid < 30.0:  # Recover for 30 seconds
			return
	
	# Determine new strategic state
	if alert_level >= AlertLevel.RAID:
		strategic_state = StrategicState.DEFENSIVE
	elif threat_level > 0.6:
		strategic_state = StrategicState.DEFENSIVE
	elif threat_level > 0.3:
		# Could be defensive or aggressive based on strength
		if cavemen.size() > 3:
			strategic_state = StrategicState.AGGRESSIVE
		else:
			strategic_state = StrategicState.DEFENSIVE
	else:
		strategic_state = StrategicState.PEACEFUL
	
	# Log state change
	if strategic_state != previous_state:
		print("🧠 ClanBrain %s: State changed from %s to %s" % [
			clan_name,
			StrategicState.keys()[previous_state],
			StrategicState.keys()[strategic_state]
		])
	
	# Hunt only when the clan is willing to leave home. A raid is still decided while defensive:
	# knowing a neighbor is not the same as being under attack, and a no must be printed.
	var can_project: bool = strategic_state == StrategicState.AGGRESSIVE or strategic_state == StrategicState.PEACEFUL
	if can_project and (not _is_survival_mode or _allow_starving_hunt_in_survival()):
		_evaluate_hunt_opportunity()
	if not _is_survival_mode:
		_evaluate_raid_opportunity()

func _allow_starving_hunt_in_survival() -> bool:
	"""One caveman clans in survival mode may still solo-hunt when claim food is critically low."""
	if not _is_survival_mode:
		return false
	return _allow_solo_hunt_when_food_critical()


func _allow_solo_hunt_when_food_critical() -> bool:
	if ClanBrainTuningConfig:
		if not ClanBrainTuningConfig.get_hunt_allow_solo_when_food_critical():
			return false
	elif not BalanceConfig or not BalanceConfig.hunt_allow_solo_when_food_critical:
		return false
	var fdb: float = clan_metrics.get("food_days_buffer", 99.0)
	var ft: int = int(clan_metrics.get("food_total", 0))
	var solo_thresh: float = 0.15
	if ClanBrainTuningConfig:
		solo_thresh = ClanBrainTuningConfig.get_hunt_solo_food_buffer_days()
	elif BalanceConfig:
		solo_thresh = maxf(float(BalanceConfig.hunt_solo_food_buffer_days), 0.05)
	var bootstrap_min: int = 3
	if BalanceConfig:
		bootstrap_min = maxi(1, int(BalanceConfig.claim_food_bootstrap_min_items))
	return fdb < solo_thresh or ft < bootstrap_min


func _hunt_party_min_size() -> int:
	if ClanBrainTuningConfig:
		return ClanBrainTuningConfig.get_hunt_party_min_size()
	if NPCConfig:
		return int(NPCConfig.hunt_party_min_size)
	return 2


func _hunt_effective_party_min() -> int:
	var min_h: int = _hunt_party_min_size()
	if cavemen.size() >= min_h:
		return min_h
	if _allow_solo_hunt_when_food_critical() and cavemen.size() >= 1:
		return 1
	return min_h


func _update_land_claim_ratios() -> void:
	"""Push updated ratios to the land claim."""
	if not territory or not is_instance_valid(territory):
		return
	
	# Defend ratio for UI/telemetry: actual quota vs fighters; player slider+drag reconciled in _update_defender_assignments
	var n_f: int = cavemen.size()
	var dq: int = territory.get_meta("defender_quota", 0)
	territory.defend_ratio = float(dq) / maxf(1.0, float(n_f)) if n_f > 0 else 0.0
	territory.search_ratio = search_pressure

# === Alert System ===

func on_alert(level: AlertLevel) -> void:
	"""Called when an alert is triggered (intruder, skirmish, raid)."""
	# Track last intrusion time for player emergency defend cooldown
	var now: float = Time.get_ticks_msec() / 1000.0
	last_intrusion_time = now
	
	if level >= AlertLevel.INTRUDER and is_hunting():
		_cancel_hunt("alert_intruder")
	
	if level > alert_level:
		alert_level = level
		alert_decay_timer = 0.0
		
		print("🚨 ClanBrain %s: Alert level raised to %s" % [
			clan_name,
			AlertLevel.keys()[alert_level]
		])
		
		# Immediate response to alerts - bypass 5s evaluation timer
		_recalculate_quotas_immediately(level)

func _recalculate_quotas_immediately(level: AlertLevel) -> void:
	"""Immediate quota recalculation on alert - bypasses normal evaluation timer."""
	match level:
		AlertLevel.INTRUDER:
			# Slight increase in defense
			defend_pressure = clampf(defend_pressure + 0.1, MIN_DEFENSE_RATIO, MAX_DEFENSE_RATIO)
			_update_defender_assignments()
			_update_searcher_assignments()
		AlertLevel.SKIRMISH:
			# Significant increase in defense
			defend_pressure = clampf(defend_pressure + 0.2, MIN_DEFENSE_RATIO, MAX_DEFENSE_RATIO)
			_update_defender_assignments()
			_update_searcher_assignments()
		AlertLevel.RAID:
			# Maximum defense, cancel outgoing raids
			defend_pressure = MAX_DEFENSE_RATIO
			strategic_state = StrategicState.DEFENSIVE
			if is_raiding():
				_cancel_raid("under_attack")
			force_defend_all()
			_update_searcher_assignments()  # Set searcher quota to 0 during raids
	
	_update_land_claim_ratios()

func _update_alert_decay(delta: float) -> void:
	"""Decay alert level over time when no threats detected."""
	if alert_level == AlertLevel.NONE:
		return
	
	alert_decay_timer += delta
	if alert_decay_timer >= ALERT_DECAY_TIME and RaidMotivePickerScript.alert_holds_for_intruder(_enemy_fighter_can_hit_claim()):
		alert_decay_timer = 0.0
		return
	if alert_decay_timer >= ALERT_DECAY_TIME:
		alert_decay_timer = 0.0
		
		# Decay one level
		var _old_level: AlertLevel = alert_level  # Kept for debugging if needed
		match alert_level:
			AlertLevel.RAID:
				alert_level = AlertLevel.SKIRMISH
			AlertLevel.SKIRMISH:
				alert_level = AlertLevel.INTRUDER
			AlertLevel.INTRUDER:
				alert_level = AlertLevel.NONE
		
		print("🧠 ClanBrain %s: Alert decayed to %s" % [
			clan_name,
			AlertLevel.keys()[alert_level]
		])
		
		# Recalculate quotas on decay (excess defenders can self-evict)
		_update_pressures()
		_update_defender_assignments()
		_update_searcher_assignments()
		_update_land_claim_ratios()

# === Public API ===

func get_clan_members() -> Array:
	"""Get all NPCs in this clan."""
	return clan_members

func get_fighters() -> Array:
	"""Get cavemen/clansmen (fighters/workers)."""
	return cavemen

func get_threat_level() -> float:
	"""Get current threat level (0.0 - 1.0)."""
	return threat_level

func get_strategic_state() -> StrategicState:
	"""Get current strategic state."""
	return strategic_state

func get_defend_ratio() -> float:
	"""Effective defenders / fighters (quota-based; not the internal defend_pressure curve)."""
	if not territory or cavemen.is_empty():
		return 0.0
	return float(get_defender_quota()) / float(cavemen.size())

func get_search_ratio() -> float:
	"""Get current search ratio."""
	return search_pressure

func get_gather_ratio() -> float:
	"""Get current gather ratio."""
	return gather_pressure

func get_resource_status() -> Dictionary:
	"""Get resource tracking status."""
	return resource_status

func is_resource_critical(resource_name: String) -> bool:
	"""Check if a resource is below critical threshold."""
	if resource_name not in resource_status:
		return false
	
	var status = resource_status[resource_name]
	return status["current"] < status["critical"]

func needs_resources() -> bool:
	"""Check if clan needs any resources."""
	for key in resource_status:
		if resource_status[key]["current"] < resource_status[key]["target"]:
			return true
	return false

# === Phase 2: Defense System ===
# Note: Defenders are tracked in territory.assigned_defenders
# ClanBrain sets quotas, NPCs self-assign by calling territory.add_defender(self)

func _claim_has_minimum_stock_for_defend(claim: Node) -> bool:
	"""True when claim has at least MIN_STONE, MIN_WOOD, and MIN_FOOD (total) - then auto-defender is allowed."""
	if not claim or not is_instance_valid(claim):
		return false
	var inv = claim.get("inventory")
	if not inv or not inv.has_method("get_count"):
		return false
	var stone: int = inv.get_count(ResourceData.ResourceType.STONE)
	var wood: int = inv.get_count(ResourceData.ResourceType.WOOD)
	# Same food aggregate as clan_metrics["food_total"] so stock gate matches economy eval
	var food: int = (
		inv.get_count(ResourceData.ResourceType.BERRIES)
		+ inv.get_count(ResourceData.ResourceType.GRAIN)
		+ inv.get_count(ResourceData.ResourceType.BREAD)
		+ inv.get_count(ResourceData.ResourceType.MUSHROOM)
		+ inv.get_count(ResourceData.ResourceType.BUGS)
		+ inv.get_count(ResourceData.ResourceType.NUTS)
		+ inv.get_count(ResourceData.ResourceType.MEAT)
		+ inv.get_count(ResourceData.ResourceType.MILK)
	)
	return stone >= MIN_STONE_FOR_DEFEND and wood >= MIN_WOOD_FOR_DEFEND and food >= _min_food_for_defend()


func _min_food_for_defend() -> int:
	if ClanBrainTuningConfig:
		return maxi(int(ClanBrainTuningConfig.min_food_items_for_defend), 0)
	return MIN_FOOD_FOR_DEFEND

func _claim_has_building_type(claim: Node, building_type: ResourceData.ResourceType) -> bool:
	"""True if this clan already has at least one building of the given type."""
	if not claim or not claim.get_tree():
		return false
	var cn: String = claim.get("clan_name") if "clan_name" in claim else ""
	if cn.is_empty():
		return false
	for bld in claim.get_tree().get_nodes_in_group("buildings"):
		if not is_instance_valid(bld) or bld is LandClaim:
			continue
		if bld.get("clan_name") == cn and bld.get("building_type") == building_type:
			return true
	return false

func _evaluate_milestone_buildings() -> void:
	"""Queue milestone builds when AI hits thresholds. Tier 1 (campfire): Oven, Drying Rack. Tier 2+: Farm, Dairy, Living Hut.
	Builds are queued (not instant) so a clansman can visibly construct them via build_milestone_state."""
	if not territory or not is_instance_valid(territory) or not territory.inventory:
		return
	if not _is_server_authoritative():
		return
	_cleanup_build_requests()
	var is_campfire: bool = territory is Campfire
	var inv = territory.inventory
	var grain_count: int = inv.get_count(ResourceData.ResourceType.GRAIN)
	var hide_count: int = inv.get_count(ResourceData.ResourceType.HIDE)
	var sheep_count: int = 0
	var goat_count: int = 0
	var baby_count: int = 0
	for npc in clan_members:
		if not is_instance_valid(npc):
			continue
		var nt: String = npc.get("npc_type") if npc.get("npc_type") != null else ""
		if nt == "sheep":
			sheep_count += 1
		elif nt == "goat":
			goat_count += 1
		elif nt == "baby":
			baby_count += 1

	# Thresholds from BalanceConfig
	var oven_grain: int = BalanceConfig.milestone_oven_min_grain if BalanceConfig else 1
	var rack_hide: int = BalanceConfig.milestone_drying_rack_min_hide if BalanceConfig else 3
	var farm_sheep: int = BalanceConfig.milestone_farm_min_sheep if BalanceConfig else 1
	var dairy_goats: int = BalanceConfig.milestone_dairy_min_goats if BalanceConfig else 1
	var hut_babies: int = BalanceConfig.milestone_living_hut_min_babies if BalanceConfig else 2

	# Oven + Drying Rack: Tier 1 campfire and Tier 2 land claim
	if grain_count >= oven_grain:
		_try_queue_milestone_build(ResourceData.ResourceType.OVEN, "grain>=%d" % oven_grain)
	if hide_count >= rack_hide:
		_try_queue_milestone_build(ResourceData.ResourceType.DRYING_RACK, "hide>=%d" % rack_hide)
	if is_campfire:
		return
	# Land claim only below — skip luxury milestones when starving (system switch, not balance).
	var block_luxury: bool = false
	if ClanBrainTuningConfig:
		block_luxury = bool(ClanBrainTuningConfig.food_critical_block_luxury_milestones)
	if block_luxury and workforce_mode == WorkforceMode.STARVING:
		return
	if sheep_count >= farm_sheep:
		_try_queue_milestone_build(ResourceData.ResourceType.FARM, "sheep>=%d" % farm_sheep)
	if goat_count >= dairy_goats:
		_try_queue_milestone_build(ResourceData.ResourceType.DAIRY_FARM, "goats>=%d" % dairy_goats)
	if baby_count >= hut_babies:
		_try_queue_milestone_build(ResourceData.ResourceType.LIVING_HUT, "babies>=%d" % hut_babies)


func _try_queue_milestone_build(building_type: ResourceData.ResourceType, reason: String) -> void:
	"""Queue a milestone build if not already built or pending. Server-only."""
	if _claim_has_building_type(territory, building_type):
		return
	if _has_pending_build_request(building_type):
		return
	var main_node = territory.get_tree().get_first_node_in_group("main") if territory.get_tree() else null
	if not main_node or not main_node.has_method("_find_ai_building_site"):
		return
	var site: Vector2 = main_node._find_ai_building_site(territory, building_type)
	if site == Vector2.ZERO:
		print("🧠 ClanBrain %s: milestone %s queued but no valid site found" % [clan_name, ResourceData.get_resource_name(building_type)])
		return
	var req: Dictionary = {
		"id": _next_build_request_id,
		"building_type": building_type,
		"build_pos": site,
		"state": "PENDING",
		"npc": null,
		"reason": reason,
		"created_at": Time.get_ticks_msec() / 1000.0,
		"claimed_at": 0.0,
	}
	_next_build_request_id += 1
	build_requests.append(req)
	print("🧠 ClanBrain %s: queued %s build at %s (reason: %s)" % [clan_name, ResourceData.get_resource_name(building_type), site, reason])
	_log_build_request_queued(req)


func _has_pending_build_request(building_type: ResourceData.ResourceType) -> bool:
	"""True if there's already a pending/claimed/in-progress build request for this building type."""
	for req in build_requests:
		var st: String = req.get("state", "")
		if st in ["PENDING", "CLAIMED", "IN_PROGRESS"] and req.get("building_type") == building_type:
			return true
	return false


func _cleanup_build_requests() -> void:
	"""Remove completed or expired build requests."""
	var now: float = Time.get_ticks_msec() / 1000.0
	var expire_sec: float = 120.0
	var to_remove: Array[int] = []
	for i in build_requests.size():
		var req: Dictionary = build_requests[i]
		var state: String = req.get("state", "")
		if state == "COMPLETED":
			to_remove.append(i)
		elif state == "PENDING" and (now - req.get("created_at", 0.0)) > expire_sec:
			to_remove.append(i)
	for i in range(to_remove.size() - 1, -1, -1):
		build_requests.remove_at(to_remove[i])


func has_pending_build_request() -> bool:
	"""True if there's at least one PENDING milestone build request."""
	for req in build_requests:
		if req.get("state", "") == "PENDING":
			return true
	return false


func claim_build_request(npc: Node) -> Dictionary:
	"""Claim the first pending build request for an NPC. Returns the request dict or empty if none."""
	if not npc:
		return {}
	for req in build_requests:
		if req.get("state", "") == "PENDING":
			req["state"] = "CLAIMED"
			req["npc"] = npc
			req["claimed_at"] = Time.get_ticks_msec() / 1000.0
			_log_build_request_claimed(req, npc)
			return req
	return {}


func complete_build_request(request_id: int) -> void:
	"""Mark a build request as completed. Called by build_milestone_state after building placed."""
	for req in build_requests:
		if req.get("id", -1) == request_id:
			var npc_name: String = ""
			var req_npc: Variant = req.get("npc")
			if req_npc and is_instance_valid(req_npc) and req_npc.has_method("get"):
				npc_name = str(req_npc.get("npc_name"))
			req["state"] = "COMPLETED"
			_log_build_request_completed(req, npc_name)
			return


func release_build_request(request_id: int, reason: String = "") -> void:
	"""Release a claimed build request back to PENDING (e.g. NPC interrupted by combat)."""
	for req in build_requests:
		if req.get("id", -1) == request_id:
			req["state"] = "PENDING"
			req["npc"] = null
			req["claimed_at"] = 0.0
			_log_build_request_released(req, reason)
			return


func _count_build_requests_by_state(state_name: String) -> int:
	var count: int = 0
	for req in build_requests:
		if req.get("state", "") == state_name:
			count += 1
	return count


func _assert_build_request_invariants() -> void:
	"""Debug check: ensure no duplicate claims, PENDING has no npc, etc."""
	if not OS.is_debug_build():
		return
	var npcs_with_claims: Array = []
	for req in build_requests:
		var state: String = req.get("state", "")
		if state in ["CLAIMED", "IN_PROGRESS"]:
			var req_npc: Variant = req.get("npc")
			if req_npc:
				assert(req_npc not in npcs_with_claims, "NPC has multiple build claims")
				npcs_with_claims.append(req_npc)
		elif state == "PENDING":
			assert(req.get("npc") == null, "PENDING build request has npc assigned")


func _log_build_request_queued(req: Dictionary) -> void:
	var pi = territory.get_node_or_null("/root/PlaytestInstrumentor") if territory and territory.get_tree() else null
	if pi and pi.is_enabled() and pi.has_method("build_request_queued"):
		pi.build_request_queued(clan_name, req.get("id", 0), req.get("building_type"), req.get("build_pos", Vector2.ZERO), req.get("reason", ""))


func _log_build_request_claimed(req: Dictionary, npc: Node) -> void:
	var pi = territory.get_node_or_null("/root/PlaytestInstrumentor") if territory and territory.get_tree() else null
	if pi and pi.is_enabled() and pi.has_method("build_request_claimed"):
		var npc_name: String = str(npc.get("npc_name")) if npc and npc.has_method("get") else "?"
		pi.build_request_claimed(clan_name, req.get("id", 0), req.get("building_type"), npc_name)


func _log_build_request_completed(req: Dictionary, npc_name: String) -> void:
	var pi = territory.get_node_or_null("/root/PlaytestInstrumentor") if territory and territory.get_tree() else null
	if pi and pi.is_enabled() and pi.has_method("build_milestone_completed"):
		var duration: float = (Time.get_ticks_msec() / 1000.0) - req.get("claimed_at", 0.0)
		pi.build_milestone_completed(clan_name, req.get("id", 0), req.get("building_type"), npc_name, duration)


func _log_build_request_released(req: Dictionary, reason: String) -> void:
	var pi = territory.get_node_or_null("/root/PlaytestInstrumentor") if territory and territory.get_tree() else null
	if pi and pi.is_enabled() and pi.has_method("build_milestone_released"):
		pi.build_milestone_released(clan_name, req.get("id", 0), req.get("building_type"), reason)

func _update_defender_assignments() -> void:
	"""Update defender quota - NPCs will pull this and self-assign."""
	if not territory:
		return
	if cavemen.size() == 0:
		territory.set_meta("defender_quota", 0)
		var to_evict: Array = []
		for d in territory.assigned_defenders:
			if is_instance_valid(d):
				to_evict.append(d)
		for d in to_evict:
			d.set("defend_target", null)
			territory.remove_defender(d)
		territory._prune_defenders()
		return
	
	# Survival (low fighters): no defender quota until intruder+ — focus on herd/gather
	if _is_survival_mode and alert_level < AlertLevel.INTRUDER:
		territory.set_meta("defender_quota", 0)
		var to_evict_survival: Array = []
		for d in territory.assigned_defenders:
			if is_instance_valid(d):
				to_evict_survival.append(d)
		for d in to_evict_survival:
			d.set("defend_target", null)
			territory.remove_defender(d)
		territory._prune_defenders()
		return
	
	var is_player_clan: bool = territory.get("player_owned") == true
	var in_emergency: bool = player_emergency_defend or alert_level >= AlertLevel.RAID
	
	# Hardening: lone caveman stays free unless RAID - prevents death spiral (INTRUDER/SKIRMISH)
	if cavemen.size() == 1 and alert_level < AlertLevel.RAID:
		territory.set_meta("defender_quota", 0)
		var to_evict: Array = []
		for d in territory.assigned_defenders:
			if is_instance_valid(d):
				to_evict.append(d)
		for d in to_evict:
			d.set("defend_target", null)
			territory.remove_defender(d)
		territory._prune_defenders()
		return
	
	# Keep everyone off defend until MIN_FIGHTERS_BEFORE_DEFEND+ fighters (gather/herd first). RAID / player emergency defend exempt.
	if cavemen.size() < MIN_FIGHTERS_BEFORE_DEFEND and not in_emergency:
		territory.set_meta("defender_quota", 0)
		var to_evict_small: Array = []
		for d in territory.assigned_defenders:
			if is_instance_valid(d):
				to_evict_small.append(d)
		for d in to_evict_small:
			d.set("defend_target", null)
			territory.remove_defender(d)
		territory._prune_defenders()
		return
	
	# Freeze defender quota during raid or hunt (RECRUITING/ACTIVE) unless under attack - prevents oscillation
	var raid_state_val: int = raid_intent.get("state", RaidState.NONE)
	if (raid_state_val == RaidState.RECRUITING or raid_state_val == RaidState.ACTIVE) and alert_level < AlertLevel.SKIRMISH:
		if territory:
			territory.set_meta("defender_quota_freeze_reason", "raid_recruiting_active")
		return
	var hunt_state_val: int = hunt_intent.get("state", HuntIntentState.NONE)
	if (hunt_state_val == HuntIntentState.RECRUITING or hunt_state_val == HuntIntentState.ACTIVE or hunt_state_val == HuntIntentState.LOOTING) and alert_level < AlertLevel.SKIRMISH:
		if territory:
			territory.set_meta("defender_quota_freeze_reason", "hunt_recruiting_active")
		return
	
	# Min-stock gate: AI clans only (so early clans gather first). Player clan always uses slider.
	if not is_player_clan and alert_level < AlertLevel.INTRUDER and not _claim_has_minimum_stock_for_defend(territory):
		territory.set_meta("defender_quota", 0)
		var to_evict: Array = []
		for d in territory.assigned_defenders:
			if is_instance_valid(d):
				to_evict.append(d)
		for d in to_evict:
			d.set("defend_target", null)
			territory.remove_defender(d)
		territory._prune_defenders()
		return
	
	# Player emergency defend: keep everyone defending until cooldown since last intrusion
	if player_emergency_defend:
		var now: float = Time.get_ticks_msec() / 1000.0
		if (now - last_intrusion_time) >= PLAYER_EMERGENCY_DEFEND_COOLDOWN:
			player_emergency_defend = false
			print("🛡️ ClanBrain %s: Player emergency defend ended (%.0fs since last intrusion) - releasing defenders" % [clan_name, PLAYER_EMERGENCY_DEFEND_COOLDOWN])
		else:
			# Still in emergency: quota = all fighters (including single clansman)
			territory.set_meta("defender_quota", cavemen.size())
			territory.set_meta("defender_pressure", 1.0)
			territory._prune_defenders()
			return
	
	# RAID alert: force all defenders (handled by _recalculate_quotas_immediately, but fallback)
	if alert_level >= AlertLevel.RAID:
		territory.set_meta("defender_quota", cavemen.size())
		territory.set_meta("defender_pressure", 1.0)
		territory._prune_defenders()
		return
	
	# 3:1 worker:defender default — 1 defender slot per 4 cavemen/clansmen (integer division).
	var n: int = cavemen.size()
	var base_quota: int = n / 4
	var target_defenders: int = base_quota
	if not is_player_clan:
		# Under threat, never go below 3:1 baseline; pressure can add more (up to n).
		if alert_level >= AlertLevel.INTRUDER and alert_level < AlertLevel.RAID:
			var pressure_slots: int = int(ceil(float(n) * defend_pressure))
			target_defenders = maxi(base_quota, pressure_slots)
	else:
		# Player: standard baseline n/4; slider 0 = auto (baseline only); slider >0 = ceil(n * ratio); drag pool never below quota.
		territory._prune_defenders()
		var pref: float = float(territory.get("player_defend_ratio")) if territory.get("player_defend_ratio") != null else 0.0
		pref = clampf(pref, 0.0, 1.0)
		var from_pref: int = base_quota
		if pref > 0.0001:
			from_pref = int(ceil(float(n) * pref))
		target_defenders = maxi(maxi(base_quota, from_pref), territory.assigned_defenders.size())
	target_defenders = clampi(target_defenders, 0, n)
	
	# Productivity: fewer idle defenders while clan is still small (herd/gather first)
	if not is_player_clan and productivity_mode and clan_metrics.get("population", 0) < PRODUCTIVITY_DEFEND_CAP_POPULATION:
		target_defenders = int(floor(float(target_defenders) * 0.75))
		target_defenders = clampi(target_defenders, 0, n)
	
	# Starvation guard (AI): INTRUDER+ skips min-stock gate — still cap defenders so most fighters can gather/eat.
	# Active skirmish/raid needs bodies on the line; leave those paths untouched.
	if not is_player_clan and alert_level < AlertLevel.SKIRMISH:
		var fdb_starve: float = clan_metrics.get("food_days_buffer", 99.0)
		if fdb_starve < 1.0:
			target_defenders = mini(target_defenders, 1)
	
	# Store quota on territory - NPCs will read this (single writer for defender_quota)
	if territory and territory.has_meta("defender_quota_freeze_reason"):
		territory.remove_meta("defender_quota_freeze_reason")
	var ratio_display: float = float(target_defenders) / maxf(1.0, float(n))
	territory.set_meta("defender_quota", target_defenders)
	territory.set_meta("defender_pressure", ratio_display)
	
	# Prune invalid defenders from pool (NPCs add/remove themselves)
	territory._prune_defenders()
	
	# Instrumentation: log quota update
	_log_quota_update()

func _log_quota_update() -> void:
	"""Log defender/searcher quota changes for debugging."""
	if not territory:
		return
	var tree = territory.get_tree() if territory else null
	if not tree:
		return
	var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
	if not pi or not pi.is_enabled() or not pi.has_method("clan_brain_quota_update"):
		return
	var dq: int = territory.get_meta("defender_quota", 0)
	var sq: int = territory.get_meta("searcher_quota", 0)
	pi.clan_brain_quota_update(clan_name, dq, sq, cavemen.size(), AlertLevel.keys()[alert_level])

func get_defender_quota() -> int:
	"""Get how many defenders the clan needs."""
	if not territory:
		return 0
	return territory.get_meta("defender_quota", 0)

func get_current_defender_count() -> int:
	"""Get how many NPCs are currently defending (from pool)."""
	if not territory:
		return 0
	territory._prune_defenders()
	return territory.assigned_defenders.size()

func needs_more_defenders() -> bool:
	"""Check if clan needs more defenders (NPCs call this to decide if they should defend)."""
	return get_current_defender_count() < get_defender_quota()

func is_defender_slot_available() -> bool:
	"""Check if there's room for another defender."""
	return needs_more_defenders()

func force_defend_all() -> void:
	"""Emergency: set quota to 100% of fighters."""
	if territory:
		territory.set_meta("defender_quota", cavemen.size())
		territory.set_meta("defender_pressure", 1.0)
		print("🛡️ ClanBrain %s: EMERGENCY - all fighters to defend!" % clan_name)

func start_player_emergency_defend() -> void:
	"""Player clicked DEFEND on land claim dropdown (last resort). Keep everyone defending until PLAYER_EMERGENCY_DEFEND_COOLDOWN seconds since last intrusion."""
	player_emergency_defend = true
	last_intrusion_time = Time.get_ticks_msec() / 1000.0
	if territory:
		territory.set_meta("defender_quota", cavemen.size())
		territory.set_meta("defender_pressure", 1.0)
		territory._prune_defenders()
	print("🛡️ ClanBrain %s: Player emergency defend - defenders stay until %.0fs since last intrusion" % [clan_name, PLAYER_EMERGENCY_DEFEND_COOLDOWN])
	if DebugConfig and DebugConfig.enable_session_instrumentation and UnifiedLogger:
		UnifiedLogger.log_session("CLANBRAIN_EMERGENCY_DEFEND", {
			"clan": clan_name,
			"fighters": str(cavemen.size()),
			"cooldown_sec": str(PLAYER_EMERGENCY_DEFEND_COOLDOWN)
		}, UnifiedLogger.Level.INFO)

# === Phase 3: Raiding System ===
# Pull-based: ClanBrain sets raid intent, NPCs discover and self-organize

# Raid configuration
const MIN_RAID_PARTY_SIZE: int = 2
const MAX_RAID_PARTY_SIZE: int = 8
const RAID_FORM_STUCK_SEC: float = 18.0
const LEADER_SHOCK_SEC: float = 8.0
const LEADER_SHOCK_SCORE_PENALTY: float = -1.5
const MIN_DEFENDERS_DURING_RAID: float = 0.3  # Keep 30% defending during raids
const RAID_COOLDOWN: float = 60.0  # Seconds between raids

# Raid intent (NPCs read this to decide if they should join)
enum RaidState { NONE, RECRUITING, ACTIVE, RETREATING }
var raid_intent: Dictionary = {
	"state": RaidState.NONE,
	"target": null,  # Enemy land claim to raid
	"target_position": Vector2.ZERO,
	"rally_point": Vector2.ZERO,
	"raider_quota": 0,  # How many raiders we want
	"start_time": 0.0,
	"phase_start_time": 0.0,  # Time current phase started (for phase-specific timeouts)
	"why": "",
	"goal": "",
	"enemy_kills": 0,
	"building_target": null,
	"captures_done": 0,
	"building_down_logged": false,
	"raid_prizes": [],
	"food_arrived": false,
}
var _last_raid_time: float = -RAID_COOLDOWN  # Allow immediate first raid
var _raid_pressure: float = 0.0  # Legacy debug scalar; motive picker replaces score.
## -1 peaceful … +1 warlike. Derived from fighter Bravery (locks §4); not a hand-tuned stub.
var raid_temper: float = 0.0
var _raid_bravery_log_sig: String = ""
var _raid_tuning_override: Dictionary = {}
## Legacy wrongs list (kept in sync for logs / soft migrate). Pressure lives on feud lines.
var _raid_wrongs: Array = []  # {enemy, kind, at, stole_goal?}
## One feud line per neighbor clan (locks §11 / clan_feud.md).
var _feud_lines: Dictionary = {}
var _stamped_rival: String = ""
var _last_raid_quiet_at: float = 0.0

## Tribe raid memory (0–100). Not recomputed from living fighters; moves on raid events only.
const CLAN_MORALE_DEFAULT: float = 50.0
const CLAN_MORALE_RAID_APPETITE: float = 50.0
const CLAN_MORALE_RAID_CALLOFF: float = 30.0
const CLAN_MORALE_DRIFT_PER_SEC: float = 0.5  # ~1 point every 2s toward default
const CLAN_MORALE_RAIDER_DEATH: float = -10.0
const CLAN_MORALE_RAIDER_BREAK: float = -4.0
const CLAN_MORALE_RAIDER_KILL: float = 6.0
const CLAN_MORALE_RAID_LEADER_DEATH: float = -18.0
var clan_morale: float = CLAN_MORALE_DEFAULT
var _clan_morale_drift_log_acc: float = 0.0
var _raid_too_few_logged: bool = false
var _raid_decision_skip: String = ""

# Raid population gate (6+ living fighters).
const RAID_POPULATION_THRESHOLD: int = 6

# Hunting party (Area of Hunt)
const HUNT_COOLDOWN_SEC: float = 45.0
const HUNT_CHASE_SPEED_MULT: float = 1.85
const HUNT_CHASE_MIN_SPEED: float = 170.0
enum HuntIntentState { NONE, RECRUITING, ACTIVE, LOOTING, RETREATING }
var hunt_intent: Dictionary = {
	"state": HuntIntentState.NONE,
	"target": null,
	"target_position": Vector2.ZERO,
	"rally_point": Vector2.ZERO,
	"hunter_quota": 0,
	"start_time": 0.0,
	"phase_start_time": 0.0,
	"use_stalk_approach": false,
	"need_pressure": 0.0,
	"target_type": "",
	"style": "",
	"hit": false,
	"hp_seen": -1,
	"had_contact": false,
	"contact_idle": 0.0,
	"second_deer": false,
	"extra_checked": false,
	"butcher_first": 0,
	"pending_butcher": 0,
	"drive_sprung": false,
	"drive_placed": false,
	"volley_open": false,
	"volley_from": 0.0,
	"party_ready": false,
	"party_form_from": 0.0,
	"dump_released": false,
	"party_dump_from": 0.0,
}
var _last_hunt_time: float = -120.0
## Emit at most one `hunt_prey_escaped` per hunt when target node is lost (despawn) while ACTIVE.
var _hunt_prey_lost_logged: bool = false
var _hunt_sample_at: float = 0.0
var _hunt_tired_logged: bool = false
var _loot_butcher_nudge_at: float = 0.0
var _loot_yield_seen: int = -1
var _loot_yield_changed_at: float = 0.0

func _evaluate_raid_opportunity() -> void:
	if DebugConfig and (
		bool(DebugConfig.get("enable_raid_capture_proof"))
		or bool(DebugConfig.get("enable_raid_blood_proof"))
	):
		return
	if not _record_party.is_empty():
		return
	if roster != null and _asleep_living_count(_sim_awake_member_ids()) > 0:
		return
	if raid_intent["state"] != RaidState.NONE:
		return
	if is_hunting():
		_log_raid_decision_skip("hunting", "")
		return
	if alert_level >= AlertLevel.SKIRMISH:
		_raid_pressure = 0.0
		_log_raid_decision_skip("alert", "level=%d" % int(alert_level))
		return

	var living_fighters: int = _living_clan_fighters()
	if living_fighters < RAID_POPULATION_THRESHOLD:
		_note_raid_too_few(living_fighters)
		return
	_raid_too_few_logged = false

	var current_time: float = Time.get_ticks_msec() / 1000.0
	var cooldown_ok: bool = current_time - _last_raid_time >= RAID_COOLDOWN
	if not cooldown_ok:
		_log_raid_decision_skip("cooldown", "sec=%.0f" % (RAID_COOLDOWN - (current_time - _last_raid_time)))
		return

	if living_fighters < MIN_RAID_PARTY_SIZE + 1:
		_log_raid_decision_skip("short_handed", "living=%d need=%d" % [living_fighters, MIN_RAID_PARTY_SIZE + 1])
		return

	_refresh_raid_aggression_from_bravery()
	var defender_quota: int = get_defender_quota()
	var available_for_raid: int = living_fighters - defender_quota
	var volunteer_free: int = _count_raid_volunteers_free()
	available_for_raid = mini(available_for_raid, volunteer_free)
	if available_for_raid < MIN_RAID_PARTY_SIZE:
		_log_raid_decision_skip(
			"short_handed",
			"free=%d volunteers=%d need=%d" % [living_fighters - defender_quota, volunteer_free, MIN_RAID_PARTY_SIZE]
		)
		return

	var pick_ctx: Dictionary = _build_raid_pick_context(current_time)
	_log_raid_odds_for_neighbors(pick_ctx)
	var picked: Dictionary = RaidMotivePickerScript.pick(pick_ctx)
	if not picked.get("ok", false):
		var skip: String = str(picked.get("skip", "no_motive"))
		var detail: String = str(picked.get("detail", ""))
		_log_raid_decision_skip(skip, detail)
		_raid_pressure = 0.0
		var tree = territory.get_tree() if territory else null
		if tree:
			var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
			if pi and pi.is_enabled() and pi.has_method("raid_motive_skip"):
				pi.raid_motive_skip(clan_name, skip, detail)
		return

	_raid_decision_skip = ""
	_raid_pressure = 1.0
	var target: Node = picked.get("target") as Node
	if target == null or not is_instance_valid(target):
		_log_raid_decision_skip("no_target", "")
		return
	_start_raid(
		target,
		str(picked.get("why", "")),
		str(picked.get("goal", ""))
	)


func _raid_tune(key: String) -> Variant:
	if _raid_tuning_override.has(key):
		return _raid_tuning_override[key]
	if ClanBrainTuningConfig and ClanBrainTuningConfig.has_method("get_raid_tune_snapshot"):
		var snap: Dictionary = ClanBrainTuningConfig.get_raid_tune_snapshot()
		if snap.has(key):
			return snap[key]
	return RaidMotivePickerScript.tune_value({}, key)


func _raid_tune_snapshot() -> Dictionary:
	var snap: Dictionary = RaidMotivePickerScript.DEFAULT_TUNE.duplicate()
	if ClanBrainTuningConfig and ClanBrainTuningConfig.has_method("get_raid_tune_snapshot"):
		snap = ClanBrainTuningConfig.get_raid_tune_snapshot()
	for k in _raid_tuning_override:
		snap[k] = _raid_tuning_override[k]
	return snap


func _refresh_raid_aggression_from_bravery() -> void:
	## Clan aggression = mean fighter Bravery, tilted by leader (locks §4).
	var tune: Dictionary = _raid_tune_snapshot()
	var values: Array = []
	var bold_n: int = 0
	var timid_n: int = 0
	var leader_b: float = -1.0
	var owner: Node = null
	if territory and territory.get("owner_npc") != null and is_instance_valid(territory.get("owner_npc")):
		owner = territory.get("owner_npc")
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		var nt: String = str(n.get("npc_type")) if n.get("npc_type") != null else ""
		if nt != "caveman" and nt != "clansman":
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		var b: float = WeaponUseScript.bravery_of(n)
		values.append(b)
		if RaidMotivePickerScript.is_raid_bold(b, tune):
			bold_n += 1
		elif RaidMotivePickerScript.is_raid_timid(b, tune):
			timid_n += 1
		if owner != null and n == owner:
			leader_b = b
	raid_temper = RaidMotivePickerScript.aggression_from_braveries(values, leader_b, tune)
	var sendable_n: int = RaidMotivePickerScript.count_raid_volunteers(values, tune)
	var sig: String = "%.2f|%d|%d|%d" % [raid_temper, bold_n, timid_n, sendable_n]
	if sig == _raid_bravery_log_sig:
		return
	_raid_bravery_log_sig = sig
	var line: String = "RAID_BRAVERY clan=%s aggression=%.2f bold=%d timid=%d volunteers=%d" % [
		clan_name, raid_temper, bold_n, timid_n, sendable_n
	]
	print(line)
	_notify_main_blood_proof(line)


func _count_raid_volunteers_free() -> int:
	## Free fighters who are not timid (mid + bold may march).
	var tune: Dictionary = _raid_tune_snapshot()
	var n: int = 0
	for c in cavemen:
		if not is_instance_valid(c):
			continue
		var nt: String = str(c.get("npc_type")) if c.get("npc_type") != null else ""
		if nt != "caveman" and nt != "clansman":
			continue
		if c.has_method("is_dead") and c.is_dead():
			continue
		if territory and c in territory.assigned_defenders:
			continue
		var b: float = WeaponUseScript.bravery_of(c)
		if RaidMotivePickerScript.is_raid_volunteer(b, tune):
			n += 1
	return n


func _build_raid_pick_context(now: float) -> Dictionary:
	_refresh_raid_aggression_from_bravery()
	var living: int = _living_clan_fighters()
	var defender_quota: int = get_defender_quota()
	var sendable: int = mini(maxi(0, living - defender_quota), _count_raid_volunteers_free())
	var rows: Array = []
	if territory:
		for enemy_claim in get_neighbor_claims():
			if not is_instance_valid(enemy_claim):
				continue
			var enemy_clan: String = str(enemy_claim.get("clan_name")) if enemy_claim.get("clan_name") != null else ""
			var dist: float = territory.global_position.distance_to(enemy_claim.global_position)
			var prizes: Dictionary = _enemy_claim_prize_flags(enemy_claim)
			var odds_bits: Dictionary = _enemy_claim_odds_flags(enemy_claim)
			rows.append({
				"claim": enemy_claim,
				"clan": enemy_clan,
				"distance": dist,
				"their_fighters": _count_enemy_fighters(enemy_claim),
				"their_away": int(odds_bits.get("their_away", 0)),
				"their_morale": float(odds_bits.get("their_morale", 50.0)),
				"shamed": bool(odds_bits.get("shamed", false)),
				"has_food": bool(prizes.get("has_food", false)),
				"has_woman": bool(prizes.get("has_woman", false)),
				"has_animal": bool(prizes.get("has_animal", false)),
				"need": prizes,
			})
	_refresh_stamped_rival()
	_sync_theft_open_from_prizes(rows)
	return {
		"living_fighters": living,
		"sendable": sendable,
		"food_days": float(clan_metrics.get("food_days_buffer", 0.0)),
		"morale": clan_morale,
		"temper": raid_temper,
		"neighbors": rows,
		"wrongs": ClanFeudScript.wrongs_from_lines(_feud_lines),
		"feud_lines": _feud_lines.duplicate(true),
		"stamped_rival": _stamped_rival,
		"last_quiet_at": _last_raid_quiet_at,
		"now": now,
		"tune": _raid_tune_snapshot(),
		"our_need": _compute_our_raid_need(),
		"alert": alert_level >= AlertLevel.SKIRMISH,
		"alert_detail": "level=%d" % int(alert_level),
		"hunting": is_hunting(),
		"cooldown_ok": true,
		"trade_blocked": false,
	}


## Neighbor facts for the odds gate (morale / away / shame). Shame buff is not built yet;
## low clan morale still counts as a soft opportunity / lower expected meet.
func _enemy_claim_odds_flags(enemy_claim: Node) -> Dictionary:
	var out := {"their_away": 0, "their_morale": 50.0, "shamed": false}
	if enemy_claim == null:
		return out
	var brain = enemy_claim.get("clan_brain") if enemy_claim.get("clan_brain") != null else null
	if brain == null:
		return out
	if brain.get("clan_morale") != null:
		out["their_morale"] = float(brain.get("clan_morale"))
	var low_morale: float = float(_raid_tune("raid_odds_low_morale"))
	if float(out["their_morale"]) < low_morale:
		out["shamed"] = true
	var away: int = 0
	if brain.get("_record_party") is Dictionary:
		var party: Dictionary = brain.get("_record_party")
		if not party.is_empty() and str(party.get("phase", "")) != "done":
			var ids: Variant = party.get("member_ids", [])
			if ids is Array:
				away = ids.size()
	out["their_away"] = away
	return out


func _compute_our_raid_need() -> String:
	var women: int = 0
	var animals: int = 0
	var woman_slots: int = 0
	var animal_slots: int = 0
	for npc in clan_members:
		if not is_instance_valid(npc):
			continue
		var tp: String = str(npc.get("npc_type"))
		if tp == "woman":
			women += 1
		elif tp == "sheep" or tp == "goat":
			animals += 1
	if territory and territory.get_tree():
		var our_clan: String = clan_name
		for b in territory.get_tree().get_nodes_in_group("buildings"):
			if not is_instance_valid(b):
				continue
			if str(b.get("clan_name")) != our_clan:
				continue
			if b.global_position.distance_to(territory.global_position) > float(territory.get("radius") if territory.get("radius") != null else 400.0):
				continue
			var btype: int = int(b.get("building_type")) if b.get("building_type") != null else -1
			if btype == ResourceData.ResourceType.LIVING_HUT and b.has_method("get_woman_slot_count"):
				woman_slots += int(b.get_woman_slot_count())
			elif btype == ResourceData.ResourceType.FARM or btype == ResourceData.ResourceType.DAIRY_FARM:
				var slots: Variant = b.get("animal_slots")
				if slots is Array:
					animal_slots += slots.size()
	if women < maxi(1, woman_slots) and woman_slots > 0:
		return "women"
	if woman_slots == 0 and women == 0:
		return "women"
	if animals < animal_slots and animal_slots > 0:
		return "animals"
	if animals == 0 and animal_slots > 0:
		return "animals"
	return "food"


func _enemy_claim_prize_flags(enemy_claim: Node) -> Dictionary:
	var flags := {"women": false, "animals": false, "food": false, "has_food": false, "has_woman": false, "has_animal": false}
	if enemy_claim == null:
		return flags
	var inv: Variant = enemy_claim.get("inventory")
	if inv and _claim_inventory_has_food(inv):
		flags["food"] = true
		flags["has_food"] = true
	var enemy_clan: String = str(enemy_claim.get("clan_name")) if enemy_claim.get("clan_name") != null else ""
	if enemy_clan == "" or territory == null or not territory.get_tree():
		return flags
	for npc in _npc_snapshot if not _npc_snapshot.is_empty() else territory.get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		var nc: String = str(npc.get("clan_name")) if npc.get("clan_name") != null else ""
		if nc != enemy_clan:
			continue
		var tp: String = str(npc.get("npc_type"))
		if tp == "woman":
			flags["has_woman"] = true
			if not RaidMotivePickerScript.npc_is_sheltered(npc):
				flags["women"] = true
		elif tp == "sheep" or tp == "goat":
			flags["has_animal"] = true
			if not RaidMotivePickerScript.npc_is_sheltered(npc):
				flags["animals"] = true
	# Sheltered prizes in buildings count for has_woman/has_animal via building scan
	var claim_pos: Vector2 = enemy_claim.global_position
	var claim_rad: float = float(enemy_claim.get("radius")) if enemy_claim.get("radius") != null else 400.0
	for b in territory.get_tree().get_nodes_in_group("buildings"):
		if not is_instance_valid(b):
			continue
		if str(b.get("clan_name")) != enemy_clan:
			continue
		if b.global_position.distance_to(claim_pos) > claim_rad:
			continue
		if _building_has_woman(b):
			flags["has_woman"] = true
		if _building_has_animals(b):
			flags["has_animal"] = true
	return flags


func _enemy_claim_need_flags(enemy_claim: Node) -> Dictionary:
	return _enemy_claim_prize_flags(enemy_claim)


func _notify_main_capture_proof(line: String) -> void:
	if territory == null or not territory.get_tree():
		return
	var main = territory.get_tree().get_first_node_in_group("main")
	if main and main.has_method("register_raid_capture_proof_line"):
		main.register_raid_capture_proof_line(line)


func record_raid_wrong(enemy_clan: String, kind: String, extra: Dictionary = {}) -> void:
	if enemy_clan == "" or kind == "":
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	var entry: Dictionary = {"enemy": enemy_clan, "kind": kind, "at": now}
	for k in extra:
		entry[k] = extra[k]
	_raid_wrongs.append(entry)
	if kind == RaidMotivePickerScript.KIND_KILLED:
		_feud_lines = ClanFeudScript.open_blood(_feud_lines, enemy_clan, now)
	elif kind == RaidMotivePickerScript.KIND_STOLE:
		var stole_goal: String = str(extra.get("stole_goal", extra.get("goal", RaidMotivePickerScript.GOAL_TAKE_WOMEN)))
		_feud_lines = ClanFeudScript.open_theft(_feud_lines, enemy_clan, now, stole_goal)
	_refresh_stamped_rival()
	var wrong_line: String = "RAID_WRONG clan=%s enemy=%s kind=%s" % [clan_name, enemy_clan, kind]
	print(wrong_line)
	_notify_main_capture_proof(wrong_line)
	_notify_main_blood_proof(wrong_line)
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_wrong"):
			pi.raid_wrong(clan_name, enemy_clan, kind)


func _refresh_stamped_rival() -> void:
	var prev: String = _stamped_rival
	_stamped_rival = ClanFeudScript.stamped_rival(_feud_lines)
	if _stamped_rival != prev and _stamped_rival != "":
		var stamp_line: String = "FEUD_STAMP clan=%s rival=%s score=%d" % [
			clan_name,
			_stamped_rival,
			ClanFeudScript.score(ClanFeudScript.get_line(_feud_lines, _stamped_rival)),
		]
		print(stamp_line)
		_notify_main_blood_proof(stamp_line)


func get_stamped_rival() -> String:
	_refresh_stamped_rival()
	return _stamped_rival


func get_feud_lines() -> Dictionary:
	return _feud_lines.duplicate(true)


## Theft clears when they no longer hold the matching prize (raid.md).
func _sync_theft_open_from_prizes(neighbor_rows: Array) -> void:
	for clan_key in ClanFeudScript.open_theft_clans(_feud_lines):
		var clan: String = str(clan_key)
		var line: Dictionary = ClanFeudScript.get_line(_feud_lines, clan)
		var goal: String = str(line.get("theft_goal", RaidMotivePickerScript.GOAL_TAKE_WOMEN))
		var row: Dictionary = {}
		for n in neighbor_rows:
			if n is Dictionary and str(n.get("clan", "")) == clan:
				row = n
				break
		if row.is_empty():
			continue
		var still_holds: bool = false
		match goal:
			RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
				still_holds = bool(row.get("has_animal", false))
			_:
				still_holds = bool(row.get("has_woman", false))
		if not still_holds:
			_feud_lines = ClanFeudScript.clear_theft(_feud_lines, clan)
			print("FEUD_THEFT_CLEAR clan=%s enemy=%s why=no_prize" % [clan_name, clan])
	_refresh_stamped_rival()


## Both brains write the same fight; answer oldest blood on our kill of them.
func record_feud_fighter_death(
	other_clan: String,
	victim_name: String,
	killer_name: String,
	we_killed_them: bool
) -> void:
	if other_clan == "" or other_clan == clan_name:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	_feud_lines = ClanFeudScript.record_death_pair(
		_feud_lines, other_clan, victim_name, killer_name, now, we_killed_them
	)
	if we_killed_them:
		var answered: Dictionary = ClanFeudScript.answer_oldest_blood(_feud_lines)
		_feud_lines = answered.get("lines", _feud_lines)
		if bool(answered.get("answered", false)):
			_apply_blood_answered(str(answered.get("clan", "")), true)
	else:
		_feud_lines = ClanFeudScript.open_blood(_feud_lines, other_clan, now)
	_refresh_stamped_rival()


func _apply_blood_answered(answered_enemy: String, we_are_winner: bool) -> void:
	var shame: float = float(_raid_tune("raid_feud_shame_morale"))
	var embolden: float = float(_raid_tune("raid_feud_embolden_morale"))
	if we_are_winner:
		_apply_clan_morale_delta(embolden, "emboldened")
		var win_line: String = "FEUD_ANSWER clan=%s enemy=%s role=winner" % [clan_name, answered_enemy]
		print(win_line)
		_notify_main_blood_proof(win_line)
		## Shame the answered enemy clan if their brain is alive.
		var tree = territory.get_tree() if territory else null
		if tree and answered_enemy != "":
			var enemy_brain: ClanBrain = _brain_for_clan_name(answered_enemy, tree)
			if enemy_brain:
				enemy_brain._apply_clan_morale_delta(shame, "shame")
				var lose_line: String = "FEUD_ANSWER clan=%s enemy=%s role=loser" % [answered_enemy, clan_name]
				print(lose_line)
				_notify_main_blood_proof(lose_line)
				if enemy_brain.has_method("_notify_main_blood_proof"):
					enemy_brain._notify_main_blood_proof(lose_line)
	else:
		_apply_clan_morale_delta(shame, "shame")
		var lose_self: String = "FEUD_ANSWER clan=%s enemy=%s role=loser" % [clan_name, answered_enemy]
		print(lose_self)
		_notify_main_blood_proof(lose_self)


func _touch_raid_quiet() -> void:
	_last_raid_quiet_at = Time.get_ticks_msec() / 1000.0


func _living_clan_fighters() -> int:
	var count_bodies: bool = territory != null and bool(territory.get_meta("raid_proof_count_bodies", false))
	if not count_bodies and roster != null and SettlementPartyScript.home_fighter_count(roster) > 0:
		return SettlementPartyScript.home_fighter_count(roster)
	var n: int = 0
	for body in cavemen:
		if body == null or not is_instance_valid(body):
			continue
		if body.has_method("is_dead") and body.is_dead():
			continue
		n += 1
	return n


func _count_living_fighters_in_tree() -> int:
	if territory == null or not territory.get_tree():
		return 0
	var n: int = 0
	for npc in territory.get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		var nc: String = str(npc.get("clan_name")) if npc.get("clan_name") != null else ""
		if nc.to_lower() != clan_name.to_lower():
			continue
		var tp: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
		if tp != "caveman" and tp != "clansman":
			continue
		if npc.has_method("is_dead") and npc.is_dead():
			continue
		n += 1
	return n


func _nearest_neighbor_distance() -> float:
	var nearest: float = INF
	if territory == null:
		return 1.0
	for enemy_claim in nearby_enemy_claims:
		if not is_instance_valid(enemy_claim):
			continue
		nearest = minf(nearest, territory.global_position.distance_to(enemy_claim.global_position))
	if nearest == INF:
		return 1.0
	return maxf(nearest, 1.0)


func _find_weak_enemy() -> Node:
	"""Legacy helper. Live starts use RaidMotivePicker odds gate; no blunt size skip here."""
	var best_target: Node = null
	var best_score: float = -INF
	var our_strength: int = _living_clan_fighters()
	if our_strength <= 0 or territory == null:
		return null

	var sendable: int = maxi(0, our_strength - get_defender_quota())
	var ctx: Dictionary = {
		"living_fighters": our_strength,
		"sendable": sendable,
	}
	var tune: Dictionary = _raid_tune_snapshot()
	for enemy_claim in nearby_enemy_claims:
		if not is_instance_valid(enemy_claim):
			continue
		var enemy_clan: String = str(enemy_claim.get("clan_name")) if enemy_claim.get("clan_name") != null else ""
		var odds_bits: Dictionary = _enemy_claim_odds_flags(enemy_claim)
		var row: Dictionary = {
			"claim": enemy_claim,
			"clan": enemy_clan,
			"distance": territory.global_position.distance_to(enemy_claim.global_position),
			"their_fighters": _count_enemy_fighters(enemy_claim),
			"their_away": int(odds_bits.get("their_away", 0)),
			"their_morale": float(odds_bits.get("their_morale", 50.0)),
			"shamed": bool(odds_bits.get("shamed", false)),
		}
		var feud_tip: bool = ClanFeudScript.neighbor_has_open_wrong(_feud_lines, enemy_clan) \
			or enemy_clan == _stamped_rival
		var gate: Dictionary = RaidMotivePickerScript.evaluate_odds_gate(ctx, row, tune, feud_tip)
		if not bool(gate.get("ok", false)):
			continue
		var score: float = float(gate.get("score", 0.0))
		if score > best_score:
			best_score = score
			best_target = enemy_claim

	return best_target

func _find_best_raid_target() -> Node:
	"""Find the best raid target based on multiple factors."""
	return _find_weak_enemy()  # For now, same logic


func _start_raid(target: Node, why: String = "", goal: String = "") -> void:
	"""Set raid intent - NPCs will discover this and self-organize."""
	if not target or not is_instance_valid(target):
		return
	if is_hunting():
		_cancel_hunt("raid_started")
	var motive_min: float = float(_raid_tune("raid_motive_min_morale"))
	if clan_morale < motive_min:
		print("RAID_SKIP clan=%s reason=shaken bar=%.1f need=%.1f" % [clan_name, clan_morale, motive_min])
		return
	
	var target_clan: String = target.get("clan_name") if "clan_name" in target else "enemy"

	print("⚔️ ClanBrain %s: Setting raid intent against %s" % [clan_name, target_clan])
	
	# Calculate raider quota from living fighters, not corpses still listed in cavemen.
	var defender_quota: int = get_defender_quota()
	var living_now: int = _living_clan_fighters()
	## Blood-proof harness: stale _npc_snapshot can empty cavemen — recount from the tree.
	if living_now < MIN_RAID_PARTY_SIZE and DebugConfig and bool(DebugConfig.get("enable_raid_blood_proof")):
		_npc_snapshot = []
		_refresh_clan_members()
		if territory:
			territory.set_meta("defender_quota", 0)
		defender_quota = 0
		living_now = _living_clan_fighters()
		if living_now < MIN_RAID_PARTY_SIZE:
			living_now = _count_living_fighters_in_tree()
	_refresh_raid_aggression_from_bravery()
	var volunteer_free: int = _count_raid_volunteers_free()
	var raider_quota: int = mini(MAX_RAID_PARTY_SIZE, living_now - defender_quota)
	raider_quota = mini(raider_quota, volunteer_free)
	
	if raider_quota < MIN_RAID_PARTY_SIZE:
		print("⚔️ ClanBrain %s: Not enough fighters for raid (need %d, have %d available living=%d quota=%d volunteers=%d)" % [
			clan_name, MIN_RAID_PARTY_SIZE, raider_quota, living_now, defender_quota, volunteer_free
		])
		return

	var target_pos: Vector2 = target.global_position
	var our_pos: Vector2 = territory.global_position
	# Rally inside own claim — leader waits at center until party is formed
	var rally_point: Vector2 = our_pos
	
	# Set raid intent - NPCs will read this
	raid_intent["state"] = RaidState.RECRUITING
	raid_intent["target"] = target
	raid_intent["target_position"] = target_pos
	raid_intent["rally_point"] = rally_point
	raid_intent["raider_quota"] = raider_quota
	raid_intent["start_time"] = Time.get_ticks_msec() / 1000.0
	raid_intent["why"] = why
	raid_intent["goal"] = goal
	raid_intent["enemy_kills"] = 0
	raid_intent["building_target"] = null
	raid_intent["captures_done"] = 0
	raid_intent["building_down_logged"] = false
	raid_intent["raid_building_goal_locked"] = false
	raid_intent["raid_prizes"] = []
	raid_intent["food_arrived"] = false
	
	_last_raid_time = Time.get_ticks_msec() / 1000.0
	_touch_raid_quiet()
	strategic_state = StrategicState.RAIDING
	
	# Raid test instrumentation
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_started"):
			pi.raid_started(clan_name, target_clan)
	
	# Store intent on land claim so NPCs can discover it
	if territory:
		territory.set_meta("raid_intent", raid_intent.duplicate())
	
	_form_raid_party(raider_quota)

func _update_raid(delta: float) -> void:
	"""Update raid intent state based on NPC progress."""
	if raid_intent["state"] == RaidState.NONE:
		return
	
	# Check if target is still valid
	var target: Node = raid_intent["target"]
	if not target or not is_instance_valid(target):
		_complete_raid("target_destroyed")
		return
	
	# Hardening: target ownership changed (now friendly) - cancel raid
	if target.get("clan_name") == clan_name:
		_complete_raid("target_now_friendly")
		return
	
	# Count raiders who have joined (via land claim pool or meta)
	var raider_count: int = _count_active_raiders()
	_keep_raid_followers_on_leader()
	_stamp_raid_leg()
	
	match raid_intent["state"]:
		RaidState.RECRUITING:
			_tick_raid_form_up()
			if bool(territory.get_meta("raid_form_left", false)):
				if raid_intent["state"] == RaidState.RECRUITING:
					_log_raid_phase_change("RECRUITING", "ACTIVE")
					raid_intent["state"] = RaidState.ACTIVE
					raid_intent["phase_start_time"] = Time.get_ticks_msec() / 1000.0
					if territory:
						territory.set_meta("raid_intent", raid_intent.duplicate())
					print("⚔️ ClanBrain %s: Raid active with %d raiders" % [clan_name, _count_active_raiders()])
		
		RaidState.ACTIVE:
			_tick_raid_march_modes()
			_tick_raid_goals(delta)
			_tick_raid_prize_states()
			var cap_eval: Dictionary = RaidMotivePickerScript.evaluate_capture_prizes(raid_intent.get("raid_prizes", []))
			var goal_str: String = str(raid_intent.get("goal", ""))
			if cap_eval.get("failed", false) and (
				goal_str == RaidMotivePickerScript.GOAL_TAKE_WOMEN
				or goal_str == RaidMotivePickerScript.GOAL_TAKE_ANIMALS
			):
				_log_raid_goal_fail("no_prizes_home")
				_begin_raid_retreat("goal_failed")
			elif _walk_home_with_prize():
				_begin_raid_retreat("prize_in_hand")
			elif _raid_goal_is_complete():
				_log_raid_goal_done()
				_begin_raid_retreat("goal_done")
			elif _raid_clan_morale_should_calloff():
				_begin_raid_retreat("morale")
			elif raider_count < MIN_RAID_PARTY_SIZE:
				_cancel_raid("raiders_lost")
		
		RaidState.RETREATING:
			# Home is the land claim. She must arrive too. The stall ends a party that never arrives.
			_tick_raid_prize_states()
			var retreat_elapsed: float = (Time.get_ticks_msec() / 1000.0) - float(raid_intent["phase_start_time"])
			var leader_home: Node = _raid_party_leader_node()
			var inside_home: bool = leader_home is Node2D and _is_in_own_claim(leader_home as Node2D)
			var stall_sec: float = float(_raid_tune("raid_home_stall_sec"))
			var still_following: bool = _walk_home_with_prize()
			var home_ready: bool = inside_home and not RaidMotivePickerScript.home_waits_for_prize(inside_home, still_following)
			if RaidMotivePickerScript.raid_home_done(home_ready, retreat_elapsed, stall_sec):
				_finish_capture_on_the_way_home()
				_complete_raid("retreat_complete" if inside_home else "home_stall")

func _raid_clan_morale_should_calloff() -> bool:
	if clan_morale >= CLAN_MORALE_RAID_CALLOFF:
		return false
	print("RAID_CALLOFF clan=%s reason=morale bar=%.1f" % [clan_name, clan_morale])
	return true


func _apply_clan_morale_delta(delta: float, why: String) -> void:
	var prev: float = clan_morale
	clan_morale = clampf(clan_morale + delta, 0.0, 100.0)
	if absf(clan_morale - prev) < 0.001:
		return
	print("NPC_CLAN_MORALE clan=%s bar=%.1f why=%s" % [clan_name, clan_morale, why])


func _log_raid_decision_skip(reason: String, detail: String) -> void:
	var sig: String = RaidMotivePickerScript.skip_signature(reason, detail)
	if _raid_decision_skip == sig:
		return
	_raid_decision_skip = sig
	if detail == "":
		print("RAID_SKIP clan=%s reason=%s" % [clan_name, reason])
	else:
		print("RAID_SKIP clan=%s reason=%s %s" % [clan_name, reason, detail])
	_notify_main_raid_decision_proof("skip", reason)


func _notify_main_raid_decision_proof(kind: String, detail: String = "") -> void:
	if territory == null or not territory.get_tree():
		return
	var main = territory.get_tree().get_first_node_in_group("main")
	if main and main.has_method("register_raid_decision_proof"):
		main.register_raid_decision_proof(kind, detail, clan_name)


func _note_raid_too_few(living: int) -> void:
	if _raid_too_few_logged:
		return
	_raid_too_few_logged = true
	print("RAID_SKIP clan=%s reason=too_few living=%d need=%d" % [clan_name, living, RAID_POPULATION_THRESHOLD])


func _tick_clan_morale_drift(delta: float) -> void:
	if raid_intent["state"] != RaidState.NONE:
		_clan_morale_drift_log_acc = 0.0
		return
	if absf(clan_morale - CLAN_MORALE_DEFAULT) < 0.25:
		_clan_morale_drift_log_acc = 0.0
		if absf(clan_morale - CLAN_MORALE_DEFAULT) >= 0.05:
			clan_morale = CLAN_MORALE_DEFAULT
			print("NPC_CLAN_MORALE clan=%s bar=%.1f why=drift" % [clan_name, clan_morale])
		else:
			clan_morale = CLAN_MORALE_DEFAULT
		return
	var step: float = CLAN_MORALE_DRIFT_PER_SEC * delta
	if clan_morale > CLAN_MORALE_DEFAULT:
		clan_morale = maxf(CLAN_MORALE_DEFAULT, clan_morale - step)
	else:
		clan_morale = minf(CLAN_MORALE_DEFAULT, clan_morale + step)
	_clan_morale_drift_log_acc += delta
	if _clan_morale_drift_log_acc >= 2.0:
		_clan_morale_drift_log_acc = 0.0
		print("NPC_CLAN_MORALE clan=%s bar=%.1f why=drift" % [clan_name, clan_morale])


static func _brain_for_clan_name(clan: String, tree: SceneTree) -> ClanBrain:
	if clan == "" or tree == null:
		return null
	for claim in tree.get_nodes_in_group("land_claims"):
		if not is_instance_valid(claim):
			continue
		if str(claim.get("clan_name")) != clan:
			continue
		var brain: Variant = claim.get_clan_brain() if claim.has_method("get_clan_brain") else claim.get("clan_brain")
		return brain as ClanBrain
	return null


static func note_member_death(dead: Node) -> void:
	if dead == null or not is_instance_valid(dead):
		return
	if dead.is_in_group("player"):
		return
	var ntype: String = str(dead.get("npc_type")) if dead.get("npc_type") != null else ""
	if not SettlementRosterScript.is_person_type(ntype):
		return
	var clan: String = str(dead.get("clan_name")) if dead.get("clan_name") != null else ""
	var brain: ClanBrain = _brain_for_clan_name(clan, dead.get_tree())
	if brain and brain.has_method("forget_dead_member"):
		brain.forget_dead_member(dead)


static func on_raider_death(dead: Node) -> void:
	if dead == null or not is_instance_valid(dead):
		return
	if not dead.has_meta("raid_joined") or dead.get_meta("raid_joined") != true:
		return
	var clan: String = str(dead.get("clan_name")) if dead.get("clan_name") != null else ""
	var tree: SceneTree = dead.get_tree()
	var brain: ClanBrain = _brain_for_clan_name(clan, tree)
	if brain == null:
		return
	var leader: Node = brain._raid_party_leader_node()
	if leader == dead:
		brain._apply_clan_morale_delta(CLAN_MORALE_RAID_LEADER_DEATH, "leader")
	else:
		brain._apply_clan_morale_delta(CLAN_MORALE_RAIDER_DEATH, "death")


static func on_raider_kill(killer: Node, victim: Node) -> void:
	if killer == null or not is_instance_valid(killer):
		return
	if not killer.has_meta("raid_joined") or killer.get_meta("raid_joined") != true:
		return
	var clan: String = ""
	if killer.has_method("get_clan_name"):
		clan = str(killer.get_clan_name())
	elif killer.get("clan_name") != null:
		clan = str(killer.get("clan_name"))
	var brain: ClanBrain = _brain_for_clan_name(clan, killer.get_tree())
	if brain:
		brain._apply_clan_morale_delta(CLAN_MORALE_RAIDER_KILL, "kill")
		brain._on_raid_enemy_fighter_killed(victim)
		brain._touch_raid_quiet()
	## Feud death pairs / blood answer run from on_our_fighter_slain (single writer).


static func on_our_fighter_slain(victim: Node, attacker: Node) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	var vtype: String = str(victim.get("npc_type")) if victim.get("npc_type") != null else ""
	if vtype != "caveman" and vtype != "clansman":
		return
	var victim_clan: String = str(victim.get("clan_name")) if victim.get("clan_name") != null else ""
	if victim_clan == "":
		return
	var attacker_clan: String = ""
	if attacker and is_instance_valid(attacker):
		if attacker.has_method("get_clan_name"):
			attacker_clan = str(attacker.get_clan_name())
		elif attacker.get("clan_name") != null:
			attacker_clan = str(attacker.get("clan_name"))
	if attacker_clan == "" or attacker_clan == victim_clan:
		return
	var tree: SceneTree = victim.get_tree()
	var brain: ClanBrain = _brain_for_clan_name(victim_clan, tree)
	if brain:
		## Opens blood pressure (until answered) + feud line / death pair via mutual write.
		brain.record_raid_wrong(attacker_clan, RaidMotivePickerScript.KIND_KILLED)
		brain._touch_raid_quiet()
	if attacker and is_instance_valid(attacker):
		_record_mutual_feud_death(attacker, victim)


static func _npc_display_name(npc: Node) -> String:
	if npc == null:
		return ""
	if npc.has_method("get_display_name"):
		return str(npc.get_display_name())
	if npc.get("display_name") != null and str(npc.get("display_name")) != "":
		return str(npc.get("display_name"))
	if npc.get("npc_name") != null and str(npc.get("npc_name")) != "":
		return str(npc.get("npc_name"))
	return str(npc.name)


static func _record_mutual_feud_death(killer: Node, victim: Node) -> void:
	if killer == null or victim == null:
		return
	if not is_instance_valid(killer) or not is_instance_valid(victim):
		return
	var killer_clan: String = ""
	if killer.has_method("get_clan_name"):
		killer_clan = str(killer.get_clan_name())
	elif killer.get("clan_name") != null:
		killer_clan = str(killer.get("clan_name"))
	var victim_clan: String = str(victim.get("clan_name")) if victim.get("clan_name") != null else ""
	if killer_clan == "" or victim_clan == "" or killer_clan == victim_clan:
		return
	var vtype: String = str(victim.get("npc_type")) if victim.get("npc_type") != null else ""
	if vtype != "caveman" and vtype != "clansman":
		return
	var tree: SceneTree = killer.get_tree()
	if tree == null:
		tree = victim.get_tree()
	var killer_name: String = _npc_display_name(killer)
	var victim_name: String = _npc_display_name(victim)
	var killer_brain: ClanBrain = _brain_for_clan_name(killer_clan, tree)
	var victim_brain: ClanBrain = _brain_for_clan_name(victim_clan, tree)
	## Killer clan: we killed them (may answer oldest blood).
	if killer_brain:
		killer_brain.record_feud_fighter_death(victim_clan, victim_name, killer_name, true)
	## Victim clan: they killed us (counts + open blood already via record_raid_wrong).
	if victim_brain:
		victim_brain.record_feud_fighter_death(killer_clan, victim_name, killer_name, false)


static func on_raider_break(npc: Node) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	if not npc.has_meta("raid_joined") or npc.get_meta("raid_joined") != true:
		return
	var flee_until: float = float(npc.get_meta("flee_until_sec", 0.0))
	if npc.has_meta("clan_morale_break_flee_until"):
		if float(npc.get_meta("clan_morale_break_flee_until")) == flee_until:
			return
	npc.set_meta("clan_morale_break_flee_until", flee_until)
	var clan: String = str(npc.get("clan_name")) if npc.get("clan_name") != null else ""
	var name_s: String = _npc_display_name(npc)
	var MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
	var bar: float = MoraleBarScript.current(npc)
	var line: float = MoraleBarScript.flight_line(npc)
	print("RAID_BREAK clan=%s name=%s bar=%.1f line=%.1f" % [clan, name_s, bar, line])
	var tree: SceneTree = npc.get_tree() if npc.is_inside_tree() else null
	var brain: ClanBrain = _brain_for_clan_name(clan, tree) if tree else null
	if brain:
		brain._apply_clan_morale_delta(CLAN_MORALE_RAIDER_BREAK, "break")
		if brain.has_method("_notify_main_blood_proof"):
			brain._notify_main_blood_proof(
				"RAID_BREAK clan=%s name=%s bar=%.1f line=%.1f" % [clan, name_s, bar, line]
			)


func _begin_raid_retreat(reason: String) -> void:
	_log_raid_phase_change("ACTIVE", "RETREATING")
	raid_intent["state"] = RaidState.RETREATING
	raid_intent["retreat_reason"] = reason
	raid_intent["phase_start_time"] = Time.get_ticks_msec() / 1000.0
	if territory:
		raid_intent["target_position"] = territory.global_position
		territory.set_meta("raid_intent", raid_intent.duplicate())
	_send_raid_party_home()
	if reason == "enemies_defeated":
		print("⚔️ ClanBrain %s: Enemies defeated, retreat intent set" % clan_name)
	elif reason == "prize_in_hand":
		print("⚔️ ClanBrain %s: Prize in hand, walking home" % clan_name)
	else:
		print("⚔️ ClanBrain %s: Raid called off (%s)" % [clan_name, reason])


func _send_raid_party_home() -> void:
	var leader: Node = _raid_party_leader_node()
	var party: Array = _raid_party_follower_list()
	if leader != null and is_instance_valid(leader):
		party.append(leader)
	for body in party:
		if body == null or not is_instance_valid(body):
			continue
		if body.has_method("is_dead") and body.is_dead():
			continue
		if body != leader and body.has_method("set_follow_mode_from_string"):
			body.set_follow_mode_from_string("FOLLOW")
		body.set("combat_target", null)
		body.set("combat_target_id", -1)
		var combat_comp: Node = body.get_node_or_null("CombatComponent")
		if combat_comp and combat_comp.has_method("clear_target"):
			combat_comp.clear_target()
		var fsm: Node = body.get_node_or_null("FSM")
		if fsm == null or not fsm.has_method("change_state"):
			continue
		if body == leader:
			if str(fsm.get("current_state_name")) != "raid":
				fsm.change_state("raid")
		elif str(fsm.get("current_state_name")) != "party":
			fsm.change_state("party")


func _log_raid_phase_change(old_phase: String, new_phase: String) -> void:
	"""Log raid phase transitions for debugging."""
	print("RAID_PHASE clan=%s %s→%s raiders=%d" % [clan_name, old_phase, new_phase, _count_active_raiders()])
	if DebugConfig and DebugConfig.enable_party_hunt_debug:
		print("🟥 PARTY/HUNT RAID PHASE: %s %s → %s" % [clan_name, old_phase, new_phase])
	var tree = territory.get_tree() if territory else null
	if not tree:
		return
	var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("raid_phase_changed"):
		pi.raid_phase_changed(clan_name, old_phase, new_phase)

func _count_active_raiders() -> int:
	"""Count NPCs who have joined the raid (by checking their meta)."""
	var count: int = 0
	for npc in cavemen:
		if not is_instance_valid(npc):
			continue
		if npc.has_meta("raid_joined") and npc.get_meta("raid_joined") == true:
			count += 1
	return count

func _complete_raid(reason: String) -> void:
	"""Complete the current raid - clear intent."""
	var raid_duration: float = (Time.get_ticks_msec() / 1000.0) - raid_intent["start_time"]
	print("⚔️ ClanBrain %s: Raid completed (%s) after %.1fs" % [clan_name, reason, raid_duration])
	
	# Instrumentation: log raid completion
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_completed"):
			var target_clan_str: String = ""
			var rtgt = raid_intent.get("target") if raid_intent else null
			if rtgt != null and is_instance_valid(rtgt):
				var cn = rtgt.get("clan_name")
				if cn != null:
					target_clan_str = str(cn)
			pi.raid_completed(clan_name, reason, raid_duration, target_clan_str)
	
	_disband_raid_party(reason)
	
	# Explicit cleanup: remove raid_joined meta from all raiders
	for npc in cavemen:
		if is_instance_valid(npc) and npc.has_meta("raid_joined") and npc.get_meta("raid_joined") == true:
			npc_leave_raid(npc)
	
	# Reset raid intent
	raid_intent["state"] = RaidState.NONE
	raid_intent["target"] = null
	raid_intent["target_position"] = Vector2.ZERO
	raid_intent["rally_point"] = Vector2.ZERO
	raid_intent["raider_quota"] = 0
	raid_intent["phase_start_time"] = 0.0
	raid_intent["why"] = ""
	raid_intent["goal"] = ""
	raid_intent["enemy_kills"] = 0
	raid_intent["building_target"] = null
	raid_intent["captures_done"] = 0
	raid_intent["building_down_logged"] = false
	raid_intent["raid_building_goal_locked"] = false
	raid_intent["raid_prizes"] = []
	raid_intent["food_arrived"] = false
	_touch_raid_quiet()
	_last_raid_time = Time.get_ticks_msec() / 1000.0
	if territory:
		territory.remove_meta("raid_intent")
	
	# Return to recovering state
	if strategic_state == StrategicState.RAIDING:
		strategic_state = StrategicState.RECOVERING

func _cancel_raid(reason: String) -> void:
	"""Cancel the current raid."""
	print("⚔️ ClanBrain %s: Raid cancelled (%s)" % [clan_name, reason])
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_aborted"):
			pi.raid_aborted(clan_name, reason)
	_complete_raid(reason)

func is_raiding() -> bool:
	"""Check if a raid is in progress."""
	return raid_intent["state"] != RaidState.NONE

func get_raid_state() -> int:
	"""Get current raid state."""
	return raid_intent["state"]

func get_raid_intent() -> Dictionary:
	"""Get raid intent for NPCs to read."""
	return raid_intent

# === Party membership. The brain picks the men. ===

func should_npc_raid(npc: Node) -> bool:
	## The brain already formed the party. A man who was not picked does not join.
	if raid_intent["state"] == RaidState.NONE:
		return false
	if not npc or not is_instance_valid(npc):
		return false
	var is_leader: bool = _raid_party_leader_node() == npc
	var is_follower: bool = false
	for f in _raid_party_follower_list():
		if f == npc:
			is_follower = true
			break
	return RaidMotivePickerScript.on_formed_party(is_leader, is_follower)

func npc_join_raid(npc: Node) -> void:
	"""The brain marks a man it already put on the raiding party."""
	if not npc or not is_instance_valid(npc):
		return
	npc.set_meta("raid_joined", true)
	const MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
	npc.set_meta("flight_line_offset", MoraleBarScript.RAID_FLIGHT_LINE_OFFSET)

func npc_leave_raid(npc: Node) -> void:
	"""NPC leaves the raid (on death, flee, etc)."""
	if not npc or not is_instance_valid(npc):
		return
	npc.remove_meta("raid_joined")
	npc.remove_meta("raid_back_to_goal")
	npc.remove_meta("raid_leg")
	npc.remove_meta("raid_leg_fight_open")
	if npc.has_meta("raid_road_answer"):
		npc.remove_meta("raid_road_answer")
	if npc.has_meta("raid_answer_thrower"):
		npc.remove_meta("raid_answer_thrower")
	if npc.has_meta("flight_line_offset"):
		npc.remove_meta("flight_line_offset")

func get_raid_target_position() -> Vector2:
	"""Get the raid target position (NPCs call this for navigation)."""
	return raid_intent["target_position"]

func get_raid_rally_point() -> Vector2:
	"""Get the raid rally point (NPCs call this for assembly)."""
	return raid_intent["rally_point"]


func _split_party_roles(candidates: Array, max_count: int) -> Dictionary:
	var owner: Node = null
	if territory and territory.get("owner_npc") != null and is_instance_valid(territory.get("owner_npc")):
		owner = territory.get("owner_npc")
	var leader: Node = null
	if owner != null and candidates.has(owner):
		leader = owner
	elif not candidates.is_empty():
		leader = candidates[0]
	var followers: Array = []
	var cap: int = maxi(0, max_count - 1)
	for n in candidates:
		if not is_instance_valid(n) or n == leader:
			continue
		if str(n.get("npc_type")) == "caveman":
			continue
		followers.append(n)
		if followers.size() >= cap:
			break
	return {"leader": leader, "followers": followers}


func _form_raid_party(max_raiders: int) -> void:
	"""Clan leader leads when he is free. Bold men march; timid stay home (locks §4)."""
	if not territory:
		return
	var tune: Dictionary = _raid_tune_snapshot()
	var reserve_n: int = maxi(get_defender_quota(), cavemen.size() / 3)
	var candidates: Array = []
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n in territory.assigned_defenders:
			continue
		var nt: String = str(n.get("npc_type")) if n.get("npc_type") != null else ""
		if nt != "caveman" and nt != "clansman":
			continue
		candidates.append(n)
	var owner: Node = null
	if territory.get("owner_npc") != null and is_instance_valid(territory.get("owner_npc")):
		owner = territory.get("owner_npc")
	var leader: Node = null
	if owner != null and candidates.has(owner):
		leader = owner
	elif not candidates.is_empty():
		## Prefer the boldest free man when the owner is not free.
		candidates.sort_custom(func(a: Node, b: Node) -> bool:
			return WeaponUseScript.bravery_of(a) > WeaponUseScript.bravery_of(b)
		)
		leader = candidates[0]
	if leader == null or not is_instance_valid(leader):
		return
	var follower_pool: Array = []
	for n in candidates:
		if n == leader:
			continue
		follower_pool.append(n)
	## Timid first → home guard; bold march.
	follower_pool.sort_custom(func(a: Node, b: Node) -> bool:
		return WeaponUseScript.bravery_of(a) < WeaponUseScript.bravery_of(b)
	)
	var max_home: int = maxi(0, follower_pool.size() - (MIN_RAID_PARTY_SIZE - 1))
	var home_skip: int = 0
	for i in range(follower_pool.size()):
		if home_skip >= max_home:
			break
		var nb: float = WeaponUseScript.bravery_of(follower_pool[i])
		if RaidMotivePickerScript.is_raid_timid(nb, tune):
			home_skip += 1
		elif home_skip < reserve_n:
			home_skip += 1
		else:
			break
	var home_names: PackedStringArray = PackedStringArray()
	var home_men: Array = []
	for i in range(home_skip):
		var posted: Node = follower_pool[i]
		home_names.append(str(posted.get("npc_name")))
		home_men.append(posted)
	var march_pool: Array = []
	for i in range(home_skip, follower_pool.size()):
		var m: Node = follower_pool[i]
		if RaidMotivePickerScript.is_raid_timid(WeaponUseScript.bravery_of(m), tune):
			home_names.append(str(m.get("npc_name")))
			home_men.append(m)
			continue
		march_pool.append(m)
	march_pool.sort_custom(func(a: Node, b: Node) -> bool:
		return WeaponUseScript.bravery_of(a) > WeaponUseScript.bravery_of(b)
	)
	var followers: Array = []
	var cap: int = maxi(0, mini(max_raiders, candidates.size()) - 1)
	for m2 in march_pool:
		if followers.size() >= cap:
			break
		followers.append(m2)
	if followers.is_empty():
		return
	for posted_man in home_men:
		_post_raid_home_guard(posted_man)
	territory.set_meta("raid_party_leader", leader)
	territory.set_meta("raid_party_followers", followers.duplicate())
	territory.set_meta("raid_form_left", false)
	territory.set_meta("raid_home_guard", home_names)
	territory.set_meta("raid_home_posted", home_men)
	territory.remove_meta("raid_form_logged")
	for f in followers:
		if not is_instance_valid(f):
			continue
		if f.has_meta("raid_form_best_dist"):
			f.remove_meta("raid_form_best_dist")
		if f.has_meta("raid_form_stuck_t"):
			f.remove_meta("raid_form_stuck_t")
	leader.set("is_hostile", true)
	npc_join_raid(leader)
	for f in followers:
		if not is_instance_valid(f):
			continue
		f.set("is_herded", true)
		f.set("herder", leader)
		f.set("follow_is_ordered", true)
		f.set("herd_mentality_active", true)
		if f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string("FOLLOW")
		PartyCommandUtils.apply_context_to_follower(leader, f)
		if HerdManager:
			HerdManager.register_follower(leader, f)
		var fsm_f = f.get_node_or_null("FSM")
		if fsm_f and fsm_f.has_method("change_state"):
			fsm_f.evaluation_timer = 0.0
			fsm_f.change_state("party")
		npc_join_raid(f)
	var lfsm = leader.get_node_or_null("FSM")
	if lfsm and lfsm.has_method("change_state"):
		lfsm.evaluation_timer = 0.0
		lfsm.change_state("raid")
	if leader.has_method("set_raid_form_signal"):
		leader.set_raid_form_signal(true)
	var tree = territory.get_tree() if territory else null
	if tree:
		_notify_party_instrument(true, leader, followers, "raid_start")
	var lname: String = str(leader.get("npc_name")) if leader.get("npc_name") != null else str(leader.name)
	var why_log: String = str(raid_intent.get("why", ""))
	var goal_log: String = str(raid_intent.get("goal", ""))
	var target_log: String = ""
	var rt: Variant = raid_intent.get("target")
	if rt and is_instance_valid(rt):
		target_log = str(rt.get("clan_name")) if rt.get("clan_name") != null else ""
	var start_line: String = "RAID_START clan=%s why=%s goal=%s target=%s leader=%s party=%d home_guard=%d names=%s" % [
		clan_name, why_log, goal_log, target_log, lname, followers.size() + 1, home_names.size(), ",".join(home_names)
	]
	print(start_line)
	_notify_main_capture_proof(start_line)
	_notify_main_blood_proof(start_line)
	var tree2 = territory.get_tree() if territory else null
	if tree2:
		var pi2 = tree2.root.get_node_or_null("PlaytestInstrumentor")
		if pi2 and pi2.is_enabled() and pi2.has_method("raid_motive_start"):
			pi2.raid_motive_start(clan_name, why_log, goal_log, target_log)
	_notify_main_raid_decision_proof("start", why_log)


func _raid_party_leader_node() -> Node:
	if not territory or not territory.has_meta("raid_party_leader"):
		return null
	var l: Variant = territory.get_meta("raid_party_leader")
	if l == null or not is_instance_valid(l):
		return null
	return l as Node


func _raid_party_follower_list() -> Array:
	if not territory or not territory.has_meta("raid_party_followers"):
		return []
	var raw: Variant = territory.get_meta("raid_party_followers")
	return raw as Array if raw is Array else []


func _set_raid_party_followers(followers: Array) -> void:
	if territory:
		territory.set_meta("raid_party_followers", followers.duplicate())


func _is_in_own_claim(body: Node2D) -> bool:
	if not territory or body == null:
		return false
	var rad: float = float(territory.get("radius")) if territory.get("radius") != null else 400.0
	return territory.global_position.distance_to(body.global_position) <= rad


func _tick_raid_form_up() -> void:
	if not territory:
		return
	var leader: Node = _raid_party_leader_node()
	if leader == null:
		_cancel_raid("no_raid_leader")
		return
	var followers: Array = _raid_party_follower_list()
	var pruned: Array = []
	var inside: int = 0
	var outside: int = 0
	var now: float = Time.get_ticks_msec() / 1000.0
	for f in followers:
		if f == null or not is_instance_valid(f):
			continue
		if f.has_method("is_dead") and f.is_dead():
			npc_leave_raid(f)
			continue
		if not f.has_meta("raid_joined"):
			continue
		var body: Node2D = f as Node2D
		if body == null:
			continue
		if _is_in_own_claim(body):
			inside += 1
			pruned.append(f)
			continue
		outside += 1
		var dist: float = territory.global_position.distance_to(body.global_position)
		var best: float = float(f.get_meta("raid_form_best_dist", dist + 1.0))
		if dist < best - 8.0:
			f.set_meta("raid_form_best_dist", dist)
			f.set_meta("raid_form_stuck_t", now)
		else:
			var stuck_since: float = float(f.get_meta("raid_form_stuck_t", now))
			if now - stuck_since >= RAID_FORM_STUCK_SEC:
				npc_leave_raid(f)
				if HerdManager and is_instance_valid(leader):
					HerdManager.unregister_follower(leader, f)
				f.set("follow_is_ordered", false)
				f.set("is_herded", false)
				f.set("herder", null)
				print("RAID_FORM drop=%s reason=stuck" % str(f.get("npc_name")))
				continue
		pruned.append(f)
	_set_raid_party_followers(pruned)
	var living: int = 1
	for f in pruned:
		if is_instance_valid(f):
			living += 1
	if living < MIN_RAID_PARTY_SIZE:
		_cancel_raid("party_too_small")
		return
	if territory.has_method("has_village_intruder") and territory.has_village_intruder():
		return
	var all_in: bool = outside == 0 and inside == pruned.size()
	if not territory.has_meta("raid_form_logged"):
		var lname: String = str(leader.get("npc_name"))
		print("RAID_FORM leader=%s inside=%d outside=%d signal=1" % [lname, inside, outside])
		territory.set_meta("raid_form_logged", true)
	if not all_in:
		return
	if not _is_in_own_claim(leader as Node2D):
		return
	if leader.has_method("set_raid_form_signal"):
		leader.set_raid_form_signal(false)
	territory.set_meta("raid_form_left", true)
	var lname2: String = str(leader.get("npc_name"))
	print("RAID_LEAVE leader=%s raiders=%d" % [lname2, living])


func _tick_raid_march_modes() -> void:
	var leader: Node = _raid_party_leader_node()
	if leader == null or not is_instance_valid(leader):
		return
	var target: Node = raid_intent.get("target")
	if target == null or not is_instance_valid(target):
		return
	var enemy_rad: float = float(target.get("radius")) if target.get("radius") != null else 400.0
	var dist: float = leader.global_position.distance_to(target.global_position)
	var use_attack: bool = dist <= enemy_rad
	var followers: Array = _raid_party_follower_list()
	for f in followers:
		if f == null or not is_instance_valid(f):
			continue
		if not bool(f.get("follow_is_ordered")):
			continue
		var want: String = "ATTACK" if use_attack else "FOLLOW"
		var have: String = "FOLLOW"
		if f.has_method("get_follow_mode_string"):
			have = f.get_follow_mode_string()
		if have != want and f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string(want)
			if want == "ATTACK" and not territory.has_meta("raid_line_logged"):
				territory.set_meta("raid_line_logged", true)
				print("RAID_LINE leader=%s mode=ATTACK" % str(leader.get("npc_name")))


func _tick_raid_goals(delta: float) -> void:
	var goal: String = str(raid_intent.get("goal", ""))
	var target: Node = raid_intent.get("target")
	if target == null or not is_instance_valid(target):
		return
	match goal:
		RaidMotivePickerScript.GOAL_FOOD:
			_tick_raid_food_loot(target)
		RaidMotivePickerScript.GOAL_TAKE_WOMEN, RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
			_tick_raid_capture_setup(target, goal, delta)
		_:
			pass


func _tick_raid_food_loot(enemy_claim: Node) -> void:
	var leader: Node = _raid_party_leader_node()
	if leader == null or not is_instance_valid(leader):
		return
	var rad: float = float(enemy_claim.get("radius")) if enemy_claim.get("radius") != null else 400.0
	if leader.global_position.distance_to(enemy_claim.global_position) > rad:
		return
	if not bool(raid_intent.get("food_arrived", false)):
		raid_intent["food_arrived"] = true
		print("RAID_FOOD clan=%s phase=arrived" % clan_name)
		var tree_f = territory.get_tree() if territory else null
		if tree_f:
			var pi_f = tree_f.root.get_node_or_null("PlaytestInstrumentor")
			if pi_f and pi_f.is_enabled() and pi_f.has_method("raid_food"):
				pi_f.raid_food(clan_name, "arrived")
	var inv: Variant = enemy_claim.get("inventory")
	if inv == null:
		return
	var raiders: Array = _raid_party_follower_list()
	raiders.append(leader)
	for body in raiders:
		if body == null or not is_instance_valid(body):
			continue
		if body.has_method("is_dead") and body.is_dead():
			continue
		if not bool(body.get_meta("raid_joined", false)) and body != leader:
			continue
		if body.global_position.distance_to(enemy_claim.global_position) > rad:
			continue
		var npc_inv: Variant = body.get("inventory")
		if npc_inv == null:
			continue
		if _inventory_has_no_room(body):
			continue
		for i in range(inv.slot_count):
			var slot = inv.slots[i]
			if slot == null or not slot is Dictionary:
				continue
			var item_type = slot.get("type")
			var count: int = int(slot.get("count", 0))
			if item_type == null or count <= 0 or not ResourceData.is_food(item_type):
				continue
			var moved: int = mini(count, 1)
			if not npc_inv.can_add_item(item_type, moved):
				continue
			if not inv.remove_item(item_type, moved):
				continue
			if not npc_inv.add_item(item_type, moved):
				inv.add_item(item_type, moved)
				continue
			break


func _raider_can_hit_building(building: Node) -> bool:
	if building == null or not is_instance_valid(building) or not (building is Node2D):
		return false
	var origin: Vector2 = (building as Node2D).global_position
	var reach: float = ThrowHitResolverScript.SPEAR_RANGE_PX
	var men: Array = _raid_party_follower_list()
	var leader: Node = _raid_party_leader_node()
	if leader != null:
		men.append(leader)
	for body in men:
		if body == null or not is_instance_valid(body) or not (body is Node2D):
			continue
		if body.has_method("is_dead") and bool(body.call("is_dead")):
			continue
		if origin.distance_to((body as Node2D).global_position) <= reach:
			return true
	return false


func _tick_raid_capture_setup(enemy_claim: Node, goal: String, delta: float) -> void:
	var bt: Variant = raid_intent.get("building_target")
	var building_goal_locked: bool = bool(raid_intent.get("raid_building_goal_locked", false))
	if bt != null and is_instance_valid(bt):
		# The watch may hit the hut, but only once a man in the party is close enough to strike it.
		if DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")) and bt.has_method("take_damage") and _raider_can_hit_building(bt):
			bt.take_damage(120.0 * delta)
		if is_instance_valid(bt):
			return
	var building_fell: bool = (bt != null and not is_instance_valid(bt)) or (
		building_goal_locked and not bool(raid_intent.get("building_down_logged", false))
	)
	if building_fell:
		if not bool(raid_intent.get("building_down_logged", false)):
			raid_intent["building_down_logged"] = true
			print("RAID_BUILDING_DOWN clan=%s goal=%s" % [clan_name, goal])
			_notify_main_capture_proof("RAID_BUILDING_DOWN clan=%s goal=%s" % [clan_name, goal])
			var tree = territory.get_tree() if territory else null
			if tree:
				var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
				if pi and pi.is_enabled() and pi.has_method("raid_building_down"):
					pi.raid_building_down(clan_name, goal)
		raid_intent["building_target"] = null
		raid_intent["raid_building_goal_locked"] = false
		if territory:
			territory.set_meta("raid_intent", raid_intent.duplicate())
		_try_raid_capture_pending(enemy_claim, goal)
		return
	if bool(raid_intent.get("building_down_logged", false)):
		_try_raid_capture_pending(enemy_claim, goal)
		return
	var picked: Node = _pick_raid_prize_building(enemy_claim, goal)
	if picked:
		_snapshot_raid_prizes_from_building(picked, goal, enemy_claim)
		raid_intent["building_target"] = picked
		raid_intent["raid_building_goal_locked"] = true
		if territory:
			territory.set_meta("raid_intent", raid_intent.duplicate())
		print("RAID_GOAL clan=%s goal=%s building=%s" % [clan_name, goal, picked.name])
		_notify_main_capture_proof("RAID_GOAL clan=%s goal=%s building=%s" % [clan_name, goal, picked.name])
		var tree2 = territory.get_tree() if territory else null
		if tree2:
			var pi2 = tree2.root.get_node_or_null("PlaytestInstrumentor")
			if pi2 and pi2.is_enabled() and pi2.has_method("raid_goal"):
				pi2.raid_goal(clan_name, goal, picked.name)
	else:
		_snapshot_loose_raid_prizes(enemy_claim, goal)
		_try_raid_capture_pending(enemy_claim, goal)


func _stole_goal_for_capture(goal: String) -> String:
	if goal == RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
		return RaidMotivePickerScript.GOAL_TAKE_ANIMALS
	return RaidMotivePickerScript.GOAL_TAKE_WOMEN


func _append_raid_prize_entry(prize: Node, victim_clan: String) -> void:
	if prize == null or not is_instance_valid(prize):
		return
	var prizes: Array = raid_intent.get("raid_prizes", []) as Array
	var pid: int = prize.get_instance_id()
	for e in prizes:
		if e is Dictionary and int(e.get("prize_id", 0)) == pid:
			return
	prize.set_meta("raid_prize_victim_clan", victim_clan)
	var pname: String = str(prize.get("npc_name")) if prize.get("npc_name") != null else str(prize.name)
	prizes.append({"prize_id": pid, "state": "pending", "name": pname})
	raid_intent["raid_prizes"] = prizes
	print("RAID_PRIZE clan=%s prize=%s state=pending why=snapshot" % [clan_name, pname])
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_prize"):
			pi.raid_prize(clan_name, pname, "pending", "snapshot")


func _snapshot_raid_prizes_from_building(building: Node, goal: String, enemy_claim: Node) -> void:
	if building == null or enemy_claim == null:
		return
	var victim_clan: String = str(enemy_claim.get("clan_name")) if enemy_claim.get("clan_name") != null else ""
	raid_intent["raid_prizes"] = []
	if goal == RaidMotivePickerScript.GOAL_TAKE_WOMEN:
		var slots: Variant = building.get("woman_slots")
		if slots is Array:
			for w in slots:
				if w != null and is_instance_valid(w):
					_append_raid_prize_entry(w as Node, victim_clan)
					break
	elif goal == RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
		var aslots: Variant = building.get("animal_slots")
		if aslots is Array:
			for a in aslots:
				if a != null and is_instance_valid(a):
					_append_raid_prize_entry(a as Node, victim_clan)


func _snapshot_loose_raid_prizes(enemy_claim: Node, goal: String) -> void:
	if not (raid_intent.get("raid_prizes", []) as Array).is_empty():
		return
	var victim_clan: String = str(enemy_claim.get("clan_name")) if enemy_claim.get("clan_name") != null else ""
	if territory == null or not territory.get_tree():
		return
	if goal == RaidMotivePickerScript.GOAL_TAKE_WOMEN:
		for npc in territory.get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(npc) or str(npc.get("clan_name")) != victim_clan:
				continue
			if str(npc.get("npc_type")) != "woman":
				continue
			if RaidMotivePickerScript.npc_is_sheltered(npc):
				continue
			_append_raid_prize_entry(npc, victim_clan)
			return
	elif goal == RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
		for npc in territory.get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(npc) or str(npc.get("clan_name")) != victim_clan:
				continue
			var tp: String = str(npc.get("npc_type"))
			if tp != "sheep" and tp != "goat":
				continue
			if RaidMotivePickerScript.npc_is_sheltered(npc):
				continue
			_append_raid_prize_entry(npc, victim_clan)


func _begin_raid_capture(prize: Node, leader: Node) -> bool:
	if prize == null or not is_instance_valid(prize) or leader == null:
		return false
	var goal: String = _stole_goal_for_capture(str(raid_intent.get("goal", "")))
	var vc: String = str(prize.get_meta("raid_prize_victim_clan", ""))
	if vc == "":
		var tgt: Node = raid_intent.get("target")
		if tgt:
			vc = str(tgt.get("clan_name")) if tgt.get("clan_name") != null else ""
	var tree = territory.get_tree() if territory else null
	var vb: ClanBrain = _brain_for_clan_name(vc, tree) if tree else null
	if prize.has_method("try_begin_raid_capture"):
		return prize.try_begin_raid_capture(leader as Node2D, goal, vb)
	return false


func _try_raid_capture_pending(_enemy_claim: Node, _goal: String) -> void:
	var leader: Node = _raid_party_leader_node()
	if leader == null or not is_instance_valid(leader):
		return
	var prizes: Array = raid_intent.get("raid_prizes", []) as Array
	for entry in prizes:
		if entry is not Dictionary or str(entry.get("state", "")) != "pending":
			continue
		var pid: int = int(entry.get("prize_id", 0))
		var node: Node = instance_from_id(pid)
		if node == null or not is_instance_valid(node):
			_set_raid_prize_state(pid, "lost", "gone")
			continue
		if bool(node.get_meta("raid_capture_taken", false)):
			continue
		_begin_raid_capture(node, leader)


func _set_raid_prize_state(prize_id: int, new_state: String, why: String) -> void:
	var result: Dictionary = RaidMotivePickerScript.apply_prize_state(raid_intent.get("raid_prizes", []), prize_id, new_state, why)
	raid_intent["raid_prizes"] = result.get("states", [])
	for ev in result.get("events", []):
		if ev is not Dictionary:
			continue
		print("RAID_PRIZE clan=%s prize=%s state=%s why=%s" % [
			clan_name, str(ev.get("name", "?")), str(ev.get("state", "")), str(ev.get("why", ""))
		])
		_notify_main_capture_proof("RAID_PRIZE clan=%s prize=%s state=%s why=%s" % [
			clan_name, str(ev.get("name", "?")), str(ev.get("state", "")), str(ev.get("why", ""))
		])
		var tree = territory.get_tree() if territory else null
		if tree:
			var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
			if pi and pi.is_enabled() and pi.has_method("raid_prize"):
				pi.raid_prize(clan_name, str(ev.get("name", "?")), str(ev.get("state", "")), str(ev.get("why", "")))
	if territory:
		territory.set_meta("raid_intent", raid_intent.duplicate())


func _tick_raid_prize_states() -> void:
	var goal: String = str(raid_intent.get("goal", ""))
	if goal != RaidMotivePickerScript.GOAL_TAKE_WOMEN and goal != RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
		return
	var leader: Node = _raid_party_leader_node()
	for entry in raid_intent.get("raid_prizes", []) as Array:
		if entry is not Dictionary or str(entry.get("state", "")) != "pending":
			continue
		var pid: int = int(entry.get("prize_id", 0))
		var node: Node = instance_from_id(pid)
		if node == null or not is_instance_valid(node):
			_set_raid_prize_state(pid, "lost", "invalid")
			continue
		if node.has_method("is_dead") and node.is_dead():
			_set_raid_prize_state(pid, "lost", "dead")
			continue
		if node.has_method("is_wild") and node.is_wild() and not bool(node.get("is_herded")):
			_set_raid_prize_state(pid, "lost", "wild")
			continue
		var capture_taken: bool = bool(node.get_meta("raid_capture_taken", false))
		var still_herded: bool = bool(node.get("is_herded"))
		if RaidMotivePickerScript.prize_follow_lost(capture_taken, still_herded):
			_set_raid_prize_state(pid, "lost", "herd_lost")
			continue
		if still_herded and leader != null:
			var h: Node = node.get("herder")
			if h == null or not is_instance_valid(h) or not bool(h.get_meta("raid_joined", false)):
				_set_raid_prize_state(pid, "lost", "herd_lost")


func _prize_on_raid_list(prize: Node) -> bool:
	if prize == null:
		return false
	var pid: int = prize.get_instance_id()
	for entry in raid_intent.get("raid_prizes", []) as Array:
		if entry is Dictionary and int(entry.get("prize_id", 0)) == pid:
			return true
	return false


func _log_raid_goal_fail(reason: String) -> void:
	var goal: String = str(raid_intent.get("goal", ""))
	print("RAID_GOAL_FAIL clan=%s goal=%s reason=%s" % [clan_name, goal, reason])
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_goal_fail"):
			pi.raid_goal_fail(clan_name, goal, reason)


func _pick_raid_prize_building(enemy_claim: Node, goal: String) -> Node:
	if territory == null or not territory.get_tree():
		return null
	var enemy_clan: String = str(enemy_claim.get("clan_name")) if enemy_claim.get("clan_name") != null else ""
	var claim_pos: Vector2 = enemy_claim.global_position
	var claim_rad: float = float(enemy_claim.get("radius")) if enemy_claim.get("radius") != null else 400.0
	var best: Node = null
	var best_dist: float = INF
	for b in territory.get_tree().get_nodes_in_group("buildings"):
		if not is_instance_valid(b):
			continue
		if str(b.get("clan_name")) != enemy_clan:
			continue
		if b.global_position.distance_to(claim_pos) > claim_rad:
			continue
		var btype: int = int(b.get("building_type")) if b.get("building_type") != null else -1
		if goal == RaidMotivePickerScript.GOAL_TAKE_WOMEN:
			if btype != ResourceData.ResourceType.LIVING_HUT:
				continue
			if not _building_has_woman(b):
				continue
		elif goal == RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
			var pen_hut := btype == ResourceData.ResourceType.LIVING_HUT and str(b.get("hut_specialty")) == "pen"
			if btype != ResourceData.ResourceType.FARM and btype != ResourceData.ResourceType.DAIRY_FARM and not pen_hut:
				continue
			if not _building_has_animals(b):
				continue
		else:
			continue
		var d: float = claim_pos.distance_to(b.global_position)
		if d < best_dist:
			best_dist = d
			best = b
	return best


func _building_has_animals(building: Node) -> bool:
	if building == null or not building.has_method("get"):
		return false
	var slots: Variant = building.get("animal_slots")
	if slots is Array:
		for a in slots:
			if a != null and is_instance_valid(a):
				return true
	return false


func _building_has_woman(building: Node) -> bool:
	if building == null:
		return false
	var slots: Variant = building.get("woman_slots")
	if slots is Array:
		for w in slots:
			if w != null and is_instance_valid(w):
				return true
	return false


func _try_raid_herd_loose_prizes(enemy_claim: Node, goal: String) -> void:
	_snapshot_loose_raid_prizes(enemy_claim, goal)
	_try_raid_capture_pending(enemy_claim, goal)


func _on_raid_enemy_fighter_killed(victim: Node) -> void:
	if raid_intent["state"] != RaidState.ACTIVE:
		return
	if victim == null or not is_instance_valid(victim):
		return
	var goal: String = str(raid_intent.get("goal", ""))
	if goal != RaidMotivePickerScript.GOAL_WEAKEN:
		return
	var target: Node = raid_intent.get("target")
	if target == null or not is_instance_valid(target):
		return
	var victim_clan: String = str(victim.get("clan_name")) if victim.get("clan_name") != null else ""
	var target_clan: String = str(target.get("clan_name")) if target.get("clan_name") != null else ""
	if victim_clan != target_clan:
		return
	var vtype: String = str(victim.get("npc_type")) if victim.get("npc_type") != null else ""
	if vtype != "caveman" and vtype != "clansman":
		return
	raid_intent["enemy_kills"] = int(raid_intent.get("enemy_kills", 0)) + 1
	if territory:
		territory.set_meta("raid_intent", raid_intent.duplicate())
	var need: int = int(_raid_tune("raid_weaken_kills"))
	var count: int = int(raid_intent.get("enemy_kills", 0))
	var vname: String = _npc_display_name(victim)
	var kill_line: String = "RAID_KILL clan=%s enemy=%s victim=%s count=%d need=%d" % [
		clan_name, victim_clan, vname, count, need
	]
	print(kill_line)
	_notify_main_blood_proof(kill_line)
	_notify_main_capture_proof(kill_line)


func _log_raid_odds_for_neighbors(pick_ctx: Dictionary) -> void:
	var neighbors: Array = pick_ctx.get("neighbors", []) as Array
	var tune: Dictionary = pick_ctx.get("tune", {}) as Dictionary
	var feud_lines: Dictionary = pick_ctx.get("feud_lines", {}) as Dictionary
	var stamped: String = str(pick_ctx.get("stamped_rival", ""))
	for n in neighbors:
		if n is not Dictionary:
			continue
		var target_clan: String = str(n.get("clan", ""))
		var tip: bool = ClanFeudScript.neighbor_has_open_wrong(feud_lines, target_clan) or target_clan == stamped
		var gate: Dictionary = RaidMotivePickerScript.evaluate_odds_gate(pick_ctx, n, tune, tip)
		_emit_raid_odds_line(target_clan, gate, tip, float(n.get("distance", 0.0)))


func _emit_raid_odds_line(target_clan: String, gate: Dictionary, tip: bool, distance: float = -1.0) -> void:
	var dist_s: String = ("%.0f" % distance) if distance >= 0.0 else "?"
	var line: String = "RAID_ODDS clan=%s target=%s ok=%s hard=%s score=%.2f win=%.2f dist=%s tip=%s detail=%s" % [
		clan_name,
		target_clan,
		"yes" if bool(gate.get("ok", false)) else "no",
		"yes" if bool(gate.get("hard", false)) else "no",
		float(gate.get("score", 0.0)),
		float(gate.get("win_ratio", 0.0)),
		dist_s,
		"yes" if tip else "no",
		str(gate.get("detail", "")),
	]
	print(line)
	_notify_main_blood_proof(line)


func log_raid_odds_for_target(target_clan: String, neighbor_row: Dictionary, pick_ctx: Dictionary, tip: bool) -> Dictionary:
	## Public helper for blood-proof harness (one explicit gate log).
	var tune: Dictionary = pick_ctx.get("tune", {}) as Dictionary
	var gate: Dictionary = RaidMotivePickerScript.evaluate_odds_gate(pick_ctx, neighbor_row, tune, tip)
	_emit_raid_odds_line(target_clan, gate, tip, float(neighbor_row.get("distance", 0.0)))
	return gate


func _notify_main_blood_proof(line: String) -> void:
	if territory == null or not territory.get_tree():
		return
	var main = territory.get_tree().get_first_node_in_group("main")
	if main and main.has_method("register_raid_blood_proof_line"):
		main.register_raid_blood_proof_line(line)


func notify_raid_capture_home(captor_clan: String) -> void:
	## Legacy entry; use notify_raid_capture_home_for_npc when the prize node is known.
	if captor_clan != clan_name:
		return


func notify_raid_capture_home_for_npc(prize: Node) -> void:
	if prize == null or not is_instance_valid(prize):
		return
	if raid_intent["state"] == RaidState.NONE:
		return
	if not _prize_on_raid_list(prize):
		return
	var pid: int = prize.get_instance_id()
	_set_raid_prize_state(pid, "joined", "home")
	if prize.has_method("_clear_herd"):
		prize._clear_herd("raid_capture_done")
	## Taking a matching prize back answers an open theft against that clan.
	var target: Node = raid_intent.get("target")
	if target and is_instance_valid(target):
		var enemy: String = str(target.get("clan_name")) if target.get("clan_name") != null else ""
		if enemy != "" and ClanFeudScript.get_line(_feud_lines, enemy).get("theft_open", false):
			_feud_lines = ClanFeudScript.clear_theft(_feud_lines, enemy)
			_refresh_stamped_rival()
			print("FEUD_THEFT_CLEAR clan=%s enemy=%s why=prize_back" % [clan_name, enemy])


func _raid_goal_is_complete() -> bool:
	var goal: String = str(raid_intent.get("goal", ""))
	var tune: Dictionary = _raid_tune_snapshot()
	match goal:
		RaidMotivePickerScript.GOAL_WEAKEN:
			return RaidMotivePickerScript.is_weaken_goal_done(int(raid_intent.get("enemy_kills", 0)), tune)
		RaidMotivePickerScript.GOAL_FOOD:
			var target: Node = raid_intent.get("target")
			var store_food: bool = false
			if target and is_instance_valid(target):
				var inv: Variant = target.get("inventory")
				store_food = _claim_inventory_has_food(inv)
			return RaidMotivePickerScript.is_food_goal_done(
				bool(raid_intent.get("food_arrived", false)),
				_raid_all_in_range_no_room(),
				store_food
			)
		RaidMotivePickerScript.GOAL_TAKE_WOMEN, RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
			return RaidMotivePickerScript.evaluate_capture_prizes(raid_intent.get("raid_prizes", [])).get("done", false)
	return false


func _walk_home_with_prize() -> bool:
	var counts: Dictionary = _pending_prize_counts()
	return RaidMotivePickerScript.walk_home_with_prize(int(counts.get("pending", 0)), int(counts.get("in_hand", 0)))


func _pending_prize_counts() -> Dictionary:
	var pending := 0
	var in_hand := 0
	var goal: String = str(raid_intent.get("goal", ""))
	if goal != RaidMotivePickerScript.GOAL_TAKE_WOMEN and goal != RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
		return {"pending": 0, "in_hand": 0}
	for entry in raid_intent.get("raid_prizes", []) as Array:
		if entry is not Dictionary or str(entry.get("state", "")) != "pending":
			continue
		pending += 1
		var node: Node = instance_from_id(int(entry.get("prize_id", 0)))
		if node == null or not is_instance_valid(node):
			continue
		if bool(node.get_meta("raid_capture_taken", false)) and bool(node.get("is_herded")):
			in_hand += 1
	return {"pending": pending, "in_hand": in_hand}


func _finish_capture_on_the_way_home() -> void:
	if bool(raid_intent.get("goal_done_logged", false)):
		return
	var goal: String = str(raid_intent.get("goal", ""))
	if goal != RaidMotivePickerScript.GOAL_TAKE_WOMEN and goal != RaidMotivePickerScript.GOAL_TAKE_ANIMALS:
		return
	var cap_end: Dictionary = RaidMotivePickerScript.evaluate_capture_prizes(raid_intent.get("raid_prizes", []))
	if bool(cap_end.get("done", false)):
		_log_raid_goal_done()
	elif bool(cap_end.get("failed", false)):
		_log_raid_goal_fail("no_prizes_home")


func _log_raid_goal_done() -> void:
	raid_intent["goal_done_logged"] = true
	var goal: String = str(raid_intent.get("goal", ""))
	var done_line: String = "RAID_GOAL_DONE clan=%s goal=%s why=%s" % [clan_name, goal, str(raid_intent.get("why", ""))]
	print(done_line)
	_notify_main_capture_proof(done_line)
	_notify_main_blood_proof(done_line)
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_goal_done"):
			pi.raid_goal_done(clan_name, goal, str(raid_intent.get("why", "")))


func _raid_all_in_range_no_room() -> bool:
	var target: Node = raid_intent.get("target")
	if target == null or not is_instance_valid(target):
		return false
	var rad: float = float(target.get("radius")) if target.get("radius") != null else 400.0
	var leader: Node = _raid_party_leader_node()
	var any_in_range: bool = false
	var raiders: Array = _raid_party_follower_list()
	if leader:
		raiders.append(leader)
	for body in raiders:
		if body == null or not is_instance_valid(body):
			continue
		if body.has_method("is_dead") and body.is_dead():
			continue
		if body.global_position.distance_to(target.global_position) > rad:
			continue
		any_in_range = true
		if not _inventory_has_no_room(body):
			return false
	return any_in_range


func _inventory_has_no_room(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return true
	var inv: Variant = body.get("inventory")
	if inv == null or not inv.has_method("has_space"):
		return true
	return RaidMotivePickerScript.food_carry_stops(bool(inv.has_space()))


func _claim_inventory_has_food(inv: Variant) -> bool:
	if inv == null or not inv.has_method("get_slot_count"):
		return false
	for i in range(inv.slot_count):
		var slot = inv.slots[i]
		if slot == null or not slot is Dictionary:
			continue
		var item_type = slot.get("type")
		var count: int = int(slot.get("count", 0))
		if item_type != null and count > 0 and ResourceData.is_food(item_type):
			return true
	return false


func hand_raid_party_to_new_leader(new_leader: Node, old_leader_name: String) -> void:
	if not territory or new_leader == null or not is_instance_valid(new_leader):
		return
	if raid_intent["state"] == RaidState.NONE:
		return
	if not territory.has_meta("raid_party_leader"):
		return
	var followers: Array = _raid_party_follower_list()
	var kept: Array = []
	for f in followers:
		if f == null or not is_instance_valid(f):
			continue
		if f == new_leader:
			continue
		kept.append(f)
	_set_raid_party_followers(kept)
	var phase: String = "fight"
	if not bool(territory.get_meta("raid_form_left", false)):
		phase = "form"
	elif raid_intent["state"] == RaidState.RECRUITING:
		phase = "form"
	else:
		var target: Node = raid_intent.get("target")
		if target and is_instance_valid(target):
			var er: float = float(target.get("radius")) if target.get("radius") != null else 400.0
			if new_leader.global_position.distance_to(target.global_position) > er:
				phase = "march"
	followers = _raid_party_follower_list()
	for f in followers:
		if f == null or not is_instance_valid(f) or f == new_leader:
			continue
		f.set("is_herded", true)
		f.set("herder", new_leader)
		f.set("follow_is_ordered", true)
		if f.has_method("set_follow_mode_from_string"):
			var mode: String = "FOLLOW"
			if bool(territory.get_meta("raid_form_left", false)):
				var tgt: Node = raid_intent.get("target")
				if tgt and is_instance_valid(tgt):
					var er2: float = float(tgt.get("radius")) if tgt.get("radius") != null else 400.0
					if new_leader.global_position.distance_to(tgt.global_position) <= er2:
						mode = "ATTACK"
			f.set_follow_mode_from_string(mode)
		if HerdManager:
			HerdManager.register_follower(new_leader, f)
	new_leader.set("is_herded", false)
	new_leader.set("herder", null)
	new_leader.set("follow_is_ordered", false)
	npc_join_raid(new_leader)
	territory.set_meta("raid_party_leader", new_leader)
	if phase == "form" and new_leader.has_method("set_raid_form_signal"):
		new_leader.set_raid_form_signal(true)
	elif new_leader.has_method("set_raid_form_signal"):
		new_leader.set_raid_form_signal(false)
	var nfsm = new_leader.get_node_or_null("FSM")
	if nfsm and nfsm.has_method("change_state"):
		nfsm.evaluation_timer = 0.0
		nfsm.change_state("raid")
	print("RAID_SUCCESSION dead=%s new=%s phase=%s" % [
		old_leader_name, str(new_leader.get("npc_name")), phase
	])
	for entry in raid_intent.get("raid_prizes", []) as Array:
		if entry is not Dictionary or str(entry.get("state", "")) != "pending":
			continue
		var pid: int = int(entry.get("prize_id", 0))
		var prize: Node = instance_from_id(pid)
		if prize == null or not is_instance_valid(prize):
			_set_raid_prize_state(pid, "lost", "leader_death")
			continue
		if not bool(prize.get("is_herded")):
			continue
		if not _begin_raid_capture(prize, new_leader):
			_set_raid_prize_state(pid, "lost", "rebind_fail")


func apply_leader_death_shock(dead_leader_name: String) -> void:
	if not territory:
		return
	var tree = territory.get_tree()
	if tree == null:
		return
	const MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
	MoraleBarScript.apply_leader_death_clan(clan_name, tree, dead_leader_name)
	MoraleBarScript.apply_leader_shock_timer(clan_name, tree)
	print("NPC_LEADER_SHOCK clan=%s sec=%.0f dead=%s" % [
		clan_name, MoraleBarScript.LEADER_SHOCK_SEC, dead_leader_name
	])


func _post_raid_home_guard(man: Node) -> void:
	if man == null or not is_instance_valid(man) or territory == null:
		return
	if territory.has_method("add_defender"):
		territory.add_defender(man)
	man.set("defend_target", territory)
	man.set_meta("raid_home_posted", true)
	if man.has_meta("guard_rest_until"):
		man.remove_meta("guard_rest_until")
	if man.has_meta("defend_last_exit_time"):
		man.remove_meta("defend_last_exit_time")
	var quota: int = int(territory.get_meta("defender_quota", 0))
	var posted_count: int = territory.assigned_defenders.size()
	if posted_count > quota:
		territory.set_meta("defender_quota", posted_count)
	var fsm: Node = man.get_node_or_null("FSM")
	if fsm:
		fsm.evaluation_timer = 0.0


func _release_raid_home_guard() -> void:
	if territory == null or not territory.has_meta("raid_home_posted"):
		return
	var posted: Array = territory.get_meta("raid_home_posted", []) as Array
	for man in posted:
		if man == null or not is_instance_valid(man):
			continue
		man.remove_meta("raid_home_posted")
		man.set("defend_target", null)
		if territory.has_method("remove_defender"):
			territory.remove_defender(man)
		var fsm: Node = man.get_node_or_null("FSM")
		if fsm:
			fsm.evaluation_timer = 0.0
	territory.remove_meta("raid_home_posted")


func _stamp_raid_leg() -> void:
	## One person fight while the raid is active, and one on the walk home. A new leg clears the last fight.
	var step: int = int(raid_intent.get("state", 0))
	var party: Array = _raid_party_follower_list().duplicate()
	var leader: Node = _raid_party_leader_node()
	if leader != null:
		party.append(leader)
	for body in party:
		if body == null or not is_instance_valid(body):
			continue
		var prev: int = int(body.get_meta("raid_leg")) if body.has_meta("raid_leg") else -1
		if prev == step:
			continue
		body.set_meta("raid_leg", step)
		if body.has_meta("raid_back_to_goal"):
			body.remove_meta("raid_back_to_goal")
		if body.has_meta("raid_leg_fight_open"):
			body.remove_meta("raid_leg_fight_open")


func _keep_raid_followers_on_leader() -> void:
	var leader: Node = _raid_party_leader_node()
	if leader == null or not is_instance_valid(leader):
		return
	for f in _raid_party_follower_list():
		if f == null or not is_instance_valid(f):
			continue
		if f == leader:
			continue
		if f.has_method("is_dead") and bool(f.call("is_dead")):
			continue
		if bool(f.get("follow_is_ordered")) and f.get("herder") == leader:
			continue
		f.set("is_herded", true)
		f.set("herder", leader)
		f.set("follow_is_ordered", true)
		f.set("herd_mentality_active", true)
		if f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string("FOLLOW")
		PartyCommandUtils.apply_context_to_follower(leader, f)
		if HerdManager:
			HerdManager.register_follower(leader, f)


func _disband_raid_party(reason: String) -> void:
	_release_raid_home_guard()
	if not territory or not territory.has_meta("raid_party_leader"):
		return
	var leader: Node = territory.get_meta("raid_party_leader") as Node
	var followers: Array = territory.get_meta("raid_party_followers", []) as Array
	if leader and is_instance_valid(leader) and leader.has_method("set_raid_form_signal"):
		leader.set_raid_form_signal(false)
	territory.remove_meta("raid_party_leader")
	territory.remove_meta("raid_party_followers")
	territory.remove_meta("raid_form_left")
	territory.remove_meta("raid_form_logged")
	territory.remove_meta("raid_line_logged")
	territory.remove_meta("raid_home_guard")
	territory.remove_meta("leader_shock_logged")
	var lname: String = ""
	if leader and is_instance_valid(leader):
		lname = str(leader.get("npc_name")) if leader.get("npc_name") != null else str(leader.name)
		npc_leave_raid(leader)
		if leader.has_meta("formation_slots"):
			leader.remove_meta("formation_slots")
		if leader.has_meta("formation_velocity"):
			leader.remove_meta("formation_velocity")
		leader.set_meta("formation_speed_mult", 1.0)
	for f in followers:
		if not is_instance_valid(f):
			continue
		npc_leave_raid(f)
		if HerdManager and leader and is_instance_valid(leader):
			HerdManager.unregister_follower(leader, f)
		f.set("follow_is_ordered", false)
		f.set("is_herded", false)
		f.set("herder", null)
		f.set("herd_mentality_active", false)
		if f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string("FOLLOW")
		var fsm = f.get_node_or_null("FSM")
		if fsm:
			fsm.evaluation_timer = 0.0
	_notify_party_instrument(false, leader, followers, reason)


# --- Hunting party (Area of Hunt) ---

func _pick_nearest_huntable(candidates: Array) -> Node:
	var best: Node = null
	var best_d: float = INF
	var origin: Vector2 = territory.global_position if territory else Vector2.ZERO
	for n in candidates:
		if not is_instance_valid(n):
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		var d: float = origin.distance_to(n.global_position)
		if d < best_d:
			best_d = d
			best = n
	return best

## Pressure > 0 when claim needs meat/hide or overall food buffer is low — drives `_evaluate_hunt_opportunity`.
func _get_hunt_party_max_size() -> int:
	"""Scale hunt party with fighter count — more clansmen → larger hunting parties (capped)."""
	var min_h: int = 2
	var abs_max: int = 8
	var frac: float = 0.55
	if ClanBrainTuningConfig:
		min_h = ClanBrainTuningConfig.get_hunt_party_min_size()
		abs_max = ClanBrainTuningConfig.get_hunt_party_max_size()
		frac = ClanBrainTuningConfig.get_hunt_party_fighter_fraction()
	elif NPCConfig:
		min_h = NPCConfig.hunt_party_min_size
		abs_max = NPCConfig.hunt_party_max_size
		if "hunt_party_fighter_fraction" in NPCConfig:
			frac = clampf(float(NPCConfig.hunt_party_fighter_fraction), 0.25, 1.0)
	var n: int = maxi(cavemen.size(), min_h)
	var scaled: int = int(ceil(float(n) * frac))
	return clampi(scaled, min_h, abs_max)


func _compute_hunt_need_pressure() -> float:
	var pressure: float = 0.0
	var meat_thresh: int = 2
	var hide_thresh: int = 1
	if NPCConfig:
		meat_thresh = NPCConfig.hunt_meat_threshold
		hide_thresh = NPCConfig.hunt_hide_threshold
	if clan_metrics.get("meat_count", 9999) < meat_thresh:
		pressure += 0.5
	if clan_metrics.get("hide_count", 9999) < hide_thresh:
		pressure += 0.3
	var fdb: float = clan_metrics.get("food_days_buffer", 99.0)
	var solo_thresh: float = 0.15
	if BalanceConfig:
		solo_thresh = maxf(float(BalanceConfig.hunt_solo_food_buffer_days), 0.05)
	if fdb < solo_thresh:
		pressure += 0.25
	if fdb < _food_buffer_critical_days() * 2.0:
		pressure += 0.2
	if fdb < _food_buffer_critical_days():
		pressure += 0.15
	return pressure


func _evaluate_hunt_opportunity() -> void:
	if not territory or not is_instance_valid(territory):
		return
	if not _record_party.is_empty():
		return
	if roster != null and _asleep_living_count(_sim_awake_member_ids()) > 0:
		return
	if hunt_intent["state"] != HuntIntentState.NONE:
		return
	if territory.has_meta("hunt_watch_live_until"):
		if Time.get_ticks_msec() / 1000.0 < float(territory.get_meta("hunt_watch_live_until")):
			return
	if is_raiding():
		return
	if alert_level >= AlertLevel.SKIRMISH:
		return
	var need_pressure: float = _compute_hunt_need_pressure()
	if need_pressure <= 0.0:
		return  # Clan is stocked — do not send hunting parties opportunistically
	var now_sec: float = Time.get_ticks_msec() / 1000.0
	var cooldown_sec: float = 45.0
	if ClanBrainTuningConfig:
		cooldown_sec = float(ClanBrainTuningConfig.hunt_cooldown_sec)
	elif NPCConfig:
		cooldown_sec = float(NPCConfig.hunt_cooldown_sec) if "hunt_cooldown_sec" in NPCConfig else HUNT_COOLDOWN_SEC
	if need_pressure > 0.5:
		if ClanBrainTuningConfig:
			cooldown_sec = float(ClanBrainTuningConfig.hunt_cooldown_hungry_sec)
		elif NPCConfig:
			cooldown_sec = NPCConfig.hunt_cooldown_hungry_sec
	if now_sec - _last_hunt_time < cooldown_sec:
		return
	var min_h: int = _hunt_effective_party_min()
	var max_h: int = _get_hunt_party_max_size()
	if cavemen.size() < min_h:
		return
	var defender_quota: int = get_defender_quota()
	var available: int = cavemen.size() - defender_quota
	if available < min_h:
		return
	const TrackingQueryScript = preload("res://scripts/systems/tracking_query.gd")
	if not TrackingQueryScript.authority_ok():
		return
	var target: Node = TrackingQueryScript.nearest_prey(territory.global_position, territory)
	if not target or not is_instance_valid(target):
		return
	var hunter_quota: int = clampi(available, min_h, max_h)
	_start_hunt(target, hunter_quota, need_pressure)

func _start_hunt(target: Node, hunter_quota: int, need_pressure: float = 0.0) -> void:
	if not target or not is_instance_valid(target) or not territory:
		return
	if is_raiding():
		return
	var min_h: int = _hunt_effective_party_min()
	if hunter_quota < min_h or cavemen.size() < min_h:
		return
	_hunt_prey_lost_logged = false
	var tname: String = str(target.get("npc_type")) if target.get("npc_type") != null else "prey"
	hunt_intent["use_stalk_approach"] = false
	hunt_intent["need_pressure"] = need_pressure
	hunt_intent["target_type"] = tname
	hunt_intent["style"] = HuntStyleScript.pick_style(tname, _prey_wounded(target), _deer_together(target), hunter_quota)
	hunt_intent["hit"] = false
	hunt_intent["hp_seen"] = _prey_hp(target)
	hunt_intent["had_contact"] = false
	hunt_intent["contact_idle"] = 0.0
	hunt_intent["second_deer"] = false
	hunt_intent["extra_checked"] = false
	hunt_intent["butcher_first"] = 0
	hunt_intent["pending_butcher"] = 0
	hunt_intent["drive_sprung"] = false
	hunt_intent["drive_placed"] = false
	hunt_intent["stalking"] = false
	hunt_intent["volley_open"] = false
	hunt_intent["volley_from"] = 0.0
	hunt_intent["party_ready"] = false
	hunt_intent["party_form_from"] = 0.0
	hunt_intent["dump_released"] = false
	hunt_intent["party_dump_from"] = 0.0
	if target is Node:
		target.set_meta("active_hunt_prey", clan_name)
	print("🎯 ClanBrain %s: Starting hunt vs %s (need_pressure=%.2f)" % [clan_name, tname, need_pressure])
	var now_sec: float = Time.get_ticks_msec() / 1000.0
	_last_hunt_time = now_sec
	var rally_point: Vector2 = territory.global_position + (target.global_position - territory.global_position).normalized() * (territory.radius + 45.0)
	hunt_intent["state"] = HuntIntentState.RECRUITING
	hunt_intent["target"] = target
	hunt_intent["target_position"] = target.global_position
	hunt_intent["rally_point"] = rally_point
	hunt_intent["hunter_quota"] = hunter_quota
	hunt_intent["start_time"] = now_sec
	hunt_intent["phase_start_time"] = now_sec
	if territory:
		territory.set_meta("hunt_intent", hunt_intent.duplicate())
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("hunt_started"):
			pi.hunt_started(
				clan_name,
				tname,
				hunter_quota,
				need_pressure,
				int(clan_metrics.get("meat_count", 0)),
				int(clan_metrics.get("hide_count", 0))
			)
	_form_hunt_party(hunter_quota)

func _hunt_index() -> Node:
	if territory == null or not is_instance_valid(territory):
		return null
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return null
	return tree.root.get_node_or_null("HostileEntityIndex")


func _prey_near(origin: Vector2, radius: float) -> Array:
	var index: Node = _hunt_index()
	if index == null or not index.has_method("get_in_range"):
		return []
	return index.get_in_range(origin, radius, HostileIndexScript.FILTER_HUNT_PREY, null)


func _prey_hp(body: Node) -> int:
	if body == null or not is_instance_valid(body):
		return 0
	var hc: Node = body.get_node_or_null("HealthComponent")
	if hc == null or hc.get("current_hp") == null:
		return 0
	return int(hc.current_hp)


func _prey_wounded(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	var hc: Node = body.get_node_or_null("HealthComponent")
	if hc == null or hc.get("current_hp") == null or hc.get("max_hp") == null:
		return false
	return int(hc.current_hp) < int(hc.max_hp)


func _deer_together(body: Node) -> int:
	if body == null or str(body.get("npc_type")) != "deer":
		return 0
	var radius: float = 500.0
	if NPCConfig and "hunt_drive_herd_radius_px" in NPCConfig:
		radius = float(NPCConfig.hunt_drive_herd_radius_px)
	var count: int = 0
	for other in _prey_near(body.global_position, radius):
		if str(other.get("npc_type")) == "deer":
			count += 1
	return maxi(count, 1)


func _node_from_id(id: int) -> Node:
	if id == 0:
		return null
	var found: Variant = instance_from_id(id)
	if found == null or not is_instance_valid(found) or not (found is Node):
		return null
	return found as Node


func _living_hunt_members() -> Array:
	var out: Array = []
	for n in _collect_hunt_party_members():
		if not is_instance_valid(n):
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		out.append(n)
	return out


func _hunt_party_in_spear(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	var reach: float = ThrowHitResolverScript.SPEAR_RANGE_PX
	for h in _living_hunt_members():
		if h.global_position.distance_to(body.global_position) <= reach:
			return true
	return false


func _hunter_can_throw(hunter: Node) -> bool:
	var ammo: int = WeaponUseScript.throw_ammo(
		WeaponUseScript.item_count(hunter, ResourceData.ResourceType.SPEAR),
		WeaponUseScript.item_count(hunter, ResourceData.ResourceType.STONE)
	)
	return ammo != ResourceData.ResourceType.NONE


func _melee_reach(hunter: Node) -> float:
	var comp: Node = hunter.get_node_or_null("CombatComponent")
	if comp != null and comp.get("attack_range") != null:
		return float(comp.attack_range)
	return 100.0


func _hunt_any_throw() -> bool:
	for h in _living_hunt_members():
		if _hunter_can_throw(h):
			return true
	return false


func _hunt_any_step(body: Node) -> bool:
	for h in _living_hunt_members():
		if WeaponUseScript.will_step_in(h, body):
			return true
	return false


func _hunt_can_hurt(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	var spear: float = ThrowHitResolverScript.SPEAR_RANGE_PX
	for h in _living_hunt_members():
		var dist: float = h.global_position.distance_to(body.global_position)
		if dist <= spear and _hunter_can_throw(h):
			return true
		if dist <= _melee_reach(h) and WeaponUseScript.will_step_in(h, body):
			return true
	return false


func _hunt_phase_elapsed() -> float:
	return (Time.get_ticks_msec() / 1000.0) - float(hunt_intent.get("phase_start_time", 0.0))


func _note_hunt_hit(body: Node) -> void:
	var hp: int = _prey_hp(body)
	var seen: int = int(hunt_intent.get("hp_seen", -1))
	if seen < 0:
		hunt_intent["hp_seen"] = hp
		return
	if hp < seen:
		var first_hit: bool = not bool(hunt_intent.get("hit", false))
		hunt_intent["hit"] = true
		hunt_intent["hp_seen"] = hp
		if first_hit:
			_hunt_data("hunt_hit", {"prey": _npc_label(body), "hp_from": seen, "hp_to": hp})


func _drain_hit_deer(body: Node, delta: float, was_hit: bool) -> void:
	if not was_hit or body == null or str(body.get("npc_type")) != "deer":
		return
	var stats: Node = body.get_node_or_null("Stats")
	if stats == null or stats.get("stamina") == null:
		return
	var rate: float = 5.0
	if stats.get("stamina_deplete_rate") != null:
		rate = float(stats.stamina_deplete_rate)
	stats.stamina = maxf(0.0, float(stats.stamina) - rate * delta)
	var floor_stamina: float = 20.0
	if NPCConfig and "hunt_deer_tire_stamina" in NPCConfig:
		floor_stamina = float(NPCConfig.hunt_deer_tire_stamina)
	if float(stats.stamina) <= floor_stamina:
		body.set_meta("hunt_tired", true)
		if not _hunt_tired_logged:
			_hunt_tired_logged = true
			_hunt_data("hunt_tired", {"prey": _npc_label(body), "stamina": float(stats.stamina)})


func _clear_drive_marks() -> void:
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n.has_meta("hunt_drive_quiet"):
			n.remove_meta("hunt_drive_quiet")
		if n.has_meta("hunt_drive_wait"):
			n.remove_meta("hunt_drive_wait")


func _place_drive_waiters(target: Node) -> bool:
	if territory == null or target == null or not is_instance_valid(target):
		return false
	var members: Array = _living_hunt_members()
	if members.size() < 3:
		return false
	var leader: Node = null
	if territory.has_meta("hunt_party_leader"):
		leader = territory.get_meta("hunt_party_leader") as Node
	var pool: Array = []
	for m in members:
		if m != leader:
			pool.append(m)
	if pool.is_empty():
		pool = members.duplicate()
	var flag: Vector2 = territory.global_position
	pool.sort_custom(func(a, b):
		return a.global_position.distance_to(flag) > b.global_position.distance_to(flag)
	)
	var count: int = mini(pool.size(), maxi(1, members.size() / 2))
	var center: Vector2 = target.global_position
	var away: Vector2 = center - flag
	if away.length_squared() < 1.0:
		away = Vector2.RIGHT
	else:
		away = away.normalized()
	var radius: float = 500.0
	if NPCConfig and "hunt_drive_herd_radius_px" in NPCConfig:
		radius = float(NPCConfig.hunt_drive_herd_radius_px)
	var side: Vector2 = Vector2(-away.y, away.x)
	if count < 1:
		return false
	for i in range(count):
		var waiter: Node = pool[i]
		var slot: Vector2 = center + away * (radius + 120.0) + side * ((float(i) - float(count - 1) * 0.5) * 48.0)
		waiter.set_meta("hunt_drive_quiet", true)
		waiter.set_meta("hunt_drive_wait", slot)
	var waiter_names: Array = []
	for i in range(count):
		waiter_names.append(_npc_label(pool[i]))
	_hunt_data("hunt_drive_place", {"waiters": waiter_names, "party": members.size(), "prey": _npc_label(target)})
	return true


func _try_spring_drive() -> bool:
	var reach: float = ThrowHitResolverScript.SPEAR_RANGE_PX
	var waiters: Array = []
	for n in _living_hunt_members():
		if n.has_meta("hunt_drive_quiet") and bool(n.get_meta("hunt_drive_quiet")):
			waiters.append(n)
	waiters.sort_custom(func(a, b):
		return a.get_instance_id() < b.get_instance_id()
	)
	for w in waiters:
		var picked: Node = null
		var best: float = reach + 1.0
		for body in _prey_near(w.global_position, reach):
			if str(body.get("npc_type")) != "deer":
				continue
			if body.has_method("is_dead") and body.is_dead():
				continue
			var dist: float = w.global_position.distance_to(body.global_position)
			if dist < best:
				picked = body
				best = dist
		if picked == null:
			continue
		var old: Node = _resolve_hunt_target()
		if old and old != picked and is_instance_valid(old) and old.has_meta("active_hunt_prey"):
			old.remove_meta("active_hunt_prey")
		_clear_drive_marks()
		hunt_intent["drive_sprung"] = true
		hunt_intent["target"] = picked
		hunt_intent["target_type"] = "deer"
		hunt_intent["hit"] = false
		hunt_intent["hp_seen"] = _prey_hp(picked)
		hunt_intent["had_contact"] = true
		hunt_intent["contact_idle"] = 0.0
		picked.set_meta("active_hunt_prey", clan_name)
		if territory:
			territory.set_meta("hunt_intent", hunt_intent.duplicate())
		_hunt_data("hunt_drive_spring", {"waiter": _npc_label(w), "prey": _npc_label(picked), "dist": snapped(best, 1.0)})
		trigger_hunt_party_attack(picked)
		return true
	return false


func _nearest_deer_in_party_spear(except_body: Node) -> Node:
	var reach: float = ThrowHitResolverScript.SPEAR_RANGE_PX
	var best: Node = null
	var best_d: float = reach + 1.0
	for h in _living_hunt_members():
		for body in _prey_near(h.global_position, reach):
			if body == except_body:
				continue
			if str(body.get("npc_type")) != "deer":
				continue
			if body.has_method("is_dead") and body.is_dead():
				continue
			var dist: float = h.global_position.distance_to(body.global_position)
			if dist < best_d:
				best = body
				best_d = dist
	return best


func _take_second_deer(dead: Node) -> bool:
	if not HuntStyleScript.allow_extra_deer(bool(hunt_intent.get("second_deer", false)), bool(hunt_intent.get("extra_checked", false))):
		return false
	hunt_intent["extra_checked"] = true
	if dead == null or str(dead.get("npc_type")) != "deer":
		return false
	var nxt: Node = _nearest_deer_in_party_spear(dead)
	if nxt == null:
		return false
	hunt_intent["butcher_first"] = dead.get_instance_id()
	if dead.has_meta("active_hunt_prey"):
		dead.remove_meta("active_hunt_prey")
	hunt_intent["target"] = nxt
	hunt_intent["target_type"] = "deer"
	hunt_intent["second_deer"] = true
	hunt_intent["hit"] = false
	hunt_intent["hp_seen"] = _prey_hp(nxt)
	hunt_intent["had_contact"] = true
	hunt_intent["contact_idle"] = 0.0
	nxt.set_meta("active_hunt_prey", clan_name)
	hunt_intent["volley_open"] = true
	hunt_intent["stalking"] = false
	for m in _living_hunt_members():
		m.set_meta("hunt_volley_open", true)
		if m.has_meta("is_stalking"):
			m.remove_meta("is_stalking")
		_set_hunt_crouch(m, false)
	if territory:
		territory.set_meta("hunt_intent", hunt_intent.duplicate())
	_hunt_data("hunt_second_deer", {"dead": _npc_label(dead), "next": _npc_label(nxt)})
	trigger_hunt_party_attack(nxt)
	return true


func _butcher_known(first: Node, second: Node) -> void:
	var open_body: Node = null
	var later: Node = null
	if first and is_instance_valid(first):
		open_body = first
		later = second
	elif second and is_instance_valid(second):
		open_body = second
	if later == null or not is_instance_valid(later) or later == open_body or _hunt_corpse_yield_total(later) <= 0:
		later = null
	if open_body == null:
		_cancel_hunt("prey_gone")
		return
	hunt_intent["pending_butcher"] = later.get_instance_id() if later else 0
	hunt_intent["target"] = open_body
	if second and is_instance_valid(second) and second != open_body and second.has_method("is_dead") and not second.is_dead():
		if second.has_meta("active_hunt_prey"):
			second.remove_meta("active_hunt_prey")
	_clear_drive_marks()
	begin_hunt_corpse_loot(open_body)


func _end_second_deer(second: Node) -> void:
	var first: Node = _node_from_id(int(hunt_intent.get("butcher_first", 0)))
	var queue: Node = null
	if second and is_instance_valid(second) and second.has_method("is_dead") and second.is_dead():
		queue = second
	elif second and is_instance_valid(second) and second.has_meta("active_hunt_prey"):
		second.remove_meta("active_hunt_prey")
	_butcher_known(first, queue)


func _promote_pending_butcher() -> bool:
	if territory and CorpseJobs.is_site_active(territory):
		return false
	var id: int = int(hunt_intent.get("pending_butcher", 0))
	if id == 0:
		return false
	hunt_intent["pending_butcher"] = 0
	var body: Node = _node_from_id(id)
	if body == null or _hunt_corpse_yield_total(body) <= 0:
		return false
	hunt_intent["target"] = body
	_loot_yield_seen = _hunt_corpse_yield_total(body)
	_loot_yield_changed_at = Time.get_ticks_msec() / 1000.0
	open_corpse_job_site(body)
	return true


func _hunt_attack_started() -> bool:
	for n in _living_hunt_members():
		if n.has_meta("volley_prey"):
			return true
	return false


func _hunt_leader_alive() -> bool:
	if territory == null or not territory.has_meta("hunt_party_leader"):
		return false
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	if leader == null or not is_instance_valid(leader):
		return false
	if leader.has_method("is_dead") and leader.is_dead():
		return false
	return true


func _pick_hunt_leader_replacement(target: Node) -> Node:
	var best: Node = null
	var best_d: float = INF
	var best_id: int = 0
	for m in _living_hunt_members():
		if m.has_meta("hunt_drive_quiet") and bool(m.get_meta("hunt_drive_quiet")):
			continue
		var dist: float = m.global_position.distance_to(target.global_position)
		var mid: int = m.get_instance_id()
		if best == null or dist < best_d or (is_equal_approx(dist, best_d) and mid < best_id):
			best = m
			best_d = dist
			best_id = mid
	return best


func _release_hunt_follow(body: Node) -> void:
	var old_herder: Variant = body.get("herder")
	if old_herder is Node2D and is_instance_valid(old_herder) and body is Node2D and HerdManager:
		HerdManager.unregister_follower(old_herder as Node2D, body as Node2D)
	if body.has_method("_clear_herd"):
		body._clear_herd("hunt_leader")
	body.set("follow_is_ordered", false)
	body.set("is_herded", false)
	body.set("herder", null)
	body.set("herd_mentality_active", false)


func _bind_hunt_follower(leader: Node, follower: Node) -> void:
	var old_herder: Variant = follower.get("herder")
	if old_herder is Node2D and old_herder != leader and is_instance_valid(old_herder) and follower is Node2D and HerdManager:
		HerdManager.unregister_follower(old_herder as Node2D, follower as Node2D)
	follower.set("is_herded", true)
	follower.set("herder", leader)
	follower.set("follow_is_ordered", true)
	follower.set("herd_mentality_active", true)
	if follower.has_method("set_follow_mode_from_string"):
		follower.set_follow_mode_from_string("FOLLOW")
	PartyCommandUtils.apply_context_to_follower(leader, follower)
	if HerdManager and leader is Node2D and follower is Node2D:
		HerdManager.register_follower(leader as Node2D, follower as Node2D)
	var fsm: Node = follower.get_node_or_null("FSM")
	if fsm and fsm.has_method("change_state"):
		fsm.evaluation_timer = 0.0
		fsm.change_state("party")
	npc_join_hunt(follower)


func _appoint_hunt_leader_if_dead(target: Node) -> void:
	if territory == null or target == null or not is_instance_valid(target):
		return
	if target.has_method("is_dead") and target.is_dead():
		return
	if _hunt_leader_alive():
		return
	if _hunt_attack_started():
		return
	var next_leader: Node = _pick_hunt_leader_replacement(target)
	if next_leader == null:
		return
	var kept: Array = []
	var seen: Dictionary = {}
	var raw_followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	for f in raw_followers:
		if not is_instance_valid(f) or f == next_leader:
			continue
		if f.has_method("is_dead") and f.is_dead():
			continue
		var fid: int = f.get_instance_id()
		if seen.has(fid):
			continue
		kept.append(f)
		seen[fid] = true
	for m in _living_hunt_members():
		if m == next_leader:
			continue
		var mid: int = m.get_instance_id()
		if seen.has(mid):
			continue
		kept.append(m)
		seen[mid] = true
	territory.set_meta("hunt_party_leader", next_leader)
	territory.set_meta("hunt_party_followers", kept)
	_release_hunt_follow(next_leader)
	next_leader.set_meta("hunt_resume_chase", true)
	var lead_fsm: Node = next_leader.get_node_or_null("FSM")
	if lead_fsm and lead_fsm.has_method("change_state"):
		lead_fsm.evaluation_timer = 0.0
		lead_fsm.change_state("hunt")
	npc_join_hunt(next_leader)
	for f in kept:
		if f.has_meta("hunt_drive_quiet") and bool(f.get_meta("hunt_drive_quiet")):
			continue
		_bind_hunt_follower(next_leader, f)
	_hunt_data("hunt_leader", {"leader": _npc_label(next_leader), "prey": _npc_label(target), "party": kept.size() + 1})


func _prey_is_fleeing(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	var fsm: Node = body.get_node_or_null("FSM")
	if fsm == null:
		return false
	return str(fsm.get("current_state_name")) == "flee_prey"


func _nearest_hunter_dist(body: Node) -> float:
	if body == null or not (body is Node2D):
		return -1.0
	var best: float = INF
	for h in _living_hunt_members():
		if not (h is Node2D):
			continue
		best = minf(best, (h as Node2D).global_position.distance_to((body as Node2D).global_position))
	if best == INF:
		return -1.0
	return best


## A hunt throw can start from anywhere inside spear range, not only the outer aim ring.
## A party that formed closer than that ring still throws. They do not step back out.
func _thrower_in_band(body: Node) -> bool:
	if body == null or not (body is Node2D):
		return false
	var reach: float = ThrowHitResolverScript.SPEAR_RANGE_PX
	for h in _living_hunt_members():
		if not (h is Node2D) or not _hunter_can_throw(h):
			continue
		var dist: float = (h as Node2D).global_position.distance_to((body as Node2D).global_position)
		if dist <= reach:
			return true
	return false


func _hunt_has_loosed() -> bool:
	for m in _living_hunt_members():
		if bool(m.get_meta("hunt_loosed", false)):
			return true
	return false


func _near_hunt_leader(npc: Node) -> bool:
	if territory == null or not territory.has_meta("hunt_party_leader"):
		return true
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	if leader == null or npc == leader:
		return true
	if not (npc is Node2D) or not (leader is Node2D):
		return true
	return (npc as Node2D).global_position.distance_to((leader as Node2D).global_position) <= 220.0


func _set_man_pace(npc: Node, mult: float) -> void:
	var sa = npc.get("steering_agent")
	if sa == null:
		return
	if not npc.has_meta("hunt_pre_boost_speed"):
		var base0: float = sa.max_speed
		if "original_max_speed" in sa:
			base0 = float(sa.original_max_speed)
		npc.set_meta("hunt_pre_boost_speed", base0)
	var base: float = float(npc.get_meta("hunt_pre_boost_speed", sa.max_speed))
	sa.max_speed = maxf(base * mult, 40.0)


func _keep_hunt_follow() -> void:
	if not territory or not territory.has_meta("hunt_party_leader"):
		return
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	if leader == null or not is_instance_valid(leader):
		return
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	for f in followers:
		if not is_instance_valid(f):
			continue
		if f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string("FOLLOW")
		PartyCommandUtils.apply_context_to_follower(leader, f)


func _drop_hunt_herd(npc: Node) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	var tree: SceneTree = npc.get_tree()
	if tree == null:
		return
	var held: Array = []
	for n in tree.get_nodes_in_group("npcs"):
		if is_instance_valid(n) and n.get("herder") == npc:
			held.append(n)
	for n in held:
		if n.has_method("_clear_herd"):
			n._clear_herd("hunt")
	if "herded_count" in npc:
		npc.set("herded_count", 0)


func hunt_stream_centers() -> Array[Vector2]:
	var out: Array[Vector2] = []
	if int(hunt_intent.get("state", 0)) == HuntIntentState.NONE:
		return out
	var prey: Node = _resolve_hunt_target()
	if prey is Node2D and is_instance_valid(prey):
		out.append((prey as Node2D).global_position)
	for m in _living_hunt_members():
		if m is Node2D and is_instance_valid(m):
			out.append((m as Node2D).global_position)
	var tree: SceneTree = territory.get_tree() if territory else null
	if tree:
		for n in tree.get_nodes_in_group("npcs"):
			if not is_instance_valid(n) or not (n is Node2D):
				continue
			if bool(n.get_meta("hunt_butchering", false)) or bool(n.get_meta("hunt_joined", false)):
				var pos: Vector2 = (n as Node2D).global_position
				if pos not in out:
					out.append(pos)
	return out


func _set_hunt_crouch(npc: Node, crouched: bool) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	var was: bool = bool(npc.get_meta("is_crouching", false))
	if crouched:
		if not was:
			npc.set_meta("is_crouching", true)
		return
	if not was:
		return
	npc.remove_meta("is_crouching")
	var sprite: Node = npc.get_node_or_null("Sprite")
	if sprite == null:
		return
	var body: Node = sprite.get_node_or_null("BodyVisual")
	if body and body.has_method("set_crouch_state"):
		body.call("set_crouch_state", false)


func _mark_volley_open(target: Node) -> void:
	if bool(hunt_intent.get("volley_open", false)):
		return
	hunt_intent["volley_open"] = true
	for m in _living_hunt_members():
		m.set_meta("hunt_volley_open", true)
	_hunt_data("hunt_volley", {"prey": _npc_label(target)})
	trigger_hunt_party_attack(target)


func _sync_stalk_and_volley(target: Node, was_hit: bool) -> void:
	if target == null or not is_instance_valid(target):
		return
	var prey_type: String = str(target.get("npc_type")) if target.get("npc_type") != null else ""
	var style: String = str(hunt_intent.get("style", "stalk"))
	var fleeing: bool = _prey_is_fleeing(target)
	var second: bool = bool(hunt_intent.get("second_deer", false))
	var charging: bool = second or prey_type != "deer" or style == "run" or was_hit or fleeing
	var any_crouch: bool = false
	var prey_pos: Vector2 = (target as Node2D).global_position if target is Node2D else Vector2.ZERO
	for m in _living_hunt_members():
		var man_dist: float = -1.0
		if m is Node2D and target is Node2D:
			man_dist = (m as Node2D).global_position.distance_to(prey_pos)
		var crouch: bool = false
		var dumping_bag: bool = _hunt_man_still_dumping(m)
		if not dumping_bag and not charging and not bool(hunt_intent.get("volley_open", false)) and _near_hunt_leader(m):
			crouch = HuntStyleScript.should_stalk(prey_type, style, man_dist, fleeing, was_hit)
		_set_hunt_crouch(m, crouch)
		if crouch:
			m.set_meta("is_stalking", true)
			any_crouch = true
			_set_man_pace(m, HuntStyleScript.stalk_speed_mult())
		else:
			if m.has_meta("is_stalking"):
				m.remove_meta("is_stalking")
			if charging:
				_set_man_pace(m, HUNT_CHASE_SPEED_MULT)
			else:
				_set_man_pace(m, 1.0)
	hunt_intent["stalking"] = any_crouch
	var now: float = Time.get_ticks_msec() / 1000.0
	if not bool(hunt_intent.get("volley_open", false)):
		if second or prey_type != "deer" or style == "run" or was_hit or fleeing:
			_mark_volley_open(target)
		elif HuntStyleScript.throw_holds_for_party(bool(hunt_intent.get("party_ready", false))):
			hunt_intent["volley_from"] = 0.0
		elif _thrower_in_band(target):
			if float(hunt_intent.get("volley_from", 0.0)) <= 0.0:
				hunt_intent["volley_from"] = now
	var volley_from: float = float(hunt_intent.get("volley_from", 0.0))
	var party_holding: bool = HuntStyleScript.throw_holds_for_party(bool(hunt_intent.get("party_ready", false)))
	if volley_from > 0.0 and not party_holding and HuntStyleScript.volley_due(now - volley_from):
		_mark_volley_open(target)


func _tick_active_hunt(target: Node, delta: float) -> void:
	_appoint_hunt_leader_if_dead(target)
	_keep_followers_on_follow()
	_maybe_hunt_sample(target)
	_note_hunt_hit(target)
	var was_hit: bool = bool(hunt_intent.get("hit", false))
	var second: bool = bool(hunt_intent.get("second_deer", false))
	var in_range: bool = _hunt_party_in_spear(target)
	if in_range:
		hunt_intent["had_contact"] = true
	if HuntStyleScript.second_deer_leaves(second, in_range):
		_end_second_deer(target)
		return
	_drain_hit_deer(target, delta, was_hit)
	var spear_flying: bool = ThrownProjectileScript.hunt_spear_in_flight()
	if HuntStyleScript.clean_miss(_hunt_has_loosed(), was_hit, in_range, second, false, spear_flying):
		_cancel_hunt("clean_miss")
		return
	var elapsed: float = _hunt_phase_elapsed()
	if HuntStyleScript.active_timeout_fires(was_hit, elapsed):
		_cancel_hunt("active_timeout")
		return
	_sync_stalk_and_volley(target, was_hit)
	var idle: float = HuntStyleScript.contact_idle(_hunt_can_hurt(target), float(hunt_intent.get("contact_idle", 0.0)), delta)
	hunt_intent["contact_idle"] = idle
	if HuntStyleScript.contact_timeout_fires(was_hit, idle):
		if second or int(hunt_intent.get("butcher_first", 0)) != 0:
			_end_second_deer(target)
		else:
			_cancel_hunt("contact_lost")


func _resolve_hunt_target() -> Node:
	var raw_target = hunt_intent.get("target")
	if raw_target == null:
		return null
	if not is_instance_valid(raw_target):
		hunt_intent["target"] = null
		return null
	return raw_target as Node

func _update_hunt(delta: float = 0.0) -> void:
	if hunt_intent["state"] == HuntIntentState.NONE:
		return
	var target: Node = _resolve_hunt_target()
	match hunt_intent["state"]:
		HuntIntentState.RECRUITING:
			var hc: int = _count_active_hunters()
			var min_h: int = NPCConfig.hunt_party_min_size if NPCConfig else 2
			var quota_needed: int = maxi(min_h, int(hunt_intent.get("hunter_quota", min_h)))
			if hc >= quota_needed:
				_log_hunt_phase_change("RECRUITING", "ACTIVE")
				hunt_intent["state"] = HuntIntentState.ACTIVE
				hunt_intent["phase_start_time"] = Time.get_ticks_msec() / 1000.0
				if territory:
					territory.set_meta("hunt_intent", hunt_intent.duplicate())
				_keep_hunt_follow()
			else:
				var elapsed: float = (Time.get_ticks_msec() / 1000.0) - float(hunt_intent["start_time"])
				if HuntStyleScript.recruit_timeout_fires(elapsed):
					_cancel_hunt("recruitment_timeout")
		HuntIntentState.ACTIVE:
			if not target or not is_instance_valid(target):
				if not _hunt_prey_lost_logged:
					_hunt_prey_lost_logged = true
					var lost_type: String = str(hunt_intent.get("target_type", "unknown"))
					var tree0 = territory.get_tree() if territory else null
					if tree0:
						var pi0 = tree0.root.get_node_or_null("PlaytestInstrumentor")
						if pi0 and pi0.is_enabled() and pi0.has_method("hunt_prey_escaped"):
							pi0.hunt_prey_escaped(clan_name, lost_type, "target_invalid")
				_log_hunt_phase_change("ACTIVE", "RETREATING")
				hunt_intent["state"] = HuntIntentState.RETREATING
				hunt_intent["phase_start_time"] = Time.get_ticks_msec() / 1000.0
				if territory:
					territory.set_meta("hunt_intent", hunt_intent.duplicate())
			elif target.has_method("is_dead") and target.is_dead():
				if bool(hunt_intent.get("second_deer", false)):
					_butcher_known(_node_from_id(int(hunt_intent.get("butcher_first", 0))), target)
				elif not _take_second_deer(target):
					_butcher_known(target, null)
			else:
				_tick_active_hunt(target, delta)
		HuntIntentState.LOOTING:
			if _promote_pending_butcher():
				pass
			elif _loot_progress_stalled():
				_complete_hunt("loot_stalled", true)
			elif territory and not CorpseJobs.is_site_active(territory):
				_complete_hunt("loot_complete")
			elif target and _hunt_corpse_yield_total(target) <= 0:
				_complete_hunt("loot_complete")
			elif not target:
				if territory and CorpseJobs.is_site_active(territory):
					_keep_butchers_on_corpse()
				else:
					_complete_hunt("loot_complete")
			elif territory and not CorpseJobs.is_site_active(territory):
				begin_hunt_corpse_loot(target)
			else:
				_keep_butchers_on_corpse()
		HuntIntentState.RETREATING:
			var ret_elapsed: float = (Time.get_ticks_msec() / 1000.0) - float(hunt_intent["phase_start_time"])
			if retreat_complete(ret_elapsed, _retreat_complete_sec()):
				_complete_hunt("retreat_complete")

static func retreat_complete(elapsed: float, limit: float) -> bool:
	return elapsed > limit


func _retreat_complete_sec() -> float:
	if NPCConfig:
		return maxf(float(NPCConfig.hunt_retreat_complete_sec), 0.0)
	return 35.0


func _loot_stall_sec() -> float:
	if NPCConfig:
		return maxf(float(NPCConfig.hunt_loot_stall_sec), 0.0)
	return 45.0


static func loot_yield_stalled(yield_now: int, yield_seen: int, changed_at: float, now_sec: float, stall_sec: float) -> bool:
	if yield_now <= 0 or yield_now != yield_seen or changed_at <= 0.0:
		return false
	return now_sec - changed_at >= stall_sec


func _current_loot_yield() -> int:
	var prey: Node = _resolve_hunt_target()
	if prey:
		return _hunt_corpse_yield_total(prey)
	if not territory:
		return 0
	return _hunt_corpse_yield_total(CorpseJobs.get_site_corpse(territory))


func _loot_progress_stalled() -> bool:
	var now: float = Time.get_ticks_msec() / 1000.0
	var yield_now: int = _current_loot_yield()
	if _loot_yield_changed_at <= 0.0 or yield_now != _loot_yield_seen:
		_loot_yield_seen = yield_now
		_loot_yield_changed_at = now
		return false
	return loot_yield_stalled(yield_now, _loot_yield_seen, _loot_yield_changed_at, now, _loot_stall_sec())


func _keep_butchers_on_corpse() -> void:
	## While the carcass is open, idle fighters go back to it. Wander must not end the butcher.
	if not territory or not CorpseJobs.is_site_active(territory):
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _loot_butcher_nudge_at:
		return
	_loot_butcher_nudge_at = now + 1.0
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		if bool(n.get_meta("hunt_joined", false)) and n.get("follow_is_ordered") == true and n.has_method("_clear_herd"):
			n._clear_herd("hunt_loot")
		elif n.get("is_herded") == true and n.get("follow_is_ordered") != true and n.has_method("_clear_herd"):
			n._clear_herd("hunt_loot")
		var runner = n.get("task_runner")
		if bool(n.get_meta("hunt_joined", false)) and not _living_person_holds(n):
			if runner and runner.has_method("has_job") and runner.has_job() and not _job_is_butcher(runner):
				if runner.has_method("cancel_current_job"):
					runner.cancel_current_job("hunt_body")
		if runner and runner.has_method("has_job") and runner.has_job():
			continue
		if not CorpseJobs.worker_can_pull(n, territory):
			continue
		var fsm = n.get_node_or_null("FSM")
		if fsm and fsm.has_method("change_state") and str(fsm.get("current_state_name")) != "gather":
			fsm.evaluation_timer = 0.0
			fsm.change_state("gather", true)


func _job_is_butcher(runner) -> bool:
	if runner == null:
		return false
	var job = runner.get("current_job")
	if job == null:
		return false
	var scr = job.get_script()
	if scr == null:
		return false
	return str(scr.resource_path).ends_with("butcher_corpse_job.gd")


func _living_person_holds(n: Node) -> bool:
	if n == null or not is_instance_valid(n):
		return false
	var defend = n.get("defend_target")
	if defend != null and is_instance_valid(defend):
		return true
	var ct = n.get("combat_target")
	if ct == null or not is_instance_valid(ct):
		return false
	if ct.has_method("is_dead") and bool(ct.is_dead()):
		return false
	if ct.is_in_group("player"):
		return true
	var kind: String = str(ct.get("npc_type")) if ct.get("npc_type") != null else ""
	return kind == "caveman" or kind == "clansman" or kind == "woman"


func _npc_label(body: Node) -> String:
	if body == null or not is_instance_valid(body):
		return ""
	if body.get("npc_name") != null and str(body.get("npc_name")) != "":
		return str(body.get("npc_name"))
	return str(body.name)


func _hunt_data(evt: String, extra: Dictionary = {}) -> void:
	var row: Dictionary = {"evt": evt, "clan": clan_name, "style": str(hunt_intent.get("style", ""))}
	for k in extra:
		row[k] = extra[k]
	print("HUNT_DATA %s" % JSON.stringify(row))
	if territory == null or not is_instance_valid(territory):
		return
	var tree: SceneTree = territory.get_tree()
	if tree == null:
		return
	var pi: Node = tree.root.get_node_or_null("PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("log_event"):
		pi.log_event(evt, row)


func _hunt_plan_row(prey: Node) -> Dictionary:
	var men: Array = []
	for n in _living_hunt_members():
		var fsm: Node = n.get_node_or_null("FSM")
		var state_name := ""
		if fsm and fsm.get("current_state_name") != null:
			state_name = str(fsm.current_state_name)
		men.append({
			"name": _npc_label(n),
			"bravery": snapped(WeaponUseScript.bravery_of(n), 0.01),
			"spears": WeaponUseScript.item_count(n, int(ResourceData.ResourceType.SPEAR)),
			"stones": WeaponUseScript.item_count(n, int(ResourceData.ResourceType.STONE)),
			"steps_in": WeaponUseScript.will_step_in(n, prey) if prey != null else false,
			"state": state_name,
		})
	var dist := 0.0
	if prey != null and is_instance_valid(prey) and territory != null:
		dist = territory.global_position.distance_to(prey.global_position)
	return {
		"prey": _npc_label(prey),
		"prey_type": str(hunt_intent.get("target_type", "")),
		"wounded": _prey_wounded(prey),
		"deer_together": _deer_together(prey),
		"far_arc": bool(hunt_intent.get("use_stalk_approach", false)),
		"dist_from_flag": snapped(dist, 1.0),
		"hp": _prey_hp(prey),
		"party": men,
	}


func _maybe_hunt_sample(target: Node) -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _hunt_sample_at:
		return
	_hunt_sample_at = now + 2.0
	var men: Array = []
	for n in _living_hunt_members():
		var dist := -1.0
		if target != null and is_instance_valid(target) and n is Node2D and target is Node2D:
			dist = (n as Node2D).global_position.distance_to((target as Node2D).global_position)
		var fsm: Node = n.get_node_or_null("FSM")
		var state_name := ""
		if fsm and fsm.get("current_state_name") != null:
			state_name = str(fsm.current_state_name)
		men.append({
			"name": _npc_label(n),
			"dist": snapped(dist, 1.0),
			"quiet": bool(n.get_meta("hunt_drive_quiet", false)) if n.has_meta("hunt_drive_quiet") else false,
			"stalking": bool(n.get_meta("is_stalking", false)),
			"crouch": bool(n.get_meta("is_crouching", false)),
			"state": state_name,
			"aiming": n.has_meta("spear_aim_since"),
		})
	var stam := -1.0
	if target != null and is_instance_valid(target):
		var stats: Node = target.get_node_or_null("Stats")
		if stats != null and stats.get("stamina") != null:
			stam = float(stats.stamina)
	_hunt_data("hunt_sample", {
		"prey": _npc_label(target),
		"hp": _prey_hp(target),
		"stamina": snapped(stam, 0.1),
		"tired": bool(target.get_meta("hunt_tired", false)) if target != null and target.has_meta("hunt_tired") else false,
		"hit": bool(hunt_intent.get("hit", false)),
		"contact": bool(hunt_intent.get("had_contact", false)),
		"second": bool(hunt_intent.get("second_deer", false)),
		"sprung": bool(hunt_intent.get("drive_sprung", false)),
		"stalking": bool(hunt_intent.get("stalking", false)),
		"volley": bool(hunt_intent.get("volley_open", false)),
		"idle": snapped(float(hunt_intent.get("contact_idle", 0.0)), 0.1),
		"men": men,
	})


func _log_hunt_phase_change(old_phase: String, new_phase: String) -> void:
	if DebugConfig and DebugConfig.enable_party_hunt_debug:
		print("🟥 PARTY/HUNT HUNT PHASE: %s %s → %s" % [clan_name, old_phase, new_phase])
	var tree = territory.get_tree() if territory else null
	if not tree:
		return
	var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("hunt_phase_changed"):
		pi.hunt_phase_changed(clan_name, old_phase, new_phase)

func _hunt_corpse_yield_total(corpse: Node) -> int:
	if not corpse or not is_instance_valid(corpse):
		return 0
	return int(corpse.get_meta("meat_remaining", 0)) + int(corpse.get_meta("hide_remaining", 0)) + int(corpse.get_meta("bone_remaining", 0))

func _count_active_hunters() -> int:
	var count: int = 0
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n.has_meta("hunt_joined") and n.get_meta("hunt_joined") == true:
			count += 1
	return count

func _complete_hunt(reason: String, keep_corpse_site: bool = false) -> void:
	var dur: float = (Time.get_ticks_msec() / 1000.0) - float(hunt_intent["start_time"])
	print("🎯 ClanBrain %s: Hunt completed (%s) after %.1fs" % [clan_name, reason, dur])
	_hunt_data("hunt_end", {"reason": reason, "result": "completed", "duration_sec": snapped(dur, 0.1)})
	var tree = territory.get_tree() if territory and is_instance_valid(territory) else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("hunt_completed"):
			pi.hunt_completed(clan_name, reason, dur)
	_reset_hunt_state(reason, true, keep_corpse_site)

func _cancel_hunt(reason: String) -> void:
	if hunt_intent["state"] == HuntIntentState.NONE:
		return
	print("🎯 ClanBrain %s: Hunt cancelled (%s)" % [clan_name, reason])
	_hunt_data("hunt_end", {"reason": reason, "result": "cancelled"})
	var tree = territory.get_tree() if territory else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("hunt_aborted"):
			pi.hunt_aborted(clan_name, reason)
	_reset_hunt_state(reason, false)


## Called from hunt_state when a hunter locally aborts (assembly timeout, brain lost, etc.).
func abort_hunt(reason: String) -> void:
	_cancel_hunt(reason)

func _reset_hunt_state(reason: String, _from_complete: bool, keep_corpse_site: bool = false) -> void:
	var prey: Node = _resolve_hunt_target()
	if prey and is_instance_valid(prey) and prey.has_meta("active_hunt_prey"):
		prey.remove_meta("active_hunt_prey")
	_apply_hunt_party_chase_boost(false)
	_disband_hunt_party(reason)
	for n in cavemen:
		if is_instance_valid(n) and n.has_meta("hunt_joined") and n.get_meta("hunt_joined") == true:
			npc_leave_hunt(n)
	hunt_intent["state"] = HuntIntentState.NONE
	hunt_intent["target"] = null
	hunt_intent["target_position"] = Vector2.ZERO
	hunt_intent["rally_point"] = Vector2.ZERO
	hunt_intent["hunter_quota"] = 0
	hunt_intent["phase_start_time"] = 0.0
	if prey and is_instance_valid(prey) and prey.has_meta("hunt_tired"):
		prey.remove_meta("hunt_tired")
	_hunt_sample_at = 0.0
	_hunt_tired_logged = false
	hunt_intent["use_stalk_approach"] = false
	hunt_intent["need_pressure"] = 0.0
	hunt_intent["target_type"] = ""
	hunt_intent["style"] = ""
	hunt_intent["hit"] = false
	hunt_intent["hp_seen"] = -1
	hunt_intent["had_contact"] = false
	hunt_intent["contact_idle"] = 0.0
	hunt_intent["second_deer"] = false
	hunt_intent["extra_checked"] = false
	hunt_intent["butcher_first"] = 0
	hunt_intent["pending_butcher"] = 0
	hunt_intent["drive_sprung"] = false
	hunt_intent["drive_placed"] = false
	hunt_intent["stalking"] = false
	hunt_intent["volley_open"] = false
	hunt_intent["volley_from"] = 0.0
	hunt_intent["party_ready"] = false
	hunt_intent["party_form_from"] = 0.0
	hunt_intent["dump_released"] = false
	hunt_intent["party_dump_from"] = 0.0
	_clear_drive_marks()
	_hunt_prey_lost_logged = false
	_loot_yield_seen = -1
	_loot_yield_changed_at = 0.0
	_loot_butcher_nudge_at = 0.0
	if territory and is_instance_valid(territory):
		if not keep_corpse_site:
			CorpseJobs.clear_site(territory)
		if territory.has_meta("hunt_intent"):
			territory.remove_meta("hunt_intent")

func is_hunting() -> bool:
	return hunt_intent["state"] != HuntIntentState.NONE


func is_hunt_party_leader(npc: Node) -> bool:
	if npc == null or territory == null or not territory.has_meta("hunt_party_leader"):
		return false
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	return leader != null and is_instance_valid(leader) and leader == npc


func leader_dumps_before_hunt(npc: Node) -> bool:
	return _hunt_man_still_dumping(npc)


func _hunt_man_has_cargo(npc: Node) -> bool:
	if npc == null or not is_instance_valid(npc):
		return false
	var inv: Variant = npc.get("inventory")
	if inv == null or not ("slots" in inv):
		return false
	var n: int = int(inv.slot_count) if "slot_count" in inv else 0
	for i in n:
		var slot: Variant = inv.slots[i]
		if slot == null or not slot is Dictionary:
			continue
		var item_type: Variant = slot.get("type")
		var item_count: int = int(slot.get("count", 0))
		if item_type == null or item_count <= 0:
			continue
		if HuntStyleScript.bag_holds_for_hunt(int(item_type)):
			return true
	return false


func _hunt_man_still_dumping(npc: Node) -> bool:
	if bool(hunt_intent.get("dump_released", false)) or not _party_still_gathering():
		return false
	if npc == null or not is_instance_valid(npc):
		return false
	var fsm: Node = npc.get_node_or_null("FSM")
	if fsm != null and str(fsm.get("current_state_name")) == "flee_combat":
		return false
	return _hunt_man_has_cargo(npc)


## True while a stalk is still waiting for what they are carrying to go into the land claim's building inventory.
func _hunt_dump_waiting(leader: Node) -> bool:
	if bool(hunt_intent.get("dump_released", false)):
		return false
	if not _party_still_gathering():
		hunt_intent["dump_released"] = true
		return false
	var any_cargo: bool = _hunt_man_still_dumping(leader)
	if leader != null and leader.has_method("dump_hunt_cargo"):
		leader.call("dump_hunt_cargo")
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	for f in followers:
		if not is_instance_valid(f) or f == leader:
			continue
		if _hunt_man_still_dumping(f):
			any_cargo = true
		if f.has_method("dump_hunt_cargo"):
			f.call("dump_hunt_cargo")
	var now: float = Time.get_ticks_msec() / 1000.0
	if not any_cargo:
		var waited_empty: float = 0.0
		if float(hunt_intent.get("party_dump_from", 0.0)) > 0.0:
			waited_empty = now - float(hunt_intent.get("party_dump_from"))
		hunt_intent["dump_released"] = true
		_hunt_data("hunt_party_dump", {"wait_sec": snapped(waited_empty, 0.1), "reason": "empty"})
		return false
	if float(hunt_intent.get("party_dump_from", 0.0)) <= 0.0:
		hunt_intent["party_dump_from"] = now
	var waited: float = now - float(hunt_intent.get("party_dump_from"))
	if waited >= HuntStyleScript.party_dump_sec():
		hunt_intent["dump_released"] = true
		_hunt_data("hunt_party_dump", {"wait_sec": snapped(waited, 0.1), "reason": "clock"})
		return false
	return true


func _keep_followers_on_follow() -> void:
	if bool(hunt_intent.get("volley_open", false)):
		return
	if territory == null or not territory.has_meta("hunt_party_leader"):
		return
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	if leader == null or not is_instance_valid(leader) or not (leader is Node2D):
		return
	var waiting_dump: bool = _hunt_dump_waiting(leader)
	var prey: Node = _resolve_hunt_target()
	var prey_pos: Vector2 = (leader as Node2D).global_position
	if prey is Node2D and is_instance_valid(prey):
		prey_pos = (prey as Node2D).global_position
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	var count: int = followers.size()
	var index: int = 0
	var men_in: int = 0
	var men_out: int = 0
	for f in followers:
		var side_px: float = 0.0
		if count > 1:
			side_px = lerpf(-28.0, 28.0, float(index) / float(count - 1))
		index += 1
		if not is_instance_valid(f) or f == leader:
			continue
		var fsm: Node = f.get_node_or_null("FSM")
		if fsm == null:
			continue
		var st: String = str(fsm.get("current_state_name"))
		if st == "flee_combat":
			continue
		f.set("is_herded", true)
		f.set("herder", leader)
		f.set("follow_is_ordered", true)
		f.set("herd_mentality_active", true)
		if f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string("FOLLOW")
		PartyCommandUtils.apply_context_to_follower(leader, f)
		if HerdManager and f is Node2D:
			HerdManager.register_follower(leader as Node2D, f as Node2D)
		if f.has_method("_silent_clear_combat_slots"):
			f.call("_silent_clear_combat_slots")
		if st != "party":
			fsm.evaluation_timer = 0.0
			if fsm.has_method("change_state"):
				fsm.change_state("party", true)
		if waiting_dump and _hunt_man_still_dumping(f):
			var sa_dump = f.get("steering_agent")
			if sa_dump and sa_dump.has_method("retarget_seek"):
				sa_dump.call("retarget_seek", (territory as Node2D).global_position)
			continue
		var spot: Vector2 = HuntStyleScript.behind_leader((leader as Node2D).global_position, prey_pos, side_px)
		var sa = f.get("steering_agent")
		if sa and sa.has_method("retarget_seek"):
			sa.call("retarget_seek", spot)
		if f is Node2D and (f as Node2D).global_position.distance_to(spot) > HuntStyleScript.party_slot_px():
			men_out += 1
		else:
			men_in += 1
	if waiting_dump:
		return
	_mark_party_ready(men_in > 0 and men_out == 0)

func _mark_party_ready(spots_filled: bool) -> void:
	if bool(hunt_intent.get("party_ready", false)):
		return
	if not _party_still_gathering():
		hunt_intent["party_ready"] = true
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if float(hunt_intent.get("party_form_from", 0.0)) <= 0.0:
		hunt_intent["party_form_from"] = now
	var waited: float = now - float(hunt_intent.get("party_form_from"))
	var by_clock: bool = waited >= HuntStyleScript.party_form_sec()
	if not spots_filled and not by_clock:
		return
	hunt_intent["party_ready"] = true
	_hunt_data("hunt_party_ready", {
		"wait_sec": snapped(waited, 0.1),
		"reason": "clock" if by_clock and not spots_filled else "spots",
	})


func _party_still_gathering() -> bool:
	if bool(hunt_intent.get("volley_open", false)) or bool(hunt_intent.get("hit", false)):
		return false
	if str(hunt_intent.get("style", "stalk")) == "run":
		return false
	var prey: Node = _resolve_hunt_target()
	var kind: String = str(hunt_intent.get("target_type", ""))
	if prey != null and is_instance_valid(prey) and prey.get("npc_type") != null:
		kind = str(prey.get("npc_type"))
	return kind == "deer"


func get_hunt_intent() -> Dictionary:
	return hunt_intent

func get_hunt_rally_point() -> Vector2:
	return hunt_intent.get("rally_point", Vector2.ZERO)

func is_hunt_looting() -> bool:
	return int(hunt_intent.get("state", 0)) == HuntIntentState.LOOTING


## The deer they are still fighting. Null once the body is the job, or the hunt is over.
func hunt_live_prey() -> Node:
	if int(hunt_intent.get("state", 0)) != HuntIntentState.ACTIVE:
		return null
	var prey: Node = _resolve_hunt_target()
	if prey == null or not is_instance_valid(prey):
		return null
	if prey.has_method("is_dead") and bool(prey.is_dead()):
		return null
	return prey


func should_npc_hunt(npc: Node) -> bool:
	if hunt_intent["state"] == HuntIntentState.NONE:
		return false
	# Butcher work owns this phase. A joined flag must not pull the man back into hunt.
	if is_hunt_looting():
		return false
	if not npc or not is_instance_valid(npc):
		return false
	if territory and npc in territory.assigned_defenders:
		return false
	# Already in this hunt — must stay valid. Quota gate below only applies to NEW joiners.
	# (Otherwise hunt.can_enter() becomes false after join → FSM kicks caveman to wander → oscillation.)
	if npc.has_meta("hunt_joined") and npc.get_meta("hunt_joined") == true:
		return true
	if _count_active_hunters() >= int(hunt_intent.get("hunter_quota", 0)):
		return false
	var prey: Node = _resolve_hunt_target()
	if not prey:
		return false
	return true

func npc_join_hunt(npc: Node) -> void:
	if not npc or not is_instance_valid(npc):
		return
	npc.set_meta("hunt_joined", true)
	_drop_hunt_herd(npc)
	if bool(hunt_intent.get("volley_open", false)):
		npc.set_meta("hunt_volley_open", true)
	if bool(hunt_intent.get("stalking", false)):
		npc.set_meta("is_stalking", true)
		if not bool(hunt_intent.get("volley_open", false)):
			npc.set_meta("is_crouching", true)

func npc_leave_hunt(npc: Node) -> void:
	if not npc or not is_instance_valid(npc):
		return
	npc.remove_meta("hunt_joined")
	if npc.has_meta("hunt_volley_open"):
		npc.remove_meta("hunt_volley_open")
	if npc.has_meta("is_stalking"):
		npc.remove_meta("is_stalking")
	if npc.has_meta("hunt_loosed"):
		npc.remove_meta("hunt_loosed")
	_set_hunt_crouch(npc, false)
	if npc.has_meta("hunt_after_combat"):
		npc.remove_meta("hunt_after_combat")

func _form_hunt_party(max_hunters: int) -> void:
	if not territory:
		return
	var prey: Node = _resolve_hunt_target()
	var candidates: Array = []
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n in territory.assigned_defenders:
			continue
		var nt: String = str(n.get("npc_type")) if n.get("npc_type") != null else ""
		if nt != "caveman" and nt != "clansman":
			continue
		candidates.append(n)
	if prey and is_instance_valid(prey):
		var prey_pos: Vector2 = prey.global_position
		candidates.sort_custom(func(a, b):
			return a.global_position.distance_to(prey_pos) < b.global_position.distance_to(prey_pos)
		)
	var roles: Dictionary = _split_party_roles(candidates, mini(max_hunters, candidates.size()))
	var leader: Node = roles.get("leader")
	var followers: Array = roles.get("followers", [])
	if leader == null or not is_instance_valid(leader) or followers.is_empty():
		_hunt_data("hunt_party_failed", {"quota": max_hunters, "candidates": candidates.size()})
		return
	territory.set_meta("hunt_party_leader", leader)
	territory.set_meta("hunt_party_followers", followers.duplicate())
	leader.set("is_hostile", true)
	if leader.has_method("equip_work_weapon_spear"):
		leader.equip_work_weapon_spear()
	var lname: String = str(leader.get("npc_name")) if leader.get("npc_name") != null else str(leader.name)
	npc_join_hunt(leader)
	for f in followers:
		if not is_instance_valid(f):
			continue
		if f.has_method("equip_work_weapon_spear"):
			f.equip_work_weapon_spear()
		f.set("is_herded", true)
		f.set("herder", leader)
		f.set("follow_is_ordered", true)
		f.set("herd_mentality_active", true)
		if f.has_method("set_follow_mode_from_string"):
			f.set_follow_mode_from_string("FOLLOW")
		PartyCommandUtils.apply_context_to_follower(leader, f)
		if HerdManager:
			HerdManager.register_follower(leader, f)
		var fsm = f.get_node_or_null("FSM")
		if fsm and fsm.has_method("change_state"):
			fsm.evaluation_timer = 0.0
			fsm.change_state("party")
		npc_join_hunt(f)
	var fsm_l = leader.get_node_or_null("FSM")
	if fsm_l and fsm_l.has_method("change_state"):
		fsm_l.evaluation_timer = 0.0
		fsm_l.change_state("hunt")
	var tree = territory.get_tree() if territory else null
	if tree:
		_notify_party_instrument(true, leader, followers, "hunt_start")
	_hunt_data("hunt_plan", _hunt_plan_row(prey))


func _collect_hunt_party_members() -> Array:
	var members: Array = []
	var seen: Dictionary = {}
	if not territory:
		for n in cavemen:
			if is_instance_valid(n) and n.has_meta("hunt_joined") and n.get_meta("hunt_joined") == true:
				var nid: int = n.get_instance_id()
				if not seen.has(nid):
					members.append(n)
					seen[nid] = true
		return members
	var leader: Node = territory.get_meta("hunt_party_leader") as Node if territory.has_meta("hunt_party_leader") else null
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	for f in followers:
		if is_instance_valid(f):
			var fid: int = f.get_instance_id()
			if not seen.has(fid):
				members.append(f)
				seen[fid] = true
	if leader and is_instance_valid(leader):
		var lid: int = leader.get_instance_id()
		if not seen.has(lid):
			members.append(leader)
			seen[lid] = true
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n.has_meta("hunt_joined") and n.get_meta("hunt_joined") == true:
			var nid2: int = n.get_instance_id()
			if not seen.has(nid2):
				members.append(n)
				seen[nid2] = true
	return members


func _apply_hunt_party_chase_boost(enabled: bool) -> void:
	for m in _collect_hunt_party_members():
		if not is_instance_valid(m):
			continue
		var sa = m.get("steering_agent")
		if not sa:
			continue
		if enabled:
			if not m.has_meta("hunt_pre_boost_speed"):
				m.set_meta("hunt_pre_boost_speed", sa.max_speed)
			var base_speed: float = float(m.get_meta("hunt_pre_boost_speed", sa.original_max_speed))
			sa.max_speed = maxf(base_speed * HUNT_CHASE_SPEED_MULT, HUNT_CHASE_MIN_SPEED)
		elif m.has_meta("hunt_pre_boost_speed"):
			sa.max_speed = float(m.get_meta("hunt_pre_boost_speed"))
			m.remove_meta("hunt_pre_boost_speed")

func is_hunt_party_encircled(prey: Node) -> bool:
	if not prey or not is_instance_valid(prey) or not territory:
		return false
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	if not leader or not is_instance_valid(leader):
		return false
	var prey_pos: Vector2 = prey.global_position
	if leader.global_position.distance_to(prey_pos) > 160.0:
		return false
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	if followers.is_empty():
		return true
	var ring_count: int = 0
	const MIN_RING: float = 70.0
	const MAX_RING: float = 240.0
	for f in followers:
		if not is_instance_valid(f):
			continue
		var d: float = f.global_position.distance_to(prey_pos)
		if d >= MIN_RING and d <= MAX_RING:
			ring_count += 1
	var need: int = maxi(1, int(ceil(float(followers.size()) * 0.5)))
	return ring_count >= need

func trigger_hunt_party_attack(prey: Node) -> void:
	if not prey or not is_instance_valid(prey) or not territory:
		return
	var members: Array = []
	var leader: Node = territory.get_meta("hunt_party_leader") as Node
	if leader and is_instance_valid(leader):
		members.append(leader)
	for f in territory.get_meta("hunt_party_followers", []) as Array:
		if is_instance_valid(f):
			members.append(f)
	for m in members:
		if m.has_method("equip_work_weapon_spear"):
			m.equip_work_weapon_spear()
		m.set("is_hostile", true)
		if m.has_method("assign_combat_target_node") and prey is Node2D:
			m.assign_combat_target_node(prey as Node2D)
		else:
			m.set("combat_target", prey)
		m.set("agro_meter", 100.0)
		m.set_meta("allow_last_spear_throw", true)
		m.set_meta("volley_prey", prey)
		m.remove_meta("volley_attacker")
		if m == leader:
			m.set_meta("hunt_after_combat", true)
		var fsm_m = m.get_node_or_null("FSM")
		if fsm_m and fsm_m.has_method("change_state"):
			fsm_m.evaluation_timer = 0.0
			fsm_m.change_state("combat", true)
	if DebugConfig and DebugConfig.enable_party_hunt_debug:
		var prey_type: String = str(prey.get("npc_type")) if prey.get("npc_type") != null else "prey"
		print("🟥 PARTY/HUNT ATTACK: %s party engages %s with spears (%d fighters)" % [clan_name, prey_type, members.size()])

## Prey is down. Looting starts here, even if a kill already registered the corpse site.
## The site can open before this call; the hunt party must still be released or followers stay in ARC and cannot butcher.
func begin_hunt_corpse_loot(corpse: Node) -> void:
	if not corpse or not is_instance_valid(corpse):
		return
	var st: int = int(hunt_intent.get("state", 0))
	if st == HuntIntentState.RECRUITING or st == HuntIntentState.ACTIVE:
		var from_name: String = "RECRUITING" if st == HuntIntentState.RECRUITING else "ACTIVE"
		_log_hunt_phase_change(from_name, "LOOTING")
		hunt_intent["state"] = HuntIntentState.LOOTING
		hunt_intent["phase_start_time"] = Time.get_ticks_msec() / 1000.0
		_loot_yield_seen = _hunt_corpse_yield_total(corpse)
		_loot_yield_changed_at = hunt_intent["phase_start_time"]
		if territory:
			territory.set_meta("hunt_intent", hunt_intent.duplicate())
		var tree_kill = territory.get_tree() if territory else null
		if tree_kill:
			var pi_kill = tree_kill.root.get_node_or_null("PlaytestInstrumentor")
			if pi_kill and pi_kill.is_enabled() and pi_kill.has_method("hunt_prey_killed"):
				var prey_type_kill: String = str(corpse.get("npc_type")) if corpse.get("npc_type") != null else "prey"
				pi_kill.hunt_prey_killed(clan_name, prey_type_kill, "hunt_party")
	open_corpse_job_site(corpse)


func open_corpse_job_site(corpse: Node) -> void:
	if not corpse or not is_instance_valid(corpse) or not territory:
		return
	var existing: Node = CorpseJobs.get_site_corpse(territory)
	if existing != corpse:
		CorpseHarvestScript.add_candidate(territory, corpse)
		CorpseJobs.register_site(territory, corpse)
		var tree = territory.get_tree() if territory else null
		if tree:
			var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
			if pi and pi.is_enabled() and pi.has_method("hunt_butcher_started"):
				var ctype: String = str(corpse.get("npc_type")) if corpse.get("npc_type") != null else "prey"
				pi.hunt_butcher_started(
					clan_name,
					ctype,
					int(corpse.get_meta("meat_remaining", 0)),
					int(corpse.get_meta("hide_remaining", 0)),
					int(corpse.get_meta("bone_remaining", 0))
				)
		if DebugConfig and DebugConfig.enable_party_hunt_debug:
			print("🟥 PARTY/HUNT CORPSE SITE: %s opened butcher job at %s (yield %d)" % [
				clan_name,
				str(corpse.get("npc_type")) if corpse.get("npc_type") != null else "prey",
				_hunt_corpse_yield_total(corpse)
			])
	_soft_disband_hunt_party_for_loot()


func _soft_disband_hunt_party_for_loot() -> void:
	if not territory:
		return
	var leader: Node = territory.get_meta("hunt_party_leader") as Node if territory.has_meta("hunt_party_leader") else null
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	if territory.has_meta("hunt_party_leader"):
		_notify_party_instrument(false, leader, followers, "loot_phase")
	clear_hunt_party_loot_metas()
	var all_members: Array = followers.duplicate()
	if leader and is_instance_valid(leader):
		all_members.append(leader)
	for m in all_members:
		if not is_instance_valid(m):
			continue
		if m.has_method("_invalidate_combat_target"):
			m._invalidate_combat_target()
		m.set("is_hostile", false)
		if m.has_meta("hunt_after_combat"):
			m.remove_meta("hunt_after_combat")
		if m.has_method("equip_work_weapon_club"):
			m.equip_work_weapon_club()
		if not m.has_meta("hunt_loot_meat"):
			m.set_meta("hunt_loot_meat", 0)
		if not m.has_meta("hunt_loot_hide"):
			m.set_meta("hunt_loot_hide", 0)
		if not m.has_meta("hunt_loot_bone"):
			m.set_meta("hunt_loot_bone", 0)
		if not m.has_meta("hunt_butcher_units"):
			m.set_meta("hunt_butcher_units", 0)
	if territory.has_meta("hunt_party_leader"):
		if leader and is_instance_valid(leader):
			if leader.has_meta("formation_slots"):
				leader.remove_meta("formation_slots")
			if leader.has_meta("formation_velocity"):
				leader.remove_meta("formation_velocity")
			leader.set_meta("formation_speed_mult", 1.0)
		for f in followers:
			if not is_instance_valid(f):
				continue
			if f.has_method("_clear_herd"):
				f._clear_herd("hunt_loot")
			else:
				if HerdManager and leader and is_instance_valid(leader):
					HerdManager.unregister_follower(leader, f)
				f.set("follow_is_ordered", false)
				f.set("is_herded", false)
				f.set("herder", null)
				f.set("herd_mentality_active", false)
			if f.has_method("set_follow_mode_from_string"):
				f.set_follow_mode_from_string("FOLLOW")
		if leader and is_instance_valid(leader):
			var still_led: int = HerdManager.get_herd_size(leader) if HerdManager else 0
			if still_led == 0:
				leader.set("herded_count", 0)
		territory.remove_meta("hunt_party_leader")
		territory.remove_meta("hunt_party_followers")
	for m in all_members:
		if not is_instance_valid(m) or _living_person_holds(m):
			continue
		var runner_m = m.get("task_runner")
		if runner_m and runner_m.has_method("has_job") and runner_m.has_job() and not _job_is_butcher(runner_m):
			if runner_m.has_method("cancel_current_job"):
				runner_m.cancel_current_job("hunt_body")
		var fsm = m.get_node_or_null("FSM")
		if fsm and fsm.has_method("change_state"):
			fsm.evaluation_timer = 0.0
			fsm.change_state("gather", true)


## Legacy alias — combat/hunt hooks may still call this name.
func begin_hunt_party_looting(corpse: Node) -> void:
	open_corpse_job_site(corpse)

func clear_hunt_party_loot_metas() -> void:
	if not territory:
		return
	if territory.has_meta("hunt_loot_corpse_id"):
		territory.remove_meta("hunt_loot_corpse_id")
	var followers: Array = territory.get_meta("hunt_party_followers", []) as Array
	var leader: Node = territory.get_meta("hunt_party_leader") as Node if territory.has_meta("hunt_party_leader") else null
	var all_members: Array = followers.duplicate()
	if leader and is_instance_valid(leader):
		all_members.append(leader)
	for m in all_members:
		if not is_instance_valid(m):
			continue
		for key in ["hunt_loot_corpse_id", "hunt_butchering", CorpseJobs.WORKER_META]:
			if m.has_meta(key):
				m.remove_meta(key)

func _disband_hunt_party(reason: String) -> void:
	if not territory:
		return
	var leader: Node = null
	var followers: Array = []
	var had_party: bool = territory.has_meta("hunt_party_leader")
	if had_party:
		leader = territory.get_meta("hunt_party_leader") as Node
		followers = territory.get_meta("hunt_party_followers", []) as Array
		territory.remove_meta("hunt_party_leader")
		territory.remove_meta("hunt_party_followers")
	clear_hunt_party_loot_metas()
	var all_members: Array = []
	var seen: Dictionary = {}
	for f in followers:
		if is_instance_valid(f):
			var fid: int = f.get_instance_id()
			if not seen.has(fid):
				all_members.append(f)
				seen[fid] = true
	if leader and is_instance_valid(leader):
		var lid: int = leader.get_instance_id()
		if not seen.has(lid):
			all_members.append(leader)
			seen[lid] = true
	for n in cavemen:
		if not is_instance_valid(n):
			continue
		if n.has_meta("hunt_joined") and n.get_meta("hunt_joined") == true:
			var nid: int = n.get_instance_id()
			if not seen.has(nid):
				all_members.append(n)
				seen[nid] = true
	for m in all_members:
		_release_hunt_fighter(m, leader)
	_apply_hunt_party_chase_boost(false)
	if had_party:
		if leader and is_instance_valid(leader):
			if leader.has_meta("formation_slots"):
				leader.remove_meta("formation_slots")
			if leader.has_meta("formation_velocity"):
				leader.remove_meta("formation_velocity")
			leader.set_meta("formation_speed_mult", 1.0)
		_notify_party_instrument(false, leader, followers, reason)


func _release_hunt_fighter(member: Node, party_leader: Node) -> void:
	if not is_instance_valid(member):
		return
	if member.has_method("_invalidate_combat_target"):
		member._invalidate_combat_target()
	member.set("is_hostile", false)
	if member.has_meta("hunt_after_combat"):
		member.remove_meta("hunt_after_combat")
	if member.has_meta("is_stalking"):
		member.remove_meta("is_stalking")
	_set_hunt_crouch(member, false)
	if member.has_meta("chunk_sticky"):
		member.remove_meta("chunk_sticky")
	CorpseJobs.clear_worker_meta(member)
	if member.has_meta("hunt_pre_boost_speed"):
		var sa = member.get("steering_agent")
		if sa:
			sa.max_speed = float(member.get_meta("hunt_pre_boost_speed"))
		member.remove_meta("hunt_pre_boost_speed")
	if member.has_method("equip_work_weapon_club"):
		member.equip_work_weapon_club()
	npc_leave_hunt(member)
	var herder = member.get("herder")
	if party_leader and is_instance_valid(party_leader) and herder == party_leader:
		if HerdManager:
			HerdManager.unregister_follower(party_leader, member)
		member.set("follow_is_ordered", false)
		member.set("is_herded", false)
		member.set("herder", null)
		member.set("herd_mentality_active", false)
	elif member.get("follow_is_ordered") == true:
		member.set("follow_is_ordered", false)
		member.set("is_herded", false)
		member.set("herder", null)
		member.set("herd_mentality_active", false)
	var fsm = member.get_node_or_null("FSM")
	if fsm and fsm.has_method("change_state"):
		fsm.evaluation_timer = 0.0
		var state_name: String = fsm.get_current_state_name() if fsm.has_method("get_current_state_name") else ""
		if state_name in ["hunt", "party", "combat"]:
			fsm.change_state("wander", true)

# === Phase 4: Strategic AI Enhancements ===

# Search/herd system
# Note: Searchers are tracked in territory.assigned_searchers
# ClanBrain sets quotas, NPCs self-assign by calling territory.add_searcher(self)

func _update_searcher_assignments() -> void:
	"""Update searcher quota - NPCs will pull this and self-assign."""
	if not territory:
		return
	if territory.get("player_owned") == true:
		var n_men: int = cavemen.size()
		territory.set_meta("searcher_quota", n_men)
		territory.set_meta("max_active_herders", n_men)
		territory.set_meta("defenders_can_search", n_men > 0)
		territory._prune_searchers()
		return
	if cavemen.size() == 0:
		territory.set_meta("searcher_quota", 0)
		territory.set_meta("max_active_herders", 0)
		territory.set_meta("reproduction_pressure", 0.0)
		territory.set_meta("defenders_can_search", false)
		territory._prune_searchers()
		return

	# Don't search while raiding / hunting or under attack
	if strategic_state == StrategicState.RAIDING or is_hunting() or alert_level >= AlertLevel.SKIRMISH:
		territory.set_meta("searcher_quota", 0)
		territory.set_meta("max_active_herders", 0)
		territory.set_meta("defenders_can_search", false)
		return

	var pressure: float = get_reproduction_pressure()
	territory.set_meta("reproduction_pressure", pressure)
	territory.set_meta("breeding_females", clan_metrics["breeding_females"])
	# Every grown son herds. The founding leader is not an extra herder.
	# Leave room for defenders so the two quotas still fit the roster.
	var sons: int = _pace_herder_count()
	var room: int = maxi(0, cavemen.size() - int(territory.get_meta("defender_quota", 0)))
	sons = mini(sons, room)
	var scaled := Vector2i.ZERO
	if sons > 0:
		scaled = _scale_ai_herder_pair(sons, sons, sons)
	territory.set_meta("searcher_quota", scaled.x)
	territory.set_meta("max_active_herders", scaled.y)
	territory.set_meta("searcher_pressure", search_pressure)
	territory.set_meta("defenders_can_search", scaled.x > 0)
	territory._prune_searchers()

func _sandbox_settings() -> Node:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return null
	return (loop as SceneTree).root.get_node_or_null("SandboxSettings")


func _scale_ai_herder_pair(searchers: int, herders: int, fighters: int) -> Vector2i:
	var sandbox: Node = _sandbox_settings()
	if sandbox == null or not sandbox.has_method("scale_ai_count"):
		return Vector2i(searchers, herders)
	return Vector2i(int(sandbox.scale_ai_count(searchers, fighters)), int(sandbox.scale_ai_count(herders, fighters)))


func get_searcher_quota() -> int:
	"""Get how many searchers the clan needs."""
	if not territory:
		return 0
	return territory.get_meta("searcher_quota", 0)

func get_current_searcher_count() -> int:
	"""Get how many NPCs are currently searching (from pool)."""
	if not territory:
		return 0
	territory._prune_searchers()
	return territory.assigned_searchers.size()

func needs_more_searchers() -> bool:
	"""Check if clan needs more searchers (NPCs call this)."""
	return get_current_searcher_count() < get_searcher_quota()

func is_searcher_slot_available() -> bool:
	"""Check if there's room for another searcher."""
	return needs_more_searchers()

# Gathering priorities

func get_gathering_priorities() -> Array:
	"""Get list of resource types to prioritize gathering, in order of urgency."""
	var priorities: Array = []
	
	# First: critical resources (below critical threshold)
	for key in resource_status:
		var status = resource_status[key]
		if status["current"] < status["critical"]:
			priorities.append(key)
	
	# Second: below target (but not critical)
	for key in resource_status:
		if key in priorities:
			continue
		var status = resource_status[key]
		if status["current"] < status["target"]:
			priorities.append(key)
	
	return priorities

func get_most_needed_resource() -> String:
	"""Get the resource type we need most urgently."""
	var priorities: Array = get_gathering_priorities()
	if priorities.size() > 0:
		return priorities[0]
	return ""

# Strategic planning helpers

func should_expand() -> bool:
	"""Check if clan should consider expanding (placing new buildings, etc.)."""
	# Expand when: peaceful, resources healthy, clan size reasonable
	if strategic_state != StrategicState.PEACEFUL:
		return false
	if _calculate_resource_urgency() > 0.3:
		return false
	if clan_members.size() < 3:
		return false
	return true

func should_search_for_npcs() -> bool:
	"""Check if clan should actively search for wild NPCs to recruit."""
	# Search when: clan is small, not under attack, resources ok
	if alert_level >= AlertLevel.INTRUDER:
		return false
	if clan_members.size() >= 10:  # Big enough
		return false
	return true

# === Reproduction Pressure System ===
# Continuous pressure (0.0-1.0) - clans always want women when below desired ratio.
# No binary emergency mode. Scales naturally with population.

func get_reproduction_pressure() -> float:
	"""How much the clan needs women (0.0 = fine, 1.0 = critical). Scales with population."""
	var population: int = clan_metrics["population"]
	var women: int = clan_metrics["breeding_females"]
	var desired_women: int = maxi(2, int(population * 0.4))
	if desired_women <= 0:
		return 0.0
	return clampf(float(desired_women - women) / float(desired_women), 0.0, 1.0)

func dormant_herder_slots() -> int:
	## One trip per grown son. The founding caveman is not a herder, and there is no pop/6 cap.
	if territory and territory.get("player_owned") == true:
		return 0
	var n := _roster_living_type_count("clansman")
	if n <= 0:
		return 0
	var sandbox: Node = _sandbox_settings()
	if sandbox and sandbox.has_method("scale_ai_count"):
		n = int(sandbox.scale_ai_count(n, n))
	return n


func _pace_herder_count() -> int:
	if is_dormant or cavemen.is_empty():
		return _roster_living_type_count("clansman")
	var live := 0
	for c in cavemen:
		if c != null and is_instance_valid(c) and str(c.get("npc_type")) == "clansman":
			live += 1
	return live


func _roster_fighter_count() -> int:
	return _roster_living_type_count("clansman") + _roster_living_type_count("caveman") + _roster_living_type_count("leader")


func _roster_living_type_count(kind: String) -> int:
	if roster == null:
		return 0
	var n := 0
	for m in roster.get("members"):
		if not (m is Dictionary):
			continue
		var rec: Dictionary = m
		if not bool(rec.get("alive", false)) or bool(rec.get("away", false)):
			continue
		if str(rec.get("type", "")) == kind:
			n += 1
	return n


func get_max_active_herders() -> int:
	"""Max NPCs allowed in herd_wildnpc at once. Prevents swarm, preserves competition.
	When breeding_females < 2, allow more herders (2 + pop/4) for faster population growth."""
	var bf: int = clan_metrics["breeding_females"]
	var cap: int
	if bf < 2:
		cap = maxi(2, 2 + int(clan_metrics["population"] / 4))
	else:
		cap = 1 + int(clan_metrics["population"] / 6)
	var n: int = maxi(1, cavemen.size())
	return _workforce_herder_cap(cap, n)

func get_clan_strength() -> float:
	"""Get overall clan strength (0.0 - 1.0) based on fighters, resources, state."""
	var strength: float = 0.0
	
	# Fighter count contributes 40%
	var fighter_score: float = clampf(cavemen.size() / 5.0, 0.0, 1.0)
	strength += fighter_score * 0.4
	
	# Resource health contributes 30%
	var resource_score: float = 1.0 - _calculate_resource_urgency()
	strength += resource_score * 0.3
	
	# Clan member count contributes 20%
	var member_score: float = clampf(clan_members.size() / 10.0, 0.0, 1.0)
	strength += member_score * 0.2
	
	# Strategic state contributes 10%
	var state_score: float = 0.5
	match strategic_state:
		StrategicState.PEACEFUL:
			state_score = 1.0
		StrategicState.DEFENSIVE:
			state_score = 0.6
		StrategicState.AGGRESSIVE:
			state_score = 0.8
		StrategicState.RAIDING:
			state_score = 0.7
		StrategicState.RECOVERING:
			state_score = 0.3
	strength += state_score * 0.1
	
	return clampf(strength, 0.0, 1.0)

func get_debug_info() -> Dictionary:
	"""Get debug information about the clan brain state."""
	var raid_eligible: Dictionary = {
		"population_ok": cavemen.size() >= RAID_POPULATION_THRESHOLD,
		"food_buffer_ok": clan_metrics.get("food_days_buffer", 0.0) >= float(_raid_tune("raid_hunger_days")),
		"not_hunting": not is_hunting()
	}
	return {
		"clan_name": clan_name,
		"strategic_state": StrategicState.keys()[strategic_state],
		"alert_level": AlertLevel.keys()[alert_level],
		"threat_level": threat_level,
		"clan_strength": get_clan_strength(),
		"clan_members": clan_members.size(),
		"cavemen": cavemen.size(),
		"defender_quota": get_defender_quota(),
		"defender_count": get_current_defender_count(),
		"searcher_quota": get_searcher_quota(),
		"searcher_count": get_current_searcher_count(),
		"defend_pressure": defend_pressure,
		"search_pressure": search_pressure,
		"gather_pressure": gather_pressure,
		"raid_state": RaidState.keys()[raid_intent["state"]],
		"raider_quota": raid_intent["raider_quota"],
		"raider_count": _count_active_raiders(),
		"hunt_state": HuntIntentState.keys()[hunt_intent["state"]],
		"hunter_quota": hunt_intent["hunter_quota"],
		"hunter_count": _count_active_hunters(),
		"huntables_in_aoh": territory.get_huntables_in_aoh().size() if territory and territory.has_method("get_huntables_in_aoh") else 0,
		"productivity_mode": productivity_mode,
		"workforce_mode": WorkforceMode.keys()[workforce_mode],
		"raid_eligibility": raid_eligible,
		"resource_status": resource_status.duplicate(),
		"nearby_enemies": nearby_enemy_claims.size()
	}


func _brain_hunt_state_label() -> String:
	return HuntIntentState.keys()[int(hunt_intent.get("state", HuntIntentState.NONE))]


func _brain_raid_state_label() -> String:
	return RaidState.keys()[int(raid_intent.get("state", RaidState.NONE))]


func _notify_party_instrument(formed: bool, leader: Node, followers: Array, source_or_reason: String) -> void:
	var phi: Node = null
	if territory and territory.get_tree():
		phi = territory.get_tree().root.get_node_or_null("PartyHuntInstrument")
	if phi == null:
		return
	var hunt_l: String = _brain_hunt_state_label()
	var raid_l: String = _brain_raid_state_label()
	if formed:
		if phi.has_method("on_party_formed"):
			phi.on_party_formed(clan_name, leader, followers, source_or_reason, hunt_l, raid_l)
	else:
		if phi.has_method("on_party_disbanded"):
			phi.on_party_disbanded(clan_name, leader, followers, source_or_reason, hunt_l, raid_l)


# === Production Economy ===

func _get_territory_tier() -> int:
	if territory is LandClaim:
		return 2
	if territory is Campfire:
		return 1
	return 0


func _supports_production_economy() -> bool:
	if not territory or not is_instance_valid(territory):
		return false
	if territory is Campfire:
		return (territory as Campfire).nomad_state == Campfire.NomadState.NONE
	if territory is LandClaim:
		return brain_mode == "settled"
	return false


func _evaluate_resource_allocation() -> void:
	if not _supports_production_economy() or not territory or not is_instance_valid(territory):
		return
	_allocation_eval_counter += 1
	var interval: int = BalanceConfig.allocation_eval_interval if BalanceConfig else 3
	if _allocation_eval_counter < interval:
		return
	_allocation_eval_counter = 0
	_cleanup_work_requests()
	_issue_hut_carry_requests()
	_refresh_abundance_ratios()
	var chains: Array = []
	var pending: int = _count_work_requests_by_state("PENDING")
	if territory:
		territory.set_meta("work_request_pending_count", pending)
	_log_production_allocation_eval(chains, pending)


func _cleanup_work_requests() -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	var expire: float = BalanceConfig.work_request_expire_seconds if BalanceConfig else 90.0
	var to_remove: Array[int] = []
	for i in work_requests.size():
		var req: Dictionary = work_requests[i]
		var state: String = req.get("state", "")
		if state == "COMPLETED":
			to_remove.append(i)
		elif state == "PENDING" and (now - float(req.get("created_at", now))) > expire:
			_log_work_request_expired(req)
			to_remove.append(i)
	for i in range(to_remove.size() - 1, -1, -1):
		work_requests.remove_at(to_remove[i])


func _issue_pickup_requests() -> void:
	if not ProductionChainRegistry:
		return
	for building in _get_clan_production_buildings():
		if not is_instance_valid(building):
			continue
		if not building.has_method("has_passive_output_ready"):
			continue
		if not building.has_passive_output_ready():
			continue
		if _has_pending_request_for_building(building, "pickup"):
			continue
		var chain: Resource = ProductionChainRegistry.get_chain("leather")
		if chain == null:
			continue
		_issue_work_request("pickup", chain.chain_id, building)


func _refresh_abundance_ratios() -> void:
	if not territory or not territory.inventory:
		return
	var inv: InventoryData = territory.inventory
	var types: Array = [
		ResourceData.ResourceType.GRAIN,
		ResourceData.ResourceType.WOOD,
		ResourceData.ResourceType.BREAD,
		ResourceData.ResourceType.FIBER,
		ResourceData.ResourceType.HIDE,
		ResourceData.ResourceType.LEATHER,
	]
	for resource_type in types:
		var stock: int = inv.get_count(resource_type)
		var daily_need: float = _get_daily_need_for_resource(resource_type)
		var safety: float = (BalanceConfig.safety_buffer_days if BalanceConfig else 0.5) * daily_need
		var denom: float = maxf(daily_need + safety, 1.0)
		abundance_ratios[resource_type] = float(stock) / denom


func _get_daily_need_for_resource(resource_type: int) -> float:
	var pop: float = maxf(float(clan_metrics.get("population", 1)), 1.0)
	match resource_type:
		ResourceData.ResourceType.GRAIN:
			return pop * (BalanceConfig.daily_need_grain_per_capita if BalanceConfig else 2.0)
		ResourceData.ResourceType.WOOD:
			return pop * (BalanceConfig.daily_need_wood_per_capita if BalanceConfig else 2.0)
		ResourceData.ResourceType.HIDE:
			return pop * (BalanceConfig.daily_need_hide_per_capita if BalanceConfig else 0.5)
		ResourceData.ResourceType.BREAD, ResourceData.ResourceType.LEATHER:
			return pop * 1.0
		_:
			return 1.0


func _chain_inputs_available(chain: Resource) -> bool:
	if not chain or not territory or not territory.inventory:
		return false
	for input in chain.inputs:
		var input_type: ResourceData.ResourceType = input.get("type", ResourceData.ResourceType.NONE)
		var qty: int = input.get("quantity", 1)
		if territory.inventory.get_count(input_type) < qty:
			return false
	return true


func _has_production_building(building_type: ResourceData.ResourceType) -> bool:
	return _find_available_building(building_type) != null


func _issue_hut_carry_requests() -> void:
	if not territory or not territory.inventory:
		return
	for building in _get_clan_production_buildings():
		if not is_instance_valid(building) or not (building is BuildingBase):
			continue
		if building.building_type != ResourceData.ResourceType.LIVING_HUT:
			continue
		var kind := str(building.get("hut_specialty"))
		if not HutSpecialtyBrainScript.is_known(kind):
			continue
		if _has_pending_request_for_building(building, "delivery") or _has_pending_request_for_building(building, "pickup"):
			continue
		var woman: Node = HutCarryScript.home_woman(building)
		if woman == null:
			continue
		var reserved: Dictionary = {}
		if territory.has_method("get_reserved_count"):
			for type in [ResourceData.ResourceType.GRAIN, ResourceData.ResourceType.WOOD, ResourceData.ResourceType.HIDE, ResourceData.ResourceType.FIBER, ResourceData.ResourceType.WOOL]:
				var held: int = int(territory.get_reserved_count(type))
				if held > 0:
					reserved[int(type)] = held
		var action: Dictionary = HutCarryScript.next_action(building.inventory, territory.inventory, kind, reserved)
		if str(action.get("kind", "none")) == "none":
			continue
		_issue_work_request("delivery" if str(action["kind"]) == "input" else "pickup", "hut_" + kind, building, woman)
		var woman_name := str(woman.get("npc_name")) if woman.get("npc_name") != null else "?"
		print("Hut carry: %s %s %s x%d" % [woman_name, kind, str(action.get("kind", "")), int(action.get("qty", 0))])


func _select_production_chains() -> Array:
	# Oven and drying rack no longer post jobs. Specialty huts do.
	return []


func _can_issue_delivery_request(chain: Resource) -> bool:
	if not chain or not territory or not territory.inventory:
		return false
	if not _chain_inputs_available(chain):
		return false
	var building: BuildingBase = _find_available_building(chain.building_type)
	if not building:
		return false
	if _has_pending_request_for_building(building, "delivery"):
		return false
	if chain.is_passive and building.has_method("can_accept_passive_input"):
		var first_type: ResourceData.ResourceType = chain.inputs[0].get("type", ResourceData.ResourceType.NONE)
		if not building.can_accept_passive_input(first_type, chain.inputs[0].get("quantity", 1)):
			return false
	return true


func _issue_delivery_request(chain: Resource) -> void:
	var building: BuildingBase = _find_available_building(chain.building_type)
	if not building:
		return
	_issue_work_request("delivery", chain.chain_id, building)


func _issue_work_request(request_type: String, chain_id: String, building: Node, owner: Node = null) -> void:
	if not building or not is_instance_valid(building):
		return
	var req: Dictionary = {
		"id": _next_work_request_id,
		"request_type": request_type,
		"chain_id": chain_id,
		"building": building,
		"owner": owner,
		"state": "PENDING",
		"npc": null,
		"created_at": Time.get_ticks_msec() / 1000.0,
		"claimed_at": 0.0,
	}
	_next_work_request_id += 1
	work_requests.append(req)
	_log_work_request_issued(req)


func _has_pending_request_for_building(building: Node, request_type: String) -> bool:
	for req in work_requests:
		if req.get("state", "") != "PENDING" and req.get("state", "") != "CLAIMED" and req.get("state", "") != "IN_PROGRESS":
			continue
		if req.get("building") == building and req.get("request_type", "") == request_type:
			return true
	return false


func _find_available_building(building_type: ResourceData.ResourceType) -> BuildingBase:
	var best: BuildingBase = null
	var best_dist: float = 1e12
	for b in _get_clan_production_buildings():
		if not is_instance_valid(b) or not (b is BuildingBase):
			continue
		if b.building_type != building_type:
			continue
		if not b.inventory:
			continue
		var dist: float = territory.global_position.distance_to(b.global_position)
		if dist < best_dist:
			best_dist = dist
			best = b
	return best


func _get_clan_production_buildings() -> Array:
	var result: Array = []
	if ClaimBuildingIndex and territory:
		result = ClaimBuildingIndex.get_buildings_in_claim(territory)
	if not result.is_empty():
		return result
	for b in _get_tree_nodes_buildings():
		if is_instance_valid(b) and b.get("clan_name") == clan_name:
			result.append(b)
	return result


func _get_tree_nodes_buildings() -> Array:
	if not territory or not territory.is_inside_tree():
		return []
	return territory.get_tree().get_nodes_in_group("buildings")


func has_pending_work_request() -> bool:
	for req in work_requests:
		if req.get("state", "") == "PENDING":
			return true
	return false


func has_work_request_for_npc(npc: Node) -> bool:
	if not npc:
		return false
	for req in work_requests:
		if req.get("npc") == npc and req.get("state", "") in ["CLAIMED", "IN_PROGRESS"]:
			return true
	return false


func has_production_work_available(npc: Node) -> bool:
	return not claim_work_request_preview(npc).is_empty() or has_work_request_for_npc(npc)


func claim_work_request_preview(npc: Node) -> Dictionary:
	if not npc:
		return {}
	for req in work_requests:
		if req.get("state", "") != "PENDING":
			continue
		var owner: Variant = req.get("owner")
		if owner != null and owner != npc:
			continue
		if owner == null:
			continue
		return req
	return {}


func claim_work_request(npc: Node) -> Dictionary:
	if not npc:
		return {}
	for req in work_requests:
		if req.get("npc") == npc and req.get("state", "") in ["CLAIMED", "IN_PROGRESS"]:
			return req
	var pending := claim_work_request_preview(npc)
	if pending.is_empty():
		return {}
	pending["state"] = "CLAIMED"
	pending["npc"] = npc
	pending["claimed_at"] = Time.get_ticks_msec() / 1000.0
	return pending


func set_request_state(request_id: int, state: String) -> void:
	for req in work_requests:
		if req.get("id", -1) == request_id:
			req["state"] = state
			if state == "COMPLETED" or state == "PENDING":
				if state == "PENDING":
					req["npc"] = null
			return


func release_work_request(request_id: int, reason: String = "") -> void:
	for req in work_requests:
		if req.get("id", -1) == request_id:
			req["state"] = "PENDING"
			req["npc"] = null
			_log_work_request_released(req, reason)
			return


func complete_work_request(request_id: int) -> void:
	for req in work_requests:
		if req.get("id", -1) == request_id:
			var npc_name: String = ""
			var req_npc: Variant = req.get("npc")
			if req_npc and is_instance_valid(req_npc) and req_npc.has_method("get_npc_name"):
				npc_name = str(req_npc.get_npc_name())
			_log_work_request_completed(req, npc_name)
			break
	set_request_state(request_id, "COMPLETED")


func _assert_work_request_invariants() -> void:
	if not OS.is_debug_build():
		return
	var npcs_with_claims: Array = []
	for req in work_requests:
		var state: String = req.get("state", "")
		if state in ["CLAIMED", "IN_PROGRESS"]:
			var req_npc: Variant = req.get("npc")
			assert(req_npc != null, "Work request missing npc")
			if req_npc != null:
				assert(is_instance_valid(req_npc), "Work request has invalid npc")
				assert(req_npc not in npcs_with_claims, "NPC has multiple work requests")
				npcs_with_claims.append(req_npc)
		if state == "PENDING":
			assert(req.get("npc") == null, "PENDING request has npc assigned")


func _count_work_requests_by_state(state_name: String) -> int:
	var count: int = 0
	for req in work_requests:
		if req.get("state", "") == state_name:
			count += 1
	return count


func _get_playtest_instrumentor() -> Node:
	if not territory or not territory.get_tree():
		return null
	return territory.get_tree().root.get_node_or_null("PlaytestInstrumentor")


func _log_production_allocation_eval(selected_chains: Array, pending_requests: int) -> void:
	var pi := _get_playtest_instrumentor()
	if not pi or not pi.is_enabled() or not pi.has_method("production_allocation_eval"):
		return
	var chain_ids: Array = []
	for chain in selected_chains:
		if chain is ProductionChainScript:
			chain_ids.append(chain.chain_id)
	var abundance_log: Dictionary = {}
	for resource_type in abundance_ratios:
		var key: String = ResourceData.get_resource_name(resource_type) if ResourceData else str(resource_type)
		abundance_log[key] = snappedf(float(abundance_ratios[resource_type]), 0.01)
	pi.production_allocation_eval(clan_name, abundance_log, chain_ids, pending_requests)


func _log_work_request_issued(req: Dictionary) -> void:
	var pi := _get_playtest_instrumentor()
	if not pi or not pi.is_enabled() or not pi.has_method("work_request_issued"):
		return
	var building: Node = req.get("building")
	var building_type: int = building.building_type if building and building.get("building_type") != null else -1
	pi.work_request_issued(
		clan_name,
		int(req.get("id", -1)),
		str(req.get("request_type", "")),
		str(req.get("chain_id", "")),
		building_type
	)


func _log_work_request_expired(req: Dictionary) -> void:
	var pi := _get_playtest_instrumentor()
	if not pi or not pi.is_enabled() or not pi.has_method("work_request_expired"):
		return
	pi.work_request_expired(
		clan_name,
		int(req.get("id", -1)),
		str(req.get("chain_id", "")),
		str(req.get("request_type", ""))
	)


func _log_work_request_released(req: Dictionary, reason: String) -> void:
	var pi := _get_playtest_instrumentor()
	if not pi or not pi.is_enabled() or not pi.has_method("work_request_released"):
		return
	pi.work_request_released(clan_name, int(req.get("id", -1)), reason)


func _log_work_request_completed(req: Dictionary, npc_name: String) -> void:
	var pi := _get_playtest_instrumentor()
	if not pi or not pi.is_enabled() or not pi.has_method("work_request_completed"):
		return
	pi.work_request_completed(
		clan_name,
		int(req.get("id", -1)),
		str(req.get("chain_id", "")),
		str(req.get("request_type", "")),
		npc_name
	)


func log_work_request_claimed(req: Dictionary, npc: Node) -> void:
	var pi := _get_playtest_instrumentor()
	if not pi or not pi.is_enabled() or not pi.has_method("work_request_claimed"):
		return
	var npc_name: String = npc.get_npc_name() if npc and npc.has_method("get_npc_name") else "?"
	pi.work_request_claimed(
		clan_name,
		int(req.get("id", -1)),
		npc_name,
		str(req.get("chain_id", "")),
		str(req.get("request_type", ""))
	)
