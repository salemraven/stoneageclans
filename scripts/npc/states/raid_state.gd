extends "res://scripts/npc/states/base_state.gd"

# The brain forms the raiding party and decides the march.
# This state only walks the leader: form up, go to the enemy claim, work the goal, go home.

const RaidRules = preload("res://scripts/ai/raid_motive_picker.gd")
const RaidRoadAnswerScript = preload("res://scripts/ai/raid_road_answer.gd")
const ThrowHitResolver = preload("res://scripts/combat/throw_hit_resolver.gd")

enum RaidPhase { ASSEMBLING, MOVING, ENGAGING, RETREATING }

var raid_phase: RaidPhase = RaidPhase.ASSEMBLING
var land_claim: Node = null
var clan_brain: RefCounted = null
var _raid_abort_logged: bool = false

func enter() -> void:
	if not npc:
		return
	
	# Task System: Cancel current job when entering raid
	_cancel_tasks_if_active()
	
	# Find our land claim and clan brain
	_find_clan_brain()
	
	if not clan_brain:
		print("⚔️ RAID_STATE: %s cannot raid - no clan brain found" % npc.npc_name)
		if fsm:
			fsm.change_state("wander")
		return
	
	# Join the raid
	if clan_brain.has_method("npc_join_raid"):
		clan_brain.npc_join_raid(npc)
	
	# Set hostile mode for combat
	npc.set("is_hostile", true)
	
	raid_phase = RaidPhase.ASSEMBLING
	
	var npc_name_str: String = npc.get("npc_name") if npc.get("npc_name") != null else str(npc.name)
	print("⚔️ RAID_STATE: %s joined raid (phase: ASSEMBLING)" % npc_name_str)
	_raid_abort_logged = false
	npc.set_meta("chunk_sticky", true)
	var tree = npc.get_tree() if npc else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_joined"):
			pi.raid_joined(npc_name_str, RaidPhase.keys()[raid_phase])

func exit() -> void:
	_cancel_tasks_if_active()
	if npc and npc.has_meta("chunk_sticky"):
		npc.remove_meta("chunk_sticky")
	if npc and npc.has_method("set_raid_form_signal"):
		npc.set_raid_form_signal(false)
	if npc:
		npc.set("is_hostile", false)
	print("⚔️ RAID_STATE: %s left raid state (still joined=%s)" % [
		npc.npc_name if npc else "NPC",
		str(npc.get_meta("raid_joined")) if npc and npc.has_meta("raid_joined") else "false"
	])

func update(delta: float) -> void:
	if not npc:
		return
	
	# The raid leader is not a follower. A follow order must not pull him into the party.
	if _is_raid_party_leader():
		if bool(npc.get("follow_is_ordered")) or bool(npc.get("is_herded")):
			npc.set("follow_is_ordered", false)
			npc.set("is_herded", false)
			npc.set("herder", null)
			npc.set("herd_mentality_active", false)
	elif _is_following():
		if fsm:
			var nt_rf: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
			if nt_rf == "caveman" or nt_rf == "clansman":
				fsm.change_state("party")
			else:
				fsm.change_state("herd")
		return
	
	# Check if raid is still active
	if not clan_brain or not clan_brain.is_raiding():
		print("⚔️ RAID_STATE: %s - raid ended, exiting" % npc.npc_name)
		_emit_raid_abort_if_needed("raid_ended")
		if npc.has_method("set_raid_form_signal"):
			npc.set_raid_form_signal(false)
		if fsm:
			fsm.change_state("wander")
		return
	
	var raid_intent: Dictionary = clan_brain.get_raid_intent() if clan_brain.has_method("get_raid_intent") else {}
	var brain_state: int = int(raid_intent.get("state", 0))
	if brain_state == 0:
		if fsm:
			fsm.change_state("wander")
		return
	var step: int = RaidRules.march_step(brain_state, _inside_home(), _inside_enemy())
	match step:
		RaidRules.March.FORM_HOLD, RaidRules.March.FORM_WALK:
			raid_phase = RaidPhase.ASSEMBLING
			_update_assembling(delta)
		RaidRules.March.MARCH:
			raid_phase = RaidPhase.MOVING
			_update_moving(delta)
		RaidRules.March.WORK:
			raid_phase = RaidPhase.ENGAGING
			_update_engaging(delta)
		RaidRules.March.HOME:
			raid_phase = RaidPhase.RETREATING
			_update_retreating(delta)
		_:
			if npc.has_meta("raid_return_dist_mult"):
				npc.remove_meta("raid_return_dist_mult")
			if npc.has_meta("raid_return_speed_mult"):
				npc.remove_meta("raid_return_speed_mult")
	RaidRoadAnswerScript.tick(npc)

