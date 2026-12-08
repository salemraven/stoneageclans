extends Node

const CombatAllyCheck = preload("res://scripts/systems/combat_ally_check.gd")

# Playtest Instrumentor - Captures structured events during playtests for debugging
# Enable with: --playtest-capture (or --herd-capture)
# Output: user://playtest_YYYYMMDD_HHMMSS.jsonl (JSON Lines - one object per line)
# Each line: {"t": float, "evt": string, ...event-specific fields}
# Each line is flushed immediately (_write → store_string + flush) so logs survive crashes mid-session.

var _enabled: bool = false
var _file: FileAccess = null
var _file_path: String = ""
var _start_time: float = 0.0
var _snapshot_interval: float = 5.0
var _last_snapshot_time: float = 0.0
var _agro_combat_test: bool = false  # When true, capture is for agro combat test; shorter snapshot interval
var _raid_test: bool = false  # When true, capture is for ClanBrain raid test
var _playtest_2min: bool = false  # When true, 2-min productivity test; shorter snapshot, state counts
var _playtest_4min: bool = false  # When true, 4-min productivity test
var _playtest_5min: bool = false  # When true, 5-min economy stress test
var _playtest_10min: bool = false  # When true, 10-min observer / long sim
var _playtest_15min: bool = false  # When true, 15-min hunt / economy observation
var _playtest_30min: bool = false  # When true, 30-min stress sim
var _playtest_duration_sec: float = 120.0  # Auto-quit after this many seconds
var _combat_started_count: int = 0  # For invariant check
var _friendly_fire_instrumented_hits: int = 0  # combat_hit where target is ally (should stay 0 if pipeline is correct)
var _party_test: bool = false  # --party-test: same capture profile as agro, tag session for party validation
var _phase7_console: bool = false  # Echo Phase 7 settlement rows to console for manual walk-away tests
var _hunt_watch: bool = false

func _ready() -> void:
	if OS.get_name() == "Web":
		return
	var args: PackedStringArray = _all_cli_args()
	if "--playtest-capture" in args or "--herd-capture" in args:
		_enabled = true
	if "--playtest-2min" in args:
		_enabled = true
		_playtest_2min = true
		_playtest_duration_sec = 120.0
		_snapshot_interval = 2.0
	if "--playtest-4min" in args:
		_enabled = true
		_playtest_4min = true
		_playtest_duration_sec = 240.0
		_snapshot_interval = 2.0
	if "--playtest-5min" in args:
		_enabled = true
		_playtest_5min = true
		_playtest_duration_sec = 300.0
		_snapshot_interval = 2.0
	if "--playtest-10min" in args:
		_enabled = true
		_playtest_10min = true
		_playtest_duration_sec = 600.0
		_snapshot_interval = 2.0
	if "--playtest-15min" in args:
		_enabled = true
		_playtest_15min = true
		_playtest_duration_sec = 900.0
		_snapshot_interval = 2.0
	if "--production-chain-test" in args or "--milestone-chain-test" in args:
		_enabled = true
	if "--playtest-30min" in args:
		_enabled = true
		_playtest_30min = true
		_playtest_duration_sec = 1800.0
		_snapshot_interval = 2.0
	# DebugConfig.playtest_capture_always: enable capture for normal play without cmdline
	var dc = get_node_or_null("/root/DebugConfig")
	if dc and dc.get("playtest_capture_always") == true:
		_enabled = true
	if dc and dc.get("enable_eval_ai_arena") == true:
		_enabled = true
		_snapshot_interval = 2.0
	var ua: PackedStringArray = _all_cli_args()
	if "--session-quickstart" in ua and "--session-instrument" in ua:
		_enabled = true
		_phase7_console = true
	if "--agro-combat-test" in args and dc and dc.get("allow_agro_combat_test_from_cli") == true:
		_enabled = true
		_agro_combat_test = true
		_snapshot_interval = 2.0  # More FPS samples during short combat test
	if "--party-test" in args and dc and dc.get("allow_agro_combat_test_from_cli") == true:
		_enabled = true
		_agro_combat_test = true
		_party_test = true
		_snapshot_interval = 2.0
	if "--raid-test" in args:
		_enabled = true
		_raid_test = true
		_snapshot_interval = 2.0  # Raid test: snapshots every 2s
	if "--hunt-watch" in args:
		_enabled = true
		_hunt_watch = true
	if _enabled:
		_start()
	if "--playtest-capture" in args or "--herd-capture" in args:
		_phase7_console = true
	if "--session-quickstart" in ua:
		_phase7_console = true
	if _enabled:
		print("✓ Playtest capture enabled: %s" % _get_file_path())
		if _phase7_console:
			print("✓ Phase 7 console tags: settlement_* + baby_* rows echo here; summarize with tools/summarize_phase7_playtest.sh")
		print("✓ Gather diagnostics: gather_hitbox_ready (spawn), gather_space_pressed (each Space), gather_body_* / gather_* flow, hitbox vs node origin, overlaps[]")
		if _party_test:
			print("✓ Party test data collection (NPC-led party / formation ticks; snapshots every %.1fs)" % _snapshot_interval)
		elif _agro_combat_test:
			print("✓ Agro/combat test data collection (snapshots every %.1fs)" % _snapshot_interval)
		if _raid_test:
			print("✓ Raid test data collection (snapshots every %.1fs)" % _snapshot_interval)
		if _playtest_2min:
			print("✓ 2-min productivity test (snapshots every %.1fs, auto-quit at %.0fs)" % [_snapshot_interval, _playtest_duration_sec])
		if _playtest_4min:
			print("✓ 4-min productivity test (snapshots every %.1fs, auto-quit at %.0fs)" % [_snapshot_interval, _playtest_duration_sec])
		if _playtest_5min:
			print("✓ 5-min economy stress test (snapshots every %.1fs, auto-quit at %.0fs)" % [_snapshot_interval, _playtest_duration_sec])
		if _playtest_10min:
			print("✓ 10-min observer test (snapshots every %.1fs, auto-quit at %.0fs)" % [_snapshot_interval, _playtest_duration_sec])
		if _playtest_15min:
			print("✓ 15-min hunt/economy test (snapshots every %.1fs, auto-quit at %.0fs)" % [_snapshot_interval, _playtest_duration_sec])
		if _playtest_30min:
			print("✓ 30-min stress test (snapshots every %.1fs, auto-quit at %.0fs)" % [_snapshot_interval, _playtest_duration_sec])

const MARKER_FILE := "user://last_playtest_path.txt"

func _start() -> void:
	if not _enabled:
		return
	if OS.get_name() == "Web":
		_enabled = false
		return
	# CLI wins over env (PowerShell env sometimes not visible to Godot on Windows)
	var log_dir_cli: String = _cli_arg_value("--playtest-log-dir")
	var env_dir := OS.get_environment("GODOT_TEST_LOG_DIR").strip_edges().trim_suffix("/")
	if log_dir_cli != "":
		_file_path = log_dir_cli + "/playtest_session.jsonl"
	elif env_dir != "":
		_file_path = env_dir + "/playtest_session.jsonl"
	else:
		var now = Time.get_datetime_dict_from_system()
		_file_path = "user://playtest_%04d%02d%02d_%02d%02d%02d.jsonl" % [
			now.year, now.month, now.day, now.hour, now.minute, now.second
		]
	_start_time = Time.get_ticks_msec() / 1000.0
	_last_snapshot_time = _start_time
	_file = FileAccess.open(_file_path, FileAccess.WRITE)
	if _file:
		# Write marker so reporter can locate session (user:// or GODOT_TEST_LOG_DIR absolute path)
		var marker = FileAccess.open(MARKER_FILE, FileAccess.WRITE)
		if marker:
			var path_for_marker: String = _file_path
			if not _file_path.begins_with("user://") and _file_path != "":
				path_for_marker = ProjectSettings.globalize_path(_file_path)
			marker.store_string(path_for_marker)
			marker.close()
		var ua: PackedStringArray = _all_cli_args()
		var session: Dictionary = {"t": 0.0, "evt": "session_start", "path": _file_path}
		if "--npc-only-world" in ua:
			session["npc_only_world"] = true
		var ws_idx: int = ua.find("--playtest-world-seed")
		if ws_idx >= 0 and ws_idx + 1 < ua.size():
			var wss: String = str(ua[ws_idx + 1]).strip_edges()
			if wss.is_valid_int():
				session["playtest_world_seed_cli"] = int(wss)
		var _wgc_instrument: Node = get_node_or_null("/root/WorldGenConfig")
		if _wgc_instrument != null:
			session["world_seed"] = int(_wgc_instrument.world_seed)
		if _party_test:
			session["party_test"] = true
		if _agro_combat_test:
			session["agro_combat_test"] = true
		if _raid_test:
			session["raid_test"] = true
		if _hunt_watch:
			session["hunt_watch"] = true
			var watch_at: int = ua.find("--hunt-watch")
			if watch_at >= 0 and watch_at + 1 < ua.size():
				session["hunt_watch_style"] = str(ua[watch_at + 1])
		if _playtest_2min or _playtest_4min or _playtest_5min or _playtest_10min or _playtest_30min:
			session["playtest_2min"] = true
		if _playtest_4min:
			session["playtest_4min"] = true
		if _playtest_5min:
			session["playtest_5min"] = true
		if _playtest_10min:
			session["playtest_10min"] = true
		if _playtest_15min:
			session["playtest_15min"] = true
		if _playtest_30min:
			session["playtest_30min"] = true
		if "--production-chain-test" in ua:
			session["production_chain_test"] = true
		if "--milestone-chain-test" in ua:
			session["milestone_chain_test"] = true
		session["playtest_duration_sec"] = _playtest_duration_sec
		_write(session)

func _get_file_path() -> String:
	return ProjectSettings.globalize_path(_file_path) if _file_path != "" else ""


func _all_cli_args() -> PackedStringArray:
	var args: PackedStringArray = OS.get_cmdline_args()
	var ua: PackedStringArray = OS.get_cmdline_user_args()
	for a in ua:
		if a not in args:
			args.append(a)
	return args


func _cli_arg_value(flag: String) -> String:
	var args: PackedStringArray = _all_cli_args()
	for i in range(args.size()):
		if args[i] == flag and i + 1 < args.size():
			return str(args[i + 1]).strip_edges().trim_suffix("/")
	return ""


func _write(obj: Dictionary) -> void:
	if not _enabled or not _file or not _file.is_open():
		return
	obj["t"] = (Time.get_ticks_msec() / 1000.0) - _start_time
	var line = JSON.stringify(obj) + "\n"
	_file.store_string(line)
	_file.flush()
	_maybe_print_phase7_row(obj)


func _maybe_print_phase7_row(obj: Dictionary) -> void:
	if not _phase7_console:
		return
	var evt: String = str(obj.get("evt", ""))
	if evt.is_empty():
		return
	var watch_prefixes: PackedStringArray = PackedStringArray([
		"settlement_", "baby_", "phase7_", "repro_", "ai_clan_",
	])
	var watch := false
	for p in watch_prefixes:
		if evt.begins_with(p):
			watch = true
			break
	if not watch:
		return
	print("[PHASE7] %s" % JSON.stringify(obj))

