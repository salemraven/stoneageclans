extends "res://scripts/npc/states/base_state.gd"

const CorpseJobs = preload("res://scripts/systems/corpse_job_service.gd")
const CorpseHarvestScript = preload("res://scripts/systems/corpse_harvest.gd")
const _TerritoryJobService = preload("res://scripts/systems/territory_job_service.gd")

# SIMPLIFIED GATHER STATE - Clean flow: Gather → Check → Exit if needed → Repeat
# Flow: Find target → Move to target → Gather → Check inventory → Exit if 80%+ full → Repeat
# Deposit handled by wander state (movement) + auto-deposit (actual deposit)

# Phase 6: Job-only - no legacy fallback. Land claim assigns jobs via generate_gather_job.

var gather_target: Node2D = null  # Kept for get_data(); always null in job-only
var _last_target_search_time: float = -999.0  # Throttle: avoid per-frame scans
var _no_job_retry_time: float = -999.0  # Block can_enter for 3s after job+target both fail (prevents spam)
## After land_claim.generate_gather_job() returns null, wait before trying again (reduces WORK_GATHER_NO_RESOURCE spam + CPU).
var _no_gather_job_backoff_until: float = -999.0
const SEARCH_THROTTLE: float = 0.5  # Min seconds between job pull attempts
const NO_JOB_RETRY_SEC: float = 3.0
const NO_GATHER_JOB_BACKOFF_SEC: float = 4.0

# State completion: done when inventory at threshold (need to deposit)
func is_complete() -> bool:
	return _get_used_slots() >= _get_inventory_threshold()

# When to go deposit: config % of capacity (default 40%)
func _get_inventory_threshold() -> int:
	if not npc or not npc.inventory:
		return 3  # Default fallback
	var max_slots: int = npc.inventory.slot_count
	var pct: float = NPCConfig.gather_deposit_threshold if NPCConfig else 0.4
	return max(3, int(ceil(max_slots * pct)))

func enter() -> void:
	gather_target = null
	_last_target_search_time = Time.get_ticks_msec() / 1000.0  # Allow immediate job pull
	if npc:
		var nt_g: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
		var in_hunt: bool = npc.has_meta("hunt_joined") and npc.get_meta("hunt_joined") == true
		if (nt_g == "caveman" or nt_g == "clansman") and not in_hunt and npc.has_method("equip_work_weapon_club"):
			npc.equip_work_weapon_club()
	if is_complete():
		if fsm and fsm.has_method("change_state"):
			fsm.change_state("wander")
		return
	if _try_pull_gather_job():
		return
	_no_job_retry_time = Time.get_ticks_msec() / 1000.0 + NO_JOB_RETRY_SEC
	if fsm and fsm.has_method("force_evaluation"):
		fsm.force_evaluation()

func exit() -> void:
	_cancel_tasks_if_active()
	if npc:
		npc.set("is_gathering", false)
		if npc.progress_display:
			npc.progress_display.stop_collection(true)
	gather_target = null

func update(_delta: float) -> void:
	if not npc:
		return
	
	# Dead NPCs can't gather
	if npc.is_dead():
		return
	
	# CRITICAL: Exit immediately if defending or in combat - these take priority
	if _is_defending():
		# Defending - exit gather state
		if fsm:
			fsm.change_state("defend")
		return
	
	if _is_in_combat():
		# In combat - exit gather state
		if fsm:
			fsm.change_state("combat")
		return
	
	if _is_following() and not _hunt_body_is_the_job():
		if fsm:
			var nt_gf: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
			if nt_gf == "caveman" or nt_gf == "clansman":
				fsm.change_state("party")
			else:
				fsm.change_state("herd")
		return
	
	# No task runner still gets a destination. Standing is not a gather result.
	if not npc.task_runner or not npc.task_runner.has_method("has_job"):
		_assign_next_job()
		return
	if not npc.task_runner.has_job():
		if npc.get("is_gathering") == true or (npc.progress_display and npc.progress_display.is_collecting()):
			npc.set("is_gathering", false)
			if npc.progress_display:
				npc.progress_display.stop_collection(false)
		if is_complete():
			if fsm and fsm.has_method("change_state"):
				fsm.change_state("wander")
			return
		_assign_next_job()
		return

