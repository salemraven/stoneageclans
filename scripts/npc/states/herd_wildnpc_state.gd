extends "res://scripts/npc/states/base_state.gd"

# Preload PerceptionArea for herdable detection (AOP Phase 2)
const PerceptionArea = preload("res://scripts/npc/components/perception_area.gd")
const TrackingQueryScript = preload("res://scripts/systems/tracking_query.gd")
const RaidRules = preload("res://scripts/ai/raid_motive_picker.gd")

# Herd Wild NPC State - Target-less, animal-authoritative
# Cavemen/clansmen search for herdables. Animals attach via HerdInfluenceArea.
# If herded_count > 0: lead to claim. Else: ray/cone search (walk straight-ish lines from claim).
# No target_woman - herded_count is source of truth.

var no_target_time: float = 0.0  # Time with no animals attached (searching)
var max_no_target_time: float = 7.0  # Base; exit after 2x this (14s) with no attaches
var search_angle: float = 0.0  # Ray direction (radians)
var search_distance: float = 0.0  # Distance along current ray
var search_center: Vector2 = Vector2.ZERO

var last_exit_time: float = 0.0
var search_start_time: float = 0.0  # When we entered herd_wildnpc (for min search duration)
var _wife_seek_log_at: float = 0.0
var _track_hold: Node2D = null
var _track_repick_at: float = 0.0
var _track_repick_wait: float = -1.0
const DELIVERY_COOLDOWN_SEC: float = 28.0

func _get_delivery_cooldown_sec() -> float:
	if NPCConfig and "herd_delivery_cooldown_sec" in NPCConfig:
		return NPCConfig.herd_delivery_cooldown_sec as float
	return DELIVERY_COOLDOWN_SEC


const LEAD_WHEN_WITHIN: float = 120.0
const WAIT_BEYOND: float = 150.0
const STUCK_SEC: float = 8.0
const STUCK_PROGRESS_PX: float = 12.0


func _farthest_follower() -> Node2D:
	var farthest: Node2D = null
	var farthest_dist := 0.0
	if not npc or not HerdManager:
		return null
	for follower in HerdManager.get_herd(npc):
		if not is_instance_valid(follower):
			continue
		var dist: float = npc.global_position.distance_to(follower.global_position)
		if dist > farthest_dist:
			farthest = follower
			farthest_dist = dist
	return farthest


func _follower_is_living(follower: Node) -> bool:
	if follower == null or not is_instance_valid(follower):
		return false
	if follower.has_method("is_dead") and bool(follower.call("is_dead")):
		return false
	if follower.has_meta("is_corpse") and bool(follower.get_meta("is_corpse")):
		return false
	return true


func _claim_radius(claim: Node) -> float:
	var radius := 400.0
	if claim.get("radius") != null:
		radius = float(claim.get("radius"))
	return radius


func _drop_living_followers() -> void:
	if not HerdManager:
		return
	for follower in HerdManager.get_herd(npc):
		if _follower_is_living(follower) and follower.has_method("_clear_herd"):
			follower._clear_herd("claim_gone")


func _drop_dead_followers() -> void:
	if not HerdManager:
		return
	for follower in HerdManager.get_herd(npc):
		if follower == null or not is_instance_valid(follower):
			continue
		if _follower_is_living(follower):
			continue
		if follower.has_method("_clear_herd"):
			follower._clear_herd("dead_follower")


func _living_followers_outside(claim: Node) -> int:
	if not HerdManager or claim == null:
		return 0
	var reach := _claim_radius(claim)
	var outside := 0
	for follower in HerdManager.get_herd(npc):
		if not _follower_is_living(follower) or not (follower is Node2D):
			continue
		if (follower as Node2D).global_position.distance_to(claim.global_position) > reach:
			outside += 1
	return outside


## Inside the claim, the animal joins before the herder lets go.
## Anyone still outside, or still without a clan, keeps the lead.
func _settle_followers_inside(claim: Node) -> int:
	if not HerdManager or claim == null:
		return 0
	var reach := _claim_radius(claim)
	var pending := 0
	for follower in HerdManager.get_herd(npc):
		if not _follower_is_living(follower) or not (follower is Node2D):
			continue
		var body := follower as Node2D
		if body.global_position.distance_to(claim.global_position) > reach:
			pending += 1
			continue
		var clan := ""
		if follower.get("clan_name") != null:
			clan = str(follower.get("clan_name")).strip_edges()
		if clan == "" and follower.has_method("_try_join_clan_from_claim"):
			follower._try_join_clan_from_claim()
			if follower.get("clan_name") != null:
				clan = str(follower.get("clan_name")).strip_edges()
		if clan == "":
			pending += 1
	return pending


