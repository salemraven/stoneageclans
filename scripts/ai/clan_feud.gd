extends RefCounted
class_name ClanFeud

## Clan-vs-clan feud lines (bible/future implementations/clan_feud.md, locks §11).
## Pure helpers — no scene. Score = their kills of us − our kills of them.

const MAX_DEATH_PAIRS := 3

## Playtest knobs for shame / embolden when a blood is answered.
const DEFAULT_SHAME_MORALE := -15.0
const DEFAULT_EMBOLDEN_MORALE := 10.0


static func empty_line(clan: String) -> Dictionary:
	return {
		"clan": clan,
		"kills_by_them": 0,
		"kills_by_us": 0,
		"death_pairs": [],
		"blood_open": false,
		"theft_open": false,
		"theft_goal": "",
		"blood_at": 0.0,
		"theft_at": 0.0,
	}


static func ensure_line(lines: Dictionary, clan: String) -> Dictionary:
	if clan == "":
		return lines
	var out: Dictionary = lines.duplicate(true)
	if not out.has(clan) or not (out[clan] is Dictionary):
		out[clan] = empty_line(clan)
	return out


static func get_line(lines: Dictionary, clan: String) -> Dictionary:
	if clan == "" or not lines.has(clan):
		return empty_line(clan)
	var row: Variant = lines[clan]
	if row is Dictionary:
		return row
	return empty_line(clan)


static func score(line: Dictionary) -> int:
	## Their kills of us minus our kills of them. Higher = worse for us.
	return int(line.get("kills_by_them", 0)) - int(line.get("kills_by_us", 0))


static func has_open_pressure(line: Dictionary) -> bool:
	return bool(line.get("blood_open", false)) or bool(line.get("theft_open", false))


static func open_blood(lines: Dictionary, enemy: String, now: float) -> Dictionary:
	if enemy == "":
		return lines
	var out: Dictionary = ensure_line(lines, enemy)
	var line: Dictionary = (out[enemy] as Dictionary).duplicate(true)
	if not bool(line.get("blood_open", false)):
		line["blood_open"] = true
		line["blood_at"] = now
	## Already open: keep the oldest blood_at (do not refresh).
	out[enemy] = line
	return out


static func open_theft(
	lines: Dictionary,
	enemy: String,
	now: float,
	theft_goal: String = "take_women"
) -> Dictionary:
	if enemy == "":
		return lines
	var out: Dictionary = ensure_line(lines, enemy)
	var line: Dictionary = (out[enemy] as Dictionary).duplicate(true)
	if not bool(line.get("theft_open", false)):
		line["theft_open"] = true
		line["theft_at"] = now
	line["theft_goal"] = theft_goal if theft_goal != "" else str(line.get("theft_goal", "take_women"))
	out[enemy] = line
	return out


static func record_death_pair(
	lines: Dictionary,
	enemy: String,
	victim_name: String,
	killer_name: String,
	now: float,
	we_killed_them: bool
) -> Dictionary:
	## we_killed_them: true when our fighter killed theirs.
	if enemy == "":
		return lines
	var out: Dictionary = ensure_line(lines, enemy)
	var line: Dictionary = (out[enemy] as Dictionary).duplicate(true)
	if we_killed_them:
		line["kills_by_us"] = int(line.get("kills_by_us", 0)) + 1
	else:
		line["kills_by_them"] = int(line.get("kills_by_them", 0)) + 1
	var pairs: Array = []
	var existing: Variant = line.get("death_pairs", [])
	if existing is Array:
		for p in existing:
			if p is Dictionary:
				pairs.append((p as Dictionary).duplicate())
	pairs.append({
		"victim": victim_name,
		"killer": killer_name,
		"at": now,
	})
	while pairs.size() > MAX_DEATH_PAIRS:
		pairs.pop_front()
	line["death_pairs"] = pairs
	out[enemy] = line
	return out


static func answer_oldest_blood(lines: Dictionary) -> Dictionary:
	## One returned death answers the oldest open blood (any neighbor).
	## Returns {lines, answered, clan}.
	var best_clan: String = ""
	var best_at: float = INF
	for clan_key in lines.keys():
		var line: Variant = lines[clan_key]
		if line is not Dictionary:
			continue
		if not bool(line.get("blood_open", false)):
			continue
		var at: float = float(line.get("blood_at", 0.0))
		if at < best_at:
			best_at = at
			best_clan = str(clan_key)
	if best_clan == "":
		return {"lines": lines, "answered": false, "clan": ""}
	var out: Dictionary = lines.duplicate(true)
	var cleared: Dictionary = (out[best_clan] as Dictionary).duplicate(true)
	cleared["blood_open"] = false
	out[best_clan] = cleared
	return {"lines": out, "answered": true, "clan": best_clan}


static func clear_theft(lines: Dictionary, enemy: String) -> Dictionary:
	if enemy == "" or not lines.has(enemy):
		return lines
	var out: Dictionary = lines.duplicate(true)
	var line: Dictionary = (out[enemy] as Dictionary).duplicate(true)
	line["theft_open"] = false
	out[enemy] = line
	return out


static func stamped_rival(lines: Dictionary) -> String:
	## Worst open score among neighbors with open blood or theft. One stamp.
	var best_clan: String = ""
	var best_score: int = -2147483648
	var found: bool = false
	for clan_key in lines.keys():
		var line: Variant = lines[clan_key]
		if line is not Dictionary:
			continue
		if not has_open_pressure(line):
			continue
		var s: int = score(line)
		if not found or s > best_score:
			found = true
			best_score = s
			best_clan = str(clan_key)
	return best_clan


static func open_blood_clans(lines: Dictionary) -> Array:
	var out: Array = []
	for clan_key in lines.keys():
		var line: Variant = lines[clan_key]
		if line is Dictionary and bool(line.get("blood_open", false)):
			out.append(str(clan_key))
	return out


static func open_theft_clans(lines: Dictionary) -> Array:
	var out: Array = []
	for clan_key in lines.keys():
		var line: Variant = lines[clan_key]
		if line is Dictionary and bool(line.get("theft_open", false)):
			out.append(str(clan_key))
	return out


static func neighbor_has_open_wrong(lines: Dictionary, clan: String) -> bool:
	if clan == "":
		return false
	return has_open_pressure(get_line(lines, clan))


static func pick_worst_beatable_blood(
	lines: Dictionary,
	beatable_clans: Array
) -> String:
	## Among open-blood neighbors that already passed the odds gate, worst score wins.
	var best_clan: String = ""
	var best_score: int = -2147483648
	var found: bool = false
	for clan_key in beatable_clans:
		var clan: String = str(clan_key)
		var line: Dictionary = get_line(lines, clan)
		if not bool(line.get("blood_open", false)):
			continue
		var s: int = score(line)
		if not found or s > best_score:
			found = true
			best_score = s
			best_clan = clan
	return best_clan


## Build legacy wrongs-shaped rows from feud lines (no timer). For tests / soft migrate.
static func wrongs_from_lines(lines: Dictionary) -> Array:
	var out: Array = []
	for clan_key in lines.keys():
		var line: Variant = lines[clan_key]
		if line is not Dictionary:
			continue
		var clan: String = str(clan_key)
		if bool(line.get("blood_open", false)):
			out.append({
				"enemy": clan,
				"kind": "killed",
				"at": float(line.get("blood_at", 0.0)),
			})
		if bool(line.get("theft_open", false)):
			out.append({
				"enemy": clan,
				"kind": "stole",
				"at": float(line.get("theft_at", 0.0)),
				"stole_goal": str(line.get("theft_goal", "take_women")),
			})
	return out
