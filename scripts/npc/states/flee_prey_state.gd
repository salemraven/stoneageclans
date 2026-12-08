extends "res://scripts/npc/states/base_state.gd"

const SoundDetection = preload("res://scripts/systems/sound_detection.gd")

## Deer / prey flee — run from human centroid + loud sounds; short winded phase; optional cower when boxed in.

enum RunPhase { BURST, WINDED }


const FLEE_HEADING_COUNT := 8
const FLEE_HEADING_AHEAD := 160.0
const FLEE_HEADING_TIE_PX := 24.0
const FLEE_SEEK_AHEAD := 480.0

var _phase: RunPhase = RunPhase.BURST
var _phase_timer: float = 0.0
var _safe_timer: float = 0.0
var _panic_emitted: bool = false
var _stuck_timer: float = 0.0
var _heading: Vector2 = Vector2.ZERO
var _heading_left: float = 0.0


## Open heading away from the people who still count. Empty list keeps the previous heading.
static func pick_flee_heading(deer_pos: Vector2, threats: Array, previous: Vector2 = Vector2.ZERO) -> Vector2:
	if threats.is_empty():
		if previous.length_squared() > 0.01:
			return previous.normalized()
		return Vector2.ZERO
	var mid := Vector2.ZERO
	for p in threats:
		mid += p as Vector2
	mid /= float(threats.size())
	var away: Vector2 = deer_pos - mid
	if away.length_squared() < 4.0:
		if previous.length_squared() > 0.01:
			away = previous
		else:
			away = Vector2.RIGHT
	away = away.normalized()
	var best_score: float = -1.0e20
	var rows: Array[Dictionary] = []
	for i in FLEE_HEADING_COUNT:
		var cand: Vector2 = Vector2.RIGHT.rotated(TAU * float(i) / float(FLEE_HEADING_COUNT))
		var point: Vector2 = deer_pos + cand * FLEE_HEADING_AHEAD
		var score: float = 0.0
		for threat in threats:
			score += point.distance_to(threat as Vector2)
		if score > best_score:
			best_score = score
		rows.append({"dir": cand, "score": score})
	var best_dir: Vector2 = away
	var best_align: float = -2.0
	var prev_n: Vector2 = previous.normalized() if previous.length_squared() > 0.01 else Vector2.ZERO
	for row in rows:
		if float(row["score"]) < best_score - FLEE_HEADING_TIE_PX:
			continue
		var cand_dir: Vector2 = row["dir"]
		var align: float = cand_dir.dot(away)
		if align > best_align + 0.001:
			best_align = align
			best_dir = cand_dir
		elif absf(align - best_align) <= 0.001 and prev_n != Vector2.ZERO and cand_dir.dot(prev_n) > best_dir.dot(prev_n):
			best_dir = cand_dir
	return best_dir


func _hunt_tire_held() -> bool:
	return npc != null and npc.has_meta("hunt_tired") and bool(npc.get_meta("hunt_tired"))


func _apply_hunt_tire_speed() -> void:
	if npc == null or npc.steering_agent == null:
		return
	var sa: Node = npc.steering_agent
	if not sa.has_method("restore_original_speed") or not sa.has_method("set_speed_multiplier"):
		return
	sa.restore_original_speed()
	var wm: float = 0.6
	if NPCConfig:
		wm = float(NPCConfig.deer_winded_speed_mult)
	sa.set_speed_multiplier(wm)


func _apply_burst_flee_speed() -> void:
	if _hunt_tire_held():
		_apply_hunt_tire_speed()
		return
	if npc == null or npc.steering_agent == null:
		return
	var sa: Node = npc.steering_agent
	if not sa.has_method("restore_original_speed") or not sa.has_method("set_speed_multiplier"):
		return
	sa.restore_original_speed()
	var mult: float = 1.35
	if NPCConfig:
		mult = maxf(float(NPCConfig.deer_flee_burst_speed_mult), 1.0)
	if npc.has_method("is_active_hunt_prey") and npc.is_active_hunt_prey():
		mult = minf(mult, 1.08)
	sa.set_speed_multiplier(mult)


func enter() -> void:
	_cancel_tasks_if_active()
	_phase = RunPhase.BURST
	_phase_timer = 0.0
	_safe_timer = 0.0
	_panic_emitted = false
	_stuck_timer = 0.0
	_heading = Vector2.ZERO
	_heading_left = 0.0
	if npc:
		npc.remove_meta("deer_cower")
	_apply_burst_flee_speed()
	if npc:
		npc.deer_fright_meter = 0.0
	if not _panic_emitted and npc:
		_panic_emitted = true
		SoundDetection.register_sound(npc.global_position, 95.0, &"deer_panic")