func _drop_stuck_follower(claim: Node, now: float) -> void:
	if not HerdManager:
		return
	var reach := _claim_radius(claim)
	var farthest: Node2D = null
	var farthest_gap := 0.0
	for follower in HerdManager.get_herd(npc):
		if not _follower_is_living(follower) or not (follower is Node2D):
			continue
		var gap: float = (follower as Node2D).global_position.distance_to(claim.global_position) - reach
		if gap <= 0.0:
			continue
		if gap > farthest_gap:
			farthest = follower as Node2D
			farthest_gap = gap
	if farthest == null:
		npc.remove_meta("herd_stuck_id")
		npc.remove_meta("herd_stuck_gap")
		npc.remove_meta("herd_stuck_since")
		return
	var stuck_id := int(npc.get_meta("herd_stuck_id", 0))
	var since := float(npc.get_meta("herd_stuck_since", now))
	var last_gap := float(npc.get_meta("herd_stuck_gap", farthest_gap))
	if stuck_id != farthest.get_instance_id() or farthest_gap < last_gap - STUCK_PROGRESS_PX:
		npc.set_meta("herd_stuck_id", farthest.get_instance_id())
		npc.set_meta("herd_stuck_gap", farthest_gap)
		npc.set_meta("herd_stuck_since", now)
		return
	if now - since < STUCK_SEC:
		return
	if farthest.has_method("_clear_herd"):
		farthest._clear_herd("stuck_outside")
	npc.remove_meta("herd_stuck_id")
	npc.remove_meta("herd_stuck_gap")
	npc.remove_meta("herd_stuck_since")


func _followers_ready_to_lead() -> bool:
	if not npc or not HerdManager:
		return true
	var was_leading := bool(npc.get_meta("herd_leading_home", false))
	var limit := WAIT_BEYOND if was_leading else LEAD_WHEN_WITHIN
	for follower in HerdManager.get_herd(npc):
		if not is_instance_valid(follower):
			continue
		if npc.global_position.distance_to(follower.global_position) > limit:
			return false
	return true


func _get_reentry_cooldown_sec() -> float:
	if NPCConfig and "herd_wildnpc_reentry_cooldown_sec" in NPCConfig:
		return NPCConfig.herd_wildnpc_reentry_cooldown_sec as float
	return 1.5

func enter() -> void:
	if not npc:
		return
	var npc_type_str: String = npc.get("npc_type") if npc else ""
	if npc_type_str != "caveman" and npc_type_str != "clansman":
		return
	var current_time: float = Time.get_ticks_msec() / 1000.0
	search_start_time = current_time
	if npc:
		npc.set_meta("entry_time", current_time)
	if NPCConfig:
		if "herd_max_no_target_time" in NPCConfig:
			max_no_target_time = NPCConfig.herd_max_no_target_time as float
	no_target_time = current_time
	_track_hold = null
	_track_repick_at = 0.0
	_track_repick_wait = -1.0
	if npc:
		npc.remove_meta("herd_stuck_id")
		npc.remove_meta("herd_stuck_gap")
		npc.remove_meta("herd_stuck_since")
	var land_claim = _get_land_claim(npc.get_clan_name() if npc else "")
	if land_claim:
		search_center = land_claim.global_position
		var claim_radius_prop = land_claim.get("radius")
		var claim_radius: float = claim_radius_prop as float if claim_radius_prop != null else 400.0
		search_distance = claim_radius  # Start just outside claim
	else:
		search_center = npc.global_position if npc else Vector2.ZERO
		search_distance = 100.0
	search_angle = _npc_rngf() * TAU  # Random first ray direction
	var herded_count: int = npc.herded_count if "herded_count" in npc else 0
	UnifiedLogger.log_npc("Action started: herd_wildnpc (target-less, herded_count=%d)" % herded_count, {
		"npc": npc.npc_name,
		"action": "herd_wildnpc",
		"herded_count": herded_count
	})
	if npc:
		var pi = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.is_enabled():
			pi.herd_wildnpc_enter(npc.npc_name, herded_count)
	# Lead to claim immediately when we have herd (no waiting for first update)
	if herded_count > 0 and land_claim and npc.steering_agent:
		var mult: float = NPCConfig.herd_leader_speed_multiplier if NPCConfig and "herd_leader_speed_multiplier" in NPCConfig else 0.97
		npc.steering_agent.set_speed_multiplier(mult)
		npc.steering_agent.set_target_position_immediate(land_claim.global_position)

