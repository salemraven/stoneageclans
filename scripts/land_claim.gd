extends Node2D
class_name LandClaim

const BuildingHealthBar = preload("res://scripts/ui/building_health_bar.gd")
const _TerritoryJobService = preload("res://scripts/systems/territory_job_service.gd")
const CombatTargetPick = preload("res://scripts/combat/combat_target_pick.gd")

signal claim_destroyed(clan_name: String)

@export var clan_name: String = "CLAN"
@export var radius: float = 400.0
@export var player_owned: bool = false  # True if this land claim belongs to the player
var owner_npc: Node2D = null  # Reference to the NPC (caveman or player) who owns this land claim
var owner_npc_name: String = ""  # Store NPC name as backup (persists even if reference is lost)

var sprite: Sprite2D = null
var radius_indicator: Node2D = null
var _radius_circle: Line2D = null
var _collision_area: Area2D = null
## Area of Hunt (AOH): wider than claim radius; **wild prey** entering triggers ClanBrain hunt eval (deer, mammoth — not herdables).
@export var aoh_radius: float = 800.0
@export var aoh_radius_trait_multiplier: float = 1.0
var _aoh_zone: Area2D = null
var _huntables_in_aoh: Array = []
var _grid_scan_accum: float = 0.0
const GRID_SCAN_SEC: float = 0.1
var inventory: InventoryData = null
var _clan_name_label: Label = null
# World-space label: must draw above the flag sprite (Y-sorted) and sit centered above the pole
const CLAN_NAME_LABEL_OFFSET_Y: float = -100.0

# Clan death decay system (inherits from BuildingBase health system)
## Per-clan extinction guard — one MutationStore increment per clan wipe (soft + hard paths).
static var _extinction_recorded_clans: Dictionary = {}
var _clan_death_recorded: bool = false

var is_decaying: bool = false
var decay_health: float = 100.0  # Building health (0 = destroyed) - legacy, use current_health from BuildingBase
var decay_rate: float = 0.5  # Health lost per second (land claim decays slowest)
const DECAY_MAX_HEALTH: float = 100.0
var is_raidable: bool = false  # Whether building inventory can be raided (clan died)

# OPTIMIZATION: Throttle health bar updates during decay
var _health_bar_update_frame: int = 0
const HEALTH_BAR_UPDATE_INTERVAL: int = 5  # Update every 5 frames (~12 times per second at 60fps)

# Step 11: Role pools (player overrides). Default 20% defend, 20% search when unassigned.
var assigned_defenders: Array = []  # Node refs; prune invalid when used
var assigned_searchers: Array = []
var defend_ratio: float = 0.2
var search_ratio: float = 0.2
var ranged_ratio: float = 0.5

# Persisted preference: 0 = auto (baseline n/4 + drag pool); >0 = min slots ceil(n * ratio). ClanBrain applies (single quota writer).
@export var player_defend_ratio: float = 0.0
var _player_quota_timer: float = 0.0
const PLAYER_QUOTA_UPDATE_INTERVAL: float = 1.5  # Throttle NPC scans

# Phase 3 Part C: ClanBrain reference (AI controller for NPC clans)
# Note: Type is RefCounted (ClanBrain extends RefCounted) - loaded dynamically
var clan_brain: RefCounted = null

# Item reservations for production jobs (prevents two workers picking up same items from claim)
# Key: worker.get_instance_id(), Value: Dictionary {ResourceType (int): amount}
var _reserved_items: Dictionary = {}

# Alert throttling to avoid spam from per-NPC intrusion checks
var _last_alert_time: float = 0.0
var _last_alert_level: int = 0
const ALERT_THROTTLE_SEC: float = 0.5

# Step 5: EnemiesInClaim - event-driven list of enemies inside claim (body_entered/exited)
var _enemies_in_claim: Array = []
var _enemies_zone: Area2D = null

signal emergency_defend_triggered

func _ready() -> void:
	if EntityRegistry:
		EntityRegistry.register(self)
	# Get nodes safely
	sprite = get_node_or_null("Sprite") as Sprite2D
	radius_indicator = get_node_or_null("RadiusIndicator") as Node2D
	
	# Create inventory (6 slots, stacking enabled, no stack limit for testing) if not already set
	# CRITICAL: Only create if not already set (main.gd might have set it before _ready() runs)
	if not inventory:
		var n: int = BalanceConfig.land_claim_inventory_slots if BalanceConfig else 40
		var mx: int = BalanceConfig.land_claim_inventory_max_stack if BalanceConfig else 999999
		inventory = InventoryData.new(n, true, mx)
		if DebugConfig.enable_debug_mode:
			print("🔵 LAND_CLAIM._READY: Created NEW inventory for %s (inventory=%s)" % [clan_name, inventory])
	else:
		if DebugConfig.enable_debug_mode:
			print("🔵 LAND_CLAIM._READY: Using EXISTING inventory for %s (inventory=%s, slot_count=%d)" % [clan_name, inventory, inventory.slot_count if inventory else 0])
		if inventory and BalanceConfig:
			var target_slots: int = BalanceConfig.land_claim_inventory_slots
			var target_stack: int = BalanceConfig.land_claim_inventory_max_stack
			if inventory.slot_count < target_slots or inventory.max_stack < target_stack:
				inventory.upgrade_storage(target_slots, target_stack)

	# Playtest: buildings spawn empty (no starting GRAIN/WOOD)
	
	# Create collision area for interaction
	_setup_collision()
	_setup_visuals()
	_setup_clan_name_label()
	_draw_radius()
	
	# Manual z_index by sprite foot + offset so player stays in front until past building
	if sprite:
		sprite.z_as_relative = false
		YSortUtils.update_building_draw_order(sprite, self)
	
	# Add to group for easy finding
	add_to_group("buildings")
	add_to_group("land_claims")
	
	# Step 5: EnemiesInClaim zone (body_entered/exited)
	_setup_enemies_in_claim()
	_setup_area_of_hunt()
	
	# Setup health bar
	_setup_health_bar()
	
	# Phase 3 Part C: Initialize ClanBrain for all clans (limited mode for player-owned)
	_initialize_clan_brain()
	
	# Enable processing for decay and ClanBrain updates
	set_process(true)
	if ClaimBuildingIndex:
		claim_destroyed.connect(ClaimBuildingIndex._on_claim_destroyed)