func _update_assembling(_delta: float) -> void:
	## Walk to the land claim if he is outside it. Hold still only once he is inside.
	if not land_claim or not is_instance_valid(land_claim):
		_find_clan_brain()
	var center: Vector2 = land_claim.global_position if land_claim else npc.global_position
	if _inside_home():
		if npc.steering_agent and npc.steering_agent.has_method("hold_still"):
			npc.steering_agent.hold_still()
		elif npc.steering_agent:
			npc.steering_agent.set_target_position(center)
	elif npc.steering_agent:
		if npc.steering_agent.has_method("retarget_seek"):
			npc.steering_agent.retarget_seek(center)
		else:
			npc.steering_agent.set_target_position(center)
	if npc.has_method("set_raid_form_signal"):
		var left: bool = land_claim != null and land_claim.has_meta("raid_form_left") and bool(land_claim.get_meta("raid_form_left"))
		npc.set_raid_form_signal(not left)


func _update_moving(_delta: float) -> void:
	"""Stop and throw outside the land claim, then step in, then cross the edge."""
	var target_pos: Vector2 = clan_brain.get_raid_target_position() if clan_brain.has_method("get_raid_target_position") else Vector2.ZERO
	if target_pos == Vector2.ZERO:
		_emit_raid_abort_if_needed("no_raid_target_position")
		return
	var intent: Dictionary = clan_brain.get_raid_intent() if clan_brain.has_method("get_raid_intent") else {}
	var raid_target: Node = intent.get("target") as Node if intent.get("target") is Node else null
	var enemy_clan: String = str(raid_target.get("clan_name")) if raid_target != null and raid_target.get("clan_name") != null else ""
	var defender: Node = _find_nearest_enemy(enemy_clan, npc.global_position, ThrowHitResolver.SPEAR_RANGE_PX)
	var cap: int = int(clan_brain._raid_tune("raid_approach_throws")) if clan_brain.has_method("_raid_tune") else 2
	var phase: String = str(npc.get_meta("raid_approach_phase", "close"))
	var loosed: int = int(npc.get_meta("raid_approach_loosed", 0))
	if phase == "done" or (defender == null and phase == "close"):
		_clear_approach_hold()
		if npc.steering_agent:
			npc.steering_agent.set_target_position(target_pos)
		return
	if phase == "close" and defender != null:
		npc.set_meta("raid_approach_phase", "volley")
		npc.set_meta("raid_approach_stop", npc.global_position)
		npc.set_meta("raid_approach_loosed", 0)
		npc.set_meta("raid_approach_counting", true)
		phase = "volley"
		loosed = 0
	if phase == "volley" or phase == "volley2":
		if npc.steering_agent and npc.steering_agent.has_method("hold_still"):
			npc.steering_agent.hold_still()
		if defender != null:
			RaidRoadAnswerScript.begin(npc, defender)
		if loosed >= cap:
			RaidRoadAnswerScript.end_answer(npc)
			npc.set_meta("raid_approach_loosed", 0)
			if phase == "volley":
				npc.set_meta("raid_approach_phase", "step")
			else:
				npc.set_meta("raid_approach_phase", "done")
				_clear_approach_hold()
		return
	if phase == "step":
		var edge: Vector2 = _claim_edge_toward(raid_target, npc.global_position)
		var stop: Vector2 = npc.get_meta("raid_approach_stop", npc.global_position) as Vector2
		var mid: Vector2 = RaidRules.approach_step_point(stop, edge)
		if npc.steering_agent:
			npc.steering_agent.set_target_position(mid)
		if npc.global_position.distance_to(mid) <= 36.0:
			npc.set_meta("raid_approach_phase", "volley2")
			npc.set_meta("raid_approach_loosed", 0)
			npc.set_meta("raid_approach_counting", true)
		return
	if npc.steering_agent:
		npc.steering_agent.set_target_position(target_pos)