func exit() -> void:
	_track_hold = null
	_cancel_tasks_if_active()
	var current_time: float = Time.get_ticks_msec() / 1000.0
	last_exit_time = current_time
	if npc:
		npc.set_meta("herd_wildnpc_last_exit_time", current_time)
	if npc:
		var clan_name_val: String = npc.get_clan_name() if npc.has_method("get_clan_name") else ""
		if clan_name_val != "":
			var land_claims = npc.get_tree().get_nodes_in_group("land_claims")
			for claim in land_claims:
				if not is_instance_valid(claim):
					continue
				var claim_clan: String = claim.get("clan_name") if "clan_name" in claim else ""
				if claim_clan == clan_name_val:
					claim.remove_searcher(npc)
					break
	# Detach any animals that are still following this NPC so they don't chase a rallied clansman
	if npc and is_instance_valid(npc):
		for animal in npc.get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(animal):
				continue
			if animal.get("herder") == npc and animal.get("is_herded") == true:
				# A raid prize keeps following. Leaving this state must not drop her.
				if bool(animal.get_meta("raid_capture_taken", false)):
					continue
				var hc_a = animal.get_node_or_null("HerdableComponent")
				if hc_a and hc_a.has_method("detach"):
					hc_a.detach()
				else:
					animal.set("is_herded", false)
					animal.set("herder", null)
	if npc and npc.steering_agent:
		if npc.steering_agent.has_method("restore_original_speed"):
			npc.steering_agent.restore_original_speed()
		var center: Vector2 = npc.global_position if npc else Vector2.ZERO
		npc.steering_agent.set_wander(center, 200.0)
	if npc:
		var pi = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.is_enabled():
			var hc: int = npc.herded_count if "herded_count" in npc else 0
			pi.herd_wildnpc_exit(npc.npc_name, hc)
	if fsm:
		fsm.evaluation_timer = 0.0

func _track_repick_seconds() -> float:
	if _track_repick_wait < 0.0:
		var id := npc.get_instance_id() if npc else 0
		_track_repick_wait = 1.0 + float(absi(id) % 51) / 100.0
	return _track_repick_wait


func _track_hold_good() -> bool:
	if npc == null or _track_hold == null or not is_instance_valid(_track_hold):
		return false
	return TrackingQueryScript.hold_is_good(npc.global_position, _track_hold, true, npc)


func _refresh_track_hold(now: float) -> void:
	var good := _track_hold_good()
	if good and now < _track_repick_at:
		return
	var found: Node = TrackingQueryScript.nearest_herdable(npc.global_position, npc)
	var chosen: Node = TrackingQueryScript.choose_hold(_track_hold, found, good)
	_track_hold = chosen as Node2D
	_track_repick_at = now + _track_repick_seconds()


func _steer_to_track_hold() -> void:
	if npc == null or _track_hold == null or npc.steering_agent == null:
		return
	npc.steering_agent.set_speed_multiplier(1.0)
	npc.steering_agent.set_target_position(_track_hold.global_position)