func _setup_collision() -> void:
	# Create an Area2D for clicking/interaction
	_collision_area = Area2D.new()
	_collision_area.name = "InteractionArea"
	_collision_area.input_pickable = true
	_collision_area.collision_layer = 1
	_collision_area.collision_mask = 0
	var vp := get_viewport()
	if vp:
		vp.physics_object_picking = true
	
	var collision_shape := CollisionShape2D.new()
	var shape := CircleShape2D.new()
	shape.radius = 32.0  # Clickable area (native)
	collision_shape.shape = shape
	_collision_area.add_child(collision_shape)
	
	# Enable input detection
	_collision_area.input_event.connect(_on_input_event)
	# input_ray_pickable is deprecated in Godot 4 - input events work automatically
	
	add_child(_collision_area)

func get_effective_aoh_radius() -> float:
	var base: float = aoh_radius
	if NPCConfig:
		base = NPCConfig.aoh_radius_base
	var r: float = base * aoh_radius_trait_multiplier
	if NPCConfig:
		r = clampf(r, NPCConfig.aoh_radius_min, NPCConfig.aoh_radius_max)
	return r

func get_huntables_in_aoh() -> Array:
	_refresh_huntables_in_aoh_from_overlap()
	_prune_huntables_in_aoh()
	return _huntables_in_aoh.duplicate()

func _refresh_huntables_in_aoh_from_overlap() -> void:
	if not _aoh_authority_ok():
		return
	_refresh_lists_from_grid()


func _refresh_lists_from_grid() -> void:
	if HostileEntityIndex == null:
		return
	var prey: Array = HostileEntityIndex.get_in_range(global_position, get_effective_aoh_radius(), HostileEntityIndex.FILTER_HUNT_PREY, self)
	_huntables_in_aoh.clear()
	for body in prey:
		if body is Node2D and _is_huntable_wild_in_aoh(body):
			_huntables_in_aoh.append(body)
	var foes: Array = HostileEntityIndex.get_in_range(global_position, radius, HostileEntityIndex.FILTER_CLAIM_HOSTILES, self)
	_enemies_in_claim.clear()
	for body in foes:
		if _is_enemy_of_claim(body):
			_enemies_in_claim.append(body)

func _prune_huntables_in_aoh() -> void:
	var valid: Array = []
	for b in _huntables_in_aoh:
		if is_instance_valid(b) and _is_huntable_wild_in_aoh(b):
			valid.append(b)
	_huntables_in_aoh = valid

func _aoh_authority_ok() -> bool:
	var mp: MultiplayerAPI = get_multiplayer()
	if mp == null or not mp.has_multiplayer_peer():
		return true
	return mp.is_server()

func _setup_area_of_hunt() -> void:
	_aoh_zone = Area2D.new()
	_aoh_zone.name = "AreaOfHunt"
	_aoh_zone.monitoring = false
	_aoh_zone.monitorable = false
	_aoh_zone.collision_layer = 0
	_aoh_zone.collision_mask = 3  # Same as EnemiesInClaim: player + NPC CharacterBody layers
	var shape := CircleShape2D.new()
	shape.radius = get_effective_aoh_radius()
	var cs := CollisionShape2D.new()
	cs.shape = shape
	_aoh_zone.add_child(cs)
	_aoh_zone.body_entered.connect(_on_aoh_body_entered)
	_aoh_zone.body_exited.connect(_on_aoh_body_exited)
	add_child(_aoh_zone)
	call_deferred("_refresh_aoh_collision_radius")
	call_deferred("_scan_overlapping_huntables_in_aoh")


func _scan_overlapping_huntables_in_aoh() -> void:
	## Godot does not emit body_entered for bodies already overlapping when the area appears or when they spawn inside it.
	_refresh_huntables_in_aoh_from_overlap()

func _refresh_aoh_collision_radius() -> void:
	if not _aoh_zone or not is_instance_valid(_aoh_zone):
		return
	var cs: CollisionShape2D = _aoh_zone.get_child(0) as CollisionShape2D
	if cs and cs.shape is CircleShape2D:
		(cs.shape as CircleShape2D).radius = get_effective_aoh_radius()