func is_enabled() -> bool:
	return _enabled


## Generic JSONL row when capture is on (used by NPCBase migration_complete, tests, hooks).
func log_event(evt_name: String, payload: Dictionary = {}) -> void:
	if not _enabled:
		return
	var row: Dictionary = {"evt": str(evt_name)}
	for k in payload:
		row[k] = payload[k]
	_write(row)

func is_playtest_2min() -> bool:
	return _playtest_2min

func is_playtest_timed() -> bool:
	return _playtest_2min or _playtest_4min or _playtest_5min or _playtest_10min or _playtest_15min or _playtest_30min

func get_playtest_duration_sec() -> float:
	return _playtest_duration_sec

func end_playtest_2min() -> void:
	"""Call before quit: write test_run_ended, flush."""
	if not _enabled or not (_playtest_2min or _playtest_4min or _playtest_5min or _playtest_10min or _playtest_15min or _playtest_30min):
		return
	_write({"evt": "test_run_ended_2min"})
	if _file and _file.is_open():
		_file.flush()

# --- Herding events ---

func herd_wildnpc_can_enter(npc_name: String, result: bool, reason: String = "") -> void:
	_write({"evt": "herd_wildnpc_can_enter", "npc": npc_name, "result": result, "reason": reason})

func herd_wildnpc_enter(npc_name: String, herded_count: int) -> void:
	_write({"evt": "herd_wildnpc_enter", "npc": npc_name, "herded_count": herded_count})

func herd_wildnpc_exit(npc_name: String, herded_count: int) -> void:
	_write({"evt": "herd_wildnpc_exit", "npc": npc_name, "herded_count": herded_count})

func wife_seek(npc_name: String, target_name: String, dist: float, herded_count: int, collision_layer: int) -> void:
	_write({
		"evt": "wife_seek",
		"npc": npc_name,
		"target": target_name,
		"dist": snappedf(dist, 1.0),
		"herded_count": herded_count,
		"collision_layer": collision_layer,
	})

func wife_seek_abort(npc_name: String, reason: String, chased_sec: float) -> void:
	_write({
		"evt": "wife_seek_abort",
		"npc": npc_name,
		"reason": reason,
		"chased_sec": snappedf(chased_sec, 0.1),
	})

func hunt_engage(npc_name: String, prey_name: String, reason: String) -> void:
	_write({"evt": "hunt_engage", "npc": npc_name, "prey": prey_name, "reason": reason})

func hunt_release(npc_name: String, prey_name: String, reason: String) -> void:
	_write({"evt": "hunt_release", "npc": npc_name, "prey": prey_name, "reason": reason})

func hunt_kill_queued(npc_name: String, prey_name: String, reason: String) -> void:
	_write({"evt": "hunt_kill_queued", "npc": npc_name, "prey": prey_name, "reason": reason})

func hunt_loot_start(npc_name: String, prey_name: String, reason: String) -> void:
	_write({"evt": "hunt_loot_start", "npc": npc_name, "prey": prey_name, "reason": reason})

func hunt_loot_done(npc_name: String, prey_name: String, reason: String) -> void:
	_write({"evt": "hunt_loot_done", "npc": npc_name, "prey": prey_name, "reason": reason})

func hunt_loot_abort(npc_name: String, prey_name: String, reason: String) -> void:
	_write({"evt": "hunt_loot_abort", "npc": npc_name, "prey": prey_name, "reason": reason})

func hunt_state_held(npc_name: String, state_name: String, dist: float) -> void:
	_write({
		"evt": "hunt_state_held",
		"npc": npc_name,
		"state": state_name,
		"dist": snappedf(dist, 1.0),
	})

func herd_influence_body_entered(animal_name: String, herder_name: String, herder_type: String) -> void:
	_write({"evt": "herd_influence_entered", "animal": animal_name, "herder": herder_name, "herder_type": herder_type})

func herd_influence_body_exited(animal_name: String, herder_name: String) -> void:
	_write({"evt": "herd_influence_exited", "animal": animal_name, "herder": herder_name})

func herd_influence_contested(animal_name: String, challenger_name: String, influence: float) -> void:
	_write({"evt": "herd_influence_contested", "animal": animal_name, "challenger": challenger_name, "influence": influence})

func herd_influence_transfer(animal_name: String, old_herder: String, new_herder: String) -> void:
	_write({"evt": "herd_influence_transfer", "animal": animal_name, "from": old_herder, "to": new_herder})

func herd_try_chance(animal_name: String, leader_name: String, success: bool, force_influence: bool) -> void:
	_write({"evt": "herd_try_chance", "animal": animal_name, "leader": leader_name, "success": success, "force_influence": force_influence})

func herd_count_change(npc_name: String, old_count: int, new_count: int, cause: String) -> void:
	_write({"evt": "herd_count_change", "npc": npc_name, "old": old_count, "new": new_count, "cause": cause})

func herd_delivery_cooldown(herder_name: String, cooldown_sec: float) -> void:
	_write({"evt": "herd_delivery_cooldown", "herder": herder_name, "cooldown_sec": cooldown_sec})

func deposit_while_herding(npc_name: String, herded_count: int, items_deposited: int) -> void:
	"""Verification event: deposit triggered with herded_count >= 2 (not-full inventory path)."""
	_write({"evt": "deposit_while_herding", "npc": npc_name, "herded_count": herded_count, "items_deposited": items_deposited})

func herd_fsm_eval(npc_name: String, from_state: String, to_state: String) -> void:
	if "herd" in from_state or "herd" in to_state or "party" in from_state or "party" in to_state:
		_write({"evt": "herd_fsm_transition", "npc": npc_name, "from": from_state, "to": to_state})


## Any AI NPC FSM change (excludes player). Use for verify sessions — see npc_world_probe for positions.
func npc_fsm_transition(
		npc_name: String,
		npc_type: String,
		clan_name: String,
		from_state: String,
		to_state: String,
		herded_count: int,
		follow_ordered: bool,
		herder_name: String) -> void:
	_write({
		"evt": "npc_fsm_transition",
		"npc": npc_name,
		"type": npc_type,
		"clan": clan_name,
		"from": from_state,
		"to": to_state,
		"herded_count": herded_count,
		"follow_ordered": follow_ordered,
		"herder": herder_name,
	})


func party_formed(leader_name: String, follower_count: int, source: String, extra: Dictionary = {}) -> void:
	var row: Dictionary = {
		"evt": "party_formed",
		"leader": leader_name,
		"follower_count": follower_count,
		"source": source,
	}
	for k in extra.keys():
		row[k] = extra[k]
	_write(row)


func party_disbanded(leader_name: String, reason: String, extra: Dictionary = {}) -> void:
	var row: Dictionary = {"evt": "party_disbanded", "leader": leader_name, "reason": reason}
	for k in extra.keys():
		row[k] = extra[k]
	_write(row)


func party_stance_changed(leader_name: String, old_mode: String, new_mode: String) -> void:
	_write({"evt": "party_stance_changed", "leader": leader_name, "from": old_mode, "to": new_mode})


func party_formation_tick(leader_name: String, followers_data: Array) -> void:
	_write({"evt": "party_formation_tick", "leader": leader_name, "followers": followers_data})


func party_group_scan(groups: Array) -> void:
	_write({"evt": "party_group_scan", "groups": groups})


func party_follow_cleared(npc_name: String, clan_name: String, fsm_state: String, reason: String) -> void:
	_write({
		"evt": "party_follow_cleared",
		"npc": npc_name,
		"clan": clan_name,
		"fsm_state": fsm_state,
		"reason": reason,
	})


func herd_follow_tick(animal_name: String, herder_name: String, dist_to_herder: float, speed_mult: float, break_dist: float) -> void:
	_write({
		"evt": "herd_follow_tick",
		"animal": animal_name,
		"herder": herder_name,
		"dist": snappedf(dist_to_herder, 1.0),
		"speed_mult": snappedf(speed_mult, 0.01),
		"break_dist": snappedf(break_dist, 1.0),
	})

# --- Agro / combat events (Part 0 Step 0b) ---

func agro_increased(npc_name: String, value: float, reason: String) -> void:
	_write({"evt": "agro_increased", "npc": npc_name, "value": value, "reason": reason})

func agro_threshold_crossed(npc_name: String, above_70: bool) -> void:
	_write({"evt": "agro_threshold_crossed", "npc": npc_name, "above_70": above_70})

func combat_started(npc_name: String, target_name: String, attacker_clan: String = "", target_clan: String = "", friendly_fire: bool = false, extras: Dictionary = {}) -> void:
	_combat_started_count += 1
	if friendly_fire:
		_write({"evt": "friendly_fire_combat_started", "npc": npc_name, "target": target_name, "attacker_clan": attacker_clan, "target_clan": target_clan})
	var row: Dictionary = {"evt": "combat_started", "npc": npc_name, "target": target_name, "attacker_clan": attacker_clan, "target_clan": target_clan, "friendly_fire": friendly_fire}
	_merge_extras(row, extras)
	_write(row)

func combat_ended(npc_name: String, target_name: String, extras: Dictionary = {}) -> void:
	var row: Dictionary = {"evt": "combat_ended", "npc": npc_name, "target": target_name}
	_merge_extras(row, extras)
	_write(row)

func fight_over(npc_name: String, corpse_name: String, reason: String, agro_after: float, fsm_after: String, extras: Dictionary = {}) -> void:
	var row: Dictionary = {"evt": "fight_over", "npc": npc_name, "corpse": corpse_name, "reason": reason, "agro_after": agro_after, "fsm_after": fsm_after}
	_merge_extras(row, extras)
	_write(row)

func npc_kill(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "npc_kill"}
	_merge_extras(row, payload)
	_write(row)

func rout_delta(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "rout_delta"}
	_merge_extras(row, payload)
	_write(row)

func rout_flee(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "rout_flee"}
	_merge_extras(row, payload)
	_write(row)

func flee_decide(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "flee_decide"}
	_merge_extras(row, payload)
	_write(row)

func npc_move_sample(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "npc_move_sample"}
	_merge_extras(row, payload)
	_write(row)

func gather_started(npc_name: String, clan_name: String, resource_type: int, npc_type: String = "") -> void:
	var res_name: String = ResourceData.get_resource_name(resource_type as ResourceData.ResourceType)
	var obj: Dictionary = {
		"evt": "gather_started",
		"npc": npc_name,
		"clan": clan_name,
		"resource_type": resource_type,
		"resource": res_name,
	}
	if npc_type != "":
		obj["type"] = npc_type
	_write(obj)

func fsm_bounce(npc_name: String, clan_name: String, state_name: String, gap_sec: float, from_state: String) -> void:
	_write({
		"evt": "fsm_bounce",
		"npc": npc_name,
		"clan": clan_name,
		"state": state_name,
		"gap_s": snappedf(gap_sec, 0.01),
		"from": from_state,
	})

func _merge_extras(row: Dictionary, extras: Dictionary) -> void:
	for k in extras.keys():
		row[k] = extras[k]


