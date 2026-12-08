class_name ClaimFoodAudit
extends RefCounted
## Tracks every edible item added to a land-claim (or campfire) stockpile, with an explicit source tag.
## Use for playtests and open-field debugging: pantry food should come from gather/deposit, not hidden bootstrap.

const LEGITIMATE_PLAYER_SOURCES: Array[String] = [
	"npc_deposit",
	"player_drag_deposit",
	"abstract_settlement_gather",
	"settlement_hunt",
	"settlement_slaughter",
	"settlement_cook",
	"passive_building",
	"hut_haul",
	"raid_loot_to_claim",
]


static func logging_enabled() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return false
	var dc: Node = tree.root.get_node_or_null("/root/DebugConfig")
	if dc:
		if bool(dc.get("enable_claim_food_audit")):
			return true
		if bool(dc.get("enable_open_field")):
			return true
		if bool(dc.get("playtest_capture_always")):
			return true
	var pi: Node = tree.root.get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("is_enabled") and pi.call("is_enabled"):
		return true
	return false


static func _clan_name(claim: Node) -> String:
	if claim == null or not is_instance_valid(claim):
		return ""
	if claim.get("clan_name") != null:
		return str(claim.get("clan_name"))
	return ""


static func _player_owned(claim: Node) -> bool:
	if claim == null:
		return false
	return bool(claim.get("player_owned"))


static func food_totals(inventory: InventoryData) -> Dictionary:
	var out: Dictionary = {}
	if inventory == null:
		return out
	for t in ResourceData.EDIBLE_FOOD_TYPES:
		var c: int = inventory.get_count(t)
		if c > 0:
			out[ResourceData.get_resource_name(t)] = c
	return out


static func _bump_source_meta(claim: Node, source: String, resource_type: ResourceData.ResourceType, amount: int) -> void:
	if claim == null or amount <= 0:
		return
	var by_source: Dictionary = claim.get_meta("claim_food_audit_by_source", {})
	var src_map: Dictionary = by_source.get(source, {})
	var rname: String = ResourceData.get_resource_name(resource_type)
	src_map[rname] = int(src_map.get(rname, 0)) + amount
	by_source[source] = src_map
	claim.set_meta("claim_food_audit_by_source", by_source)


static func record(
	claim: Node,
	inventory: InventoryData,
	resource_type: ResourceData.ResourceType,
	amount: int,
	source: String,
	extra: Dictionary = {}
) -> void:
	if amount <= 0 or inventory == null or not ResourceData.is_food(resource_type):
		return
	_bump_source_meta(claim, source, resource_type, amount)
	var totals: Dictionary = food_totals(inventory)
	var clan: String = _clan_name(claim)
	var warn_bootstrap: bool = (
		_player_owned(claim)
		and source in ["player_bootstrap_starter", "session_quickstart", "eval_camp"]
		and not _player_bootstrap_allowed()
	)
	var tree := Engine.get_main_loop() as SceneTree
	if tree and tree.root:
		var pi: Node = tree.root.get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.has_method("claim_food_inventory_add"):
			pi.call("claim_food_inventory_add", clan, source, int(resource_type), amount, totals, extra, _player_owned(claim))
	if logging_enabled():
		var rname: String = ResourceData.get_resource_name(resource_type)
		var line := "[CLAIM_FOOD] clan=%s source=%s %s+%d pantry=%s" % [clan, source, rname, amount, str(totals)]
		if not extra.is_empty():
			line += " " + str(extra)
		if warn_bootstrap:
			line += " (unexpected bootstrap on player claim — use gather/deposit only)"
		print(line)


static func add_food(
	claim: Node,
	inventory: InventoryData,
	resource_type: ResourceData.ResourceType,
	amount: int,
	source: String,
	extra: Dictionary = {}
) -> bool:
	if inventory == null or amount <= 0:
		return false
	var ok: bool = inventory.add_item(resource_type, amount)
	if ok:
		record(claim, inventory, resource_type, amount, source, extra)
	return ok


static func snapshot_pantry(claim: Node, inventory: InventoryData, reason: String) -> void:
	if claim == null or inventory == null:
		return
	var totals: Dictionary = food_totals(inventory)
	var tree := Engine.get_main_loop() as SceneTree
	if tree and tree.root:
		var pi: Node = tree.root.get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.has_method("claim_food_pantry_snapshot"):
			pi.call(
				"claim_food_pantry_snapshot",
				_clan_name(claim),
				reason,
				totals,
				claim.get_meta("claim_food_audit_by_source", {}),
				_player_owned(claim)
			)
	if logging_enabled():
		print(
			"[CLAIM_FOOD] snapshot clan=%s reason=%s pantry=%s by_source=%s"
			% [_clan_name(claim), reason, str(totals), str(claim.get_meta("claim_food_audit_by_source", {}))]
		)


static func _player_bootstrap_allowed() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return false
	var dc: Node = tree.root.get_node_or_null("/root/DebugConfig")
	if dc == null:
		return false
	if bool(dc.get("enable_player_claim_starter_food")):
		return true
	if bool(dc.get("enable_session_quickstart")) or bool(dc.get("enable_eval_camp")):
		return true
	return false