func _is_huntable_wild_in_aoh(body: Node) -> bool:
	if not body or not is_instance_valid(body):
		return false
	if not body.is_in_group("npcs"):
		return false
	var nt: String = str(body.get("npc_type")) if body.get("npc_type") != null else ""
	if NPCConfig == null:
		return false
	if not NPCConfig.is_ai_hunt_prey_type(nt):
		return false
	var bclan: String = ""
	if body.has_method("get_clan_name"):
		bclan = body.get_clan_name()
	else:
		bclan = str(body.get("clan_name")) if body.get("clan_name") != null else ""
	if clan_name != "" and bclan != "" and bclan.to_lower() == clan_name.to_lower():
		return false
	# Wild prey inside the claim footprint breaks defend/flee/hunt (must stay in AoH ring only).
	if body is Node2D:
		var dist: float = (body as Node2D).global_position.distance_to(global_position)
		if dist <= radius:
			return false
		if dist > get_effective_aoh_radius():
			return false
	return true

func _on_aoh_body_entered(body: Node2D) -> void:
	if not _aoh_authority_ok():
		return
	if not _is_huntable_wild_in_aoh(body):
		return
	if _huntables_in_aoh.find(body) < 0:
		_huntables_in_aoh.append(body)

func _on_aoh_body_exited(body: Node2D) -> void:
	if not _aoh_authority_ok():
		return
	var idx: int = _huntables_in_aoh.find(body)
	if idx >= 0:
		_huntables_in_aoh.remove_at(idx)


## Register wild prey already inside AoH (e.g. party-hunt-debug seed spawn). Normal path is body_entered.
func register_huntable_in_aoh(body: Node2D) -> void:
	if not _aoh_authority_ok():
		return
	if not _is_huntable_wild_in_aoh(body):
		return
	if _huntables_in_aoh.find(body) < 0:
		_huntables_in_aoh.append(body)

func _setup_enemies_in_claim() -> void:
	_enemies_zone = Area2D.new()
	_enemies_zone.name = "EnemiesInClaimZone"
	_enemies_zone.monitoring = false
	_enemies_zone.monitorable = false
	_enemies_zone.collision_mask = 3  # Layers 1+2: player and NPCs (AOP Phase 2 fix; mask=1 missed NPCs)
	var shape := CircleShape2D.new()
	shape.radius = radius
	var cs := CollisionShape2D.new()
	cs.shape = shape
	_enemies_zone.add_child(cs)
	_enemies_zone.body_entered.connect(_on_enemies_zone_body_entered)
	_enemies_zone.body_exited.connect(_on_enemies_zone_body_exited)
	add_child(_enemies_zone)

func _is_enemy_of_claim(body: Node) -> bool:
	if not body or not is_instance_valid(body):
		return false
	if body.is_in_group("npcs"):
		var bclan: String = body.get_clan_name() if body.has_method("get_clan_name") else (str(body.get("clan_name")) if body.get("clan_name") != null else "")
		if clan_name != "" and bclan == clan_name:
			return false
		var t: String = body.get("npc_type") as String if body.get("npc_type") != null else ""
		if t == "caveman" or t == "clansman":
			return true
	if body.is_in_group("player"):
		if DebugConfig and DebugConfig.is_ignored_by_npcs(body):
			return false
		return not player_owned
	return false

func _on_enemies_zone_body_entered(body: Node2D) -> void:
	if _is_enemy_of_claim(body):
		if _enemies_in_claim.find(body) < 0:
			_enemies_in_claim.append(body)

func _on_enemies_zone_body_exited(body: Node2D) -> void:
	var idx: int = _enemies_in_claim.find(body)
	if idx >= 0:
		_enemies_in_claim.remove_at(idx)

func has_village_intruder() -> bool:
	return _nearest_village_intruder(global_position) != null


func village_target(asker: Node) -> Node2D:
	var gate: Dictionary = village_gate(asker)
	var raw: Variant = gate.get("target")
	if raw is Node2D and is_instance_valid(raw):
		return raw as Node2D
	return null


func village_gate(asker: Node) -> Dictionary:
	## One answer: the man to fight, and why this asker was or was not called.
	if asker == null or not is_instance_valid(asker):
		return {"target": null, "reason": "none"}
	if str(asker.get("npc_type")) == "woman":
		return {"target": null, "reason": "woman"}
	if _asker_is_last_resort(asker):
		return {"target": null, "reason": "last_resort"}
	if not (asker is Node2D):
		return {"target": null, "reason": "none"}
	var band: float = radius * 2.0
	if (asker as Node2D).global_position.distance_to(global_position) > band:
		return {"target": null, "reason": "far"}
	var current: Node2D = _living_person_target(asker)
	if current != null and _body_in_circle(current) and _is_enemy_of_claim(current):
		return {"target": current, "reason": "keep"}
	if current != null:
		return {"target": null, "reason": "busy"}
	var nearest: Node2D = _nearest_village_intruder((asker as Node2D).global_position, asker)
	if nearest != null:
		return {"target": nearest, "reason": "call"}
	return {"target": null, "reason": "none"}