func _clear_approach_hold() -> void:
	if npc == null:
		return
	npc.set_meta("raid_approach_counting", false)


func _claim_edge_toward(claim: Node, from_pos: Vector2) -> Vector2:
	if claim == null or not is_instance_valid(claim) or not (claim is Node2D):
		return from_pos
	var center: Vector2 = (claim as Node2D).global_position
	var radius: float = _claim_radius(claim)
	var away: Vector2 = from_pos - center
	if away.length_squared() < 1.0:
		away = Vector2.RIGHT * radius
	else:
		away = away.normalized() * radius
	return center + away


func _claim_radius(claim: Node) -> float:
	if claim != null and "radius" in claim:
		return float(claim.radius)
	return 400.0


func _inside_home() -> bool:
	if npc == null or land_claim == null or not is_instance_valid(land_claim):
		return false
	return npc.global_position.distance_to(land_claim.global_position) <= _claim_radius(land_claim)


func _inside_enemy() -> bool:
	if npc == null or clan_brain == null or not clan_brain.has_method("get_raid_intent"):
		return false
	var raid_target: Variant = clan_brain.get_raid_intent().get("target")
	if raid_target == null or not is_instance_valid(raid_target):
		return false
	return npc.global_position.distance_to(raid_target.global_position) <= _claim_radius(raid_target)


func _update_engaging(_delta: float) -> void:
	"""Work the raid goal at the camp. Nearby defenders interrupt; do not wipe the camp."""
	var raid_target = clan_brain.raid_intent.get("target") if clan_brain else null
	if not raid_target or not is_instance_valid(raid_target):
		_emit_raid_abort_if_needed("raid_target_invalid")
		return

	var intent: Dictionary = clan_brain.get_raid_intent() if clan_brain.has_method("get_raid_intent") else {}
	var goal: String = str(intent.get("goal", ""))
	var enemy_clan: String = raid_target.get("clan_name") if "clan_name" in raid_target else ""

	var interrupt_radius: float = 200.0
	if clan_brain.has_method("_raid_tune"):
		interrupt_radius = float(clan_brain._raid_tune("raid_defender_interrupt_radius"))
	elif ClanBrainTuningConfig:
		interrupt_radius = float(ClanBrainTuningConfig.raid_defender_interrupt_radius)

	# A spear on the march does not give up the hut, and it does not walk him onto the thrower.
	if bool(npc.get_meta("raid_road_answer", false)):
		_steer_work_goal(raid_target, intent)
		return

	# Only a man who is attacking the party. A man standing on the edge is not the fight.
	var attacker: Node = _defender_attacking_party(enemy_clan)
	if attacker != null and RaidRules.defender_is_attacking(true):
		RaidRoadAnswerScript.begin(npc, attacker)
		if npc.steering_agent and npc.steering_agent.has_method("hold_still"):
			npc.steering_agent.hold_still()
		return

	var building_target: Variant = intent.get("building_target")
	if building_target != null and is_instance_valid(building_target):
		if goal == "take_women" or goal == "take_animals":
			npc.set("combat_target", building_target)
			npc.set("agro_meter", 100.0)
			return

	if goal == "weaken":
		var hunt: Node = _find_nearest_enemy(enemy_clan, npc.global_position, interrupt_radius * 1.5)
		if hunt:
			npc.set("combat_target", hunt)
			npc.set("agro_meter", 100.0)
			return

	if goal == "food":
		if npc.steering_agent:
			npc.steering_agent.set_target_position(raid_target.global_position)
		return

	var target_pos: Vector2 = raid_target.global_position
	if npc.steering_agent:
		npc.steering_agent.set_target_position(target_pos)