static func morale_of(n: Node) -> Dictionary:
	var out: Dictionary = {"bravery": 0.5, "morale_bar": 50.0, "flight_line": 50.0, "rout_meter": 0.0, "hp_ratio": 1.0}
	if n == null or not is_instance_valid(n):
		return out
	const MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
	out["morale_bar"] = snappedf(MoraleBarScript.current(n), 0.1)
	out["flight_line"] = snappedf(MoraleBarScript.flight_line(n), 0.1)
	var bvar: Variant = n.get("bravery")
	if bvar != null:
		var bf: float = float(bvar)
		if bf >= 0.0:
			out["bravery"] = snappedf(clampf(bf, 0.0, 1.0), 0.01)
	if n.get("rout_meter") != null:
		out["rout_meter"] = snappedf(float(n.get("rout_meter")), 0.1)
	var hc: Node = n.get_node_or_null("HealthComponent")
	if hc and hc.get("max_hp") != null and float(hc.get("max_hp")) > 0.0:
		out["hp_ratio"] = snappedf(float(hc.get("current_hp")) / float(hc.get("max_hp")), 0.01)
	return out

func fight_over_broadcast(corpse_name: String, cleared: int) -> void:
	_write({"evt": "fight_over_broadcast", "corpse": corpse_name, "count": cleared})

func butcher_slice(actor: String, corpse_type: String, resource_name: String, remaining: int) -> void:
	_write({"evt": "butcher_slice", "actor": actor, "corpse_type": corpse_type, "resource": resource_name, "remaining": remaining})

func corpse_despawned(corpse_type: String, who: String) -> void:
	_write({"evt": "corpse_despawned", "corpse_type": corpse_type, "who": who})

func corpse_job_opened(clan: String, corpse_type: String, source: String, yield_left: int, closest_px: float) -> void:
	_write({"evt": "corpse_job_opened", "clan": clan, "corpse_type": corpse_type, "source": source, "yield": yield_left, "closest_px": closest_px})

func butcher_deferred(clan: String, reason: String) -> void:
	_write({"evt": "butcher_deferred", "clan": clan, "reason": reason})

func butcher_skipped_own_clan(clan: String) -> void:
	_write({"evt": "butcher_skipped_own_clan", "clan": clan})

func combat_target_switch(npc_name: String, old_target: String, new_target: String, reason: String) -> void:
	_write({"evt": "combat_target_switch", "npc": npc_name, "old_target": old_target, "new_target": new_target, "reason": reason})

func combat_hit(npc_name: String, target_name: String, attacker_clan: String = "", target_clan: String = "", friendly_fire: bool = false) -> void:
	if friendly_fire:
		_friendly_fire_instrumented_hits += 1
	_write({"evt": "combat_hit", "npc": npc_name, "target": target_name, "attacker_clan": attacker_clan, "target_clan": target_clan, "friendly_fire": friendly_fire})

func combat_whiff(npc_name: String, target_name: String, reason: String) -> void:
	_write({"evt": "combat_whiff", "npc": npc_name, "target": target_name, "reason": reason})

func npc_body_incomplete(npc_name: String, npc_type: String, source: String, clan_name: String = "") -> void:
	_write({
		"evt": "npc_body_incomplete",
		"npc": npc_name,
		"type": npc_type,
		"source": source,
		"clan": clan_name,
	})

func npc_body_repaired(npc_name: String, npc_type: String, source: String, clan_name: String = "") -> void:
	_write({
		"evt": "npc_body_repaired",
		"npc": npc_name,
		"type": npc_type,
		"source": source,
		"clan": clan_name,
	})

func stagger_self_blocked(npc_name: String, target_name: String) -> void:
	_write({"evt": "stagger_self_blocked", "npc": npc_name, "target": target_name})

func combat_detection_null(npc_name: String) -> void:
	_write({"evt": "combat_detection_null", "npc": npc_name})

func perception_query(npc_name: String, query_type: String, result_count: int, radius: float = 0.0) -> void:
	if not _enabled or not (_agro_combat_test or _raid_test):
		return
	_write({"evt": "perception_query", "npc": npc_name, "query": query_type, "count": result_count, "radius": radius})

# --- Normal play tuning events ---

func npc_died(npc_name: String, clan_name: String, cause: String) -> void:
	_write({"evt": "npc_died", "npc": npc_name, "clan": clan_name, "cause": cause})


func clan_death(clan_name: String, chunk: Vector2i, reason: String, pos: Vector2) -> void:
	_write({
		"evt": "clan_death",
		"clan": clan_name,
		"chunk_x": chunk.x,
		"chunk_y": chunk.y,
		"reason": reason,
		"x": pos.x,
		"y": pos.y,
	})

func npc_hunger_threshold(npc_name: String, clan_name: String, threshold: int, direction: String, hunger_percent: float) -> void:
	_write({"evt": "npc_hunger_threshold", "npc": npc_name, "clan": clan_name, "threshold": threshold, "direction": direction, "hunger_pct": hunger_percent})

func npc_ate(npc_name: String, clan_name: String, food_type: String, hunger_before: float, hunger_after: float) -> void:
	_write({"evt": "npc_ate", "npc": npc_name, "clan": clan_name, "food": food_type, "before_pct": hunger_before, "after_pct": hunger_after})

func task_no_job(npc_name: String, building_name: String, reason: String, same_clan_count: int) -> void:
	_write({"evt": "task_no_job", "npc": npc_name, "building": building_name, "reason": reason, "same_clan_count": same_clan_count})

func competition_complete(data: Dictionary) -> void:
	var obj: Dictionary = {"evt": "competition_complete"}
	for k in data:
		obj[k] = data[k]
	_write(obj)

# --- Efficiency / unified test events ---

func npc_joined_clan(npc_name: String, clan_name: String, npc_type: String, reason: String = "herded") -> void:
	_write({"evt": "npc_joined_clan", "npc": npc_name, "clan": clan_name, "type": npc_type, "reason": reason})

func gather_completed(npc_name: String, clan_name: String, resource_type: int, amount: int, npc_type: String = "") -> void:
	var res_name: String = ResourceData.get_resource_name(resource_type as ResourceData.ResourceType)
	var obj: Dictionary = {
		"evt": "gather_completed",
		"npc": npc_name,
		"clan": clan_name,
		"resource_type": resource_type,
		"resource": res_name,
		"amount": amount,
	}
	if npc_type != "":
		obj["type"] = npc_type
	_write(obj)

func gather_failed(npc_name: String, clan_name: String, reason: String, resource_type: int = -1, npc_type: String = "") -> void:
	var obj: Dictionary = {
		"evt": "gather_failed",
		"npc": npc_name,
		"clan": clan_name,
		"reason": reason,
	}
	if resource_type >= 0:
		obj["resource_type"] = resource_type
		obj["resource"] = ResourceData.get_resource_name(resource_type as ResourceData.ResourceType)
	if npc_type != "":
		obj["type"] = npc_type
	_write(obj)

func deposit_completed(npc_name: String, clan_name: String, items: Dictionary, total: int, npc_type: String = "") -> void:
	var obj: Dictionary = {
		"evt": "deposit_completed",
		"npc": npc_name,
		"clan": clan_name,
		"items": items,
		"total": total,
	}
	if npc_type != "":
		obj["type"] = npc_type
	_write(obj)


func claim_food_inventory_add(
	clan_name: String,
	source: String,
	resource_type: int,
	amount: int,
	totals: Dictionary,
	extra: Dictionary = {},
	player_owned: bool = false
) -> void:
	if not _enabled:
		return
	var obj: Dictionary = {
		"evt": "claim_food_inventory_add",
		"clan": clan_name,
		"source": source,
		"resource_type": resource_type,
		"resource": ResourceData.get_resource_name(resource_type as ResourceData.ResourceType),
		"amount": amount,
		"pantry": totals,
		"player_owned": player_owned,
	}
	for k in extra:
		obj[k] = extra[k]
	_write(obj)


func claim_food_pantry_snapshot(
	clan_name: String,
	reason: String,
	totals: Dictionary,
	by_source: Dictionary,
	player_owned: bool = false
) -> void:
	if not _enabled:
		return
	_write({
		"evt": "claim_food_pantry_snapshot",
		"clan": clan_name,
		"reason": reason,
		"pantry": totals,
		"by_source": by_source,
		"player_owned": player_owned,
	})

func deposit_failed(npc_name: String, clan_name: String, reason: String, resource_type: int = -1, amount: int = 0) -> void:
	var obj: Dictionary = {
		"evt": "deposit_failed",
		"npc": npc_name,
		"clan": clan_name,
		"reason": reason,
	}
	if resource_type >= 0:
		obj["resource_type"] = resource_type
		obj["resource"] = ResourceData.get_resource_name(resource_type as ResourceData.ResourceType)
	if amount > 0:
		obj["amount"] = amount
	_write(obj)

func task_completed(npc_name: String, clan_name: String, task_type: String, npc_type: String = "") -> void:
	var obj: Dictionary = {
		"evt": "task_completed",
		"npc": npc_name,
		"clan": clan_name,
		"task_type": task_type,
	}
	if npc_type != "":
		obj["type"] = npc_type
	_write(obj)

func task_failed(npc_name: String, clan_name: String, task_type: String, reason: String = "task_failed", npc_type: String = "") -> void:
	var obj: Dictionary = {
		"evt": "task_failed",
		"npc": npc_name,
		"clan": clan_name,
		"task_type": task_type,
		"reason": reason,
	}
	if npc_type != "":
		obj["type"] = npc_type
	_write(obj)

func task_cancel(npc_name: String, npc_type: String, clan_name: String, reason: String) -> void:
	_write({
		"evt": "task_cancel",
		"npc": npc_name,
		"type": npc_type,
		"clan": clan_name,
		"reason": reason,
	})

func npc_productivity_snapshot(
		worker_total: int,
		with_task_job: int,
		idle_worker_no_job: int,
		pct_workers_with_job: float,
		clansman_total: int,
		clansman_with_job: int,
		fsm_states: Dictionary,
		clansman_fsm_states: Dictionary,
		by_clan: Dictionary) -> void:
	_write({
		"evt": "npc_productivity_snapshot",
		"worker_total": worker_total,
		"with_task_job": with_task_job,
		"idle_worker_no_job": idle_worker_no_job,
		"pct_workers_with_job": pct_workers_with_job,
		"clansman_total": clansman_total,
		"clansman_with_job": clansman_with_job,
		"fsm_states": fsm_states,
		"clansman_fsm_states": clansman_fsm_states,
		"by_clan": by_clan,
	})

func gather_no_resource(npc_name: String, clan_name: String, reason: String = "no_resource") -> void:
	_write({"evt": "gather_no_resource", "npc": npc_name, "clan": clan_name, "reason": reason})

func building_placed(
		clan_name: String,
		building_type: int,
		source: String,
		place_pos: Vector2 = Vector2.ZERO,
		builder_npc: String = "") -> void:
	var obj: Dictionary = {
		"evt": "building_placed",
		"clan": clan_name,
		"building_type": building_type,
		"building": ResourceData.get_resource_name(building_type as ResourceData.ResourceType),
		"source": source,
		"x": place_pos.x,
		"y": place_pos.y,
	}
	if builder_npc != "":
		obj["builder"] = builder_npc
	_write(obj)