func _nearest_village_intruder(from_pos: Vector2, asker: Node = null) -> Node2D:
	var candidates: Array = []
	for body in get_enemies_in_claim():
		if body == null or not is_instance_valid(body) or not (body is Node2D):
			continue
		if not _body_in_circle(body as Node2D):
			continue
		if not _is_enemy_of_claim(body):
			continue
		candidates.append(body)
	if asker != null and is_instance_valid(asker):
		var picked: Node = CombatTargetPick.pick_best_enemy(from_pos, asker, candidates)
		if picked is Node2D and is_instance_valid(picked):
			return picked as Node2D
	var best: Node2D = null
	var best_d: float = INF
	for body in candidates:
		var d: float = from_pos.distance_squared_to((body as Node2D).global_position)
		if d < best_d:
			best_d = d
			best = body as Node2D
	return best


func _body_in_circle(body: Node2D) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	return global_position.distance_to(body.global_position) <= radius


func _living_person_target(asker: Node) -> Node2D:
	var raw: Variant = asker.get("combat_target")
	if raw == null or not is_instance_valid(raw) or not (raw is Node2D):
		return null
	var body: Node2D = raw as Node2D
	if body.has_method("is_dead") and body.is_dead():
		return null
	var hp: Node = body.get_node_or_null("HealthComponent")
	if hp and bool(hp.get("is_dead")):
		return null
	var kind: String = str(body.get("npc_type")) if body.get("npc_type") != null else ""
	var person: bool = body.is_in_group("player") or kind == "caveman" or kind == "clansman" or kind == "woman"
	if not person:
		return null
	return body


func _asker_is_last_resort(asker: Node) -> bool:
	var hp: Node = asker.get_node_or_null("HealthComponent")
	if hp == null:
		return false
	var max_hp: int = int(hp.get("max_hp"))
	if max_hp <= 0:
		return false
	return int(hp.get("current_hp")) <= maxi(1, max_hp / 3)


func get_enemies_in_claim() -> Array:
	# Prune invalid refs
	var valid: Array = []
	for b in _enemies_in_claim:
		if is_instance_valid(b):
			var th = b.get_node_or_null("HealthComponent")
			if th and th.is_dead:
				continue
			valid.append(b)
	_enemies_in_claim = valid
	return _enemies_in_claim

func _on_input_event(_viewport: Node, _event: InputEvent, _shape_idx: int) -> void:
	# Left click does not open the flag stockpile. Right-click Info and the I key do.
	return

func _on_clicked() -> void:
	# Signal to main that this land claim was clicked
	# Main will handle showing the inventory
	var main: Node = get_tree().get_first_node_in_group("main")
	if main and main.has_method("_on_land_claim_clicked"):
		main._on_land_claim_clicked(self)

func _setup_visuals() -> void:
	if not sprite:
		return
	
	var texture := AssetRegistry.get_landclaim_sprite()
	if texture is Texture2D:
		sprite.texture = texture
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sprite.scale = Vector2.ONE  # Land claim: 1:1 (no scale)
		sprite.position = Vector2.ZERO  # Land claim: centered on node
	_apply_flag_dye()

func _draw_radius() -> void:
	if not radius_indicator:
		return
	
	# Create a circle outline for the radius
	_radius_circle = Line2D.new()
	_radius_circle.width = YSortUtils.WORLD_OVERLAY_LINE_WIDTH_PX
	_radius_circle.default_color = YSortUtils.WORLD_OVERLAY_LINE_HERD_COLOR
	
	# Draw circle with 64 points
	var points := PackedVector2Array()
	var point_count := 64
	for i in point_count:
		var angle := (TAU * i) / point_count
		var point := Vector2(cos(angle), sin(angle)) * radius
		points.append(point)
	# Close the circle
	points.append(points[0])
	
	_radius_circle.points = points
	_radius_circle.visible = false  # Drawn by LandClaimCircles drawer (behind sprites, over ground)
	radius_indicator.add_child(_radius_circle)

func _setup_clan_name_label() -> void:
	# Create a label to display the clan name above the land claim
	_clan_name_label = Label.new()
	_clan_name_label.name = "ClanNameLabel"
	_clan_name_label.text = clan_name
	_clan_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clan_name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_clan_name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Draw above Y-sorted flag sprite (sprite uses update_building_draw_order → high z_index)
	_clan_name_label.z_as_relative = false
	_clan_name_label.z_index = YSortUtils.Z_ABOVE_WORLD
	
	# Style the label - white text with black outline for visibility
	_clan_name_label.add_theme_color_override("font_color", Color.WHITE)
	_clan_name_label.add_theme_color_override("font_shadow_color", Color.BLACK)
	_clan_name_label.add_theme_constant_override("shadow_offset_x", 2)
	_clan_name_label.add_theme_constant_override("shadow_offset_y", 2)
	
	# Make text larger
	var font_size: int = 24
	_clan_name_label.add_theme_font_size_override("font_size", font_size)
	
	add_child(_clan_name_label)
	call_deferred("_layout_clan_name_label")

