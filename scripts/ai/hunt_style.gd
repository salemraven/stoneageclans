extends RefCounted
class_name HuntStyle

## Style is a mark on the hunt the clan already sends. It is not a second hunting system.
## Stalk is the walk-up. Drive is an unwounded herd. Run is a deer that is already wounded.


static func _cfg() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null("NPCConfig")
	return null


static func _num(key: String, fallback: float) -> float:
	var cfg := _cfg()
	if cfg != null and key in cfg:
		return float(cfg.get(key))
	return fallback


static func _int(key: String, fallback: int) -> int:
	return int(_num(key, float(fallback)))


static func pick_style(prey_type: String, prey_wounded: bool, _deer_together: int, _party_size: int) -> String:
	if prey_type != "deer":
		return "stalk"
	if prey_wounded:
		return "run"
	return "stalk"


static func stalk_sight_px() -> float:
	return _num("hunt_stalk_sight_px", 800.0)


static func stalk_speed_mult() -> float:
	return _num("hunt_stalk_speed_mult", 0.55)


static func volley_wait_sec() -> float:
	return _num("hunt_volley_wait_sec", 1.0)


static func party_form_sec() -> float:
	return _num("hunt_party_form_sec", 8.0)


static func party_slot_px() -> float:
	return _num("hunt_party_slot_px", 40.0)


static func party_dump_sec() -> float:
	return _num("hunt_party_dump_sec", 20.0)


static func aim_slack_px() -> float:
	return _num("hunt_aim_slack_px", 48.0)


## The aim has started. A step past spear range does not wipe it. He still throws only from inside the range.
static func aim_holds_past_range(dist: float, spear_range: float, aim_started: bool) -> bool:
	if not aim_started or spear_range <= 0.0:
		return false
	return dist > spear_range and dist <= spear_range + aim_slack_px()


## Grain, berries, and the rest of what he is carrying. A spear and stones stay, because those are what he hunts with.
static func bag_holds_for_hunt(item_type: int) -> bool:
	if item_type == int(ResourceData.ResourceType.STONE):
		return false
	return not ResourceData.is_tool_item(item_type as ResourceData.ResourceType)


## A deer that is not already running, once the party can see it, and before the first hit.
static func should_stalk(prey_type: String, style: String, dist: float, deer_fleeing: bool, was_hit: bool) -> bool:
	if prey_type != "deer" or style == "run" or deer_fleeing or was_hit:
		return false
	return dist >= 0.0 and dist <= stalk_sight_px()


## The first man is in the band. A short beat later the men who are there throw.
static func volley_due(waited: float) -> bool:
	return waited >= volley_wait_sec()


## On a stalk the throw does not start until the party has formed, or the form clock has ended.
static func throw_holds_for_party(party_ready: bool) -> bool:
	return not party_ready


## A step behind the leader, off to one side so two men do not stand on the same spot.
static func behind_leader(leader_pos: Vector2, prey_pos: Vector2, side_px: float) -> Vector2:
	var away: Vector2 = leader_pos - prey_pos
	if away.length_squared() < 4.0:
		away = Vector2.RIGHT
	else:
		away = away.normalized()
	var side: Vector2 = Vector2(-away.y, away.x)
	return leader_pos + away * 48.0 + side * side_px


static func clean_miss(had_contact: bool, was_hit: bool, in_spear_range: bool, second_deer: bool, drive_waiting: bool, spear_in_flight: bool = false) -> bool:
	if second_deer or drive_waiting or was_hit or not had_contact or spear_in_flight:
		return false
	return not in_spear_range


static func second_deer_leaves(second_deer: bool, in_spear_range: bool) -> bool:
	return second_deer and not in_spear_range


## One extra deer, looked up once. A third deer is never offered.
static func allow_extra_deer(already_second: bool, already_checked: bool) -> bool:
	return not already_second and not already_checked


static func nobody_closes(any_throw: bool, any_step_in: bool) -> bool:
	return not any_throw and not any_step_in


static func contact_idle(can_hurt: bool, idle_sec: float, delta: float) -> float:
	if can_hurt:
		return 0.0
	return maxf(0.0, idle_sec) + maxf(0.0, delta)


static func active_timeout_fires(was_hit: bool, elapsed: float) -> bool:
	if was_hit:
		return false
	return elapsed > _num("hunt_active_timeout_sec", 120.0)


static func recruit_timeout_fires(elapsed: float) -> bool:
	return elapsed > _num("hunt_recruit_timeout_sec", 30.0)


static func contact_timeout_fires(was_hit: bool, idle_sec: float) -> bool:
	if not was_hit:
		return false
	return idle_sec >= _num("hunt_contact_timeout_sec", 120.0)


static func drive_give_up(waiting: bool, elapsed: float) -> bool:
	if not waiting:
		return false
	return elapsed > _num("hunt_drive_give_up_sec", 45.0)