func milestone_building_placed(clan_name: String, building_type: int, place_pos: Vector2 = Vector2.ZERO) -> void:
	building_placed(clan_name, building_type, "milestone", place_pos)
	_write({"evt": "milestone_building_placed", "clan": clan_name, "building_type": building_type, "x": place_pos.x, "y": place_pos.y})

func land_claim_placed(clan_name: String, x: float, y: float, nearest_dist: float, source: String) -> void:
	"""Placement verification: min distance to existing claims (player or AI)."""
	_write({"evt": "land_claim_placed", "clan": clan_name, "x": x, "y": y, "nearest_dist": nearest_dist, "source": source})


func session_started(mode: String, world_seed: int, player_count: int) -> void:
	_write({"evt": "session_started", "mode": mode, "world_seed": world_seed, "player_count": player_count})


func player_spawned(player_id: int, x: float, y: float, spawn_reason: String) -> void:
	_write({"evt": "player_spawned", "player_id": player_id, "x": x, "y": y, "spawn_reason": spawn_reason})


func player_died(cause: String, extras: Dictionary = {}) -> void:
	var row: Dictionary = {"evt": "player_died", "cause": cause}
	_merge_extras(row, extras)
	_write(row)


func chunk_npc_spawned(
	chunk_x: int,
	chunk_y: int,
	npc_type: String,
	source: String,
	x: float,
	y: float,
	clan_name: String = ""
) -> void:
	var obj: Dictionary = {
		"evt": "chunk_npc_spawned",
		"cx": chunk_x,
		"cy": chunk_y,
		"npc_type": npc_type,
		"source": source,
		"x": x,
		"y": y,
	}
	if clan_name != "":
		obj["clan"] = clan_name
	_write(obj)


func chunk_woman_spawned(chunk_x: int, chunk_y: int, npc_name: String, x: float, y: float) -> void:
	_write({"evt": "chunk_woman_spawned", "cx": chunk_x, "cy": chunk_y, "npc": npc_name, "x": x, "y": y})


func spawn_flow_summary(summary: Dictionary) -> void:
	var obj: Dictionary = {"evt": "spawn_flow_summary"}
	for k in summary.keys():
		obj[k] = summary[k]
	_write(obj)


func settlement_tick_started(clan_name: String, pop: int, food_count: int, wood_count: int) -> void:
	_write({
		"evt": "settlement_tick_started",
		"clan": clan_name,
		"pop": pop,
		"food_count": food_count,
		"wood_count": wood_count,
	})


func settlement_member_fed(clan_name: String, member_id: int, member_type: String, calories_gained: int) -> void:
	_write({
		"evt": "settlement_member_fed",
		"clan": clan_name,
		"member_id": member_id,
		"member_type": member_type,
		"calories_gained": calories_gained,
	})


func settlement_member_starved(clan_name: String, member_id: int, member_type: String, member_name: String = "") -> void:
	var obj: Dictionary = {
		"evt": "settlement_member_starved",
		"clan": clan_name,
		"member_id": member_id,
		"member_type": member_type,
	}
	if member_name != "":
		obj["member_name"] = member_name
	_write(obj)


func settlement_passive_produced(clan_name: String, building_type: String, item_type: int, count: int) -> void:
	_write({
		"evt": "settlement_passive_produced",
		"clan": clan_name,
		"building_type": building_type,
		"item_type": item_type,
		"item": ResourceData.get_resource_name(item_type as ResourceData.ResourceType),
		"count": count,
	})


func settlement_wood_burned(clan_name: String, count: int) -> void:
	_write({"evt": "settlement_wood_burned", "clan": clan_name, "count": count})


func settlement_tick_completed(
	clan_name: String,
	pop_before: int,
	pop_after: int,
	food_before: int,
	food_after: int
) -> void:
	_write({
		"evt": "settlement_tick_completed",
		"clan": clan_name,
		"pop_before": pop_before,
		"pop_after": pop_after,
		"food_before": food_before,
		"food_after": food_after,
	})


func settlement_tick_food_delta(
	clan_name: String,
	pop: int,
	food_before: int,
	food_after: int,
	gathered_count: int,
	consumed_count: int,
	food_days_buffer: float,
	workforce_mode: String
) -> void:
	_write({
		"evt": "settlement_tick_food_delta",
		"clan": clan_name,
		"pop": pop,
		"food_before": food_before,
		"food_after": food_after,
		"food_delta": food_after - food_before,
		"gathered_count": gathered_count,
		"consumed_count": consumed_count,
		"food_days_buffer": snappedf(food_days_buffer, 0.01),
		"workforce_mode": workforce_mode,
	})


func settlement_roster_snapshot(clan_name: String, pop: int, alive: int, dormant: bool) -> void:
	_write({
		"evt": "settlement_roster_snapshot",
		"clan": clan_name,
		"pop": pop,
		"alive": alive,
		"dormant": dormant,
	})


func settlement_gather_completed(
	clan_name: String,
	resource: String,
	count: int,
	biome: String = "",
	carryover: bool = false
) -> void:
	var obj: Dictionary = {
		"evt": "settlement_gather_completed",
		"clan": clan_name,
		"resource": resource,
		"count": count,
	}
	if not biome.is_empty():
		obj["biome"] = biome
	if carryover:
		obj["carryover"] = true
	_write(obj)


func settlement_chunk_depleted(chunk: Vector2i, resource: String, remaining: int) -> void:
	_write({
		"evt": "settlement_chunk_depleted",
		"chunk_x": chunk.x,
		"chunk_y": chunk.y,
		"resource": resource,
		"remaining": remaining,
	})


func settlement_oven_produced(clan_name: String, bread_count: int) -> void:
	_write({
		"evt": "settlement_oven_produced",
		"clan": clan_name,
		"count": bread_count,
	})


func settlement_hunt_completed(clan_name: String, prey_type: String, meat: int, hide: int, bone: int) -> void:
	_write({
		"evt": "settlement_hunt_completed",
		"clan": clan_name,
		"prey_type": prey_type,
		"meat": meat,
		"hide": hide,
		"bone": bone,
	})


func settlement_prey_despawned(clan_name: String, prey_type: String, chunk_x: int, chunk_y: int) -> void:
	_write({
		"evt": "settlement_prey_despawned",
		"clan": clan_name,
		"prey_type": prey_type,
		"chunk_x": chunk_x,
		"chunk_y": chunk_y,
	})


func settlement_hunt_skipped(clan_name: String, reason: String) -> void:
	_write({
		"evt": "settlement_hunt_skipped",
		"clan": clan_name,
		"reason": reason,
	})


func settlement_slaughter_completed(
	clan_name: String,
	animal_type: String,
	animal_name: String,
	meat: int,
	hide: int,
	bone: int
) -> void:
	_write({
		"evt": "settlement_slaughter_completed",
		"clan": clan_name,
		"animal_type": animal_type,
		"animal_name": animal_name,
		"meat": meat,
		"hide": hide,
		"bone": bone,
	})


func livestock_slaughtered(clan_name: String, animal_type: String, animal_name: String) -> void:
	_write({
		"evt": "livestock_slaughtered",
		"clan": clan_name,
		"animal_type": animal_type,
		"animal_name": animal_name,
	})


func settlement_slaughter_skipped(clan_name: String, reason: String) -> void:
	_write({
		"evt": "settlement_slaughter_skipped",
		"clan": clan_name,
		"reason": reason,
	})


func settlement_regen_completed(clan_name: String, resource_key: String, before: int, after: int, cap: int) -> void:
	_write({
		"evt": "settlement_regen_completed",
		"clan": clan_name,
		"resource": resource_key,
		"before": before,
		"after": after,
		"cap": cap,
	})


func settlement_birth(clan_name: String, mother_name: String, baby_name: String, father_name: String) -> void:
	_write({
		"evt": "settlement_birth",
		"clan": clan_name,
		"mother": mother_name,
		"baby": baby_name,
		"father": father_name,
	})


func settlement_pregnancy_started(clan_name: String, mother_name: String, father_name: String) -> void:
	_write({
		"evt": "settlement_pregnancy_started",
		"clan": clan_name,
		"mother": mother_name,
		"father": father_name,
	})


func settlement_pregnancy_cancelled(clan_name: String, mother_name: String, reason: String) -> void:
	_write({
		"evt": "settlement_pregnancy_cancelled",
		"clan": clan_name,
		"mother": mother_name,
		"reason": reason,
	})


func settlement_baby_grew(clan_name: String, baby_name: String) -> void:
	_write({
		"evt": "settlement_baby_grew",
		"clan": clan_name,
		"baby": baby_name,
	})


func settlement_husband_reassigned(
	clan_name: String,
	woman_name: String,
	old_father: String,
	new_father: String,
	reason: String
) -> void:
	_write({
		"evt": "settlement_husband_reassigned",
		"clan": clan_name,
		"woman": woman_name,
		"old_father": old_father,
		"new_father": new_father,
		"reason": reason,
	})


func settlement_birth_blocked(clan_name: String, mother_name: String, reason: String) -> void:
	_write({
		"evt": "settlement_birth_blocked",
		"clan": clan_name,
		"mother": mother_name,
		"reason": reason,
	})


func settlement_claim_dormant(clan_name: String, pop: int, tick_interval_sec: float) -> void:
	_write({
		"evt": "settlement_claim_dormant",
		"clan": clan_name,
		"pop": pop,
		"tick_interval_sec": tick_interval_sec,
	})


func settlement_claim_wake(clan_name: String, pop: int) -> void:
	_write({
		"evt": "settlement_claim_wake",
		"clan": clan_name,
		"pop": pop,
	})


func session_nearby_clan_spawned(
	clan_name: String,
	leader_name: String,
	claim_x: float,
	claim_y: float,
	cave_x: float,
	cave_y: float,
	ring_index: int,
	ring_radius_px: float
) -> void:
	_write({
		"evt": "session_nearby_clan_spawned",
		"clan": clan_name,
		"leader": leader_name,
		"claim_x": claim_x,
		"claim_y": claim_y,
		"cave_x": cave_x,
		"cave_y": cave_y,
		"ring_index": ring_index,
		"ring_radius_px": ring_radius_px,
	})


func clan_compare(row: Dictionary) -> void:
	var out: Dictionary = {"evt": "clan_compare"}
	for k in row:
		out[k] = row[k]
	_write(out)


func ai_clan_snapshot(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "ai_clan_snapshot"}
	for k in payload:
		row[k] = payload[k]
	_write(row)


func ai_clan_repro(payload: Dictionary) -> void:
	var row: Dictionary = {"evt": "ai_clan_repro"}
	for k in payload:
		row[k] = payload[k]
	_write(row)


func session_nearby_clans_complete(count: int, ring_radius_px: float, player_x: float, player_y: float) -> void:
	_write({
		"evt": "session_nearby_clans_complete",
		"count": count,
		"ring_radius_px": ring_radius_px,
		"player_x": player_x,
		"player_y": player_y,
	})


func settlement_roster_detail(clan_name: String, members: Array, dormant: bool) -> void:
	_write({
		"evt": "settlement_roster_detail",
		"clan": clan_name,
		"dormant": dormant,
		"members": members,
	})