func _layout_clan_name_label() -> void:
	if not _clan_name_label or not is_instance_valid(_clan_name_label):
		return
	_clan_name_label.reset_size()
	var sz: Vector2 = _clan_name_label.size
	if sz.x < 1.0:
		sz = _clan_name_label.get_minimum_size()
	# Top-center of label sits above node origin (flag pole base)
	_clan_name_label.position = Vector2(-sz.x * 0.5, CLAN_NAME_LABEL_OFFSET_Y)

var _flag_dye: Color = Color.WHITE


func _apply_flag_dye() -> void:
	var pcs: Node = get_node_or_null("/root/PlaceholderCardService")
	if pcs and pcs.has_method("hide_dye_for_clan") and clan_name != "":
		_flag_dye = pcs.call("hide_dye_for_clan", clan_name)
	else:
		_flag_dye = Color.WHITE
	_refresh_flag_modulate()


func _refresh_flag_modulate() -> void:
	if sprite == null:
		return
	var health_percent := 1.0
	if is_decaying:
		health_percent = decay_health / DECAY_MAX_HEALTH
	sprite.modulate = Color(_flag_dye.r * health_percent, _flag_dye.g * health_percent, _flag_dye.b * health_percent, 1.0)


func set_clan_name(clan_name_param: String) -> void:
	clan_name = clan_name_param.to_upper()
	_apply_flag_dye()
	# Don't truncate - display full clan name (e.g., "DA KUEY", "HO GEEN")
	# The naming convention generates names like "Cv CvCv" or "Cv CvvC" which can be up to 7 characters
	
	# Update label if it exists
	if _clan_name_label:
		_clan_name_label.text = clan_name
		# Auto-size label to fit text
		_clan_name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		_clan_name_label.clip_contents = false
		call_deferred("_layout_clan_name_label")
	
	queue_redraw()

# Item reservation for production jobs - prevents PickUpTask race when multiple buildings share same claim
func get_reserved_count(type: ResourceData.ResourceType) -> int:
	var total := 0
	for worker_id in _reserved_items:
		var items: Dictionary = _reserved_items[worker_id]
		if items.has(int(type)):
			total += items[int(type)]
	return total

func reserve_items(worker: Node, items: Dictionary) -> bool:
	"""Reserve items for a worker. items = {ResourceType (int): amount}. Returns false if not enough available."""
	if not worker or not inventory:
		return false
	_prune_reserved_items()
	for type_int in items:
		var amount: int = items[type_int]
		var type_enum: ResourceData.ResourceType = type_int as ResourceData.ResourceType
		var available: int = inventory.get_count(type_enum) - get_reserved_count(type_enum)
		if available < amount:
			return false
	var wid: int = worker.get_instance_id()
	if not _reserved_items.has(wid):
		_reserved_items[wid] = {}
	var my_res: Dictionary = _reserved_items[wid]
	for type_int in items:
		my_res[type_int] = my_res.get(type_int, 0) + items[type_int]
	return true

func release_items(worker: Node) -> void:
	if not worker:
		return
	_reserved_items.erase(worker.get_instance_id())
	_prune_reserved_items()

func release_items_by_id(worker_id: int) -> void:
	"""Release by worker instance ID - for death/invalid-npc when worker ref is gone."""
	if worker_id != 0:
		_reserved_items.erase(worker_id)
	_prune_reserved_items()

func release_items_partial(worker: Node, items: Dictionary) -> void:
	"""Partial release when items are consumed (e.g. PickUp succeeds). Reduces reservation by amount."""
	if not worker or items.is_empty():
		return
	var wid: int = worker.get_instance_id()
	if not _reserved_items.has(wid):
		return
	var my_res: Dictionary = _reserved_items[wid]
	for type_int in items:
		var amt: int = items[type_int]
		var current: int = my_res.get(type_int, 0)
		my_res[type_int] = max(0, current - amt)
		if my_res[type_int] <= 0:
			my_res.erase(type_int)
	if my_res.is_empty():
		_reserved_items.erase(wid)

func _prune_reserved_items() -> void:
	# Reservation cleanup happens via release_items() when job ends
	pass

# Step 11: Role pool helpers. Prune invalid refs when mutating.
func _prune_defenders() -> void:
	var valid: Array = []
	for n in assigned_defenders:
		if is_instance_valid(n) and not (n.has_method("is_dead") and n.is_dead()):
			valid.append(n)
	assigned_defenders = valid

func _prune_searchers() -> void:
	var valid: Array = []
	for n in assigned_searchers:
		if is_instance_valid(n) and not (n.has_method("is_dead") and n.is_dead()):
			valid.append(n)
	assigned_searchers = valid

func add_defender(npc: Node) -> void:
	if not npc or not is_instance_valid(npc):
		return
	_prune_defenders()
	if npc in assigned_defenders:
		return
	assigned_defenders.append(npc)

func remove_defender(npc: Node) -> void:
	_prune_defenders()
	assigned_defenders.erase(npc)

func add_searcher(npc: Node) -> void:
	if not npc or not is_instance_valid(npc):
		return
	_prune_searchers()
	if npc in assigned_searchers:
		return
	assigned_searchers.append(npc)

func remove_searcher(npc: Node) -> void:
	_prune_searchers()
	assigned_searchers.erase(npc)