func update(delta: float) -> void:
	if not npc:
		return
	var npc_type_str: String = npc.get("npc_type") if npc else ""
	if npc_type_str != "caveman" and npc_type_str != "clansman":
		return
	var clan_name: String = npc.get_clan_name() if npc else ""
	var current_time: float = Time.get_ticks_msec() / 1000.0
	var herded_count: int = npc.herded_count if "herded_count" in npc else 0
	var land_claim = _get_land_claim(clan_name)

	# Dynamic search params from reproduction pressure (set by ClanBrain on land_claim)
	# Return/ray: 600 baseline (guide), 1500 max (tamed from 2400 - long rays create unstable behavior)
	var pressure: float = land_claim.get_meta("reproduction_pressure", 0.5) if land_claim else 0.5
	var return_baseline: float = 600.0
	if NPCConfig and "herd_return_to_claim_distance" in NPCConfig:
		return_baseline = NPCConfig.herd_return_to_claim_distance as float
	const RETURN_MAX: float = 1500.0  # Cap ray/return - pressure scales attempts/duration, not extreme distance
	var return_dist: float = lerpf(return_baseline, RETURN_MAX, pressure)
	var min_search_time: float = lerpf(5.0, 20.0, pressure)
	var search_elapsed: float = current_time - search_start_time

	# A full bag deposits only after every living follower is inside the claim.
	# The claim circle is the same circle that makes the animal join.
	if not land_claim or not is_instance_valid(land_claim):
		if herded_count > 0:
			_drop_living_followers()
	else:
		_drop_dead_followers()
		_drop_stuck_follower(land_claim, current_time)
	var still_out := _settle_followers_inside(land_claim) if land_claim and is_instance_valid(land_claim) else 0
	herded_count = npc.herded_count if "herded_count" in npc else 0
	if npc.inventory and clan_name != "" and still_out == 0:
		var used_slots: int = npc.inventory.get_used_slots() if npc.inventory.has_method("get_used_slots") else 0
		var max_slots: int = npc.inventory.slot_count if npc.inventory else 10
		var inv_full: bool = max_slots > 0 and float(used_slots) / float(max_slots) >= 0.5
		if inv_full:
			npc.set_meta("moving_to_deposit", true)
			npc.set_meta("is_depositing", true)
			if fsm:
				fsm.change_state("wander")
			return

	# A live track is a trail. Do not turn for home or give up while it is still good.
	if herded_count == 0:
		_refresh_track_hold(current_time)
		if _track_hold_good():
			_steer_to_track_hold()
			return

	# Return to claim when too far with no herd (only after min_search_time)
	# When breeding_females == 0: never exit - caveman MUST keep searching until he gets a woman
	var bf: int = land_claim.get_meta("breeding_females", 1) if land_claim else 1
	if bf > 0 and herded_count == 0 and land_claim:
		var dist_to_claim: float = npc.global_position.distance_to(land_claim.global_position)
		var past_min_search: bool = search_elapsed >= min_search_time
		if past_min_search and dist_to_claim > return_dist:
			if fsm:
				fsm.change_state("wander")
			return

	if herded_count == 0 and _empty_hands_timed_out(current_time, search_elapsed, min_search_time):
		_abort_empty_hands_chase(current_time)
		return

	if herded_count > 0:
		# Lead to claim only once she is comfortably inside the follow band.
		# Refresh the point without clearing speed. Immediate seek zeros velocity every frame.
		no_target_time = 0.0  # Reset - we have herd
		if not _followers_ready_to_lead():
			npc.set_meta("herd_leading_home", false)
			if npc.steering_agent:
				npc.steering_agent.set_speed_multiplier(0.45)
				var lagging := _farthest_follower()
				if lagging and npc.global_position.distance_to(lagging.global_position) > WAIT_BEYOND:
					if npc.steering_agent.has_method("retarget_seek"):
						npc.steering_agent.retarget_seek(lagging.global_position)
					else:
						npc.steering_agent.set_target_position(lagging.global_position)
				elif npc.steering_agent.has_method("hold_still"):
					npc.steering_agent.hold_still()
			return
		npc.set_meta("herd_leading_home", true)
		if npc.steering_agent:
			var mult: float = NPCConfig.herd_leader_speed_multiplier if NPCConfig and "herd_leader_speed_multiplier" in NPCConfig else 0.97
			npc.steering_agent.set_speed_multiplier(mult)
		if land_claim and npc.steering_agent:
			npc.steering_agent.set_target_position(land_claim.global_position)
		return

	# No held trail. The ray below is only for an empty country.
	# 250px is only the influence circle that attaches her. A wife already in camp does not shorten the walk.
	var target: Node2D = _track_hold if _track_hold_good() else null
	if current_time - _wife_seek_log_at >= 2.0:
		_wife_seek_log_at = current_time
		var pi_seek = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_seek and pi_seek.is_enabled() and pi_seek.has_method("wife_seek"):
			var tname := ""
			var tdist := -1.0
			if target and is_instance_valid(target):
				tname = str(target.get("npc_name"))
				tdist = npc.global_position.distance_to(target.global_position)
			pi_seek.wife_seek(str(npc.get("npc_name")), tname, tdist, herded_count, int(npc.collision_layer))
	if target and is_instance_valid(target):
		# Seeing her does not reset the empty-hands clock. Only an attach does.
		if npc.steering_agent:
			npc.steering_agent.set_speed_multiplier(1.0)
			npc.steering_agent.set_target_position(target.global_position)
		return

	# Search pattern (herded_count == 0, no target): ray/cone - walk straight-ish lines from claim
	if search_center == Vector2.ZERO and land_claim:
		search_center = land_claim.global_position
	if npc.steering_agent:
		var ray_stride: float = 120.0  # px/s along the ray (how fast we walk outward)
		if NPCConfig and "herd_ray_stride" in NPCConfig:
			ray_stride = NPCConfig.herd_ray_stride as float
		elif NPCConfig and "herd_spiral_expansion_rate" in NPCConfig:
			ray_stride = NPCConfig.herd_spiral_expansion_rate as float * 1.5  # Legacy: convert spiral rate to stride
		# Search pattern matches return_dist (dynamic with pressure)
		var max_ray_distance: float = return_dist
		search_distance += ray_stride * delta
		if search_distance >= max_ray_distance:
			search_distance = 100.0  # Reset to near claim
			search_angle += PI / 4.0  # Next ray: 45° rotation (8 rays per sweep)
			if search_angle >= TAU:
				search_angle -= TAU
		var cone_wobble: float = sin(current_time * 1.5) * 0.12  # Slight cone sway ±7°
		var actual_angle: float = search_angle + cone_wobble
		var search_direction: Vector2 = Vector2(cos(actual_angle), sin(actual_angle))
		var search_target: Vector2 = search_center + search_direction * search_distance
		npc.steering_agent.set_target_position(search_target)
		if "speed_multiplier" in npc.steering_agent:
			npc.steering_agent.speed_multiplier = 1.0