func phase7_playtest_briefing(clan_name: String, pregnancy_sec: float, tick_interval_sec: float) -> void:
	_write({
		"evt": "phase7_playtest_briefing",
		"clan": clan_name,
		"test": "off_screen_settlement_sim",
		"steps": [
			"Stay at claim until on-screen pregnancy/birth (baby_spawned) or check Living Hut",
			"Walk far outside claim until settlement_claim_dormant",
			"Wait 45-60s for settlement_tick_started on dormant claim",
			"Return — look for settlement_claim_wake and new babies/clansmen",
		],
		"watch_events": [
			"settlement_claim_dormant",
			"settlement_tick_started",
			"settlement_pregnancy_started",
			"settlement_birth",
			"settlement_baby_grew",
			"settlement_husband_reassigned",
			"settlement_claim_wake",
			"baby_spawned",
		],
		"pregnancy_sec": pregnancy_sec,
		"tick_interval_sec": tick_interval_sec,
	})


func baby_pregnancy_started(clan_name: String, npc_name: String, father_name: String, source: String = "live") -> void:
	_write({
		"evt": "baby_pregnancy_started",
		"clan": clan_name,
		"npc": npc_name,
		"father": father_name,
		"source": source,
	})


func baby_spawned(clan_name: String, mother_name: String, father_name: String, slot_count: int = -1, cap_breakdown: Dictionary = {}) -> void:
	var obj: Dictionary = {"evt": "baby_spawned", "clan": clan_name, "mother": mother_name, "father": father_name}
	if slot_count >= 0:
		obj["slot_count"] = slot_count
	if not cap_breakdown.is_empty():
		obj["baby_cap"] = cap_breakdown
	_write(obj)


func baby_cap_snapshot(clan_name: String, breakdown: Dictionary) -> void:
	_write({"evt": "baby_cap_snapshot", "clan": clan_name, "breakdown": breakdown})


func baby_pregnancy_blocked(clan_name: String, npc_name: String, reason: String, breakdown: Dictionary = {}) -> void:
	var obj := {"evt": "baby_pregnancy_blocked", "clan": clan_name, "npc": npc_name, "reason": reason}
	if not breakdown.is_empty():
		obj["breakdown"] = breakdown
	_write(obj)


func baby_pregnancy_cancelled(clan_name: String, npc_name: String, reason: String, buffer_days: float = -1.0) -> void:
	var obj := {"evt": "baby_pregnancy_cancelled", "clan": clan_name, "npc": npc_name, "reason": reason}
	if buffer_days >= 0.0:
		obj["buffer_days"] = buffer_days
	_write(obj)


func baby_pregnancy_frozen(clan_name: String, npc_name: String, timer: float) -> void:
	_write({"evt": "baby_pregnancy_frozen", "clan": clan_name, "npc": npc_name, "timer": timer})


func baby_pregnancy_resumed(clan_name: String, npc_name: String, timer: float) -> void:
	_write({"evt": "baby_pregnancy_resumed", "clan": clan_name, "npc": npc_name, "timer": timer})


func repro_gate(payload: Dictionary) -> void:
	var obj: Dictionary = payload.duplicate()
	obj["evt"] = "repro_gate"
	_write(obj)

func baby_grew_to_clansman(npc_name: String, clan_name: String, source: String = "timer") -> void:
	_write({"evt": "baby_grew_to_clansman", "npc": npc_name, "clan": clan_name, "source": source})

# --- ClanBrain eval (NPC / territory integration JSONL gates) ---
func clan_brain_eval(clan_name: String, metrics: Dictionary) -> void:
	var obj := {"evt": "clan_brain_eval", "clan": clan_name}
	for k in metrics.keys():
		obj[k] = metrics[k]
	_write(obj)


func productivity_report(
	clan_name: String,
	food_rate: float,
	herd_rate: float,
	population: int,
	food_days_buffer: float,
	calories_in_storage: int = 0,
	calories_daily_need: int = 0,
	calories_days_buffer: float = 0.0
) -> void:
	_write({
		"evt": "productivity_report",
		"clan": clan_name,
		"food_rate": snappedf(food_rate, 0.01),
		"herd_rate": snappedf(herd_rate, 0.01),
		"population": population,
		"food_days_buffer": snappedf(food_days_buffer, 0.1),
		"calories_in_storage": calories_in_storage,
		"calories_daily_need": calories_daily_need,
		"calories_days_buffer": snappedf(calories_days_buffer, 0.1),
	})


func simulation_tick(game_time: float, tick_interval_seconds: float, ticks_per_sim_day: int) -> void:
	_write({
		"evt": "simulation_tick",
		"game_time": snappedf(game_time, 0.01),
		"tick_interval_seconds": tick_interval_seconds,
		"ticks_per_sim_day": ticks_per_sim_day,
	})

func clan_brain_food_ratio(clan_name: String, food_total: int, population: int, target: int, ratio: float) -> void:
	_write({
		"evt": "clan_brain_food_ratio",
		"clan": clan_name,
		"food_total": food_total,
		"population": population,
		"target": target,
		"ratio": ratio,
	})

func clan_brain_quota_update(clan_name: String, defender_quota: int, searcher_quota: int, cavemen_count: int, alert_level_str: String) -> void:
	_write({
		"evt": "clan_brain_quota_update",
		"clan": clan_name,
		"defender_quota": defender_quota,
		"searcher_quota": searcher_quota,
		"cavemen": cavemen_count,
		"alert_level": alert_level_str,
	})

func clan_brain_invariant_failed(clan_name: String, message: String) -> void:
	_write({"evt": "clan_brain_invariant_failed", "clan": clan_name, "message": message})

func survival_mode_changed(clan_name: String, entered: bool, population: int) -> void:
	_write({"evt": "survival_mode_changed", "clan": clan_name, "entered": entered, "population": population})

# --- Production economy (ClanBrain work requests + passive buildings) ---

func production_allocation_eval(
	clan_name: String,
	abundance: Dictionary,
	selected_chains: Array,
	pending_requests: int
) -> void:
	var obj := {
		"evt": "production_allocation_eval",
		"clan": clan_name,
		"pending_requests": pending_requests,
		"selected_chains": selected_chains,
	}
	for k in abundance:
		obj["abundance_" + str(k)] = abundance[k]
	_write(obj)

func camp_park_event(evt_name: String, clan_name: String, chunk_x: int, chunk_y: int, woke_known: bool = false, woke: bool = false) -> void:
	var row := {
		"evt": evt_name,
		"clan": clan_name,
		"chunk_x": chunk_x,
		"chunk_y": chunk_y,
	}
	if woke_known:
		row["woke"] = woke
	_write(row)


func camp_tick(clan_name: String, owed_sec: float, slices: int, accum_sec: float, parked_count: int) -> void:
	_write({
		"evt": "camp_tick",
		"clan": clan_name,
		"owed_sec": snappedf(owed_sec, 0.001),
		"slices": slices,
		"accum_sec": snappedf(accum_sec, 0.001),
		"parked_count": parked_count,
	})


func camp_materialize(clan_name: String, spawned: int, still_missing: int, babies_waiting: int, hut_fallback: int) -> void:
	_write({
		"evt": "camp_materialize",
		"clan": clan_name,
		"spawned": spawned,
		"still_missing": still_missing,
		"babies_waiting": babies_waiting,
		"hut_fallback": hut_fallback,
	})


func camp_dormant_refused(clan_name: String) -> void:
	_write({
		"evt": "camp_dormant_refused",
		"clan": clan_name,
	})


func hut_carry_transfer(mode: String, kind: String, item_type: int, qty: int, phase: String = "") -> void:
	if qty <= 0:
		return
	_write({
		"evt": "hut_carry_transfer",
		"mode": mode,
		"hut_kind": kind,
		"item_type": item_type,
		"qty": qty,
		"phase": phase,
	})


func work_request_issued(
	clan_name: String,
	request_id: int,
	request_type: String,
	chain_id: String,
	building_type: int
) -> void:
	_write({
		"evt": "work_request_issued",
		"clan": clan_name,
		"request_id": request_id,
		"request_type": request_type,
		"chain_id": chain_id,
		"building_type": building_type,
	})

func work_request_claimed(clan_name: String, request_id: int, npc_name: String, chain_id: String, request_type: String) -> void:
	_write({
		"evt": "work_request_claimed",
		"clan": clan_name,
		"request_id": request_id,
		"npc": npc_name,
		"chain_id": chain_id,
		"request_type": request_type,
	})

func work_request_completed(clan_name: String, request_id: int, chain_id: String, request_type: String, npc_name: String = "") -> void:
	var obj := {
		"evt": "work_request_completed",
		"clan": clan_name,
		"request_id": request_id,
		"chain_id": chain_id,
		"request_type": request_type,
	}
	if npc_name != "":
		obj["npc"] = npc_name
	_write(obj)

func work_request_released(clan_name: String, request_id: int, reason: String = "") -> void:
	var obj := {
		"evt": "work_request_released",
		"clan": clan_name,
		"request_id": request_id,
	}
	if reason != "":
		obj["reason"] = reason
	_write(obj)

func work_request_expired(clan_name: String, request_id: int, chain_id: String, request_type: String) -> void:
	_write({
		"evt": "work_request_expired",
		"clan": clan_name,
		"request_id": request_id,
		"chain_id": chain_id,
		"request_type": request_type,
	})


# --- Build Request Events (milestone construction by clansmen) ---

func build_request_queued(clan_name: String, request_id: int, building_type: int, build_pos: Vector2, reason: String) -> void:
	_write({
		"evt": "build_request_queued",
		"clan": clan_name,
		"request_id": request_id,
		"building_type": building_type,
		"x": build_pos.x,
		"y": build_pos.y,
		"reason": reason,
	})


func build_request_claimed(clan_name: String, request_id: int, building_type: int, npc_name: String) -> void:
	_write({
		"evt": "build_request_claimed",
		"clan": clan_name,
		"request_id": request_id,
		"building_type": building_type,
		"npc": npc_name,
	})


func build_milestone_completed(clan_name: String, request_id: int, building_type: int, npc_name: String, duration_sec: float) -> void:
	_write({
		"evt": "build_milestone_completed",
		"clan": clan_name,
		"request_id": request_id,
		"building_type": building_type,
		"npc": npc_name,
		"duration_sec": duration_sec,
	})


func build_milestone_released(clan_name: String, request_id: int, building_type: int, reason: String) -> void:
	var obj := {
		"evt": "build_milestone_released",
		"clan": clan_name,
		"request_id": request_id,
		"building_type": building_type,
	}
	if reason != "":
		obj["reason"] = reason
	_write(obj)


func build_milestone_aborted(clan_name: String, request_id: int, building_type: int, reason: String, phase: String = "") -> void:
	var obj := {
		"evt": "build_milestone_aborted",
		"clan": clan_name,
		"request_id": request_id,
		"building_type": building_type,
		"reason": reason,
	}
	if phase != "":
		obj["phase"] = phase
	_write(obj)