func remove_npc_from_pools(npc: Node) -> void:
	"""Clear NPC from both pools (e.g. on Clear assignment or death)."""
	remove_defender(npc)
	remove_searcher(npc)

# Phase 3: Lazy eviction helpers - NPCs call these to check if they should stay in role
func should_i_defend(npc: Node) -> bool:
	"""Check if NPC should continue defending. Returns false if over quota."""
	if not npc or not is_instance_valid(npc):
		return false
	_prune_defenders()
	
	# The men left at home keep the land claim until the raid ends, even after one step off the edge.
	if bool(npc.get_meta("raid_home_posted", false)):
		if npc not in assigned_defenders:
			add_defender(npc)
		return true
	# If not in pool, can't defend
	if npc not in assigned_defenders:
		return false
	
	# Check quota
	var quota: int = get_meta("defender_quota", 0)
	var current_count: int = assigned_defenders.size()
	
	# If over quota and this NPC isn't one of the first N defenders, evict
	if current_count > quota:
		var npc_index: int = assigned_defenders.find(npc)
		if npc_index >= quota:
			return false  # This NPC should leave
	
	return true

func should_i_search(npc: Node) -> bool:
	"""Check if NPC should continue searching. Returns false if over quota."""
	if not npc or not is_instance_valid(npc):
		return false
	_prune_searchers()
	
	# If not in pool, can't search
	if npc not in assigned_searchers:
		return false
	
	# Check quota
	var quota: int = get_meta("searcher_quota", 0)
	var current_count: int = assigned_searchers.size()
	
	# If over quota and this NPC isn't one of the first N searchers, evict
	if current_count > quota:
		var npc_index: int = assigned_searchers.find(npc)
		if npc_index >= quota:
			return false  # This NPC should leave
	
	return true

func hide_area_circle() -> void:
	"""Hide the land claim area circle when clan dies"""
	set_meta("circle_hidden", true)  # LandClaimCircles drawer skips drawing
	if _radius_circle:
		_radius_circle.visible = false
		print("💀 Land claim area circle hidden for clan %s" % clan_name)

# === Phase 3 Part C: Alert System ===

func trigger_alert(level: int) -> void:
	"""Trigger an alert on this land claim's ClanBrain.
	level: 0=NONE, 1=INTRUDER, 2=SKIRMISH, 3=RAID"""
	var now: float = Time.get_ticks_msec() / 1000.0
	# Throttle: skip same level within 0.5s; allow escalation (higher level) immediately
	if level <= _last_alert_level and (now - _last_alert_time) < ALERT_THROTTLE_SEC:
		return
	_last_alert_level = level
	_last_alert_time = now
	if clan_brain:
		clan_brain.on_alert(level)
	# Emit for horn audio when RAID (auto or manual will call start_player_emergency_defend for manual)
	if level >= 3:
		emergency_defend_triggered.emit()

func report_intruder() -> void:
	"""Report an intruder detected in the land claim area."""
	trigger_alert(1)  # INTRUDER

func report_skirmish() -> void:
	"""Report combat started in the land claim area."""
	trigger_alert(2)  # SKIRMISH

func report_raid() -> void:
	"""Report a raid in progress (multiple enemies or building attacked)."""
	trigger_alert(3)  # RAID

func start_player_emergency_defend() -> void:
	"""Player clicked DEFEND from land claim dropdown (last resort). Tell ClanBrain to keep defenders until cooldown since last intrusion."""
	if clan_brain and clan_brain.has_method("start_player_emergency_defend"):
		clan_brain.start_player_emergency_defend()
		emergency_defend_triggered.emit()

func get_clan_brain() -> RefCounted:
	"""Get the ClanBrain controller for this land claim (ClanBrain extends RefCounted)."""
	return clan_brain

func get_threat_level() -> float:
	"""Get the current threat level (0.0 - 1.0) from ClanBrain."""
	if clan_brain:
		return clan_brain.get_threat_level()
	return 0.0

func get_strategic_state() -> int:
	"""Get the current strategic state from ClanBrain.
	Returns: 0=PEACEFUL, 1=DEFENSIVE, 2=AGGRESSIVE, 3=RAIDING, 4=RECOVERING"""
	if clan_brain:
		return clan_brain.get_strategic_state()
	return 0  # PEACEFUL

func is_raiding() -> bool:
	"""Check if this clan is currently raiding."""
	if clan_brain:
		return clan_brain.is_raiding()
	return false

func get_clan_strength() -> float:
	"""Get overall clan strength (0.0 - 1.0)."""
	if clan_brain:
		return clan_brain.get_clan_strength()
	return 0.0

func get_clan_brain_debug() -> Dictionary:
	"""Get debug info from the clan brain for UI/debugging."""
	if clan_brain:
		return clan_brain.get_debug_info()
	return {}

func take_damage(damage: float) -> void:
	"""Take damage from player/NPC attacks (enemy can damage land claim)"""
	decay_health -= damage
	decay_health = max(0.0, decay_health)
	if not is_decaying:
		is_decaying = true
		is_raidable = true
	_update_health_bar()
	if decay_health <= 0.0:
		_destroy_building()