func _steer_work_goal(raid_target: Node, intent: Dictionary) -> void:
	var pos: Vector2 = raid_target.global_position
	var building: Variant = intent.get("building_target")
	if building is Node2D and is_instance_valid(building):
		pos = (building as Node2D).global_position
	if npc.steering_agent:
		npc.steering_agent.set_target_position(pos)


func _update_retreating(_delta: float) -> void:
	## Walk home. Already standing inside the land claim is not the end. The brain ends the raid.
	if not land_claim or not is_instance_valid(land_claim):
		_find_clan_brain()
	if not land_claim or not is_instance_valid(land_claim):
		return
	var home_pos: Vector2 = land_claim.global_position
	if _inside_home():
		if npc.steering_agent and npc.steering_agent.has_method("hold_still"):
			npc.steering_agent.hold_still()
		elif npc.steering_agent:
			npc.steering_agent.set_target_position(home_pos)
	elif npc.steering_agent:
		npc.steering_agent.set_target_position(home_pos)
	_apply_return_pace()


func _apply_return_pace() -> void:
	if npc == null or clan_brain == null or not clan_brain.has_method("get_raid_intent"):
		return
	var intent: Dictionary = clan_brain.get_raid_intent()
	var goal: String = str(intent.get("goal", ""))
	var reason: String = str(intent.get("retreat_reason", ""))
	var carrying: bool = reason == "prize_in_hand" or (reason == "goal_done" and goal == RaidRules.GOAL_FOOD)
	var kills: bool = goal == RaidRules.GOAL_WEAKEN
	var failed_empty: bool = (reason == "goal_failed" or reason == "morale") and reason != "prize_in_hand"
	var dist_mult: float = 1.0
	var speed_mult: float = 1.0
	if clan_brain.has_method("_raid_tune"):
		dist_mult = float(clan_brain._raid_tune("raid_return_dist_mult"))
		speed_mult = float(clan_brain._raid_tune("raid_return_speed_mult"))
	npc.set_meta("raid_return_dist_mult", dist_mult)
	if RaidRules.return_is_slow(carrying, kills, failed_empty):
		npc.set_meta("raid_return_speed_mult", speed_mult)
	else:
		npc.set_meta("raid_return_speed_mult", 1.0)


func _defender_attacking_party(enemy_clan: String) -> Node:
	if enemy_clan == "" or npc == null:
		return null
	var tree: SceneTree = npc.get_tree()
	if tree == null:
		return null
	for other in tree.get_nodes_in_group("npcs"):
		if not is_instance_valid(other) or other == npc:
			continue
		if other.has_method("is_dead") and other.is_dead():
			continue
		var other_clan: String = other.get_clan_name() if other.has_method("get_clan_name") else str(other.get("clan_name"))
		if other_clan != enemy_clan:
			continue
		var kind: String = str(other.get("npc_type")) if other.get("npc_type") != null else ""
		if kind != "caveman" and kind != "clansman":
			continue
		var ct: Variant = other.get("combat_target")
		if not (ct is Node) or not is_instance_valid(ct):
			continue
		if ct == npc or _is_party_follower(ct as Node):
			var fsm: Node = other.get("fsm") as Node
			if fsm and fsm.has_method("get_current_state_name") and str(fsm.get_current_state_name()) == "flee_combat":
				continue
			return other
	return null


func _is_party_follower(body: Node) -> bool:
	if body == null or land_claim == null or not land_claim.has_meta("raid_party_followers"):
		return false
	var followers: Array = land_claim.get_meta("raid_party_followers") as Array
	return followers.has(body)


func _is_raid_party_leader() -> bool:
	if npc == null:
		return false
	if land_claim == null or not is_instance_valid(land_claim):
		_find_clan_brain()
	if land_claim == null or not land_claim.has_meta("raid_party_leader"):
		return false
	return land_claim.get_meta("raid_party_leader") == npc

func _raider_clan_name() -> String:
	if npc and npc.has_method("get_clan_name"):
		var cn: Variant = npc.get_clan_name()
		if cn != null:
			return str(cn)
	return ""