func production_output(
	clan_name: String,
	building_type: int,
	output_type: int,
	quantity: int,
	passive: bool
) -> void:
	_write({
		"evt": "production_output",
		"clan": clan_name,
		"building_type": building_type,
		"output_type": output_type,
		"quantity": quantity,
		"passive": passive,
	})

func campfire_passive_cooked(clan_name: String, quantity: int = 1) -> void:
	_write({
		"evt": "campfire_passive_cooked",
		"clan": clan_name,
		"quantity": quantity,
		"output_type": ResourceData.ResourceType.COOKED_MEAT,
	})

func npc_stuck_state_escaped(npc_name: String, from_state: String, elapsed_sec: float) -> void:
	_write({"evt": "npc_stuck_state_escaped", "npc": npc_name, "from": from_state, "elapsed_sec": elapsed_sec})

func hunt_prey_killed(clan_name: String, prey_type: String, killer_name: String) -> void:
	_write({"evt": "hunt_prey_killed", "clan": clan_name, "prey_type": prey_type, "killer": killer_name})

func raid_completed(attacker_clan: String, reason: String, duration_sec: float, target_clan: String = "") -> void:
	var d := {"evt": "raid_completed", "attacker_clan": attacker_clan, "reason": reason, "duration_sec": duration_sec}
	if target_clan != "":
		d["target_clan"] = target_clan
	_write(d)

# --- Raid test events (ClanBrain / RaidState) ---

func raid_evaluated(clan_name: String, score: float, score_breakdown: Dictionary) -> void:
	var obj: Dictionary = {"evt": "raid_evaluated", "clan": clan_name, "score": score}
	for k in score_breakdown:
		obj[k] = score_breakdown[k]
	_write(obj)

func raid_started(attacker_clan: String, target_clan: String) -> void:
	_write({"evt": "raid_started", "attacker_clan": attacker_clan, "target_clan": target_clan})

func raid_motive_skip(clan_name: String, reason: String, detail: String = "") -> void:
	var obj := {"evt": "raid_motive_skip", "clan": clan_name, "reason": reason}
	if detail != "":
		obj["detail"] = detail
	_write(obj)

func raid_motive_start(clan_name: String, why: String, goal: String, target_clan: String) -> void:
	_write({"evt": "raid_motive_start", "clan": clan_name, "why": why, "goal": goal, "target_clan": target_clan})

func raid_goal(clan_name: String, goal: String, building: String) -> void:
	_write({"evt": "raid_goal", "clan": clan_name, "goal": goal, "building": building})

func raid_goal_done(clan_name: String, goal: String, why: String) -> void:
	_write({"evt": "raid_goal_done", "clan": clan_name, "goal": goal, "why": why})

func raid_building_down(clan_name: String, goal: String) -> void:
	_write({"evt": "raid_building_down", "clan": clan_name, "goal": goal})

func raid_wrong(clan_name: String, enemy_clan: String, kind: String) -> void:
	_write({"evt": "raid_wrong", "clan": clan_name, "enemy": enemy_clan, "kind": kind})

func raid_capture(attacker_clan: String, victim_clan: String, prize: String, prize_type: String) -> void:
	_write({"evt": "raid_capture", "attacker": attacker_clan, "victim": victim_clan, "prize": prize, "type": prize_type})

func raid_capture_fail(clan_name: String, reason: String, prize: String = "") -> void:
	var obj := {"evt": "raid_capture_fail", "clan": clan_name, "reason": reason}
	if prize != "":
		obj["prize"] = prize
	_write(obj)

func raid_prize(clan_name: String, prize: String, state: String, why: String) -> void:
	_write({"evt": "raid_prize", "clan": clan_name, "prize": prize, "state": state, "why": why})

func raid_goal_fail(clan_name: String, goal: String, reason: String) -> void:
	_write({"evt": "raid_goal_fail", "clan": clan_name, "goal": goal, "reason": reason})

func raid_food(clan_name: String, phase: String) -> void:
	_write({"evt": "raid_food", "clan": clan_name, "phase": phase})

# --- Hunt + butcher pipeline (ClanBrain / HuntState / ButcherTask) ---

func hunt_started(clan_name: String, prey_type: String, hunter_quota: int, need_pressure: float = 0.0, meat_count: int = -1, hide_count: int = -1) -> void:
	var obj := {
		"evt": "hunt_started",
		"clan": clan_name,
		"prey": prey_type,
		"quota": hunter_quota,
		"need_pressure": need_pressure,
		"meat_count": meat_count,
		"hide_count": hide_count,
	}
	_write(obj)

func hunt_joined(npc_name: String, hunt_phase: String) -> void:
	_write({"evt": "hunt_joined", "npc": npc_name, "hunt_phase": hunt_phase})

func hunt_phase_changed(clan_name: String, old_phase: String, new_phase: String) -> void:
	_write({"evt": "hunt_phase_changed", "clan": clan_name, "from": old_phase, "to": new_phase})

func hunt_completed(clan_name: String, reason: String, duration_sec: float) -> void:
	_write({"evt": "hunt_completed", "clan": clan_name, "reason": reason, "duration_sec": duration_sec})

func hunt_aborted(clan_name: String, reason: String) -> void:
	_write({"evt": "hunt_aborted", "clan": clan_name, "reason": reason})

func hunt_butcher_started(npc_name: String, corpse_type: String, meat_rem: int, hide_rem: int, bone_rem: int) -> void:
	_write({
		"evt": "hunt_butcher_started",
		"npc": npc_name,
		"corpse_type": corpse_type,
		"meat_rem": meat_rem,
		"hide_rem": hide_rem,
		"bone_rem": bone_rem,
	})

func hunt_butcher_extract(npc_name: String, corpse_type: String, resource_name: String, resource_type_int: int, amount: int) -> void:
	_write({
		"evt": "hunt_butcher_extract",
		"npc": npc_name,
		"corpse_type": corpse_type,
		"resource": resource_name,
		"resource_type": resource_type_int,
		"amount": amount,
	})

func hunt_butcher_empty(npc_name: String) -> void:
	_write({"evt": "hunt_butcher_empty", "npc": npc_name})

func hunt_butcher_complete(npc_name: String, corpse_type: String, meat_gained: int, hide_gained: int, bone_gained: int, reason: String) -> void:
	_write({
		"evt": "hunt_butcher_complete",
		"npc": npc_name,
		"corpse_type": corpse_type,
		"meat_gained": meat_gained,
		"hide_gained": hide_gained,
		"bone_gained": bone_gained,
		"reason": reason,
	})

func hunt_prey_escaped(clan_name: String, prey_type: String, reason: String) -> void:
	_write({"evt": "hunt_prey_escaped", "clan": clan_name, "prey_type": prey_type, "reason": reason})

func hunt_deposit(npc_name: String, items_deposited: Dictionary, hunt_units_before_deposit: int) -> void:
	var obj := {
		"evt": "hunt_deposit",
		"npc": npc_name,
		"hunt_units": hunt_units_before_deposit,
	}
	for k in items_deposited:
		obj[k] = items_deposited[k]
	_write(obj)

func raid_joined(npc_name: String, raid_phase: String) -> void:
	_write({"evt": "raid_joined", "npc": npc_name, "raid_phase": raid_phase})

func raid_aborted(clan_name: String, reason: String) -> void:
	_write({"evt": "raid_aborted", "clan": clan_name, "reason": reason})

func war_horn_triggered(clan_name: String, clansmen_rallied: int, near_claim: bool) -> void:
	_write({"evt": "war_horn_triggered", "clan": clan_name, "clansmen_rallied": clansmen_rallied, "near_claim": near_claim})

## Player-ordered clansman follow (RTS / context menu / drag); source = context_menu | drag_to_player | war_horn
func ordered_follow_started(npc_name: String, mode: String, source: String) -> void:
	_write({"evt": "ordered_follow_started", "npc": npc_name, "mode": mode, "source": source})

func ordered_follow_cleared(follower_count: int) -> void:
	_write({"evt": "ordered_follow_cleared", "follower_count": follower_count})

## Stance HUD (Follow/Guard/Attack) — does not by itself start follow; logs mode change on selected units
func stance_hud_set(npc_name: String, mode: String) -> void:
	_write({"evt": "stance_hud_set", "npc": npc_name, "mode": mode})

## Right-click context menu (debug campfire vs flag: player_clan_known false => only INFO on NPCs)
func context_menu_opened(target_type: String, option_ids: Array, player_clan_known: bool) -> void:
	_write({"evt": "context_menu_opened", "target_type": target_type, "option_ids": option_ids, "player_clan_known": player_clan_known})

## RTS drag box finished; added_count 0 often means no Flag claim for clan resolution
func selection_box_completed(added_count: int, player_clan_known: bool) -> void:
	_write({"evt": "selection_box_completed", "added_count": added_count, "player_clan_known": player_clan_known})

## _set_ordered_follow returned early (invalid npc / missing herd fields)
func ordered_follow_blocked(reason: String) -> void:
	_write({"evt": "ordered_follow_blocked", "reason": reason})

# ─── RTS clansman state events ────────────────────────────────────────────────

## Clansman entered herd/follow state (ordered follow only)
func clansman_follow_entered(npc_name: String, mode: String, slot: int, count: int, speed_mult: float) -> void:
	_write({"evt": "clansman_follow_entered", "npc": npc_name, "mode": mode, "slot": slot, "count": count, "speed_mult": speed_mult})

## Clansman exited herd/follow state — why it left
func clansman_follow_exited(npc_name: String, mode: String, reason: String) -> void:
	_write({"evt": "clansman_follow_exited", "npc": npc_name, "mode": mode, "reason": reason})

## Formation mode changed while already following (HUD button)
func clansman_mode_changed(npc_name: String, old_mode: String, new_mode: String) -> void:
	_write({"evt": "clansman_mode_changed", "npc": npc_name, "from": old_mode, "to": new_mode})

## Speed multiplier applied this frame (throttled — only on change)
func clansman_speed_set(npc_name: String, mode: String, mult: float) -> void:
	_write({"evt": "clansman_speed_set", "npc": npc_name, "mode": mode, "mult": mult})

## Clansman entered defend state
func clansman_defend_entered(npc_name: String, claim_name: String, angle: float, index: int, total: int) -> void:
	_write({"evt": "clansman_defend_entered", "npc": npc_name, "claim": claim_name, "angle": angle, "index": index, "total": total})

## Clansman left defend state
func clansman_defend_exited(npc_name: String, claim_name: String, reason: String) -> void:
	_write({"evt": "clansman_defend_exited", "npc": npc_name, "claim": claim_name, "reason": reason})

## Combat entry blocked by stance agro threshold
func clansman_combat_blocked(npc_name: String, mode: String, agro: float, threshold: float) -> void:
	_write({"evt": "clansman_combat_blocked", "npc": npc_name, "mode": mode, "agro": agro, "threshold": threshold})

## Clansman disengaged because pursuit leash exceeded
func clansman_leash_break(npc_name: String, mode: String, dist: float, max_dist: float) -> void:
	_write({"evt": "clansman_leash_break", "npc": npc_name, "mode": mode, "dist": dist, "max_dist": max_dist})