func start_decay() -> void:
	"""Start building decay when clan dies"""
	if is_decaying:
		return  # Already decaying
	
	is_decaying = true
	decay_health = DECAY_MAX_HEALTH
	is_raidable = true  # Building inventory can now be raided
	print("💀 Land claim building for clan %s started decaying (raidable: %s)" % [clan_name, is_raidable])

func _initialize_clan_brain() -> void:
	"""Initialize the ClanBrain AI controller for this land claim."""
	if clan_brain != null:
		return  # Already initialized
	
	# Load and create ClanBrain
	var ClanBrainClass = load("res://scripts/ai/clan_brain.gd")
	if ClanBrainClass:
		clan_brain = ClanBrainClass.new(self)
	else:
		push_error("Failed to load ClanBrain script for land claim: %s" % clan_name)

func _update_player_defender_quota() -> void:
	"""Immediate quota from ClanBrain (drag defend/work, UI). Refreshes fighter list so n/4 matches current roster."""
	if clan_brain and clan_brain.has_method("_refresh_clan_members"):
		clan_brain._refresh_clan_members()
	if clan_brain and clan_brain.has_method("_update_defender_assignments"):
		clan_brain._update_defender_assignments()


func set_sim_zones_monitoring(enabled: bool) -> void:
	if _aoh_zone and is_instance_valid(_aoh_zone):
		_aoh_zone.monitoring = enabled
	if _enemies_zone and is_instance_valid(_enemies_zone):
		_enemies_zone.monitoring = enabled


func _process(delta: float) -> void:
	"""Process building decay and ClanBrain updates"""
	_grid_scan_accum += delta
	if _grid_scan_accum >= GRID_SCAN_SEC:
		_grid_scan_accum = 0.0
		if _aoh_authority_ok():
			_refresh_lists_from_grid()
			if has_village_intruder() and clan_brain and clan_brain.has_method("materialize_clan_for_combat"):
				clan_brain.materialize_clan_for_combat()
	
	# Phase 3 Part C: Update ClanBrain (all clans; player quota = n/4 + drag pool)
	# Server-authoritative: clients skip brain simulation (multiplayer-safe).
	if clan_brain and not is_decaying:
		var mp: MultiplayerAPI = get_multiplayer()
		if mp == null or not mp.has_multiplayer_peer() or mp.is_server():
			if clan_brain.has_method("_tick_clan_morale_drift"):
				clan_brain._tick_clan_morale_drift(delta)
			# 2400px claim interest stays on zones and chunks. The brain follows who is actually awake.
			if clan_brain.has_method("tick_sim"):
				clan_brain.tick_sim(delta)
			elif player_owned or not clan_brain.is_dormant:
				clan_brain.update(delta)
			else:
				clan_brain.dormant_update(delta)
	
	if not is_decaying:
		return
	
	# Reduce health over time (land claim decays slowest: 0.5 health/second)
	decay_health -= decay_rate * delta
	decay_health = max(0.0, decay_health)
	
	# Visual feedback: make building darker as it decays
	if sprite:
		_refresh_flag_modulate()
	
	# OPTIMIZATION: Throttle health bar updates (update every N frames instead of every frame)
	_health_bar_update_frame += 1
	if _health_bar_update_frame >= HEALTH_BAR_UPDATE_INTERVAL:
		_health_bar_update_frame = 0
		_update_health_bar()
	
	# If health reaches 0, destroy the building
	if decay_health <= 0.0:
		_destroy_building()

func try_record_clan_extinction(reason: String) -> bool:
	"""Record one clan extinction for chunk budget. Returns true if newly recorded."""
	if clan_name.is_empty():
		return false
	if _clan_death_recorded or bool(_extinction_recorded_clans.get(clan_name, false)):
		_clan_death_recorded = true
		return false
	_clan_death_recorded = true
	_extinction_recorded_clans[clan_name] = true
	if MutationStore:
		MutationStore.record_clan_death_at_world_pos(global_position)
	var chunk := ChunkUtils.get_chunk_coords(global_position) if ChunkUtils else Vector2i.ZERO
	if UnifiedLogger:
		UnifiedLogger.log_system("CLAN_DEATH", {
			"clan": clan_name,
			"reason": reason,
			"chunk_x": chunk.x,
			"chunk_y": chunk.y,
			"x": global_position.x,
			"y": global_position.y,
		})
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("clan_death"):
		pi.clan_death(clan_name, chunk, reason, global_position)
	print("💀 CLAN DEATH recorded: clan=%s reason=%s chunk=(%d,%d)" % [clan_name, reason, chunk.x, chunk.y])
	return true


static func clear_extinction_record_for_tests(clan_name: String = "") -> void:
	if clan_name.is_empty():
		_extinction_recorded_clans.clear()
	else:
		_extinction_recorded_clans.erase(clan_name)


func _destroy_building() -> void:
	"""Destroy the building when decay completes or is attacked (Phase 2)"""
	print("💀 Land claim building for clan %s has been destroyed" % clan_name)
	try_record_clan_extinction("flag_destroyed")

	# Revert women and herd NPCs (sheep, goats) to wild
	_revert_clan_women_to_wild()
	
	# Despawn babies
	_despawn_clan_babies()
	
	# Other clan buildings switch to fast decay
	_start_fast_decay_on_clan_buildings()
	claim_destroyed.emit(clan_name)
	# Inventory despawns with building (no drop)
	# Remove the building
	queue_free()