func empty_hands_timed_out(now: float, search_elapsed: float, min_search: float, herded: int) -> bool:
	if herded > 0:
		return false
	return _empty_hands_timed_out(now, search_elapsed, min_search)


func _empty_hands_timed_out(now: float, search_elapsed: float, min_search: float) -> bool:
	if search_elapsed < min_search:
		return false
	var extended_timeout: float = max_no_target_time * 2.0
	return now - no_target_time >= extended_timeout


func _abort_empty_hands_chase(now: float) -> void:
	var chased: float = now - no_target_time
	var pi = npc.get_node_or_null("/root/PlaytestInstrumentor") if npc else null
	if pi and pi.is_enabled() and pi.has_method("wife_seek_abort"):
		pi.wife_seek_abort(str(npc.get("npc_name")), "empty_hands_timeout", chased)
	if fsm:
		fsm.change_state("wander")
		npc.set_meta("wander_reset_timer", 1.0)
		fsm.evaluation_timer = 0.0


func can_enter() -> bool:
	if not npc:
		return false
	if npc.has_meta("hunt_joined") and bool(npc.get_meta("hunt_joined")):
		return false
	if fsm and fsm.has_method("get_current_state_name") and str(fsm.get_current_state_name()) == "party":
		return false
	# Before the in-hand return. A taken prize must not pull him into this state.
	if not RaidRules.raid_member_may_herd(bool(npc.get_meta("raid_joined", false))):
		var pi_raid = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_raid and pi_raid.is_enabled():
			pi_raid.herd_wildnpc_can_enter(npc.npc_name, false, "raid_joined")
		return false
	# Ordered followers never herd wild animals — they follow the player
	if npc.get("follow_is_ordered"):
		var pi_o = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_o and pi_o.is_enabled():
			pi_o.herd_wildnpc_can_enter(npc.npc_name, false, "follow_is_ordered")
		return false
	# A woman, sheep, or goat already in hand is a delivery. The herder cap only blocks a new search.
	if int(npc.get("herded_count") if npc.get("herded_count") != null else 0) > 0:
		var pi_lead = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_lead and pi_lead.is_enabled():
			pi_lead.herd_wildnpc_can_enter(npc.npc_name, true, "delivery_in_hand")
		return true
	# A posted guard stays on the circle instead of leaving to find a wife.
	var posted_claim = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
	var posted: bool = false
	var dt_guard = npc.get("defend_target")
	if dt_guard and is_instance_valid(dt_guard):
		posted = true
	elif posted_claim and is_instance_valid(posted_claim) and npc in posted_claim.assigned_defenders:
		posted = true
	if posted:
		var pi_guard = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_guard and pi_guard.is_enabled():
			pi_guard.herd_wildnpc_can_enter(npc.npc_name, false, "posted_guard")
		return false
	# Clansmen in ATTACK or GUARD mode never herd — only FOLLOW mode allows herding
	var ctx_wn: Dictionary = npc.get("command_context") if npc.get("command_context") != null else {}
	var mode_wn: String = ctx_wn.get("mode", "FOLLOW") as String
	if npc.get("npc_type") == "clansman" and mode_wn != "FOLLOW":
		var pi_m = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_m and pi_m.is_enabled():
			pi_m.herd_wildnpc_can_enter(npc.npc_name, false, "mode_" + mode_wn)
		return false
	var current_time: float = Time.get_ticks_msec() / 1000.0
	var pi = npc.get_node_or_null("/root/PlaytestInstrumentor")

	if npc.has_meta("herd_wildnpc_last_exit_time"):
		var last_exit: float = npc.get_meta("herd_wildnpc_last_exit_time")
		if current_time - last_exit < _get_reentry_cooldown_sec():
			if pi and pi.is_enabled():
				pi.herd_wildnpc_can_enter(npc.npc_name, false, "exit_cooldown")
			return false

	if npc.has_meta("herd_wildnpc_delivery_cooldown_until"):
		var cooldown_until: float = npc.get_meta("herd_wildnpc_delivery_cooldown_until")
		if current_time < cooldown_until:
			if pi and pi.is_enabled():
				pi.herd_wildnpc_can_enter(npc.npc_name, false, "delivery_cooldown")
			return false
		npc.remove_meta("herd_wildnpc_delivery_cooldown_until")

	var npc_type_str: String = npc.get("npc_type") if npc else ""
	if npc_type_str != "caveman" and npc_type_str != "clansman":
		if pi and pi.is_enabled():
			pi.herd_wildnpc_can_enter(npc.npc_name, false, "not_caveman_or_clansman")
		return false

	# A leftover deposit flag with no walk home was keeping sons out of the search.
	if npc.has_meta("is_depositing") and not npc.has_meta("moving_to_deposit"):
		npc.remove_meta("is_depositing")
	# Deposit block: allow override if herdable very close (drop berries, grab target)
	if npc.has_meta("moving_to_deposit"):
		var close_target = _find_nearest_herdable_target(350.0)
		if not (close_target and is_instance_valid(close_target)):
			if pi and pi.is_enabled():
				pi.herd_wildnpc_can_enter(npc.npc_name, false, "is_depositing")
			return false

	var clan_name_val: String = npc.get_clan_name() if npc else ""
	if clan_name_val == "":
		if pi and pi.is_enabled():
			pi.herd_wildnpc_can_enter(npc.npc_name, false, "no_land_claim")
		return false

	# Active herder cap: max NPCs in herd_wildnpc at once (prevents swarm).
	# The man already searching does not count against his own slot, or the next check throws him out.
	var land_claim = _get_land_claim(clan_name_val)
	if land_claim and is_instance_valid(land_claim):
		var max_herders: int = land_claim.get_meta("max_active_herders", 2)
		var active_herders: int = _count_clan_in_herd_wildnpc(clan_name_val)
		if fsm and fsm.has_method("get_current_state_name") and fsm.get_current_state_name() == "herd_wildnpc":
			active_herders = maxi(0, active_herders - 1)
		if active_herders >= max_herders:
			if pi and pi.is_enabled():
				pi.herd_wildnpc_can_enter(npc.npc_name, false, "max_active_herders")
			return false

	# A grown man who already walked a wife home does not take another search slot.
	var wife_home_claim := _get_land_claim(clan_name_val)
	if wife_home_claim and wife_home_claim.get("player_owned") == true and bool(npc.get_meta("wife_brought_home", false)) and int(npc.get("herded_count") if npc.get("herded_count") != null else 0) <= 0:
		if pi and pi.is_enabled():
			pi.herd_wildnpc_can_enter(npc.npc_name, false, "wife_brought_home")
		return false

	# Searcher quota
	var land_claims = npc.get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan: String = claim.get("clan_name") if "clan_name" in claim else ""
		if claim_clan != clan_name_val:
			continue
		var already_searcher: bool = npc in claim.assigned_searchers
		if not already_searcher:
			var quota: int = claim.get_meta("searcher_quota", 1)
			claim._prune_searchers()
			var current_count: int = claim.assigned_searchers.size()
			var defenders_can_search: bool = claim.get_meta("defenders_can_search", true)
			var is_defender: bool = npc in claim.assigned_defenders
			if current_count >= quota and not (defenders_can_search and is_defender):
				if pi and pi.is_enabled():
					pi.herd_wildnpc_can_enter(npc.npc_name, false, "searcher_quota_full")
				return false
			claim.add_searcher(npc)
		break

	if npc.inventory:
		var inventory_slots: int = npc.inventory.get("slot_count") if npc.inventory else 10
		var used_slots: int = npc.inventory.get_used_slots() if npc.inventory.has_method("get_used_slots") else 0
		var threshold: float = 0.65
		if NPCConfig and "herd_inventory_entry_threshold" in NPCConfig:
			threshold = NPCConfig.herd_inventory_entry_threshold as float
		if inventory_slots > 0 and float(used_slots) / float(inventory_slots) >= threshold:
			if pi and pi.is_enabled():
				pi.herd_wildnpc_can_enter(npc.npc_name, false, "inventory_full")
			return false

	# Re-entry: must be within 90% of max distance from claim
	land_claim = _get_land_claim(clan_name_val)
	if land_claim and is_instance_valid(land_claim):
		var npc_to_claim: float = npc.global_position.distance_to(land_claim.global_position)
		var base_max_distance: float = 2000.0
		if NPCConfig and "herd_max_distance_from_claim" in NPCConfig:
			base_max_distance = NPCConfig.herd_max_distance_from_claim as float
		if npc_to_claim > base_max_distance * 0.9:
			if pi and pi.is_enabled():
				pi.herd_wildnpc_can_enter(npc.npc_name, false, "too_far_from_claim")
			return false

	if pi and pi.is_enabled():
		pi.herd_wildnpc_can_enter(npc.npc_name, true, "ok")
	return true