## Agro reset after combat exit
func clansman_agro_reset(npc_name: String, mode: String, new_agro: float) -> void:
	_write({"evt": "clansman_agro_reset", "npc": npc_name, "mode": mode, "new_agro": new_agro})

## Per-snapshot RTS follower summary (one entry per ordered follower)
func clansman_rts_snapshot(followers: Array) -> void:
	"""followers: Array of {npc, mode, state, speed_mult, slot, count, dist_to_leader}"""
	if followers.is_empty():
		return
	_write({"evt": "clansman_rts_snapshot", "followers": followers})

## Player gathering diagnostics (berry bushes, trees, etc.). Requires --playtest-capture (or other capture flags).
## Payload should include evt: gather_* and placement fields from GatherableResource._gather_diagnostic_payload().
func gather_diagnostic(payload: Dictionary) -> void:
	if not _enabled or payload.is_empty():
		return
	_write(payload)

## Formation position tick — logged every update_interval per ordered clansman
## slot_target: world position of assigned formation slot
## actual_pos: npc world position
## leader_pos: leader world position
## offset: actual_pos - leader_pos (relative vector, tells you where NPC is vs leader)
## slot_offset: slot_target - leader_pos (where they SHOULD be vs leader)
## dist_to_slot: distance between actual_pos and slot_target
## facing: leader facing direction used for formation geometry
func clansman_formation_tick(
		npc_name: String, mode: String, slot: int, count: int,
		actual_x: float, actual_y: float,
		slot_x: float, slot_y: float,
		leader_x: float, leader_y: float,
		dist_to_slot: float, facing_x: float, facing_y: float,
		speed_mult: float) -> void:
	_write({
		"evt": "clansman_formation_tick",
		"npc": npc_name, "mode": mode, "slot": slot, "count": count,
		"ax": snappedf(actual_x, 1.0), "ay": snappedf(actual_y, 1.0),
		"sx": snappedf(slot_x, 1.0), "sy": snappedf(slot_y, 1.0),
		"lx": snappedf(leader_x, 1.0), "ly": snappedf(leader_y, 1.0),
		"d2slot": snappedf(dist_to_slot, 1.0),
		"fx": snappedf(facing_x, 0.01), "fy": snappedf(facing_y, 0.01),
		"spd": snappedf(speed_mult, 0.01)
	})

## F5 / --rts-playtest-spawn: player-owned claim + 5 same-clan clansmen for RTS validation (JSONL when capture on)
func rts_playtest_pack_spawned(clan_name: String, claim_x: float, claim_y: float, nearest_dist: float, source: String, npc_names: Array) -> void:
	var obj: Dictionary = {
		"evt": "rts_playtest_pack_spawned",
		"clan": clan_name,
		"x": claim_x,
		"y": claim_y,
		"nearest_dist": nearest_dist,
		"source": source,
		"clansmen": npc_names,
		"count": npc_names.size()
	}
	_write(obj)

func gather_empty_switch(npc_name: String, resource_type: int, reason: String, clan_name: String = "") -> void:
	var obj: Dictionary = {"evt": "gather_empty_switch", "npc": npc_name, "resource_type": resource_type, "reason": reason}
	if clan_name != "":
		obj["clan"] = clan_name
	if resource_type >= 0:
		obj["resource"] = ResourceData.get_resource_name(resource_type as ResourceData.ResourceType)
	_write(obj)

# --- Campfire events ---

func campfire_opened(clan_name: String, slot_count: int = -1) -> void:
	var obj: Dictionary = {"evt": "campfire_opened", "clan": clan_name}
	if slot_count >= 0:
		obj["slot_count"] = slot_count
	_write(obj)

func campfire_placed(clan_name: String, x: float = 0.0, y: float = 0.0) -> void:
	_write({"evt": "campfire_placed", "clan": clan_name, "x": x, "y": y})

func campfire_upgraded(clan_name: String) -> void:
	_write({"evt": "campfire_upgraded", "clan": clan_name})

func campfire_despawned(clan_name: String, reason: String = "") -> void:
	_write({"evt": "campfire_despawned", "clan": clan_name, "reason": reason})

func campfire_fire_toggled(clan_name: String, fire_on: bool) -> void:
	_write({"evt": "campfire_fire_toggled", "clan": clan_name, "fire_on": fire_on})

func campfire_building_built(clan_name: String, building_type: int) -> void:
	building_placed(clan_name, building_type, "campfire", Vector2.ZERO)
	_write({"evt": "campfire_building_built", "clan": clan_name, "building_type": building_type})

func end_raid_test() -> void:
	"""Call before quit when raid test: write test_run_ended_raid, flush."""
	if not _enabled or not _raid_test:
		return
	_write({"evt": "test_run_ended_raid"})
	if _file and _file.is_open():
		_file.flush()

# --- Periodic snapshot ---

func _process(_delta: float) -> void:
	if not _enabled:
		return
	var now = Time.get_ticks_msec() / 1000.0
	if now - _last_snapshot_time >= _snapshot_interval:
		_last_snapshot_time = now
		if _hunt_watch:
			return
		_capture_snapshot()
		_capture_repro_health()

# Matches ClanBrain.StrategicState order (PEACEFUL..RECOVERING) for snapshot labels only
const _BRAIN_STRATEGIC_NAMES: Array = ["PEACEFUL", "DEFENSIVE", "AGGRESSIVE", "RAIDING", "RECOVERING"]


