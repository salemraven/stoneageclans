class_name LivestockSlaughter
extends RefCounted
## Player-chosen slaughter of own in-claim sheep/goats. Becomes a corpse; butcher is separate.

const LIVESTOCK_TYPES: Array[String] = ["sheep", "goat"]


static func is_livestock(animal: Node) -> bool:
	if animal == null or not is_instance_valid(animal):
		return false
	var t: String = str(animal.get("npc_type") if animal.get("npc_type") != null else "").to_lower()
	return t in LIVESTOCK_TYPES


static func menu_option_ids(animal: Node, player: Node) -> Array:
	## Same-clan in the player's claim: slaughter + info. Otherwise info only (no hunt, no follow, no attack).
	if not is_livestock(animal):
		return []
	if _same_clan(player, animal) and _inside_player_claim(player, animal):
		return ["slaughter", "info"]
	return ["info"]


static func can_cull(killer: Node, animal: Node) -> bool:
	if killer == null or animal == null or not is_instance_valid(killer) or not is_instance_valid(animal):
		return false
	if not killer.is_in_group("player"):
		return false
	if not is_livestock(animal):
		return false
	if animal.has_method("is_dead") and animal.is_dead():
		return false
	if animal.has_meta("is_corpse") and bool(animal.get_meta("is_corpse")):
		return false
	if not _same_clan(killer, animal):
		return false
	return _inside_player_claim(killer, animal)


static func cull(killer: Node, animal: Node) -> bool:
	if not can_cull(killer, animal):
		return false
	var occ: Node = animal.get_tree().root.get_node_or_null("OccupationSystem") if animal.get_tree() else null
	if occ and occ.has_method("has_ref") and occ.has_ref(animal):
		occ.unassign(animal, "livestock_slaughter")
	var hc: Node = animal.get_node_or_null("HealthComponent")
	if hc == null or not hc.has_method("die"):
		return false
	hc.set("last_attacker", killer)
	hc.set("death_cause", "livestock_slaughter")
	hc.die()
	var pi: Node = animal.get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("livestock_slaughtered"):
		var clan: String = _clan_of(animal)
		var kind: String = str(animal.get("npc_type") if animal.get("npc_type") != null else "")
		var nm: String = str(animal.get("npc_name") if animal.get("npc_name") != null else kind)
		pi.livestock_slaughtered(clan, kind, nm)
	return true


static func _same_clan(killer: Node, animal: Node) -> bool:
	var kc: String = _clan_of(killer)
	var ac: String = _clan_of(animal)
	if kc == "" or ac == "":
		return false
	return kc.strip_edges().to_lower() == ac.strip_edges().to_lower()


static func _clan_of(n: Node) -> String:
	if n == null or not is_instance_valid(n):
		return ""
	if n.has_method("get_clan_name"):
		var cn: String = str(n.get_clan_name())
		if cn != "":
			return cn
	if n.is_in_group("player"):
		var pn = n.get("player_name") if "player_name" in n else null
		if pn != null and str(pn) != "":
			return str(pn)
		if n.has_meta("player_clan_name"):
			return str(n.get_meta("player_clan_name"))
	if n.get("clan_name") != null:
		return str(n.get("clan_name"))
	return ""


static func _inside_player_claim(killer: Node, animal: Node) -> bool:
	if not (animal is Node2D):
		return false
	var tree: SceneTree = killer.get_tree()
	if tree == null:
		return false
	var pos: Vector2 = (animal as Node2D).global_position
	var clan: String = _clan_of(killer)
	for claim in tree.get_nodes_in_group("land_claims"):
		if claim == null or not is_instance_valid(claim) or not (claim is Node2D):
			continue
		if claim.get("player_owned") != true:
			continue
		var cc: String = str(claim.get("clan_name") if claim.get("clan_name") != null else "")
		if cc.strip_edges().to_lower() != clan.strip_edges().to_lower():
			continue
		var radius: float = float(claim.get("radius")) if claim.get("radius") != null else 400.0
		if pos.distance_to((claim as Node2D).global_position) <= radius:
			return true
	return false