func get_priority() -> float:
	if not npc:
		return 0.0
	var base: float = 11.5
	var woman_priority: float = 12.0
	if NPCConfig:
		if "priority_herd_wildnpc" in NPCConfig:
			base = NPCConfig.priority_herd_wildnpc as float
		if "priority_herd_wildnpc_woman" in NPCConfig:
			woman_priority = NPCConfig.priority_herd_wildnpc_woman as float
	# If herded_count > 0, we're leading - use woman priority if any follower is a woman
	var herded_count: int = npc.herded_count if "herded_count" in npc else 0
	if herded_count > 0:
		if _is_leading_woman():
			return woman_priority
		return base
	# No herd: check for valid target; if target CLOSE use woman/base priority
	# If target is FAR (>500px), use searching priority
	# If NO target at all: use no_target priority (below gather) so cavemen GATHER instead of walking empty rays
	const CLOSE_TARGET_RANGE: float = 500.0  # Within this: high priority (go herd). Beyond: low (gather)
	var target: Node = TrackingQueryScript.nearest_herdable(npc.global_position, npc)
	if target and is_instance_valid(target):
		var d: float = npc.global_position.distance_to(target.global_position)
		if d <= CLOSE_TARGET_RANGE:
			var otype: String = target.get("npc_type") as String if target.get("npc_type") != null else ""
			if otype == "woman":
				return woman_priority
			return base
		# Target exists but far - use searching priority; boost when clan needs women (reproduction_pressure high)
		var searching: float = 5.5
		if NPCConfig and "priority_herd_wildnpc_searching" in NPCConfig:
			searching = NPCConfig.priority_herd_wildnpc_searching as float
		var land_claim_node = _get_land_claim(npc.get_clan_name() if npc.has_method("get_clan_name") else "")
		if land_claim_node:
			var starving: bool = str(land_claim_node.get_meta("workforce_mode", "")) == "STARVING"
			if starving or land_claim_node.get_meta("food_buffer_critical", false):
				var gather_floor: float = NPCConfig.priority_gather_other if NPCConfig else 5.5
				return gather_floor - 0.2
			var pressure: float = land_claim_node.get_meta("reproduction_pressure", 0.5)
			if pressure >= 0.8:
				if NPCConfig:
					searching = NPCConfig.priority_herd_wildnpc_searching_boosted
				else:
					searching = 6.1
		return searching
	# Player-camp man with no wife yet still walks out. No-target used to lose to gathering, so he never left.
	var home_claim = _get_land_claim(npc.get_clan_name() if npc.has_method("get_clan_name") else "")
	if home_claim and home_claim.get("player_owned") == true and not bool(npc.get_meta("wife_brought_home", false)):
		if NPCConfig and "priority_herd_wildnpc_searching" in NPCConfig:
			return NPCConfig.priority_herd_wildnpc_searching as float
		return 6.0
	if NPCConfig:
		return NPCConfig.priority_herd_wildnpc_no_target
	return 5.2