func _capture_snapshot() -> void:
	var tree = get_tree()
	if not tree:
		return
	var npcs = tree.get_nodes_in_group("npcs")
	var in_herd_wildnpc: Array = []
	var herdable_wild: int = 0
	var total_herded_count: int = 0
	var in_combat_count: int = 0
	var in_flee_count: int = 0
	var pile_counts: Dictionary = {}
	var pile_names: Dictionary = {}
	var targeting_player: int = 0
	var rout_sum: float = 0.0
	var rout_n: int = 0
	var rout_max: float = 0.0
	var combat_brav_sum: float = 0.0
	var combat_brav_n: int = 0
	var ally_combat_violations: int = 0
	var ally_combat_samples: Array = []
	const MAX_ALLY_COMBAT_SAMPLES: int = 12
	var alive_count: int = 0
	# Global FSM distribution (efficiency / idle vs work)
	var state_counts: Dictionary = {}
	# AI fighters only (exclude player character) — caveman vs clansman for tuning
	var ai_caveman_states: Dictionary = {}
	var ai_clansman_states: Dictionary = {}
	var npc_probes: Array = []
	const MAX_NPC_PROBE: int = 64
	const _PROBE_TYPES: Array = ["caveman", "clansman", "woman", "sheep", "goat", "deer", "mammoth"]
	# Player is not in group "npcs" — add one row for distance-to-AI analysis
	var pnode: Node = tree.get_first_node_in_group("player")
	var player_dead: bool = pnode != null and is_instance_valid(pnode) and pnode.has_method("is_dead") and pnode.is_dead()
	var player_hp: int = -1
	var player_max_hp: int = -1
	if pnode and is_instance_valid(pnode):
		var phc_n: Node = pnode.get_node_or_null("HealthComponent")
		if phc_n:
			player_hp = int(phc_n.get("current_hp")) if phc_n.get("current_hp") != null else -1
			player_max_hp = int(phc_n.get("max_hp")) if phc_n.get("max_hp") != null else -1
	if pnode and is_instance_valid(pnode) and not player_dead:
		var vp: Vector2 = Vector2.ZERO
		if pnode is CharacterBody2D:
			vp = (pnode as CharacterBody2D).velocity
		var pclan: String = str(pnode.get("clan_name")) if pnode.get("clan_name") != null else ""
		var phc: int = int(pnode.get("herded_count")) if pnode.get("herded_count") != null else 0
		npc_probes.append({
			"name": "Player",
			"type": "player",
			"clan": pclan,
			"state": "-",
			"x": snappedf(pnode.global_position.x, 1),
			"y": snappedf(pnode.global_position.y, 1),
			"v": snappedf(vp.length(), 1),
			"herded_count": phc,
			"is_herded": pnode.get("is_herded") == true,
			"follow_ordered": pnode.get("follow_is_ordered") == true,
			"herder": "",
		})
	for n in npcs:
		if not is_instance_valid(n):
			continue
		var fsm = n.get("fsm")
		var state = ""
		if fsm:
			state = fsm.get_current_state_name() if fsm.has_method("get_current_state_name") else ""
		var is_dead: bool = n.has_method("is_dead") and n.is_dead()
		var nt_f: String = str(n.get("npc_type")) if n.get("npc_type") != null else ""
		if not is_dead:
			alive_count += 1
			var st_count: String = state if state != "" else "unknown"
			state_counts[st_count] = state_counts.get(st_count, 0) + 1
			var is_player_char: bool = n.is_in_group("player")
			if not is_player_char:
				if nt_f == "caveman":
					ai_caveman_states[st_count] = ai_caveman_states.get(st_count, 0) + 1
				elif nt_f == "clansman":
					ai_clansman_states[st_count] = ai_clansman_states.get(st_count, 0) + 1
		if state == "flee_combat" and not is_dead:
			in_flee_count += 1
		if not is_dead and (nt_f == "caveman" or nt_f == "clansman"):
			var rm_s: float = float(n.get("rout_meter")) if n.get("rout_meter") != null else 0.0
			rout_sum += rm_s
			rout_n += 1
			if rm_s > rout_max:
				rout_max = rm_s
		if state == "combat" and not is_dead:
			in_combat_count += 1
			var bvar: Variant = n.get("bravery")
			if bvar != null and float(bvar) >= 0.0:
				combat_brav_sum += float(bvar)
				combat_brav_n += 1
			var ct = n.get("combat_target")
			if ct != null and is_instance_valid(ct):
				var tid: int = ct.get_instance_id()
				pile_counts[tid] = int(pile_counts.get(tid, 0)) + 1
				if not pile_names.has(tid):
					var tnm_p: String = "?"
					if ct.get("npc_name") != null:
						tnm_p = str(ct.get("npc_name"))
					elif ct.is_in_group("player"):
						tnm_p = "Player"
					else:
						tnm_p = str(ct.name)
					pile_names[tid] = tnm_p
				if ct.is_in_group("player"):
					targeting_player += 1
			if ct != null and is_instance_valid(ct) and CombatAllyCheck.is_ally(n, ct):
				ally_combat_violations += 1
				if ally_combat_samples.size() < MAX_ALLY_COMBAT_SAMPLES:
					var tnm: String = "?"
					if ct is NPCBase:
						tnm = (ct as NPCBase).npc_name
					elif ct.is_in_group("player"):
						tnm = "Player"
					elif ct.get("npc_name") != null:
						tnm = str(ct.get("npc_name"))
					ally_combat_samples.append({
						"attacker": str(n.get("npc_name")) if n.get("npc_name") != null else str(n.name),
						"target": tnm,
						"attacker_clan": str(n.get("clan_name")) if n.get("clan_name") != null else "",
					})
		if state == "herd_wildnpc":
			var hc = n.get("herded_count") as int if n.get("herded_count") != null else 0
			in_herd_wildnpc.append({"npc": n.get("npc_name") if n else "?", "herded_count": hc})
			total_herded_count += hc
		var nt = n.get("npc_type") as String if n.get("npc_type") != null else ""
		if nt in ["woman", "sheep", "goat"]:
			var clan = n.get("clan_name") as String if n.get("clan_name") != null else ""
			if clan == "" and (not n.has_method("is_dead") or not n.is_dead()):
				herdable_wild += 1
		# Periodic world probe: real positions + velocity (unlike ai_clans which uses claim origin)
		if npc_probes.size() < MAX_NPC_PROBE and not is_dead:
			var nt_p: String = str(n.get("npc_type")) if n.get("npc_type") != null else ""
			if n.is_in_group("player"):
				nt_p = "player"
			elif not (nt_p in _PROBE_TYPES):
				nt_p = ""
			if nt_p != "":
				var vel_len: float = 0.0
				if n is CharacterBody2D:
					vel_len = (n as CharacterBody2D).velocity.length()
				var hname: String = ""
				var hr = n.get("herder")
				if hr != null and is_instance_valid(hr):
					var nnh = hr.get("npc_name")
					hname = str(nnh) if nnh != null else str(hr.name)
				var cnm: String = str(n.get("clan_name")) if n.get("clan_name") != null else ""
				var prow: Dictionary = {
					"name": str(n.get("npc_name")) if n.get("npc_name") != null else str(n.name),
					"type": nt_p,
					"clan": cnm,
					"state": state if state != "" else "?",
					"x": snappedf(n.global_position.x, 1),
					"y": snappedf(n.global_position.y, 1),
					"v": snappedf(vel_len, 1),
					"herded_count": int(n.get("herded_count")) if n.get("herded_count") != null else 0,
					"is_herded": n.get("is_herded") == true,
					"follow_ordered": n.get("follow_is_ordered") == true,
					"herder": hname,
				}
				# Combat stability (analyzer: frozen-in-combat, agro readout alongside motion)
				if (state == "combat" or state == "flee_combat") and (nt_p == "caveman" or nt_p == "clansman"):
					var am_raw: Variant = n.get("agro_meter")
					prow["agro"] = snappedf(float(am_raw) if am_raw != null else 0.0, 1)
					var ct_p: Variant = n.get("combat_target")
					var ctd: float = -1.0
					if ct_p is Node2D and is_instance_valid(ct_p):
						ctd = n.global_position.distance_to((ct_p as Node2D).global_position)
					prow["ctl_d"] = snappedf(ctd, 1)
					prow["c_lock"] = n.get("combat_locked") == true
					var sc_raw: Variant = n.get("_distance_based_update_scale")
					prow["fsm_thr"] = snappedf(float(sc_raw) if sc_raw != null else 1.0, 3)
				if n.get("migration_active") != null:
					prow["mig_act"] = n.get("migration_active") == true
					prow["mig_side"] = int(n.get("migration_entry_side")) if n.get("migration_entry_side") != null else 0
					prow["mig_exit"] = snappedf(float(n.get("migration_exit_x")), 1) if n.get("migration_exit_x") != null else 0.0
				npc_probes.append(prow)
	var snap: Dictionary = {
		"evt": "snapshot",
		"fps": Engine.get_frames_per_second(),
		"in_herd_wildnpc": in_herd_wildnpc.size(),
		"herders": in_herd_wildnpc,
		"herdable_wild": herdable_wild,
		"total_herded_count": total_herded_count,
		"state_counts": state_counts,
		"ai_caveman_states": ai_caveman_states,
		"ai_clansman_states": ai_clansman_states,
		"alive_npcs": alive_count
	}
	var pile_max: int = 0
	var pile_name: String = ""
	for pid in pile_counts.keys():
		var pc: int = int(pile_counts[pid])
		if pc > pile_max:
			pile_max = pc
			pile_name = str(pile_names.get(pid, "?"))
	snap["in_combat"] = in_combat_count
	snap["in_flee"] = in_flee_count
	snap["pile_max"] = pile_max
	snap["pile_target"] = pile_name
	snap["targeting_player"] = targeting_player
	snap["rout_max"] = snappedf(rout_max, 0.1)
	if rout_n > 0:
		snap["rout_mean"] = snappedf(rout_sum / float(rout_n), 0.1)
	if combat_brav_n > 0:
		snap["combat_bravery_mean"] = snappedf(combat_brav_sum / float(combat_brav_n), 0.01)
	snap["player_hp"] = player_hp
	snap["player_max_hp"] = player_max_hp
	snap["player_dead"] = player_dead
	if DebugConfig:
		snap["npcs_ignore_player"] = bool(DebugConfig.npcs_ignore_player)
	if _agro_combat_test or _raid_test:
		snap["in_combat"] = in_combat_count
	snap["ally_combat_violations"] = ally_combat_violations
	if not ally_combat_samples.is_empty():
		snap["ally_combat_samples"] = ally_combat_samples
	# Per AI land claim: leader FSM, herd size, clan population, ClanBrain strategic state
	var ai_clans: Array = []
	var claims = tree.get_nodes_in_group("land_claims")
	for lc in claims:
		if not is_instance_valid(lc):
			continue
		if lc.get("player_owned") == true:
			continue
		var claim_owner = lc.get("owner_npc")
		if not claim_owner or not is_instance_valid(claim_owner):
			continue
		var ntype = str(claim_owner.get("npc_type")) if claim_owner.get("npc_type") != null else ""
		if ntype != "caveman" and ntype != "clansman":
			continue
		var clan: String = str(lc.get("clan_name")) if lc.get("clan_name") != null else ""
		var fsm_o = claim_owner.get("fsm")
		var leader_state: String = fsm_o.get_current_state_name() if (fsm_o and fsm_o.has_method("get_current_state_name")) else ""
		var hc_leader = int(claim_owner.get("herded_count")) if claim_owner.get("herded_count") != null else 0
		var pop: int = 0
		for m in npcs:
			if not is_instance_valid(m) or (m.has_method("is_dead") and m.is_dead()):
				continue
			if str(m.get("clan_name")) == clan:
				pop += 1
		var entry: Dictionary = {
			"clan": clan,
			"leader": str(claim_owner.get("npc_name")) if claim_owner.get("npc_name") != null else str(claim_owner.name),
			"leader_type": ntype,
			"state": leader_state,
			"herded_count": hc_leader,
			"clan_pop": pop,
			"x": snappedf(lc.global_position.x, 1),
			"y": snappedf(lc.global_position.y, 1)
		}
		var cb = lc.get("clan_brain")
		if cb and cb.has_method("get_strategic_state"):
			var ss = cb.get_strategic_state()
			var si: int = int(ss)
			if si >= 0 and si < _BRAIN_STRATEGIC_NAMES.size():
				entry["brain"] = _BRAIN_STRATEGIC_NAMES[si]
			else:
				entry["brain"] = str(ss)
		if cb and cb.has_method("get_hunt_intent"):
			var hi: Dictionary = cb.get_hunt_intent()
			entry["hunt_state"] = int(hi.get("state", 0))
		if cb and cb.has_method("get_raid_state"):
			entry["raid_state"] = int(cb.get_raid_state())
		ai_clans.append(entry)
	snap["ai_clans"] = ai_clans
	_write(snap)
	if not npc_probes.is_empty():
		_write({"evt": "npc_world_probe", "count": npc_probes.size(), "npcs": npc_probes})


func _capture_repro_health() -> void:
	var tree = get_tree()
	if not tree:
		return
	var codes: Dictionary = {}
	var pregnant_n: int = 0
	var women_n: int = 0
	var clan_women: int = 0
	var samples: Array = []
	const MAX_SAMPLES: int = 16
	for n in tree.get_nodes_in_group("npcs"):
		if not is_instance_valid(n):
			continue
		if str(n.get("npc_type")) != "woman":
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		women_n += 1
		var clan: String = str(n.get("clan_name")) if n.get("clan_name") != null else ""
		if clan != "":
			clan_women += 1
		var rc: Node = n.get("reproduction_component") as Node if n.get("reproduction_component") != null else null
		if rc == null:
			rc = n.get_node_or_null("ReproductionComponent")
		var code: String = "no_component"
		var label: String = "no ReproductionComponent"
		var gate: Dictionary = {}
		if rc and rc.has_method("get_repro_gate"):
			gate = rc.get_repro_gate()
		elif rc and rc.has_method("_compute_repro_gate"):
			gate = rc._compute_repro_gate()
		if not gate.is_empty():
			code = str(gate.get("code", "?"))
			label = str(gate.get("label", ""))
			if bool(gate.get("pregnant", false)):
				pregnant_n += 1
		codes[code] = int(codes.get(code, 0)) + 1
		if samples.size() < MAX_SAMPLES and code != "ok" and code != "pregnant":
			samples.append({
				"npc": str(gate.get("npc", n.get("npc_name"))),
				"clan": str(gate.get("clan", clan)),
				"code": code,
				"label": label,
				"hut": gate.get("has_hut", false),
				"in_claim": gate.get("in_claim", false),
				"food_items": gate.get("food_items", 0),
				"food_days": gate.get("food_days", 0.0),
				"father": gate.get("father", "none"),
			})
	var row: Dictionary = {
		"evt": "repro_health",
		"women": women_n,
		"clan_women": clan_women,
		"pregnant": pregnant_n,
		"codes": codes,
		"blocked_samples": samples,
	}
	_write(row)
	print("REPRO_HEALTH women=%d clan=%d pregnant=%d codes=%s" % [women_n, clan_women, pregnant_n, JSON.stringify(codes)])

func emit_combat_ended_for_all_in_combat() -> void:
	"""Emit combat_ended for each NPC still in combat (fixes dangling combats invariant at test end)."""
	var tree = get_tree()
	if not tree:
		return
	var npcs = tree.get_nodes_in_group("npcs")
	for n in npcs:
		if not is_instance_valid(n):
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		var fsm = n.get("fsm")
		var state = ""
		if fsm and fsm.has_method("get_current_state_name"):
			state = fsm.get_current_state_name()
		var target = n.get("combat_target")
		var in_combat: bool = (state == "combat") or (target != null and is_instance_valid(target))
		if in_combat:
			var npc_name: String = n.get("npc_name") if n.get("npc_name") != null else str(n.name)
			var target_name: String = "unknown"
			if target and is_instance_valid(target):
				target_name = target.get("npc_name") if target.get("npc_name") != null else str(target.name)
			combat_ended(npc_name, target_name)

func end_agro_combat_test() -> void:
	"""Call before quit: emit combat_ended for dangling combats, test_run_ended, test_failed_no_engagements if zero combats, flush."""
	if not _enabled or not _agro_combat_test:
		return
	emit_combat_ended_for_all_in_combat()
	_write({"evt": "test_run_ended", "combat_started": _combat_started_count, "friendly_fire_hits": _friendly_fire_instrumented_hits})
	if _friendly_fire_instrumented_hits > 0:
		_write({"evt": "test_failed_friendly_fire", "combat_hits_vs_ally": _friendly_fire_instrumented_hits})
	if _combat_started_count == 0:
		_write({"evt": "test_failed_no_engagements"})
	if _file and _file.is_open():
		_file.flush()