func _emit_raid_abort_if_needed(reason: String) -> void:
	if _raid_abort_logged or not npc:
		return
	_raid_abort_logged = true
	var cn: String = _raider_clan_name()
	var tree = npc.get_tree() if npc else null
	if tree:
		var pi = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("raid_aborted"):
			pi.raid_aborted(cn, reason)

func _find_nearest_enemy(enemy_clan: String, center: Vector2, search_radius: float) -> Node:
	"""Find the nearest enemy NPC of the specified clan."""
	if enemy_clan == "":
		return null
	
	var nearest: Node = null
	var nearest_dist: float = INF
	
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	for other in all_npcs:
		if not is_instance_valid(other):
			continue
		if other == npc:
			continue
		if other.has_method("is_dead") and other.is_dead():
			continue
		
		# Check clan
		var other_clan: String = ""
		if other.has_method("get_clan_name"):
			other_clan = other.get_clan_name()
		else:
			var clan_prop = other.get("clan_name")
			other_clan = clan_prop as String if clan_prop != null else ""
		
		if other_clan != enemy_clan:
			continue
		
		# Check type (only fight cavemen/clansmen)
		var other_type: String = other.get("npc_type") if "npc_type" in other else ""
		if other_type != "caveman" and other_type != "clansman":
			continue
		
		# Check distance to search center
		var dist_to_center: float = other.global_position.distance_to(center)
		if dist_to_center > search_radius:
			continue
		
		var dist: float = npc.global_position.distance_to(other.global_position)
		if dist < nearest_dist:
			nearest_dist = dist
			nearest = other
	
	return nearest

func _find_clan_brain() -> void:
	"""Find the clan brain for this NPC's clan."""
	land_claim = null
	clan_brain = null
	var claim = npc.get_my_land_claim() if npc and npc.has_method("get_my_land_claim") else null
	if not claim or not is_instance_valid(claim):
		return
	land_claim = claim
	if claim.has_method("get_clan_brain"):
		clan_brain = claim.get_clan_brain()
	elif "clan_brain" in claim:
		clan_brain = claim.clan_brain

func can_enter() -> bool:
	if not npc or not is_instance_valid(npc):
		return false
	if npc.has_meta("raid_joined") and npc.get_meta("raid_joined") == true:
		_find_clan_brain()
		if clan_brain and clan_brain.is_raiding():
			if land_claim and land_claim.has_meta("raid_party_leader"):
				var rl: Variant = land_claim.get_meta("raid_party_leader")
				if rl == npc:
					return true
	# Agro combat test leaders are driven by main — must not join ClanBrain raid
	if npc.has_meta("agro_combat_test_leader"):
		return false
	# Only cavemen and clansmen can raid
	var tp: String = npc.get("npc_type") if npc else ""
	if tp != "caveman" and tp != "clansman":
		return false
	
	# Only the designated raid party leader uses raid state (followers stay in party).
	_find_clan_brain()
	if land_claim and land_claim.has_meta("raid_party_leader"):
		var rl: Variant = land_claim.get_meta("raid_party_leader")
		if rl != npc:
			return false
	
	# Don't raid while ordered to follow
	if npc.get("follow_is_ordered"):
		return false
	
	# Don't raid if defending (defenders stay home)
	var defend_target = npc.get("defend_target")
	if defend_target and is_instance_valid(defend_target):
		return false
	
	# Find clan brain and check if raid is active
	_find_clan_brain()
	
	if not clan_brain:
		return false
	
	# Check if raid is active and we should join
	if not clan_brain.is_raiding():
		return false
	
	if clan_brain.has_method("should_npc_raid") and not clan_brain.should_npc_raid(npc):
		return false
	
	return true

func get_priority() -> float:
	# Raid priority: 8.5
	# Below combat (9.0) - combat takes over when fighting
	# Above defend (8.0) - raids override normal defense
	if NPCConfig:
		return NPCConfig.priority_raid
	return 8.5

func get_data() -> Dictionary:
	return {
		"raid_phase": RaidPhase.keys()[raid_phase],
		"has_clan_brain": clan_brain != null
	}