func _is_leading_woman() -> bool:
	"""True if any NPC currently following this herder is a woman."""
	if not npc:
		return false
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	for other in all_npcs:
		if not is_instance_valid(other) or other == npc:
			continue
		var h = other.get("herder") if "herder" in other else null
		if h != npc:
			continue
		var otype: String = other.get("npc_type") as String if other.get("npc_type") != null else ""
		if otype == "woman":
			return true
	return false

func _count_clan_in_herd_wildnpc(clan_name: String) -> int:
	"""Count clan NPCs currently in herd_wildnpc state (active herders)."""
	if not npc or not npc.get_tree():
		return 0
	var count: int = 0
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	for other in all_npcs:
		if not is_instance_valid(other) or (other.has_method("is_dead") and other.is_dead()):
			continue
		var oc: String = other.get_clan_name() if other.has_method("get_clan_name") else (str(other.get("clan_name")) if other.get("clan_name") != null else "")
		if oc != clan_name:
			continue
		var fsm = other.get("fsm")
		if fsm and fsm.has_method("get_current_state_name") and fsm.get_current_state_name() == "herd_wildnpc":
			count += 1
	return count

func _get_land_claim(clan_name: String) -> Node2D:
	if not npc:
		return null
	var land_claims = npc.get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan_prop = claim.get("clan_name")
		var claim_clan: String = claim_clan_prop as String if claim_clan_prop != null else ""
		if claim_clan == clan_name:
			return claim
	return null