func can_enter() -> bool:
	# Dead NPCs can't gather
	if npc and npc.is_dead():
		return false
	# Wild NPCs don't gather - they only wander and can be herded
	if not npc:
		return false
	
	# CRITICAL: When clan has 0 women, caveman MUST get one - no gathering allowed
	var claim = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
	if claim:
		var bf: int = claim.get_meta("breeding_females", -1)
		if bf == 0:
			return false
	
	# CRITICAL: Cannot gather while defending - defend takes priority
	if _is_defending():
		return false  # Defending - cannot gather
	
	# CRITICAL: Cannot gather while in combat - combat takes priority
	if _is_in_combat():
		return false  # In combat - cannot gather
	# The deer is still up. Berries do not pull a hunter off it. The body is a gather job once it is dead.
	if bool(npc.get_meta("hunt_joined", false)):
		var hunt_claim: Node = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
		var hunt_brain: Variant = hunt_claim.get_clan_brain() if hunt_claim and hunt_claim.has_method("get_clan_brain") else null
		if hunt_brain and hunt_brain.has_method("hunt_live_prey") and hunt_brain.hunt_live_prey() != null:
			return false
	
	# The body is the job. Follow does not keep a hunting-party man off it.
	var body_job: bool = _hunt_body_is_the_job()
	# CRITICAL: Cannot gather while following - following takes priority
	if _is_following() and not body_job:
		return false  # Following - cannot gather
	# Led cavefolk (raid/hunt party, etc.) should not chop while herded — party/hunt states take over.
	var nt_led: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
	if not body_job and (nt_led == "caveman" or nt_led == "clansman") and npc.get("is_herded") == true:
		return false
	# Agro combat test leaders are driven by main — must not stop to gather
	if npc.has_meta("agro_combat_test_leader"):
		return false
	var npc_name = npc.get("npc_name") if npc else "unknown"
	var npc_type = npc.get("npc_type") if npc else ""
	var is_clansman = (npc_type == "clansman")
	
	# LOG CLANSMEN GATHER EVALUATION START (DEBUG level to reduce spam)
	if is_clansman:
		UnifiedLogger.log_npc("🧑 CLANSMAN GATHER EVAL START: %s checking can_enter()" % npc_name, {
			"npc": npc_name, "state": "gather", "eval_type": "can_enter_start"
		}, UnifiedLogger.Level.DEBUG)
	
	# Disable gather for wild NPCs (they should only wander)
	if npc.is_wild():
		if is_clansman:
			UnifiedLogger.log_npc("🧑 CLANSMAN GATHER: %s cannot enter gather (is_wild)" % npc_name, {
				"npc": npc_name, "state": "gather", "can_enter": false, "reason": "is_wild", "npc_type": npc_type
			}, UnifiedLogger.Level.DEBUG)
		return false
	
	# Block gather for cavemen/clansmen without land claim (no job source - jobs come from claim's ResourceIndex)
	if npc_type == "caveman" or npc_type == "clansman":
		var clan: String = npc.get_clan_name() if npc else ""
		if clan == "":
			if is_clansman:
				UnifiedLogger.log_npc("🧑 CLANSMAN GATHER: %s cannot enter gather (no clan/claim)" % npc_name, {
					"npc": npc_name, "state": "gather", "can_enter": false, "reason": "no_clan"
				}, UnifiedLogger.Level.DEBUG)
			return false
	
	# Babies can only wander, not gather
	if npc_type == "baby":
		return false
	
	# Phase 5c: Block re-entry for 3s after job+target both failed (prevents spam)
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _no_job_retry_time:
		return false
	
	# CRITICAL FIX: Check inventory BEFORE entering - prevent immediate exit
	# If inventory is already at threshold (80% of max slots), don't enter gather state
	# This prevents the "immediate exit" bug where gather state enters then exits on first update()
	var used_slots: int = _get_used_slots()
	var max_slots: int = npc.inventory.slot_count if npc.inventory else 10
	var threshold: int = _get_inventory_threshold()
	if used_slots >= threshold:
		if is_clansman:
			UnifiedLogger.log_npc("🧑 CLANSMAN GATHER: %s cannot enter gather (inventory_full: %d/%d >= %d)" % [
				npc_name, used_slots, max_slots, threshold
			], {
				"npc": npc_name, "state": "gather", "can_enter": false, "reason": "inventory_full",
				"used_slots": used_slots, "max_slots": max_slots, "threshold": threshold
			}, UnifiedLogger.Level.DEBUG)
		return false  # Inventory full - can't gather, need to deposit first
	
	# Enable gather for cavemen and clansmen (clan NPCs)
	# Cavemen/clansmen can gather when there are no wild NPCs nearby to herd
	# Herd_wildnpc has higher priority (10.6) than gather (3.0), so herding takes precedence
	if is_clansman:
		var clan_name = npc.get_clan_name() if npc else ""
		UnifiedLogger.log_npc("🧑 CLANSMAN GATHER: %s CAN enter gather (inventory: %d/%d, threshold: %d, clan: %s)" % [
			npc_name, used_slots, max_slots, threshold, clan_name
		], {
			"npc": npc_name, "state": "gather", "can_enter": true, "used_slots": used_slots, "max_slots": max_slots, "clan": clan_name
		}, UnifiedLogger.Level.DEBUG)
	return true