func exit() -> void:
	_cancel_tasks_if_active()
	if npc and npc.steering_agent and npc.steering_agent.has_method("restore_original_speed"):
		npc.steering_agent.restore_original_speed()


func _heard_spook() -> bool:
	if npc == null:
		return false
	var thr: float = NPCConfig.deer_sound_threshold if NPCConfig else 0.5
	return SoundDetection.heard_intensity_at(npc.global_position) > thr


func _threat_points() -> Array[Vector2]:
	var pa: PerceptionArea = npc.get_node_or_null("DetectionArea") as PerceptionArea if npc else null
	if pa == null:
		return []
	return pa.get_deer_threat_points(npc.global_position, pa.detection_range, npc)


func _is_cowering() -> bool:
	return npc != null and npc.has_meta("deer_cower") and bool(npc.get_meta("deer_cower"))


func _steer_open(delta: float, points: Array[Vector2], threatened: bool) -> void:
	if not threatened or _is_cowering():
		return
	if npc == null or npc.steering_agent == null:
		return
	var dir: Vector2 = _heading
	if points.is_empty():
		if npc.velocity.length_squared() > 4.0:
			dir = npc.velocity.normalized()
		elif _heading.length_squared() > 0.01:
			dir = _heading.normalized()
		else:
			dir = Vector2.RIGHT
		_heading = dir
	else:
		_heading_left -= delta
		if _heading.length_squared() < 0.01 or _heading_left <= 0.0:
			_heading = pick_flee_heading(npc.global_position, points, _heading)
			var hold: float = 0.35
			if NPCConfig:
				hold = maxf(float(NPCConfig.deer_flee_heading_sec), 0.05)
			_heading_left = hold
		dir = _heading
	if dir.length_squared() < 0.01:
		return
	var goal: Vector2 = npc.global_position + dir.normalized() * FLEE_SEEK_AHEAD
	if npc.steering_agent.has_method("retarget_seek"):
		npc.steering_agent.retarget_seek(goal)
	elif npc.steering_agent.has_method("set_target_position"):
		npc.steering_agent.set_target_position(goal)


func update(delta: float) -> void:
	if npc == null or npc.is_dead():
		return
	var points: Array[Vector2] = _threat_points()
	var spooked_sound: bool = _heard_spook()
	var threatened: bool = (not points.is_empty()) or spooked_sound

	if not threatened:
		_safe_timer += delta
		if _safe_timer >= 3.0:
			if fsm:
				fsm.change_state("wander")
			return
	else:
		_safe_timer = 0.0

	if _hunt_tire_held():
		_apply_hunt_tire_speed()
		_steer_open(delta, points, threatened)
		return

	match _phase:
		RunPhase.BURST:
			_phase_timer += delta
			var flee_cap: float = NPCConfig.deer_flee_duration_sec if NPCConfig else 10.0
			_steer_open(delta, points, threatened)

			if not _is_cowering():
				if npc.velocity.length_squared() < 64.0:
					_stuck_timer += delta
				else:
					_stuck_timer = 0.0
				if _stuck_timer > 1.8:
					npc.set_meta("deer_cower", true)
					if npc.steering_agent:
						npc.steering_agent.set_wander(npc.global_position, 12.0)

			if _phase_timer >= flee_cap:
				_phase = RunPhase.WINDED
				_phase_timer = 0.0
				if not _hunt_tire_held():
					var wm: float = NPCConfig.deer_winded_speed_mult if NPCConfig else 0.6
					if npc.steering_agent and npc.steering_agent.has_method("set_speed_multiplier"):
						npc.steering_agent.set_speed_multiplier(wm)
		RunPhase.WINDED:
			_phase_timer += delta
			var wd: float = NPCConfig.deer_winded_duration_sec if NPCConfig else 3.0
			_steer_open(delta, points, threatened)
			if _phase_timer >= wd:
				_apply_burst_flee_speed()
				_phase = RunPhase.BURST
				_phase_timer = 0.0


func can_enter() -> bool:
	if npc == null or npc.is_dead():
		return false
	if str(npc.get("npc_type")) != "deer":
		return false
	var points: Array[Vector2] = _threat_points()
	var thr: float = NPCConfig.deer_sound_threshold if NPCConfig else 0.5
	var heard: bool = SoundDetection.heard_intensity_at(npc.global_position) > thr
	return not points.is_empty() or heard


func get_priority() -> float:
	return 9.5


func get_data() -> Dictionary:
	return {"state": "flee_prey", "phase": _phase}