func _revert_clan_women_to_wild() -> void:
	"""When land claim is destroyed, women and herd NPCs (sheep, goats) of this clan become wild again.
	In-utero pregnancies are cancelled via become_wild() → ReproductionComponent.cancel_pregnancy()."""
	var npcs := get_tree().get_nodes_in_group("npcs")
	for n in npcs:
		if not is_instance_valid(n):
			continue
		var other_type: String = n.get("npc_type") if n.get("npc_type") != null else ""
		if other_type != "woman" and other_type != "sheep" and other_type != "goat":
			continue
		var npc_clan: String = n.get_clan_name() if n.has_method("get_clan_name") else (n.get("clan_name") as String if n.get("clan_name") != null else "")
		if npc_clan != clan_name:
			continue
		# Evict from building first (OccupationSystem or fallback for legacy)
		if OccupationSystem and OccupationSystem.has_ref(n):
			OccupationSystem.unassign(n, "claim_destroyed")
		else:
			# Fallback: legacy women/animals not yet in OccupationSystem
			var buildings := get_tree().get_nodes_in_group("buildings")
			for bld in buildings:
				if not is_instance_valid(bld) or not (bld is BuildingBase):
					continue
				var b: BuildingBase = bld as BuildingBase
				if b.clan_name != clan_name:
					continue
				if b.get_primary_occupant() == n or n in b.animal_slots:
					b.clear_occupant_for_npc(n)
					break
		if n.has_method("become_wild"):
			n.become_wild()
		else:
			n.set_clan_name("", "_destroy_building")
			if n.get("is_herded"):
				n.set("is_herded", false)
				n.set("herder", null)
				n.set("follow_is_ordered", false)
			var fsm = n.get_node_or_null("FSM")
			if fsm and fsm.has_method("_evaluate_states"):
				fsm._evaluate_states()
		print("🔄 %s reverted to wild (land claim destroyed)" % (n.get("npc_name") if n else other_type))

func _despawn_clan_babies() -> void:
	"""When land claim is destroyed, despawn all babies of this clan."""
	var npcs := get_tree().get_nodes_in_group("npcs")
	for n in npcs:
		if not is_instance_valid(n):
			continue
		if n.get("npc_type") != "baby":
			continue
		var npc_clan: String = n.get_clan_name() if n.has_method("get_clan_name") else (n.get("clan_name") as String if n.get("clan_name") != null else "")
		if npc_clan != clan_name:
			continue
		print("💀 Baby %s despawned (land claim destroyed)" % (n.get("npc_name") if n else "baby"))
		n.queue_free()

func _start_fast_decay_on_clan_buildings() -> void:
	"""When land claim is destroyed, other clan buildings switch to fast decay."""
	var buildings := get_tree().get_nodes_in_group("buildings")
	for bld in buildings:
		if not is_instance_valid(bld):
			continue
		if bld == self:
			continue  # Skip self (land claim is being destroyed)
		if bld.clan_name != clan_name:
			continue
		if bld.has_method("start_fast_decay"):
			bld.start_fast_decay()

func _setup_health_bar() -> void:
	BuildingHealthBar.create(self)

func _update_health_bar() -> void:
	var bar: Control = get_node_or_null("HealthBar") as Control
	BuildingHealthBar.update_bar(bar, decay_health, DECAY_MAX_HEALTH)

func _drop_inventory_items(drop_position: Vector2) -> void:
	"""Drop all inventory items as ground items when building is destroyed"""
	if not inventory:
		return
	
	var main = get_tree().get_first_node_in_group("main")
	if not main:
		return
	
	# Get ground item script
	var ground_item_script = load("res://scripts/ground_item.gd") as GDScript
	if not ground_item_script:
		print("⚠️ Failed to load ground_item.gd script")
		return
	
	# Drop each item in inventory
	for i in range(inventory.slot_count):
		var slot = inventory.slots[i]
		if slot == null:
			continue
		
		var item_type = slot.get("item_type")
		var count = slot.get("count", 0)
		
		if item_type != null and count > 0:
			# Spawn ground items in a small radius around the building
			var angle = (TAU * i) / max(1, inventory.slot_count)  # Spread items in a circle
			var offset = Vector2(cos(angle), sin(angle)) * 32.0  # 32px radius
			var item_pos = drop_position + offset
			
			# Create ground item
			var ground_item: Node2D = ground_item_script.new()
			ground_item.set("item_type", item_type)
			ground_item.set("count", count)
			ground_item.global_position = item_pos
			
			# Add to resources container
			var world_objects = main.get_node_or_null("WorldObjects")
			if world_objects:
				world_objects.add_child(ground_item)
				print("💀 Dropped %d %s from destroyed land claim" % [count, item_type])

# Gather / craft jobs — shared with Campfire (Tier 1); see territory_job_service.gd
func generate_gather_job(worker: Node) -> Job:
	return _TerritoryJobService.generate_gather_job(self, worker)

func generate_craft_job(worker: Node) -> Job:
	return _TerritoryJobService.generate_craft_job(self, worker)