func get_priority() -> float:
	var p_low: float = 1.0
	var p_full: float = 5.0
	if NPCConfig:
		p_low = NPCConfig.priority_gather_no_clan
		p_full = NPCConfig.priority_gather_inventory_full
	if not npc:
		return p_low
	
	# Only for cavemen and clansmen
	var npc_type = npc.get("npc_type")
	var is_clansman = (npc_type == "clansman")
	if npc_type != "caveman" and npc_type != "clansman":
		return p_low
	
	var clan_name: String = npc.get_clan_name() if npc else ""
	if clan_name == "":
		var npc_name = npc.get("npc_name") if npc else "unknown"
		if is_clansman:
			UnifiedLogger.log_npc("🧑 CLANSMAN GATHER PRIORITY: %s priority=%s (no_clan)" % [npc_name, p_low], {
				"npc": npc_name, "state": "gather", "priority": str(p_low), "reason": "no_clan"
			}, UnifiedLogger.Level.DEBUG)
		return p_low
	
	# SIMPLIFIED: Lower priority if inventory full (need to deposit)
	var used_slots: int = _get_used_slots()
	var threshold: int = _get_inventory_threshold()
	if used_slots >= threshold:
		return p_full
	
	# Config-driven; productivity mode boosts so gather beats herd-search
	var priority: float = 4.0
	if NPCConfig:
		var config_priority = NPCConfig.get("priority_gather_other")
		if config_priority != null:
			priority = config_priority as float
		if "caveman_productivity_test" in NPCConfig and (NPCConfig.caveman_productivity_test as float) >= 1.0:
			priority = NPCConfig.priority_gather_productivity
	# Starving clan: gather beats far-target herd search (workforce_mode from ClanBrain).
	if npc.has_method("get_my_land_claim"):
		var claim: Node = npc.get_my_land_claim()
		if claim:
			var starving: bool = str(claim.get_meta("workforce_mode", "")) == "STARVING"
			if starving or claim.get_meta("food_buffer_critical", false):
				var boost: float = 0.4
				if ClanBrainTuningConfig:
					boost = float(ClanBrainTuningConfig.starving_gather_priority_boost)
				var food_pri: float = NPCConfig.priority_gather_productivity if NPCConfig else 5.8
				priority = maxf(priority, food_pri + boost)
	return priority

# Helper functions

# Get used inventory slots (used in multiple places)
func _hunt_is_looting() -> bool:
	if npc == null or not bool(npc.get_meta("hunt_joined", false)):
		return false
	var claim: Node = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
	if claim == null:
		return false
	var brain: Variant = claim.get_clan_brain() if claim.has_method("get_clan_brain") else null
	return brain != null and brain.has_method("is_hunt_looting") and bool(brain.is_hunt_looting())


func _hunt_body_is_the_job() -> bool:
	if npc == null or not bool(npc.get_meta("hunt_joined", false)):
		return false
	var claim: Node = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
	if claim == null:
		return false
	var brain: Variant = claim.get_clan_brain() if claim.has_method("get_clan_brain") else null
	if brain and brain.has_method("hunt_live_prey") and brain.hunt_live_prey() != null:
		return false
	return CorpseJobs.is_site_active(claim)