func _find_nearest_herdable_target(max_range: float, perception_range: float = 250.0) -> Node2D:
	"""Hard-prioritize women within perception; else nearest herdable in full range. Uses PerceptionArea when range <= AOP (380px)."""
	if not npc:
		return null
	var npc_pos: Vector2 = npc.global_position
	var pa: PerceptionArea = npc.get_node_or_null("DetectionArea") as PerceptionArea
	var aop_radius: float = 380.0
	if NPCConfig and "aop_radius_default" in NPCConfig:
		aop_radius = NPCConfig.aop_radius_default as float

	# 1. Woman within perception_range (reproduction resource)
	if pa and perception_range <= aop_radius:
		var herdables = pa.get_herdables_in_range(npc_pos, perception_range, npc)
		for h in herdables:
			if h.get("npc_type") == "woman":
				return h
	else:
		var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
		var woman: Node2D = _find_nearest_wild_in_range(all_npcs, npc_pos, perception_range, "woman")
		if woman:
			return woman

	# 2. Sheep/goat within max_range (economic resource)
	if pa and max_range <= aop_radius:
		var herdables = pa.get_herdables_in_range(npc_pos, max_range, npc)
		for h in herdables:
			if h.get("npc_type") in ["sheep", "goat"]:
				return h
	else:
		var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
		return _find_nearest_wild_in_range(all_npcs, npc_pos, max_range, "sheep", "goat")
	return null

func _find_nearest_wild_in_range(all_npcs: Array, npc_pos: Vector2, max_range: float, type_a: String, type_b: String = "") -> Node2D:
	"""Find closest wild NPC of given type(s) within max_range. type_b optional for woman-only."""
	if not npc:
		return null
	var best: Node2D = null
	var best_dist: float = INF
	var types: Array = [type_a]
	if type_b != "":
		types.append(type_b)
	for other in all_npcs:
		if not is_instance_valid(other) or other == npc:
			continue
		var otype: String = other.get("npc_type") as String if other.get("npc_type") != null else ""
		if otype not in types:
			continue
		var clan: String = other.get("clan_name") as String if other.get("clan_name") != null else ""
		if clan != "":
			continue
		if other.has_method("can_join_clan") and not other.can_join_clan():
			continue
		var d: float = npc_pos.distance_to(other.global_position)
		if d <= max_range and d < best_dist:
			best_dist = d
			best = other as Node2D
	return best