func _get_used_slots() -> int:
	if not npc or not npc.inventory:
		return 0
	if npc.inventory.has_method("get_used_slots"):
		return npc.inventory.get_used_slots()
	# Fallback: count manually
	var count: int = 0
	for i in range(npc.inventory.slot_count):
		var slot = npc.inventory.slots[i]
		if slot != null and slot is Dictionary:
			var slot_count: int = slot.get("count", 0) as int
			if slot_count > 0:
				count += 1
	return count

# Try to pull gather job from land claim
func _try_pull_gather_job() -> bool:
	"""Try to pull a gather job from land claim. Returns true if job was pulled."""
	if not npc:
		return false
	if is_complete():
		return false
	
	if npc.task_runner and npc.task_runner.has_method("has_job") and npc.task_runner.has_job():
		return false
	if npc.has_method("should_abort_work") and npc.should_abort_work():
		return false
	
	var land_claim: Node = npc.get_my_land_claim()
	if not land_claim:
		return false  # No land claim found

	# Hunt / agro corpse jobs — only when the claim is safe; closest allowed body.
	CorpseHarvestScript.try_refresh_safe_site(land_claim, "agro")
	if CorpseJobs.is_site_active(land_claim):
		if CorpseJobs.try_assign_job(land_claim, npc):
			UnifiedLogger.log_npc("CORPSE_JOB: %s pulled butcher job from hunt corpse site" % npc.npc_name, {
				"npc": npc.npc_name,
				"event": "corpse_job_pulled"
			}, UnifiedLogger.Level.INFO)
			_no_gather_job_backoff_until = -999.0
			return true
		# The hunting party stays on the body. Berries do not take a man off it.
		if bool(npc.get_meta("hunt_joined", false)):
			return true
	# The body is not open yet this frame. Do not pick mushrooms while the hunt is already looting.
	if _hunt_is_looting():
		return true
	
	var assignment: Dictionary = _TerritoryJobService.next_job(land_claim, npc)
	_TerritoryJobService.apply_assignment(npc, assignment)
	var kind: String = str(assignment.get("kind", "none"))
	if kind == "gather":
		UnifiedLogger.log_npc("GATHER_JOB: %s pulled gather job from land claim" % npc.npc_name, {
			"npc": npc.npc_name,
			"task": "gather_job_pulled",
			"clan": npc.get_clan_name()
		})
	return kind != "" and kind != "none"


func _assign_next_job() -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	if now - _last_target_search_time < SEARCH_THROTTLE:
		_hold_next_job_steer()
		return
	_last_target_search_time = now
	if not npc:
		return
	var claim: Node2D = npc.get_my_land_claim() as Node2D if npc.has_method("get_my_land_claim") else null
	if claim == null:
		_hold_next_job_steer()
		return
	if CorpseJobs.is_site_active(claim):
		if CorpseJobs.try_assign_job(claim, npc):
			return
		if bool(npc.get_meta("hunt_joined", false)):
			return
	if _hunt_is_looting():
		return
	var assignment: Dictionary = _TerritoryJobService.next_job(claim, npc)
	_TerritoryJobService.apply_assignment(npc, assignment)


func _hold_next_job_steer() -> void:
	if not npc:
		return
	var kind: String = str(npc.get_meta("next_job_kind", ""))
	if kind != "chunk" and kind != "deliver":
		return
	var pos: Variant = npc.get_meta("next_job_pos", null)
	if pos is Vector2 and npc.steering_agent and npc.steering_agent.has_method("set_arrive_target"):
		npc.steering_agent.set_arrive_target(pos)

func get_data() -> Dictionary:
	var data: Dictionary = {"has_target": false}
	if npc and npc.task_runner and npc.task_runner.has_job() and npc.task_runner.current_job and "resource_node" in npc.task_runner.current_job:
		var res = npc.task_runner.current_job.resource_node
		if res and is_instance_valid(res):
			data["has_target"] = true
			var resource_type = res.get("resource_type")
			if resource_type != null:
				data["target"] = ResourceData.get_resource_name(resource_type)
			if npc:
				data["distance"] = npc.global_position.distance_to(res.global_position)
	return data
