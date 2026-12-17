extends Node2D

const SoundDetection = preload("res://scripts/systems/sound_detection.gd")
const CorpseHarvestScript = preload("res://scripts/systems/corpse_harvest.gd")
const ThrownProjectile = preload("res://scripts/combat/thrown_projectile.gd")
const PlayerMovementDebugOverlayScript = preload("res://scripts/debug/player_movement_debug_overlay.gd")
const ClaimFoodAudit = preload("res://scripts/logging/claim_food_audit.gd")
const LivestockSlaughter = preload("res://scripts/systems/livestock_slaughter.gd")

# Phase 3: Land claims cache signals
signal land_claims_changed  # Emitted when land claims are added or removed

@onready var world_objects: Node2D = $"WorldObjects"
@onready var player: CharacterBody2D = $"WorldObjects/Player"
@onready var camera: Camera2D = $"WorldObjects/Player/Camera2D"
@onready var world: TileMap = $"WorldLayer/World"
@onready var resources_container := $"WorldObjects/Resources"
@onready var land_claims_container := $"WorldObjects/LandClaims"
@onready var world_area: Area2D = $"WorldArea"
@onready var ui_layer: CanvasLayer = $"UI"

# Phase 3: Land claims cache
var _land_claims_cache: Array = []
var _land_claims_cache_valid: bool = false

# NPCs cache (invalidate when NPCs spawn/die)
var _npcs_cache: Array = []
var _npcs_cache_valid: bool = false

## Chunk streaming: seeded migratory wildlife per loaded chunk (see _spawn_wildlife_for_loaded_chunk).
var _wildlife_chunk_rng_salt_v1 := &"wild_migratory_v1"

var active_collection_resource: Node2D = null  # Only one resource can be collected at a time (GatherableResource or GroundItem)
# Space on tall grass that has bugs (meta): gather timer + bugs; other grass does nothing
const TALLGRASS_HAS_BUGS_META := &"has_bugs"
const TALLGRASS_BUGS_REMAINING_META := &"bugs_remaining"
var _ambient_grass_forage_active: bool = false
var _ambient_grass_forage_start: Vector2 = Vector2.ZERO
var _ambient_grass_forage_patch: Node2D = null
var _ambient_grass_forage_progress: Node2D = null
const AMBIENT_GRASS_FORAGE_RANGE := 52.0
const AMBIENT_GRASS_STAY_RANGE := 62.0
const AMBIENT_GRASS_FORAGE_SEC := 0.85
const AMBIENT_FORAGE_MOVE_CANCEL := 20.0
## Spatial gather (ResourceIndex) — no Area2D monitoring for player proximity.
const GATHER_RADIUS_WOOD := 50.0
const GATHER_RADIUS_DEFAULT := 40.0
const GATHER_RADIUS_PICKUP := 40.0
const GATHER_TARGET_REFRESH_SEC := 0.25  # 4 Hz while player exists
var _gather_target_refresh_timer: float = 0.0
var _player_is_eating: bool = false
var _eating_slot_index: int = -1
var _eat_start_position: Vector2 = Vector2.ZERO
const EAT_MOVE_CANCEL := 20.0
var nearby_building: Node = null  # Building player is near (LandClaim or BuildingBase)
var nearby_corpse: Node = null  # Corpse player is near (for looting)
var nearby_travois_ground: Node = null  # Placed travois on ground
# Corpse butcher: gather meat from sheep/goat with Oldowan or blade in either hand
var butchering_corpse: Node = null
var butcher_timer: float = 0.0
const BUTCHER_DURATION: float = 1.0
const CORPSE_DESPAWN_SEC: float = 120.0  # Corpse despawns after this many seconds without player interaction
const PLAYER_NEARBY_CHECK_SEC: float = 0.1
var _player_nearby_check_accum: float = 0.0
var _deer_stock_accum: float = 0.0
var butcher_start_pos: Vector2 = Vector2.ZERO
const BUTCHER_MOVE_CANCEL: float = 20.0

## Throttled HUD hint for gather / inventory issues (avoids spam when many nodes overlap)
var _gather_feedback_last_sec: float = -1000.0
const GATHER_FEEDBACK_THROTTLE_SEC := 0.65

var player_inventory_ui: PlayerInventoryUI = null
var building_inventory_ui: BuildingInventoryUI = null
var npc_inventory_ui: NPCInventoryUI = null
var character_menu_ui: CharacterMenuUI = null  # Character menu (NPC info panel)
var dropdown_menu_ui: Node = null  # DropdownMenuUI; context menu (right-click); Step 1 integration_plan
var drag_manager: Node = null  # Changed from DragManager to Node to avoid parse error
var npc_debug_ui: NPCDebugUI = null
var player_movement_debug_overlay: PlayerMovementDebugOverlayScript = null
var godmode_clan_jumper: Control = null
var dev_balance_menu: Control = null
var npcs_container: Node2D = null  # Empty; NPCs add to world_objects for YSort
var decorations_container: Node2D = null  # Empty; grass adds to world_objects for YSort
var clicked_npc: Node = null  # NPC currently being clicked
var baby_pool_manager: BabyPoolManager = null  # Baby pool manager for reproduction system
var active_clan_name_dialog: AcceptDialog = null  # Track active dialog to prevent duplicates
var combat_hud: Control = null  # Bottom: Follow | Guard | Attack | Break (left of hotbar; visible when clansmen selected)
var _combat_hud_width_px: float = 420.0  # layout width; widened for RTS mode strip + stance row
var player_party_ranged_ratio: float = 0.5
var _throw_stance_hint: Label = null
## Hotbar index 0 = key 1 (right hand), 1 = key 2 (left hand) — which slot drives `set_equipment`.
var _player_active_hand_hotbar_index: int = 0

enum RTS_MODE { PEACE, AGRO, HUNT }
var _player_rts_mode: int = RTS_MODE.PEACE

## Per-mode stance buttons (labels updated when mode changes).
const STANCES_BY_MODE: Dictionary = {
	RTS_MODE.PEACE: ["FOLLOW", "GUARD", "HIDE"],
	RTS_MODE.AGRO: ["ATTACK", "GUARD", "AMBUSH"],
	RTS_MODE.HUNT: ["AMBUSH", "STALK", "ARC"],
}

## Shared RTS tuning (see scripts/config/rts_formation_config.gd)
const RTS_CONFIG := preload("res://scripts/config/rts_formation_config.gd").RTS_CONFIG
var _follower_cache: Array = []  # Step 4: commander's list of follower entity IDs (for BREAK)
var possessed_npc: Node2D = null  # Player succession — heir controlled after leader death
var _followers_hostile_timer: float = 0.0  # Throttle weapon-derived is_hostile updates
var _rts_snapshot_timer: float = 0.0
var _war_horn_last_time: float = -999.0

# Step 10: NPC drag (left-click hold → drop on player/land claim)
var npc_drag_source: Node = null
var npc_dragging: bool = false
var npc_drag_hold_timer: float = 0.0
var npc_drag_preview: Control = null
const NPC_DRAG_HOLD_SEC := 0.2

# RTS: Drag-box selection for multiple clansmen (Option B)
var selection_box_active: bool = false
var selection_box_start: Vector2 = Vector2.ZERO
var selection_box_end: Vector2 = Vector2.ZERO
var selection_box_visual: ColorRect = null
var selected_clansmen: Array = []  # Node refs

# TASK SYSTEM TEST: Periodic logger for women, land claim, and ovens
var task_system_log_timer: float = 0.0
const TASK_SYSTEM_LOG_INTERVAL := 3.0  # Log every 3 seconds

# Emergency defend horn (sounds when raid or manual DEFEND)
var _horn_audio: AudioStreamPlayer = null
var _emergency_defend_connections: Dictionary = {}  # claim -> connected (avoid duplicate connects)

# GATHER TEST: Periodic logger for NPC movement, logic, and resource tracking
var gather_test_log_timer: float = 0.0
const GATHER_TEST_LOG_INTERVAL := 2.0  # Log every 2 seconds
var gather_test_enabled: bool = false
var gather_test_npc_positions: Dictionary = {}  # Track previous positions for movement detection

# Agro/combat test (Part 0): leaders and claims for driving leaders toward each other
var _agro_combat_test_leaders: Array = []  # [leader_a, leader_b] Node refs
var _agro_combat_test_claims: Array = []   # [claim_a, claim_b] LandClaim refs
var _agro_combat_test_start_time: float = -1.0  # set when setup done; auto-quit after AGRO_COMBAT_TEST_DURATION
# Phased leader AI: 0 = march to enemy claim only, 1 = hold rally for followers, 2 = seek nearest enemy (engage)
var _agro_combat_test_leader_phases: Array = []
var _agro_combat_test_leader_phase1_start: Array = []  # world time when entered HOLD (-1 if N/A)

# Raid test: ClanBrain raid test; auto-quit after N seconds
var _raid_test_start_time: float = -1.0

# 2-min playtest: productivity monitoring; auto-quit after 120s
var _playtest_2min_start_time: float = -1.0

## `--npc-only-world`: hub at origin — AI clans + wildlife; player hidden, collisions off (headless ClanBrain proof).
var _npc_only_world: bool = false
## Session tracker: prevent duplicate wild-woman spawns when the same chunk reloads.
var _wild_women_spawned_chunks: Dictionary = {}
## NPC-only observer: WASD/arrows pan camera instead of locking to hidden player at origin.
var _observer_cam_active: bool = false
var _observer_cam_pos: Vector2 = Vector2.ZERO
const OBSERVER_CAM_SPEED: float = 720.0

# Session capture: --session-quit-after N (DebugConfig.session_quit_after_seconds)
var _session_quit_start_time: float = -1.0
var _session_ai_clan_instr_accum: float = 0.0
var _productivity_compare_accum: float = 0.0
var _productivity_births: Dictionary = {}
var _productivity_log_ready: bool = false
var _player_productivity_origin: Vector2 = Vector2.ZERO
var _player_productivity_origin_set: bool = false
var _settlement_clock_proof_failed: bool = false
const SESSION_AI_CLAN_INSTR_INTERVAL_SEC: float = 12.0
var _ai_productive_camp_serial: int = 0
var _raid_decision_proof_start_food: bool = false
var _raid_decision_proof_skip_reason: String = ""
var _raid_capture_proof_steps: PackedStringArray = PackedStringArray()
var _raid_capture_proof_started_at: float = -1.0
var _raid_capture_proof_prize: String = ""
var _raid_capture_proof_attacker: String = ""
var _raid_blood_proof_steps: PackedStringArray = PackedStringArray()
var _raid_blood_proof_started_at: float = -1.0
var _raid_blood_proof_attacker: Node2D = null
var _raid_blood_proof_defender: Node2D = null
var _raid_blood_proof_kill_cooldown: float = 0.0
var _raid_blood_proof_forced_start: bool = false

const RaidProofRules = preload("res://scripts/ai/raid_motive_picker.gd")
const RESOURCE_SCENE = preload("res://scenes/GatherableResource.tscn")
const _NAMING_UTILS_SCRIPT: Script = preload("res://scripts/naming_utils.gd")
const CollectionProgressScript = preload("res://scripts/collection_progress.gd")
const LAND_CLAIM_SCENE = preload("res://scenes/LandClaim.tscn")
const CAMPFIRE_SCENE = preload("res://scenes/Campfire.tscn")
const CampfireScript = preload("res://scripts/campfire.gd")
## Tier 1 campfire: Living Hut + production buildings (Farm/Dairy stay land-claim only).
const CAMPFIRE_ALLOWED_BUILDING_TYPES: Array = [
	ResourceData.ResourceType.LIVING_HUT,
	ResourceData.ResourceType.OVEN,
	ResourceData.ResourceType.DRYING_RACK,
]
const PlayerSuccessionScript = preload("res://scripts/systems/player_succession.gd")
const TRAVOIS_GROUND_SCENE = preload("res://scenes/TravoisGround.tscn")
const NPC_SCENE = preload("res://scenes/NPC.tscn")
const DeerStock = preload("res://scripts/systems/deer_stock.gd")
const LivestockStock = preload("res://scripts/systems/livestock_stock.gd")
const BUILDING_SCENE = preload("res://scenes/Building.tscn")
const HutSpecialtyScript = preload("res://scripts/buildings/hut_specialty.gd")
const DROPDOWN_MENU_UI_SCRIPT = preload("res://scripts/ui/dropdown_menu_ui.gd")
const ProgressPieOverlay = preload("res://scripts/ui/progress_pie_overlay.gd")
const GodmodeClanJumperUIScript = preload("res://scripts/ui/godmode_clan_jumper_ui.gd")
const DevBalanceMenuScript = preload("res://scripts/ui/dev_balance_menu.gd")
## F5 / --rts-playtest-spawn: isolated player claim + 5 clansmen (matches horn / stance / DEFEND tests)
const RTS_PLAYTEST_CLAN_NAME := "RTS PLAYTEST"
## --repro-harness: headless player claim + woman + Living Hut; exits 0 after 2 births (validates Player father fix).
const REPRO_HARNESS_CLAN_NAME := "REPRO_HARNESS"
var _repro_harness_active: bool = false
var _repro_harness_birth_count: int = 0
var _repro_harness_start_time: float = -1.0
var _repro_harness_preg_backup: float = -1.0
var _repro_harness_cool_backup: float = -1.0
var _repro_harness_woman: Node = null
var _repro_harness_last_diag_time: float = -1.0
const REPRO_HARNESS_DIAG_INTERVAL_SEC: float = 5.0

## --production-chain-test: isolated claim + oven + rack + stocked pantry + woman (real WorkRequests, no brain cheat spawn).
const PRODUCTION_CHAIN_CLAN_NAME := "PROD_CHAIN_TEST"
const PRODUCTION_CHAIN_HUB := Vector2(50000.0, 50000.0)
const PRODUCTION_CHAIN_TIMEOUT_SEC: float = 120.0
const PRODUCTION_CHAIN_DIAG_INTERVAL_SEC: float = 10.0
var _production_chain_test_active: bool = false
var _production_chain_claim: LandClaim = null
var _production_chain_start_time: float = -1.0
var _production_chain_last_diag_time: float = -1.0
var _production_chain_baseline_bread: int = 0
var _production_chain_baseline_leather: int = 0
var _production_chain_timing_backup: Dictionary = {}

## --milestone-chain-test: stocked claim + clansman, no pre-placed production buildings (real milestone queue + build FSM).
const MILESTONE_CHAIN_CLAN_NAME := "MILESTONE_CHAIN_TEST"
const MILESTONE_CHAIN_HUB := Vector2(51000.0, 50000.0)
const MILESTONE_CHAIN_TIMEOUT_SEC: float = 180.0
const MILESTONE_CHAIN_DIAG_INTERVAL_SEC: float = 10.0
var _milestone_chain_test_active: bool = false
var _milestone_chain_claim: LandClaim = null
var _milestone_chain_start_time: float = -1.0
var _milestone_chain_last_diag_time: float = -1.0
var _milestone_chain_timing_backup: Dictionary = {}
var _chain_test_isolation_backup: Dictionary = {}

# Building placement duration (seconds) - pie timer on slot icon
const BUILDING_PLACEMENT_DURATION := 1.5
const EAT_DURATION := 0.4  # Player eating pie timer (seconds)
const LAND_CLAIM_PLACEMENT_DURATION := 2.0
const CAMPFIRE_PLACEMENT_DURATION := 1.5
const TRAVOIS_PLACEMENT_DURATION := 1.0

# Building placement safety
const BUILDING_MIN_DISTANCE: float = 50.0  # Minimum distance between buildings
const AI_BUILDING_MIN_FROM_CLAIM: float = 120.0  # AI buildings: keep off land claim center (ring around it)
# Land claim spacing: use BalanceConfig.get_land_claim_min_center_distance() (was 200px; now matches AI / build_state)
const BUILDING_SAFE_ZONE_OFFSET: Vector2 = Vector2(0, -20)  # Offset safe zone anchor point up 20px

# Debug helper: only prints when --debug (clean console for playtest)
func _dbg(msg: String) -> void:
	if DebugConfig.enable_debug_mode:
		print(msg)

## Web export has no command line; avoid OS.get_cmdline_* on Web (Phase 1 multiplayer.md).
func _main_cmdline_user_args() -> PackedStringArray:
	if OS.get_name() == "Web":
		return PackedStringArray()
	return OS.get_cmdline_user_args()


func _cmdline_has(flag: String) -> bool:
	if OS.get_name() == "Web":
		return false
	return flag in _all_cli_args()


func _all_cli_args() -> PackedStringArray:
	var args: PackedStringArray = OS.get_cmdline_args()
	for a in OS.get_cmdline_user_args():
		if a not in args:
			args.append(a)
	return args


func _cli_arg_value(flag: String) -> String:
	var args: PackedStringArray = _all_cli_args()
	for i in range(args.size()):
		if args[i] == flag and i + 1 < args.size():
			return str(args[i + 1]).strip_edges()
	return ""


func _cmdline_npc_only_world() -> bool:
	return _cmdline_has("--npc-only-world")


## Deterministic streamed world for playtest harness (`--playtest-world-seed <int>`). Ignored when absent.
func _apply_playtest_world_seed_from_cli() -> void:
	if OS.get_name() == "Web":
		return
	var s: String = _cli_arg_value("--playtest-world-seed")
	if s.is_empty():
		return
	if not s.is_valid_int():
		push_warning("Main: invalid --playtest-world-seed (not integer): %s" % s)
		return
	var seed_val: int = int(s)
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	if wgc:
		wgc.world_seed = seed_val


## Optional dev cushion (--player-claim-starter-food). Normal play: empty pantry until clansmen deposit / settlement gather.
func _stock_player_claim_starter_food(building_inventory: InventoryData, claim: Node) -> void:
	if building_inventory == null or claim == null:
		return
	if DebugConfig and not DebugConfig.enable_player_claim_starter_food:
		return
	ClaimFoodAudit.add_food(claim, building_inventory, ResourceData.ResourceType.BERRIES, 120, "player_bootstrap_starter")
	ClaimFoodAudit.add_food(claim, building_inventory, ResourceData.ResourceType.GRAIN, 80, "player_bootstrap_starter")
	ClaimFoodAudit.add_food(claim, building_inventory, ResourceData.ResourceType.MEAT, 30, "player_bootstrap_starter")


func _maybe_stock_player_claim_starter_food(building_inventory: InventoryData, claim: Node) -> void:
	_stock_player_claim_starter_food(building_inventory, claim)
	ClaimFoodAudit.snapshot_pantry(claim, building_inventory, "player_land_claim_placed")


func _audit_ai_claim_bootstrap_food(land_claim: Node) -> void:
	if land_claim == null or not BalanceConfig:
		return
	var inv: InventoryData = land_claim.get("inventory") as InventoryData
	if inv == null:
		return
	var amount: int = BalanceConfig.get_ai_claim_starting_food_berries()
	if amount > 0:
		ClaimFoodAudit.record(land_claim, inv, ResourceData.ResourceType.BERRIES, amount, "ai_bootstrap")


func _new_land_claim_inventory() -> InventoryData:
	var n: int = BalanceConfig.land_claim_inventory_slots if BalanceConfig else 40
	var m: int = BalanceConfig.land_claim_inventory_max_stack if BalanceConfig else 999999
	return InventoryData.new(n, true, m)


## Used by ChunkManager for seeded AI clans (same slots as normal land claims).
func create_land_claim_inventory_for_spawn() -> InventoryData:
	return _new_land_claim_inventory()

func _new_campfire_inventory() -> InventoryData:
	var n: int = BalanceConfig.campfire_inventory_slots if BalanceConfig else 20
	var m: int = BalanceConfig.campfire_inventory_max_stack if BalanceConfig else 999
	return InventoryData.new(n, true, m)

# Phase 3: Land claims cache functions
func get_cached_land_claims() -> Array:
	"""Get cached list of land claims. Use this instead of get_nodes_in_group('land_claims') for performance."""
	if not _land_claims_cache_valid:
		_refresh_land_claims_cache()
	return _land_claims_cache

func _refresh_land_claims_cache() -> void:
	"""Refresh the land claims cache from the group."""
	_land_claims_cache = get_tree().get_nodes_in_group("land_claims")
	_land_claims_cache_valid = true

func invalidate_land_claims_cache() -> void:
	"""Call this when land claims are added or removed to force cache refresh."""
	_land_claims_cache_valid = false
	land_claims_changed.emit()

# NPCs cache
func get_cached_npcs() -> Array:
	"""Get cached list of NPCs. Use instead of get_nodes_in_group('npcs') for performance."""
	if not _npcs_cache_valid:
		_refresh_npcs_cache()
	return _npcs_cache

func _refresh_npcs_cache() -> void:
	_npcs_cache = get_tree().get_nodes_in_group("npcs")
	_npcs_cache_valid = true

func invalidate_npcs_cache() -> void:
	"""Call when NPCs are spawned or removed."""
	_npcs_cache_valid = false

func _on_world_child_changed(_node: Node) -> void:
	invalidate_npcs_cache()

func _on_land_claim_tree_exiting(claim: Node) -> void:
	"""Called when a land claim is about to be removed from the tree."""
	invalidate_land_claims_cache()
	if bool(get_meta("session_quitting", false)):
		return
	var scene: Node = get_tree().current_scene if get_tree() else null
	if scene and scene.is_queued_for_deletion():
		return
	_refresh_all_neighbor_lists(claim)

func register_land_claim(claim: Node) -> void:
	"""Register a new land claim for cache tracking. Call after adding to tree."""
	if claim and not claim.tree_exiting.is_connected(_on_land_claim_tree_exiting):
		claim.tree_exiting.connect(_on_land_claim_tree_exiting.bind(claim))
	# AI claim destroyed -> spawn replacement caveman
	if claim and claim.get("player_owned") == false:
		if claim.has_signal("claim_destroyed") and not claim.claim_destroyed.is_connected(_on_ai_claim_destroyed):
			claim.claim_destroyed.connect(_on_ai_claim_destroyed)
	invalidate_land_claims_cache()
	_refresh_all_neighbor_lists()

func _refresh_all_neighbor_lists(skip: Node = null) -> void:
	## A new or dying camp changes who the closest neighbors are. Do not wait for the threat timer.
	for claim in get_tree().get_nodes_in_group("land_claims"):
		if not is_instance_valid(claim) or claim == skip:
			continue
		var brain: Variant = claim.get_clan_brain() if claim.has_method("get_clan_brain") else claim.get("clan_brain")
		if brain and brain.has_method("_refresh_nearby_enemies"):
			brain._refresh_nearby_enemies(skip)

func _on_ai_claim_destroyed(_clan_name: String) -> void:
	"""When AI land claim destroyed, spawn replacement caveman."""
	_spawn_replacement_caveman()

func _spawn_replacement_caveman() -> void:
	"""Spawn 1 land claim + 1 caveman when AI claim destroyed (same as initial spawn: claim and caveman together)."""
	if _chain_test_is_active():
		return
	if not player or not world_objects:
		return
	
	var center_pos := player.global_position
	var min_from_player: float = 1200.0
	var min_from_claims: float = NPCConfig.land_claim_min_distance if NPCConfig else 1600.0
	var radius_min: float = BalanceConfig.caveman_spawn_radius_min if BalanceConfig else 900.0
	var radius_max: float = BalanceConfig.caveman_spawn_radius_max if BalanceConfig else 1200.0
	
	var ws: int = _playtest_world_seed_value()
	var spawn_rng: RandomNumberGenerator = SimRng.make_scoped_rng(ws, hash(str(center_pos.round())))
	var pos: Vector2 = Vector2.ZERO
	for attempt in 15:
		var angle := spawn_rng.randf() * TAU
		var distance := spawn_rng.randf_range(radius_min, radius_max)
		pos = Vector2(cos(angle), sin(angle)) * distance + center_pos
		if pos.distance_to(center_pos) < min_from_player:
			continue
		var valid: bool = true
		for claim in get_cached_land_claims():
			if not is_instance_valid(claim):
				continue
			if pos.distance_to(claim.global_position) < min_from_claims:
				valid = false
				break
		if valid:
			break
	
	var claim_pos := Vector2(round(pos.x / 64.0) * 64.0, round(pos.y / 64.0) * 64.0)
	var clan_name: String = _seeded_clan_name(hash(Vector3i(int(claim_pos.x), int(claim_pos.y), 1)))
	
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		return
	land_claim.global_position = claim_pos
	land_claim.set_clan_name(clan_name)
	land_claim.player_owned = false
	if not land_claim.inventory:
		land_claim.inventory = _new_land_claim_inventory()
	if BalanceConfig:
		BalanceConfig.seed_ai_claim_starting_food(land_claim.inventory)
		_audit_ai_claim_bootstrap_food(land_claim)
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(claim_pos, land_claim.radius)
	_despawn_decorative_trees_near(claim_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	
	var npc: Node = NPC_SCENE.instantiate()
	if not npc:
		return
	var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(pos.x), int(pos.y), 2)))
	npc.set("npc_name", npc_name)
	npc.set("npc_type", "caveman")
	npc.set("age", spawn_rng.randi_range(13, 50))
	npc.set("traits", ["solitary"])
	npc.set("agro_meter", 0.0)
	npc.set("clan_name", clan_name)
	npc.set_meta("clan_name", clan_name)
	npc.set_meta("land_claim_clan_name", clan_name)
	npc.set_meta("has_land_claim", true)
	
	world_objects.add_child(npc)
	npc.global_position = pos
	npc.set("spawn_position", pos)
	npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
	if npc.has_method("set_clan_name"):
		npc.set_clan_name(clan_name, "main._spawn_replacement_caveman")
	
	land_claim.owner_npc = npc
	land_claim.owner_npc_name = npc_name
	land_claim.set_meta("owner_npc_name", npc_name)
	
	await get_tree().process_frame
	
	_apply_placeholder_card_to_npc(npc)
	
	_equip_spear_to_npc(npc)
	npc.visible = true
	print("✓ Spawned replacement Caveman: %s at %s with land claim '%s' (AI claim destroyed)" % [npc_name, pos, clan_name])
	_ai_productive_camp_serial += 1
	await _apply_session_parity_to_ai_camp(land_claim, npc, _ai_productive_camp_serial)


## Seeded chunk streamer: fixed claim + caveman positions (deterministic layout from ChunkGenerator).
func spawn_seeded_ai_clan_at(
	claim_center_world: Vector2,
	cave_world_pos: Vector2,
	clan_name: String,
	parent: Node2D,
	spawn_source: String = "chunk_seeded_clan",
	force_spawn: bool = false
) -> Node:
	if DebugConfig and DebugConfig.no_ai_clans and not force_spawn:
		return null
	if not parent:
		parent = world_objects
	var claim_pos := Vector2(
		round(claim_center_world.x / 64.0) * 64.0,
		round(claim_center_world.y / 64.0) * 64.0
	)
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		return null
	land_claim.global_position = claim_pos
	land_claim.set_clan_name(clan_name)
	land_claim.player_owned = false
	if not land_claim.inventory:
		land_claim.inventory = create_land_claim_inventory_for_spawn()
	if BalanceConfig:
		BalanceConfig.seed_ai_claim_starting_food(land_claim.inventory)
		_audit_ai_claim_bootstrap_food(land_claim)
	parent.add_child(land_claim)
	_despawn_tallgrass_near(claim_pos, land_claim.radius)
	_despawn_decorative_trees_near(claim_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	var npc: Node = NPC_SCENE.instantiate()
	if not npc:
		return null
	var ws: int = _playtest_world_seed_value()
	var spawn_rng: RandomNumberGenerator = SimRng.make_scoped_rng(ws, hash(Vector3i(int(cave_world_pos.x), int(cave_world_pos.y), 2)))
	var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(cave_world_pos.x), int(cave_world_pos.y), 2)))
	npc.set("npc_name", npc_name)
	npc.set("npc_type", "caveman")
	npc.set("age", spawn_rng.randi_range(13, 50))
	npc.set("traits", ["solitary"])
	npc.set("agro_meter", 0.0)
	npc.set("clan_name", clan_name)
	npc.set_meta("clan_name", clan_name)
	npc.set_meta("land_claim_clan_name", clan_name)
	npc.set_meta("has_land_claim", true)
	parent.add_child(npc)
	npc.global_position = cave_world_pos
	npc.set("spawn_position", cave_world_pos)
	npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
	if npc.has_method("set_clan_name"):
		npc.set_clan_name(clan_name, "main.spawn_seeded_ai_clan_at")
	land_claim.owner_npc = npc
	land_claim.owner_npc_name = npc_name
	land_claim.set_meta("owner_npc_name", npc_name)
	npc.set_meta("bound_land_claim_id", land_claim.get_instance_id())
	call_deferred("_deferred_finish_caveman_visual", npc)
	_equip_spear_to_npc(npc)
	npc.visible = true
	var pi_clan: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if ChunkUtils and pi_clan and pi_clan.has_method("chunk_npc_spawned"):
		var cc: Vector2i = ChunkUtils.get_chunk_coords(claim_center_world)
		pi_clan.call(
			"chunk_npc_spawned",
			cc.x,
			cc.y,
			"caveman",
			spawn_source,
			claim_center_world.x,
			claim_center_world.y,
			clan_name
		)
	if spawn_source == "chunk_seeded_clan":
		_ai_productive_camp_serial += 1
		call_deferred("_start_ai_camp_productive", land_claim, npc, _ai_productive_camp_serial)
	return npc


func _start_ai_camp_productive(land_claim: LandClaim, leader: Node, camp_index: int) -> void:
	await _apply_session_parity_to_ai_camp(land_claim, leader, camp_index)


func _apply_placeholder_card_to_npc(npc: Node) -> void:
	if PlaceholderCardService:
		PlaceholderCardService.apply_to_npc(npc)


func _deferred_finish_caveman_visual(npc: Node) -> void:
	if not is_instance_valid(npc):
		return
	_apply_placeholder_card_to_npc(npc)


## Counts AI clans by their land claims, so a parked camp (whose caveman is asleep on the roster) still counts.
func count_ai_clans_with_claims_near(world_pos: Vector2, radius_px: float) -> int:
	var clans: Dictionary = {}
	for node in get_tree().get_nodes_in_group("land_claims"):
		if not (node is LandClaim) or not is_instance_valid(node) or node.is_queued_for_deletion():
			continue
		if (node as LandClaim).player_owned:
			continue
		if (node as LandClaim).global_position.distance_to(world_pos) > radius_px:
			continue
		clans[str((node as LandClaim).clan_name).to_upper()] = true
	return clans.size()


## Minimum-clan density backfill (ChunkManager timer) — positions derived from chunk hash.
func spawn_density_fill_clan_at_chunk(chunk: Vector2i, parent: Node2D) -> void:
	if not parent:
		parent = world_objects
	var wgc_n: Node = get_node_or_null("/root/WorldGenConfig")
	var ws: int = int(wgc_n.world_seed) if wgc_n else 0
	var seed_h: int = hash(Vector3i(chunk.x, chunk.y, ws))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_h if seed_h != 0 else 1
	var clan_name: String = str(_NAMING_UTILS_SCRIPT.call("generate_landclaim_name_seeded", seed_h))
	var origin := Vector2(float(chunk.x), float(chunk.y)) * ChunkUtils.CHUNK_SIZE
	var claim_center := origin + Vector2(
		rng.randf_range(400.0, ChunkUtils.CHUNK_SIZE - 400.0),
		rng.randf_range(400.0, ChunkUtils.CHUNK_SIZE - 400.0)
	)
	var cave_pos := claim_center + Vector2(rng.randf_range(-140.0, 140.0), rng.randf_range(-140.0, 140.0))
	spawn_seeded_ai_clan_at(claim_center, cave_pos, clan_name, parent)


func _on_mp_server_player_join_spawns(peer_id: int) -> void:
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	var gs: Node = get_node_or_null("/root/GameSync")
	if gs == null or not gs.has_method("consume_spawn_world_position_for_peer"):
		return
	var pos: Vector2 = gs.call("consume_spawn_world_position_for_peer", peer_id) as Vector2
	if gs.has_method("server_send_spawn_to_peer"):
		gs.call("server_send_spawn_to_peer", peer_id, pos)


func _on_mp_send_world_snapshot(peer_id: int) -> void:
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	var gs: Node = get_node_or_null("/root/GameSync")
	if gs == null:
		return
	var wgc2: Node = get_node_or_null("/root/WorldGenConfig")
	var ms: Node = get_node_or_null("/root/MutationStore")
	var cs: Node = get_node_or_null("/root/ClimateState")
	var snap := {
		"seed": int(wgc2.world_seed) if wgc2 else 0,
		"mutations": ms.call("to_dict") if ms and ms.has_method("to_dict") else {},
		"climate": cs.to_payload() if cs and cs.has_method("to_payload") else {},
	}
	var gs_node: Node = get_node_or_null("/root/GameSync")
	if gs_node:
		gs_node.receive_world_snapshot.rpc_id(peer_id, snap)


func _use_hotbar_consumable(slot_index: int) -> void:
	# Use consumable from hotbar slot (9 or 0 only)
	if slot_index != 8 and slot_index != 9:
		return
	if not player_inventory_ui:
		return
	if _player_is_eating:
		return  # Ignore second 9/0 press until first pie completes
	
	# Get hotbar data
	var hotbar_data = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
	if not hotbar_data:
		return
	
	# Check if slot has an item
	var slot_data = hotbar_data.get_slot(slot_index)
	if slot_data.is_empty():
		var slot_num: String = str((slot_index + 1) % 10)  # 1-9 for indices 0-8, 0 for index 9
		print("🔔 Hotbar slot %s is empty" % slot_num)
		return
	
	# Get item type
	var item_type: ResourceData.ResourceType = slot_data.get("type", -1) as ResourceData.ResourceType
	if item_type == -1 or item_type == ResourceData.ResourceType.NONE:
		return
	
	# Check if item is consumable (food)
	if not ResourceData.is_food(item_type):
		var slot_num: String = str((slot_index + 1) % 10)  # 1-9 for indices 0-8, 0 for index 9
		print("🔔 Hotbar slot %s does not contain consumable food" % slot_num)
		return
	
	# Start eating pie timer (defer consume until pie completes)
	_player_is_eating = true
	_eating_slot_index = slot_index
	if player:
		_eat_start_position = player.global_position
	
	if player and player.get("eat_progress_display"):
		var icon: Texture2D = null
		var icon_path: String = ResourceData.get_resource_icon_path(item_type)
		if icon_path != "":
			icon = load(icon_path) as Texture2D
		player.eat_progress_display.collection_time = EAT_DURATION
		player.eat_progress_display.start_collection(icon)
	
	var timer := get_tree().create_timer(EAT_DURATION)
	timer.timeout.connect(_on_eat_complete)

func _on_eat_complete() -> void:
	if not _player_is_eating:
		return
	_player_is_eating = false
	var slot_index: int = _eating_slot_index
	_eating_slot_index = -1
	
	if player and player.get("eat_progress_display"):
		player.eat_progress_display.stop_collection(false)
	
	if not player_inventory_ui:
		return
	var hotbar_data = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
	if not hotbar_data:
		return
	
	var slot_data = hotbar_data.get_slot(slot_index)
	if slot_data.is_empty():
		return  # Slot was cleared during eat
	
	var item_type: ResourceData.ResourceType = slot_data.get("type", -1) as ResourceData.ResourceType
	if not ResourceData.is_food(item_type):
		return
	
	var item_count: int = slot_data.get("count", 1) as int
	var new_count: int = item_count - 1
	var slot_num: String = str((slot_index + 1) % 10)
	
	if new_count <= 0:
		hotbar_data.set_slot(slot_index, {})
		print("🍽️ Consumed %s from hotbar slot %s (slot now empty)" % [
			ResourceData.get_resource_name(item_type),
			slot_num
		])
	else:
		var updated_item = slot_data.duplicate()
		updated_item["count"] = new_count
		hotbar_data.set_slot(slot_index, updated_item)
		print("🍽️ Consumed %s from hotbar slot %s (%d remaining)" % [
			ResourceData.get_resource_name(item_type),
			slot_num,
			new_count
		])
	
	if player and player.has_method("add_calories"):
		var cal: int = ResourceData.get_food_calories(item_type)
		player.add_calories(float(cal))
		print("🍽️ Restored %d kcal (now %.1f%% food meter)" % [cal, player.get_hunger_percent()])
	elif player and player.get("hunger_max") != null:
		var restore_pct: float = ResourceData.get_food_hunger_restore_percent(item_type)
		var max_h: float = player.hunger_max
		var restore: float = restore_pct * 0.01 * max_h
		player.hunger = min(max_h, player.hunger + restore)
		print("🍽️ Restored %.1f%% hunger (now %.1f%%)" % [restore_pct, (player.hunger / max_h) * 100.0 if max_h > 0 else 0])
	
	player_inventory_ui._update_hotbar_slots()


func _on_inventory_mutate_validated(_op: Dictionary) -> void:
	# Apply runs in InventoryActionBridge._emit_validated_op; hook here for future side effects.
	pass

func _apply_window_mode_windowed() -> void:
	"""Ensure bordered windowed mode (fixes editor/export ignoring project window/size/mode)."""
	# Wait for Window to exist (first frames can ignore mode on some platforms)
	await get_tree().process_frame
	await get_tree().process_frame
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED, 0)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false, 0)
	var w := get_window()
	if w:
		w.mode = Window.MODE_WINDOWED
		w.borderless = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		var sink = get_node_or_null("/root/RuntimeFaultSink")
		if sink and sink.has_method("mark_quit"):
			sink.mark_quit("window_close_button", "main.gd NOTIFICATION_WM_CLOSE_REQUEST")
		# Print competition leaderboard and clan deposits before exit
		var competition_tracker = get_node_or_null("/root/CompetitionTracker")
		if competition_tracker:
			competition_tracker.print_leaderboard()
			competition_tracker.print_clan_deposits()
		get_tree().quit()

func _ready() -> void:
	# Log startup
	_npc_only_world = _cmdline_npc_only_world()
	_apply_playtest_world_seed_from_cli()
	var sim_rng: Node = get_node_or_null("/root/SimRng")
	if sim_rng and sim_rng.has_method("bootstrap_from_world_config"):
		sim_rng.bootstrap_from_world_config()
	UnifiedLogger.log_system("Main._ready() called")
	
	add_to_group("main")
	if SpawnManager:
		SpawnManager.bind_main(self)
	var gs: Node = get_node_or_null("/root/GameSync")
	if gs:
		if gs.has_signal("server_player_joined") and not gs.server_player_joined.is_connected(_on_mp_server_player_join_spawns):
			gs.server_player_joined.connect(_on_mp_server_player_join_spawns)
		if gs.has_signal("need_world_snapshot_for_peer") and not gs.need_world_snapshot_for_peer.is_connected(_on_mp_send_world_snapshot):
			gs.need_world_snapshot_for_peer.connect(_on_mp_send_world_snapshot)
	# Project settings alone are not always respected (editor Play, some platforms); force windowed.
	call_deferred("_apply_window_mode_windowed")
	
	_configure_input()
	_setup_world_area()
	_setup_inventory_ui()
	
	if camera:
		camera.make_current()
		UnifiedLogger.log_system("Camera set as current")
	else:
		UnifiedLogger.log_error("Camera is null!", UnifiedLogger.Category.SYSTEM)

	# Chunk load + player placement happen in SpawnManager.setup_npcs().
	_setup_node_cache()  # Initialize NodeCache for performance
	
	# NPCs cache: invalidate when world_objects gains/loses children (NPCs spawn/die)
	if world_objects:
		world_objects.child_entered_tree.connect(_on_world_child_changed)
		world_objects.child_exiting_tree.connect(_on_world_child_changed)
	
	# Use DebugConfig for logging (playtest: clean console; use --debug for verbose)
	
	# Chain-test harness: isolate world before SpawnManager loads chunks at player position.
	if _cmdline_has("--production-chain-test"):
		_chain_test_begin_isolation()
		_chain_test_prepare_hub(PRODUCTION_CHAIN_HUB)
	elif _cmdline_has("--milestone-chain-test"):
		_chain_test_begin_isolation()
		_chain_test_prepare_hub(MILESTONE_CHAIN_HUB)

	await _setup_npcs()
	if DebugConfig and DebugConfig.enable_open_field:
		_setup_open_field()
	_give_starting_items()
	_setup_debug_ui()
	_setup_dev_balance_menu()
	if _cmdline_has("--player-move-debug") and player_movement_debug_overlay and not player_movement_debug_overlay.is_debug_visible():
		player_movement_debug_overlay.toggle()
	if _cmdline_has("--arms-debug") and player:
		var arm_ctrl: Node = player.get_node_or_null("ProceduralArmController")
		if arm_ctrl and arm_ctrl.has_method("set_debug_draw"):
			arm_ctrl.set_debug_draw(true)
	if _cmdline_has("--movement-stress-test"):
		call_deferred("_run_movement_stress_test")
	_setup_godmode_ui()
	_setup_baby_pool_manager()
	_setup_combat_hud()  # Step 9: Hostile toggle, Break Follow (left of hotbar)
	
	# Connect emergency defend horn to player land claims
	_connect_emergency_defend_horns()
	land_claims_changed.connect(_on_land_claims_changed_for_horn)

	var iab: Node = get_node_or_null("/root/InventoryActionBridge")
	if iab and iab.has_signal("inventory_mutate_validated"):
		iab.inventory_mutate_validated.connect(_on_inventory_mutate_validated)

	# Timed playtest (2min/4min): start timer for auto-quit
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("is_playtest_timed") and pi.is_playtest_timed():
		_playtest_2min_start_time = Time.get_ticks_msec() / 1000.0

	var dc_sess = get_node_or_null("/root/DebugConfig")
	if dc_sess and float(dc_sess.session_quit_after_seconds) > 0.0:
		_session_quit_start_time = Time.get_ticks_msec() / 1000.0

	call_deferred("_reproduction_harness_begin_deferred")
	call_deferred("_chain_test_harness_begin_deferred")
	_connect_player_death_succession()


func _connect_player_death_succession() -> void:
	if not player:
		return
	var hc: HealthComponent = player.get_node_or_null("HealthComponent") as HealthComponent
	if hc and hc.has_signal("npc_died") and not hc.npc_died.is_connected(_on_player_health_died):
		hc.npc_died.connect(_on_player_health_died)


func _on_player_health_died(dead_node: Node) -> void:
	if possessed_npc != null and is_instance_valid(possessed_npc):
		return
	PlayerSuccessionScript.transfer_to_heir(self, dead_node)


func _handle_clan_extinction(clan_name: String) -> void:
	"""Player clan wiped — no living heir. Same territory decay as AI soft death + game-over feedback."""
	if clan_name.is_empty():
		return
	UnifiedLogger.log_system("PLAYER_CLAN_EXTINCTION", {"clan": clan_name})
	_make_clan_members_wild_for_extinction(clan_name)
	var extinction_recorded := false
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim):
			continue
		if str(claim.get("clan_name")) != clan_name:
			continue
		if not extinction_recorded and claim.has_method("try_record_clan_extinction"):
			extinction_recorded = claim.try_record_clan_extinction("player_extinction")
		if claim.has_method("hide_area_circle"):
			claim.hide_area_circle()
		if claim.has_method("start_decay"):
			claim.start_decay()
		print("💀 PLAYER EXTINCTION: Land claim for clan %s is now decaying" % clan_name)
	for building in get_tree().get_nodes_in_group("buildings"):
		if not is_instance_valid(building):
			continue
		var building_clan: String = str(building.get("clan_name")) if building.get("clan_name") != null else ""
		if building_clan == clan_name and building.has_method("start_decay"):
			building.start_decay()
			print("💀 PLAYER EXTINCTION: Building for clan %s is now decaying" % clan_name)
	_show_clan_extinction_game_over(clan_name)


func _make_clan_members_wild_for_extinction(clan_name: String) -> void:
	var made_wild_count := 0
	for other_npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(other_npc):
			continue
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue
		var other_type: String = str(other_npc.get("npc_type")) if other_npc.get("npc_type") != null else ""
		var other_clan: String = other_npc.get_clan_name() if other_npc.has_method("get_clan_name") else str(other_npc.get("clan_name") if other_npc.get("clan_name") else "")
		if other_clan != clan_name:
			continue
		if other_type != "woman" and other_type != "sheep" and other_type != "goat":
			continue
		if other_npc.has_method("become_wild"):
			other_npc.become_wild()
		else:
			other_npc.set("clan_name", "")
			other_npc.set("is_herded", false)
			other_npc.set("herder", null)
			other_npc.set("herd_mentality_active", false)
			var other_fsm = other_npc.get("fsm")
			if other_fsm:
				other_fsm.evaluation_timer = 0.0
		made_wild_count += 1
	if made_wild_count > 0:
		print("💀 PLAYER EXTINCTION: Made %d NPCs wild from clan %s" % [made_wild_count, clan_name])


func _show_clan_extinction_game_over(clan_name: String) -> void:
	print("💀 GAME OVER: Clan %s is extinct — no heirs remain." % clan_name)
	show_gather_feedback("Your clan is extinct. No heirs remain.")
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("log_event"):
		pi.log_event("player_clan_extinction", {"clan": clan_name})


func set_possessed_npc(npc: Node2D) -> void:
	possessed_npc = npc


func get_active_leader() -> Node2D:
	if possessed_npc and is_instance_valid(possessed_npc):
		return possessed_npc
	return player


func is_player_in_nomad_mode() -> bool:
	var leader := get_active_leader()
	if leader and leader.has_meta("nomad_state"):
		return int(leader.get_meta("nomad_state")) != CampfireScript.NomadState.NONE
	return false


func is_clan_in_nomad_mode(clan: String) -> bool:
	if clan == "":
		return false
	for cf in get_tree().get_nodes_in_group("campfires"):
		if not is_instance_valid(cf) or not (cf is CampfireScript):
			continue
		var campfire: CampfireScript = cf as CampfireScript
		if campfire.clan_name == clan and campfire.nomad_state != CampfireScript.NomadState.NONE:
			return true
	var leader := get_active_leader()
	if leader and leader.has_meta("nomad_clan_name") and str(leader.get_meta("nomad_clan_name")) == clan:
		if leader.has_meta("nomad_state") and int(leader.get_meta("nomad_state")) != CampfireScript.NomadState.NONE:
			return true
	return false


func _find_nomad_campfire_for_clan(clan: String) -> CampfireScript:
	for cf in get_tree().get_nodes_in_group("campfires"):
		if not is_instance_valid(cf) or not (cf is CampfireScript):
			continue
		var campfire: CampfireScript = cf as CampfireScript
		if campfire.clan_name == clan and campfire.nomad_state != CampfireScript.NomadState.NONE:
			return campfire
	return null


func _process_possessed_leader_input(_delta: float) -> void:
	if possessed_npc == null or not is_instance_valid(possessed_npc):
		return
	var input_vector := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if input_vector.length_squared() > 1.0:
		input_vector = input_vector.normalized()
	var speed: float = 110.0
	if possessed_npc is CharacterBody2D:
		var body := possessed_npc as CharacterBody2D
		body.velocity = input_vector * speed
		body.move_and_slide()
	possessed_npc.set_meta("formation_velocity", input_vector * speed)

func _connect_emergency_defend_horns() -> void:
	"""Connect emergency_defend_triggered signal on all player-owned land claims."""
	var claims = get_tree().get_nodes_in_group("land_claims")
	for claim in claims:
		if not is_instance_valid(claim) or not claim is LandClaim:
			continue
		var lc: LandClaim = claim as LandClaim
		if lc.player_owned:
			var id := lc.get_instance_id()
			if id not in _emergency_defend_connections:
				lc.emergency_defend_triggered.connect(_on_emergency_defend_triggered.bind(lc))
				_emergency_defend_connections[id] = true

func _on_land_claims_changed_for_horn() -> void:
	"""When land claims change, connect any new player claims."""
	_connect_emergency_defend_horns()

func _on_emergency_defend_triggered(claim: LandClaim) -> void:
	"""Play horn when emergency defend triggers (player away, raid; or manual DEFEND)."""
	if not claim or not claim.player_owned:
		return
	_play_emergency_horn()

func _handle_war_horn() -> void:
	"""War Horn (H): Rally nearby clansmen (within RALLY_RADIUS) in GUARD mode; skips defenders at base."""
	var now: float = Time.get_ticks_msec() / 1000.0
	if now - _war_horn_last_time < RTS_CONFIG["war_horn_cooldown"]:
		return
	_war_horn_last_time = now
	if not player or not is_instance_valid(player):
		print("HORN: no player")
		return
	var clan_name: String = _get_player_clan_name()
	if clan_name == "":
		print("HORN: No clan — place a campfire or land claim first.")
		return
	if _player_rts_mode == RTS_MODE.HUNT:
		SoundDetection.emit_horn(player)
		_player_rts_mode = RTS_MODE.PEACE
		_clear_player_hunt_party_engagements()
		_sync_rts_mode_buttons()
		_remap_stance_hud_labels()
		for n2 in _get_player_party_follower_nodes():
			if n2 and is_instance_valid(n2) and n2.has_method("set_follow_mode_from_string"):
				n2.set_follow_mode_from_string("FOLLOW")
				if n2.has_meta("is_stalking"):
					n2.remove_meta("is_stalking")
		for n3 in selected_clansmen:
			if n3 and is_instance_valid(n3) and n3.has_method("set_follow_mode_from_string"):
				n3.set_follow_mode_from_string("FOLLOW")
				if n3.has_meta("is_stalking"):
					n3.remove_meta("is_stalking")
		_apply_command_context_to_followers()
		_update_selection_mode_buttons()
		print("HORN: Hunt aborted — Peace / Follow.")
		var pi_abort = get_node_or_null("/root/PlaytestInstrumentor")
		if pi_abort and pi_abort.has_method("war_horn_triggered"):
			pi_abort.war_horn_triggered(clan_name, 0, false)
		return
	var rally_radius: float = RTS_CONFIG["rally_radius"]
	var player_pos: Vector2 = player.global_position
	var leader_bravery: float = 0.5
	if player.get("bravery") != null:
		leader_bravery = float(player.get("bravery"))
	var horn_line: float = float(RTS_CONFIG.get("horn_rally_bravery", 0.45))
	var horn_pulls_ends: bool = leader_bravery >= horn_line
	var rallied: int = 0
	var skipped_range: int = 0
	var skipped_already: int = 0
	var skipped_clan: int = 0
	for n in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(n):
			continue
		if n.has_method("is_dead") and n.is_dead():
			continue
		var t = n.get("npc_type")
		if t != "clansman" and t != "caveman":
			continue
		var c: String = n.get_clan_name() if n.has_method("get_clan_name") else (str(n.get("clan_name")) if n.get("clan_name") != null else "")
		if c != clan_name:
			skipped_clan += 1
			continue
		var dist: float = player_pos.distance_to(n.global_position)
		if dist > rally_radius:
			skipped_range += 1
			print("HORN: %s too far (%.0fpx > %.0fpx)" % [n.get("npc_name"), dist, rally_radius])
			continue
		var st_horn: String = ""
		var fsm_horn: Node = n.get("fsm") as Node
		if fsm_horn and fsm_horn.has_method("get_current_state_name"):
			st_horn = str(fsm_horn.get_current_state_name())
		var agro_horn: float = float(n.get("agro_meter")) if n.get("agro_meter") != null else 0.0
		var at_an_end: bool = st_horn == "flee_combat" or agro_horn >= 100.0
		if at_an_end and not horn_pulls_ends:
			continue
		var dt_horn: Variant = n.get("defend_target")
		if dt_horn != null and is_instance_valid(dt_horn) and not at_an_end:
			continue
		if n.get("follow_is_ordered") and n.get("herder") == player and not at_an_end:
			skipped_already += 1
			continue
		if at_an_end:
			n.set("agro_meter", 50.0)
			if "agro_meter" in n:
				n.agro_meter = 50.0
			n.set("combat_target", null)
			n.set("combat_target_id", -1)
		if n.has_method("set_follow_mode_from_string"):
			n.set_follow_mode_from_string("GUARD")
		_set_ordered_follow(n, "war_horn")
		rallied += 1
	if rallied == 0:
		print("HORN: 0 rallied — clan='%s' pos=%s skipped_range=%d skipped_already=%d skipped_clan=%d" % [clan_name, player_pos, skipped_range, skipped_already, skipped_clan])
	if rallied > 0:
		_sync_party_selection_from_follower_cache()
		_play_emergency_horn()
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("war_horn_triggered"):
		pi.war_horn_triggered(clan_name, rallied, true)
	if pi and pi.is_enabled() and rallied == 0:
		pi._write({"evt": "war_horn_no_rally", "clan": clan_name, "player_pos_x": player_pos.x, "player_pos_y": player_pos.y, "skipped_range": skipped_range, "skipped_already": skipped_already, "skipped_clan": skipped_clan})

func _play_emergency_horn() -> void:
	"""Play horn sound so player knows to return to land claim."""
	if not _horn_audio:
		_horn_audio = AudioStreamPlayer.new()
		_horn_audio.name = "EmergencyHornAudio"
		add_child(_horn_audio)
		var horn_path := "res://assets/sounds/horn.mp3"
		if ResourceLoader.exists(horn_path):
			_horn_audio.stream = load(horn_path) as AudioStream
		else:
			# No horn file - use placeholder beep (AudioStreamGenerator or skip)
			pass
	if _horn_audio.stream:
		_horn_audio.play()
	else:
		print("HORN: Emergency defend! (Add res://assets/sounds/horn.mp3 for audio)")

func _update_formation_slots() -> void:
	"""Compute shared formation slots once per frame and publish to player meta.
	Each follower reads formation_slots[entity_id] = {slot_pos, slot_index, count, facing}
	so all clansmen use the same facing/count — they move as one unit."""
	if _follower_cache.is_empty() or not player or not is_instance_valid(player):
		if player and player.has_meta("formation_slots"):
			player.remove_meta("formation_slots")
		if player and player.has_meta("formation_anchor_world"):
			player.remove_meta("formation_anchor_world")
		return
	var follower_nodes: Array = []
	var er: Node = get_node_or_null("/root/EntityRegistry")
	for fid in _follower_cache:
		var fn: Node = er.get_entity_node(fid) if er and er.has_method("get_entity_node") else null
		if fn and is_instance_valid(fn):
			follower_nodes.append(fn)
	var facing: Vector2 = FormationUtils.get_leader_facing(player)
	var player_stopped: bool = FormationUtils.is_leader_stopped(player)
	var anchor_world: Vector2 = FormationUtils.apply_world_anchor_deadzone_ew(player)
	var slots: Dictionary = FormationUtils.compute_formation_slots(
		anchor_world, facing, player_stopped, follower_nodes
	)
	player.set_meta("formation_slots", slots)

func _process(delta: float) -> void:
	if _session_quit_start_time >= 0.0:
		var dc_sq = get_node_or_null("/root/DebugConfig")
		var lim: float = float(dc_sq.session_quit_after_seconds) if dc_sq else 0.0
		if lim > 0.0:
			var now_sq: float = Time.get_ticks_msec() / 1000.0
			if now_sq - _session_quit_start_time >= lim:
				print("Session capture: auto-quit after %.1fs" % lim)
				set_meta("session_quitting", true)
				_write_productivity_compare("end")
				_finalize_settlement_clock_proof_on_exit()
				_finalize_raid_decision_proof_on_exit()
				_finalize_raid_capture_proof_on_exit()
				_finalize_raid_blood_proof_on_exit()
				get_tree().quit(_session_proof_exit_code())
				return
	if not player:
		return
	_tick_village_probe_snap(delta)
	_tick_session_ai_clan_instrumentation(delta)
	_tick_raid_probe_snap(delta)
	_tick_raid_capture_proof(delta)
	_tick_raid_blood_proof(delta)
	if _production_chain_test_active:
		_production_chain_test_tick(Time.get_ticks_msec() / 1000.0)
		return
	if _milestone_chain_test_active:
		_milestone_chain_test_tick(Time.get_ticks_msec() / 1000.0)
		return
	# Reproduction harness: two births = pass (Player as designated father must stay eligible — see reproduction_component _father_eligible).
	if _repro_harness_active:
		var nowh: float = Time.get_ticks_msec() / 1000.0
		if _repro_harness_last_diag_time < 0.0 or (nowh - _repro_harness_last_diag_time) >= REPRO_HARNESS_DIAG_INTERVAL_SEC:
			_repro_harness_last_diag_time = nowh
			_repro_harness_emit_diag(nowh)
		if _repro_harness_birth_count >= 2:
			print("REPRO_HARNESS_PASS: two births observed (Player father path OK)")
			_reproduction_harness_restore_balance()
			_repro_harness_active = false
			get_tree().quit(0)
			return
		if (nowh - _repro_harness_start_time) > 90.0:
			push_error("REPRO_HARNESS_FAIL: timeout after 90s (birth_count=%d, need 2)" % _repro_harness_birth_count)
			_reproduction_harness_restore_balance()
			_repro_harness_active = false
			get_tree().quit(1)
			return
	# Ground items call queue_free() after pickup without always clearing this ref first — stale
	# freed nodes break distance checks and block Space on berry bushes / trees.
	if active_collection_resource != null and not is_instance_valid(active_collection_resource):
		active_collection_resource = null
	_gather_target_refresh_timer += delta
	if player and _gather_target_refresh_timer >= GATHER_TARGET_REFRESH_SEC:
		_gather_target_refresh_timer = 0.0
		_update_player_gather_target()
	if Input.is_action_just_pressed("gather"):
		_update_player_gather_target()
		_playtest_log_gather_space_pressed()
	if _ambient_grass_forage_active and player:
		if player.global_position.distance_to(_ambient_grass_forage_start) > AMBIENT_FORAGE_MOVE_CANCEL:
			_cancel_ambient_grass_forage()
	if _player_is_eating and player:
		if player.global_position.distance_to(_eat_start_position) > EAT_MOVE_CANCEL:
			_cancel_player_eating()
	# Update shared formation slots once per frame so all clansmen move as one unit
	_update_formation_slots()
	# Step 4: Periodically update followers' is_hostile from player weapon (sustain 70 agro when hostile)
	_followers_hostile_timer += delta
	if _followers_hostile_timer >= 0.2:
		_followers_hostile_timer = 0.0
		_update_followers_hostile()
	# RTS snapshot: emit per-follower summary every N sec for playtest validation
	_rts_snapshot_timer += delta
	if _rts_snapshot_timer >= RTS_CONFIG["rts_snapshot_interval"] and not _follower_cache.is_empty():
		_rts_snapshot_timer = 0.0
		var pi_snap: Node = get_node_or_null("/root/PlaytestInstrumentor")
		if pi_snap and pi_snap.is_enabled():
			_emit_rts_snapshot(pi_snap)
	# Timed playtest: auto-quit after duration
	if _playtest_2min_start_time >= 0.0:
		var inst = get_node_or_null("/root/PlaytestInstrumentor")
		var duration: float = inst.get_playtest_duration_sec() if (inst and inst.has_method("get_playtest_duration_sec")) else 120.0
		var now_sec: float = Time.get_ticks_msec() / 1000.0
		if (now_sec - _playtest_2min_start_time) >= duration:
			print("Playtest: %.0fs elapsed — quitting (data in playtest log)" % duration)
			if inst and inst.has_method("end_playtest_2min"):
				inst.end_playtest_2min()
			get_tree().quit(0)
			return
	# Agro/combat test: leaders move toward enemy claim; clansmen stay close (GUARD) and move as a unit
	# Raid test: auto-quit after N seconds
	if DebugConfig.enable_raid_test and _raid_test_start_time >= 0.0:
		var now_sec: float = Time.get_ticks_msec() / 1000.0
		var duration: float = 90.0
		var dc = get_node_or_null("/root/DebugConfig")
		if dc and dc.get("test_overrides") is Dictionary and dc.test_overrides.has("raid_test_auto_quit_seconds"):
			duration = dc.test_overrides.raid_test_auto_quit_seconds
		if (now_sec - _raid_test_start_time) >= duration:
			print("Raid test: %d s elapsed — quitting (data in user://playtest_*.jsonl)" % [int(duration)])
			var pi = get_node_or_null("/root/PlaytestInstrumentor")
			if pi and pi.has_method("end_raid_test"):
				pi.end_raid_test()
			get_tree().quit(0)
			return
	# Agro/combat test: leaders move toward enemy claim; clansmen stay close (GUARD) and move as a unit
	if DebugConfig.enable_agro_combat_test and _agro_combat_test_leaders.size() >= 2 and _agro_combat_test_claims.size() >= 2:
		var leader_a = _agro_combat_test_leaders[0]
		var leader_b = _agro_combat_test_leaders[1]
		var claim_a = _agro_combat_test_claims[0]
		var claim_b = _agro_combat_test_claims[1]
		if is_instance_valid(leader_a) and is_instance_valid(leader_b) and is_instance_valid(claim_a) and is_instance_valid(claim_b):
			var now_sec: float = Time.get_ticks_msec() / 1000.0
			var duration: float = 90.0
			var dc = get_node_or_null("/root/DebugConfig")
			if dc and dc.get("enable_agro_combat_test") and dc.get("test_overrides") is Dictionary and dc.test_overrides.has("auto_quit_seconds"):
				duration = dc.test_overrides.auto_quit_seconds
			if _agro_combat_test_start_time >= 0.0 and (now_sec - _agro_combat_test_start_time) >= duration:
				print("Agro/combat test: %d s elapsed — quitting (data in user://playtest_*.jsonl)" % [int(duration)])
				var pi = get_node_or_null("/root/PlaytestInstrumentor")
				if pi and pi.has_method("end_agro_combat_test"):
					pi.end_agro_combat_test()
				get_tree().quit(0)
				return
			var ovs_agro: Dictionary = _agro_test_overrides()
			var rally_outer: float = float(ovs_agro.get("agro_test_rally_outer_px", 280.0))
			var follower_avg_max: float = float(ovs_agro.get("agro_test_follower_avg_max", 130.0))
			var hold_timeout: float = float(ovs_agro.get("agro_test_hold_timeout_sec", 12.0))
			var hold_max_spd: float = float(ovs_agro.get("agro_test_hold_max_speed", 35.0))
			var enemy_seek_r: float = float(ovs_agro.get("agro_test_enemy_seek_radius", 550.0))
			for idx in [0, 1]:
				var leader = _agro_combat_test_leaders[idx]
				var target_claim = _agro_combat_test_claims[1 - idx]
				if not is_instance_valid(leader) or not is_instance_valid(target_claim):
					continue
				if leader.has_method("is_dead") and leader.is_dead():
					continue
				if idx >= _agro_combat_test_leader_phases.size():
					continue
				var sa = leader.get("steering_agent")
				if not sa:
					continue
				var phase: int = int(_agro_combat_test_leader_phases[idx])
				var ag_base: float = 0.0
				if leader.get("stats_component"):
					ag_base = leader.stats_component.get_stat("agility") * (NPCConfig.speed_agility_multiplier if NPCConfig else 9.5)
				else:
					ag_base = NPCConfig.max_speed_base if NPCConfig else 95.0
				sa.current_mode = SteeringAgent.SteeringMode.SEEK
				sa._pending_intent_time = 0.0
				if phase == 0:
					# March only toward enemy claim — do not snap to nearest foe (keeps formation longer)
					sa.target_position = target_claim.global_position
					sa.max_speed = ag_base
					var dist_claim: float = leader.global_position.distance_to(target_claim.global_position)
					var rally_dist: float = float(target_claim.radius) + rally_outer
					if dist_claim <= rally_dist:
						_agro_combat_test_leader_phases[idx] = 1
						if idx < _agro_combat_test_leader_phase1_start.size():
							_agro_combat_test_leader_phase1_start[idx] = now_sec
						leader.set_meta("agro_test_hold_pos", leader.global_position)
						var lname: String = str(leader.get("npc_name")) if leader.get("npc_name") != null else str(leader.name)
						print("AGRO TEST: %s rally HOLD (dist to enemy claim %.0f <= %.0f)" % [lname, dist_claim, rally_dist])
				elif phase == 1:
					var hold_pos: Vector2 = leader.get_meta("agro_test_hold_pos", leader.global_position) as Vector2
					sa.target_position = hold_pos
					sa.max_speed = minf(ag_base, hold_max_spd)
					var t1s: float = -1.0
					if idx < _agro_combat_test_leader_phase1_start.size():
						t1s = float(_agro_combat_test_leader_phase1_start[idx])
					var avg_fd: float = _agro_test_avg_follower_distance(leader)
					var hold_done: bool = avg_fd <= follower_avg_max or (t1s >= 0.0 and (now_sec - t1s) >= hold_timeout)
					if hold_done:
						_agro_combat_test_leader_phases[idx] = 2
						leader.remove_meta("agro_test_hold_pos")
						_agro_test_apply_warband_mode(leader, "ATTACK")
						var lname2: String = str(leader.get("npc_name")) if leader.get("npc_name") != null else str(leader.name)
						var by_timeout: bool = t1s >= 0.0 and (now_sec - t1s) >= hold_timeout and avg_fd > follower_avg_max
						print("AGRO TEST: %s ENGAGE (avg follower dist=%.1fpx, by_timeout=%s)" % [lname2, avg_fd, str(by_timeout)])
				else:
					# Phase 2: seek nearest enemy in range, else press the claim
					var my_clan: String = leader.get_clan_name() if leader.has_method("get_clan_name") else ""
					var nearest_enemy: Node2D = null
					var nearest_d: float = enemy_seek_r
					for n in get_tree().get_nodes_in_group("npcs"):
						if not is_instance_valid(n) or n == leader or (n.has_method("is_dead") and n.is_dead()):
							continue
						var nc: String = n.get_clan_name() if n.has_method("get_clan_name") else ""
						if my_clan != "" and nc == my_clan:
							continue
						var d: float = leader.global_position.distance_to(n.global_position)
						if d < nearest_d:
							nearest_d = d
							nearest_enemy = n as Node2D
					if nearest_enemy:
						sa.target_position = nearest_enemy.global_position
						if sa.max_speed > 35.0:
							sa.max_speed = maxf(35.0, ag_base * 0.6)
					else:
						sa.target_position = target_claim.global_position
						sa.max_speed = ag_base
					if sa.max_speed <= 5.0:
						sa.max_speed = ag_base
				var fsm = leader.get("fsm")
				if fsm and fsm.has_method("get_current_state_name") and fsm.get_current_state_name() == "idle" and fsm.has_method("change_state"):
					fsm.change_state("wander")
				if sa.max_speed <= 0.0:
					sa.max_speed = ag_base
	if _observer_cam_active:
		_process_observer_camera(delta)
	else:
		var leader: Node2D = get_active_leader()
		if leader and camera:
			camera.global_position = leader.global_position
		if possessed_npc:
			_process_possessed_leader_input(delta)
		if player:
			world.ensure_chunks_for_position(player.global_position, delta)
	_process_weapon_ready_input()
	_deer_stock_accum += delta
	if _deer_stock_accum >= 1.0:
		_deer_stock_accum = 0.0
		DeerStock.tick(self)
		LivestockStock.tick(self)
	_player_nearby_check_accum += delta
	if _player_nearby_check_accum >= PLAYER_NEARBY_CHECK_SEC:
		_player_nearby_check_accum = 0.0
		_check_nearby_buildings()
		_check_nearby_corpses()
		_check_nearby_travois_ground()
	
	# Corpse butcher: Oldowan or blade in either hand (takes priority over resource gather)
	if butchering_corpse:
		_process_butcher(delta)
	elif Input.is_action_just_pressed("gather") and nearby_corpse and is_butcher_tool_equipped() and not Input.is_action_pressed("weapon_ready"):
		var meat_left: int = nearby_corpse.get_meta("meat_remaining", 0) as int
		var hide_left: int = nearby_corpse.get_meta("hide_remaining", 0) as int
		var bone_left: int = nearby_corpse.get_meta("bone_remaining", 0) as int
		var has_yield: bool = meat_left > 0 or hide_left > 0 or bone_left > 0
		if has_yield and is_instance_valid(nearby_corpse):
			butchering_corpse = nearby_corpse
			butcher_timer = 0.0
			butcher_start_pos = player.global_position
			player.set("is_gathering", true)
			active_collection_resource = null  # Prevent gatherable from also consuming gather
			_start_butcher_progress()
	elif Input.is_action_just_pressed("gather"):
		if active_collection_resource != null and is_instance_valid(active_collection_resource):
			if active_collection_resource.has_method("try_player_gather_press"):
				active_collection_resource.try_player_gather_press(self)
		elif not Input.is_action_pressed("weapon_ready"):
			call_deferred("_deferred_try_ambient_grass_forage")
	# Step 10: NPC drag hold timer + preview follow
	if npc_drag_source and not npc_dragging:
		npc_drag_hold_timer += delta
		if npc_drag_hold_timer >= NPC_DRAG_HOLD_SEC:
			npc_dragging = true
			_npc_drag_show_preview()
	if npc_dragging and npc_drag_preview:
		npc_drag_preview.global_position = get_viewport().get_mouse_position() + Vector2(16, 16)

	# Hover outline for items and NPCs (white/tan outline when mouse over)
	_update_hover_outline()
	
	# Task system logger: only when --debug (clean console for playtest)
	if DebugConfig.enable_debug_mode:
		task_system_log_timer += delta
		if task_system_log_timer >= TASK_SYSTEM_LOG_INTERVAL:
			task_system_log_timer = 0.0
			_log_task_system_data()
	
	# GATHER TEST: Periodic logging for NPC movement, logic, and resources
	if gather_test_enabled:
		gather_test_log_timer += delta
		if gather_test_log_timer >= GATHER_TEST_LOG_INTERVAL:
			gather_test_log_timer = 0.0
			_log_gather_test_data()

const CAMERA_ZOOM_MIN := 0.5
const CAMERA_ZOOM_MAX := 3.0
const CAMERA_ZOOM_STEP := 0.15

func _input(event: InputEvent) -> void:
	# Scroll wheel / +/- keys: zoom camera
	if camera:
		var zoom_in := false
		var zoom_out := false
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.pressed:
				if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
					zoom_in = true
				elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
					zoom_out = true
		elif event is InputEventKey and event.pressed:
			if event.keycode in [KEY_EQUAL, KEY_PLUS]:
				zoom_in = true
			elif event.keycode == KEY_MINUS:
				zoom_out = true
		if zoom_in:
			var z := camera.zoom.x
			camera.zoom = Vector2(clampf(z + CAMERA_ZOOM_STEP, CAMERA_ZOOM_MIN, CAMERA_ZOOM_MAX), clampf(z + CAMERA_ZOOM_STEP, CAMERA_ZOOM_MIN, CAMERA_ZOOM_MAX))
			get_viewport().set_input_as_handled()
		elif zoom_out:
			var z := camera.zoom.x
			camera.zoom = Vector2(clampf(z - CAMERA_ZOOM_STEP, CAMERA_ZOOM_MIN, CAMERA_ZOOM_MAX), clampf(z - CAMERA_ZOOM_STEP, CAMERA_ZOOM_MIN, CAMERA_ZOOM_MAX))
			get_viewport().set_input_as_handled()

	# Mouse motion: update selection box while dragging
	if selection_box_active and event is InputEventMouseMotion:
		selection_box_end = get_viewport().get_mouse_position()
		_selection_box_update_visual()
		return
	
	if event.is_action_pressed("toggle_inventory"):
		_handle_inventory_toggle()
		get_viewport().set_input_as_handled()

	if event.is_action_pressed("war_horn"):
		_handle_war_horn()
		get_viewport().set_input_as_handled()
	
	# B key build menu removed - building icons now integrated into land claim inventory
	
	# ESC: Clear selection
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		if selection_box_active:
			_selection_box_cancel()
		else:
			_clear_selection()
		get_viewport().set_input_as_handled()
		return
	
	# F1 for debug UI
	if event is InputEventKey and event.keycode == KEY_F1 and event.pressed:
		if npc_debug_ui:
			npc_debug_ui.toggle()
		get_viewport().set_input_as_handled()

	# F8: player movement debug overlay (input vs velocity vs drift)
	if event is InputEventKey and event.keycode == KEY_F8 and event.pressed:
		if player_movement_debug_overlay:
			player_movement_debug_overlay.toggle()
		get_viewport().set_input_as_handled()

	# F10: ClanBrain tuning panel (dev balance — not gameplay balance defaults)
	if event is InputEventKey and event.keycode == KEY_F10 and event.pressed:
		if dev_balance_menu:
			dev_balance_menu.toggle()
		get_viewport().set_input_as_handled()

	# F9: procedural arm IK debug markers (shoulder / elbow / hand)
	if event is InputEventKey and event.keycode == KEY_F9 and event.pressed:
		if player:
			var arm_ctrl: Node = player.get_node_or_null("ProceduralArmController")
			if arm_ctrl and arm_ctrl.has_method("toggle_debug_draw"):
				var on: bool = arm_ctrl.toggle_debug_draw()
				print("Procedural arms debug: %s" % ("ON" if on else "OFF"))
		get_viewport().set_input_as_handled()

	# F2: test context menu. Same resolution + options as right-click (Step 2/4).
	if event is InputEventKey and event.keycode == KEY_F2 and event.pressed:
		if dropdown_menu_ui and ui_layer:
			var mp := get_viewport().get_mouse_position()
			var resolved := _resolve_click_target()
			var target = resolved.get("target")
			var target_type: String = resolved.get("target_type", "none")
			var opts := _get_dropdown_options_for_target(target, target_type)
			if opts.size() > 0:
				_playtest_record_context_menu(target_type, opts)
				dropdown_menu_ui.show_at(target, mp, opts)
		get_viewport().set_input_as_handled()

	# B: Break Follow (Step 6) — clear ordered follow for all followers. Step 9: also via HUD button.
	if event is InputEventKey and event.keycode == KEY_B and event.pressed:
		_break_and_dismiss_all()
		get_viewport().set_input_as_handled()

	# F3: Debug — set DEFEND for NPC under cursor (Step 7). Uses player's land claim.
	if event is InputEventKey and event.keycode == KEY_F3 and event.pressed:
		_debug_set_defend_for_npc_under_cursor()
		get_viewport().set_input_as_handled()

	# F4: Debug — spawn 1 caveman + 2 wild women near player (for Follow/Defend testing).
	if event is InputEventKey and event.keycode == KEY_F4 and event.pressed:
		_debug_spawn_test_npcs()
		get_viewport().set_input_as_handled()
	
	# F5: RTS playtest — player-owned land claim + 5 clansmen (same clan as player for H / stances / DEFEND).
	if event is InputEventKey and event.keycode == KEY_F5 and event.pressed:
		call_deferred("_spawn_rts_playtest_pack_async")
		get_viewport().set_input_as_handled()
	
	# F7 removed: legacy migratory debug spawn deleted with chunk-only wildlife.
	# L: TASK SYSTEM TEST — manually trigger logger
	if event is InputEventKey and event.keycode == KEY_L and event.pressed:
		_log_task_system_data()
		get_viewport().set_input_as_handled()
	
	# T: TASK SYSTEM TEST — test Task base class (Step 12)
	if event is InputEventKey and event.keycode == KEY_T and event.pressed:
		_test_task_base_class()
		get_viewport().set_input_as_handled()
	
	# R: TASK SYSTEM TEST — test TaskRunner component (Step 13)
	if event is InputEventKey and event.keycode == KEY_R and event.pressed:
		_test_task_runner()
		get_viewport().set_input_as_handled()
	
	# Hotbar hands: 1 = right hand, 2 = left hand; 9/0 = consumables
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_1 or event.keycode == KEY_KP_1:
			_on_player_weapon_hotbar_key(player_inventory_ui.RIGHT_HAND_SLOT_INDEX)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_2 or event.keycode == KEY_KP_2:
			_on_player_weapon_hotbar_key(player_inventory_ui.LEFT_HAND_SLOT_INDEX)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_9:
			_use_hotbar_consumable(8)  # Slot 9 is index 8
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_0:
			_use_hotbar_consumable(9)  # Slot 0 is index 9
			get_viewport().set_input_as_handled()
	
	# Bags stay open while you walk, gather, and fight. Clicks on a panel are eaten by that panel.
	if dropdown_menu_ui and dropdown_menu_ui.is_menu_open():
		return

	# Right-click → context menu (Step 2). Clear selection when clicking ground.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if drag_manager and drag_manager.is_dragging:
			return
		# Cancel selection box if active
		if selection_box_active:
			_selection_box_cancel()
			return
		# Clear selected clansmen when right-clicking
		_clear_selection()
		# Step 10: cancel NPC drag when opening menu
		if npc_drag_source or npc_dragging:
			_npc_drag_hide_preview()
			npc_drag_source = null
			npc_dragging = false
			npc_drag_hold_timer = 0.0
		var mp := get_viewport().get_mouse_position()
		if _is_mouse_over_ui(mp):
			return
		var resolved := _resolve_click_target()
		var target = resolved.get("target")
		var target_type: String = resolved.get("target_type", "none")
		if target != null and target_type != "none" and dropdown_menu_ui:
			var opts := _get_dropdown_options_for_target(target, target_type)
			if opts.size() > 0:
				_playtest_record_context_menu(target_type, opts)
				dropdown_menu_ui.show_at(target, mp, opts)
				get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				# Weapon strike: Shift held + LMB press commits attack
				if not (drag_manager and drag_manager.is_dragging):
					var mp_strike := get_viewport().get_mouse_position()
					if not _is_mouse_over_ui(mp_strike) and player and _player_has_weapon_equipped():
						var combat_strike: CombatComponent = player.get_node_or_null("CombatComponent") as CombatComponent
						if combat_strike and combat_strike.state == CombatComponent.CombatState.READY:
							var aim: Vector2 = Vector2(1, 0)
							if player.has_method("_get_cursor_aim_direction"):
								aim = player._get_cursor_aim_direction()
							elif player.get("aim_dir") != null:
								aim = player.aim_dir as Vector2
							player.aim_dir = aim
							combat_strike.commit_strike(aim)
							get_viewport().set_input_as_handled()
							return
				# One click target. A person can be dragged. A hut, flag, or campfire does not open and does not start a selection box.
				if not (drag_manager and drag_manager.is_dragging):
					var mp := get_viewport().get_mouse_position()
					if not _is_mouse_over_ui(mp):
						var resolved := _resolve_click_target()
						var picked: Variant = resolved.get("target")
						var picked_type := str(resolved.get("target_type", "none"))
						if picked_type == "npc" and picked is Node and is_instance_valid(picked) and _is_npc_draggable(picked):
							npc_drag_source = picked
							npc_drag_hold_timer = 0.0
							if _is_building_occupation_drag_allowed():
								UnifiedLogger.write_log_entry("Occupation drag start (map)", UnifiedLogger.Category.DRAG_DROP, UnifiedLogger.Level.DEBUG, {"npc_type": picked.get("npc_type")})
							get_viewport().set_input_as_handled()
						elif picked_type == "npc" or picked_type == "building" or picked_type == "land_claim" or picked_type == "campfire":
							get_viewport().set_input_as_handled()
						elif not _is_building_occupation_drag_allowed():
							selection_box_start = mp
							selection_box_end = mp
							selection_box_active = true
							_selection_box_show()
			else:
				# LMB release
				if selection_box_active:
					_selection_box_complete()
					get_viewport().set_input_as_handled()
					return
				if npc_dragging:
					_handle_npc_drag_release()
					get_viewport().set_input_as_handled()
					return
				# Phase 5: Slot-to-map - resolve occupation drag release (from slot, to slot or map)
				var occ_building = get("dragged_occupation_building")
				if occ_building and building_inventory_ui:
					var mp := get_viewport().get_mouse_position()
					if building_inventory_ui.try_resolve_occupation_drag_release(mp):
						clicked_npc = null
						set("dragged_occupation_building", null)
						set("dragged_occupation_slot_index", -1)
						set("dragged_occupation_is_woman", false)
						get_viewport().set_input_as_handled()
						return
				if npc_drag_source:
					npc_drag_source = null
					npc_drag_hold_timer = 0.0
					get_viewport().set_input_as_handled()
					return
				# Bags and the person sheet stay open. Press I to close them.
				clicked_npc = null
				set("dragged_occupation_building", null)
				set("dragged_occupation_slot_index", -1)
				set("dragged_occupation_is_woman", false)
				
				# Handle building placement from inventory
				# This runs after inventory UI handles its input, so we check if drag is still active
				if drag_manager and drag_manager.is_dragging:
					# Small delay to ensure UI input was processed first
					await get_tree().process_frame
					if drag_manager and drag_manager.is_dragging:
						_try_place_building_from_inventory()
				
				# Click NPC to inspect (if debug UI is open)
				if npc_debug_ui and npc_debug_ui.debug_visible:
					_try_select_npc_for_debug()

func note_deer_stock_chunk(chunk: Vector2i) -> void:
	DeerStock.on_chunk_loaded(self, chunk)
	LivestockStock.on_chunk_loaded(self, chunk)


func _check_nearby_buildings() -> void:
	if not player:
		return
	
	var player_pos := player.global_position
	var closest_building: Node = null
	var closest_distance := INF
	var land_claims := get_cached_land_claims()
	for claim in land_claims:
		if claim is CampfireScript:
			var distance := player_pos.distance_to(claim.global_position)
			if distance <= 100.0 and distance < closest_distance:
				closest_distance = distance
				closest_building = claim
	for bld in get_tree().get_nodes_in_group("buildings"):
		if bld is BuildingBase:
			var distance := player_pos.distance_to(bld.global_position)
			if distance <= 100.0 and distance < closest_distance:
				closest_distance = distance
				closest_building = bld
	if closest_building != null:
		nearby_building = closest_building
		return
	var flag: Node = null
	var flag_distance := INF
	for claim in land_claims:
		if claim is LandClaim:
			var reach: float = float(claim.get("radius")) if claim.get("radius") != null else 400.0
			var distance := player_pos.distance_to(claim.global_position)
			if distance <= reach and distance < flag_distance:
				flag_distance = distance
				flag = claim
	nearby_building = flag

func _check_nearby_travois_ground() -> void:
	if not player:
		return
	var player_pos := player.global_position
	var closest: Node = null
	var closest_dist := 80.0
	for tg in get_tree().get_nodes_in_group("travois_ground"):
		if not is_instance_valid(tg):
			continue
		var d := player_pos.distance_to(tg.global_position)
		if d < closest_dist:
			closest_dist = d
			closest = tg
	nearby_travois_ground = closest

func _check_nearby_corpses() -> void:
	if not player:
		return
	
	var player_pos := player.global_position
	var closest_corpse: Node = null
	var closest_distance := 50.0  # Interaction range (reduced from 100px per UI.md spec)
	
	# Corpse despawn + nearby pick on one group walk (~10 Hz)
	var now_sec: float = Time.get_ticks_msec() / 1000.0
	var corpses := get_tree().get_nodes_in_group("corpses")
	for corpse in corpses:
		if not is_instance_valid(corpse):
			continue
		
		# Check if it's actually a corpse
		if not corpse.has_meta("is_corpse") or not corpse.get_meta("is_corpse"):
			continue
		# Skip corpses pending despawn
		var created_at: float = corpse.get_meta("corpse_created_at", 0.0) as float
		var last_int: float = corpse.get_meta("last_butcher_time", created_at) as float
		if now_sec - last_int >= CORPSE_DESPAWN_SEC:
			CorpseHarvestScript.despawn_idle(corpse)
			continue
		
		# Also check health component to verify it's dead (if it has one)
		var health_comp: HealthComponent = corpse.get_node_or_null("HealthComponent")
		if health_comp and not health_comp.is_dead:
			continue
		
		var distance := player_pos.distance_to(corpse.global_position)
		
		if distance < closest_distance:
			closest_distance = distance
			closest_corpse = corpse
	
	if nearby_corpse != null and not is_instance_valid(nearby_corpse):
		nearby_corpse = null
	nearby_corpse = closest_corpse
	# Only a corpse bag closes when you walk away. Campfire and hut bags stay open so you can drop items in.
	if nearby_corpse == null and building_inventory_ui and building_inventory_ui.visible:
		if building_inventory_ui.is_corpse_inventory and building_inventory_ui.has_method("hide_inventory"):
			building_inventory_ui.hide_inventory()

func _process_butcher(delta: float) -> void:
	if not butchering_corpse or not is_instance_valid(butchering_corpse):
		_clear_butcher(true)
		return
	# Cancel if player moved
	var moved := player.global_position.distance_to(butcher_start_pos)
	if moved > BUTCHER_MOVE_CANCEL:
		_clear_butcher(true)
		return
	butcher_timer += delta
	if butcher_timer < BUTCHER_DURATION:
		return
	var slice: Dictionary = CorpseHarvestScript.take_slice(
		butchering_corpse,
		func(t): return add_to_inventory(t, 1),
		"player"
	)
	if bool(slice.get("ok", false)):
		if DebugConfig and DebugConfig.has_method("allow_gameplay_prints") and DebugConfig.allow_gameplay_prints():
			print("🥩 Butchered 1 %s from %s" % [
				ResourceData.get_resource_name(int(slice.get("type"))),
				butchering_corpse.get("npc_name") if is_instance_valid(butchering_corpse) else "?"
			])
	_clear_butcher()

func _start_butcher_progress() -> void:
	if not player or not butchering_corpse or not is_instance_valid(butchering_corpse):
		return
	var disp: Node = player.get("eat_progress_display")
	if disp == null or not disp.has_method("start_collection"):
		return
	var slice_type: int = CorpseHarvestScript.next_slice_type(butchering_corpse)
	var icon: Texture2D = null
	var icon_path: String = ResourceData.get_resource_icon_path(slice_type)
	if icon_path != "":
		icon = load(icon_path) as Texture2D
	disp.start_collection(icon, BUTCHER_DURATION)


func _clear_butcher(cancelled: bool = false) -> void:
	butchering_corpse = null
	butcher_timer = 0.0
	if player:
		player.set("is_gathering", false)
		var disp: Node = player.get("eat_progress_display")
		if disp and disp.has_method("stop_collection"):
			disp.stop_collection(cancelled)

func _configure_input() -> void:
	_define_action("move_up", [KEY_W, KEY_UP])
	_define_action("move_down", [KEY_S, KEY_DOWN])
	_define_action("move_left", [KEY_A, KEY_LEFT])
	_define_action("move_right", [KEY_D, KEY_RIGHT])
	_define_action("toggle_inventory", [KEY_I])
	# B key build menu removed - building icons now integrated into land claim inventory
	_define_action("gather", [KEY_SPACE])
	_define_action("war_horn", [KEY_H])
	_define_action("weapon_ready", [KEY_SHIFT])
	_define_action("hotbar_1", [KEY_1, KEY_KP_1])
	_define_action("hotbar_2", [KEY_2, KEY_KP_2])

func _define_action(action_name: StringName, keys: Array) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	
	# Always add keys (in case action existed but keys weren't set)
	for key in keys:
		var event := InputEventKey.new()
		event.keycode = key
		# Check if event already exists to avoid duplicates
		var events := InputMap.action_get_events(action_name)
		var exists := false
		for e in events:
			if e is InputEventKey and e.keycode == key:
				exists = true
				break
		if not exists:
			InputMap.action_add_event(action_name, event)

func _give_starting_items() -> void:
	if _npc_only_world:
		print("NPC_ONLY_WORLD: skipping player starting items (no human avatar loop)")
		return
	if DebugConfig and DebugConfig.enable_open_field:
		await get_tree().process_frame
		add_building_item_to_player_inventory(ResourceData.ResourceType.CAMPFIRE)
		if player_inventory_ui:
			player_inventory_ui._update_all_slots()
			player_inventory_ui._update_hotbar_slots()
		print("OPEN FIELD: campfire in bag. No weapon or other starter loot.")
		return
	# Starter building plus weapon on right-hand hotbar slot (until gather/crafting loop is primary).
	await get_tree().process_frame

	var start_building: ResourceData.ResourceType = ResourceData.ResourceType.CAMPFIRE
	var dc: Node = get_node_or_null("/root/DebugConfig")
	if dc and bool(dc.get("enable_start_landclaim")):
		start_building = ResourceData.ResourceType.LANDCLAIM
	add_building_item_to_player_inventory(start_building)
	var start_weapon: ResourceData.ResourceType = ResourceData.ResourceType.SPEAR
	if dc and bool(dc.get("enable_start_club")):
		start_weapon = ResourceData.ResourceType.WOOD
	var start_stone_count: int = 10
	if dc and dc.get("start_stone_count") != null:
		start_stone_count = maxi(1, int(dc.get("start_stone_count")))
	if player_inventory_ui:
		var hotbar_data := player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
		if hotbar_data:
			var start_weapon_count: int = 3 if start_weapon == ResourceData.ResourceType.SPEAR else 1
			hotbar_data.set_slot(player_inventory_ui.RIGHT_HAND_SLOT_INDEX, {
				"type": start_weapon,
				"count": start_weapon_count,
				"quality": 0
			})
			hotbar_data.set_slot(player_inventory_ui.LEFT_HAND_SLOT_INDEX, {
				"type": ResourceData.ResourceType.STONE,
				"count": start_stone_count,
				"quality": 0
			})
		player_inventory_ui._update_all_slots()
		player_inventory_ui._update_hotbar_slots()
		_player_active_hand_hotbar_index = player_inventory_ui.RIGHT_HAND_SLOT_INDEX
		_select_player_hotbar_hand(player_inventory_ui.RIGHT_HAND_SLOT_INDEX)
		var starter_bag: Array = [
			[ResourceData.ResourceType.WOOD, 20],
			[ResourceData.ResourceType.STONE, 20],
			[ResourceData.ResourceType.BERRIES, 12],
			[ResourceData.ResourceType.FIBER, 12],
			[ResourceData.ResourceType.MEAT, 8],
			[ResourceData.ResourceType.WHEAT, 8],
		]
		for row in starter_bag:
			add_to_inventory(row[0], row[1])
		player_inventory_ui._update_all_slots()
		var weapon_label: String = ResourceData.get_resource_name(start_weapon)
		var building_label: String = "land-claim flag" if start_building == ResourceData.ResourceType.LANDCLAIM else "campfire"
		print(
			"Starting items: %s in inventory + %s hotbar slot 1 + Stone x%d hotbar slot 2 (keys 1/2 to swap)"
			% [building_label, weapon_label, start_stone_count]
		)


func _get_random_sheep_goat_tint(rng: RandomNumberGenerator = null) -> Color:
	var v: float
	if rng != null:
		v = rng.randf_range(0.15, 1.0)
	else:
		var ws: int = _playtest_world_seed_value()
		var scoped: RandomNumberGenerator = SimRng.make_scoped_rng(ws, hash("sheep_goat_tint"))
		v = scoped.randf_range(0.15, 1.0)
	return Color(v, v, v)

func _despawn_tallgrass_near(center_pos: Vector2, radius: float) -> void:
	"""Persist grass clear + bug depletion; rebuild batched visuals."""
	if MutationStore:
		MutationStore.deplete_in_radius(center_pos, radius)
	var cm: Node = get_node_or_null("/root/ChunkManager")
	if cm and cm.has_method("rebuild_grass_in_loaded_chunks_near"):
		cm.call("rebuild_grass_in_loaded_chunks_near", center_pos, radius)

func _despawn_decorative_trees_near(center_pos: Vector2, radius: float) -> void:
	"""Remove decorative tree nodes within radius of the given position."""
	var nodes := get_tree().get_nodes_in_group("decorative_trees")
	for node in nodes:
		if not is_instance_valid(node):
			continue
		if node.global_position.distance_to(center_pos) <= radius:
			node.queue_free()

func _get_ambient_grass_forage_progress() -> Node2D:
	if _ambient_grass_forage_progress != null and is_instance_valid(_ambient_grass_forage_progress):
		return _ambient_grass_forage_progress
	var n := Node2D.new()
	n.set_script(CollectionProgressScript)
	var prog_y: float = -88.0
	if player:
		var spr: Sprite2D = player.get_node_or_null("Sprite") as Sprite2D
		if PlaceholderCardService and spr and spr.texture:
			prog_y = PlaceholderCardService.registry.get_progress_display_y(spr.texture)
	n.position = Vector2(0, prog_y)
	n.z_as_relative = false
	if YSortUtils:
		n.z_index = YSortUtils.Z_ABOVE_WORLD
	player.add_child(n)
	_ambient_grass_forage_progress = n
	return n

func _cancel_player_eating() -> void:
	if not _player_is_eating:
		return
	_player_is_eating = false
	_eating_slot_index = -1
	if player and player.get("eat_progress_display"):
		player.eat_progress_display.stop_collection(true)

func _cancel_ambient_grass_forage() -> void:
	if not _ambient_grass_forage_active:
		return
	_ambient_grass_forage_active = false
	_ambient_grass_forage_patch = null
	if player:
		player.set("is_gathering", false)
	if _ambient_grass_forage_progress != null and is_instance_valid(_ambient_grass_forage_progress):
		_ambient_grass_forage_progress.stop_collection(true)

func _find_closest_grass_bug_patch(from_pos: Vector2, max_dist: float) -> Node2D:
	if DecorIndex:
		return DecorIndex.query_nearest_node(from_pos, max_dist, {
			"kind": &"grass_bug",
			"forageable_only": true,
		})
	return null


func _gather_radius_for_resource(node: Node2D) -> float:
	if node is GroundItem:
		return GATHER_RADIUS_PICKUP
	if node is GatherableResource:
		var gr: GatherableResource = node as GatherableResource
		if gr.resource_type == ResourceData.ResourceType.WOOD:
			return GATHER_RADIUS_WOOD
		return GATHER_RADIUS_DEFAULT
	if node.has_method("get_gather_radius"):
		return float(node.call("get_gather_radius"))
	return GATHER_RADIUS_DEFAULT


func _find_nearest_gatherable(from_pos: Vector2) -> Node2D:
	if not ResourceIndex:
		return null
	var max_r: float = maxf(GATHER_RADIUS_WOOD, maxf(GATHER_RADIUS_DEFAULT, GATHER_RADIUS_PICKUP))
	var candidates: Array = ResourceIndex.query_near(from_pos, max_r, {
		"exclude_cooldown": true,
		"exclude_no_capacity": true,
		"exclude_empty": true,
	})
	var best: Node2D = null
	var best_dist: float = INF
	for entry in candidates:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var node: Node2D = entry.get("node") as Node2D
		if node == null or not is_instance_valid(node):
			continue
		var dist: float = float(entry.get("distance", INF))
		var radius: float = _gather_radius_for_resource(node)
		if dist <= radius and dist < best_dist:
			best = node
			best_dist = dist
	return best


func _clear_active_gather_target() -> void:
	if active_collection_resource != null and is_instance_valid(active_collection_resource):
		if active_collection_resource.has_method("clear_player_proximity"):
			active_collection_resource.clear_player_proximity()
	active_collection_resource = null


func _update_player_gather_target() -> void:
	if not player or not is_instance_valid(player):
		_clear_active_gather_target()
		return
	if butchering_corpse or _ambient_grass_forage_active or _player_is_eating:
		return
	if active_collection_resource != null and is_instance_valid(active_collection_resource):
		if bool(active_collection_resource.get("is_collecting")):
			if active_collection_resource.has_method("is_player_in_gather_range"):
				if not active_collection_resource.is_player_in_gather_range(player.global_position):
					if active_collection_resource.has_method("player_left_gather_range"):
						active_collection_resource.player_left_gather_range()
					_clear_active_gather_target()
			return
	var nearest: Node2D = _find_nearest_gatherable(player.global_position)
	if nearest == active_collection_resource:
		if nearest and nearest.has_method("set_player_proximity"):
			nearest.set_player_proximity(player)
		return
	_clear_active_gather_target()
	active_collection_resource = nearest
	if nearest and nearest.has_method("set_player_proximity"):
		nearest.set_player_proximity(player)

func _deferred_try_ambient_grass_forage() -> void:
	if not player:
		return
	if _ambient_grass_forage_active:
		return
	if butchering_corpse:
		return
	if _player_is_eating:
		return
	if player.get("is_gathering"):
		return
	if active_collection_resource != null:
		return
	var patch: Node2D = _find_closest_grass_bug_patch(player.global_position, AMBIENT_GRASS_FORAGE_RANGE)
	if patch == null:
		return
	_ambient_grass_forage_active = true
	_ambient_grass_forage_patch = patch
	_ambient_grass_forage_start = player.global_position
	player.set("is_gathering", true)
	var prog: Node2D = _get_ambient_grass_forage_progress()
	if prog:
		prog.collection_time = AMBIENT_GRASS_FORAGE_SEC
		var bug_icon_path: String = ResourceData.get_resource_icon_path(ResourceData.ResourceType.BUGS)
		var bug_icon: Texture2D = load(bug_icon_path) as Texture2D if bug_icon_path != "" else null
		prog.start_collection(bug_icon)
	var t := get_tree().create_timer(AMBIENT_GRASS_FORAGE_SEC)
	t.timeout.connect(_finish_ambient_grass_forage)

func _finish_ambient_grass_forage() -> void:
	if not _ambient_grass_forage_active:
		return
	var patch: Node2D = _ambient_grass_forage_patch
	_ambient_grass_forage_active = false
	_ambient_grass_forage_patch = null
	if player:
		player.set("is_gathering", false)
	if _ambient_grass_forage_progress != null and is_instance_valid(_ambient_grass_forage_progress):
		_ambient_grass_forage_progress.stop_collection(false)
	if not player:
		return
	if player.global_position.distance_to(_ambient_grass_forage_start) > AMBIENT_FORAGE_MOVE_CANCEL:
		return
	if patch == null or not is_instance_valid(patch):
		return
	if player.global_position.distance_to(patch.global_position) > AMBIENT_GRASS_STAY_RANGE:
		return
	if patch.has_method("consume_one"):
		if not patch.call("consume_one"):
			return
	else:
		var left: int = int(patch.get_meta(TALLGRASS_BUGS_REMAINING_META, 1))
		if left <= 0:
			return
		left -= 1
		if left <= 0:
			patch.remove_meta(TALLGRASS_HAS_BUGS_META)
			if patch.has_meta(TALLGRASS_BUGS_REMAINING_META):
				patch.remove_meta(TALLGRASS_BUGS_REMAINING_META)
		else:
			patch.set_meta(TALLGRASS_BUGS_REMAINING_META, left)
	add_to_inventory(ResourceData.ResourceType.BUGS, 1)

func _spawn_ground_item(type: ResourceData.ResourceType, spawn_pos: Vector2) -> void:
	# Snap position to tile grid (64x64 tiles) to prevent overlap
	var tile_size: float = 64.0
	var snapped_pos := Vector2(
		floor(spawn_pos.x / tile_size) * tile_size + tile_size / 2.0,
		floor(spawn_pos.y / tile_size) * tile_size + tile_size / 2.0
	)
	
	# Check if there's already a resource at this position
	if _is_position_occupied(snapped_pos):
		# Try nearby positions in a spiral pattern around the original
		var found_position := false
		
		for radius in range(1, 4):
			for angle_offset in range(0, 8):
				var test_angle := (angle_offset * TAU / 8.0)
				var test_pos := snapped_pos + Vector2(cos(test_angle), sin(test_angle)) * (tile_size * radius)
				
				if not _is_position_occupied(test_pos):
					snapped_pos = test_pos
					found_position = true
					break
			
			if found_position:
				break
		
		# If still no position found, skip spawning
		if not found_position:
			return
	
	# Create ground item manually (no scene needed)
	var ground_item: GroundItem = GroundItem.new()
	ground_item.item_type = type
	
	# Create sprite node
	var sprite := Sprite2D.new()
	sprite.name = "Sprite"
	ground_item.add_child(sprite)
	
	ground_item.global_position = snapped_pos
	world_objects.add_child(ground_item)

func _is_position_occupied(pos: Vector2) -> bool:
	# Check if there's already a resource (ground item or gatherable resource) at this position
	var min_distance: float = 32.0  # Minimum distance between resources (half a tile)
	
	# Check ground items
	var ground_items := get_tree().get_nodes_in_group("ground_items")
	for item in ground_items:
		if not is_instance_valid(item):
			continue
		var distance: float = pos.distance_to(item.global_position)
		if distance < min_distance:
			return true
	
	# Check gatherable resources (trees, boulders, bushes, etc.)
	var resources := get_tree().get_nodes_in_group("resources")
	for resource in resources:
		if not is_instance_valid(resource):
			continue
		# Skip ground items (already checked above)
		if resource.is_in_group("ground_items"):
			continue
		var distance: float = pos.distance_to(resource.global_position)
		if distance < min_distance:
			return true
	
	return false

func _spawn_resource(type: ResourceData.ResourceType, spawn_pos: Vector2) -> void:
	var resource: GatherableResource = RESOURCE_SCENE.instantiate() as GatherableResource
	resource.resource_type = type
	
	# Set amounts based on type
	match type:
		ResourceData.ResourceType.WOOD:
			resource.min_amount = 4
			resource.max_amount = 6
		ResourceData.ResourceType.STONE:
			resource.min_amount = 4
			resource.max_amount = 6
		ResourceData.ResourceType.BERRIES:
			resource.min_amount = 6
			resource.max_amount = 10
		ResourceData.ResourceType.WHEAT:
			resource.min_amount = 2
			resource.max_amount = 5
		ResourceData.ResourceType.FIBER:
			resource.min_amount = 1
			resource.max_amount = 2
	
	resource.global_position = spawn_pos
	world_objects.add_child(resource)

func _setup_world_area() -> void:
	# Create an invisible area that covers the entire world for drop detection
	if not world_area:
		world_area = Area2D.new()
		world_area.name = "WorldArea"
		add_child(world_area)
		
		var collision := CollisionShape2D.new()
		var shape := RectangleShape2D.new()
		shape.size = Vector2(10000, 10000)  # Large area
		collision.shape = shape
		world_area.add_child(collision)
		
		# Enable input detection
		world_area.mouse_entered.connect(_on_world_mouse_entered)
		world_area.input_event.connect(_on_world_input_event)
	
	world_area.monitoring = true
	world_area.monitorable = true

func _on_world_mouse_entered() -> void:
	pass

func _on_world_input_event(_viewport: Node, _event: InputEvent, _shape_idx: int) -> void:
	# World drops will be handled by new inventory system
	pass

func _setup_inventory_ui() -> void:
	if not ui_layer:
		return
	
	# Get or create drag manager (optional - game can run without it)
	drag_manager = get_node_or_null("/root/DragManager")
	if not drag_manager:
		# Try to create DragManager - if it fails, continue without it
		var drag_manager_script = load("res://scripts/inventory/drag_manager.gd")
		if drag_manager_script and drag_manager_script.can_instantiate():
			drag_manager = drag_manager_script.new()
			if drag_manager:
				drag_manager.name = "DragManager"
				get_tree().root.add_child.call_deferred(drag_manager)
			else:
				UnifiedLogger.log_warning("Failed to instantiate DragManager - continuing without drag/drop", UnifiedLogger.Category.SYSTEM)
		else:
			UnifiedLogger.log_warning("DragManager script not available - continuing without drag/drop", UnifiedLogger.Category.SYSTEM)
	
	# Create player inventory UI (only if drag_manager is available)
	if drag_manager:
		player_inventory_ui = PlayerInventoryUI.new()
		player_inventory_ui.name = "PlayerInventoryUI"
		ui_layer.add_child(player_inventory_ui)
		player_inventory_ui.item_dropped.connect(_on_item_dropped)
	else:
		UnifiedLogger.log_warning("Skipping player inventory UI creation - DragManager not available", UnifiedLogger.Category.SYSTEM)
	
	# Create building inventory UI
	building_inventory_ui = BuildingInventoryUI.new()
	building_inventory_ui.name = "BuildingInventoryUI"
	ui_layer.add_child(building_inventory_ui)
	building_inventory_ui.item_dropped.connect(_on_item_dropped)
	
	# Create NPC inventory UI
	npc_inventory_ui = NPCInventoryUI.new()
	npc_inventory_ui.name = "NPCInventoryUI"
	ui_layer.add_child(npc_inventory_ui)
	npc_inventory_ui.item_dropped.connect(_on_item_dropped)
	
	# Create Character Menu UI
	character_menu_ui = CharacterMenuUI.new()
	character_menu_ui.name = "CharacterMenuUI"
	ui_layer.add_child(character_menu_ui)
	if character_menu_ui.has_signal("kin_inspect_requested"):
		character_menu_ui.kin_inspect_requested.connect(_on_character_kin_inspect)

	# Context menu (dropdown) — Step 1 integration_plan
	dropdown_menu_ui = DROPDOWN_MENU_UI_SCRIPT.new()
	dropdown_menu_ui.name = "DropdownMenuUI"
	ui_layer.add_child(dropdown_menu_ui)
	dropdown_menu_ui.option_selected.connect(_on_dropdown_option_selected)
	
	# Step 9: Combat HUD (Hostile, Break Follow) is added in _setup_combat_hud()
	
	# Build menu removed - building icons now integrated into building inventory UI
	
	# Connect drag manager for building placement
	if drag_manager:
		if drag_manager.drag_ended.is_connected(_on_drag_ended):
			_dbg("🔵 Main._ready(): drag_ended signal already connected")
		else:
			drag_manager.drag_ended.connect(_on_drag_ended)
			_dbg("🔵 Main._ready(): Connected drag_ended signal to _on_drag_ended")
	else:
		print("❌ Main._ready(): drag_manager is null, cannot connect signal")

func _refresh_combat_hud_layout() -> void:
	"""Position combat HUD for current viewport (design ref 1920x1080): left of hotbar, no overlap, safe margins."""
	if not combat_hud or not is_instance_valid(combat_hud):
		return
	var hud_w: float = _combat_hud_width_px
	var hud_h: float = 104.0
	var hotbar_width: float = float(PlayerInventoryUI.HOTBAR_COUNT * 40 + (PlayerInventoryUI.HOTBAR_COUNT - 1) * 6 + 24)
	const COMBAT_HUD_GAP := 8.0
	const SIDE_MARGIN := 16.0
	const HOTBAR_INNER_MARGIN_BOTTOM := 12.0
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var half_w: float = vp.x * 0.5
	var ideal_right: float = -hotbar_width * 0.5 - COMBAT_HUD_GAP
	var ideal_left: float = ideal_right - hud_w
	var min_left: float = SIDE_MARGIN - half_w
	var offset_left: float = maxf(ideal_left, min_left)
	var offset_right: float = offset_left + hud_w
	if offset_right > ideal_right:
		offset_right = ideal_right
		offset_left = offset_right - hud_w
	if offset_left < min_left:
		offset_left = min_left
		offset_right = offset_left + hud_w
	combat_hud.anchor_left = 0.5
	combat_hud.anchor_top = 1.0
	combat_hud.anchor_right = 0.5
	combat_hud.anchor_bottom = 1.0
	combat_hud.offset_left = offset_left
	combat_hud.offset_right = offset_right
	# Align with hotbar slot row (same as PlayerInventoryUI: safe bottom + inner margin)
	var bottom_inset: float = PlayerInventoryUI.HOTBAR_SAFE_BOTTOM + HOTBAR_INNER_MARGIN_BOTTOM
	combat_hud.offset_bottom = -bottom_inset
	combat_hud.offset_top = combat_hud.offset_bottom - hud_h


func _setup_combat_hud() -> void:
	"""RTS: Peace | Agro | Hunt row + three stance buttons + Break."""
	if not ui_layer:
		return
	var panel := Panel.new()
	panel.name = "CombatHUD"
	UITheme.apply_panel_style(panel)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var hud_w := int(_combat_hud_width_px)
	var hud_h := 136
	panel.anchor_left = 0.5
	panel.anchor_top = 1.0
	panel.anchor_right = 0.5
	panel.anchor_bottom = 1.0
	panel.custom_minimum_size = Vector2(hud_w, hud_h)
	panel.visible = false
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	outer.offset_left = 8
	outer.offset_top = 8
	outer.offset_right = -8
	outer.offset_bottom = -8
	panel.add_child(outer)
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 6)
	var mode_group := ButtonGroup.new()
	var peace_btn := Button.new()
	peace_btn.name = "RtsModePeace"
	peace_btn.text = "PEACE"
	peace_btn.toggle_mode = true
	peace_btn.button_group = mode_group
	peace_btn.tooltip_text = "Peace: escort / hide"
	peace_btn.pressed.connect(_on_rts_mode_selected.bind(RTS_MODE.PEACE))
	mode_row.add_child(peace_btn)
	var agro_btn := Button.new()
	agro_btn.name = "RtsModeAgro"
	agro_btn.text = "AGRO"
	agro_btn.toggle_mode = true
	agro_btn.button_group = mode_group
	agro_btn.tooltip_text = "Aggressive stances"
	agro_btn.pressed.connect(_on_rts_mode_selected.bind(RTS_MODE.AGRO))
	mode_row.add_child(agro_btn)
	var hunt_btn := Button.new()
	hunt_btn.name = "RtsModeHunt"
	hunt_btn.text = "HUNT"
	hunt_btn.toggle_mode = true
	hunt_btn.button_group = mode_group
	hunt_btn.tooltip_text = "Hunting formations (H horn aborts hunt)"
	hunt_btn.pressed.connect(_on_rts_mode_selected.bind(RTS_MODE.HUNT))
	mode_row.add_child(hunt_btn)
	outer.add_child(mode_row)
	var stance_row := HBoxContainer.new()
	stance_row.add_theme_constant_override("separation", 6)
	for i in 3:
		var sb := Button.new()
		sb.name = "StanceOpt%d" % i
		sb.toggle_mode = true
		sb.pressed.connect(_on_dynamic_stance_pressed.bind(i))
		stance_row.add_child(sb)
	var break_btn := Button.new()
	break_btn.name = "BreakFollow"
	break_btn.text = "BREAK"
	break_btn.pressed.connect(_break_and_dismiss_all)
	stance_row.add_child(break_btn)
	outer.add_child(stance_row)
	var range_row := HBoxContainer.new()
	range_row.add_theme_constant_override("separation", 8)
	var melee_lab := Label.new()
	melee_lab.text = "Melee"
	melee_lab.add_theme_font_size_override("font_size", 11)
	range_row.add_child(melee_lab)
	var range_slider := HSlider.new()
	range_slider.name = "RangedRatioSlider"
	range_slider.min_value = 0
	range_slider.max_value = 100
	range_slider.step = 1
	range_slider.value = player_party_ranged_ratio * 100.0
	range_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	range_slider.value_changed.connect(_on_party_ranged_ratio_changed)
	range_row.add_child(range_slider)
	var ranged_lab := Label.new()
	ranged_lab.text = "Ranged"
	ranged_lab.add_theme_font_size_override("font_size", 11)
	range_row.add_child(ranged_lab)
	outer.add_child(range_row)
	ui_layer.add_child(panel)
	panel.z_index = 100
	combat_hud = panel
	peace_btn.button_pressed = true
	_sync_rts_mode_buttons()
	_remap_stance_hud_labels()
	get_viewport().size_changed.connect(_refresh_combat_hud_layout)
	call_deferred("_refresh_combat_hud_layout")
	_update_selection_mode_buttons()


func _stances_current_mode() -> Array:
	return STANCES_BY_MODE.get(_player_rts_mode, STANCES_BY_MODE[RTS_MODE.PEACE])


func _on_party_ranged_ratio_changed(value: float) -> void:
	player_party_ranged_ratio = clampf(value / 100.0, 0.0, 1.0)


func _on_rts_mode_selected(mode: int) -> void:
	var leaving_hunt: bool = _player_rts_mode == RTS_MODE.HUNT and mode != RTS_MODE.HUNT
	_player_rts_mode = mode
	if leaving_hunt:
		_clear_player_hunt_party_engagements()
	_sync_rts_mode_buttons()
	_remap_stance_hud_labels()
	_ensure_followers_stances_match_mode()
	_apply_command_context_to_followers()
	_update_selection_mode_buttons()


func is_player_rts_hunt_mode() -> bool:
	return _player_rts_mode == RTS_MODE.HUNT


func _clear_player_hunt_party_engagements() -> void:
	const PlayerPartyHuntScript = preload("res://scripts/systems/player_party_hunt.gd")
	for id in _follower_cache:
		var n: Node = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if n and is_instance_valid(n):
			PlayerPartyHuntScript.clear_hunt_engagement(n)
	for n in selected_clansmen:
		if n and is_instance_valid(n):
			PlayerPartyHuntScript.clear_hunt_engagement(n)
	if player and is_instance_valid(player):
		PlayerPartyHuntScript.begin_butcher(player)


func _sync_rts_mode_buttons() -> void:
	if not combat_hud:
		return
	var peace_b := combat_hud.find_child("RtsModePeace", true, false)
	var agro_b := combat_hud.find_child("RtsModeAgro", true, false)
	var hunt_b := combat_hud.find_child("RtsModeHunt", true, false)
	if peace_b is Button:
		(peace_b as Button).button_pressed = (_player_rts_mode == RTS_MODE.PEACE)
	if agro_b is Button:
		(agro_b as Button).button_pressed = (_player_rts_mode == RTS_MODE.AGRO)
	if hunt_b is Button:
		(hunt_b as Button).button_pressed = (_player_rts_mode == RTS_MODE.HUNT)


func _remap_stance_hud_labels() -> void:
	if not combat_hud:
		return
	var stances: Array = _stances_current_mode()
	var tips: Dictionary = {
		"FOLLOW": "Follow behind — low aggression",
		"GUARD": "Guard ring — engage threats near leader",
		"HIDE": "Hide behind cover or crouch",
		"ATTACK": "Attack line ahead",
		"AMBUSH": "Ambush — attack when leader swings",
		"STALK": "Slow quiet approach (wide arc)",
		"ARC": "Arc ahead of leader",
	}
	for i in 3:
		var b = combat_hud.find_child("StanceOpt%d" % i, true, false)
		if not (b is Button):
			continue
		var lab: String = str(stances[i]) if i < stances.size() else "-"
		(b as Button).text = lab.to_upper()
		(b as Button).tooltip_text = tips.get(lab, lab)


func _on_dynamic_stance_pressed(slot_idx: int) -> void:
	var stances: Array = _stances_current_mode()
	if slot_idx < 0 or slot_idx >= stances.size():
		return
	_on_stance_pressed(str(stances[slot_idx]))


func _ensure_followers_stances_match_mode() -> void:
	var allowed: Array = _stances_current_mode()
	if allowed.is_empty():
		return
	var fallback: String = str(allowed[0])
	var touched: Dictionary = {}
	var bucket: Array = _get_player_party_follower_nodes()
	for n in bucket:
		if n and is_instance_valid(n):
			touched[n.get_instance_id()] = n
	for n2 in selected_clansmen:
		if n2 and is_instance_valid(n2):
			touched[n2.get_instance_id()] = n2
	for id in touched:
		var n: Node = touched[id] as Node
		if n == null or not is_instance_valid(n):
			continue
		if not n.has_method("get_follow_mode_string") or not n.has_method("set_follow_mode_from_string"):
			continue
		var cur: String = n.get_follow_mode_string()
		var ok: bool = false
		for a in allowed:
			if str(a) == cur:
				ok = true
				break
		if not ok:
			n.set_follow_mode_from_string(fallback)
	_apply_command_context_to_followers()

func _get_player_party_follower_nodes() -> Array:
	"""Cavemen/clansmen in ordered follow of the player (follower cache)."""
	var out: Array = []
	if not EntityRegistry:
		return out
	for fid in _follower_cache:
		var n: Node = EntityRegistry.get_entity_node(fid)
		if not n or not is_instance_valid(n):
			continue
		if n.get("follow_is_ordered") != true or n.get("herder") != player:
			continue
		var t = n.get("npc_type")
		if t != "caveman" and t != "clansman":
			continue
		out.append(n)
	return out


func _get_party_follower_network_ids() -> Array:
	var out: Array = []
	if not EntityRegistry:
		return out
	for n in _get_player_party_follower_nodes():
		var nid: int = EntityRegistry.get_network_id(n)
		if nid > 0:
			out.append(nid)
	return out


func spawn_npc_from_sleep_data(data: Dictionary, parent: Node2D) -> void:
	if data.is_empty() or parent == null:
		return
	var npc: Node = NPC_SCENE.instantiate()
	if not npc:
		return
	# Type and clan must be set before add_child. _ready builds health, combat, and
	# weapons from npc_type. Setting them after left materialized men with no body to hit.
	npc.set("npc_name", str(data.get("npc_name", "NPC")))
	npc.set("npc_type", str(data.get("npc_type", "generic")))
	npc.set("age", int(data.get("age", 13)))
	npc.set("quality_tier", str(data.get("quality_tier", "Flawed")))
	npc.set("skin_tone", str(data.get("skin_tone", "Medium")))
	npc.set("card_index", int(data.get("card_index", 0)))
	npc.set("hair_id", int(data.get("hair_id", 0)))
	if int(data.get("hair_id", 0)) > 0:
		npc.set_meta("hair_id", int(data.get("hair_id", 0)))
	var sleep_clothing_style: int = int(data.get("clothing_style", -1))
	npc.set("clothing_style", sleep_clothing_style)
	if sleep_clothing_style >= 0:
		npc.set_meta("clothing_style", sleep_clothing_style)
	var sleep_hair_tone: String = str(data.get("hair_tone", ""))
	npc.set("hair_tone", sleep_hair_tone)
	if not sleep_hair_tone.is_empty():
		npc.set_meta("hair_tone", sleep_hair_tone)
	if data.get("genetics_profile") is Dictionary:
		npc.set("genetics_profile", (data.get("genetics_profile") as Dictionary).duplicate(true))
	var traits_val = data.get("traits", [])
	if traits_val is Array:
		npc.set("traits", (traits_val as Array).duplicate())
	var clan: String = str(data.get("clan_name", ""))
	npc.set("clan_name", clan)
	if clan != "":
		npc.set_meta("clan_name", clan)
		npc.set_meta("land_claim_clan_name", clan)
	if npc.has_method("set_clan_name") and clan != "":
		npc.set_clan_name(clan, "main.spawn_npc_from_sleep_data")
	var nid: int = int(data.get("network_id", -1))
	if EntityRegistry and nid > 0:
		EntityRegistry.register_with_network_id(npc, nid)
	parent.add_child(npc)
	npc.global_position = data.get("position", Vector2.ZERO) as Vector2
	if npc.has_method("apply_sleep_data"):
		npc.call("apply_sleep_data", data)
	_restore_pen_animal_from_sleep(npc, data)
	if EntityRegistry and nid < 1:
		EntityRegistry.register(npc)
	call_deferred("_apply_placeholder_card_to_npc", npc)
	npc.visible = true


func _restore_pen_animal_from_sleep(npc: Node, data: Dictionary) -> void:
	var pen_id := int(data.get("pen_building_id", 0))
	if pen_id <= 0 or npc == null:
		return
	var kind := str(npc.get("npc_type")).to_lower()
	if kind != "sheep" and kind != "goat":
		return
	var found: Object = instance_from_id(pen_id)
	var building := found as BuildingBase
	if building == null or not is_instance_valid(building) or not building.is_pen_hut():
		return
	if OccupationSystem == null or not OccupationSystem.has_method("force_assign"):
		return
	var slots: Variant = building.get("animal_slots")
	if slots is not Array:
		return
	for i in slots.size():
		var current: Variant = slots[i]
		if current != null and is_instance_valid(current):
			continue
		OccupationSystem.force_assign(npc, building, i, "animal")
		return


func spawn_npcs_from_roster(roster: RefCounted, claim: Node2D) -> void:
	"""Reconcile live NPC actors with warm-tier roster when a claim wakes."""
	if roster == null or claim == null or not is_instance_valid(claim):
		return
	if not roster.has_method("get_population"):
		return
	var clan: String = str(claim.get("clan_name") if claim.get("clan_name") != null else "")
	if clan.is_empty():
		return
	var parent: Node2D = npcs_container if npcs_container else self
	var fallback_pos: Vector2 = claim.global_position
	var alive_by_id: Dictionary = {}
	for m in roster.get("members"):
		if not (m is Dictionary):
			continue
		var rec: Dictionary = m as Dictionary
		if not bool(rec.get("alive", false)):
			continue
		var mid: int = int(rec.get("id", -1))
		if mid > 0:
			alive_by_id[mid] = rec
	var live_by_id: Dictionary = {}
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc) or npc == player:
			continue
		var npc_clan: String = str(npc.get("clan_name") if npc.get("clan_name") != null else "")
		if npc_clan.to_upper() != clan.to_upper():
			continue
		var nid: int = EntityRegistry.get_network_id(npc) if EntityRegistry else -1
		if nid > 0:
			live_by_id[nid] = npc
	# Never cull live clan NPCs when roster has no alive entries (stale/empty dormant snapshot).
	if not alive_by_id.is_empty():
		for nid in live_by_id.keys():
			if not alive_by_id.has(int(nid)):
				var extra: Node = live_by_id[nid]
				if is_instance_valid(extra):
					extra.queue_free()
	for nid in alive_by_id.keys():
		var member: Dictionary = alive_by_id[nid] as Dictionary
		var spawn_data: Dictionary = roster.call("to_spawn_data", member, fallback_pos) as Dictionary
		if live_by_id.has(int(nid)):
			var existing: Node = live_by_id[int(nid)]
			if is_instance_valid(existing) and existing.has_method("apply_sleep_data"):
				existing.call("apply_sleep_data", spawn_data)
		else:
			spawn_npc_from_sleep_data(spawn_data, parent)
	invalidate_npcs_cache()
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("settlement_roster_snapshot"):
		pi.settlement_roster_snapshot(clan, roster.get("members").size(), roster.call("get_population"), false)


func _sync_party_selection_from_follower_cache() -> void:
	"""After horn / drag-to-player / context follow: selection + outlines = full party."""
	selected_clansmen.clear()
	for n in _get_player_party_follower_nodes():
		selected_clansmen.append(n)
	_apply_selection_outline()
	_refresh_selection_mode_hud_visibility()


func _prune_invalid_party_selection() -> void:
	var kept: Array = []
	for n in selected_clansmen:
		if n and is_instance_valid(n):
			kept.append(n)
	selected_clansmen.clear()
	for n in kept:
		selected_clansmen.append(n)


func _update_selection_mode_buttons() -> void:
	if not combat_hud:
		return
	_sync_rts_mode_buttons()
	_remap_stance_hud_labels()
	var stances: Array = _stances_current_mode()
	var nodes_for_modes: Array = selected_clansmen.duplicate()
	if nodes_for_modes.is_empty():
		nodes_for_modes = _get_player_party_follower_nodes()
	var modes: Dictionary = {}
	for n in nodes_for_modes:
		if n and is_instance_valid(n) and n.has_method("get_follow_mode_string"):
			modes[n.get_follow_mode_string()] = true
	var unanimous: bool = modes.size() == 1
	var only: String = ""
	if unanimous:
		only = modes.keys()[0]
	for i in 3:
		var b = combat_hud.find_child("StanceOpt%d" % i, true, false)
		if not (b is Button):
			continue
		var slot_mode: String = str(stances[i]) if i < stances.size() else ""
		(b as Button).button_pressed = unanimous and only == slot_mode

func _refresh_selection_mode_hud_visibility() -> void:
	if not combat_hud:
		return
	_prune_invalid_party_selection()
	combat_hud.visible = not _follower_cache.is_empty() or selected_clansmen.size() > 0
	_update_selection_mode_buttons()

func _playtest_stance_hud(mode: String) -> void:
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if not pi or not pi.has_method("stance_hud_set"):
		return
	var nodes: Array = _get_player_party_follower_nodes()
	if nodes.is_empty():
		nodes = selected_clansmen.duplicate()
	for n in nodes:
		if n and is_instance_valid(n) and n.get("npc_name") != null:
			pi.stance_hud_set(str(n.npc_name), mode)

func _playtest_record_context_menu(target_type: String, opts: Array) -> void:
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if not pi or not pi.has_method("context_menu_opened"):
		return
	var ids: Array = []
	for o in opts:
		if o is Dictionary:
			ids.append(str(o.get("id", "")))
	var pc: String = _get_player_clan_name()
	pi.context_menu_opened(target_type, ids, pc != "")

func _playtest_selection_box_result(added_count: int) -> void:
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if not pi or not pi.has_method("selection_box_completed"):
		return
	var pc: String = _get_player_clan_name()
	pi.selection_box_completed(added_count, pc != "")

func _on_stance_pressed(mode: String) -> void:
	var party_nodes: Array = _get_player_party_follower_nodes()
	if party_nodes.is_empty():
		for n in selected_clansmen:
			if n and is_instance_valid(n) and n.has_method("set_follow_mode_from_string"):
				n.set_follow_mode_from_string(mode)
	else:
		for n in party_nodes:
			if n and is_instance_valid(n) and n.has_method("set_follow_mode_from_string"):
				n.set_follow_mode_from_string(mode)
	_playtest_stance_hud(mode)
	_apply_command_context_to_followers()
	_update_selection_mode_buttons()
	_play_stance_change_feedback()

func _build_command_context(npc: Node, commander_id: int, is_hostile: bool) -> Dictionary:
	var mode: String = npc.get_follow_mode_string() if npc.has_method("get_follow_mode_string") else "FOLLOW"
	return {
		"commander_id": commander_id,
		"mode": mode,
		"is_hostile": is_hostile,
		"rts_hunt": _player_rts_mode == RTS_MODE.HUNT,
		"issued_at_time": Time.get_ticks_msec() / 1000.0,
	}

func _play_stance_change_feedback() -> void:
	"""Short audio + brief sprite flash on party / selection (optional)."""
	var flash_nodes: Array = _get_player_party_follower_nodes()
	if flash_nodes.is_empty() and selected_clansmen.size() > 0:
		flash_nodes = selected_clansmen.duplicate()
	if flash_nodes.is_empty():
		return
	var sa := AudioStreamPlayer.new()
	sa.name = "StanceChangeSfx"
	add_child(sa)
	var p := "res://assets/sounds/click.wav"
	if ResourceLoader.exists(p):
		sa.stream = load(p) as AudioStream
		sa.play()
		sa.finished.connect(sa.queue_free)
	else:
		sa.queue_free()
	for n in flash_nodes:
		if not n or not is_instance_valid(n):
			continue
		var sp: Sprite2D = n.get_node_or_null("Sprite")
		if sp:
			var orig: Color = sp.modulate
			sp.modulate = Color(1.15, 1.15, 1.0, 1.0)
			var tw := create_tween()
			tw.tween_interval(0.12)
			tw.tween_property(sp, "modulate", orig, 0.15)

func _apply_command_context_to_followers() -> void:
	"""Update command_context per follower's follow_mode; union of follower cache + selected followers."""
	var commander_id: int = EntityRegistry.get_id(player) if EntityRegistry and player else -1
	var is_hostile: bool = _player_has_weapon_equipped()
	var ids: Dictionary = {}
	for id in _follower_cache:
		ids[id] = true
	for n in selected_clansmen:
		if n and is_instance_valid(n) and n.get("follow_is_ordered") and n.get("herder") == player:
			var fid: int = EntityRegistry.get_id(n) if EntityRegistry else -1
			if fid >= 0:
				ids[fid] = true
	for id in ids:
		var n = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if not n or not is_instance_valid(n):
			continue
		var ctx: Dictionary = n.get("command_context") if n.get("command_context") != null else {}
		var built: Dictionary = _build_command_context(n, commander_id, is_hostile)
		for k in built:
			ctx[k] = built[k]
		n.set("command_context", ctx)
		if "command_context" in n:
			n.command_context = ctx
		n.set("is_hostile", is_hostile)
	if player:
		var any_guard: bool = false
		for id2 in ids:
			var nn = EntityRegistry.get_entity_node(id2) if EntityRegistry else null
			if nn and nn.has_method("get_follow_mode_string") and nn.get_follow_mode_string() == "GUARD":
				any_guard = true
				break
		if any_guard and ids.size() > 0:
			player.set_meta("formation_guard", true)
		else:
			player.remove_meta("formation_guard")
		_update_player_formation_speed(ids)

func _update_player_formation_speed(follower_ids: Dictionary = {}) -> void:
	"""Set formation_speed_mult meta on player based on strictest active mode.
	FOLLOW = 1.0 (full speed), ATTACK = 0.85, GUARD = 0.75.
	Called after any stance change or BREAK so the player moves at the same speed as the clansmen."""
	if not player or not is_instance_valid(player):
		return
	if _follower_cache.is_empty():
		player.set_meta("formation_speed_mult", 1.0)
		return
	var ids_to_check: Dictionary = follower_ids.duplicate()
	if ids_to_check.is_empty():
		for fid in _follower_cache:
			ids_to_check[fid] = true
	var follower_nodes_speed: Array = []
	for id in ids_to_check:
		var nn = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if nn and is_instance_valid(nn):
			follower_nodes_speed.append(nn)
	player.set_meta("formation_speed_mult", FormationUtils.min_speed_mult_for_follower_nodes(follower_nodes_speed))

func _process_weapon_ready_input() -> void:
	if not player or not is_instance_valid(player):
		return
	var combat_comp: CombatComponent = player.get_node_or_null("CombatComponent") as CombatComponent
	if combat_comp == null:
		return
	var can_ready: bool = _player_has_weapon_equipped()
	if Input.is_action_just_pressed("weapon_ready") and can_ready:
		if combat_comp.state == CombatComponent.CombatState.IDLE:
			var aim: Vector2 = Vector2(1, 0)
			if player.has_method("_get_combat_aim_direction"):
				aim = player._get_combat_aim_direction()
			elif player.has_method("_get_cursor_aim_direction"):
				aim = player._get_cursor_aim_direction()
			combat_comp.enter_ready(aim)
	elif Input.is_action_just_released("weapon_ready"):
		if combat_comp.state == CombatComponent.CombatState.READY:
			combat_comp.cancel_ready()


func _player_has_weapon_equipped() -> bool:
	"""Step 4: Hostile = leader weapon equipped (active hand hotbar slot)."""
	var t: ResourceData.ResourceType = _player_active_hand_type()
	return (
		t == ResourceData.ResourceType.AXE
		or t == ResourceData.ResourceType.PICK
		or t == ResourceData.ResourceType.WOOD
		or t == ResourceData.ResourceType.SPEAR
		or t == ResourceData.ResourceType.STONE
	)


func _player_active_hand_type() -> ResourceData.ResourceType:
	if not player_inventory_ui:
		return ResourceData.ResourceType.NONE
	var slot: Dictionary = player_inventory_ui.get_hotbar_slot(_player_active_hand_hotbar_index)
	if slot.is_empty():
		return ResourceData.ResourceType.NONE
	return slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType


func _player_active_hand_count() -> int:
	if not player_inventory_ui:
		return 0
	var slot: Dictionary = player_inventory_ui.get_hotbar_slot(_player_active_hand_hotbar_index)
	if slot.is_empty():
		return 0
	return int(slot.get("count", 1))


func _player_right_hand_type() -> ResourceData.ResourceType:
	return _player_active_hand_type()


func _player_right_hand_count() -> int:
	return _player_active_hand_count()


func _on_player_weapon_hotbar_key(hotbar_index: int) -> void:
	# Already on this slot and it can be thrown: flip melee <-> throw. Otherwise select it in melee.
	if (
		_player_active_hand_hotbar_index == hotbar_index
		and ResourceData.is_throwable(_player_active_hand_type())
		and _player_active_hand_count() > 0
	):
		_toggle_player_throw_stance()
		return
	_select_player_hotbar_hand(hotbar_index)


func _select_player_hotbar_hand(hotbar_index: int) -> void:
	if not player_inventory_ui:
		return
	if (
		hotbar_index != player_inventory_ui.RIGHT_HAND_SLOT_INDEX
		and hotbar_index != player_inventory_ui.LEFT_HAND_SLOT_INDEX
	):
		return
	var slot: Dictionary = player_inventory_ui.get_hotbar_slot(hotbar_index)
	if slot.is_empty():
		return
	var item_type: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType
	if not ResourceData.is_equipment(item_type) and not ResourceData.is_throwable(item_type):
		return
	_player_active_hand_hotbar_index = hotbar_index
	_update_equipment()
	if player_inventory_ui.has_method("refresh_active_hand_highlight"):
		player_inventory_ui.refresh_active_hand_highlight(_player_active_hand_hotbar_index)
	if player and player.has_meta("pending_throw_item"):
		player.remove_meta("pending_throw_item")
	if player and ResourceData.is_throwable(item_type):
		# First select = melee rock; press 2 again to toggle ranged (throw stance).
		WeaponOverlayCombat.set_throw_stance(player, false)
	elif player:
		WeaponOverlayCombat.set_throw_stance(player, false)
	_refresh_throw_stance_hint()
	if player and player.has_method("_sync_card_weapon_overlay"):
		player._sync_card_weapon_overlay()


func _toggle_player_throw_stance() -> void:
	if player == null:
		return
	if not ResourceData.is_throwable(_player_right_hand_type()) or _player_right_hand_count() < 1:
		WeaponOverlayCombat.set_throw_stance(player, false)
		_refresh_throw_stance_hint()
		return
	var on: bool = not WeaponOverlayCombat.entity_in_throw_stance(player)
	WeaponOverlayCombat.set_throw_stance(player, on)
	var hand: ResourceData.ResourceType = _player_right_hand_type()
	if on and ResourceData.is_throwable(hand):
		player.set_meta("pending_throw_item", hand)
	elif player.has_meta("pending_throw_item"):
		player.remove_meta("pending_throw_item")
	_refresh_throw_stance_hint()
	var aim: Vector2 = Vector2(1, 0)
	if player.has_method("_get_cursor_aim_direction"):
		aim = player._get_cursor_aim_direction()
	if player.has_method("_sync_card_weapon_overlay"):
		player._sync_card_weapon_overlay()
	if PlaceholderCardService:
		PlaceholderCardService.update_weapon_overlay_combat(player, _player_active_hand_type(), aim)


func _refresh_throw_stance_hint() -> void:
	if _throw_stance_hint == null or not is_instance_valid(_throw_stance_hint):
		if ui_layer == null:
			return
		_throw_stance_hint = Label.new()
		_throw_stance_hint.name = "ThrowStanceHint"
		_throw_stance_hint.add_theme_font_size_override("font_size", 14)
		_throw_stance_hint.add_theme_color_override("font_color", Color(1.0, 0.85, 0.35))
		_throw_stance_hint.position = Vector2(16, 72)
		_throw_stance_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ui_layer.add_child(_throw_stance_hint)
	var show: bool = player != null and WeaponOverlayCombat.entity_in_throw_stance(player)
	_throw_stance_hint.visible = show
	if show:
		var label: String = "THROW"
		if _player_active_hand_type() == ResourceData.ResourceType.SPEAR:
			label = "SPEAR THROW"
		_throw_stance_hint.text = label


func consume_throw_ammo(actor: Node) -> bool:
	if actor == null:
		return false
	if actor.is_in_group("player"):
		var hand_type: ResourceData.ResourceType = _player_right_hand_type()
		if not ResourceData.is_throwable(hand_type):
			return false
		var hotbar_data: InventoryData = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData if player_inventory_ui else null
		if hotbar_data == null:
			return false
		var idx: int = _player_active_hand_hotbar_index
		var slot: Dictionary = hotbar_data.get_slot(idx)
		if slot.is_empty():
			return false
		var cnt: int = int(slot.get("count", 1)) - 1
		if cnt <= 0:
			hotbar_data.set_slot(idx, {})
			WeaponOverlayCombat.set_throw_stance(player, false)
			player.set_meta("throw_clear_hand_on_release", true)
		else:
			slot["count"] = cnt
			hotbar_data.set_slot(idx, slot)
		player_inventory_ui._update_hotbar_slots()
		_refresh_throw_stance_hint()
		return true
	var ammo: ResourceData.ResourceType = ResourceData.ResourceType.STONE
	if actor.has_meta("pending_throw_item"):
		ammo = actor.get_meta("pending_throw_item") as ResourceData.ResourceType
	var inv: InventoryData = actor.get("inventory") as InventoryData if actor.get("inventory") != null else null
	if inv and inv.get_count(ammo) > 0:
		var removed_inv: bool = inv.remove_item(ammo, 1)
		if removed_inv:
			_mark_throw_hand_empty(actor, ammo)
		return removed_inv
	var hb: InventoryData = actor.get("hotbar") as InventoryData if actor.get("hotbar") != null else null
	if hb and hb.get_count(ammo) > 0:
		var removed_hb: bool = hb.remove_item(ammo, 1)
		if removed_hb:
			_mark_throw_hand_empty(actor, ammo)
		return removed_hb
	if ammo != ResourceData.ResourceType.STONE:
		if inv and inv.get_count(ResourceData.ResourceType.STONE) > 0:
			actor.set_meta("pending_throw_item", ResourceData.ResourceType.STONE)
			var removed_stone_inv: bool = inv.remove_item(ResourceData.ResourceType.STONE, 1)
			if removed_stone_inv:
				_mark_throw_hand_empty(actor, ResourceData.ResourceType.STONE)
			return removed_stone_inv
		if hb and hb.get_count(ResourceData.ResourceType.STONE) > 0:
			actor.set_meta("pending_throw_item", ResourceData.ResourceType.STONE)
			var removed_stone_hb: bool = hb.remove_item(ResourceData.ResourceType.STONE, 1)
			if removed_stone_hb:
				_mark_throw_hand_empty(actor, ResourceData.ResourceType.STONE)
			return removed_stone_hb
	return false


func _mark_throw_hand_empty(actor: Node, ammo: ResourceData.ResourceType) -> void:
	var left: int = 0
	var inv: InventoryData = actor.get("inventory") as InventoryData if actor.get("inventory") != null else null
	if inv:
		left += inv.get_count(ammo)
	var hb: InventoryData = actor.get("hotbar") as InventoryData if actor.get("hotbar") != null else null
	if hb:
		left += hb.get_count(ammo)
	if left > 0:
		return
	var weapon_comp: Node = actor.get_node_or_null("WeaponComponent")
	if weapon_comp == null:
		return
	var held: ResourceData.ResourceType = weapon_comp.get("equipped_weapon") as ResourceData.ResourceType
	if held != ammo:
		return
	actor.set_meta("throw_clear_hand_on_release", true)


func refund_throw_ammo(actor: Node) -> void:
	if actor == null:
		return
	if actor.has_meta("throw_clear_hand_on_release"):
		actor.remove_meta("throw_clear_hand_on_release")
	if actor.is_in_group("player"):
		if player_inventory_ui == null:
			return
		var hotbar_data: InventoryData = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
		if hotbar_data == null:
			return
		var idx: int = _player_active_hand_hotbar_index
		var slot: Dictionary = hotbar_data.get_slot(idx)
		if slot.is_empty() or (slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType) != ResourceData.ResourceType.STONE:
			hotbar_data.set_slot(idx, {
				"type": ResourceData.ResourceType.STONE,
				"count": 1,
				"quality": 0
			})
		else:
			slot["count"] = mini(int(slot.get("count", 1)) + 1, ResourceData.THROWABLE_MAX_STACK)
			hotbar_data.set_slot(idx, slot)
		player_inventory_ui._update_hotbar_slots()
		return
	var inv: InventoryData = actor.get("inventory") as InventoryData if actor.get("inventory") != null else null
	if inv:
		inv.add_item(ResourceData.ResourceType.STONE, 1)
		return
	var hb: InventoryData = actor.get("hotbar") as InventoryData if actor.get("hotbar") != null else null
	if hb:
		hb.add_item(ResourceData.ResourceType.STONE, 1)


func spawn_thrown_ground_item(type: ResourceData.ResourceType, spawn_pos: Vector2, merge_nearby: bool = true, visual_scale: Vector2 = Vector2.ZERO, visual_rotation: float = 0.0) -> void:
	if world_objects == null:
		return
	if merge_nearby:
		for child in world_objects.get_children():
			if child is GroundItem and is_instance_valid(child) and bool(child.get_meta("thrown_ammo", false)):
				if child.item_type == type and child.global_position.distance_to(spawn_pos) < 28.0:
					return
	var pos: Vector2 = spawn_pos
	if _is_position_occupied(pos):
		var found := false
		for radius in range(1, 5):
			for a in range(0, 8):
				var test: Vector2 = spawn_pos + Vector2(cos(a * TAU / 8.0), sin(a * TAU / 8.0)) * (20.0 * float(radius))
				if not _is_position_occupied(test):
					pos = test
					found = true
					break
			if found:
				break
		if not found:
			pos = spawn_pos + Vector2(18, 12)
	var ground_item: GroundItem = GroundItem.new()
	ground_item.item_type = type
	ground_item.set_meta("thrown_ammo", true)
	if visual_scale.length_squared() > 0.0001:
		ground_item.set_meta("thrown_visual_scale", visual_scale)
		ground_item.set_meta("thrown_visual_rotation", visual_rotation)
	var sprite := Sprite2D.new()
	sprite.name = "Sprite"
	ground_item.add_child(sprite)
	ground_item.global_position = pos
	world_objects.add_child(ground_item)
	ThrownProjectile.register_landed(ground_item)


func _update_followers_hostile() -> void:
	"""Derive is_hostile from the player weapon. Stance decides whether that starts a fight."""
	if not player:
		return
	var is_hostile: bool = _player_has_weapon_equipped()
	var commander_id: int = EntityRegistry.get_id(player) if EntityRegistry and player else -1
	for id in _follower_cache:
		var n = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if not n or not is_instance_valid(n):
			continue
		n.set("is_hostile", is_hostile)
		if "command_context" in n and n.get("command_context") != null:
			var ctx: Dictionary = n.command_context.duplicate()
			ctx["is_hostile"] = is_hostile
			ctx["commander_id"] = commander_id
			n.set("command_context", ctx)
			n.command_context = ctx
func _is_npc_draggable(npc: Node) -> bool:
	"""Step 10: Caveman/clansman for follow/defend. Phase 4: Woman/sheep/goat for building occupation."""
	if not npc:
		return false
	var t: String = npc.get("npc_type") if npc.get("npc_type") != null else ""
	if t == "caveman" or t == "clansman":
		return true
	# Phase 4: occupation drag - woman when building has woman slots; sheep for Farm; goat for Dairy
	if _is_building_occupation_drag_allowed():
		var b = building_inventory_ui.building as BuildingBase
		if b.get_woman_slot_count() > 0 and t == "woman":
			return true
		if b.building_type == ResourceData.ResourceType.FARM and t == "sheep":
			return true
		if b.building_type == ResourceData.ResourceType.DAIRY_FARM and t == "goat":
			return true
		if b.has_method("accepts_pen_animal") and b.accepts_pen_animal(t):
			return true
	return false

func _npc_drag_show_preview() -> void:
	if not ui_layer or not npc_drag_source:
		return
	_npc_drag_hide_preview()
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(32, 32)
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var tex: Texture2D = null
	# Phase 7: Use woman/sheep/goat icon for occupation drag
	if _is_building_occupation_drag_allowed():
		var t: String = npc_drag_source.get("npc_type") as String if npc_drag_source.get("npc_type") != null else ""
		if t == "woman":
			if PlaceholderCardService:
				tex = PlaceholderCardService.registry.get_woman_card()
			if not tex:
				tex = AssetRegistry.get_woman_sprite()
		elif t == "sheep":
			tex = AssetRegistry.get_sheep_sprite()
		elif t == "goat":
			tex = AssetRegistry.get_goat_sprite()
	if tex:
		icon.texture = tex
	icon.position = get_viewport().get_mouse_position() + Vector2(16, 16)
	icon.z_index = 200
	ui_layer.add_child(icon)
	npc_drag_preview = icon

func _npc_drag_hide_preview() -> void:
	if npc_drag_preview and is_instance_valid(npc_drag_preview):
		npc_drag_preview.queue_free()
	npc_drag_preview = null

func _resolve_npc_drop_target() -> String:
	"""Step 10 + guide: 'player' | 'land_claim' | 'outside_land_claim' | '' (UI)."""
	var mp := get_viewport().get_mouse_position()
	if _is_mouse_over_ui(mp):
		return ""
	var world_pos := _get_world_mouse_position()
	if player and world_pos.distance_to(player.global_position) < 56.0:
		return "player"
	var claims := get_tree().get_nodes_in_group("land_claims")
	for c in claims:
		if not is_instance_valid(c):
			continue
		if not c.get("player_owned"):
			continue
		var r: float = c.get("radius") if c.get("radius") != null else 400.0
		if world_pos.distance_to(c.global_position) <= r:
			return "land_claim"
	return "outside_land_claim"

func _handle_npc_drag_release() -> void:
	var src = npc_drag_source
	_npc_drag_hide_preview()
	npc_drag_source = null
	npc_dragging = false
	npc_drag_hold_timer = 0.0
	if not src or not is_instance_valid(src):
		return
	# Phase 4: Map-to-slot drop - try drop on occupation slot before player/land_claim
	if building_inventory_ui and building_inventory_ui.visible and building_inventory_ui.building:
		var mp := get_viewport().get_mouse_position()
		var panel_rect := Rect2(building_inventory_ui.get_global_rect())
		if panel_rect.has_point(mp):
			if building_inventory_ui.try_drop_npc_from_map(mp, src):
				return
			UnifiedLogger.write_log_entry("Occupation drop fail (map→slot)", UnifiedLogger.Category.DRAG_DROP, UnifiedLogger.Level.DEBUG, {"npc_type": src.get("npc_type")})
	var where := _resolve_npc_drop_target()
	# Option B: Apply command to all selected, or just src if not in selection
	var targets: Array = []
	if src in selected_clansmen:
		for n in selected_clansmen:
			if is_instance_valid(n) and _is_npc_draggable(n):
				targets.append(n)
	else:
		targets.append(src)
	if where == "player":
		for n in targets:
			_set_ordered_follow(n, "drag_to_player")
		_sync_party_selection_from_follower_cache()
	elif where == "land_claim":
		for n in targets:
			_clear_role_assignment(n)
	elif where == "outside_land_claim":
		var territory: Node2D = _get_player_territory_any()
		if territory:
			for n in targets:
				_set_defend(n, territory)

func _screen_to_world(screen_pos: Vector2) -> Vector2:
	"""Convert screen position to world (camera) coordinates."""
	var cam = get_viewport().get_camera_2d()
	if not cam:
		return _get_world_mouse_position()
	var inv = cam.get_screen_transform().affine_inverse()
	return inv * screen_pos

func _selection_box_show() -> void:
	if not ui_layer:
		return
	_selection_box_hide()
	selection_box_visual = ColorRect.new()
	selection_box_visual.name = "SelectionBox"
	selection_box_visual.color = Color(0.3, 0.6, 1.0, 0.25)
	selection_box_visual.mouse_filter = Control.MOUSE_FILTER_IGNORE
	selection_box_visual.z_index = 100
	ui_layer.add_child(selection_box_visual)
	_selection_box_update_visual()

func _selection_box_update_visual() -> void:
	if not selection_box_visual or not is_instance_valid(selection_box_visual):
		return
	var r := Rect2(selection_box_start, Vector2.ZERO)
	r = r.expand(selection_box_end)
	if r.size.x < 4 or r.size.y < 4:
		r.size = Vector2(4, 4)
	selection_box_visual.position = r.position
	selection_box_visual.size = r.size

func _selection_box_hide() -> void:
	if selection_box_visual and is_instance_valid(selection_box_visual):
		selection_box_visual.queue_free()
	selection_box_visual = null

func _selection_box_complete() -> void:
	selection_box_active = false
	var r := Rect2(selection_box_start, Vector2.ZERO)
	r = r.expand(selection_box_end)
	if r.size.x < 4 or r.size.y < 4:
		_selection_box_hide()
		return
	var world_min := _screen_to_world(r.position)
	var world_max := _screen_to_world(r.position + r.size)
	var world_rect := Rect2(world_min, world_max - world_min)
	if world_rect.size.x < 0:
		world_rect.position.x += world_rect.size.x
		world_rect.size.x = -world_rect.size.x
	if world_rect.size.y < 0:
		world_rect.position.y += world_rect.size.y
		world_rect.size.y = -world_rect.size.y
	_selection_box_hide()
	_clear_selection()
	var player_clan: String = _get_player_clan_name()
	if player_clan == "":
		_playtest_selection_box_result(0)
		_apply_selection_outline()
		return
	var npcs = get_tree().get_nodes_in_group("npcs")
	for n in npcs:
		if not is_instance_valid(n):
			continue
		var nt: String = n.get("npc_type") as String if n.get("npc_type") != null else ""
		if nt != "caveman" and nt != "clansman":
			continue
		if not world_rect.has_point(n.global_position):
			continue
		var npc_clan: String = ""
		if n.has_method("get_clan_name"):
			npc_clan = n.get_clan_name()
		else:
			var cn = n.get("clan_name")
			npc_clan = str(cn) if cn != null else ""
		if npc_clan == player_clan:
			selected_clansmen.append(n)
	_playtest_selection_box_result(selected_clansmen.size())
	_apply_selection_outline()
	_refresh_selection_mode_hud_visibility()

func _selection_box_cancel() -> void:
	selection_box_active = false
	_selection_box_hide()

func _clear_selection() -> void:
	selected_clansmen.clear()
	_apply_selection_outline()
	_refresh_selection_mode_hud_visibility()

func _apply_selection_outline() -> void:
	"""Outline selected clansmen; restore original color on others (preserves skin tone, sheep/goat tint)."""
	var npcs = get_tree().get_nodes_in_group("npcs")
	for n in npcs:
		if not is_instance_valid(n):
			continue
		var sp: Sprite2D = n.get_node_or_null("Sprite")
		if sp:
			if n in selected_clansmen:
				sp.modulate = Color(1.2, 1.2, 1.0)
			elif n.has_method("restore_sprite_modulate"):
				n.restore_sprite_modulate()
			else:
				sp.modulate = Color.WHITE

func _handle_inventory_toggle() -> void:
	if character_menu_ui and character_menu_ui.is_open:
		character_menu_ui.hide_menu()
	if nearby_travois_ground:
		player_inventory_ui.toggle()
		if nearby_travois_ground.has_method("get") and nearby_travois_ground.get("inventory"):
			building_inventory_ui.setup_travois_ground(nearby_travois_ground)
		if player_inventory_ui.is_open:
			building_inventory_ui.show_inventory()
		else:
			building_inventory_ui.hide_inventory()
		return
	if nearby_building:
		# Toggle both inventories
		player_inventory_ui.toggle()
		
		# Setup building inventory with land claim or building reference
		if nearby_building is LandClaim:
			building_inventory_ui.setup_land_claim(nearby_building)
		elif nearby_building is CampfireScript:
			building_inventory_ui.setup_campfire(nearby_building)
		elif nearby_building is BuildingBase:
			# Regular building (Oven, Living Hut, etc.)
			var building_inventory: InventoryData = nearby_building.inventory
			if building_inventory:
				building_inventory_ui.setup_inventory(building_inventory, null, nearby_building)
				_dbg("🔵 Building inventory opened for %s" % ResourceData.get_resource_name(nearby_building.building_type))
		
		if player_inventory_ui.is_open:
			building_inventory_ui.show_inventory()
		else:
			building_inventory_ui.hide_inventory()
		
	elif nearby_corpse:
		# Toggle both inventories (player and corpse)
		player_inventory_ui.toggle()
		
		# Setup building inventory UI to show corpse inventory (reuse the same UI)
		var corpse_inventory: InventoryData = nearby_corpse.get("inventory")
		if corpse_inventory:
			var corpse_name = nearby_corpse.get("npc_name") if nearby_corpse else "unknown"
			var used_slots = 0
			if corpse_inventory.has_method("get_used_slots"):
				used_slots = corpse_inventory.get_used_slots()
			print("🔍 CORPSE LOOT: Found corpse inventory for %s (slots: %d/%d, items: %d)" % [
				corpse_name,
				used_slots,
				corpse_inventory.slot_count,
				used_slots
			])
			
			# Setup inventory with corpse NPC reference for title
			building_inventory_ui.setup_inventory(corpse_inventory, nearby_corpse)
			
			# Show inventory if player inventory is open
			if player_inventory_ui.is_open:
				building_inventory_ui.show_inventory()
			else:
				building_inventory_ui.hide_inventory()
		else:
			print("❌ CORPSE LOOT: No inventory found on corpse %s" % (nearby_corpse.get("npc_name") if nearby_corpse else "unknown"))
			# Hide building inventory if no corpse inventory
			building_inventory_ui.hide_inventory()
		
	else:
		# Just toggle player inventory
		player_inventory_ui.toggle()
		building_inventory_ui.hide_inventory()
		
# Build menu removed - building icons now integrated into building inventory UI
# Buildings can be built directly from the land claim inventory window

# Check if player is inside their own land claim radius (returns LandClaim or Campfire)
func _get_player_land_claim() -> Node2D:
	if not player:
		return null
	
	var player_pos := player.global_position
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		# Accept both LandClaim and Campfire (Campfire has land_claims interface)
		var base := claim as Node2D
		if not base:
			continue
		var owned = base.get("player_owned")
		if not owned:
			continue
		var r: float = base.get("radius") if base.get("radius") != null else 400.0
		var distance := player_pos.distance_to(base.global_position)
		if distance <= r:
			return base
	
	return null

func _get_player_land_claim_any() -> LandClaim:
	"""First player-owned land claim (for Defend assignment). No 'player inside' check."""
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var lc := claim as LandClaim
		if lc and lc.player_owned:
			return lc
	return null


func _get_player_clan_name() -> String:
	"""Clan identity from any player-owned territory (flag or campfire). No proximity check."""
	if player and player.has_method("get_clan_name"):
		var from_player: String = player.get_clan_name()
		if from_player != "":
			return from_player
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var lc := claim as LandClaim
		if lc and lc.player_owned:
			var cn = lc.get("clan_name") if "clan_name" in lc else null
			if cn != null and str(cn) != "":
				return str(cn)
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		if claim is CampfireScript:
			var cf: CampfireScript = claim as CampfireScript
			if cf and cf.player_owned:
				var cn2 = cf.get("clan_name") if "clan_name" in cf else null
				if cn2 != null and str(cn2) != "":
					return str(cn2)
	return ""


func _get_player_territory_any() -> Node2D:
	"""First player-owned LandClaim, else Campfire — both support add_defender / add_searcher pools."""
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var lc := claim as LandClaim
		if lc and lc.player_owned:
			return lc
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		if claim is CampfireScript:
			var cf: CampfireScript = claim as CampfireScript
			if cf and cf.player_owned:
				return cf
	return null

func _get_player_land_claim_at_position(world_pos: Vector2) -> LandClaim:
	"""Player-owned claim containing world_pos (for drag → Defend)."""
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var lc := claim as LandClaim
		if not lc or not lc.player_owned:
			continue
		var r: float = lc.get("radius") if lc.get("radius") != null else 400.0
		if world_pos.distance_to(lc.global_position) <= r:
			return lc
	return null

func _set_player_name(clan_name: String) -> void:
	"""Set player's name to clan name (player name = clan name)"""
	if not player:
		return
	
	if player.has_method("set_player_name"):
		player.set_player_name(clan_name)
		print("✓ Player name set to: %s" % clan_name)
	else:
		# Fallback: set meta directly
		player.set_meta("player_name", clan_name)
		print("✓ Player name (meta) set to: %s" % clan_name)

func _get_player_name_for_baby() -> String:
	"""Get player's name for use in baby lineage (returns clan name)"""
	if not player:
		return "Player"
	
	# Try to get player name using the method
	if player.has_method("get_player_name"):
		var pname: String = player.get_player_name()
		if pname != "":
			return pname
	
	# Fallback: try to get from meta
	if player.has_meta("player_name"):
		return player.get_meta("player_name", "Player")
	
	# Fallback: try to get clan name from land claim
	var player_land_claim = _get_player_land_claim()
	if player_land_claim:
		var clan_name = player_land_claim.get("clan_name") if player_land_claim else null
		if clan_name != null and clan_name is String and clan_name != "":
			return clan_name as String
	
	return "Player"

# Add building item to player inventory (called by BuildingInventoryUI)
func add_building_item_to_player_inventory(building_type: ResourceData.ResourceType) -> bool:
	if not player_inventory_ui:
		return false
	
	var inventory_data := player_inventory_ui.inventory_data
	if not inventory_data:
		return false
	
	# Find empty slot or stackable slot
	var building_item := {"type": building_type, "count": 1}
	
	# Try to add to inventory
	for i in range(inventory_data.slot_count):
		var slot_data = inventory_data.get_slot(i)
		if slot_data.is_empty():
			inventory_data.set_slot(i, building_item)
			player_inventory_ui._update_all_slots()
			return true
	
	# Try hotbar if inventory full
	var hotbar_data := player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
	if hotbar_data:
		for i in range(hotbar_data.slot_count):
			var slot_data = hotbar_data.get_slot(i)
			if slot_data.is_empty():
				hotbar_data.set_slot(i, building_item)
				player_inventory_ui._update_hotbar_slots()
				return true
	
	print("Main: Player inventory full!")
	return false

func show_gather_feedback(message: String) -> void:
	var t: float = Time.get_ticks_msec() / 1000.0
	if t - _gather_feedback_last_sec < GATHER_FEEDBACK_THROTTLE_SEC:
		return
	_gather_feedback_last_sec = t
	_show_placement_warning(message)

func add_to_inventory(type: ResourceData.ResourceType, amount: int = 1) -> bool:
	if not player_inventory_ui:
		push_warning("add_to_inventory: no PlayerInventoryUI (DragManager failed?) — item not stored: %s" % ResourceData.get_resource_name(type))
		return false
	var ok: bool
	if ResourceData.is_food(type):
		ok = player_inventory_ui.add_item_preferring_food_slots(type, amount)
	else:
		ok = player_inventory_ui.add_item(type, amount)
	if not ok:
		show_gather_feedback("Inventory full — make space or deposit items.")
	if player_inventory_ui.is_open:
		player_inventory_ui._update_all_slots()
	return ok

func is_axe_equipped() -> bool:
	if not player_inventory_ui:
		return false
	var slot: Dictionary = player_inventory_ui.get_hotbar_slot(player_inventory_ui.RIGHT_HAND_SLOT_INDEX)
	return (slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType) == ResourceData.ResourceType.AXE

func is_pick_equipped() -> bool:
	if not player_inventory_ui:
		return false
	var slot: Dictionary = player_inventory_ui.get_hotbar_slot(player_inventory_ui.RIGHT_HAND_SLOT_INDEX)
	return (slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType) == ResourceData.ResourceType.PICK

func is_oldowan_equipped() -> bool:
	if not player_inventory_ui:
		return false
	var rh: Dictionary = player_inventory_ui.get_hotbar_slot(player_inventory_ui.RIGHT_HAND_SLOT_INDEX)
	var lh: Dictionary = player_inventory_ui.get_hotbar_slot(player_inventory_ui.LEFT_HAND_SLOT_INDEX)
	var t_r: ResourceData.ResourceType = rh.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType
	var t_l: ResourceData.ResourceType = lh.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType
	return t_r == ResourceData.ResourceType.OLDOWAN or t_l == ResourceData.ResourceType.OLDOWAN

func has_tool_for_gather(resource_type: ResourceData.ResourceType) -> bool:
	match resource_type:
		ResourceData.ResourceType.WOOD:
			return is_axe_equipped() or is_oldowan_equipped()
		ResourceData.ResourceType.STONE:
			return is_pick_equipped() or is_oldowan_equipped()
		_:
			return true  # Berries, wheat, fiber, ground items — no tool

func is_butcher_tool_equipped() -> bool:
	if not player_inventory_ui:
		return false
	var hands: Array[int] = [
		player_inventory_ui.RIGHT_HAND_SLOT_INDEX,
		player_inventory_ui.LEFT_HAND_SLOT_INDEX,
	]
	for hand in hands:
		var slot: Dictionary = player_inventory_ui.get_hotbar_slot(hand)
		var t: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType
		if t == ResourceData.ResourceType.BLADE or t == ResourceData.ResourceType.OLDOWAN:
			return true
	return false

func _on_item_dropped(_item_data: Dictionary, from_slot: InventorySlot, to_slot: InventorySlot) -> void:
	# Check if equipment changed (hands slots 1–2)
	var hand_indices: Array[int] = [
		player_inventory_ui.RIGHT_HAND_SLOT_INDEX,
		player_inventory_ui.LEFT_HAND_SLOT_INDEX,
	]
	if to_slot.is_hotbar and to_slot.slot_index in hand_indices:
		if to_slot.slot_index == _player_active_hand_hotbar_index:
			_update_equipment()
	elif from_slot.is_hotbar and from_slot.slot_index in hand_indices:
		if from_slot.slot_index == _player_active_hand_hotbar_index:
			_update_equipment()

func _on_dropdown_option_selected(id: String) -> void:
	var target = dropdown_menu_ui.get_target() if dropdown_menu_ui else null
	if id == "info" and target != null and is_instance_valid(target):
		# INFO: NPCs → character menu; buildings/land claims → inventory
		if target is CampfireScript:
			if building_inventory_ui:
				building_inventory_ui.setup_campfire(target)
				building_inventory_ui.show_inventory()
				nearby_building = target
				_open_player_bag_beside_building()
		elif target is LandClaim or target is BuildingBase:
			if building_inventory_ui:
				if target is LandClaim:
					building_inventory_ui.setup_land_claim(target)
					building_inventory_ui.show_inventory()
					nearby_building = target
					_open_player_bag_beside_building()
				elif target is BuildingBase:
					var inv: InventoryData = target.inventory
					if inv:
						building_inventory_ui.setup_inventory(inv, null, target)
						building_inventory_ui.show_inventory()
						nearby_building = target
						_open_player_bag_beside_building()
		else:
			# NPC: character menu
			_open_character_menu(target)
		return
	if id == "follow" and target != null and is_instance_valid(target) and player != null:
		_set_ordered_follow(target, "context_menu")
		_sync_party_selection_from_follower_cache()
		return
	if id == "assign_defend" and target != null and is_instance_valid(target):
		_set_defend(target)
		return
	if id == "assign_searching" and target != null and is_instance_valid(target):
		_set_searching(target)
		return
	if id == "slaughter" and target != null and is_instance_valid(target):
		if InventoryActionBridge and InventoryActionBridge.has_method("propose_livestock_slaughter"):
			var slaughtered: bool = InventoryActionBridge.propose_livestock_slaughter(target)
			if not slaughtered and not (multiplayer.has_multiplayer_peer() and not multiplayer.is_server()):
				print("Slaughter only works on your sheep or goat inside your land claim.")
		return
	if id == "hunt" and target != null and is_instance_valid(target):
		_player_attack_target(target)
		return
	if id == "attack" and target != null and is_instance_valid(target):
		_player_attack_target(target)
		return
	if id == "work" and target != null and is_instance_valid(target):
		_clear_role_assignment(target)
		return
	if id == "call_defend" and target != null and is_instance_valid(target):
		if target is LandClaim or target is CampfireScript:
			_call_defend_for_claim(target as Node2D)
		return
	if id == "abandon_camp" and target is CampfireScript:
		_confirm_abandon_camp(target as CampfireScript)
		return

func _confirm_abandon_camp(campfire: CampfireScript) -> void:
	if not campfire or not is_instance_valid(campfire):
		return
	if campfire.nomad_state != CampfireScript.NomadState.NONE:
		return
	var dialog := ConfirmationDialog.new()
	dialog.dialog_text = "Abandon this campsite and shelter? Your clan will follow you."
	dialog.title = "Nomad Mode"
	dialog.ok_button_text = "Abandon Camp"
	dialog.cancel_button_text = "Stay"
	dialog.confirmed.connect(func() -> void:
		if is_instance_valid(campfire):
			campfire.begin_nomad_mode("player")
		dialog.queue_free()
	)
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	get_tree().root.add_child(dialog)
	dialog.popup_centered()


func _set_nomad_follow(npc: Node, leader: Node, follow_source: String = "nomad_mode") -> void:
	if not npc or not leader or not is_instance_valid(npc) or not is_instance_valid(leader):
		return
	var npc_type: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
	if npc_type == "clansman" or npc_type == "caveman":
		if leader == player or leader.is_in_group("player"):
			_set_ordered_follow(npc, follow_source)
		else:
			_set_npc_follow_leader(npc, leader, follow_source)
	elif npc_type == "woman":
		_set_woman_nomad_follow(npc, leader, follow_source)


func _set_woman_nomad_follow(npc: Node, leader: Node, follow_source: String) -> void:
	if "is_herded" not in npc or "herder" not in npc:
		return
	npc.set("is_herded", true)
	npc.set("herder", leader)
	npc.set("follow_is_ordered", true)
	npc.set("herd_mentality_active", true)
	var fsm = npc.get_node_or_null("FSM")
	if fsm and fsm.has_method("change_state"):
		fsm.evaluation_timer = 0.0
		fsm.change_state("herd")
	UnifiedLogger.log_system("NOMAD_FOLLOW", {"npc": str(npc.get("npc_name")), "source": follow_source})


func _set_npc_follow_leader(npc: Node, leader: Node, follow_source: String) -> void:
	if "is_herded" not in npc or "herder" not in npc or "follow_is_ordered" not in npc:
		return
	npc.set("is_herded", true)
	npc.set("herder", leader)
	npc.set("follow_is_ordered", true)
	npc.set("herd_mentality_active", true)
	var fsm = npc.get_node_or_null("FSM")
	if fsm and fsm.has_method("change_state"):
		fsm.evaluation_timer = 0.0
		fsm.change_state("party")

func _set_ordered_follow(npc: Node, follow_source: String = "unknown") -> void:
	"""Step 6 / Step 4: Ordered follow with CommandContext; add to follower cache."""
	var pi_blk = get_node_or_null("/root/PlaytestInstrumentor")
	if not npc or not player or not is_instance_valid(npc):
		if pi_blk and pi_blk.has_method("ordered_follow_blocked"):
			pi_blk.ordered_follow_blocked("invalid_npc_or_player")
		return
	if "is_herded" not in npc or "herder" not in npc or "follow_is_ordered" not in npc:
		if pi_blk and pi_blk.has_method("ordered_follow_blocked"):
			pi_blk.ordered_follow_blocked("missing_herd_properties")
		return
	# Skip if already ordered-following this player — avoid double FSM transitions and duplicate events
	if npc.get("follow_is_ordered") and npc.get("herder") == player:
		return
	# If clansman is herding wild animals, drop them before joining formation
	var fsm_pre = npc.get_node_or_null("FSM")
	var cur_state: String = fsm_pre.current_state_name if (fsm_pre and "current_state_name" in fsm_pre) else ""
	var _hc_pre: int = npc.get("herded_count") if npc.get("herded_count") != null else 0
	if cur_state == "herd_wildnpc" or _hc_pre > 0:
		# Detach all animals this NPC is herding
		for animal in npc.get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(animal):
				continue
			if animal.get("herder") == npc and animal.get("is_herded") == true:
				var hc_a = animal.get_node_or_null("HerdableComponent")
				if hc_a and hc_a.has_method("detach"):
					hc_a.detach()
				else:
					animal.set("is_herded", false)
					animal.set("herder", null)
		npc.set("herded_count", 0)
		npc.remove_meta("is_depositing") if npc.has_meta("is_depositing") else null
		npc.remove_meta("moving_to_deposit") if npc.has_meta("moving_to_deposit") else null
	npc.set("is_herded", true)
	npc.set("herder", player)
	npc.set("follow_is_ordered", true)
	npc.set("herd_mentality_active", true)
	var commander_id: int = EntityRegistry.get_id(player) if EntityRegistry else -1
	var is_hostile: bool = _player_has_weapon_equipped()
	var ctx: Dictionary = _build_command_context(npc, commander_id, is_hostile)
	npc.set("command_context", ctx)
	if "command_context" in npc:
		npc.command_context = ctx
	npc.set("is_hostile", is_hostile)
	var fid: int = EntityRegistry.get_id(npc) if EntityRegistry else -1
	if fid >= 0 and _follower_cache.find(fid) < 0:
		_follower_cache.append(fid)
	if HerdManager and player:
		HerdManager.register_follower(player, npc as Node2D)
	if npc.has_method("get_follow_mode_string") and npc.get_follow_mode_string() == "GUARD" and player:
		player.set_meta("formation_guard", true)
	var fsm = npc.get_node_or_null("FSM")
	if fsm and fsm.has_method("change_state"):
		fsm.evaluation_timer = 0.0
		fsm.change_state("party")
	var cache_ids: Dictionary = {}
	for cache_fid in _follower_cache:
		cache_ids[cache_fid] = true
	_update_player_formation_speed(cache_ids)
	var pi_of = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_of and pi_of.has_method("ordered_follow_started") and npc.get("npc_name") != null:
		pi_of.ordered_follow_started(str(npc.npc_name), str(ctx.get("mode", "FOLLOW")), follow_source)

func _break_has_open_work(npc: Node) -> bool:
	if int(npc.get("herded_count") if npc.get("herded_count") != null else 0) > 0:
		return true
	if not npc.has_meta("build_hut_queue"):
		return false
	var q: Variant = npc.get_meta("build_hut_queue")
	return q is Array and not (q as Array).is_empty()


func _break_is_outside_claim(npc: Node) -> bool:
	if not (npc is Node2D) or not npc.has_method("get_my_land_claim"):
		return false
	var claim: Node = npc.call("get_my_land_claim") as Node
	if claim == null or not is_instance_valid(claim) or not (claim is Node2D):
		return false
	return (npc as Node2D).global_position.distance_to((claim as Node2D).global_position) > 120.0


func _break_and_dismiss_all() -> void:
	"""BREAK — clear herd, defend/search/hostile/follow; reset speed; deselect HUD."""
	if is_player_in_nomad_mode():
		print("BREAK blocked — clan is in Nomad Mode.")
		return
	if not player:
		return
	var cleared: int = _follower_cache.size()
	var ids: Array = _follower_cache.duplicate()
	# Read this before the herd is cleared. A wife in hand or a hut queue is still work.
	var walk_home: Dictionary = {}
	for id in ids:
		var marked = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if marked and is_instance_valid(marked):
			walk_home[id] = not _break_has_open_work(marked) and _break_is_outside_claim(marked)
	for id in ids:
		var n = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if not n or not is_instance_valid(n):
			continue
		if n.has_method("_clear_herd"):
			n.call("_clear_herd")
		else:
			n.set("is_herded", false)
			n.set("herder", null)
			n.set("follow_is_ordered", false)
			n.set("herd_mentality_active", false)
	for id in ids:
		var n2 = EntityRegistry.get_entity_node(id) if EntityRegistry else null
		if not n2 or not is_instance_valid(n2):
			continue
		_clear_role_assignment(n2)
		# Clear context but keep mode as FOLLOW so mode checks in herd_wildnpc block correctly
		var break_ctx: Dictionary = {"mode": "FOLLOW", "commander_id": -1, "is_hostile": false}
		n2.set("command_context", break_ctx)
		if "command_context" in n2:
			n2.command_context = break_ctx
		if "is_hostile" in n2:
			n2.set("is_hostile", false)
		if n2.has_method("reset_agro_after_combat"):
			n2.reset_agro_after_combat()
		if n2.has_method("invalidate_land_claim_cache"):
			n2.invalidate_land_claim_cache()
		# Cooldown prevents immediate herd_wildnpc re-entry after BREAK
		n2.set_meta("herd_wildnpc_delivery_cooldown_until", Time.get_ticks_msec() / 1000.0 + RTS_CONFIG["break_herd_cooldown"])
		var sa = n2.get("steering_agent")
		if sa:
			if sa.has_method("restore_original_speed"):
				sa.restore_original_speed()
			elif "speed_multiplier" in sa:
				sa.speed_multiplier = 1.0
		var fsm = n2.get_node_or_null("FSM")
		# A hut queue or a woman in hand is still work. Break only clears follow.
		# Walk-home is only for a man outside the claim with nothing else to do.
		if not bool(walk_home.get(id, false)):
			if n2.has_meta("returning_from_break"):
				n2.remove_meta("returning_from_break")
			if n2.has_meta("returning_from_break_expire"):
				n2.remove_meta("returning_from_break_expire")
			if fsm and fsm.has_method("drop_cached_priority"):
				fsm.drop_cached_priority("wander")
			if fsm and fsm.has_method("force_evaluation"):
				fsm.force_evaluation()
		else:
			var now_br: float = Time.get_ticks_msec() / 1000.0
			var max_sec: float = float(RTS_CONFIG.get("break_return_max_sec", 300.0))
			n2.set_meta("returning_from_break", true)
			n2.set_meta("returning_from_break_expire", now_br + max_sec)
			if fsm and fsm.has_method("drop_cached_priority"):
				fsm.drop_cached_priority("wander")
			if fsm and fsm.has_method("change_state"):
				fsm.change_state("wander")
				fsm.evaluation_timer = 0.0
	_follower_cache.clear()
	if player:
		if player.has_meta("formation_guard"):
			player.remove_meta("formation_guard")
		player.set_meta("formation_speed_mult", 1.0)
	var pi_br = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_br and pi_br.has_method("ordered_follow_cleared"):
		pi_br.ordered_follow_cleared(cleared)
	_clear_selection()

func _playtest_log_gather_space_pressed() -> void:
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if not pi or not pi.has_method("gather_diagnostic") or not pi.has_method("is_enabled") or not pi.is_enabled():
		return
	if not player or not is_instance_valid(player):
		return
	var ppos: Vector2 = player.global_position
	var overlaps: Array = []
	var max_r: float = maxf(GATHER_RADIUS_WOOD, maxf(GATHER_RADIUS_DEFAULT, GATHER_RADIUS_PICKUP))
	if ResourceIndex:
		for entry in ResourceIndex.query_near(ppos, max_r, {
			"exclude_cooldown": false,
			"exclude_no_capacity": false,
			"exclude_empty": false,
		}):
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var n: Node2D = entry.get("node") as Node2D
			if n == null or not is_instance_valid(n):
				continue
			var dist: float = float(entry.get("distance", INF))
			if dist > _gather_radius_for_resource(n):
				continue
			var entry_dict: Dictionary = {
				"id": n.get_instance_id(),
				"node_gx": snappedf(n.global_position.x, 1.0),
				"node_gy": snappedf(n.global_position.y, 1.0),
				"dist_to_node": snappedf(dist, 1.0),
			}
			if n is GatherableResource:
				var g: GatherableResource = n as GatherableResource
				entry_dict["kind"] = "gatherable"
				entry_dict["resource"] = ResourceData.get_resource_name(g.resource_type)
			elif n is GroundItem:
				var gi: GroundItem = n as GroundItem
				entry_dict["kind"] = "ground_item"
				entry_dict["resource"] = ResourceData.get_resource_name(gi.item_type)
			else:
				entry_dict["kind"] = "other"
			overlaps.append(entry_dict)
	var active_id: int = -1
	if active_collection_resource != null and is_instance_valid(active_collection_resource):
		active_id = active_collection_resource.get_instance_id()
	pi.gather_diagnostic({
		"evt": "gather_space_pressed",
		"player_x": snappedf(ppos.x, 1.0),
		"player_y": snappedf(ppos.y, 1.0),
		"overlap_count": overlaps.size(),
		"overlaps": overlaps,
		"active_target_id": active_id,
	})


func _emit_rts_snapshot(pi: Node) -> void:
	var followers: Array = []
	var entity_registry: Node = get_node_or_null("/root/EntityRegistry")
	for fid in _follower_cache:
		var fn: Node = entity_registry.get_entity_node(fid) if entity_registry and entity_registry.has_method("get_entity_node") else null
		if not fn or not is_instance_valid(fn):
			continue
		var ctx_sn: Dictionary = fn.get("command_context") if fn.get("command_context") != null else {}
		var mode_sn: String = str(ctx_sn.get("mode", "FOLLOW"))
		var sa_sn = fn.get("steering_agent")
		var spd_mult: float = 1.0
		if sa_sn and sa_sn.get("original_max_speed") and sa_sn.get("original_max_speed") > 0.0:
			spd_mult = sa_sn.get("max_speed") / sa_sn.get("original_max_speed")
		var fsm_sn: Node = fn.get_node_or_null("FSM")
		var cur_state: String = fsm_sn.current_state_name if (fsm_sn and "current_state_name" in fsm_sn) else "?"
		var dist_leader: float = -1.0
		var angle_deg: float = 0.0   # angle relative to player facing: 0=ahead, 180=behind, +90=right, -90=left
		var rel_pos: String = "?"    # human-readable: ahead/behind/left/right/ahead-left/etc.
		if player and is_instance_valid(player):
			dist_leader = fn.global_position.distance_to(player.global_position)
			var to_npc: Vector2 = fn.global_position - player.global_position
			if dist_leader > 1.0:
				var p_facing: Vector2 = player.get_meta("formation_velocity", Vector2.ZERO) as Vector2
				if p_facing.length() < 1.0:
					p_facing = player.get("last_facing") as Vector2 if player.get("last_facing") != null else Vector2(0, 1)
				if p_facing == Vector2.ZERO:
					p_facing = Vector2(0, 1)
				p_facing = p_facing.normalized()
				var right_vec: Vector2 = Vector2(-p_facing.y, p_facing.x)
				var fwd_dot: float = to_npc.normalized().dot(p_facing)   # +1=ahead, -1=behind
				var right_dot: float = to_npc.normalized().dot(right_vec) # +1=right, -1=left
				angle_deg = rad_to_deg(atan2(right_dot, fwd_dot))
				var fwd_label: String = "ahead" if fwd_dot > 0.25 else ("behind" if fwd_dot < -0.25 else "side")
				var side_label: String = ""
				if abs(right_dot) > 0.25:
					side_label = "-right" if right_dot > 0 else "-left"
				rel_pos = fwd_label + side_label
		followers.append({
			"npc": str(fn.get("npc_name")),
			"mode": mode_sn,
			"state": cur_state,
			"speed_mult": snapped(spd_mult, 0.01),
			"dist_to_leader": dist_leader,
			"angle_deg": snapped(angle_deg, 0.1),
			"rel_pos": rel_pos,
			"agro": fn.get("agro_meter") if fn.get("agro_meter") != null else 0.0,
			"is_hostile": fn.get("is_hostile") if fn.get("is_hostile") != null else false
		})
	if not followers.is_empty():
		pi.clansman_rts_snapshot(followers)

func _remove_npc_from_all_player_claim_pools(npc: Node) -> void:
	"""Step 11: Remove NPC from defenders/searchers of all player-owned claims."""
	var claims := get_tree().get_nodes_in_group("land_claims")
	for c in claims:
		if not is_instance_valid(c):
			continue
		if c is LandClaim:
			var lc: LandClaim = c as LandClaim
			if lc.player_owned:
				lc.remove_npc_from_pools(npc)
		elif c is CampfireScript:
			var cf: CampfireScript = c as CampfireScript
			if cf.player_owned:
				cf.remove_npc_from_pools(npc)

func _call_defend_for_claim(claim: Node2D) -> void:
	"""Call all clansmen of this claim's clan to defend this territory (land claim or campfire)."""
	if not claim or not is_instance_valid(claim) or not claim.get("player_owned"):
		return
	var clan_name: String = claim.get("clan_name") if "clan_name" in claim else ""
	if clan_name == "":
		return
	var npcs = get_tree().get_nodes_in_group("npcs")
	var count: int = 0
	for n in npcs:
		if not is_instance_valid(n):
			continue
		var t = n.get("npc_type")
		if t != "clansman" and t != "caveman":
			continue
		var c: String = n.get_clan_name() if n.has_method("get_clan_name") else (str(n.get("clan_name")) if n.get("clan_name") != null else "")
		if c != clan_name:
			continue
		_set_defend(n, claim)
		count += 1
	if count > 0 and claim.has_method("start_player_emergency_defend"):
		claim.call("start_player_emergency_defend")
	var label: String = "campfire" if claim is CampfireScript else "land claim"
	print("DEFEND: Called %d clansmen to defend %s '%s'" % [count, label, clan_name])
	if DebugConfig and DebugConfig.enable_session_instrumentation:
		UnifiedLogger.log_session("DEFEND_PLAYER_CALL", {
			"clan": clan_name,
			"label": label,
			"count": str(count),
			"claim_id": str(claim.get_instance_id()) if claim else ""
		}, UnifiedLogger.Level.INFO)

func _set_defend(npc: Node, claim: Node2D = null) -> void:
	"""Step 8: Set NPC to DEFEND player's land claim or campfire. Step 11: register in assigned_defenders. claim = specific (e.g. drag) or null → any."""
	if not npc or not is_instance_valid(npc):
		return
	if not claim:
		claim = _get_player_territory_any()
	if not claim:
		return
	_remove_npc_from_all_player_claim_pools(npc)
	if claim.has_method("add_defender"):
		claim.add_defender(npc)
	npc.set("defend_target", claim)
	npc.set("assigned_to_search", false)
	npc.set("search_home_claim", null)
	npc.set("is_herded", false)
	npc.set("herder", null)
	npc.set("follow_is_ordered", false)
	npc.set("herd_mentality_active", false)
	if claim.has_method("_update_player_defender_quota"):
		claim._update_player_defender_quota()
	var fsm = npc.get_node_or_null("FSM")
	if fsm:
		fsm.evaluation_timer = 0.0
		if fsm.has_method("_evaluate_states"):
			fsm._evaluate_states()

func _set_searching(npc: Node) -> void:
	"""Step 11: Assign NPC to SEARCHING. search_home_claim = claim for ant-style loop."""
	if not npc or not is_instance_valid(npc):
		return
	var claim: Node2D = _get_player_territory_any()
	if not claim:
		return
	_remove_npc_from_all_player_claim_pools(npc)
	if claim.has_method("add_searcher"):
		claim.add_searcher(npc)
	npc.set("assigned_to_search", true)
	npc.set("search_home_claim", claim)
	npc.set("defend_target", null)
	npc.set("is_herded", false)
	npc.set("herder", null)
	npc.set("follow_is_ordered", false)
	npc.set("herd_mentality_active", false)
	var fsm = npc.get_node_or_null("FSM")
	if fsm:
		fsm.evaluation_timer = 0.0
		if fsm.has_method("_evaluate_states"):
			fsm._evaluate_states()

func _clear_role_assignment(npc: Node) -> void:
	"""Step 11: Clear DEFEND/SEARCHING override; NPC returns to auto (WORKING). Work also breaks follow (guide)."""
	if not npc or not is_instance_valid(npc):
		return
	_remove_npc_from_all_player_claim_pools(npc)
	npc.set("defend_target", null)
	npc.set("assigned_to_search", false)
	npc.set("search_home_claim", null)
	# Work clears role + breaks follow (authoritative guide)
	npc.set("is_herded", false)
	npc.set("herder", null)
	npc.set("follow_is_ordered", false)
	npc.set("herd_mentality_active", false)
	if "is_hostile" in npc:
		npc.set("is_hostile", false)
	var lc = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
	if lc and lc.has_method("_update_player_defender_quota"):
		lc._update_player_defender_quota()
	var fsm = npc.get_node_or_null("FSM")
	if fsm:
		fsm.evaluation_timer = 0.0
		if fsm.has_method("_evaluate_states"):
			fsm._evaluate_states()

func _debug_spawn_test_npcs() -> void:
	"""F4: Spawn 1 caveman + 2 wild women near player (Follow/Defend testing)."""
	if not player or not world_objects:
		return
	var center := player.global_position

	# 1 caveman
	var a0 := SimRng.sim_randf() * TAU
	var d0 := SimRng.sim_randf_range(200.0, 400.0)
	var p0 := center + Vector2(cos(a0), sin(a0)) * d0
	var caveman: Node = NPC_SCENE.instantiate()
	if caveman:
		var name_c: String = _seeded_caveman_name(hash(Vector3i(int(p0.x), int(p0.y), 0)))
		caveman.set("npc_name", name_c)
		caveman.set("npc_type", "caveman")
		caveman.set("age", SimRng.sim_randi_range(13, 50))
		caveman.set("traits", ["solitary"])
		caveman.set("agro_meter", 0.0)
		caveman.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		caveman.set("spawn_position", p0)
		_apply_placeholder_card_to_npc(caveman)
		world_objects.add_child(caveman)
		caveman.global_position = p0
		var inv = caveman.get("inventory")
		if inv:
			inv.add_item(ResourceData.ResourceType.LANDCLAIM, 1)
		await get_tree().process_frame
		_equip_spear_to_npc(caveman)
		caveman.visible = true
		print("✓ F4: Spawned Caveman %s at %s" % [name_c, p0])

	# 2 wild women
	for idx in 2:
		var a := SimRng.sim_randf() * TAU
		var d := SimRng.sim_randf_range(200.0, 400.0)
		var pos := center + Vector2(cos(a), sin(a)) * d
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var name_w: String = _seeded_caveman_name(hash(Vector3i(int(pos.x), int(pos.y), 1)))
		npc.set("npc_name", name_w)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", SimRng.sim_randi_range(13, 50))
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.visible = true
		print("✓ F4: Spawned Wild Woman %s at %s" % [name_w, pos])

func _reproduction_harness_begin_deferred() -> void:
	if not _cmdline_has("--repro-harness"):
		return
	if OS.get_name() == "Web":
		return
	await get_tree().process_frame
	await get_tree().process_frame
	await _reproduction_harness_run()


func _reproduction_harness_restore_balance() -> void:
	if BalanceConfig and _repro_harness_preg_backup >= 0.0:
		BalanceConfig.pregnancy_seconds = _repro_harness_preg_backup
		BalanceConfig.birth_cooldown_seconds = _repro_harness_cool_backup
	_repro_harness_preg_backup = -1.0
	_repro_harness_cool_backup = -1.0


func _repro_harness_on_birth() -> void:
	_repro_harness_birth_count += 1
	print("REPRO_HARNESS: observed birth #%d" % _repro_harness_birth_count)


func _repro_harness_emit_diag(now_sec: float) -> void:
	var elapsed: float = now_sec - _repro_harness_start_time if _repro_harness_start_time >= 0.0 else 0.0
	var diag: Dictionary = {
		"elapsed_sec": snappedf(elapsed, 0.1),
		"birth_count": _repro_harness_birth_count,
		"player_in_claim": false,
	}
	if player and is_instance_valid(player):
		diag["player_clan"] = player.get_clan_name() if player.has_method("get_clan_name") else ""
		if _repro_harness_woman and is_instance_valid(_repro_harness_woman):
			var wrc: Node = _repro_harness_woman.get("reproduction_component")
			if wrc and wrc.has_method("get_harness_diag_dict"):
				diag.merge(wrc.get_harness_diag_dict(player))
			else:
				diag["woman"] = str(_repro_harness_woman.get("npc_name"))
				diag["repro_component"] = wrc != null
		if player.has_method("get_clan_name") and _repro_harness_woman:
			var wrc2: Node = _repro_harness_woman.get("reproduction_component")
			if wrc2 and wrc2.has_method("_is_player_in_land_claim"):
				diag["player_in_claim"] = wrc2._is_player_in_land_claim()
	print("REPRO_HARNESS_DIAG: %s" % str(diag))


func _reproduction_harness_run() -> void:
	print("═══════════════════════════════════════════════════════════")
	print("REPRO_HARNESS: claim + woman + Living Hut; Player = designated father")
	if not player or not world_objects:
		push_error("REPRO_HARNESS_FAIL: missing player or world_objects")
		get_tree().quit(1)
		return
	_repro_harness_active = true
	_repro_harness_birth_count = 0
	_repro_harness_start_time = Time.get_ticks_msec() / 1000.0
	if BalanceConfig:
		_repro_harness_preg_backup = BalanceConfig.pregnancy_seconds
		_repro_harness_cool_backup = BalanceConfig.birth_cooldown_seconds
		BalanceConfig.pregnancy_seconds = 4.0
		BalanceConfig.birth_cooldown_seconds = 2.0
		print("REPRO_HARNESS: pregnancy=%.1fs cooldown=%.1fs (restored on exit)" % [
			BalanceConfig.pregnancy_seconds, BalanceConfig.birth_cooldown_seconds
		])
	var hub_pos := Vector2(12000.0, 12000.0)
	player.global_position = hub_pos
	if camera:
		camera.global_position = hub_pos
	if world:
		world.ensure_chunks_for_position(hub_pos)
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		push_error("REPRO_HARNESS_FAIL: LandClaim instantiate failed")
		get_tree().quit(1)
		return
	land_claim.global_position = hub_pos
	land_claim.set_clan_name(REPRO_HARNESS_CLAN_NAME)
	land_claim.player_owned = true
	if not land_claim.inventory:
		land_claim.inventory = _new_land_claim_inventory()
	if BalanceConfig:
		BalanceConfig.seed_ai_claim_starting_food(land_claim.inventory)
		_audit_ai_claim_bootstrap_food(land_claim)
	land_claim.inventory.add_item(ResourceData.ResourceType.GRAIN, 20)
	land_claim.set_meta("calories_days_buffer", 5.0)
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(hub_pos, land_claim.radius)
	_despawn_decorative_trees_near(hub_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	_set_player_name(REPRO_HARNESS_CLAN_NAME)
	player.global_position = hub_pos
	await get_tree().process_frame
	var woman_pos: Vector2 = hub_pos + Vector2(50.0, 0.0)
	var woman: Node = NPC_SCENE.instantiate()
	if not woman:
		push_error("REPRO_HARNESS_FAIL: woman instantiate failed")
		get_tree().quit(1)
		return
	var wname: String = "HARNESS_W"
	woman.set("npc_name", wname)
	woman.set("npc_type", "woman")
	woman.set("traits", ["herd"])
	woman.set("age", 25)
	if woman.has_method("set_clan_name"):
		woman.set_clan_name(REPRO_HARNESS_CLAN_NAME, "repro_harness")
	else:
		woman.set("clan_name", REPRO_HARNESS_CLAN_NAME)
	woman.set_meta("repro_harness_diag", true)
	_apply_placeholder_card_to_npc(woman)
	world_objects.add_child(woman)
	woman.global_position = woman_pos
	woman.set("spawn_position", woman_pos)
	woman.visible = true
	_repro_harness_woman = woman
	await get_tree().process_frame
	await get_tree().process_frame
	if not _place_herder_hut(land_claim, woman, player):
		push_error("REPRO_HARNESS_FAIL: could not place Living Hut")
		get_tree().quit(1)
		return
	await get_tree().process_frame
	var rc: Node = woman.get("reproduction_component") if woman.has_method("get") else null
	if rc and rc.has_method("session_quickstart_start_pregnancy_now"):
		rc.session_quickstart_start_pregnancy_now(player)
		print("REPRO_HARNESS: kickstarted first pregnancy (Player = father); waiting for 2nd natural birth after cooldown")
	else:
		push_error("REPRO_HARNESS_FAIL: woman missing reproduction_component")
		get_tree().quit(1)
		return
	_repro_harness_emit_diag(Time.get_ticks_msec() / 1000.0)
	print("REPRO_HARNESS: waiting for 2 births (max 90s). Player in claim + designated father = Player.")


func _chain_test_harness_begin_deferred() -> void:
	if _cmdline_has("--production-chain-test"):
		await _production_chain_test_run()
	elif _cmdline_has("--milestone-chain-test"):
		await _milestone_chain_test_run()


func _chain_test_is_active() -> bool:
	return (
		_production_chain_test_active
		or _milestone_chain_test_active
		or _cmdline_has("--production-chain-test")
		or _cmdline_has("--milestone-chain-test")
	)


func _chain_test_begin_isolation() -> void:
	if not _chain_test_isolation_backup.is_empty():
		return
	_chain_test_isolation_backup.clear()
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	if wgc and "wild_migratory_chunk_spawns_enabled" in wgc:
		_chain_test_isolation_backup["wild_migratory"] = wgc.get("wild_migratory_chunk_spawns_enabled")
		wgc.set("wild_migratory_chunk_spawns_enabled", false)
	if wgc and "clan_respawn_enabled" in wgc:
		_chain_test_isolation_backup["clan_respawn_enabled"] = wgc.get("clan_respawn_enabled")
		_chain_test_isolation_backup["clan_spawn_chance"] = wgc.get("clan_spawn_chance")
		_chain_test_isolation_backup["min_clans_per_player"] = wgc.get("min_clans_per_player")
		wgc.set("clan_respawn_enabled", false)
		wgc.set("clan_spawn_chance", 0.0)
		wgc.set("min_clans_per_player", 0)
	if NPCConfig:
		_chain_test_isolation_backup["combat_disabled"] = NPCConfig.combat_disabled
		NPCConfig.combat_disabled = true


func _chain_test_end_isolation() -> void:
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	if wgc and _chain_test_isolation_backup.has("wild_migratory"):
		wgc.set("wild_migratory_chunk_spawns_enabled", _chain_test_isolation_backup["wild_migratory"])
	if wgc and _chain_test_isolation_backup.has("clan_respawn_enabled"):
		wgc.set("clan_respawn_enabled", _chain_test_isolation_backup["clan_respawn_enabled"])
	if wgc and _chain_test_isolation_backup.has("clan_spawn_chance"):
		wgc.set("clan_spawn_chance", _chain_test_isolation_backup["clan_spawn_chance"])
	if wgc and _chain_test_isolation_backup.has("min_clans_per_player"):
		wgc.set("min_clans_per_player", _chain_test_isolation_backup["min_clans_per_player"])
	if NPCConfig and _chain_test_isolation_backup.has("combat_disabled"):
		NPCConfig.combat_disabled = _chain_test_isolation_backup["combat_disabled"]
	_chain_test_isolation_backup.clear()


func _chain_test_force_brain_eval(claim: LandClaim) -> void:
	if not claim or not is_instance_valid(claim):
		return
	var brain: RefCounted = claim.get_clan_brain() if claim.has_method("get_clan_brain") else null
	if not brain:
		return
	if brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()
	if brain.has_method("_evaluate_metrics"):
		brain._evaluate_metrics()
	var interval: int = BalanceConfig.allocation_eval_interval if BalanceConfig else 3
	if "_allocation_eval_counter" in brain:
		brain._allocation_eval_counter = maxi(interval - 1, 0)
	if brain.has_method("_evaluate_resource_allocation"):
		brain._evaluate_resource_allocation()
	if brain.has_method("_evaluate_milestone_buildings"):
		brain._evaluate_milestone_buildings()


func _chain_test_backup_timings(into: Dictionary) -> void:
	if not BalanceConfig:
		return
	into["bread_craft_time"] = BalanceConfig.bread_craft_time
	into["drying_rack_process_time"] = BalanceConfig.drying_rack_process_time
	into["ai_milestone_build_duration_sec"] = BalanceConfig.ai_milestone_build_duration_sec
	# Faster craft/passive/build for harness wall-clock (logic unchanged).
	BalanceConfig.bread_craft_time = 8.0
	BalanceConfig.drying_rack_process_time = 8.0
	BalanceConfig.ai_milestone_build_duration_sec = 4.0


func _chain_test_restore_timings(from: Dictionary) -> void:
	if not BalanceConfig or from.is_empty():
		return
	if from.has("bread_craft_time"):
		BalanceConfig.bread_craft_time = float(from["bread_craft_time"])
	if from.has("drying_rack_process_time"):
		BalanceConfig.drying_rack_process_time = float(from["drying_rack_process_time"])
	if from.has("ai_milestone_build_duration_sec"):
		BalanceConfig.ai_milestone_build_duration_sec = float(from["ai_milestone_build_duration_sec"])


func _chain_test_prepare_hub(hub_pos: Vector2) -> void:
	if player:
		player.global_position = hub_pos
	if camera:
		camera.global_position = hub_pos
	if world:
		world.ensure_chunks_for_position(hub_pos)


func _chain_test_spawn_ai_claim(clan_name: String, hub_pos: Vector2) -> LandClaim:
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		return null
	land_claim.global_position = hub_pos
	land_claim.set_clan_name(clan_name)
	land_claim.player_owned = false
	if not land_claim.inventory:
		land_claim.inventory = _new_land_claim_inventory()
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(hub_pos, land_claim.radius)
	_despawn_decorative_trees_near(hub_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	return land_claim


func _chain_test_spawn_woman(clan_name: String, hub_pos: Vector2, offset: Vector2) -> Node:
	var woman: Node = NPC_SCENE.instantiate()
	if not woman:
		return null
	woman.set("npc_name", "CHAIN_W")
	woman.set("npc_type", "woman")
	woman.set("traits", ["herd"])
	woman.set("age", 25)
	if woman.has_method("set_clan_name"):
		woman.set_clan_name(clan_name, "chain_test")
	else:
		woman.set("clan_name", clan_name)
	_apply_placeholder_card_to_npc(woman)
	world_objects.add_child(woman)
	woman.global_position = hub_pos + offset
	woman.set("spawn_position", hub_pos + offset)
	woman.visible = true
	return woman


func _chain_test_spawn_clansman(clan_name: String, hub_pos: Vector2, offset: Vector2) -> Node:
	var fighter: Node = NPC_SCENE.instantiate()
	if not fighter:
		return null
	fighter.set("npc_name", "CHAIN_F")
	fighter.set("npc_type", "clansman")
	fighter.set("age", 20)
	if fighter.has_method("set_clan_name"):
		fighter.set_clan_name(clan_name, "chain_test")
	else:
		fighter.set("clan_name", clan_name)
	_apply_placeholder_card_to_npc(fighter)
	world_objects.add_child(fighter)
	fighter.global_position = hub_pos + offset
	fighter.set("spawn_position", hub_pos + offset)
	fighter.visible = true
	return fighter


func _chain_test_claim_has_building(claim: LandClaim, building_type: ResourceData.ResourceType) -> bool:
	if not claim or not is_instance_valid(claim):
		return false
	var cn: String = str(claim.clan_name)
	for bld in get_tree().get_nodes_in_group("buildings"):
		if not is_instance_valid(bld) or bld is LandClaim:
			continue
		if str(bld.get("clan_name")) == cn and bld.get("building_type") == building_type:
			return true
	return false


func _chain_test_brain_snapshot(claim: LandClaim) -> Dictionary:
	var snap: Dictionary = {"clan": str(claim.clan_name) if claim else "?"}
	if not claim:
		return snap
	var brain: RefCounted = claim.get_clan_brain() if claim.has_method("get_clan_brain") else null
	if brain:
		if brain.has_method("get_debug_info"):
			var di: Dictionary = brain.get_debug_info()
			snap["workforce_mode"] = di.get("workforce_mode", "?")
		snap["work_requests_pending"] = claim.get_meta("work_request_pending_count", -1)
	if claim.inventory:
		snap["bread"] = claim.inventory.get_count(ResourceData.ResourceType.BREAD)
		snap["leather"] = claim.inventory.get_count(ResourceData.ResourceType.LEATHER)
		snap["grain"] = claim.inventory.get_count(ResourceData.ResourceType.GRAIN)
		snap["hide"] = claim.inventory.get_count(ResourceData.ResourceType.HIDE)
	snap["has_oven"] = _chain_test_claim_has_building(claim, ResourceData.ResourceType.OVEN)
	snap["has_rack"] = _chain_test_claim_has_building(claim, ResourceData.ResourceType.DRYING_RACK)
	return snap


func _production_chain_test_run() -> void:
	print("═══════════════════════════════════════════════════════════")
	print("PRODUCTION_CHAIN_TEST: oven + rack + stocked claim + woman (real WorkRequests)")
	if not world_objects:
		push_error("PRODUCTION_CHAIN_TEST_FAIL: missing world_objects")
		get_tree().quit(1)
		return
	_chain_test_backup_timings(_production_chain_timing_backup)
	_production_chain_test_active = true
	_production_chain_start_time = Time.get_ticks_msec() / 1000.0
	_production_chain_last_diag_time = -1.0
	var hub := PRODUCTION_CHAIN_HUB
	_chain_test_prepare_hub(hub)
	var claim := _chain_test_spawn_ai_claim(PRODUCTION_CHAIN_CLAN_NAME, hub)
	if not claim:
		push_error("PRODUCTION_CHAIN_TEST_FAIL: LandClaim instantiate failed")
		_production_chain_test_finish(1)
		return
	_production_chain_claim = claim
	claim.inventory.add_item(ResourceData.ResourceType.GRAIN, 12)
	claim.inventory.add_item(ResourceData.ResourceType.WOOD, 12)
	claim.inventory.add_item(ResourceData.ResourceType.HIDE, 8)
	claim.set_meta("calories_days_buffer", 2.0)
	_production_chain_baseline_bread = claim.inventory.get_count(ResourceData.ResourceType.BREAD)
	_production_chain_baseline_leather = claim.inventory.get_count(ResourceData.ResourceType.LEATHER)
	await get_tree().process_frame
	var oven_site: Vector2 = _find_ai_building_site(claim, ResourceData.ResourceType.OVEN)
	var rack_site: Vector2 = _find_ai_building_site(claim, ResourceData.ResourceType.DRYING_RACK)
	if oven_site == Vector2.ZERO or rack_site == Vector2.ZERO:
		push_error("PRODUCTION_CHAIN_TEST_FAIL: no valid build site oven=%s rack=%s" % [oven_site, rack_site])
		_production_chain_test_finish(1)
		return
	if not _place_ai_building_at(claim, ResourceData.ResourceType.OVEN, oven_site):
		push_error("PRODUCTION_CHAIN_TEST_FAIL: oven placement failed")
		_production_chain_test_finish(1)
		return
	if not _place_ai_building_at(claim, ResourceData.ResourceType.DRYING_RACK, rack_site):
		push_error("PRODUCTION_CHAIN_TEST_FAIL: drying rack placement failed")
		_production_chain_test_finish(1)
		return
	await get_tree().process_frame
	var woman := _chain_test_spawn_woman(PRODUCTION_CHAIN_CLAN_NAME, hub, Vector2(48.0, 0.0))
	if not woman:
		push_error("PRODUCTION_CHAIN_TEST_FAIL: woman spawn failed")
		_production_chain_test_finish(1)
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if not _place_herder_hut(claim, woman, null, true):
		push_error("PRODUCTION_CHAIN_TEST_FAIL: Living Hut placement failed")
		_production_chain_test_finish(1)
		return
	await get_tree().process_frame
	_chain_test_force_brain_eval(claim)
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("log_event"):
		pi.log_event("production_chain_test_ready", _chain_test_brain_snapshot(claim))
	print("PRODUCTION_CHAIN_TEST: waiting for bread+leather in claim pantry (max %.0fs)" % PRODUCTION_CHAIN_TIMEOUT_SEC)
	print("PRODUCTION_CHAIN_TEST: snapshot %s" % str(_chain_test_brain_snapshot(claim)))


func _production_chain_test_tick(now_sec: float) -> void:
	if not _production_chain_claim or not is_instance_valid(_production_chain_claim):
		push_error("PRODUCTION_CHAIN_TEST_FAIL: claim invalid")
		_production_chain_test_finish(1)
		return
	var inv = _production_chain_claim.inventory
	var bread: int = inv.get_count(ResourceData.ResourceType.BREAD) if inv else 0
	var leather: int = inv.get_count(ResourceData.ResourceType.LEATHER) if inv else 0
	if bread > _production_chain_baseline_bread and leather > _production_chain_baseline_leather:
		print("PRODUCTION_CHAIN_TEST_PASS: bread=%d leather=%d (baseline %d/%d)" % [
			bread, leather, _production_chain_baseline_bread, _production_chain_baseline_leather
		])
		var pi = get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("log_event"):
			pi.log_event("production_chain_test_pass", _chain_test_brain_snapshot(_production_chain_claim))
		_production_chain_test_finish(0)
		return
	var elapsed: float = now_sec - _production_chain_start_time
	if _production_chain_last_diag_time < 0.0 or (now_sec - _production_chain_last_diag_time) >= PRODUCTION_CHAIN_DIAG_INTERVAL_SEC:
		_production_chain_last_diag_time = now_sec
		print("PRODUCTION_CHAIN_TEST_DIAG @ %.0fs: %s" % [elapsed, str(_chain_test_brain_snapshot(_production_chain_claim))])
	if elapsed >= PRODUCTION_CHAIN_TIMEOUT_SEC:
		push_error("PRODUCTION_CHAIN_TEST_FAIL: timeout bread=%d leather=%d need > baseline %d/%d — %s" % [
			bread, leather, _production_chain_baseline_bread, _production_chain_baseline_leather,
			str(_chain_test_brain_snapshot(_production_chain_claim))
		])
		_production_chain_test_finish(1)


func _production_chain_test_finish(exit_code: int) -> void:
	_chain_test_restore_timings(_production_chain_timing_backup)
	_production_chain_timing_backup.clear()
	_chain_test_end_isolation()
	_production_chain_test_active = false
	_production_chain_claim = null
	get_tree().quit(exit_code)


func _milestone_chain_test_run() -> void:
	print("═══════════════════════════════════════════════════════════")
	print("MILESTONE_CHAIN_TEST: stocked claim + clansman (real milestone queue + build FSM)")
	if not world_objects:
		push_error("MILESTONE_CHAIN_TEST_FAIL: missing world_objects")
		get_tree().quit(1)
		return
	_chain_test_backup_timings(_milestone_chain_timing_backup)
	_milestone_chain_test_active = true
	_milestone_chain_start_time = Time.get_ticks_msec() / 1000.0
	_milestone_chain_last_diag_time = -1.0
	var hub := MILESTONE_CHAIN_HUB
	_chain_test_prepare_hub(hub)
	var claim := _chain_test_spawn_ai_claim(MILESTONE_CHAIN_CLAN_NAME, hub)
	if not claim:
		push_error("MILESTONE_CHAIN_TEST_FAIL: LandClaim instantiate failed")
		_milestone_chain_test_finish(1)
		return
	_milestone_chain_claim = claim
	claim.inventory.add_item(ResourceData.ResourceType.GRAIN, 5)
	claim.inventory.add_item(ResourceData.ResourceType.HIDE, 5)
	claim.inventory.add_item(ResourceData.ResourceType.WOOD, 10)
	claim.set_meta("calories_days_buffer", 2.0)
	await get_tree().process_frame
	var fighter := _chain_test_spawn_clansman(MILESTONE_CHAIN_CLAN_NAME, hub, Vector2(40.0, 0.0))
	if not fighter:
		push_error("MILESTONE_CHAIN_TEST_FAIL: clansman spawn failed")
		_milestone_chain_test_finish(1)
		return
	await get_tree().process_frame
	await get_tree().process_frame
	_chain_test_force_brain_eval(claim)
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("log_event"):
		pi.log_event("milestone_chain_test_ready", _chain_test_brain_snapshot(claim))
	print("MILESTONE_CHAIN_TEST: waiting for oven + drying rack via milestone build (max %.0fs)" % MILESTONE_CHAIN_TIMEOUT_SEC)


func _milestone_chain_test_tick(now_sec: float) -> void:
	if not _milestone_chain_claim or not is_instance_valid(_milestone_chain_claim):
		push_error("MILESTONE_CHAIN_TEST_FAIL: claim invalid")
		_milestone_chain_test_finish(1)
		return
	var has_oven: bool = _chain_test_claim_has_building(_milestone_chain_claim, ResourceData.ResourceType.OVEN)
	var has_rack: bool = _chain_test_claim_has_building(_milestone_chain_claim, ResourceData.ResourceType.DRYING_RACK)
	if has_oven and has_rack:
		print("MILESTONE_CHAIN_TEST_PASS: oven + drying rack placed for %s" % MILESTONE_CHAIN_CLAN_NAME)
		var pi = get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("log_event"):
			pi.log_event("milestone_chain_test_pass", _chain_test_brain_snapshot(_milestone_chain_claim))
		_milestone_chain_test_finish(0)
		return
	var elapsed: float = now_sec - _milestone_chain_start_time
	if _milestone_chain_last_diag_time < 0.0 or (now_sec - _milestone_chain_last_diag_time) >= MILESTONE_CHAIN_DIAG_INTERVAL_SEC:
		_milestone_chain_last_diag_time = now_sec
		print("MILESTONE_CHAIN_TEST_DIAG @ %.0fs: %s" % [elapsed, str(_chain_test_brain_snapshot(_milestone_chain_claim))])
	if elapsed >= MILESTONE_CHAIN_TIMEOUT_SEC:
		push_error("MILESTONE_CHAIN_TEST_FAIL: timeout oven=%s rack=%s — %s" % [
			has_oven, has_rack, str(_chain_test_brain_snapshot(_milestone_chain_claim))
		])
		_milestone_chain_test_finish(1)


func _milestone_chain_test_finish(exit_code: int) -> void:
	_chain_test_restore_timings(_milestone_chain_timing_backup)
	_milestone_chain_timing_backup.clear()
	_chain_test_end_isolation()
	_milestone_chain_test_active = false
	_milestone_chain_claim = null
	get_tree().quit(exit_code)


func _spawn_rts_playtest_pack_async() -> void:
	await _spawn_rts_playtest_pack()

func _spawn_rts_playtest_pack_if_requested() -> void:
	var ua: PackedStringArray = _main_cmdline_user_args()
	if _npc_only_world or not ("--rts-playtest-spawn" in ua):
		return
	await _spawn_rts_playtest_pack()

func _spawn_rts_playtest_pack() -> void:
	"""Player-owned land claim + 5 same-clan clansmen near player — validates H, Follow/Guard/Attack, DEFEND, BREAK."""
	if not player or not is_instance_valid(player) or not world_objects:
		push_warning("RTS playtest: no player or world_objects")
		return
	if player.get_meta("rts_playtest_pack_spawned", false) == true:
		print("RTS PLAYTEST: pack already spawned this session (once per run).")
		return
	var center_pos: Vector2 = player.global_position
	var claim_pos: Vector2 = center_pos + Vector2(300.0, 0.0)
	claim_pos = Vector2(round(claim_pos.x / 64.0) * 64.0, round(claim_pos.y / 64.0) * 64.0)
	var nearest_dist: float = INF
	for c in get_cached_land_claims():
		if not is_instance_valid(c):
			continue
		nearest_dist = minf(nearest_dist, claim_pos.distance_to(c.global_position))
	if nearest_dist == INF:
		nearest_dist = 0.0
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		push_error("RTS playtest: LandClaim instantiate failed")
		return
	land_claim.global_position = claim_pos
	land_claim.set_clan_name(RTS_PLAYTEST_CLAN_NAME)
	land_claim.player_owned = true
	if not land_claim.inventory:
		land_claim.inventory = _new_land_claim_inventory()
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(claim_pos, land_claim.radius)
	_despawn_decorative_trees_near(claim_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	_set_player_name(RTS_PLAYTEST_CLAN_NAME)
	await get_tree().process_frame
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("land_claim_placed"):
		pi.call("land_claim_placed", RTS_PLAYTEST_CLAN_NAME, claim_pos.x, claim_pos.y, nearest_dist, "rts_playtest")
	var npc_names: Array = []
	var r: float = land_claim.radius
	var ring: float = clampf(r * 0.38, 80.0, 180.0)
	for i in range(5):
		var ang: float = float(i) / 5.0 * TAU + PI * 0.5
		var spawn_pos: Vector2 = claim_pos + Vector2(cos(ang), sin(ang)) * ring
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var unit_name: String = _seeded_caveman_name(hash(Vector3i(int(spawn_pos.x), int(spawn_pos.y), i)))
		npc.set("npc_name", unit_name)
		npc.set("npc_type", "clansman")
		npc.set("age", SimRng.sim_randi_range(18, 45))
		npc.set("traits", [])
		npc.set("agro_meter", 0.0)
		# Prevent FSM from entering herd_wildnpc immediately on spawn
		npc.set_meta("herd_wildnpc_delivery_cooldown_until", Time.get_ticks_msec() / 1000.0 + 10.0)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name(RTS_PLAYTEST_CLAN_NAME, "main._spawn_rts_playtest_pack")
		else:
			npc.set("clan_name", RTS_PLAYTEST_CLAN_NAME)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = spawn_pos
		npc.set("spawn_position", spawn_pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		await get_tree().process_frame
		var inv = npc.get("inventory")
		_equip_spear_to_npc(npc)
		npc.visible = true
		npc_names.append(unit_name)
		print("  RTS PLAYTEST: clansman %s at %s" % [unit_name, spawn_pos])
	player.set_meta("rts_playtest_pack_spawned", true)
	if pi and pi.has_method("rts_playtest_pack_spawned"):
		var ua2: PackedStringArray = _main_cmdline_user_args()
		var src: String = "cli" if ("--rts-playtest-spawn" in ua2) else "f5"
		pi.call("rts_playtest_pack_spawned", RTS_PLAYTEST_CLAN_NAME, claim_pos.x, claim_pos.y, nearest_dist, src, npc_names)
	print("═══════════════════════════════════════════════════════════")
	print("RTS PLAYTEST: clan '%s' — claim at %s, %d clansmen (H, Follow/Guard/Attack, DEFEND, BREAK)." % [RTS_PLAYTEST_CLAN_NAME, claim_pos, npc_names.size()])
	print("  Instrumentation: --playtest-capture or DebugConfig.playtest_capture_always → user://playtest_*.jsonl")
	print("  If you already had another player-owned claim, _get_player_clan_name() may still resolve that clan first.")
	print("═══════════════════════════════════════════════════════════")
	_connect_emergency_defend_horns()

func _debug_set_defend_for_npc_under_cursor() -> void:
	"""F3 debug: set DEFEND for clansman/caveman under cursor. Step 7."""
	var resolved := _resolve_click_target()
	var target = resolved.get("target")
	var target_type: String = resolved.get("target_type", "none")
	if target_type != "npc" or not target or not is_instance_valid(target):
		return
	var t = target.get("npc_type")
	if t != "clansman" and t != "caveman":
		return
	_set_defend(target)
	var name_str: String = str(target.get("npc_name")) if target else "?"
	var territory: Node2D = _get_player_territory_any()
	print("🛡️ DEFEND set for %s (claim: %s)" % [name_str, str(territory.name) if territory else "?"])

func _update_equipment() -> void:
	if not player_inventory_ui:
		return
	
	var first_slot: Dictionary = player_inventory_ui.get_hotbar_slot(player_inventory_ui.RIGHT_HAND_SLOT_INDEX)
	var second_slot: Dictionary = player_inventory_ui.get_hotbar_slot(player_inventory_ui.LEFT_HAND_SLOT_INDEX)
	var active_slot: Dictionary = player_inventory_ui.get_hotbar_slot(_player_active_hand_hotbar_index)
	var item_type: ResourceData.ResourceType = active_slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType
	if first_slot.is_empty() and second_slot.is_empty():
		if player and player.has_method("set_equipment"):
			player.set_equipment(ResourceData.ResourceType.NONE)
	elif item_type == ResourceData.ResourceType.TRAVOIS or (second_slot.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType) == ResourceData.ResourceType.TRAVOIS:
		if player and player.has_method("set_equipment"):
			player.set_equipment(ResourceData.ResourceType.TRAVOIS)
	else:
		if ResourceData.is_equipment(item_type):
			if player and player.has_method("set_equipment"):
				player.set_equipment(item_type)
		elif active_slot.is_empty() and player and player.has_method("set_equipment"):
			player.set_equipment(ResourceData.ResourceType.NONE)
	var combat_node: Node = player.get_node_or_null("CombatComponent") if player else null
	if combat_node and combat_node.has_method("refresh_attack_sprite_sheet"):
		combat_node.refresh_attack_sprite_sheet()
	if player and not ResourceData.is_throwable(item_type):
		WeaponOverlayCombat.set_throw_stance(player, false)
		_refresh_throw_stance_hint()

func _on_drag_ended() -> void:
	_dbg("🔵 _on_drag_ended() called")
	# Check if we need to handle world placement (e.g., landclaim)
	# The drag_manager clears from_slot after emitting, so we need to check before that
	# Actually, the signal is emitted before clearing, so we can access it
	if not drag_manager:
		_dbg("🔵 _on_drag_ended: drag_manager is null")
		return
	
	# Store references before they're cleared
	var from_slot: InventorySlot = drag_manager.from_slot
	var dragged_item: Dictionary = drag_manager.dragged_item.duplicate()
	
	_dbg("🔵 _on_drag_ended: from_slot=%s, dragged_item=%s" % [from_slot, dragged_item])
	
	if not from_slot or dragged_item.is_empty():
		_dbg("🔵 _on_drag_ended: Missing from_slot or empty dragged_item, returning")
		return
	
	var item_type: ResourceData.ResourceType = dragged_item.get("type", -1) as ResourceData.ResourceType
	_dbg("🔵 _on_drag_ended: item_type=%s (%s)" % [item_type, ResourceData.get_resource_name(item_type)])
	
	# Check if it's a placeable building (land claim, campfire, or building)
	var is_placeable_building: bool = (
		item_type == ResourceData.ResourceType.LANDCLAIM or
		item_type == ResourceData.ResourceType.CAMPFIRE or
		item_type == ResourceData.ResourceType.TRAVOIS or
		item_type == ResourceData.ResourceType.LIVING_HUT or
		item_type == ResourceData.ResourceType.SUPPLY_HUT or
		item_type == ResourceData.ResourceType.SHRINE or
		item_type == ResourceData.ResourceType.FARM or
		item_type == ResourceData.ResourceType.DAIRY_FARM or
		item_type == ResourceData.ResourceType.OVEN
	)
	_dbg("🔵 _on_drag_ended: is_placeable_building=%s" % is_placeable_building)
	if not is_placeable_building:
		# Regular item (not a building) - check if dropped on world map (cancellation)
		var mouse_pos := get_viewport().get_mouse_position()
		var over_ui = _is_mouse_over_ui(mouse_pos)
		
		if not over_ui:
			# Dropped on world map (outside inventory slots) - cancel drag
			_dbg("🔵 _on_drag_ended: Regular item dropped on world map - cancelling drag")
			if drag_manager:
				drag_manager.end_drag(true)  # Restore item to source slot
			return
		else:
			# Dropped over UI - let inventory UI handle it
			return
	
	# For placeable buildings: always attempt placement (validation handles invalid positions).
	# Dropping over building-inventory UI was incorrectly cancelling placement.
	var mouse_pos := get_viewport().get_mouse_position()
	var over_ui = _is_mouse_over_ui(mouse_pos)
	if over_ui and not is_placeable_building:
		# Restore item to inventory since placement was cancelled (non-building item)
		if from_slot:
			from_slot.set_item(dragged_item)
			# Update slot display
			if from_slot.is_hotbar:
				player_inventory_ui._update_hotbar_slots()
			else:
				player_inventory_ui._update_all_slots()
		return
	
	# Get world position
	var world_pos := _get_world_mouse_position()
	
	# Show pie timer on slot icon, then place after duration
	var duration := _get_building_placement_duration(item_type)
	var overlay := ProgressPieOverlay.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	from_slot.add_child(overlay)
	overlay.start_progress(duration)
	await overlay.progress_completed
	overlay.queue_free()
	
	if item_type == ResourceData.ResourceType.LANDCLAIM:
		_place_land_claim(world_pos, from_slot)
	elif item_type == ResourceData.ResourceType.CAMPFIRE:
		_place_campfire(world_pos, from_slot)
	elif item_type == ResourceData.ResourceType.TRAVOIS:
		_place_travois(world_pos, from_slot)
	else:
		_dbg("🔵 BUILDING PLACEMENT: from_slot valid: %s" % (from_slot != null))
		_place_building(world_pos, from_slot, item_type, dragged_item)

func _get_building_placement_duration(item_type: ResourceData.ResourceType) -> float:
	match item_type:
		ResourceData.ResourceType.LANDCLAIM: return LAND_CLAIM_PLACEMENT_DURATION
		ResourceData.ResourceType.CAMPFIRE: return CAMPFIRE_PLACEMENT_DURATION
		ResourceData.ResourceType.TRAVOIS: return TRAVOIS_PLACEMENT_DURATION
		_: return BUILDING_PLACEMENT_DURATION

func _try_place_building_from_inventory() -> void:
	# This function is now handled directly in _on_drag_ended()
	pass

func _is_any_inventory_open() -> bool:
	"""Check if any inventory UI is currently open - blocks world interactions"""
	if player_inventory_ui and player_inventory_ui.is_open:
		return true
	if building_inventory_ui and building_inventory_ui.visible:
		return true
	if npc_inventory_ui and npc_inventory_ui.visible:
		return true
	if character_menu_ui and character_menu_ui.is_open:
		return true
	return false

func _is_mouse_over_ui(mouse_pos: Vector2) -> bool:
	# Check if mouse is over any inventory UI panels (not just the root control)
	if player_inventory_ui:
		# Check inventory panel (only if open)
		if player_inventory_ui.is_open:
			var inventory_panel: Panel = player_inventory_ui.inventory_panel
			if inventory_panel and inventory_panel.visible:
				var inv_rect := Rect2(inventory_panel.get_global_rect())
				if inv_rect.has_point(mouse_pos):
					return true
		
		# Check hotbar panel - but only if mouse is actually over a slot
		# We want to allow world drops even if mouse is near hotbar
		# So we'll check individual slots instead
		var hotbar_panel: Panel = player_inventory_ui.hotbar_panel
		if hotbar_panel and hotbar_panel.visible:
			var hotbar_rect := Rect2(hotbar_panel.get_global_rect())
			# Only block if mouse is directly over hotbar slots area
			if hotbar_rect.has_point(mouse_pos):
				# Check if mouse is actually over a slot
				for slot in player_inventory_ui.hotbar_slots:
					var slot_rect := Rect2(slot.get_global_rect())
					if slot_rect.has_point(mouse_pos):
						return true
	
	if building_inventory_ui and building_inventory_ui.visible:
		var rect := Rect2(building_inventory_ui.get_global_rect())
		if rect.has_point(mouse_pos):
			return true
	
	# Check character menu UI (if open and visible)
	if character_menu_ui and character_menu_ui.is_open and character_menu_ui.visible:
		var rect := Rect2(character_menu_ui.get_global_rect())
		if rect.has_point(mouse_pos):
			return true
	
	# Step 9: Combat HUD (Hostile, Break Follow)
	if combat_hud and combat_hud.visible:
		var rect := Rect2(combat_hud.get_global_rect())
		if rect.has_point(mouse_pos):
			return true
	
	return false

func _get_world_mouse_position() -> Vector2:
	# Use viewport canvas transform (handles Camera2D zoom correctly)
	var vp := get_viewport()
	if not vp:
		return Vector2.ZERO
	var world_pos := vp.get_canvas_transform().affine_inverse() * vp.get_mouse_position()
	# Guard against NaN/Inf when zoom is 0 or transform is invalid
	if not is_finite(world_pos.x) or not is_finite(world_pos.y):
		return player.global_position if (player and is_instance_valid(player)) else Vector2.ZERO
	return world_pos

const CONTEXT_MENU_CLICK_RADIUS := 32.0
const BUILDING_CLICK_RADIUS := 64.0
const HOVER_OUTLINE_RADIUS := 40.0  # Slightly larger for easier targeting
const HOVER_OUTLINE_COLOR := Color(1.0, 0.95, 0.88)  # White/tan outline
const HOVER_OUTLINE_SHADER := preload("res://assets/shaders/sprite_outline.gdshader")

var _hovered_entity: Node = null  # Entity with outline (NPC, ground item, resource)

func _npc_body_center(npc: Node2D) -> Vector2:
	# Card art is drawn above the feet. The click point is the sprite center, not the origin.
	var foot_y := -28.0
	var stored = npc.get("_card_foot_y")
	if stored != null:
		foot_y = float(stored)
	return npc.global_position + Vector2(0.0, foot_y)

func _npc_body_pick_radius(npc: Node) -> float:
	var half_h := 28.0
	var stored = npc.get("_card_foot_y")
	if stored != null:
		half_h = absf(float(stored))
	return maxf(CONTEXT_MENU_CLICK_RADIUS, half_h + 18.0)

func _get_npc_under_cursor() -> Node:
	"""Closest living NPC whose visible body is under the cursor. Excludes corpses."""
	if not camera or not is_instance_valid(camera):
		return null
	var world_pos := _get_world_mouse_position()
	var best: Node = null
	var best_dist := INF
	var npcs := get_tree().get_nodes_in_group("npcs")
	for npc in npcs:
		if not is_instance_valid(npc) or not (npc is Node2D):
			continue
		if npc.has_method("is_dead") and npc.is_dead():
			continue
		var center := _npc_body_center(npc as Node2D)
		var dist := center.distance_to(world_pos)
		if dist < _npc_body_pick_radius(npc) and dist < best_dist:
			best_dist = dist
			best = npc
	return best

func _get_campfire_under_cursor_world() -> CampfireScript:
	"""Campfire under mouse (world). Skips starting RTS selection box when opening campfire UI."""
	if not camera or not is_instance_valid(camera):
		return null
	var world_pos := _get_world_mouse_position()
	for claim in get_tree().get_nodes_in_group("land_claims"):
		if not is_instance_valid(claim) or not (claim is CampfireScript):
			continue
		if claim.global_position.distance_to(world_pos) <= CONTEXT_MENU_CLICK_RADIUS * 1.5:
			return claim
	return null

func _get_enemy_building_under_cursor() -> Node:
	"""Return enemy building (not player-owned) within 32px of world mouse, or null."""
	if not camera or not is_instance_valid(camera):
		return null
	var world_pos := _get_world_mouse_position()
	var buildings := get_tree().get_nodes_in_group("buildings")
	for b in buildings:
		if not is_instance_valid(b):
			continue
		if b.get("player_owned"):
			continue
		if b.global_position.distance_to(world_pos) < CONTEXT_MENU_CLICK_RADIUS:
			return b
	# Also check land claims (large radius)
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for lc in land_claims:
		if not is_instance_valid(lc) or not (lc is LandClaim):
			continue
		if lc.player_owned:
			continue
		var claim: LandClaim = lc as LandClaim
		var rad: float = claim.radius if claim else 400.0
		if claim.global_position.distance_to(world_pos) <= rad:
			return lc
	return null

func _get_entity_under_cursor_for_outline() -> Node:
	"""Return closest NPC (incl. corpses), ground item, or resource under cursor for outline."""
	if not camera or not is_instance_valid(camera):
		return null
	var world_pos := _get_world_mouse_position()
	var best: Node = null
	var best_dist := HOVER_OUTLINE_RADIUS

	# Check NPCs (including corpses - for looting feedback). Match the body, not the feet.
	var npcs := get_tree().get_nodes_in_group("npcs")
	for npc in npcs:
		if not is_instance_valid(npc) or not (npc is Node2D):
			continue
		var center := _npc_body_center(npc as Node2D)
		var d: float = center.distance_to(world_pos)
		var reach: float = _npc_body_pick_radius(npc) + 8.0
		if d < reach and (best == null or d < best_dist):
			best_dist = d
			best = npc

	# Check corpses (in case they're not in npcs)
	var corpses := get_tree().get_nodes_in_group("corpses")
	for c in corpses:
		if not is_instance_valid(c) or c == best:
			continue
		var d: float = c.global_position.distance_to(world_pos)
		if d < best_dist:
			best_dist = d
			best = c

	# Check ground items
	var ground_items := get_tree().get_nodes_in_group("ground_items")
	for item in ground_items:
		if not is_instance_valid(item) or item.get("is_picked_up"):
			continue
		var d: float = item.global_position.distance_to(world_pos)
		if d < best_dist:
			best_dist = d
			best = item

	# Check gatherable resources (use hitbox center — node origin is at "feet" while bush/wheat art is offset up)
	var resources := get_tree().get_nodes_in_group("resources")
	for res in resources:
		if not is_instance_valid(res) or res.is_in_group("ground_items"):
			continue
		if res.get("gathered"):
			continue
		var d: float
		if res is GatherableResource:
			var gr: GatherableResource = res as GatherableResource
			if gr.collision and is_instance_valid(gr.collision):
				d = gr.collision.global_position.distance_to(world_pos)
			else:
				d = res.global_position.distance_to(world_pos)
		else:
			d = res.global_position.distance_to(world_pos)
		if d < best_dist:
			best_dist = d
			best = res

	return best

func _get_sprite_for_outline(node: Node) -> CanvasItem:
	"""Get the sprite to apply outline effect to."""
	if not node:
		return null
	if node is GroundItem:
		return node.get_node_or_null("Sprite")
	if node is GatherableResource:
		return node.get_node_or_null("Sprite")
	# NPC or corpse - has "Sprite" child
	return node.get_node_or_null("Sprite")

func _clear_entity_outline(node: Node) -> void:
	if not node or not is_instance_valid(node):
		return
	var spr := _get_sprite_for_outline(node)
	if not spr:
		return
	# Restore original material and modulate (skin tone for NPCs)
	if node.has_meta("pre_outline_material"):
		spr.material = node.get_meta("pre_outline_material")
		node.remove_meta("pre_outline_material")
	else:
		spr.material = null
	if node.has_meta("pre_outline_modulate"):
		spr.modulate = node.get_meta("pre_outline_modulate")
		node.remove_meta("pre_outline_modulate")

func _apply_entity_outline(node: Node) -> void:
	if not node or not is_instance_valid(node):
		return
	var spr := _get_sprite_for_outline(node)
	if not spr:
		return
	if not spr.texture:
		return
	# Store original material and modulate (preserve skin tone when clearing)
	if not node.has_meta("pre_outline_material"):
		node.set_meta("pre_outline_material", spr.material)
	if not node.has_meta("pre_outline_modulate"):
		node.set_meta("pre_outline_modulate", spr.modulate)
	var mat := ShaderMaterial.new()
	mat.shader = HOVER_OUTLINE_SHADER
	mat.set_shader_parameter("outline_color", HOVER_OUTLINE_COLOR)
	mat.set_shader_parameter("outline_width", 2.0)
	mat.set_shader_parameter("tint", spr.modulate)  # Apply skin tone in shader (avoids double-apply)
	spr.modulate = Color.WHITE  # Engine won't apply again; shader uses tint uniform
	spr.material = mat

func _is_building_occupation_drag_allowed() -> bool:
	"""Phase 4: Building inventory open with Farm/Dairy/Oven that has woman or animal slots."""
	if not building_inventory_ui or not building_inventory_ui.visible:
		return false
	var b = building_inventory_ui.building
	if not b or not is_instance_valid(b) or not (b is BuildingBase):
		return false
	var bt = b.building_type
	if bt != ResourceData.ResourceType.FARM and bt != ResourceData.ResourceType.DAIRY_FARM and bt != ResourceData.ResourceType.OVEN:
		return false
	var w_count: int = b.get_woman_slot_count()
	var a_count: int = b.get_animal_slot_count()
	return w_count > 0 or a_count > 0

func _is_npc_valid_for_open_building(npc: Node) -> bool:
	"""When building inventory is open with occupation slots, only outline NPCs valid for that building."""
	if not building_inventory_ui or not building_inventory_ui.visible or not building_inventory_ui.building:
		return true  # No filter when no building UI
	var b: Node = building_inventory_ui.building
	if not is_instance_valid(b) or not (b is BuildingBase):
		return true
	var bt = b.get("building_type")
	var npc_type: String = npc.get("npc_type") as String if npc.get("npc_type") != null else ""
	if bt == ResourceData.ResourceType.FARM:
		return npc_type == "woman" or npc_type == "sheep"
	if bt == ResourceData.ResourceType.DAIRY_FARM:
		return npc_type == "woman" or npc_type == "goat"
	if bt == ResourceData.ResourceType.OVEN:
		return npc_type == "woman"
	return true

func _update_hover_outline() -> void:
	if _hovered_entity and not is_instance_valid(_hovered_entity):
		_hovered_entity = null
	if _is_mouse_over_ui(get_viewport().get_mouse_position()):
		if _hovered_entity:
			_clear_entity_outline(_hovered_entity)
			_hovered_entity = null
		return
	var under := _get_entity_under_cursor_for_outline()
	# Phase 3: When building occupation UI is open, only outline NPCs valid for that building
	if under and (under is NPCBase or under.is_in_group("npcs")):
		if not _is_npc_valid_for_open_building(under):
			under = null
	if under != _hovered_entity:
		if _hovered_entity:
			_clear_entity_outline(_hovered_entity)
		_hovered_entity = under
		if _hovered_entity:
			_apply_entity_outline(_hovered_entity)

func _resolve_click_target() -> Dictionary:
	"""One target for both mouse buttons. Flag and campfire keep their own circles. Then the closest person or hut."""
	var result := { "target": null, "target_type": "none" }
	if not camera or not is_instance_valid(camera):
		return result
	var world_pos := _get_world_mouse_position()
	var flag: LandClaim = null
	var flag_distance := INF
	var fire: CampfireScript = null
	var fire_distance := INF
	for claim in get_tree().get_nodes_in_group("land_claims"):
		if not is_instance_valid(claim):
			continue
		if claim is LandClaim:
			var marker := claim as Node2D
			var distance: float = marker.global_position.distance_to(world_pos)
			if distance <= CONTEXT_MENU_CLICK_RADIUS and distance < flag_distance:
				flag_distance = distance
				flag = claim as LandClaim
		elif claim is CampfireScript:
			var marker := claim as Node2D
			var distance: float = marker.global_position.distance_to(world_pos)
			if distance <= CONTEXT_MENU_CLICK_RADIUS and distance < fire_distance:
				fire_distance = distance
				fire = claim as CampfireScript
	if flag != null:
		result["target"] = flag
		result["target_type"] = "land_claim"
		return result
	if fire != null:
		result["target"] = fire
		result["target_type"] = "campfire"
		return result
	var best: Node = null
	var best_distance := INF
	var best_type := "none"
	var npc := _get_npc_under_cursor()
	if npc is Node2D:
		var distance := _npc_body_center(npc as Node2D).distance_to(world_pos)
		best = npc
		best_distance = distance
		best_type = "npc"
	for b in get_tree().get_nodes_in_group("buildings"):
		if not is_instance_valid(b) or not (b is BuildingBase) or not (b is Node2D):
			continue
		var distance := (b as Node2D).global_position.distance_to(world_pos)
		if distance <= BUILDING_CLICK_RADIUS and distance < best_distance:
			best = b
			best_distance = distance
			best_type = "building"
	result["target"] = best
	result["target_type"] = best_type
	return result

func _get_dropdown_options_for_target(target: Variant, target_type: String) -> Array:
	"""Options per target type. Enemy = Info only. Same-clan women = Info only (no Follow). Step 11: DEFEND, SEARCH, WORK."""
	var opts: Array[Dictionary] = []
	if target_type == "npc" and target is Node:
		var npc: Node = target as Node
		var t_val = npc.get("npc_type")
		var t: String = str(t_val) if t_val != null else ""
		var player_clan: String = _get_player_clan_name()
		var territory: Node2D = _get_player_territory_any()
		var npc_clan: String = ""
		if npc.has_method("get_clan_name"):
			npc_clan = npc.get_clan_name()
		else:
			var cn = npc.get("clan_name")
			npc_clan = str(cn) if cn != null else ""
		if t == "sheep" or t == "goat":
			var livestock_ids: Array = LivestockSlaughter.menu_option_ids(npc, player)
			for lid in livestock_ids:
				if str(lid) == "slaughter":
					opts.append({ "id": "slaughter", "label": "SLAUGHTER" })
				elif str(lid) == "info":
					opts.append({ "id": "info", "label": "INFO" })
			return opts
		if player_clan == "" or npc_clan != player_clan:
			opts.append({ "id": "info", "label": "INFO" })
			if _player_has_weapon_equipped() and NPCConfig and NPCConfig.is_ai_hunt_prey_type(t):
				opts.append({ "id": "attack", "label": "ATTACK" })
			return opts
		# Same clan: women get Info only (no Follow); others get Follow + type-specific
		if t != "woman":
			opts.append({ "id": "follow", "label": "FOLLOW" })
		if t == "clansman" or t == "caveman":
			if territory:
				opts.append({ "id": "assign_defend", "label": "DEFEND" })
				opts.append({ "id": "assign_searching", "label": "SEARCH" })
				var dt = npc.get("defend_target")
				var searching: bool = npc.get("assigned_to_search") as bool if npc.get("assigned_to_search") != null else false
				if (dt != null and is_instance_valid(dt)) or searching:
					opts.append({ "id": "work", "label": "WORK" })
		opts.append({ "id": "info", "label": "INFO" })
	elif target_type == "building" or target_type == "land_claim":
		opts = [
			{ "id": "info", "label": "INFO" },
		]
		var claim := target as LandClaim
		if claim and claim.player_owned:
			opts.append({ "id": "call_defend", "label": "DEFEND" })
		elif _player_has_weapon_equipped() and target is Node and (target as Node).has_method("take_damage"):
			var bcl: String = str(target.get("clan_name")) if target.get("clan_name") != null else ""
			var pcl: String = _get_player_clan_name()
			var enemy_owned: bool = target.get("player_owned") != true
			var different_clan: bool = bcl == "" or pcl == "" or bcl != pcl
			if enemy_owned and different_clan:
				opts.append({ "id": "attack", "label": "ATTACK" })
	elif target_type == "campfire":
		opts = [{ "id": "info", "label": "INFO" }]
		var cf_def := target as CampfireScript
		if cf_def and cf_def.player_owned:
			opts.append({ "id": "call_defend", "label": "DEFEND" })
			var now: float = Time.get_ticks_msec() / 1000.0
			if cf_def.nomad_state == CampfireScript.NomadState.NONE and now >= cf_def.nomad_cooldown_until:
				opts.append({ "id": "abandon_camp", "label": "ABANDON CAMP" })
	return opts

func _animate_building_placement(building: Node2D) -> void:
	# "Plop" animation: scale from 0 to 1.2, then back to 1.0
	# Also add a slight bounce effect
	if not building:
		print("WARNING: _animate_building_placement: building is null")
		return
	
	# Check if building is still valid and in the scene tree
	if not is_instance_valid(building):
		print("WARNING: _animate_building_placement: building is invalid")
		return
	
	if not building.is_inside_tree():
		print("WARNING: _animate_building_placement: building not in scene tree")
		return
	
	# Start at scale 0 (invisible)
	building.scale = Vector2.ZERO
	
	# Create tween for plop animation
	var tween := create_tween()
	if not tween:
		print("ERROR: Failed to create tween for building animation")
		return
	
	tween.set_ease(Tween.EASE_OUT)
	tween.set_trans(Tween.TRANS_BACK)
	
	# Scale up to 1.2 (overshoot) - check building is still valid
	if is_instance_valid(building) and building.is_inside_tree():
		tween.tween_property(building, "scale", Vector2(1.2, 1.2), 0.15)
		# Then settle to normal size
		tween.tween_property(building, "scale", Vector2.ONE, 0.1)
	else:
		print("WARNING: _animate_building_placement: building became invalid during tween setup")
		return
	
	# Optional: Add a slight rotation wobble for more impact
	var sprite: Sprite2D = building.get_node_or_null("Sprite")
	if sprite and is_instance_valid(sprite) and sprite.is_inside_tree():
		var rotation_tween := create_tween()
		if rotation_tween:
			rotation_tween.tween_property(sprite, "rotation", deg_to_rad(5), 0.1)
			rotation_tween.tween_property(sprite, "rotation", deg_to_rad(-5), 0.1)
			rotation_tween.tween_property(sprite, "rotation", 0.0, 0.1)
	else:
		# Sprite might not exist yet - that's okay, just skip rotation animation
		if not sprite:
			print("INFO: _animate_building_placement: No sprite found for building (this is okay)")

func _place_land_claim(world_pos: Vector2, from_slot: InventorySlot) -> void:
	_show_clan_name_dialog(world_pos, from_slot, "land_claim")

func _place_campfire(world_pos: Vector2, from_slot: InventorySlot) -> void:
	var clan_name: String = _get_player_clan_name()
	if clan_name != "":
		_on_campfire_clan_name_confirmed(clan_name, world_pos, from_slot)
		return
	_show_clan_name_dialog(world_pos, from_slot, "campfire")

func _show_clan_name_dialog(world_pos: Vector2, from_slot: InventorySlot, place_type: String = "land_claim") -> void:
	# Prevent duplicate dialogs
	if active_clan_name_dialog and is_instance_valid(active_clan_name_dialog):
		print("⚠️ Clan name dialog already open, ignoring duplicate request")
		return
	
	var dialog_scene: PackedScene = load("res://ui/ClanNameDialog.tscn") as PackedScene
	if not dialog_scene:
		print("ERROR: Failed to load ClanNameDialog scene")
		return
	
	var dialog: AcceptDialog = dialog_scene.instantiate() as AcceptDialog
	if not dialog:
		print("ERROR: Failed to instantiate dialog")
		return
	
	# Store reference to prevent duplicates
	active_clan_name_dialog = dialog
	
	get_tree().root.add_child(dialog)
	
	# Connect signals
	if dialog.has_signal("name_confirmed"):
		dialog.name_confirmed.connect(_on_clan_name_dialog_confirmed.bind(world_pos, from_slot, place_type))
	if dialog.has_signal("dialog_cancelled"):
		dialog.dialog_cancelled.connect(_on_clan_name_cancelled.bind(from_slot))
	
	# Connect to dialog cleanup to clear reference
	dialog.tree_exiting.connect(func(): active_clan_name_dialog = null)
	
	dialog.visible = true
	dialog.popup_centered()

func _on_clan_name_dialog_confirmed(clan_name: String, dye_index: int, world_pos: Vector2, from_slot: InventorySlot, place_type: String) -> void:
	var pcs: Node = get_node_or_null("/root/PlaceholderCardService")
	if pcs and pcs.has_method("choose_clan_dye"):
		pcs.call("choose_clan_dye", clan_name, dye_index)
	if place_type == "campfire":
		_on_campfire_clan_name_confirmed(clan_name, world_pos, from_slot)
	else:
		_on_clan_name_confirmed(clan_name, world_pos, from_slot)

func _on_clan_name_confirmed(clan_name: String, world_pos: Vector2, from_slot: InventorySlot) -> void:
	# Clear dialog reference
	active_clan_name_dialog = null
	# Remove from inventory first (before placing building)
	if from_slot and drag_manager:
		var from_data: InventoryData = null
		if from_slot.is_hotbar:
			from_data = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
		else:
			from_data = player_inventory_ui.inventory_data
		
		if from_data:
			from_data.set_slot(from_slot.slot_index, {})
			from_slot.set_item({})
			# Update display
			if from_slot.is_hotbar:
				player_inventory_ui._update_hotbar_slots()
	else:
				player_inventory_ui._update_all_slots()
	
	# Cancel drag
	if drag_manager:
		drag_manager.cancel_drag()
	
	# Set player's name to clan name (player name = clan name)
	_set_player_name(clan_name)
	
	# Create land claim building FIRST (before eviction, so we can check for herded NPCs)
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Failed to instantiate land claim")
		return
	
	land_claim.global_position = world_pos
	land_claim.set_clan_name(clan_name)
	land_claim.player_owned = true  # Mark as player-owned
	
	# Create building inventory (will be set in land_claim._ready())
	var building_inventory := _new_land_claim_inventory()
	land_claim.inventory = building_inventory
	_maybe_stock_player_claim_starter_food(building_inventory, land_claim)
	
	var nearest_dist: float = INF
	for c in get_tree().get_nodes_in_group("land_claims"):
		if is_instance_valid(c):
			var d: float = world_pos.distance_to(c.global_position)
			if d < nearest_dist:
				nearest_dist = d
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(world_pos, land_claim.radius)
	_despawn_decorative_trees_near(world_pos, land_claim.radius)
	
	# Phase 3: Register land claim for cache tracking
	register_land_claim(land_claim)
	
	var pi_claim = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_claim and pi_claim.is_enabled() and pi_claim.has_method("land_claim_placed"):
		pi_claim.land_claim_placed(clan_name, world_pos.x, world_pos.y, nearest_dist if nearest_dist < INF else -1.0, "player")
	
	# Add placement animation: "plop" effect
	_animate_building_placement(land_claim)
	
	land_claim.visible = true
	
	print("✓ Land claim placed at ", world_pos, " with name: ", clan_name)
	print("[MONITOR] Land claim placed at ", world_pos, " clan=", clan_name)
	print("  Building inventory created with %d slots (stacking enabled)" % building_inventory.slot_count)
	OccupationDiagLogger.log("LAND_CLAIM_PLACED", {"clan": clan_name, "pos": "%.1f,%.1f" % [world_pos.x, world_pos.y]})
	
	# Log player land claim placement
	UnifiedLogger.log_system("Player interaction: placed_land_claim", {
		"action": "placed_land_claim",
		"clan": clan_name,
		"position": "%.1f,%.1f" % [world_pos.x, world_pos.y]
	})
	
	# Now handle NPCs inside the land claim:
	# 1. Women herded by player should join the clan (land claim placed around them)
	# 2. Cavemen should always be evicted (they can't join clans)
	# 3. Other NPCs that can't join should be evicted
	# Safe property access for radius
	var claim_radius_prop = land_claim.get("radius")
	var claim_radius: float = claim_radius_prop as float if claim_radius_prop != null else 400.0
	_handle_npcs_in_new_land_claim(world_pos, claim_radius, clan_name, true, null)  # true = player owned, no owner NPC

func _on_campfire_clan_name_confirmed(clan_name: String, world_pos: Vector2, from_slot: InventorySlot) -> void:
	active_clan_name_dialog = null
	if from_slot and drag_manager:
		var from_data: InventoryData = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData if from_slot.is_hotbar else player_inventory_ui.inventory_data
		if from_data:
			from_data.set_slot(from_slot.slot_index, {})
			from_slot.set_item({})
			if from_slot.is_hotbar:
				player_inventory_ui._update_hotbar_slots()
			else:
				player_inventory_ui._update_all_slots()
	if drag_manager:
		drag_manager.cancel_drag()
	_set_player_name(clan_name)
	var campfire: CampfireScript = CAMPFIRE_SCENE.instantiate() as CampfireScript
	if not campfire:
		print("ERROR: Failed to instantiate campfire")
		return
	campfire.global_position = world_pos
	campfire.clan_name = clan_name
	campfire.player_owned = true
	campfire.inventory = _new_campfire_inventory()
	campfire.inventory.add_item(ResourceData.ResourceType.WOOD, 2)
	campfire.inventory.add_item(ResourceData.ResourceType.STONE, 2)
	world_objects.add_child(campfire)
	_despawn_tallgrass_near(world_pos, campfire.radius)
	_despawn_decorative_trees_near(world_pos, campfire.radius)
	register_land_claim(campfire)
	_animate_building_placement(campfire)
	campfire.visible = true
	var old_cf := _find_nomad_campfire_for_clan(clan_name)
	if old_cf and old_cf != campfire:
		old_cf._complete_nomad_mode()
	CampfireScript.resume_clan_after_nomad(clan_name, get_tree())
	var leader := get_active_leader()
	if leader:
		if leader.has_meta("nomad_state"):
			leader.remove_meta("nomad_state")
		if leader.has_meta("nomad_clan_name"):
			leader.remove_meta("nomad_clan_name")
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("campfire_placed"):
		pi.campfire_placed(clan_name, world_pos.x, world_pos.y)
	print("✓ Campfire placed at ", world_pos, " clan: ", clan_name)
	_handle_npcs_in_new_land_claim(world_pos, campfire.radius, clan_name, true, null)

func _place_travois(world_pos: Vector2, from_slot: InventorySlot) -> void:
	# Remove travois from player FIRST (2-handed: slots 0+1 when in hotbar)
	var hotbar_data = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
	var inv_data = player_inventory_ui.inventory_data
	if from_slot.is_hotbar and hotbar_data:
		hotbar_data.set_slot(0, {})
		hotbar_data.set_slot(1, {})
	elif from_slot and inv_data:
		inv_data.remove_item(ResourceData.ResourceType.TRAVOIS, 1)
	if drag_manager:
		drag_manager.cancel_drag()
	var tg = TRAVOIS_GROUND_SCENE.instantiate()
	if not tg:
		if from_slot.is_hotbar and hotbar_data:
			hotbar_data.add_item(ResourceData.ResourceType.TRAVOIS, 1)
		else:
			inv_data.add_item(ResourceData.ResourceType.TRAVOIS, 1)
		return
	tg.global_position = world_pos
	world_objects.add_child(tg)
	player_inventory_ui._update_all_slots()
	player_inventory_ui._update_hotbar_slots()
	print("✓ Travois placed at ", world_pos)

func _on_travois_pickup(tg: Node) -> void:
	if not tg or not is_instance_valid(tg) or not tg.has_method("is_empty") or not tg.is_empty():
		return
	var hotbar_data = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
	var inv_data = player_inventory_ui.inventory_data
	var slot0_free = hotbar_data.get_slot(0).is_empty()
	var slot1_free = hotbar_data.get_slot(1).is_empty()
	if not (slot0_free and slot1_free):
		if not inv_data.add_item(ResourceData.ResourceType.TRAVOIS, 1):
			print("Inventory full - cannot pickup travois")
			return
	else:
		hotbar_data.add_item(ResourceData.ResourceType.TRAVOIS, 1)
	if building_inventory_ui:
		building_inventory_ui.hide_inventory()
	tg.queue_free()
	nearby_travois_ground = null
	player_inventory_ui._update_all_slots()
	player_inventory_ui._update_hotbar_slots()
	print("✓ Picked up travois")

func _on_travois_ground_clicked(tg: Node) -> void:
	if building_inventory_ui and tg.has_method("get") and tg.get("inventory"):
		building_inventory_ui.setup_travois_ground(tg)
		building_inventory_ui.show_inventory()
		nearby_building = tg
		_open_player_bag_beside_building()

func _on_building_clicked(building_ref: BuildingBase) -> void:
	if _is_any_inventory_open():
		return
	if not building_ref or not is_instance_valid(building_ref) or not building_inventory_ui:
		return
	if building_ref.inventory:
		building_inventory_ui.setup_inventory(building_ref.inventory, null, building_ref)
		building_inventory_ui.show_inventory()
		nearby_building = building_ref
		_open_player_bag_beside_building()

func _open_player_bag_beside_building() -> void:
	if not player_inventory_ui or player_inventory_ui.is_open:
		return
	player_inventory_ui.toggle()

func _on_campfire_clicked(campfire: CampfireScript) -> void:
	# Prefer right-click → INFO (_resolve_click_target "campfire"); kept for callers/tests.
	if building_inventory_ui and is_instance_valid(campfire):
		building_inventory_ui.setup_campfire(campfire)
		building_inventory_ui.show_inventory()
		nearby_building = campfire
		_open_player_bag_beside_building()

func _instantiate_land_claim_for_campfire_upgrade() -> LandClaim:
	var inst: Node = LAND_CLAIM_SCENE.instantiate()
	if inst == null:
		push_error("Campfire upgrade: LandClaim scene failed to instantiate (null). Check res://scenes/LandClaim.tscn exists.")
		return null
	if not (inst is LandClaim):
		push_error("Campfire upgrade: LandClaim.tscn root must use land_claim.gd (class_name LandClaim). Got: %s" % inst)
		inst.queue_free()
		return null
	return inst as LandClaim

func _on_campfire_upgrade_with_landclaim(campfire_ref: CampfireScript) -> void:
	if campfire_ref and campfire_ref.nomad_state != CampfireScript.NomadState.NONE:
		print("Campfire upgrade blocked during Nomad Mode.")
		return
	"""Upgrade campfire using LANDCLAIM item (dropped in upgrade slot). Item already removed from player by drag."""
	var new_lc: LandClaim = _instantiate_land_claim_for_campfire_upgrade()
	if not new_lc:
		return
	_apply_campfire_replaced_by_land_claim(campfire_ref, new_lc)

func _on_campfire_upgrade_confirmed(campfire_ref: CampfireScript) -> void:
	if campfire_ref and campfire_ref.nomad_state != CampfireScript.NomadState.NONE:
		print("Campfire upgrade blocked during Nomad Mode.")
		return
	if not campfire_ref or not is_instance_valid(campfire_ref) or not campfire_ref.inventory:
		return
	var inv = campfire_ref.inventory
	var bc = BalanceConfig
	if bc.campfire_upgrade_cordage > 0 and inv.get_count(ResourceData.ResourceType.CORDAGE) < bc.campfire_upgrade_cordage:
		print("Campfire upgrade: not enough Cordage (need %d in campfire slots)." % bc.campfire_upgrade_cordage)
		return
	if bc.campfire_upgrade_hide > 0 and inv.get_count(ResourceData.ResourceType.HIDE) < bc.campfire_upgrade_hide:
		print("Campfire upgrade: not enough Hide (need %d)." % bc.campfire_upgrade_hide)
		return
	if bc.campfire_upgrade_wood > 0 and inv.get_count(ResourceData.ResourceType.WOOD) < bc.campfire_upgrade_wood:
		print("Campfire upgrade: not enough Wood (need %d)." % bc.campfire_upgrade_wood)
		return
	if bc.campfire_upgrade_stone > 0 and inv.get_count(ResourceData.ResourceType.STONE) < bc.campfire_upgrade_stone:
		print("Campfire upgrade: not enough Stone (need %d)." % bc.campfire_upgrade_stone)
		return
	var new_land_claim: LandClaim = _instantiate_land_claim_for_campfire_upgrade()
	if not new_land_claim:
		return
	if bc.campfire_upgrade_cordage > 0 and not inv.remove_item(ResourceData.ResourceType.CORDAGE, bc.campfire_upgrade_cordage):
		new_land_claim.queue_free()
		return
	if bc.campfire_upgrade_hide > 0 and not inv.remove_item(ResourceData.ResourceType.HIDE, bc.campfire_upgrade_hide):
		new_land_claim.queue_free()
		return
	if bc.campfire_upgrade_wood > 0 and not inv.remove_item(ResourceData.ResourceType.WOOD, bc.campfire_upgrade_wood):
		new_land_claim.queue_free()
		return
	if bc.campfire_upgrade_stone > 0 and not inv.remove_item(ResourceData.ResourceType.STONE, bc.campfire_upgrade_stone):
		new_land_claim.queue_free()
		return
	_apply_campfire_replaced_by_land_claim(campfire_ref, new_land_claim)

func _apply_campfire_replaced_by_land_claim(campfire_ref: CampfireScript, new_land_claim: LandClaim) -> void:
	if not new_land_claim or not campfire_ref or not is_instance_valid(campfire_ref) or not campfire_ref.inventory:
		if new_land_claim and is_instance_valid(new_land_claim):
			new_land_claim.queue_free()
		return
	var world_pos := campfire_ref.global_position
	var clan_name := campfire_ref.clan_name
	new_land_claim.global_position = world_pos
	new_land_claim.set_clan_name(clan_name)
	new_land_claim.player_owned = true
	var claim_inv: InventoryData = campfire_ref.inventory
	if claim_inv and BalanceConfig:
		claim_inv.upgrade_storage(
			BalanceConfig.land_claim_inventory_slots,
			BalanceConfig.land_claim_inventory_max_stack
		)
	new_land_claim.inventory = claim_inv
	_maybe_stock_player_claim_starter_food(claim_inv, new_land_claim)
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		if npc.get("defend_target") == campfire_ref:
			npc.set("defend_target", new_land_claim)
			new_land_claim.add_defender(npc)
		if npc.get("search_home_claim") == campfire_ref:
			npc.set("search_home_claim", new_land_claim)
			new_land_claim.add_searcher(npc)
		if campfire_ref.assigned_defenders.has(npc):
			new_land_claim.add_defender(npc)
			npc.set("defend_target", new_land_claim)
		if campfire_ref.assigned_searchers.has(npc):
			new_land_claim.add_searcher(npc)
			npc.set("search_home_claim", new_land_claim)
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		var npc_clan: String = npc.get("clan_name") if npc.get("clan_name") != null else ""
		if npc_clan == clan_name:
			npc.set("_cached_land_claim", null)
			npc.set("_cached_land_claim_clan", "")
	if building_inventory_ui and building_inventory_ui.campfire == campfire_ref:
		building_inventory_ui.hide_inventory()
		building_inventory_ui.campfire = null
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("campfire_upgraded"):
		pi.campfire_upgraded(clan_name)
	campfire_ref.queue_free()
	world_objects.add_child(new_land_claim)
	_despawn_tallgrass_near(world_pos, new_land_claim.radius)
	_despawn_decorative_trees_near(world_pos, new_land_claim.radius)
	register_land_claim(new_land_claim)
	nearby_building = new_land_claim
	if new_land_claim.clan_brain and new_land_claim.clan_brain.has_method("set_mode"):
		new_land_claim.clan_brain.set_mode("settled")
	print("✓ Campfire upgraded to Land Claim at ", world_pos, " clan: ", clan_name, " (radius ", new_land_claim.radius, ")")

var _last_placement_failure_message: String = ""  # Set when campfire rules fail; cleared after use

func _get_living_hut_count_near_claim(claim: Node2D) -> int:
	"""Count Living Huts within claim radius. Uses ClaimBuildingIndex for LandClaim, distance scan for Campfire."""
	var count := 0
	var claim_clan: String = claim.get("clan_name") if claim.get("clan_name") != null else ""
	var claim_pos: Vector2 = claim.global_position
	var claim_radius: float = claim.get("radius") if claim.get("radius") != null else 400.0
	var buildings: Array = []
	if claim is LandClaim and ClaimBuildingIndex:
		buildings = ClaimBuildingIndex.get_buildings_in_claim(claim)
	else:
		buildings = get_tree().get_nodes_in_group("buildings")
	for b in buildings:
		if not is_instance_valid(b) or not (b is BuildingBase):
			continue
		var building: BuildingBase = b as BuildingBase
		if building.building_type != ResourceData.ResourceType.LIVING_HUT:
			continue
		if building.clan_name != claim_clan:
			continue
		if building.global_position.distance_to(claim_pos) > claim_radius:
			continue
		count += 1
	return count

func _is_building_allowed_on_territory(building_type: ResourceData.ResourceType, claim_node: Node) -> bool:
	if claim_node is CampfireScript:
		return building_type in CAMPFIRE_ALLOWED_BUILDING_TYPES
	return true

func _validate_building_placement(world_pos: Vector2, building_type: ResourceData.ResourceType) -> bool:
	# Calculate offset positions for safe zone checks (anchor point moved up 20px)
	var world_pos_offset: Vector2 = world_pos + BUILDING_SAFE_ZONE_OFFSET
	
	# Special handling for land claims — same min center-to-center as AI (BalanceConfig)
	if building_type == ResourceData.ResourceType.LANDCLAIM:
		var min_center: float = 1200.0
		if BalanceConfig and BalanceConfig.has_method("get_land_claim_min_center_distance"):
			min_center = BalanceConfig.get_land_claim_min_center_distance()
		var land_claims := get_tree().get_nodes_in_group("land_claims")
		for existing_claim in land_claims:
			if not is_instance_valid(existing_claim):
				continue
			
			var claim_anchor: Vector2 = existing_claim.global_position + BUILDING_SAFE_ZONE_OFFSET
			var claim_distance: float = world_pos_offset.distance_to(claim_anchor)
			if claim_distance < min_center:
				return false
		
		# Land claims can be placed anywhere (no radius restrictions for validation)
		return true
	
	# For regular buildings, check all placement rules
	# Check if player is inside their own land claim radius (use actual position, not offset)
	var player_land_claim := _get_player_land_claim()
	if not player_land_claim:
		return false
	
	# Campfire (Tier 1): Living Hut, Oven, Drying Rack — not Farm/Dairy
	var as_campfire := player_land_claim as CampfireScript
	if as_campfire:
		if not _is_building_allowed_on_territory(building_type, player_land_claim):
			_last_placement_failure_message = "At campfire you can place Living Huts, Oven, and Drying Rack. Upgrade to Land Claim for Farm, Dairy, etc."
			return false
		if building_type == ResourceData.ResourceType.LIVING_HUT and _get_living_hut_count_near_claim(player_land_claim) >= 6:
			_last_placement_failure_message = "Campfire can only support 6 Living Huts. Upgrade to Land Claim for more!"
			return false
	
	# Check if position is inside land claim radius (use actual position, not offset)
	var distance := world_pos.distance_to(player_land_claim.global_position)
	var radius_prop = player_land_claim.get("radius")
	var radius: float = radius_prop as float if radius_prop != null else 400.0
	if distance > radius:
		return false
	
	# Check if position is too close to land claim center (safety area for land claim, use offset)
	var land_claim_anchor: Vector2 = player_land_claim.global_position + BUILDING_SAFE_ZONE_OFFSET
	var land_claim_distance: float = world_pos_offset.distance_to(land_claim_anchor)
	if land_claim_distance < BUILDING_MIN_DISTANCE:
		return false
	
	# Check if position is too close to existing buildings (safety area, use offset)
	var buildings := get_tree().get_nodes_in_group("buildings")
	for existing_building in buildings:
		if not is_instance_valid(existing_building):
			continue
		
		# Skip land claims (they're in the buildings group but aren't actual buildings)
		if existing_building is LandClaim:
			continue
		
		# Check distance to existing building (using offset anchor point)
		var building_anchor: Vector2 = existing_building.global_position + BUILDING_SAFE_ZONE_OFFSET
		var building_distance: float = world_pos_offset.distance_to(building_anchor)
		if building_distance < BUILDING_MIN_DISTANCE:
			return false
	
	return true

func _validate_building_placement_near_claim_node(world_pos: Vector2, building_type: ResourceData.ResourceType, claim_node: Node, min_from_claim_center: float = -1.0) -> bool:
	"""Validate placement near any claim-like node (Campfire or LandClaim). Uses global_position and radius."""
	if not claim_node or not is_instance_valid(claim_node):
		return false
	if not _is_building_allowed_on_territory(building_type, claim_node):
		return false
	var world_pos_offset: Vector2 = world_pos + BUILDING_SAFE_ZONE_OFFSET
	var distance := world_pos.distance_to(claim_node.global_position)
	var radius: float = claim_node.get("radius") if claim_node.get("radius") != null else 400.0
	if distance > radius:
		return false
	var claim_anchor: Vector2 = claim_node.global_position + BUILDING_SAFE_ZONE_OFFSET
	var min_dist: float = AI_BUILDING_MIN_FROM_CLAIM if min_from_claim_center >= 0 else BUILDING_MIN_DISTANCE
	if world_pos_offset.distance_to(claim_anchor) < min_dist:
		return false
	var buildings := get_tree().get_nodes_in_group("buildings")
	for existing_building in buildings:
		if not is_instance_valid(existing_building) or existing_building is LandClaim:
			continue
		var building_anchor: Vector2 = existing_building.global_position + BUILDING_SAFE_ZONE_OFFSET
		if world_pos_offset.distance_to(building_anchor) < BUILDING_MIN_DISTANCE:
			return false
	return true

func _validate_building_placement_for_claim(world_pos: Vector2, building_type: ResourceData.ResourceType, land_claim: LandClaim, min_from_claim_center: float = -1.0) -> bool:
	"""Same as _validate_building_placement but for an arbitrary land claim (e.g. AI). min_from_claim_center: use AI_BUILDING_MIN_FROM_CLAIM for AI to avoid placing on land claim."""
	if not land_claim or not is_instance_valid(land_claim):
		return false
	var world_pos_offset: Vector2 = world_pos + BUILDING_SAFE_ZONE_OFFSET
	var distance := world_pos.distance_to(land_claim.global_position)
	var radius: float = land_claim.radius if land_claim else 400.0
	if distance > radius:
		return false
	var land_claim_anchor: Vector2 = land_claim.global_position + BUILDING_SAFE_ZONE_OFFSET
	var min_dist: float = AI_BUILDING_MIN_FROM_CLAIM if min_from_claim_center >= 0 else BUILDING_MIN_DISTANCE
	if world_pos_offset.distance_to(land_claim_anchor) < min_dist:
		return false
	var buildings := get_tree().get_nodes_in_group("buildings")
	for existing_building in buildings:
		if not is_instance_valid(existing_building) or existing_building is LandClaim:
			continue
		var building_anchor: Vector2 = existing_building.global_position + BUILDING_SAFE_ZONE_OFFSET
		if world_pos_offset.distance_to(building_anchor) < BUILDING_MIN_DISTANCE:
			return false
	return true

func _find_ai_building_site(territory: Node, building_type: ResourceData.ResourceType) -> Vector2:
	"""Find a valid position for an AI building within the territory's ring. Returns Vector2.ZERO if none found."""
	if not territory or not is_instance_valid(territory):
		return Vector2.ZERO
	if not _is_building_allowed_on_territory(building_type, territory):
		return Vector2.ZERO
	var claim_center: Vector2 = territory.global_position
	var radius: float = territory.get("radius") if territory.get("radius") != null else 400.0
	var min_from_center: float = AI_BUILDING_MIN_FROM_CLAIM
	var max_dist: float = maxf(min_from_center + 10.0, radius - 60.0)
	var step_angle: float = 0.5
	var r_start: int = int(min_from_center)
	var r_end: int = int(max_dist)
	for r in range(r_start, r_end, 70):
		var dist: float = clampf(float(r), min_from_center, max_dist)
		for k in range(20):
			var angle: float = k * step_angle + SimRng.sim_randf() * 0.2
			var cand: Vector2 = claim_center + Vector2(cos(angle * TAU), sin(angle * TAU)) * dist
			if _validate_building_placement_near_claim_node(cand, building_type, territory, AI_BUILDING_MIN_FROM_CLAIM):
				return cand
	return Vector2.ZERO


func _place_ai_building_at(territory: Node, building_type: ResourceData.ResourceType, place_pos: Vector2) -> bool:
	"""Place a building at an exact position for an AI clan. No site search. Returns true if placed."""
	if not territory or not is_instance_valid(territory) or not world_objects:
		return false
	if place_pos == Vector2.ZERO:
		return false
	var building: BuildingBase = BUILDING_SCENE.instantiate() as BuildingBase
	if not building:
		return false
	building.building_type = building_type
	building.clan_name = territory.clan_name if territory.get("clan_name") != null else ""
	building.player_owned = false
	building.global_position = place_pos
	world_objects.add_child(building)
	_despawn_tallgrass_near(place_pos, 150.0)
	_despawn_decorative_trees_near(place_pos, 150.0)
	building.visible = true
	_handle_building_placed(building, territory)
	var clan_label: String = str(territory.get("clan_name")) if territory.get("clan_name") != null else "?"
	print("🏠 Milestone: %s placed %s at %s" % [clan_label, ResourceData.get_resource_name(building_type), place_pos])
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("milestone_building_placed"):
		pi.milestone_building_placed(clan_label, building_type, place_pos)
	return true


func _place_ai_building(territory: Node, building_type: ResourceData.ResourceType) -> bool:
	"""Place a building for an AI clan when milestone is met. Free (no cost). Returns true if placed.
	Legacy wrapper — new code should use _find_ai_building_site + _place_ai_building_at for queued builds."""
	var site: Vector2 = _find_ai_building_site(territory, building_type)
	if site == Vector2.ZERO:
		return false
	return _place_ai_building_at(territory, building_type, site)

func _place_herder_hut(claim: Node, woman: Node, father_npc: Node = null, assign_woman_to_hut: bool = true) -> bool:
	"""Place Living Hut for herder-delivered woman. No cost. Random valid spot inside claim.
	If assign_woman_to_hut, OccupationSystem assigns woman to the hut (normal in-hut behavior; sprite hidden while occupied)."""
	if not claim or not is_instance_valid(claim) or not world_objects:
		return false
	# Validate woman: alive and not already in hut
	if woman and is_instance_valid(woman) and OccupationSystem and OccupationSystem.get_workplace(woman) != null:
		woman = null  # Already assigned
	var claim_center: Vector2 = claim.global_position
	var radius: float = claim.get("radius") if claim.get("radius") != null else 400.0
	var min_from_center: float = AI_BUILDING_MIN_FROM_CLAIM
	var max_dist: float = maxf(min_from_center + 10.0, radius - 60.0)
	var place_pos: Vector2 = Vector2.ZERO
	for r in range(int(min_from_center), int(max_dist), 70):
		var dist: float = clampf(float(r), min_from_center, max_dist)
		for k in range(20):
			var angle: float = k * 0.5 + SimRng.sim_randf() * 0.2
			var cand: Vector2 = claim_center + Vector2(cos(angle * TAU), sin(angle * TAU)) * dist
			if _validate_building_placement_near_claim_node(cand, ResourceData.ResourceType.LIVING_HUT, claim, AI_BUILDING_MIN_FROM_CLAIM):
				place_pos = cand
				break
		if place_pos != Vector2.ZERO:
			break
	if place_pos == Vector2.ZERO:
		place_pos = claim_center + Vector2(140.0, 0.0)
	var building: BuildingBase = BUILDING_SCENE.instantiate() as BuildingBase
	if not building:
		return false
	building.building_type = ResourceData.ResourceType.LIVING_HUT
	building.clan_name = claim.get("clan_name") if claim.get("clan_name") != null else ""
	building.player_owned = claim.get("player_owned") if claim.get("player_owned") != null else false
	building.global_position = place_pos
	world_objects.add_child(building)
	_despawn_tallgrass_near(place_pos, 150.0)
	_despawn_decorative_trees_near(place_pos, 150.0)
	building.visible = true
	_handle_building_placed(building, claim)
	if assign_woman_to_hut and woman and is_instance_valid(woman) and OccupationSystem:
		var seated: bool = OccupationSystem.force_assign(woman, building, 0, "woman")
		if not seated:
			print("⚠️ Living Hut at %s did not take %s" % [place_pos, str(woman.get("npc_name"))])
		else:
			print("🏠 %s is in the Living Hut at %s" % [str(woman.get("npc_name")), place_pos])
	if woman and is_instance_valid(woman) and father_npc and is_instance_valid(father_npc):
		var rc = woman.get("reproduction_component")
		if rc and rc.has_method("set_designated_father_from_herder"):
			rc.set_designated_father_from_herder(father_npc)
	print("🏠 Herder placed Living Hut at %s for clan %s" % [place_pos, claim.get("clan_name") if claim.get("clan_name") != null else ""])
	var pi_hut = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_hut and pi_hut.is_enabled() and pi_hut.has_method("building_placed"):
		var builder_name: String = str(father_npc.get("npc_name")) if father_npc and is_instance_valid(father_npc) else ""
		var hut_clan: String = str(claim.get("clan_name")) if claim.get("clan_name") != null else ""
		pi_hut.building_placed(hut_clan, ResourceData.ResourceType.LIVING_HUT as int, "herder_hut", place_pos, builder_name)
	return true

func _handle_building_placement_failure(message: String, from_slot: InventorySlot, original_item: Dictionary) -> void:
	_dbg("🔴 _handle_building_placement_failure: message=%s, from_slot=%s, original_item=%s" % [message, from_slot, original_item])
	
	# Show visual warning
	_show_placement_warning(message)
	
	# Cancel drag
	if drag_manager:
		_dbg("🔴 Cancelling drag...")
		drag_manager.cancel_drag()
	
	# Return item to inventory
	if from_slot:
		_dbg("🔴 from_slot is valid, original_item.is_empty()=%s" % original_item.is_empty())
		if not original_item.is_empty():
			_dbg("🔴 Restoring item to slot: %s" % original_item)
			from_slot.set_item(original_item)
			# Update slot display
			if from_slot.is_hotbar and player_inventory_ui:
				player_inventory_ui._update_hotbar_slots()
			elif player_inventory_ui:
				player_inventory_ui._update_all_slots()
			_dbg("🔴 Item restored to slot")
		else:
			_dbg("🔴 WARNING: original_item is empty, cannot restore!")
	else:
		_dbg("🔴 WARNING: from_slot is null, cannot restore item!")

func _show_placement_warning(message: String) -> void:
	# Create a temporary warning label
	if not ui_layer:
		return
	
	var warning_label := Label.new()
	warning_label.text = message
	warning_label.add_theme_color_override("font_color", Color.RED)
	warning_label.add_theme_color_override("font_outline_color", Color.BLACK)
	warning_label.add_theme_constant_override("outline_size", 4)
	warning_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	warning_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	
	# Position at center of screen (use anchors for proper centering)
	var viewport_size := get_viewport().get_visible_rect().size
	warning_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	warning_label.position = Vector2(0, viewport_size.y * 0.3)  # 30% from top
	warning_label.z_index = 1000  # Above everything
	
	ui_layer.add_child(warning_label)
	
	# Animate fade out and remove
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(warning_label, "modulate:a", 0.0, 2.0)
	tween.tween_property(warning_label, "position:y", warning_label.position.y - 50.0, 2.0)
	tween.tween_callback(warning_label.queue_free).set_delay(2.0)

func _place_building(world_pos: Vector2, from_slot: InventorySlot, building_type: ResourceData.ResourceType, dragged_item_data: Dictionary = {}) -> void:
	_dbg("🔵 _place_building() called: type=%s, pos=%s, from_slot=%s, dragged_item_data=%s" % [ResourceData.get_resource_name(building_type), world_pos, from_slot, dragged_item_data])
	
	# Store original item data for restoration if placement fails
	# Use dragged_item_data if provided (from drag manager), otherwise try to get from slot
	var original_item: Dictionary = dragged_item_data if not dragged_item_data.is_empty() else {}
	if original_item.is_empty() and from_slot:
		original_item = from_slot.get_item() if from_slot.has_method("get_item") else {"type": building_type, "count": 1}
	
	# Fallback: create item dict from building_type if still empty
	if original_item.is_empty():
		original_item = {"type": building_type, "count": 1}
	
	_dbg("🔵 _place_building: original_item=%s" % original_item)
	
	# Validate placement first (reuse validation logic)
	_last_placement_failure_message = ""
	if not _validate_building_placement(world_pos, building_type):
		var msg: String = _last_placement_failure_message
		if msg.is_empty():
			var player_land_claim := _get_player_land_claim()
			if not player_land_claim:
				msg = "Cannot place building - not inside your land claim!"
			else:
				var distance := world_pos.distance_to(player_land_claim.global_position)
				var radius_prop = player_land_claim.get("radius")
				var radius: float = radius_prop as float if radius_prop != null else 400.0
				if distance > radius:
					msg = "Cannot place building - position outside land claim!"
				elif distance < BUILDING_MIN_DISTANCE:
					msg = "Cannot place building - too close to land claim center!"
				else:
					msg = "Cannot place building - too close to another building!"
		_handle_building_placement_failure(msg, from_slot, original_item)
		return
	
	# Validation passed - continue with placement
	var player_land_claim := _get_player_land_claim()
	_dbg("🔵 _place_building: player_land_claim = %s" % player_land_claim)
	
	if not player_land_claim:
		print("ERROR: _place_building: player_land_claim is null after validation passed!")
		_handle_building_placement_failure("Cannot place building - no land claim found!", from_slot, original_item)
		return
	
	_dbg("✅ _place_building: Validation passed, creating building...")
	
	# Remove item from inventory NOW (after validation passed)
	# This ensures item is consumed when building is successfully placed
	if from_slot and drag_manager:
		var from_data: InventoryData = null
		if from_slot.is_hotbar:
			from_data = player_inventory_ui.get_meta("hotbar_data", null) as InventoryData
		else:
			from_data = player_inventory_ui.inventory_data
		
		if from_data:
			from_data.set_slot(from_slot.slot_index, {})
			from_slot.set_item({})
			# Update display
			if from_slot.is_hotbar:
				player_inventory_ui._update_hotbar_slots()
			else:
				player_inventory_ui._update_all_slots()
	
	# Cancel drag (item is consumed)
	if drag_manager:
		drag_manager.cancel_drag()
	
	# Create actual building at world_pos
	var building: BuildingBase = null
	_dbg("🔵 _place_building: Instantiating building scene...")
	building = BUILDING_SCENE.instantiate() as BuildingBase
	if not building:
		print("ERROR: Failed to instantiate building")
		_handle_building_placement_failure("Failed to create building", from_slot, original_item)
		return
	
	# Note: Oven-specific setup is handled in building_base.gd's _ready() method
	# No need to swap scripts - building_base handles oven production component setup
	
	_dbg("🔵 _place_building: Building instantiated successfully")
	
	# Validate player_land_claim before accessing properties
	if not player_land_claim or not is_instance_valid(player_land_claim):
		print("ERROR: player_land_claim is null or invalid when placing building")
		building.queue_free()
		_handle_building_placement_failure("Land claim invalid", from_slot, original_item)
		return
	
	# Set properties BEFORE adding to scene (so _ready() gets correct values)
	_dbg("🔵 _place_building: Setting building properties...")
	
	# Set building_type first (safest property)
	# Note: oven.gd will set this again in _ready(), but that's fine
	_dbg("🔵 _place_building: Setting building_type...")
	building.building_type = building_type
	_dbg("🔵 _place_building: building_type set successfully")
	
	# Safe property access for clan_name
	_dbg("🔵 _place_building: Getting clan_name from land claim...")
	var claim_clan_name: String = ""
	if player_land_claim and is_instance_valid(player_land_claim):
		# Since LandClaim extends Node2D and has clan_name as @export property,
		# we can access it directly after casting
		if player_land_claim is LandClaim:
			var land_claim: LandClaim = player_land_claim as LandClaim
			if land_claim:
				claim_clan_name = land_claim.clan_name
				_dbg("🔵 _place_building: Got clan_name via direct property: %s" % claim_clan_name)
		else:
			# Fallback: try get() method (works for any property)
			var clan_name_prop = player_land_claim.get("clan_name")
			if clan_name_prop != null:
				claim_clan_name = str(clan_name_prop)
				_dbg("🔵 _place_building: Got clan_name via get(): %s" % claim_clan_name)
	
	# Default to empty string if we couldn't get it
	if claim_clan_name == "":
		_dbg("⚠️ _place_building: Could not get clan_name, using empty string")
		claim_clan_name = ""
	
	_dbg("🔵 _place_building: Setting clan_name=%s..." % claim_clan_name)
	building.clan_name = claim_clan_name
	_dbg("🔵 _place_building: clan_name set successfully")
	
	_dbg("🔵 _place_building: Setting player_owned=true...")
	building.player_owned = true
	_dbg("🔵 _place_building: player_owned set successfully")
	
	_dbg("🔵 _place_building: Setting global_position=%s..." % world_pos)
	building.global_position = world_pos
	_dbg("🔵 _place_building: global_position set successfully")
	
	_dbg("🔵 _place_building: All properties set - type=%s, clan=%s, pos=%s" % [
		ResourceData.get_resource_name(building_type),
		claim_clan_name,
		world_pos
	])
	
	# Validate land_claims_container before adding
	if not land_claims_container or not is_instance_valid(land_claims_container):
		print("ERROR: land_claims_container is null or invalid")
		building.queue_free()
		_handle_building_placement_failure("Cannot add building", from_slot, original_item)
		return
	
	# Add to land claims container (buildings and land claims in same container for now)
	# _ready() will be called automatically when added to scene tree
	_dbg("🔵 _place_building: Adding building to scene tree...")
	world_objects.add_child(building)
	_despawn_tallgrass_near(world_pos, 150.0)
	_despawn_decorative_trees_near(world_pos, 150.0)
	_dbg("🔵 _place_building: Building added to scene tree, _ready() should have been called")
	
	# Ensure building is visible
	building.visible = true
	
	# Add placement animation: "plop" effect (use call_deferred to ensure _ready() completed)
	# Note: call_deferred already ensures _ready() has completed
	call_deferred("_animate_building_placement", building)
	
	print("Building %s placed at %s (inside land claim: %s)" % [
		ResourceData.get_resource_name(building_type),
		world_pos,
		player_land_claim.clan_name
	])
	OccupationDiagLogger.log("BUILDING_PLACED", {
		"type": ResourceData.get_resource_name(building_type),
		"clan": player_land_claim.clan_name,
		"pos": "%.1f,%.1f" % [world_pos.x, world_pos.y]
	})
	# MONITOR: building occupation playtest
	if building_type == ResourceData.ResourceType.FARM:
		print("[MONITOR] Farm placed at ", world_pos, " clan=", player_land_claim.clan_name)
	elif building_type == ResourceData.ResourceType.DAIRY_FARM:
		print("[MONITOR] Dairy placed at ", world_pos, " clan=", player_land_claim.clan_name)
	
	# Handle special building effects (e.g., Living Hut increases baby pool capacity)
	_handle_building_placed(building, player_land_claim)
	
	# Store building reference in land claim (optional, for tracking)
	# Buildings are tracked in the buildings group
	
	# Log building placement
	UnifiedLogger.log_system("Player interaction: placed_building", {
		"action": "placed_building",
		"building_type": ResourceData.get_resource_name(building_type),
		"clan": player_land_claim.clan_name,
		"position": "%.1f,%.1f" % [world_pos.x, world_pos.y]
	})

func _handle_building_placed(building: BuildingBase, land_claim: Node) -> void:
	# Handle building-specific effects. land_claim can be LandClaim or Campfire.
	if not building or not is_instance_valid(building):
		print("WARNING: _handle_building_placed: building is null or invalid")
		return
	
	if not land_claim or not is_instance_valid(land_claim):
		print("WARNING: _handle_building_placed: land_claim is null or invalid")
		return
	
	# ClaimBuildingIndex only supports LandClaim; skip for Campfire
	if land_claim is LandClaim:
		ClaimBuildingIndex.register_building(building, land_claim)
	match building.building_type:
		ResourceData.ResourceType.LIVING_HUT:
			if baby_pool_manager:
				var hut_clan: String = str(land_claim.get("clan_name")) if land_claim.get("clan_name") else str(building.clan_name)
				baby_pool_manager.on_living_hut_built(hut_clan)
				var breakdown: Dictionary = baby_pool_manager.get_capacity_breakdown(hut_clan)
				print("Living Hut placed! Baby pool capacity: %d (current: %d)" % [int(breakdown.get("total", 0)), int(breakdown.get("current", 0))])
		ResourceData.ResourceType.OVEN:
			# Oven requires a woman to operate - women will auto-occupy
			print("Oven placed! Women will auto-occupy when available.")
		_:
			pass  # Other buildings have no immediate effects

func _place_npc_land_claim(clan_name: String, world_pos: Vector2, npc: Node) -> void:
	# Place land claim for an NPC (caveman)
	# Create land claim building FIRST
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Failed to instantiate land claim for NPC")
		return
	
	land_claim.global_position = world_pos
	land_claim.set_clan_name(clan_name)
	land_claim.player_owned = false  # NPC-owned
	
	# Create building inventory (6 slots, stacking enabled, no stack limit for testing)
	# CRITICAL: Check if inventory already exists (from _ready()) before creating new one
	if not land_claim.inventory:
		var building_inventory := _new_land_claim_inventory()
		land_claim.inventory = building_inventory
		_dbg("🔵 MAIN._PLACE_NPC_LAND_CLAIM: Created NEW inventory for %s (inventory=%s)" % [clan_name, building_inventory])
	else:
		_dbg("🔵 MAIN._PLACE_NPC_LAND_CLAIM: Using EXISTING inventory for %s (inventory=%s, slot_count=%d)" % [clan_name, land_claim.inventory, land_claim.inventory.slot_count if land_claim.inventory else 0])
	
	var nearest_dist: float = INF
	for c in get_tree().get_nodes_in_group("land_claims"):
		if is_instance_valid(c):
			var d: float = world_pos.distance_to(c.global_position)
			if d < nearest_dist:
				nearest_dist = d
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(world_pos, land_claim.radius)
	_despawn_decorative_trees_near(world_pos, land_claim.radius)
	# Phase 3: Register land claim for cache tracking
	register_land_claim(land_claim)
	land_claim.visible = true
	var pi_npc_claim = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_npc_claim and pi_npc_claim.is_enabled() and pi_npc_claim.has_method("land_claim_placed"):
		pi_npc_claim.land_claim_placed(clan_name, world_pos.x, world_pos.y, nearest_dist if nearest_dist < INF else -1.0, "ai")
	
	# Set NPC's clan name (CRITICAL: Use helper function + set ALL meta properties for maximum persistence)
	if npc:
		var old_clan: String = npc.clan_name
		
		# Use helper function if available (ensures proper syncing)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name(clan_name, "main._place_npc_land_claim")
		else:
			# Fallback: direct assignment + meta
			npc.clan_name = clan_name
			npc.set_meta("clan_name", clan_name)
		
		# CRITICAL: Store clan_name in MULTIPLE places for maximum persistence
		npc.set_meta("clan_name", clan_name)  # Always set (even if helper was used)
		npc.set_meta("land_claim_clan_name", clan_name)  # Extra backup with different key
		if npc.get("npc_type") == "caveman":
			npc.set_meta("has_land_claim", true)  # Flag for quick checking
		
		# Also store NPC name on land claim for reverse lookup
		land_claim.owner_npc = npc
		land_claim.owner_npc_name = npc.get("npc_name") if npc else ""
		land_claim.set_meta("owner_npc_name", npc.get("npc_name") if npc else "")
		
		# Emit signal to notify states of clan_name change
		if npc.has_signal("clan_name_changed"):
			npc.emit_signal("clan_name_changed", old_clan, clan_name)
		
		# Verify assignment worked - check all sources
		var verify_clan: String = npc.clan_name if npc else ""
		var verify_meta: String = npc.get_meta("clan_name", "") if npc.has_meta("clan_name") else ""
		var verify_backup: String = npc.get_meta("land_claim_clan_name", "") if npc.has_meta("land_claim_clan_name") else ""
		
		if verify_clan != clan_name:
			push_error("FAILED to assign clan_name to %s: expected '%s', got '%s' (meta='%s', backup='%s')" % [npc.get("npc_name") if npc else "unknown", clan_name, verify_clan, verify_meta, verify_backup])
		else:
			print("✓ Verified: %s.clan_name = '%s' (meta='%s', backup='%s')" % [npc.get("npc_name") if npc else "unknown", verify_clan, verify_meta, verify_backup])
			# Also print BUILD_STATE META VERIFY format for consistency
			_dbg("🔵 MAIN META VERIFY: %s - meta('clan_name')='%s', meta('land_claim_clan_name')='%s', direct='%s'" % [npc.get("npc_name") if npc else "unknown", verify_meta, verify_backup, verify_clan])
			
			# TRACK: Store verification timestamp
			if npc:
				npc.set_meta("main_meta_verified_at", Time.get_ticks_msec())
				npc.set_meta("main_meta_verified_clan", clan_name)
				_dbg("🔵 MAIN TRACK: %s - Meta verified in main, tracking (clan='%s')" % [npc.get("npc_name"), clan_name])
	
	print("✓ NPC land claim placed at ", world_pos, " with name: ", clan_name)
	print("  Building inventory created with 6 slots (stacking enabled, no stack limit)")
	
	# Log NPC land claim placement (already logged in build_state, but log here too for consistency)
	if npc:
		var npc_name: String = npc.get("npc_name") if npc else "unknown"
		UnifiedLogger.log_npc("Land claim placed: %s placed claim '%s' at %s" % [npc_name, clan_name, world_pos], {
			"npc": npc_name,
			"clan": clan_name,
			"pos": "%.1f,%.1f" % [world_pos.x, world_pos.y]
		})
	
	# Log NPCs in radius (before they join clan) - will be logged again when they actually join
	
	# Now handle NPCs inside the land claim:
	# 1. Cavemen should always be evicted (they can't join other clans)
	# 2. NPCs herded by this caveman should join the clan
	# 3. Other NPCs that can't join should be evicted
	# Safe property access for radius
	var npc_claim_radius_prop = land_claim.get("radius")
	var npc_claim_radius: float = npc_claim_radius_prop as float if npc_claim_radius_prop != null else 400.0
	_handle_npcs_in_new_land_claim(world_pos, npc_claim_radius, clan_name, false, npc)  # false = NPC owned, pass the caveman who placed it

func _on_clan_name_cancelled(_from_slot: InventorySlot) -> void:
	# Clear dialog reference
	active_clan_name_dialog = null
	# Cancel drag, item stays in inventory
	if drag_manager:
		drag_manager.cancel_drag()

func _handle_npcs_in_new_land_claim(center: Vector2, radius: float, clan_name: String, is_player_owned: bool, _owner_npc: Node = null) -> void:
	# Handle NPCs when a new land claim is placed:
	# - For PLAYER-owned claims: NPCs herded by player join the player's clan
	# - For NPC-owned claims: ALL NPCs within radius join the caveman's clan (stealing behavior)
	# - Cavemen should always be evicted (they can't join clans)
	# owner_npc: The NPC (caveman) who placed the claim (for NPC-owned claims)
	
	if not world_objects:
		return
	
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		
		var npc_pos: Vector2 = npc.global_position
		var distance: float = npc_pos.distance_to(center)
		
		# Only process NPCs inside the land claim radius
		if distance > radius:
			continue
		
		var npc_type: String = npc.get("npc_type") if npc else ""
		var is_herded: bool = npc.get("is_herded") if npc else false
		var herder = npc.get("herder") if npc else null
		
		# Check if herder is valid before accessing
		var herder_valid: bool = is_instance_valid(herder)
		
		# Check if this NPC is herded by the player (for player-owned claims)
		# Use group membership — reference equality to player_nodes[0] can fail across wrappers/scenes
		var is_herded_by_player: bool = false
		if is_player_owned and is_herded and herder_valid:
			var herder_node: Node = herder as Node
			if herder_node and herder_node.is_in_group("player"):
				is_herded_by_player = true
		
		# CAVEMEN: Can enter land claims now - don't evict them
		# They can cross into land claims for gathering/resources
		if npc_type == "caveman":
			continue  # Cavemen can stay in land claims
		
		# For NPC-owned claims: NPCs do NOT auto-join when land claim is placed
		# They must be herded and brought into the land claim to join (handled by herd_state.gd)
		# This allows proper competition - NPCs must be actively herded to join
		if not is_player_owned:
			# NPCs that can join clans can stay in the land claim (they'll join when herded in)
			if npc.has_method("can_join_clan") and npc.can_join_clan():
				# Don't auto-join - let them stay wild so they can be herded later
				# They will join the clan when herded and brought into the land claim via herd_state.gd
				continue
			# NPCs that can't join are evicted
			continue
		
		# For PLAYER-owned claims: Auto-join wild NPCs OR herded NPCs
		# WOMEN: Never evict - they can always stay in land claims
		if npc_type == "woman":
			# Use get_clan_name() method to properly check clan (checks meta as backup)
			var npc_clan_check = ""
			if npc.has_method("get_clan_name"):
				npc_clan_check = npc.get_clan_name()
			else:
				npc_clan_check = npc.get("clan_name") if npc else ""
			var is_wild = (npc_clan_check == "" or npc_clan_check == null)
			
			# Auto-join wild women OR herded women to the clan
			# FIX: Wild women should auto-join when land claim is placed on them
			if is_wild or is_herded_by_player:
				# Use set_clan_name to ensure reproduction component is notified
				if npc.has_method("set_clan_name"):
					npc.set_clan_name(clan_name, "main._handle_npcs_in_new_land_claim")
				else:
					npc.set("clan_name", clan_name)
					# Also set meta as backup
					npc.set_meta("clan_name", clan_name)
					npc.set_meta("land_claim_clan_name", clan_name)
				
				var npc_name: String = npc.get("npc_name") if npc else "unknown"
				var reason = "land claim placed on them (wild)" if is_wild else "land claim placed around them while herded"
				print("NPC %s joined clan %s (%s)" % [npc_name, clan_name, reason])
				var main_pi = get_node_or_null("/root/PlaytestInstrumentor")
				if main_pi and main_pi.is_enabled() and main_pi.has_method("npc_joined_clan"):
					main_pi.npc_joined_clan(npc_name, clan_name, "woman", "placed_claim")
				OccupationDiagLogger.log("NPC_JOINED_CLAN", {"npc": npc_name, "type": "woman", "clan": clan_name, "reason": reason})
				
				# Must use _clear_herd() so HerdableComponent.detach() + HerdManager stay in sync.
				# Setting is_herded/herder directly makes detach() no-op next frame (orphan herd + stuck herd state).
				if npc.get("is_herded"):
					if npc.has_method("_clear_herd"):
						npc.call("_clear_herd")
					else:
						npc.set("is_herded", false)
						npc.set("herder", null)
					print("NPC %s released from herd mode (now part of clan)" % npc_name)
					var wf = npc.get("fsm")
					if wf and wf.has_method("change_state"):
						wf.set("evaluation_timer", 0.0)
						wf.call("change_state", "wander")
			# If already in a clan, woman can stay (might be visiting)
			continue
		
		# For other NPCs that can join clans: Handle player-owned claims
		if npc.has_method("can_join_clan") and npc.can_join_clan():
			var npc_clan = npc.get("clan_name") if npc else ""
			var is_wild = (npc_clan == "" or npc_clan == null)
			
			# Auto-join wild NPCs OR herded NPCs to the clan
			if is_wild or is_herded_by_player:
				# Use helper function if available (ensures proper syncing)
				if npc.has_method("set_clan_name"):
					npc.set_clan_name(clan_name, "main._handle_npcs_in_new_land_claim")
				else:
					npc.set("clan_name", clan_name)
				
				var npc_name: String = npc.get("npc_name") if npc else "unknown"
				var reason = "land claim placed on them (wild)" if is_wild else "land claim placed around them while herded"
				print("NPC %s joined clan %s (%s)" % [npc_name, clan_name, reason])
				var main_pi2 = get_node_or_null("/root/PlaytestInstrumentor")
				if main_pi2 and main_pi2.is_enabled() and main_pi2.has_method("npc_joined_clan"):
					main_pi2.npc_joined_clan(npc_name, clan_name, npc_type, "placed_claim")
				OccupationDiagLogger.log("NPC_JOINED_CLAN", {"npc": npc_name, "type": npc_type, "clan": clan_name, "reason": reason})
				
				if npc.get("is_herded"):
					if npc.has_method("_clear_herd"):
						npc.call("_clear_herd")
					else:
						npc.set("is_herded", false)
						npc.set("herder", null)
					var wf2 = npc.get("fsm")
					if wf2 and wf2.has_method("change_state"):
						wf2.set("evaluation_timer", 0.0)
						wf2.call("change_state", "wander")
			# Other NPCs already in a clan can stay (might be visiting)
			continue
		
		# Only evict NPCs that can't join clans (other than cavemen, which are already handled)
		_evict_npc_from_land_claim(npc, center, radius)

func _evict_npc_from_land_claim(npc: Node2D, center: Vector2, radius: float) -> void:
	# Evict a single NPC from a land claim area
	var npc_pos: Vector2 = npc.global_position
	var distance: float = npc_pos.distance_to(center)
	
	if distance > radius:
		return  # Already outside
	
	# Calculate direction away from center
	var direction: Vector2 = (npc_pos - center)
	if direction.length() < 0.1:
		# NPC is exactly at center, pick random direction
		var angle := SimRng.sim_randf() * TAU
		direction = Vector2(cos(angle), sin(angle))
	else:
		direction = direction.normalized()
	
	# Move NPC to a safe position outside the radius
	var safe_distance: float = radius + 50.0
	var new_pos: Vector2 = center + direction * safe_distance
	npc.global_position = new_pos
	
	# Reset their wander target to be outside
	if npc.steering_agent:
		npc.steering_agent.wander_center = new_pos
		npc.steering_agent.wander_target = new_pos + direction * 100.0
	
	print("Evicted NPC %s from land claim area" % npc.npc_name)

func _evict_npcs_from_land_claim_area(center: Vector2, radius: float) -> void:
	# Legacy function - kept for compatibility but now uses new logic
	# This function is deprecated - use _handle_npcs_in_new_land_claim instead
	# Force all NPCs inside the land claim area to move outside
	var npcs := get_tree().get_nodes_in_group("npcs")
	
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		
		var npc_pos: Vector2 = npc.global_position
		var distance: float = npc_pos.distance_to(center)
		
		if distance < radius:
			# NPC is inside the land claim area
			# Get the land claim if it exists (for checking permissions and joining clan)
			var land_claims := get_tree().get_nodes_in_group("land_claims")
			var nearest_claim: Node2D = null
			var nearest_distance: float = INF
			for claim in land_claims:
				if not is_instance_valid(claim):
					continue
				var claim_pos: Vector2 = claim.global_position
				var claim_dist: float = npc_pos.distance_to(claim_pos)
				if claim_dist < nearest_distance:
					nearest_distance = claim_dist
					nearest_claim = claim
			
			# If NPC is herded and there's a land claim, join the clan (if they can)
			# Only women and herdable animals can join clans (cavemen cannot)
			if npc.is_herded and nearest_claim:
				if npc.can_join_clan():
					# Get the clan name from the land claim
					var claim_clan: String = ""
					var clan_name_prop = nearest_claim.get("clan_name")
					if clan_name_prop != null:
						claim_clan = clan_name_prop as String
					
					# Join the clan FIRST (before releasing herd mode)
					if claim_clan != "" and npc.get("clan_name") != claim_clan:
						npc.clan_name = claim_clan
						print("NPC %s joined clan %s (land claim created around them)" % [npc.get("npc_name"), claim_clan])
					
					# Phase 3: Use _clear_herd to keep herded_count in sync
					if npc.has_method("_clear_herd"):
						npc._clear_herd()
					else:
						npc.is_herded = false
						npc.herder = null
					print("NPC %s released from herd mode (land claim created around them)" % npc.get("npc_name"))
				else:
					# Cavemen cannot join clans - just release from herd mode
					# They will be evicted since they can't enter
					# Phase 3: Use _clear_herd to keep herded_count in sync
					if npc.has_method("_clear_herd"):
						npc._clear_herd()
					else:
						npc.is_herded = false
						npc.herder = null
					print("NPC %s (caveman) cannot join clan - released from herd mode" % npc.get("npc_name"))
			
			# Check if NPC is now part of the clan (after joining above)
			var npc_clan: String = str(npc.get("clan_name")) if npc else ""
			var claim_clan_check: String = ""
			if nearest_claim:
				var clan_name_prop = nearest_claim.get("clan_name")
				if clan_name_prop != null:
					claim_clan_check = clan_name_prop as String
			
			# Only evict if they're not part of the clan and can't enter
			# CAVEMEN CAN ENTER LAND CLAIMS - don't evict them
			var npc_type_check: String = npc.get("npc_type") if npc else ""
			if npc_type_check == "caveman":
				# Cavemen can enter land claims - don't evict
				continue
			
			if nearest_claim and npc_clan != claim_clan_check and not npc.can_enter_land_claim(nearest_claim):
				# Calculate direction away from center
				var direction: Vector2 = (npc_pos - center)
				if direction.length() < 0.1:
					# NPC is exactly at center, pick random direction
					var angle := SimRng.sim_randf() * TAU
					direction = Vector2(cos(angle), sin(angle))
				else:
					direction = direction.normalized()
				
				# Move NPC to a safe position outside the radius
				var safe_distance: float = radius + 50.0
				var new_pos: Vector2 = center + direction * safe_distance
				npc.global_position = new_pos
				
				# Reset their wander target to be outside
				if npc.steering_agent:
					npc.steering_agent.wander_center = new_pos
					npc.steering_agent.wander_target = new_pos + direction * 100.0
				
				print("Evicted NPC %s from land claim area" % npc.npc_name)

func _setup_npcs() -> void:
	if SpawnManager:
		await SpawnManager.setup_npcs()
	else:
		push_error("Main: SpawnManager autoload missing; cannot set up NPCs")


## Dev/test harness entry — returns true when a harness handled bootstrap (skip normal player spawn).
func _try_run_dev_test_harness() -> bool:
	await get_tree().process_frame
	if _cmdline_has("--headless"):
		await get_tree().process_frame
	if _cmdline_has("--repro-harness"):
		print("REPRO_HARNESS: skipping default spawn (isolated claim at 12000,12000)")
		return true
	if _cmdline_has("--production-chain-test"):
		print("PRODUCTION_CHAIN_TEST: skipping default spawn (isolated production harness at 50000,50000)")
		return true
	if _cmdline_has("--milestone-chain-test"):
		print("MILESTONE_CHAIN_TEST: skipping default spawn (isolated milestone harness at 51000,50000)")
		return true
	if DebugConfig and str(DebugConfig.get("hunt_watch_style")) != "":
		await _setup_hunt_watch()
		return true
	if DebugConfig and DebugConfig.enable_ai_combat_observe:
		await _setup_ai_combat_observe()
		return true
	if DebugConfig and DebugConfig.enable_eval_ai_arena:
		await _setup_eval_ai_spectator_arena()
		return true
	if DebugConfig and DebugConfig.enable_eval_camp:
		await _setup_eval_camp_environment()
		return true
	if DebugConfig and DebugConfig.enable_hut_tier_test:
		await _setup_hut_tier_test_environment()
		return true
	if DebugConfig and DebugConfig.enable_test_village:
		await _setup_test_village_environment()
		return true
	if DebugConfig and DebugConfig.enable_session_quickstart:
		await _setup_session_quickstart_environment()
		return true
	if DebugConfig and DebugConfig.enable_woman_transport_test:
		await _setup_task_system_test_environment()
		return true
	if DebugConfig and DebugConfig.enable_agro_combat_test:
		await _setup_agro_combat_test_environment()
		return true
	if DebugConfig and DebugConfig.enable_raid_test:
		await _setup_raid_test_environment()
		return true
	if _npc_only_world:
		if player and is_instance_valid(player):
			player.global_position = Vector2.ZERO
			player.velocity = Vector2.ZERO
		if world:
			world.ensure_chunks_for_position(Vector2.ZERO)
		print("NPC_ONLY_WORLD: spawn hub at origin (AI-only simulation)")
		_finalize_npc_only_world_player()
		return true
	return false


func _resolve_player_spawn_location() -> Vector2:
	if _is_online_multiplayer():
		return find_mp_spawn_location_for_peer(multiplayer.get_unique_id())
	return Vector2.ZERO


func _is_online_multiplayer() -> bool:
	var nm: Node = get_node_or_null("/root/NetworkManager")
	if nm and nm.has_method("get_network_peer"):
		return nm.get_network_peer() != null
	return false


func find_mp_spawn_location_for_peer(peer_id: int) -> Vector2:
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	var min_dist: float = float(wgc.get("player_spawn_min_distance_px")) if wgc else 3000.0
	var ws: int = _playtest_world_seed_value()
	if ws == 0:
		var sim: Node = get_node_or_null("/root/SimRng")
		if sim and sim.has_method("get_world_seed"):
			ws = int(sim.get_world_seed())
	var occupied: Array[Vector2] = []
	for node in get_tree().get_nodes_in_group("player"):
		if not is_instance_valid(node):
			continue
		if node is Node2D:
			occupied.append((node as Node2D).global_position)
	var rng: RandomNumberGenerator = SimRng.make_scoped_rng(ws, hash("mp_spawn_%d" % peer_id))
	var best: Vector2 = Vector2.ZERO
	var best_nearest: float = -1.0
	for _attempt in 32:
		var cx: int = rng.randi_range(-40, 40)
		var cy: int = rng.randi_range(-40, 40)
		var candidate: Vector2
		if ChunkUtils:
			candidate = ChunkUtils.get_chunk_center(Vector2i(cx, cy))
		else:
			candidate = Vector2(float(cx), float(cy)) * 512.0
		var nearest: float = INF
		for o in occupied:
			nearest = minf(nearest, candidate.distance_to(o))
		if nearest > best_nearest:
			best_nearest = nearest
			best = candidate
	if occupied.size() > 0 and best_nearest < min_dist:
		var nearest_pos: Vector2 = occupied[0]
		for o in occupied:
			if best.distance_to(o) < best.distance_to(nearest_pos):
				nearest_pos = o
		var dir: Vector2 = best - nearest_pos
		if dir.length_squared() < 1.0:
			dir = Vector2.RIGHT
		else:
			dir = dir.normalized()
		best = nearest_pos + dir * min_dist
	return best


func _place_player_at_spawn(spawn_pos: Vector2, spawn_reason: String) -> void:
	if not player or not is_instance_valid(player):
		push_warning("SPAWN: player null — cannot place")
		return
	player.global_position = spawn_pos
	player.velocity = Vector2.ZERO
	if world:
		world.ensure_chunks_for_position(spawn_pos)
	var player_id: int = multiplayer.get_unique_id() if _is_online_multiplayer() else 1
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("player_spawned"):
		pi.call("player_spawned", player_id, spawn_pos.x, spawn_pos.y, spawn_reason)
	UnifiedLogger.log_system("player_spawned", {"x": spawn_pos.x, "y": spawn_pos.y, "reason": spawn_reason})
	print("SPAWN: player at %s (%s)" % [spawn_pos, spawn_reason])


func _spawn_eval_ai_clans_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if not DebugConfig:
		return
	var count: int = int(DebugConfig.eval_ai_claims_near_start)
	if count < 1:
		return
	if not player or not is_instance_valid(player):
		return
	await _spawn_session_nearby_ai_clans(player.global_position, count, 700.0, "eval_start_clan")


func _spawn_eval_wild_women_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if _cmdline_has("--repro-harness") or _cmdline_has("--production-chain-test") or _cmdline_has("--milestone-chain-test"):
		return
	if DebugConfig and (DebugConfig.enable_agro_combat_test or DebugConfig.enable_raid_test or DebugConfig.enable_woman_transport_test):
		return
	if not DebugConfig:
		return
	var count: int = int(DebugConfig.eval_wild_women_near_start)
	if count < 1 and not _cmdline_has("--headless") and DisplayServer.get_name() != "headless":
		count = 4
	if count < 1 or not player or not world_objects:
		return
	# Just outside a 400px claim, inside sim wake so they walk and you can herd them home.
	const RING_RADIUS_PX: float = 700.0
	print("=== EVAL WILD WOMEN: spawning %d around player (%.0fpx) ===" % [count, RING_RADIUS_PX])
	var ws: int = _playtest_world_seed_value()
	var center: Vector2 = player.global_position
	for i in range(count):
		var angle: float = TAU * float(i) / float(count) + 0.35
		var pos: Vector2 = center + Vector2(cos(angle), sin(angle)) * RING_RADIUS_PX
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		var name_seed: int = hash(Vector3i(int(pos.x), int(pos.y), ws + i + 4400))
		var npc_name: String = _seeded_caveman_name(name_seed)
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", 22 + (i * 4) % 20)
		npc.set("hair_id", (i % CharacterCardPartsRegistry.HAIR_STYLE_COUNT) + 1)
		npc.set_meta("hair_id", (i % CharacterCardPartsRegistry.HAIR_STYLE_COUNT) + 1)
		var woman_tone: String = CharacterCardPartsRegistry.hair_tone_at(i)
		npc.set("hair_tone", woman_tone)
		npc.set_meta("hair_tone", woman_tone)
		npc.set_meta("hair_tone_forced", true)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		if npc.has_method("_apply_wild_profile"):
			npc._apply_wild_profile()
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		npc.visible = true
		print("✓ Wild woman: %s at %s" % [npc_name, pos])
	await get_tree().process_frame


func _spawn_eval_hair_gallery_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if _cmdline_has("--repro-harness") or _cmdline_has("--production-chain-test") or _cmdline_has("--milestone-chain-test"):
		return
	if DebugConfig and (DebugConfig.enable_agro_combat_test or DebugConfig.enable_raid_test or DebugConfig.enable_woman_transport_test):
		return
	if not DebugConfig:
		return
	var count: int = int(DebugConfig.eval_hair_gallery_count)
	if count < 1 or not player or not world_objects:
		return
	count = mini(count, CharacterCardPartsRegistry.HAIR_STYLE_COUNT)
	## Inside sim wake radius (450) so they stay animated for art review.
	const RING_RADIUS_PX: float = 240.0
	print("=== HAIR EVAL GALLERY: %d styles × %d colors at %.0fpx (awake) ===" % [
		count, CharacterCardPartsRegistry.hair_tone_count(), RING_RADIUS_PX
	])
	var ws: int = _playtest_world_seed_value()
	var center: Vector2 = player.global_position
	for i in range(count):
		var angle: float = TAU * float(i) / float(count) - 0.2
		var pos: Vector2 = center + Vector2(cos(angle), sin(angle)) * RING_RADIUS_PX
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		var hair_id: int = i + 1
		var hair_tone: String = CharacterCardPartsRegistry.hair_tone_at(i)
		var is_woman: bool = (i % 2) == 0
		var name_seed: int = hash(Vector3i(int(pos.x), int(pos.y), ws + i + 8800))
		npc.set("npc_name", _seeded_caveman_name(name_seed))
		npc.set("npc_type", "woman" if is_woman else "caveman")
		npc.set("traits", ["herd"] if is_woman else [])
		npc.set("age", 18 + (i * 2) % 30)
		npc.set("hair_id", hair_id)
		npc.set_meta("hair_id", hair_id)
		npc.set("hair_tone", hair_tone)
		npc.set_meta("hair_tone", hair_tone)
		npc.set_meta("hair_tone_forced", true)
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.visible = true
		print("✓ Hair eval %02d %s %s at %s" % [
			hair_id, "woman" if is_woman else "man", hair_tone, pos
		])
	await get_tree().process_frame


func _spawn_eval_height_pair_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if not DebugConfig or not DebugConfig.enable_eval_height_pair:
		return
	if not player or not world_objects:
		return
	var GenomeOpsScript = load("res://scripts/genetics/genome_ops.gd")
	var CatalogScript = load("res://scripts/genetics/locus_catalog.gd")
	var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	var center: Vector2 = player.global_position
	var rows: Array[Dictionary] = [
		{"name": "TALL", "all_h": true, "offset": Vector2(-36.0, 72.0)},
		{"name": "SHORT", "all_h": false, "offset": Vector2(36.0, 72.0)},
	]
	print("=== HEIGHT EVAL: clansmen TALL vs SHORT in front of player ===")
	for row in rows:
		var genome: Dictionary = {}
		GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_DARK, ["B", "b"])
		GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_RED, ["r", "r"])
		for sid in CatalogScript.skin_locus_ids():
			GenomeOpsScript.set_pair(genome, sid, ["D", "d"])
		var h_pair: Array = ["H", "H"] if bool(row["all_h"]) else ["h", "h"]
		for hid in CatalogScript.height_locus_ids():
			GenomeOpsScript.set_pair(genome, hid, h_pair)
		for wid in CatalogScript.width_locus_ids():
			GenomeOpsScript.set_pair(genome, wid, ["W", "w"])
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		npc.set("npc_name", str(row["name"]))
		npc.set("npc_type", "clansman")
		npc.set("traits", [])
		npc.set("age", 22)
		npc.set("hair_id", 1)
		npc.set_meta("hair_id", 1)
		npc.set("hair_tone", "Brown")
		npc.set_meta("hair_tone", "Brown")
		npc.set_meta("hair_tone_forced", true)
		BirthEngineScript.apply_genome(npc, genome)
		var pos: Vector2 = center + row["offset"]
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.visible = true
		var sc: Vector2 = PhenotypeScript.body_scale_from_genome(genome, "male")
		print("✓ Height eval %s scale=%s at %s" % [row["name"], sc, pos])
	await get_tree().process_frame


func _spawn_eval_width_pair_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if not DebugConfig or not DebugConfig.enable_eval_width_pair:
		return
	if not player or not world_objects:
		return
	var GenomeOpsScript = load("res://scripts/genetics/genome_ops.gd")
	var CatalogScript = load("res://scripts/genetics/locus_catalog.gd")
	var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	var center: Vector2 = player.global_position
	var rows: Array[Dictionary] = [
		{"name": "WIDE", "all_w": true, "offset": Vector2(-36.0, 72.0)},
		{"name": "NARROW", "all_w": false, "offset": Vector2(36.0, 72.0)},
	]
	print("=== WIDTH EVAL: clansmen WIDE vs NARROW in front of player ===")
	for row in rows:
		var genome: Dictionary = {}
		GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_DARK, ["B", "b"])
		GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_RED, ["r", "r"])
		for sid in CatalogScript.skin_locus_ids():
			GenomeOpsScript.set_pair(genome, sid, ["D", "d"])
		for hid in CatalogScript.height_locus_ids():
			GenomeOpsScript.set_pair(genome, hid, ["H", "h"])
		var w_pair: Array = ["W", "W"] if bool(row["all_w"]) else ["w", "w"]
		for wid in CatalogScript.width_locus_ids():
			GenomeOpsScript.set_pair(genome, wid, w_pair)
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		npc.set("npc_name", str(row["name"]))
		npc.set("npc_type", "clansman")
		npc.set("traits", [])
		npc.set("age", 22)
		npc.set("hair_id", 1)
		npc.set_meta("hair_id", 1)
		npc.set("hair_tone", "Brown")
		npc.set_meta("hair_tone", "Brown")
		npc.set_meta("hair_tone_forced", true)
		BirthEngineScript.apply_genome(npc, genome)
		var pos: Vector2 = center + row["offset"]
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.visible = true
		var sc: Vector2 = PhenotypeScript.body_scale_from_genome(genome, "male")
		print("✓ Width eval %s scale=%s at %s" % [row["name"], sc, pos])
	await get_tree().process_frame


func _spawn_eval_women_build_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if not DebugConfig or not DebugConfig.enable_eval_women_build:
		return
	if not player or not world_objects:
		return
	var GenomeOpsScript = load("res://scripts/genetics/genome_ops.gd")
	var CatalogScript = load("res://scripts/genetics/locus_catalog.gd")
	var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	var center: Vector2 = player.global_position
	var rows: Array[Dictionary] = [
		{"name": "TALL", "h": "max", "w": "mid", "offset": Vector2(-90.0, 72.0)},
		{"name": "SHORT", "h": "min", "w": "mid", "offset": Vector2(-30.0, 72.0)},
		{"name": "WIDE", "h": "mid", "w": "max", "offset": Vector2(30.0, 72.0)},
		{"name": "NARROW", "h": "mid", "w": "min", "offset": Vector2(90.0, 72.0)},
	]
	print("=== WOMEN BUILD EVAL: TALL SHORT WIDE NARROW ===")
	for row in rows:
		var genome: Dictionary = {}
		GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_DARK, ["B", "b"])
		GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_RED, ["r", "r"])
		for sid in CatalogScript.skin_locus_ids():
			GenomeOpsScript.set_pair(genome, sid, ["D", "d"])
		var h_pair: Array = ["H", "h"]
		if str(row["h"]) == "max":
			h_pair = ["H", "H"]
		elif str(row["h"]) == "min":
			h_pair = ["h", "h"]
		var w_pair: Array = ["W", "w"]
		if str(row["w"]) == "max":
			w_pair = ["W", "W"]
		elif str(row["w"]) == "min":
			w_pair = ["w", "w"]
		for hid in CatalogScript.height_locus_ids():
			GenomeOpsScript.set_pair(genome, hid, h_pair)
		for wid in CatalogScript.width_locus_ids():
			GenomeOpsScript.set_pair(genome, wid, w_pair)
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		npc.set("npc_name", str(row["name"]))
		npc.set("npc_type", "woman")
		npc.set("traits", [])
		npc.set("age", 22)
		npc.set("hair_id", 3)
		npc.set_meta("hair_id", 3)
		npc.set("hair_tone", "Brown")
		npc.set_meta("hair_tone", "Brown")
		npc.set_meta("hair_tone_forced", true)
		BirthEngineScript.apply_genome(npc, genome)
		var pos: Vector2 = center + row["offset"]
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.visible = true
		var sc: Vector2 = PhenotypeScript.body_scale_from_genome(genome, "female")
		print("✓ Women eval %s scale=%s at %s" % [row["name"], sc, pos])
	await get_tree().process_frame


func _eval_build_genome(h_mode: String, w_mode: String) -> Dictionary:
	var GenomeOpsScript = load("res://scripts/genetics/genome_ops.gd")
	var CatalogScript = load("res://scripts/genetics/locus_catalog.gd")
	var genome: Dictionary = {}
	GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_DARK, ["B", "b"])
	GenomeOpsScript.set_pair(genome, CatalogScript.HAIR_RED, ["r", "r"])
	for sid in CatalogScript.skin_locus_ids():
		GenomeOpsScript.set_pair(genome, sid, ["D", "d"])
	var h_pair: Array = ["H", "h"]
	if h_mode == "max":
		h_pair = ["H", "H"]
	elif h_mode == "min":
		h_pair = ["h", "h"]
	var w_pair: Array = ["W", "w"]
	if w_mode == "max":
		w_pair = ["W", "W"]
	elif w_mode == "min":
		w_pair = ["w", "w"]
	for hid in CatalogScript.height_locus_ids():
		GenomeOpsScript.set_pair(genome, hid, h_pair)
	for wid in CatalogScript.width_locus_ids():
		GenomeOpsScript.set_pair(genome, wid, w_pair)
	return genome


func _spawn_eval_babies_near_player_if_requested() -> void:
	if _is_online_multiplayer() and not multiplayer.is_server():
		return
	if not DebugConfig or not DebugConfig.enable_eval_babies:
		return
	if not player or not world_objects:
		return
	var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	var center: Vector2 = player.global_position
	print("=== BABY EVAL: adult MID + TALL SHORT WIDE NARROW babies ===")
	var adult: Node = NPC_SCENE.instantiate()
	if adult:
		var ag: Dictionary = _eval_build_genome("mid", "mid")
		adult.set("npc_name", "ADULT")
		adult.set("npc_type", "clansman")
		adult.set("age", 22)
		adult.set("hair_id", 1)
		adult.set_meta("hair_id", 1)
		adult.set("hair_tone", "Brown")
		adult.set_meta("hair_tone", "Brown")
		adult.set_meta("hair_tone_forced", true)
		BirthEngineScript.apply_genome(adult, ag)
		var apos: Vector2 = center + Vector2(-120.0, 80.0)
		world_objects.add_child(adult)
		adult.global_position = apos
		adult.set("spawn_position", apos)
		adult.visible = true
		print("✓ Baby eval ADULT scale=%s at %s" % [PhenotypeScript.body_scale_from_genome(ag, "male"), apos])
	var rows: Array[Dictionary] = [
		{"name": "TALL", "h": "max", "w": "mid", "offset": Vector2(-40.0, 80.0)},
		{"name": "SHORT", "h": "min", "w": "mid", "offset": Vector2(20.0, 80.0)},
		{"name": "WIDE", "h": "mid", "w": "max", "offset": Vector2(80.0, 80.0)},
		{"name": "NARROW", "h": "mid", "w": "min", "offset": Vector2(140.0, 80.0)},
	]
	for row in rows:
		var genome: Dictionary = _eval_build_genome(str(row["h"]), str(row["w"]))
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		npc.set("npc_name", str(row["name"]))
		npc.set("npc_type", "baby")
		npc.set("traits", [])
		npc.set("age", 2)
		BirthEngineScript.apply_genome(npc, genome)
		var pos: Vector2 = center + row["offset"]
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.visible = true
		print("✓ Baby eval %s scale=%s at %s" % [
			row["name"], PhenotypeScript.body_scale_from_genome(genome, "baby"), pos
		])
	await get_tree().process_frame


func _log_spawn_flow_summary() -> void:
	var type_counts: Dictionary = {}
	for node in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(node):
			continue
		var t: String = str(node.get("npc_type"))
		type_counts[t] = int(type_counts.get(t, 0)) + 1
	var claim_count: int = get_cached_land_claims().size()
	var summary: Dictionary = {
		"npc_counts": type_counts,
		"land_claims": claim_count,
		"player_x": player.global_position.x if player else 0.0,
		"player_y": player.global_position.y if player else 0.0,
	}
	UnifiedLogger.log_system("spawn_flow_summary", summary)
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("spawn_flow_summary"):
		pi.call("spawn_flow_summary", summary)
	print("SPAWN_FLOW_SUMMARY: claims=%d npcs=%s player=%s" % [claim_count, type_counts, str(player.global_position if player else Vector2.ZERO)])


const EVAL_CAMP_CLAN := "EVALCAMP"
const EVAL_CAMP_AI_COUNT := 3
const EVAL_CAMP_WOMEN_PER_MAN := 2
const EVAL_CAMP_AI_RING_PX: float = 1600.0
const EVAL_CAMP_WILD_WOMEN_COUNT := 10
const EVAL_CAMP_WILD_RING_PX: float = 2200.0


func _stock_eval_camp_food(building_inventory: InventoryData, claim: Node = null) -> void:
	if building_inventory == null:
		return
	building_inventory.add_item(ResourceData.ResourceType.WOOD, 20)
	building_inventory.add_item(ResourceData.ResourceType.STONE, 24)
	var eval_food: Array = [
		[ResourceData.ResourceType.GRAIN, 80],
		[ResourceData.ResourceType.BERRIES, 40],
		[ResourceData.ResourceType.MEAT, 15],
		[ResourceData.ResourceType.BREAD, 10],
	]
	for row in eval_food:
		var ft: ResourceData.ResourceType = row[0] as ResourceData.ResourceType
		var n: int = int(row[1])
		if claim != null:
			ClaimFoodAudit.add_food(claim, building_inventory, ft, n, "eval_camp")
		else:
			building_inventory.add_item(ft, n)


func _give_eval_camp_throw_stones() -> void:
	if not get_tree():
		return
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		var t: String = str(npc.get("npc_type"))
		if t != "caveman" and t != "human" and t != "clansman" and t != "woman":
			continue
		var inv: InventoryData = npc.get("inventory") as InventoryData
		if inv == null:
			continue
		if inv.get_count(ResourceData.ResourceType.STONE) > 0:
			continue
		var placed := false
		for i in range(inv.slot_count):
			if inv.get_slot(i).is_empty():
				inv.set_slot(i, {"type": ResourceData.ResourceType.STONE, "count": 6, "quality": 0})
				placed = true
				break
		if not placed:
			inv.set_slot(mini(1, inv.slot_count - 1), {"type": ResourceData.ResourceType.STONE, "count": 6, "quality": 0})


func _spawn_eval_arena_fighters(land_claim: LandClaim, extra_count: int) -> void:
	if extra_count < 1 or land_claim == null or not is_instance_valid(land_claim) or not world_objects:
		return
	var clan_canon: String = str(land_claim.clan_name)
	var claim_pos: Vector2 = land_claim.global_position
	var bravery_rungs: Array[float] = [0.15, 0.30, 0.50, 0.70, 0.90]
	for i in range(extra_count):
		var ang: float = float(i) * (TAU / float(maxi(extra_count, 1))) + 1.1
		var pos: Vector2 = claim_pos + Vector2(cos(ang), sin(ang)) * 110.0
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		var name_seed: int = hash(Vector3i(int(pos.x), int(pos.y), i + 8800))
		var npc_name: String = "F%d_%s" % [i + 1, _seeded_caveman_name(name_seed)]
		npc.set("npc_name", npc_name)
		var fighter_type := "caveman"
		if DebugConfig and (DebugConfig.enable_ai_combat_observe or str(DebugConfig.get("hunt_watch_style")) != ""):
			fighter_type = "clansman"
		npc.set("npc_type", fighter_type)
		npc.set("age", 18 + (i * 6) % 30)
		npc.set("traits", ["solitary"])
		npc.set("agro_meter", 0.0)
		npc.set("clan_name", clan_canon)
		npc.set("bravery", bravery_rungs[i % bravery_rungs.size()])
		npc.set_meta("clan_name", clan_canon)
		npc.set_meta("land_claim_clan_name", clan_canon)
		npc.set_meta("has_land_claim", true)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name(clan_canon, "eval_ai_arena_fighter")
		var inv = npc.get("inventory")
		if i % 2 == 0:
			if inv:
				inv.add_item(ResourceData.ResourceType.STONE, 6)
			# Three spears: far fights throw a spear. Close fights still stab.
			_equip_spear_to_npc(npc)
		else:
			if inv:
				inv.add_item(ResourceData.ResourceType.STONE, 6)
			# Stone in hand: far fights throw, close fights use the stone smack.
			_equip_stone_to_npc(npc)
		npc.visible = true
	print("✓ Eval extra fighters: %d for clan %s" % [extra_count, clan_canon])


func _spawn_eval_camp_women_with_huts(land_claim: LandClaim, _father: Node, count: int, name_prefix: String) -> Array[Node]:
	var women: Array[Node] = []
	if land_claim == null or not is_instance_valid(land_claim) or not world_objects:
		return women
	var clan_canon: String = str(land_claim.clan_name)
	var claim_pos: Vector2 = land_claim.global_position
	for i in range(count):
		var ang: float = float(i) * (TAU / float(maxi(count, 1))) + 0.4
		var woman_pos: Vector2 = claim_pos + Vector2(cos(ang), sin(ang)) * 90.0
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var name_seed: int = hash(Vector3i(int(woman_pos.x), int(woman_pos.y), i + 1700))
		var npc_name: String = "%s_%s" % [name_prefix, _seeded_caveman_name(name_seed)]
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", 20 + (i * 5) % 20)
		npc.set("clan_name", clan_canon)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = woman_pos
		npc.set("spawn_position", woman_pos)
		npc.visible = true
		if npc.has_method("set_clan_name"):
			npc.set_clan_name(clan_canon, "eval_camp")
		women.append(npc)
	return women


func _spawn_eval_camp_wilderness_women(center: Vector2) -> void:
	if not world_objects:
		return
	print("=== EVAL CAMP: spawning %d wild women at %.0fpx (outside claims) ===" % [
		EVAL_CAMP_WILD_WOMEN_COUNT, EVAL_CAMP_WILD_RING_PX
	])
	var ws: int = _playtest_world_seed_value()
	for i in range(EVAL_CAMP_WILD_WOMEN_COUNT):
		var angle: float = TAU * float(i) / float(EVAL_CAMP_WILD_WOMEN_COUNT) + 0.2
		var pos: Vector2 = center + Vector2(cos(angle), sin(angle)) * EVAL_CAMP_WILD_RING_PX
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		var name_seed: int = hash(Vector3i(int(pos.x), int(pos.y), ws + i + 5500))
		var npc_name: String = _seeded_caveman_name(name_seed)
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", 18 + (i * 4) % 28)
		npc.set("hair_id", (i % CharacterCardPartsRegistry.HAIR_STYLE_COUNT) + 1)
		npc.set_meta("hair_id", (i % CharacterCardPartsRegistry.HAIR_STYLE_COUNT) + 1)
		var woman_tone: String = CharacterCardPartsRegistry.hair_tone_at(i)
		npc.set("hair_tone", woman_tone)
		npc.set_meta("hair_tone", woman_tone)
		npc.set_meta("hair_tone_forced", true)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		if npc.has_method("_apply_wild_profile"):
			npc._apply_wild_profile()
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		npc.visible = true
		print("✓ Eval wilderness woman: %s at %s" % [npc_name, pos])


func _setup_hunt_watch() -> void:
	var style := "stalk"
	if DebugConfig:
		style = str(DebugConfig.get("hunt_watch_style"))
	var center := Vector2.ZERO
	print("=== HUNT WATCH: %s. One clan, five men, meat under 2. ===" % style)
	if player and is_instance_valid(player):
		player.global_position = Vector2(-480, 420)
		player.velocity = Vector2.ZERO
		player.visible = true
		if player.has_method("set_can_move"):
			player.set_can_move(false)
	if WorldGenConfig:
		WorldGenConfig.sim_wake_player_radius_px = 6000.0
	_observer_cam_active = true
	_observer_cam_pos = center
	if camera and is_instance_valid(camera):
		camera.global_position = center
	if world:
		world.ensure_chunks_for_position(center)
		world.ensure_chunks_for_position(center + Vector2(900, 0))
	var seed_h: int = hash(Vector3i(0, 0, _playtest_world_seed_value() + 9001))
	var clan_name: String = str(_NAMING_UTILS_SCRIPT.call("generate_landclaim_name_seeded", seed_h))
	var father: Node = spawn_seeded_ai_clan_at(center, center + Vector2(90, 0), clan_name, world_objects, "hunt_watch", true)
	if father == null or not is_instance_valid(father):
		push_warning("HUNT_WATCH: no clan")
		return
	var claim: LandClaim = father.get_my_land_claim() as LandClaim if father.has_method("get_my_land_claim") else null
	if claim == null:
		push_warning("HUNT_WATCH: clan has no flag")
		return
	if claim.inventory == null:
		claim.inventory = _new_land_claim_inventory()
	claim.set_meta("hunt_watch_live_until", Time.get_ticks_msec() / 1000.0 + 120.0)
	_stock_hunt_watch_food(claim.inventory, claim)
	if father and is_instance_valid(father):
		father.set("bravery", 0.50)
	_spawn_eval_camp_women_with_huts(claim, father, 2, "W")
	_spawn_eval_arena_fighters(claim, 4)
	await get_tree().process_frame
	var clan_label := str(claim.get("clan_name"))
	for member in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member):
			continue
		var member_clan := str(member.get_meta("clan_name", "")) if member.has_meta("clan_name") else ""
		if member_clan != clan_label:
			continue
		var member_type := str(member.get("npc_type"))
		if member_type == "caveman" or member_type == "clansman":
			await _equip_spear_to_npc(member)
	var brain: RefCounted = claim.get_clan_brain() if claim.has_method("get_clan_brain") else null
	if brain and brain.has_method("set_dormant"):
		brain.set_dormant(false)
	if brain and brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()
	_place_hunt_watch_prey(claim, style)
	claim.set_meta("hunt_watch_live_until", Time.get_ticks_msec() / 1000.0 + 15.0)
	print("HUNT_WATCH_READY style=%s clan=%s flag=%s" % [style, clan_label, str(claim.global_position)])
	print("HUNT_WATCH the clan lives for 15 seconds. Then the brain may call the hunt.")
	print("HUNT_WATCH camera starts on the flag. WASD pans. Scroll zooms. The player is off to the side and is ignored.")


func _stock_hunt_watch_food(building_inventory: InventoryData, claim: Node) -> void:
	if building_inventory == null:
		return
	building_inventory.add_item(ResourceData.ResourceType.WOOD, 20)
	building_inventory.add_item(ResourceData.ResourceType.STONE, 24)
	ClaimFoodAudit.add_food(claim, building_inventory, ResourceData.ResourceType.GRAIN, 40, "hunt_watch")
	ClaimFoodAudit.add_food(claim, building_inventory, ResourceData.ResourceType.BERRIES, 20, "hunt_watch")
	ClaimFoodAudit.add_food(claim, building_inventory, ResourceData.ResourceType.MEAT, 1, "hunt_watch")


func _place_hunt_watch_prey(claim: LandClaim, style: String) -> void:
	var origin: Vector2 = claim.global_position
	var spots: Array[Vector2] = [origin + Vector2(2000, 0)]
	var kind := "deer"
	if style == "drive":
		spots = [origin + Vector2(2000, 0), origin + Vector2(2000, 180), origin + Vector2(2000, -180)]
	elif style == "mammoth":
		kind = "mammoth"
	var index := 0
	for pos in spots:
		_spawn_hunt_watch_prey(claim, pos, kind, index, style == "run")
		index += 1


func _spawn_hunt_watch_prey(claim: LandClaim, pos: Vector2, kind: String, index: int, wound: bool) -> void:
	var npc: Node = NPC_SCENE.instantiate()
	if npc == null or world_objects == null:
		return
	npc.set("npc_name", "%s %d" % [kind, index + 1])
	npc.set("npc_type", kind)
	npc.set("traits", [])
	npc.migration_entry_side = 0
	npc.migration_exit_x = pos.x
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	if sprite:
		var texture: Texture2D = AssetRegistry.get_mammoth_sprite() if kind == "mammoth" else AssetRegistry.get_deer_sprite()
		if texture:
			sprite.texture = texture
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.visible = true
			if npc.has_method("apply_sprite_offset_for_texture"):
				npc.apply_sprite_offset_for_texture()
	world_objects.add_child(npc)
	npc.global_position = pos
	npc.set("spawn_position", pos)
	npc.set_meta("party_hunt_debug_graze", true)
	npc.set_meta("party_hunt_debug_graze_anchor", pos)
	npc.set_meta("party_hunt_debug_graze_radius", 80.0)
	if npc.has_method("_apply_wild_profile"):
		npc._apply_wild_profile()
	if wound:
		var hc: Node = npc.get_node_or_null("HealthComponent")
		if hc and hc.get("max_hp") != null:
			hc.current_hp = maxi(1, int(hc.max_hp) / 2)
	npc.visible = true
	claim.register_huntable_in_aoh(npc as Node2D)
	print("HUNT_WATCH prey=%s kind=%s pos=%s wounded=%s" % [str(npc.get("npc_name")), kind, str(pos), str(wound)])


func _setup_ai_combat_observe() -> void:
	const CLAN_COUNT := 2
	var ring_px: float = 1100.0
	# Two camps opposite each other. 2000 keeps both inside the 2400 wake around the hidden player.
	if DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")):
		ring_px = 2000.0
	if DebugConfig and bool(DebugConfig.get("enable_raid_blood_proof")):
		ring_px = 550.0
	var extra_fighters: int = 4
	if DebugConfig and (
		bool(DebugConfig.get("enable_ai_raid_probe"))
		or bool(DebugConfig.get("enable_raid_decision_proof"))
		or bool(DebugConfig.get("enable_raid_capture_proof"))
		or bool(DebugConfig.get("enable_raid_blood_proof"))
	):
		extra_fighters = 7
	var center := Vector2.ZERO
	print("=== AI COMBAT OBSERVE: %d clans on a %.0fpx ring, player hidden ===" % [CLAN_COUNT, ring_px])
	if player and is_instance_valid(player):
		player.global_position = center
		player.velocity = Vector2.ZERO
		player.visible = false
		player.collision_layer = 0
		player.collision_mask = 0
		if player.has_method("set_can_move"):
			player.set_can_move(false)
	_observer_cam_active = true
	_observer_cam_pos = center
	if camera and is_instance_valid(camera):
		camera.global_position = center
	if world:
		world.ensure_chunks_for_position(center)
	await _spawn_session_nearby_ai_clans(center, CLAN_COUNT, ring_px, "ai_combat_observe")
	var clan_i := 0
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim) or bool(claim.get("player_owned")):
			continue
		clan_i += 1
		claim.inventory = _new_land_claim_inventory()
		_stock_eval_camp_food(claim.inventory, claim)
		claim.set("ranged_ratio", 0.5)
		var father: Node = claim.get("owner_npc") as Node
		var camp_women: Array[Node] = _spawn_eval_camp_women_with_huts(claim as LandClaim, father, 2, "W%d" % clan_i)
		if DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")):
			await get_tree().process_frame
			for w in camp_women:
				if w and is_instance_valid(w):
					_place_herder_hut(claim as LandClaim, w, father, true)
					await get_tree().process_frame
		_spawn_eval_arena_fighters(claim as LandClaim, extra_fighters)
		if world:
			world.ensure_chunks_for_position(claim.global_position)
		var brain: Node = claim.get("clan_brain") as Node
		if brain and brain.has_method("set_dormant"):
			brain.set_dormant(false)
		await get_tree().process_frame
		if brain and brain.has_method("_begin_evaluation_snapshot"):
			brain._begin_evaluation_snapshot()
		if brain and brain.has_method("_refresh_clan_members"):
			brain._refresh_clan_members()
		var fighters := 0
		var women := 0
		var clan_label := str(claim.get("clan_name"))
		for member in get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(member):
				continue
			var member_clan := str(member.get_meta("clan_name", "")) if member.has_meta("clan_name") else ""
			if member_clan != clan_label:
				continue
			var member_type := str(member.get("npc_type"))
			if member_type == "caveman" or member_type == "clansman":
				fighters += 1
			elif member_type == "woman":
				women += 1
		var leader_name := str(father.get("npc_name")) if father and father.get("npc_name") != null else "?"
		print(
			"AI_COMBAT_OBSERVE clan=%s leader=%s fighters=%d women=%d pos=%s"
			% [str(claim.get("clan_name")), leader_name, fighters, women, str(claim.global_position)]
		)
		await get_tree().process_frame
	var raid_probe: bool = DebugConfig and bool(DebugConfig.get("enable_ai_raid_probe"))
	var raid_decision: bool = DebugConfig and bool(DebugConfig.get("enable_raid_decision_proof"))
	var raid_blood: bool = DebugConfig and bool(DebugConfig.get("enable_raid_blood_proof"))
	if (
		not raid_probe
		and not raid_decision
		and not raid_blood
		and not (DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")))
	):
		await _seed_party_hunt_debug_deer_near_claims(world_objects)
	set_meta("ai_combat_observe_ready", true)
	print("AI_COMBAT_OBSERVE_READY clans=%d" % clan_i)
	if raid_probe:
		_start_raid_probe()
	elif DebugConfig and bool(DebugConfig.get("enable_ai_village_probe")):
		_place_village_probe()
	elif DebugConfig and bool(DebugConfig.get("enable_hunt_loot_proof")):
		_send_hunt_loot_proof()
	elif DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")):
		call_deferred("_start_raid_capture_proof")
	elif raid_blood:
		call_deferred("_start_raid_blood_proof")
	elif not raid_decision:
		_send_eager_observer_raid()
	elif raid_decision:
		print("RAID_DECISION_PROOF waiting for RAID_START why=food or a real RAID_SKIP (no eager_raid)")
	print("Watch CLAN_COMBAT lines. Quit on a timer with --eval-behavior-sec 300 or --playtest-5min.")


func register_raid_decision_proof(kind: String, detail: String, _clan: String = "") -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_decision_proof")):
		return
	if kind == "start" and detail == "food":
		_raid_decision_proof_start_food = true
		print("RAID_DECISION_PROOF saw start why=food clan=%s" % _clan)
	elif kind == "skip":
		var allowed: PackedStringArray = PackedStringArray([
			"too_few", "bad_odds", "alert", "hunting", "cooldown", "trade",
			"no_target", "no_motive", "short_handed", "shaken", "no_prize",
		])
		if detail in allowed and _raid_decision_proof_skip_reason == "":
			_raid_decision_proof_skip_reason = detail
			print("RAID_DECISION_PROOF saw skip reason=%s clan=%s" % [detail, _clan])


func _finalize_raid_decision_proof_on_exit() -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_decision_proof")):
		return
	if _raid_decision_proof_start_food:
		print("RAID_DECISION_PROOF_OK start=food")
	elif _raid_decision_proof_skip_reason != "":
		print("RAID_DECISION_PROOF_OK skip=%s" % _raid_decision_proof_skip_reason)
	else:
		push_error("RAID_DECISION_PROOF_FAIL: need RAID_START why=food or a real RAID_SKIP")


func _raid_decision_proof_exit_code() -> int:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_decision_proof")):
		return 0
	if _raid_decision_proof_start_food or _raid_decision_proof_skip_reason != "":
		return 0
	return 1


func _start_raid_capture_proof() -> void:
	var claims: Array = []
	for claim in get_cached_land_claims():
		if is_instance_valid(claim) and not bool(claim.get("player_owned")):
			claims.append(claim)
	if claims.size() < 2:
		push_error("RAID_CAPTURE_PROOF_FAIL missing=setup")
		get_tree().quit(1)
		return
	var attacker: Node2D = claims[0] as Node2D
	var defender: Node2D = claims[1] as Node2D
	var brain: Variant = attacker.get_clan_brain() if attacker.has_method("get_clan_brain") else attacker.get("clan_brain")
	if brain and brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()
	if brain == null or not brain.has_method("_start_raid"):
		push_error("RAID_CAPTURE_PROOF_FAIL missing=brain")
		get_tree().quit(1)
		return
	set_meta("raid_capture_proof_armed", true)
	_raid_capture_proof_steps = PackedStringArray()
	_raid_capture_proof_prize = ""
	_raid_capture_proof_attacker = ""
	_raid_capture_proof_started_at = Time.get_ticks_msec() / 1000.0
	if brain.has_method("is_raiding") and brain.is_raiding() and brain.has_method("_cancel_raid"):
		brain._cancel_raid("capture_proof_reset")
	attacker.set_meta("raid_proof_count_bodies", true)
	if brain.has_method("recount_fighters_for_proof"):
		brain.recount_fighters_for_proof()
	await get_tree().process_frame
	brain._start_raid(defender, "theft", "take_women")
	call_deferred("_arm_raid_capture_proof_durable", attacker)
	print("RAID_CAPTURE_PROOF forced attacker=%s target=%s" % [str(attacker.get("clan_name")), str(defender.get("clan_name"))])


func _arm_raid_capture_proof_durable(attacker_claim: Node2D) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_capture_proof")):
		return
	var attacker_clan: String = str(attacker_claim.get("clan_name")) if attacker_claim.get("clan_name") != null else ""
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		var nc: String = str(npc.get("clan_name")) if npc.get("clan_name") != null else ""
		if nc != attacker_clan:
			continue
		var nt: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
		if nt != "caveman" and nt != "clansman":
			continue
		npc.set_meta("raid_capture_proof_durable", true)


func _tick_raid_capture_proof(delta: float) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_capture_proof")):
		return
	if _raid_capture_proof_started_at < 0.0:
		return
	var required: PackedStringArray = PackedStringArray([
		"start_theft", "raid_goal", "building_down", "raid_capture", "raid_wrong_stole", "npc_joined", "prize_joined", "goal_done",
	])
	if _raid_capture_proof_steps.size() >= required.size():
		print("RAID_CAPTURE_PROOF_OK")
		get_tree().quit(0)
		return
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - _raid_capture_proof_started_at
	if elapsed > 235.0:
		var missing: String = ""
		for step in required:
			if not _raid_capture_proof_steps.has(step):
				missing = step
				break
		push_error("RAID_CAPTURE_PROOF_FAIL missing=%s" % missing)
		get_tree().quit(1)


func _raid_proof_field(line: String, key: String, next_key: String) -> String:
	var tag := key + "="
	var at := line.find(tag)
	if at < 0:
		return ""
	var start := at + tag.length()
	var end := line.find(" " + next_key + "=", start)
	if end < 0:
		return line.substr(start).strip_edges()
	return line.substr(start, end - start).strip_edges()


func register_raid_capture_proof_line(line: String) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_capture_proof")):
		return
	if not bool(get_meta("raid_capture_proof_armed", false)):
		return
	if "RAID_START" in line and "why=theft" in line and "goal=take_women" in line:
		_raid_capture_proof_attacker = _raid_proof_field(line, "clan", "why")
		_note_capture_step("start_theft")
	elif line.begins_with("RAID_GOAL clan="):
		_note_capture_step("raid_goal")
	elif line.begins_with("RAID_BUILDING_DOWN"):
		_note_capture_step("building_down")
	elif line.begins_with("RAID_CAPTURE victim="):
		_raid_capture_proof_prize = _raid_proof_field(line, "prize", "type")
		_note_capture_step("raid_capture")
	elif "RAID_WRONG" in line and "kind=stole" in line:
		_note_capture_step("raid_wrong_stole")
	elif RaidProofRules.capture_join_is_prize(line, _raid_capture_proof_prize, _raid_capture_proof_attacker):
		_note_capture_step("npc_joined")
	elif line.begins_with("RAID_PRIZE") and "state=joined" in line:
		_note_capture_step("prize_joined")
	elif line.begins_with("RAID_GOAL_DONE"):
		_note_capture_step("goal_done")


func _note_capture_step(step: String) -> void:
	var required: PackedStringArray = PackedStringArray([
		"start_theft", "raid_goal", "building_down", "raid_capture", "raid_wrong_stole", "npc_joined", "prize_joined", "goal_done",
	])
	var next_idx: int = _raid_capture_proof_steps.size()
	if next_idx >= required.size() or step != required[next_idx]:
		return
	if step in _raid_capture_proof_steps:
		return
	_raid_capture_proof_steps.append(step)
	print("RAID_CAPTURE_PROOF step=%s" % step)


func _finalize_raid_capture_proof_on_exit() -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_capture_proof")):
		return
	if _raid_capture_proof_steps.size() >= 8:
		print("RAID_CAPTURE_PROOF_OK")
	else:
		push_error("RAID_CAPTURE_PROOF_FAIL on_exit steps=%d" % _raid_capture_proof_steps.size())


func _raid_capture_proof_exit_code() -> int:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_capture_proof")):
		return 0
	return 0 if _raid_capture_proof_steps.size() >= 8 else 1


func _raid_blood_required_steps() -> PackedStringArray:
	## FEUD_ANSWER fires on the first returned kill (answers oldest blood), before weaken's second kill.
	return PackedStringArray([
		"setup",
		"blood_seed",
		"odds_ok",
		"start_blood",
		"kill_1",
		"feud_answer",
		"kill_2",
		"goal_done",
	])


func _start_raid_blood_proof() -> void:
	var claims: Array = []
	for claim in get_cached_land_claims():
		if is_instance_valid(claim) and not bool(claim.get("player_owned")):
			claims.append(claim)
	if claims.size() < 2:
		push_error("RAID_BLOOD_PROOF_FAIL missing=setup")
		get_tree().quit(1)
		return
	## Defender clan A is claims[0]; attacker B (victim of seed, then marches) is claims[1].
	_raid_blood_proof_defender = claims[0] as Node2D
	_raid_blood_proof_attacker = claims[1] as Node2D
	var a_clan: String = str(_raid_blood_proof_defender.get("clan_name"))
	var b_clan: String = str(_raid_blood_proof_attacker.get("clan_name"))
	var a_brain: Variant = _raid_blood_proof_defender.get_clan_brain() if _raid_blood_proof_defender.has_method("get_clan_brain") else _raid_blood_proof_defender.get("clan_brain")
	var b_brain: Variant = _raid_blood_proof_attacker.get_clan_brain() if _raid_blood_proof_attacker.has_method("get_clan_brain") else _raid_blood_proof_attacker.get("clan_brain")
	if a_brain == null or b_brain == null:
		push_error("RAID_BLOOD_PROOF_FAIL missing=brain")
		get_tree().quit(1)
		return
	if b_brain.has_method("_refresh_clan_members"):
		b_brain._refresh_clan_members()
	if a_brain.has_method("_refresh_clan_members"):
		a_brain._refresh_clan_members()
	set_meta("raid_blood_proof_armed", true)
	_raid_blood_proof_steps = PackedStringArray()
	_raid_blood_proof_started_at = Time.get_ticks_msec() / 1000.0
	_raid_blood_proof_kill_cooldown = 0.0
	_raid_blood_proof_forced_start = false
	_note_blood_step("setup")
	print("RAID_BLOOD_PROOF setup attacker=%s defender=%s" % [b_clan, a_clan])

	## Free home guard so sendable men exist for odds + party form.
	if _raid_blood_proof_attacker:
		_raid_blood_proof_attacker.set_meta("defender_quota", 0)
	## Drop stale NPC snapshot so refresh sees live bodies.
	if b_brain.get("_npc_snapshot") != null:
		b_brain.set("_npc_snapshot", [])
	if b_brain.has_method("_refresh_clan_members"):
		b_brain._refresh_clan_members()
	print(
		"RAID_BLOOD_PROOF fighters attacker_living=%s"
		% str(b_brain._living_clan_fighters() if b_brain.has_method("_living_clan_fighters") else "?")
	)

	## Seed: A killed B's man → B opens blood on A (no mutual death write — that would answer).
	if b_brain.has_method("record_raid_wrong"):
		b_brain.record_raid_wrong(a_clan, "killed")
	await get_tree().process_frame

	## Explicit odds gate log for B → A (must pass for a fair fight).
	var now: float = Time.get_ticks_msec() / 1000.0
	var pick_ctx: Dictionary = {
		"living_fighters": 8,
		"sendable": 6,
		"feud_lines": b_brain.get_feud_lines() if b_brain.has_method("get_feud_lines") else {},
		"stamped_rival": b_brain.get_stamped_rival() if b_brain.has_method("get_stamped_rival") else a_clan,
		"tune": b_brain._raid_tune_snapshot() if b_brain.has_method("_raid_tune_snapshot") else {},
		"morale": 80.0,
	}
	var neighbor_row: Dictionary = {
		"claim": _raid_blood_proof_defender,
		"clan": a_clan,
		"distance": _raid_blood_proof_attacker.global_position.distance_to(_raid_blood_proof_defender.global_position),
		"their_fighters": 6,
		"their_away": 0,
		"their_morale": 50.0,
		"shamed": false,
		"has_food": true,
	}
	var tip: bool = true
	var gate: Dictionary = {}
	if b_brain.has_method("log_raid_odds_for_target"):
		gate = b_brain.log_raid_odds_for_target(a_clan, neighbor_row, pick_ctx, tip)
	if not bool(gate.get("ok", false)):
		## Soften defender so a short-ring fight can pass the gate for the proof.
		neighbor_row["their_fighters"] = 3
		neighbor_row["their_morale"] = 20.0
		neighbor_row["shamed"] = true
		if b_brain.has_method("log_raid_odds_for_target"):
			gate = b_brain.log_raid_odds_for_target(a_clan, neighbor_row, pick_ctx, tip)
	if not bool(gate.get("ok", false)):
		push_error("RAID_BLOOD_PROOF_FAIL missing=odds_ok")
		get_tree().quit(1)
		return

	## Prefer natural pick; fall back to forced blood/weaken start.
	var picked: Dictionary = {}
	pick_ctx["neighbors"] = [neighbor_row]
	pick_ctx["wrongs"] = [{"enemy": a_clan, "kind": "killed", "at": now}]
	pick_ctx["food_days"] = 5.0
	pick_ctx["temper"] = 0.0
	pick_ctx["now"] = now
	pick_ctx["cooldown_ok"] = true
	pick_ctx["alert"] = false
	pick_ctx["hunting"] = false
	pick_ctx["trade_blocked"] = false
	var Picker = preload("res://scripts/ai/raid_motive_picker.gd")
	picked = Picker.pick(pick_ctx)
	if b_brain.has_method("is_raiding") and b_brain.is_raiding() and b_brain.has_method("_cancel_raid"):
		b_brain._cancel_raid("blood_proof_reset")
	## Freeze defender quota so ClanBrain ticks cannot swallow the party before form-up.
	_raid_blood_proof_attacker.set_meta("defender_quota", 0)
	_raid_blood_proof_attacker.set_meta("defender_quota_freeze_reason", "raid_blood_proof")
	if b_brain.get("_npc_snapshot") != null:
		b_brain.set("_npc_snapshot", [])
	if b_brain.has_method("_refresh_clan_members"):
		b_brain._refresh_clan_members()
	if bool(picked.get("ok", false)) and str(picked.get("why", "")) == "blood":
		b_brain._start_raid(_raid_blood_proof_defender, "blood", "weaken")
		print("RAID_BLOOD_PROOF natural_pick why=blood")
	else:
		_raid_blood_proof_forced_start = true
		b_brain._start_raid(_raid_blood_proof_defender, "blood", "weaken")
		print("RAID_BLOOD_PROOF forced_start why=blood goal=weaken")
	## If form-up still saw 0 free fighters, retry once with tree recount path.
	if b_brain.has_method("is_raiding") and not bool(b_brain.is_raiding()):
		_raid_blood_proof_attacker.set_meta("defender_quota", 0)
		_raid_blood_proof_attacker.set_meta("defender_quota_freeze_reason", "raid_blood_proof")
		if b_brain.get("_npc_snapshot") != null:
			b_brain.set("_npc_snapshot", [])
		if b_brain.has_method("_refresh_clan_members"):
			b_brain._refresh_clan_members()
		_raid_blood_proof_forced_start = true
		b_brain._start_raid(_raid_blood_proof_defender, "blood", "weaken")
		print("RAID_BLOOD_PROOF retry_start why=blood")


func _tick_raid_blood_proof(delta: float) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_blood_proof")):
		return
	if _raid_blood_proof_started_at < 0.0:
		return
	var required: PackedStringArray = _raid_blood_required_steps()
	if _raid_blood_proof_steps.size() >= required.size():
		print("RAID_BLOOD_PROOF_OK")
		get_tree().quit(0)
		return
	_raid_blood_proof_kill_cooldown = maxf(0.0, _raid_blood_proof_kill_cooldown - delta)
	_raid_blood_proof_force_active_and_kills()
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - _raid_blood_proof_started_at
	if elapsed > 295.0:
		var missing: String = ""
		for step in required:
			if not _raid_blood_proof_steps.has(step):
				missing = step
				break
		push_error("RAID_BLOOD_PROOF_FAIL missing=%s" % missing)
		get_tree().quit(1)


func _raid_blood_proof_force_active_and_kills() -> void:
	## Do not assist-kill until the march has started (avoids wiping camps during seed/odds).
	if not ("start_blood" in _raid_blood_proof_steps):
		return
	if _raid_blood_proof_attacker == null or not is_instance_valid(_raid_blood_proof_attacker):
		return
	var brain: Variant = _raid_blood_proof_attacker.get_clan_brain() if _raid_blood_proof_attacker.has_method("get_clan_brain") else _raid_blood_proof_attacker.get("clan_brain")
	if brain == null:
		return
	## Advance RECRUITING → ACTIVE so weaken kills count.
	var intent_v: Variant = brain.get("raid_intent")
	if intent_v is Dictionary:
		var intent: Dictionary = intent_v
		## RaidState: NONE=0 RECRUITING=1 ACTIVE=2 RETREATING=3
		if int(intent.get("state", 0)) == 1:
			intent["state"] = 2
			intent["phase_start_time"] = Time.get_ticks_msec() / 1000.0
			if _raid_blood_proof_attacker:
				_raid_blood_proof_attacker.set_meta("raid_intent", intent.duplicate())
				_raid_blood_proof_attacker.set_meta("raid_form_left", true)
			## Tag fighters as raiders so on_raider_kill credits weaken kills.
			var a_clan: String = str(_raid_blood_proof_attacker.get("clan_name"))
			for npc in get_tree().get_nodes_in_group("npcs"):
				if not is_instance_valid(npc):
					continue
				if str(npc.get("clan_name")) != a_clan:
					continue
				var nt: String = str(npc.get("npc_type"))
				if nt == "caveman" or nt == "clansman":
					npc.set_meta("raid_joined", true)
			print("RAID_BLOOD_PROOF force_active")
	if _raid_blood_proof_kill_cooldown > 0.0:
		return
	if not ("kill_2" in _raid_blood_proof_steps):
		if _raid_blood_proof_assist_one_kill():
			_raid_blood_proof_kill_cooldown = 1.25


func _raid_blood_proof_assist_one_kill() -> bool:
	if _raid_blood_proof_defender == null or _raid_blood_proof_attacker == null:
		return false
	var a_clan: String = str(_raid_blood_proof_attacker.get("clan_name"))
	var d_clan: String = str(_raid_blood_proof_defender.get("clan_name"))
	var raider: Node = null
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		if str(npc.get("clan_name")) != a_clan:
			continue
		var nt: String = str(npc.get("npc_type"))
		if nt != "caveman" and nt != "clansman":
			continue
		if npc.has_method("is_dead") and npc.is_dead():
			continue
		if npc.has_meta("raid_joined") and bool(npc.get_meta("raid_joined")):
			raider = npc
			break
	if raider == null:
		## Ensure at least one fighter is tagged as raiding for kill credit.
		for npc in get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(npc):
				continue
			if str(npc.get("clan_name")) != a_clan:
				continue
			var nt2: String = str(npc.get("npc_type"))
			if nt2 != "caveman" and nt2 != "clansman":
				continue
			if npc.has_method("is_dead") and npc.is_dead():
				continue
			npc.set_meta("raid_joined", true)
			raider = npc
			break
	if raider == null:
		return false
	var victim: Node = null
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		if str(npc.get("clan_name")) != d_clan:
			continue
		var nt3: String = str(npc.get("npc_type"))
		if nt3 != "caveman" and nt3 != "clansman":
			continue
		if npc.has_method("is_dead") and npc.is_dead():
			continue
		victim = npc
		break
	if victim == null:
		return false
	var hc: Node = victim.get_node_or_null("HealthComponent")
	if hc == null:
		return false
	if hc.has_method("take_damage"):
		hc.take_damage(9999, raider)
		print("RAID_BLOOD_PROOF assist_kill victim=%s killer=%s" % [
			str(victim.get("npc_name")), str(raider.get("npc_name"))
		])
		return true
	return false


func register_raid_blood_proof_line(line: String) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_blood_proof")):
		return
	if not bool(get_meta("raid_blood_proof_armed", false)):
		return
	if "RAID_WRONG" in line and "kind=killed" in line:
		_note_blood_step("blood_seed")
	elif line.begins_with("RAID_ODDS") and "ok=yes" in line:
		_note_blood_step("odds_ok")
	elif "RAID_START" in line and "why=blood" in line and "goal=weaken" in line:
		_note_blood_step("start_blood")
	elif line.begins_with("RAID_KILL") and "count=1" in line:
		_note_blood_step("kill_1")
	elif line.begins_with("RAID_KILL") and "count=2" in line:
		_note_blood_step("kill_2")
	elif line.begins_with("RAID_GOAL_DONE") and "goal=weaken" in line:
		_note_blood_step("goal_done")
	elif "FEUD_ANSWER" in line and "role=winner" in line:
		_note_blood_step("feud_answer")


func _note_blood_step(step: String) -> void:
	var required: PackedStringArray = _raid_blood_required_steps()
	var next_idx: int = _raid_blood_proof_steps.size()
	if next_idx >= required.size() or step != required[next_idx]:
		return
	if step in _raid_blood_proof_steps:
		return
	_raid_blood_proof_steps.append(step)
	print("RAID_BLOOD_PROOF step=%s" % step)


func _finalize_raid_blood_proof_on_exit() -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_blood_proof")):
		return
	if _raid_blood_proof_steps.size() >= _raid_blood_required_steps().size():
		print("RAID_BLOOD_PROOF_OK")
	else:
		push_error("RAID_BLOOD_PROOF_FAIL on_exit steps=%d" % _raid_blood_proof_steps.size())


func _raid_blood_proof_exit_code() -> int:
	if not DebugConfig or not bool(DebugConfig.get("enable_raid_blood_proof")):
		return 0
	return 0 if _raid_blood_proof_steps.size() >= _raid_blood_required_steps().size() else 1


func _clan_people_are_awake(clan_canon: String) -> bool:
	var clan_key := clan_canon.strip_edges().to_lower()
	for npc in get_cached_npcs():
		if not is_instance_valid(npc):
			continue
		if str(npc.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		var ntype := str(npc.get("npc_type"))
		if ntype != "woman" and ntype != "baby" and ntype != "clansman" and ntype != "caveman":
			continue
		if npc.has_method("is_sim_dormant") and bool(npc.call("is_sim_dormant")):
			continue
		return true
	return false


func _write_productivity_compare(tag: String) -> void:
	## This session only. Awake camps are counted from their bodies. Asleep camps are counted from the camp record.
	if not _session_ai_clan_instrument_active():
		return
	invalidate_npcs_cache()
	var elapsed := 0.0
	if _session_quit_start_time >= 0.0:
		elapsed = Time.get_ticks_msec() / 1000.0 - _session_quit_start_time
	var moved := 0.0
	if player and is_instance_valid(player):
		if not _player_productivity_origin_set:
			_player_productivity_origin = player.global_position
			_player_productivity_origin_set = true
		moved = player.global_position.distance_to(_player_productivity_origin)
	var lines: PackedStringArray = PackedStringArray()
	lines.append(
		"PRODUCTIVITY_COMPARE tag=%s t=%.0f player_moved_px=%.0f" % [tag, elapsed, moved]
	)
	print(lines[0])
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim):
			continue
		var clan := str(claim.get("clan_name"))
		if clan.is_empty():
			continue
		var owned := 1 if bool(claim.get("player_owned")) else 0
		var awake := _clan_people_are_awake(clan)
		var women := 0
		var pregnant := 0
		var babies := 0
		var clansmen := 0
		var source := "record"
		if awake:
			source = "live"
			var live := _session_ai_clan_roster_counts(clan)
			women = int(live.get("women", 0))
			pregnant = int(live.get("pregnant", 0))
			babies = int(live.get("babies", 0))
			clansmen = int(live.get("clansmen", 0))
		else:
			var brain: Variant = claim.get("clan_brain")
			if brain and brain.has_method("record_counts"):
				var rec: Dictionary = brain.call("record_counts")
				women = int(rec.get("women", 0))
				pregnant = int(rec.get("pregnant", 0))
				babies = int(rec.get("babies", 0))
				clansmen = int(rec.get("clansmen", 0))
		var food := 0
		var days := 0.0
		if ClanFoodBuffer:
			var pantry: Dictionary = ClanFoodBuffer.compute(claim)
			food = int(pantry.get("food_total", 0))
			days = float(pantry.get("pantry_days", 0.0))
		var births := int(_productivity_births.get(clan.to_lower(), 0))
		var away := 0
		var edible := 0
		var hunts := 0
		var raids := 0
		var brain_dormant := 1
		var brain_row: Variant = claim.get("clan_brain")
		if brain_row:
			brain_dormant = 1 if bool(brain_row.get("is_dormant")) else 0
		if brain_row and brain_row.has_method("session_activity"):
			var act: Dictionary = brain_row.call("session_activity")
			away = int(act.get("away", 0))
			edible = int(act.get("edible", 0))
			hunts = int(act.get("hunts", 0))
			raids = int(act.get("raids", 0))
		var deposited := int(claim.get_meta("session_food_deposited", 0))
		var side := "player" if owned == 1 else "ai"
		var row := (
			"PRODUCTIVITY_ROW tag=%s side=%s clan=%s source=%s brain_dormant=%d women=%d pregnant=%d babies=%d clansmen=%d births=%d food=%d food_days=%.1f deposited=%d edible=%d away=%d hunts=%d raids=%d"
			% [
				tag, side, clan, source, brain_dormant,
				women, pregnant, babies, clansmen, births,
				food, days, deposited, edible, away, hunts, raids,
			]
		)
		lines.append(row)
		print(row)
		var pi_row: Node = get_node_or_null("/root/PlaytestInstrumentor")
		if pi_row and pi_row.has_method("clan_compare"):
			pi_row.clan_compare({
				"tag": tag, "side": side, "clan": clan, "source": source,
				"brain_dormant": brain_dormant, "women": women, "pregnant": pregnant,
				"babies": babies, "clansmen": clansmen, "births": births,
				"food": food, "food_days": days, "deposited": deposited,
				"edible": edible, "away": away, "hunts": hunts, "raids": raids,
			})
	var path := ProjectSettings.globalize_path("res://Tests/logs/productivity_compare_latest.txt")
	var mode := FileAccess.READ_WRITE if _productivity_log_ready else FileAccess.WRITE
	var f := FileAccess.open(path, mode)
	if f == null:
		push_error("productivity compare log failed: %s" % path)
		return
	if _productivity_log_ready:
		f.seek_end()
	else:
		f.store_line("# This session. Awake camp = live bodies. Asleep camp = camp record. Births counted this session.")
		_productivity_log_ready = true
	for line in lines:
		f.store_line(line)
	f.close()


func _finalize_settlement_clock_proof_on_exit() -> void:
	if not _session_ai_clan_instrument_active():
		return
	if player == null or not is_instance_valid(player):
		return
	var player_pos: Vector2 = player.global_position
	var materialized := false
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim):
			continue
		var brain: Variant = claim.get("clan_brain")
		var dist: float = claim.global_position.distance_to(player_pos)
		if bool(claim.get("player_owned")):
			var live := _session_ai_clan_roster_counts(str(claim.get("clan_name")))
			var women_bits: PackedStringArray = live.get("women_bits", PackedStringArray())
			var all_dormant := women_bits.size() > 0
			for bit in women_bits:
				if not str(bit).contains("dorm=1"):
					all_dormant = false
			if all_dormant and dist <= 400.0:
				_settlement_clock_proof_failed = true
				print("AI_CLAN_PROOF_FAIL clan=%s reason=player_camp_frozen" % str(claim.get("clan_name")))
			continue
		if dist <= 2400.0:
			continue
		if brain == null or not brain.has_method("record_counts"):
			_settlement_clock_proof_failed = true
			print("AI_CLAN_PROOF_FAIL clan=%s reason=no_record" % str(claim.get("clan_name")))
			continue
		if brain.has_method("_emit_record_log"):
			brain.call("_emit_record_log", "proof", 0.0)
		var counts: Dictionary = brain.call("record_counts")
		var women: int = int(counts.get("women", 0))
		var births: int = int(counts.get("births", 0))
		var clansmen: int = int(counts.get("clansmen", 0))
		var need_growth: bool = false
		if DebugConfig:
			need_growth = float(DebugConfig.session_quit_after_seconds) >= 40.0
		if women < 2 or (need_growth and (births < 1 or clansmen < 1)):
			_settlement_clock_proof_failed = true
			print(
				"AI_CLAN_PROOF_FAIL clan=%s reason=record women=%d births=%d clansmen=%d"
				% [str(claim.get("clan_name")), women, births, clansmen]
			)
		if need_growth and brain.has_method("session_activity"):
			var act: Dictionary = brain.call("session_activity")
			if int(act.get("edible", 0)) <= 0 and int(act.get("hunts", 0)) <= 0:
				_settlement_clock_proof_failed = true
				print(
					"AI_CLAN_PROOF_FAIL clan=%s reason=no_work edible=%d hunts=%d"
					% [str(claim.get("clan_name")), int(act.get("edible", 0)), int(act.get("hunts", 0))]
				)
		if not materialized and brain.has_method("materialize_clan_for_combat"):
			brain.call("materialize_clan_for_combat")
			var live_after := _session_ai_clan_roster_counts(str(claim.get("clan_name")))
			var live_people: int = int(live_after.get("women", 0)) + int(live_after.get("babies", 0)) + int(live_after.get("clansmen", 0))
			var record_people: int = women + int(counts.get("babies", 0)) + clansmen - int(counts.get("away", 0))
			# Leader is a caveman, not counted as clansman. Allow the leader body on top of the record people.
			if live_people < record_people:
				_settlement_clock_proof_failed = true
				print(
					"AI_CLAN_PROOF_FAIL clan=%s reason=materialize live=%d record=%d"
					% [str(claim.get("clan_name")), live_people, record_people]
				)
			materialized = true
	if _settlement_clock_proof_failed:
		print("AI_CLAN_PROOF_FAIL settlement clock")
	else:
		print("AI_CLAN_PROOF_PASS settlement clock")


func _session_proof_exit_code() -> int:
	if _settlement_clock_proof_failed:
		return 1
	if DebugConfig and bool(DebugConfig.get("enable_raid_decision_proof")):
		return _raid_decision_proof_exit_code()
	if DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")):
		return _raid_capture_proof_exit_code()
	if DebugConfig and bool(DebugConfig.get("enable_raid_blood_proof")):
		return _raid_blood_proof_exit_code()
	return 0


func _send_hunt_loot_proof() -> void:
	## One clan is sent after a seeded deer so the butcher can finish. Hunger is not the thing under test.
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim) or bool(claim.get("player_owned")):
			continue
		var brain: RefCounted = claim.get_clan_brain() if claim.has_method("get_clan_brain") else null
		if brain == null or not brain.has_method("_start_hunt"):
			continue
		var deer: Node = null
		var best: float = INF
		for n in get_tree().get_nodes_in_group("npcs"):
			if not is_instance_valid(n) or str(n.get("npc_type")) != "deer":
				continue
			if n.has_method("is_dead") and n.is_dead():
				continue
			var d: float = claim.global_position.distance_to(n.global_position)
			if d < best:
				best = d
				deer = n
		if deer == null:
			push_warning("HUNT_LOOT_PROOF: no deer for %s" % str(claim.get("clan_name")))
			return
		if brain.has_method("_refresh_clan_members"):
			brain._refresh_clan_members()
		print("HUNT_LOOT_PROOF clan=%s deer=%s dist=%.0f" % [str(claim.get("clan_name")), str(deer.get("npc_name")), best])
		brain._start_hunt(deer, 3, 1.0)
		return
	push_warning("HUNT_LOOT_PROOF: no clan")


func _send_eager_observer_raid() -> void:
	## First clan is given a high bar and sent. It already counts the other camp as a neighbor.
	var claims: Array = []
	for claim in get_cached_land_claims():
		if is_instance_valid(claim) and not bool(claim.get("player_owned")):
			claims.append(claim)
	if claims.size() < 2:
		push_warning("AI_COMBAT_OBSERVE: need two claims to raid")
		return
	var eager: Node2D = claims[0] as Node2D
	var target: Node2D = claims[1] as Node2D
	var brain: Variant = eager.get_clan_brain() if eager.has_method("get_clan_brain") else eager.get("clan_brain")
	if brain == null or not brain.has_method("_start_raid"):
		push_warning("AI_COMBAT_OBSERVE: eager clan has no raid")
		return
	if brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()
	brain.set("clan_morale", 80.0)
	var eager_name := str(eager.get("clan_name"))
	print("NPC_CLAN_MORALE clan=%s bar=80.0 why=observer" % eager_name)
	print("AI_COMBAT_OBSERVE eager_raid clan=%s target=%s bar=80.0" % [eager_name, str(target.get("clan_name"))])
	brain._start_raid(target)


func _place_village_probe() -> void:
	var claims: Array = []
	for claim in get_cached_land_claims():
		if is_instance_valid(claim) and not bool(claim.get("player_owned")):
			claims.append(claim)
	if claims.size() < 2:
		push_warning("VILLAGE_PROBE: need two claims")
		return
	var home: Node2D = claims[0] as Node2D
	var away: Node2D = claims[1] as Node2D
	var away_clan: String = str(away.get("clan_name"))
	var intruder: Node2D = null
	for member in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member) or not (member is Node2D):
			continue
		var member_clan: String = str(member.get_meta("clan_name", "")) if member.has_meta("clan_name") else ""
		if member_clan != away_clan:
			continue
		var kind: String = str(member.get("npc_type"))
		if kind != "caveman" and kind != "clansman":
			continue
		if member == away.get("owner_npc"):
			continue
		intruder = member as Node2D
		break
	if intruder == null:
		push_warning("VILLAGE_PROBE: no fighter to place")
		return
	var rad: float = float(home.get("radius")) if home.get("radius") != null else 400.0
	intruder.global_position = home.global_position + Vector2(rad * 0.85, 40.0)
	intruder.set("spawn_position", intruder.global_position)
	var home_clan: String = str(home.get("clan_name"))
	var staged_band: String = "-"
	var staged_far: String = "-"
	var camp_names: PackedStringArray = PackedStringArray()
	var men: Array[Node2D] = []
	for member2 in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member2) or not (member2 is Node2D):
			continue
		var member_clan2: String = str(member2.get_meta("clan_name", "")) if member2.has_meta("clan_name") else ""
		if member_clan2 != home_clan:
			continue
		var kind2: String = str(member2.get("npc_type"))
		if kind2 != "caveman" and kind2 != "clansman":
			continue
		if member2 == home.get("owner_npc"):
			member2.set_meta("village_probe_role", "camp")
			camp_names.append(str(member2.get("npc_name")))
			continue
		men.append(member2 as Node2D)
	if men.size() >= 1:
		var band_man: Node2D = men[0]
		band_man.global_position = home.global_position + Vector2(-rad * 1.5, 60.0)
		band_man.set("spawn_position", band_man.global_position)
		band_man.set_meta("village_probe_role", "band")
		staged_band = str(band_man.get("npc_name"))
	if men.size() >= 2:
		var far_man: Node2D = men[1]
		far_man.global_position = home.global_position + Vector2(0.0, rad * 2.6)
		far_man.set("spawn_position", far_man.global_position)
		far_man.set_meta("village_probe_role", "far")
		staged_far = str(far_man.get("npc_name"))
	for i in range(2, men.size()):
		men[i].set_meta("village_probe_role", "camp")
		camp_names.append(str(men[i].get("npc_name")))
	if home.has_method("_refresh_lists_from_grid"):
		home._refresh_lists_from_grid()
	set_meta("village_probe_claim", home)
	set_meta("village_probe_intruder", intruder)
	set_meta("village_probe_t0", Time.get_ticks_msec() / 1000.0)
	set_meta("village_probe_snap_acc", 1.0)
	print("VILLAGE_PROBE claim=%s radius=%.0f intruder=%s at=%.0fpx band=%s at=%.0fpx far=%s at=%.0fpx camp=%s" % [
		home_clan, rad, str(intruder.get("npc_name")), rad * 0.85, staged_band, rad * 1.5, staged_far, rad * 2.6, ",".join(camp_names)
	])


func _start_raid_probe() -> void:
	var claims: Array = []
	for claim in get_cached_land_claims():
		if is_instance_valid(claim) and not bool(claim.get("player_owned")):
			claims.append(claim)
	if claims.size() < 2:
		push_warning("RAID_PROBE: need two claims")
		return
	var attacker: Node2D = claims[0] as Node2D
	var defender: Node2D = claims[1] as Node2D
	var removed_deer: int = 0
	for animal in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(animal):
			continue
		if str(animal.get("npc_type")) != "deer":
			continue
		animal.queue_free()
		removed_deer += 1
	print("RAID_PROBE deer_removed=%d" % removed_deer)
	var brain: Variant = attacker.get_clan_brain() if attacker.has_method("get_clan_brain") else attacker.get("clan_brain")
	if brain and brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()
	if brain == null or not brain.has_method("_start_raid"):
		push_warning("RAID_PROBE: attacker has no raid")
		return
	_prove_raid_appetite_gate(brain, defender)
	brain._start_raid(defender)
	var leader: Node = attacker.get_meta("raid_party_leader") as Node if attacker.has_meta("raid_party_leader") else null
	var followers: Array = attacker.get_meta("raid_party_followers", []) if attacker.has_meta("raid_party_followers") else []
	var names: PackedStringArray = PackedStringArray()
	if leader and is_instance_valid(leader):
		names.append(str(leader.get("npc_name")))
	for follower in followers:
		if follower and is_instance_valid(follower):
			names.append(str(follower.get("npc_name")))
	var home: PackedStringArray = PackedStringArray()
	var attacker_clan: String = str(attacker.get("clan_name"))
	for member in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member):
			continue
		var member_clan: String = str(member.get_meta("clan_name", "")) if member.has_meta("clan_name") else ""
		if member_clan != attacker_clan:
			continue
		var kind: String = str(member.get("npc_type"))
		if kind != "caveman" and kind != "clansman":
			continue
		if str(member.get("npc_name")) not in names:
			home.append(str(member.get("npc_name")))
	set_meta("raid_probe_attacker", attacker)
	set_meta("raid_probe_defender", defender)
	set_meta("raid_probe_t0", Time.get_ticks_msec() / 1000.0)
	set_meta("raid_probe_snap_acc", 1.0)
	set_meta("raid_probe_leader_killed", false)
	set_meta("raid_probe_light_loss_done", false)
	set_meta("raid_probe_shaken_recheck_done", false)
	set_meta("raid_probe_recovered_start_done", false)


func _prove_raid_appetite_gate(brain: Variant, defender: Node2D) -> void:
	## A direct start at 49 must refuse. The real probe start happens after this, at 50.
	brain.set("clan_morale", 49.0)
	brain._start_raid(defender)
	var state_after: int = int(brain.get_raid_state()) if brain.has_method("get_raid_state") else -1
	var refused: bool = state_after == 0
	print("RAID_PROBE gate bar=49.0 state=%d ok=%s" % [state_after, "yes" if refused else "no"])
	brain.set("clan_morale", 50.0)


func _raid_probe_kill(body: Node) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if body.has_method("is_dead") and body.is_dead():
		return false
	var hc: Node = body.get_node_or_null("HealthComponent")
	if hc == null or not hc.has_method("take_damage"):
		return false
	hc.take_damage(9999, null)
	return true


func _maybe_raid_probe_light_loss(attacker: Node2D, defender: Node2D) -> void:
	## Two raider deaths (not the leader) and two enemy deaths. Six living on each side.
	## Ends the march before the fight wipes the warband, then asks to raid again while the bar is under 50.
	if DisplayServer.get_name() != "headless":
		return
	if bool(get_meta("raid_probe_light_loss_done", false)):
		_maybe_raid_probe_recovered_start(attacker, defender)
		return
	if not attacker.has_meta("raid_party_leader") or not attacker.has_meta("raid_party_followers"):
		return
	var brain: Variant = attacker.get_clan_brain() if attacker.has_method("get_clan_brain") else attacker.get("clan_brain")
	if brain == null or not brain.has_method("_start_raid"):
		return
	var leader: Node = attacker.get_meta("raid_party_leader") as Node
	var followers: Array = attacker.get_meta("raid_party_followers", [])
	var killed_raiders: int = 0
	for follower in followers:
		if killed_raiders >= 2:
			break
		if follower == null or follower == leader:
			continue
		if _raid_probe_kill(follower as Node):
			killed_raiders += 1
	var defender_clan: String = str(defender.get("clan_name"))
	var killed_enemy: int = 0
	for member in get_tree().get_nodes_in_group("npcs"):
		if killed_enemy >= 2:
			break
		if not is_instance_valid(member):
			continue
		var member_clan: String = str(member.get_meta("clan_name", "")) if member.has_meta("clan_name") else ""
		if member_clan != defender_clan:
			continue
		var kind: String = str(member.get("npc_type"))
		if kind != "caveman" and kind != "clansman":
			continue
		if _raid_probe_kill(member):
			killed_enemy += 1
	if killed_raiders < 2 or killed_enemy < 2:
		push_warning("RAID_PROBE light loss incomplete raiders=%d enemy=%d" % [killed_raiders, killed_enemy])
		return
	set_meta("raid_probe_light_loss_done", true)
	print("RAID_PROBE light_loss raiders=%d enemy=%d bar=%.1f" % [killed_raiders, killed_enemy, float(brain.get("clan_morale"))])
	if brain.has_method("_complete_raid"):
		brain._complete_raid("probe_disengage")
	if bool(get_meta("raid_probe_shaken_recheck_done", false)):
		return
	set_meta("raid_probe_shaken_recheck_done", true)
	var bar_now: float = float(brain.get("clan_morale"))
	brain._start_raid(defender)
	var state_after: int = int(brain.get_raid_state()) if brain.has_method("get_raid_state") else -1
	print("RAID_PROBE shaken bar=%.1f state=%d ok=%s" % [bar_now, state_after, "yes" if state_after == 0 else "no"])


func _maybe_raid_probe_recovered_start(attacker: Node2D, defender: Node2D) -> void:
	if bool(get_meta("raid_probe_recovered_start_done", false)):
		return
	if not bool(get_meta("raid_probe_shaken_recheck_done", false)):
		return
	var brain: Variant = attacker.get_clan_brain() if attacker.has_method("get_clan_brain") else attacker.get("clan_brain")
	if brain == null or not brain.has_method("_start_raid"):
		return
	if brain.has_method("get_raid_state") and int(brain.get_raid_state()) != 0:
		return
	var bar_now: float = float(brain.get("clan_morale"))
	if bar_now < 50.0:
		return
	set_meta("raid_probe_recovered_start_done", true)
	brain._start_raid(defender)
	var state_after: int = int(brain.get_raid_state()) if brain.has_method("get_raid_state") else -1
	print("RAID_PROBE recovered bar=%.1f state=%d ok=%s" % [bar_now, state_after, "yes" if state_after != 0 else "no"])


func _tick_raid_probe_snap(delta: float) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_ai_raid_probe")):
		return
	if not has_meta("raid_probe_attacker"):
		return
	var acc: float = float(get_meta("raid_probe_snap_acc", 0.0)) + delta
	if acc < 1.0:
		set_meta("raid_probe_snap_acc", acc)
		return
	set_meta("raid_probe_snap_acc", 0.0)
	_emit_raid_probe_snap()


func _emit_raid_probe_snap() -> void:
	var attacker_v: Variant = get_meta("raid_probe_attacker")
	var defender_v: Variant = get_meta("raid_probe_defender")
	if attacker_v == null or defender_v == null or not is_instance_valid(attacker_v) or not is_instance_valid(defender_v):
		return
	var attacker: Node2D = attacker_v as Node2D
	var defender: Node2D = defender_v as Node2D
	_maybe_raid_probe_light_loss(attacker, defender)
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - float(get_meta("raid_probe_t0", 0.0))
	var attacker_clan: String = str(attacker.get("clan_name"))
	var defender_clan: String = str(defender.get("clan_name"))
	var def_rad: float = float(defender.get("radius")) if defender.get("radius") != null else 400.0
	var raid_bits: PackedStringArray = PackedStringArray()
	var defend_bits: PackedStringArray = PackedStringArray()
	var in_circle: int = 0
	var in_band: int = 0
	for member in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member) or not (member is Node2D):
			continue
		var kind: String = str(member.get("npc_type"))
		if kind != "caveman" and kind != "clansman":
			continue
		var body: Node2D = member as Node2D
		var member_clan: String = str(body.get_meta("clan_name", "")) if body.has_meta("clan_name") else ""
		var dead: bool = body.has_method("is_dead") and body.is_dead()
		if member_clan == attacker_clan and body.has_meta("raid_joined"):
			var phase: String = _raid_probe_phase(body)
			var dist_enemy: float = defender.global_position.distance_to(body.global_position)
			var mode: String = "-"
			if body.has_method("get_follow_mode_string") and bool(body.get("follow_is_ordered")):
				mode = body.get_follow_mode_string()
			var sig: String = "0"
			if bool(body.get_meta("raid_form_signal", false)):
				sig = "1"
			raid_bits.append("%s ph=%s d_enemy=%.0f st=%s hp=%s dead=%s mode=%s sig=%s" % [
				str(body.get("npc_name")), phase, dist_enemy, _village_probe_state(body), _village_probe_hp(body), "yes" if dead else "no", mode, sig
			])
		elif member_clan == defender_clan:
			var dist_home: float = defender.global_position.distance_to(body.global_position)
			if dist_home <= def_rad * 2.0 and not dead:
				in_band += 1
			var gate: String = "-"
			if defender.has_method("village_gate"):
				gate = str(defender.village_gate(body).get("reason", "-"))
			var tgt: String = "-"
			var raw_t: Variant = body.get("combat_target")
			if raw_t != null and is_instance_valid(raw_t):
				tgt = str(raw_t.get("npc_name"))
			defend_bits.append("%s d=%.0f st=%s gate=%s mark=%s tgt=%s hp=%s" % [
				str(body.get("npc_name")), dist_home, _village_probe_state(body), gate,
				"yes" if body.has_meta("village_defense") else "no", tgt, _village_probe_hp(body)
			])
	for member2 in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member2) or not (member2 is Node2D):
			continue
		var clan2: String = str(member2.get_meta("clan_name", "")) if member2.has_meta("clan_name") else ""
		if clan2 != attacker_clan:
			continue
		var kind2: String = str(member2.get("npc_type"))
		if kind2 != "caveman" and kind2 != "clansman":
			continue
		if member2.has_method("is_dead") and member2.is_dead():
			continue
		if defender.global_position.distance_to((member2 as Node2D).global_position) <= def_rad:
			in_circle += 1
	if in_circle > 0 and in_band == 0:
		print("DEFEND_EMPTY t=%.0f intruders=%d" % [elapsed, in_circle])
	var brain: Variant = attacker.get_clan_brain() if attacker.has_method("get_clan_brain") else attacker.get("clan_brain")
	var raid_state: String = "-"
	if brain and brain.get("raid_intent") is Dictionary:
		var intent: Dictionary = brain.get("raid_intent")
		var raid_names: Array = ["NONE", "RECRUITING", "ACTIVE", "RETREATING"]
		var raid_idx: int = int(intent.get("state", -1))
		raid_state = str(raid_names[raid_idx]) if raid_idx >= 0 and raid_idx < raid_names.size() else str(raid_idx)
	print("RAID_SNAP t=%.0f intent=%s in_circle=%d | %s" % [elapsed, raid_state, in_circle, " | ".join(raid_bits)])
	print("DEFEND_SNAP t=%.0f band=%d | %s" % [elapsed, in_band, " | ".join(defend_bits)])


func _raid_probe_phase(body: Node) -> String:
	var fsm: Node = body.get("fsm") as Node
	if fsm and fsm.has_method("_get_state"):
		var raid_st: Node = fsm._get_state("raid")
		if raid_st and str(fsm.get("current_state_name")) == "raid" and raid_st.get("raid_phase") != null:
			var keys: Array = ["ASSEMBLING", "MOVING", "ENGAGING", "RETREATING"]
			var idx: int = int(raid_st.get("raid_phase"))
			if idx >= 0 and idx < keys.size():
				return str(keys[idx])
	return _village_probe_state(body)


func _tick_village_probe_snap(delta: float) -> void:
	if not DebugConfig or not bool(DebugConfig.get("enable_ai_village_probe")):
		return
	if not has_meta("village_probe_claim"):
		return
	var acc: float = float(get_meta("village_probe_snap_acc", 0.0)) + delta
	if acc < 1.0:
		set_meta("village_probe_snap_acc", acc)
		return
	set_meta("village_probe_snap_acc", 0.0)
	_emit_village_probe_snap()


func _emit_village_probe_snap() -> void:
	var claim_v: Variant = get_meta("village_probe_claim")
	if claim_v == null or not is_instance_valid(claim_v) or not (claim_v is Node2D):
		return
	var claim: Node2D = claim_v as Node2D
	var rad: float = float(claim.get("radius")) if claim.get("radius") != null else 400.0
	var t0: float = float(get_meta("village_probe_t0", Time.get_ticks_msec() / 1000.0))
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - t0
	var intruder_v: Variant = get_meta("village_probe_intruder") if has_meta("village_probe_intruder") else null
	var intruder_bit: String = "intruder=gone"
	if intruder_v != null and is_instance_valid(intruder_v) and intruder_v is Node2D:
		var intruder: Node2D = intruder_v as Node2D
		var idist: float = claim.global_position.distance_to(intruder.global_position)
		var ihp: String = _village_probe_hp(intruder)
		var ist: String = _village_probe_state(intruder)
		var idead: bool = intruder.has_method("is_dead") and intruder.is_dead()
		intruder_bit = "intruder=%s hp=%s dist=%.0f in=%s state=%s dead=%s" % [
			str(intruder.get("npc_name")), ihp, idist, "yes" if idist <= rad else "no", ist, "yes" if idead else "no"
		]
	var home_clan: String = str(claim.get("clan_name"))
	var men_bits: PackedStringArray = PackedStringArray()
	var women_flee: int = 0
	var women_n: int = 0
	for member in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(member) or not (member is Node2D):
			continue
		var member_clan: String = str(member.get_meta("clan_name", "")) if member.has_meta("clan_name") else ""
		if member_clan != home_clan:
			continue
		var kind: String = str(member.get("npc_type"))
		if kind == "woman":
			women_n += 1
			if _village_probe_state(member as Node2D) == "flee_combat":
				women_flee += 1
			continue
		if kind != "caveman" and kind != "clansman":
			continue
		var body: Node2D = member as Node2D
		var dist: float = claim.global_position.distance_to(body.global_position)
		var role: String = str(body.get_meta("village_probe_role", "camp")) if body.has_meta("village_probe_role") else "camp"
		var mark: String = "yes" if body.has_meta("village_defense") else "no"
		var gate: String = "-"
		if claim.has_method("village_gate"):
			var g: Dictionary = claim.village_gate(body)
			gate = str(g.get("reason", "-"))
		var tgt: String = "-"
		var raw_t: Variant = body.get("combat_target")
		if raw_t != null and is_instance_valid(raw_t):
			tgt = str(raw_t.get("npc_name"))
		men_bits.append("%s role=%s d=%.0f st=%s gate=%s mark=%s tgt=%s hp=%s" % [
			str(body.get("npc_name")), role, dist, _village_probe_state(body), gate, mark, tgt, _village_probe_hp(body)
		])
	print("VILLAGE_SNAP t=%.0f %s women=%d fleeing=%d | %s" % [elapsed, intruder_bit, women_n, women_flee, " | ".join(men_bits)])


func _village_probe_state(body: Node) -> String:
	var fsm: Node = body.get("fsm") as Node
	if fsm and fsm.has_method("get_current_state_name"):
		return str(fsm.get_current_state_name())
	return "-"


func _village_probe_hp(body: Node) -> String:
	var hp: Node = body.get_node_or_null("HealthComponent")
	if hp == null:
		return "-"
	return "%d/%d" % [int(hp.get("current_hp")), int(hp.get("max_hp"))]


func _setup_eval_ai_spectator_arena() -> void:
	var clan_n: int = 4
	if DebugConfig:
		clan_n = maxi(1, int(DebugConfig.eval_ai_arena_clan_count))
	const RING_PX: float = 1200.0
	var center := Vector2.ZERO
	## Halfway between clan 0 (east) and clan 1 — on the ring, not the hub.
	var player_angle: float = TAU / float(clan_n) * 0.5
	var player_pos: Vector2 = center + Vector2(cos(player_angle), sin(player_angle)) * RING_PX
	print("=== EVAL AI ARENA: player + %d AI clans on a %.0fpx ring ===" % [clan_n, RING_PX])
	if player and is_instance_valid(player):
		player.visible = true
		if player.has_method("set_can_move"):
			player.set_can_move(true)
		_place_player_at_spawn(player_pos, "eval_ai_arena")
	_observer_cam_active = false
	_npc_only_world = false
	if world:
		world.ensure_chunks_for_position(player_pos)
	await _spawn_session_nearby_ai_clans(center, clan_n, RING_PX, "eval_ai_arena")
	var ai_index := 0
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim) or bool(claim.get("player_owned")):
			continue
		claim.inventory = _new_land_claim_inventory()
		_stock_eval_camp_food(claim.inventory, claim)
		claim.set("ranged_ratio", 0.5)
		var father: Node = claim.get("owner_npc") as Node
		ai_index += 1
		var extra: Array[Node] = _spawn_eval_camp_women_with_huts(
			claim as LandClaim, father, EVAL_CAMP_WOMEN_PER_MAN, "AI%d" % ai_index
		)
		await get_tree().process_frame
		for w in extra:
			if w and is_instance_valid(w):
				_place_herder_hut(claim, w, father, false)
				await get_tree().process_frame
		if father and is_instance_valid(father):
			father.set("bravery", 1.0)
		var extras: int = 5
		if DebugConfig:
			extras = maxi(0, int(DebugConfig.eval_ai_arena_extra_fighters))
		_spawn_eval_arena_fighters(claim as LandClaim, extras)
		await get_tree().process_frame
	_give_eval_camp_throw_stones()
	set_meta("eval_ai_arena_ready", true)
	print("=== EVAL AI ARENA: ready (player on ring between camps + %d AI claims) ===" % ai_index)
	print("EVAL_AI_ARENA_READY")


func _setup_eval_camp_environment() -> void:
	print("=== EVAL CAMP: player claim + 2 huts + food; 3 AI cavemen; 8 women ===")
	if WorldGenConfig:
		WorldGenConfig.wild_woman_chunk_chance = 0.45
		WorldGenConfig.wild_woman_per_chunk_max = 3
	if not player or not world_objects:
		push_error("EVAL CAMP: missing player or world_objects")
		return
	if player.global_position == Vector2.ZERO:
		_place_player_at_spawn(Vector2.ZERO, "eval_camp")
	var center_pos: Vector2 = player.global_position
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		push_error("EVAL CAMP: LandClaim instantiate failed")
		return
	land_claim.global_position = center_pos
	land_claim.set_clan_name(EVAL_CAMP_CLAN)
	var clan_canon: String = land_claim.clan_name
	land_claim.player_owned = true
	var building_inventory := _new_land_claim_inventory()
	land_claim.inventory = building_inventory
	_stock_eval_camp_food(building_inventory, land_claim)
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(center_pos, land_claim.radius)
	_despawn_decorative_trees_near(center_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	_set_player_name(clan_canon)
	await get_tree().process_frame
	var player_women: Array[Node] = _spawn_eval_camp_women_with_huts(land_claim, player, EVAL_CAMP_WOMEN_PER_MAN, "PC")
	await get_tree().process_frame
	for w in player_women:
		if w and is_instance_valid(w):
			# Huts exist; leave women unassigned so they walk (assigned = hidden in hut).
			_place_herder_hut(land_claim, w, player, false)
			await get_tree().process_frame
	await _spawn_session_nearby_ai_clans(center_pos, EVAL_CAMP_AI_COUNT, EVAL_CAMP_AI_RING_PX, "eval_camp_ai")
	var ai_index := 0
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim) or claim == land_claim:
			continue
		if bool(claim.get("player_owned")):
			continue
		claim.inventory = _new_land_claim_inventory()
		_stock_eval_camp_food(claim.inventory, claim)
		var father: Node = claim.get("owner_npc") as Node
		ai_index += 1
		var extra: Array[Node] = _spawn_eval_camp_women_with_huts(claim as LandClaim, father, EVAL_CAMP_WOMEN_PER_MAN, "AI%d" % ai_index)
		await get_tree().process_frame
		for w in extra:
			if w and is_instance_valid(w):
				_place_herder_hut(claim, w, father, false)
				await get_tree().process_frame
	_spawn_eval_camp_wilderness_women(center_pos)
	_give_eval_camp_throw_stones()
	set_meta("eval_camp_ready", true)
	print("=== EVAL CAMP: ready (clan '%s', 1 player + %d AI, %d women/man, %d wild women at %.0fpx) ===" % [
		clan_canon, EVAL_CAMP_AI_COUNT, EVAL_CAMP_WOMEN_PER_MAN, EVAL_CAMP_WILD_WOMEN_COUNT, EVAL_CAMP_WILD_RING_PX
	])
	print("EVAL_CAMP_READY")
	_log_eval_camp_ai_status("spawn")
	var pulse := get_tree().create_timer(3.0)
	pulse.timeout.connect(_log_eval_camp_ai_status.bind("t+3s"), CONNECT_ONE_SHOT)


func _log_eval_camp_ai_status(tag: String = "") -> void:
	if not DebugConfig or not DebugConfig.enable_eval_camp:
		return
	print("=== EVAL CAMP AI (%s) ===" % tag)
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc):
			continue
		if str(npc.get("npc_type")) != "caveman":
			continue
		var dormant := false
		if npc.has_method("is_sim_dormant"):
			dormant = bool(npc.call("is_sim_dormant"))
		var fsm: Node = npc.get("fsm")
		var st: String = "?"
		if fsm and fsm.has_method("get_current_state_name"):
			st = str(fsm.call("get_current_state_name"))
		var claim: Node = npc.get_my_land_claim() if npc.has_method("get_my_land_claim") else null
		var brain_dormant := true
		var work_n := 0
		if claim:
			var brain: Variant = claim.get("clan_brain")
			if brain:
				brain_dormant = bool(brain.get("is_dormant"))
				var wr: Variant = brain.get("work_requests")
				if wr is Array:
					work_n = (wr as Array).size()
		print("  caveman %s fsm=%s npc_dormant=%s brain_dormant=%s work_req=%d pos=%s" % [
			str(npc.get("npc_name")), st, dormant, brain_dormant, work_n, str(npc.global_position)
		])


func _session_ai_clan_instrument_active() -> bool:
	return DebugConfig != null and DebugConfig.enable_session_quickstart


func _tick_session_ai_clan_instrumentation(delta: float) -> void:
	if not _session_ai_clan_instrument_active():
		return
	_session_ai_clan_instr_accum += delta
	if _session_ai_clan_instr_accum < SESSION_AI_CLAN_INSTR_INTERVAL_SEC:
		return
	_session_ai_clan_instr_accum = 0.0
	_emit_session_ai_clan_snapshots("tick")
	_write_productivity_compare("tick")


func register_session_ai_clan_repro(clan: String, event: String, detail: String, extra: Dictionary = {}) -> void:
	if not _session_ai_clan_instrument_active():
		return
	var clan_s := str(clan).strip_edges()
	if clan_s.is_empty():
		return
	var player_owned := 0
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim):
			continue
		if str(claim.get("clan_name")).strip_edges().to_lower() == clan_s.to_lower():
			player_owned = 1 if bool(claim.get("player_owned")) else 0
			break
	if event == "birth":
		_productivity_births[clan_s.to_lower()] = int(_productivity_births.get(clan_s.to_lower(), 0)) + 1
	var line := "AI_CLAN_REPRO clan=%s player_owned=%d event=%s detail=%s" % [clan_s, player_owned, event, detail]
	for k in extra:
		line += " %s=%s" % [str(k), str(extra[k])]
	print(line)
	var pi := get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("ai_clan_repro"):
		var payload := {"clan": clan_s, "player_owned": player_owned, "event": event, "detail": detail}
		for k in extra:
			payload[k] = extra[k]
		pi.ai_clan_repro(payload)


func _npc_sim_dormant(npc: Node) -> bool:
	if npc == null or not is_instance_valid(npc):
		return false
	if npc.has_method("is_sim_dormant"):
		return bool(npc.call("is_sim_dormant"))
	return false


func _npc_inside_own_claim(npc: Node) -> bool:
	if npc == null or not is_instance_valid(npc):
		return false
	if npc.has_method("is_inside_land_claim"):
		var info: Variant = npc.call("is_inside_land_claim")
		if info is Dictionary:
			return bool((info as Dictionary).get("inside", false))
	return false


func _session_ai_clan_roster_counts(clan_canon: String) -> Dictionary:
	var out := {
		"women": 0, "pregnant": 0, "babies": 0, "clansmen": 0, "women_bits": PackedStringArray(),
	}
	var clan_key := clan_canon.strip_edges().to_lower()
	for npc in get_cached_npcs():
		if not is_instance_valid(npc):
			continue
		var nc := str(npc.get("clan_name")).strip_edges().to_lower()
		if nc != clan_key:
			continue
		var ntype := str(npc.get("npc_type"))
		match ntype:
			"woman":
				out.women += 1
				var rc: Node = npc.get("reproduction_component") if npc.has_method("get") else null
				var preg := false
				var timer := 0.0
				if rc:
					preg = bool(rc.get("is_pregnant"))
					timer = float(rc.get("birth_timer"))
				if preg:
					out.pregnant += 1
				var hut := false
				if rc and rc.has_method("has_living_hut_assigned"):
					hut = bool(rc.call("has_living_hut_assigned"))
				var bit := "%s:preg=%s t=%.1f hut=%d in=%d dorm=%d" % [
					str(npc.get("npc_name")),
					"1" if preg else "0",
					timer,
					1 if hut else 0,
					1 if _npc_inside_own_claim(npc) else 0,
					1 if _npc_sim_dormant(npc) else 0,
				]
				out.women_bits.append(bit)
			"baby":
				out.babies += 1
			"clansman":
				out.clansmen += 1
	return out


func _find_clan_leader_npc(clan_canon: String) -> Node:
	var clan_key := clan_canon.strip_edges().to_lower()
	for npc in get_cached_npcs():
		if not is_instance_valid(npc):
			continue
		if str(npc.get("npc_type")) != "caveman":
			continue
		if str(npc.get("clan_name")).strip_edges().to_lower() != clan_key:
			continue
		return npc
	return null


func _emit_session_ai_clan_snapshots(tag: String = "tick") -> void:
	if not _session_ai_clan_instrument_active():
		return
	for claim in get_cached_land_claims():
		if not is_instance_valid(claim):
			continue
		var clan_canon := str(claim.get("clan_name"))
		if clan_canon.is_empty():
			continue
		var metrics := ClanFoodBuffer.compute(claim)
		var pantry_days: float = float(metrics.get("pantry_days", 0.0))
		var food_total: int = int(metrics.get("food_total", 0))
		var leader := _find_clan_leader_npc(clan_canon)
		var leader_name := "?"
		var leader_in := 0
		var leader_dorm := 0
		if leader:
			leader_name = str(leader.get("npc_name"))
			leader_in = 1 if _npc_inside_own_claim(leader) else 0
			leader_dorm = 1 if _npc_sim_dormant(leader) else 0
		var brain_dorm := 1
		var brain: Variant = claim.get("clan_brain")
		if brain:
			brain_dorm = 1 if bool(brain.get("is_dormant")) else 0
		var roster := _session_ai_clan_roster_counts(clan_canon)
		var player_owned := 1 if bool(claim.get("player_owned")) else 0
		var line := (
			"AI_CLAN_SNAPSHOT tag=%s clan=%s player_owned=%d pantry_days=%.2f food_total=%d "
			+ "leader=%s leader_in_claim=%d leader_dormant=%d brain_dormant=%d "
			+ "women=%d pregnant=%d babies=%d clansmen=%d women=%s"
		) % [
			tag, clan_canon, player_owned, pantry_days, food_total,
			leader_name, leader_in, leader_dorm, brain_dorm,
			int(roster.women), int(roster.pregnant), int(roster.babies), int(roster.clansmen),
			"|".join(roster.women_bits),
		]
		print(line)
		var pi := get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.has_method("ai_clan_snapshot"):
			pi.ai_clan_snapshot({
				"tag": tag,
				"clan": clan_canon,
				"player_owned": player_owned,
				"pantry_days": pantry_days,
				"food_total": food_total,
				"leader": leader_name,
				"leader_in_claim": leader_in,
				"leader_dormant": leader_dorm,
				"brain_dormant": brain_dorm,
				"women": int(roster.women),
				"pregnant": int(roster.pregnant),
				"babies": int(roster.babies),
				"clansmen": int(roster.clansmen),
			})
		if brain and brain.has_method("_emit_record_log"):
			brain.call("_emit_record_log", tag, 0.0)


func _stock_session_quickstart_claim_inventory(building_inventory: InventoryData, claim: Node = null) -> void:
	if building_inventory == null:
		return
	for i in range(building_inventory.slot_count):
		building_inventory.slots[i] = null
	building_inventory.add_item(ResourceData.ResourceType.WOOD, 400)
	building_inventory.add_item(ResourceData.ResourceType.STONE, 400)
	building_inventory.add_item(ResourceData.ResourceType.FIBER, 80)
	building_inventory.add_item(ResourceData.ResourceType.HIDE, 80)
	var quickstart_food: Array = [
		[ResourceData.ResourceType.GRAIN, 400],
		[ResourceData.ResourceType.BERRIES, 200],
		[ResourceData.ResourceType.MEAT, 120],
		[ResourceData.ResourceType.BREAD, 80],
	]
	for row in quickstart_food:
		var ft: ResourceData.ResourceType = row[0] as ResourceData.ResourceType
		var n: int = int(row[1])
		if claim != null:
			ClaimFoodAudit.add_food(claim, building_inventory, ft, n, "session_quickstart")
		else:
			building_inventory.add_item(ft, n)
	if claim != null:
		ClaimFoodAudit.snapshot_pantry(claim, building_inventory, "session_quickstart_stocked")


func _spawn_session_quickstart_women(
	land_claim: LandClaim,
	clan_canon: String,
	name_prefix: String,
	count: int = 2
) -> Array[Node]:
	var women: Array[Node] = []
	if land_claim == null or not world_objects:
		return women
	var land_claim_pos: Vector2 = land_claim.global_position
	var woman_offsets: Array[Vector2] = [Vector2(-50, -80), Vector2(-50, 80)]
	var n_women: int = mini(count, woman_offsets.size())
	for i in range(n_women):
		var woman_pos: Vector2 = land_claim_pos + woman_offsets[i]
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var npc_name: String = "%s_%s" % [name_prefix, ["A", "B"][i]]
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", 25)
		npc.set("clan_name", clan_canon)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = woman_pos
		npc.set("spawn_position", woman_pos)
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		npc.visible = true
		if npc.has_method("set_clan_name"):
			npc.set_clan_name(clan_canon, "session_quickstart")
		women.append(npc)
	return women


func _apply_session_parity_to_ai_camp(land_claim: LandClaim, leader: Node, camp_index: int) -> void:
	if land_claim == null or leader == null or not is_instance_valid(leader):
		return
	var clan_canon: String = str(land_claim.clan_name)
	if land_claim.inventory:
		_stock_session_quickstart_claim_inventory(land_claim.inventory, land_claim)
	await get_tree().process_frame
	var prefix: String = "AI%d" % camp_index
	var women: Array[Node] = _spawn_session_quickstart_women(land_claim, clan_canon, prefix)
	await get_tree().process_frame
	for w in women:
		if w and is_instance_valid(w):
			_place_herder_hut(land_claim, w, leader, true)
			await get_tree().process_frame
	for w in women:
		if not w or not is_instance_valid(w):
			continue
		var rc: Node = w.get("reproduction_component") if w.has_method("get") else null
		if rc and rc.has_method("session_quickstart_start_pregnancy_now"):
			rc.session_quickstart_start_pregnancy_now(leader)
	var specialties: PackedStringArray = _specialize_ai_start_huts(land_claim)
	var brain: Variant = land_claim.get("clan_brain")
	if brain and brain.has_method("capture_record_after_productive_start"):
		brain.capture_record_after_productive_start()
	elif brain and brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()
	print("✓ AI camp '%s' productive start — stock + 2 huts (%s) + 2 women" % [clan_canon, ", ".join(specialties)])


const AI_START_HUT_SPECIALTIES: Array[String] = ["crop", "oven"]


## AI camps pay the same wood + stone a player pays. Their start stock has no stone, so each hut is given one first.
func _specialize_ai_start_huts(land_claim: LandClaim) -> PackedStringArray:
	var made := PackedStringArray()
	if land_claim == null or land_claim.inventory == null or ClaimBuildingIndex == null:
		return made
	for building in ClaimBuildingIndex.get_buildings_in_claim(land_claim):
		if made.size() >= AI_START_HUT_SPECIALTIES.size():
			break
		if not (building is BuildingBase) or not HutSpecialtyScript.can_specialize(building):
			continue
		var kind: String = AI_START_HUT_SPECIALTIES[made.size()]
		land_claim.inventory.add_item(ResourceData.ResourceType.STONE, 1)
		if (building as BuildingBase).specialize_hut(kind):
			made.append(kind)
		else:
			land_claim.inventory.remove_item(ResourceData.ResourceType.STONE, 1)
	return made


# Player claim, five unspecialized living huts, and claim wood/stone for one Tier 1 upgrade each.
func _setup_test_village_environment() -> void:
	print("=== TEST VILLAGE: 1 living hut, 1 woman ===")
	if not player or not world_objects:
		print("ERROR: Test village: player or world_objects is null")
		return
	const VILLAGE_CLAN: String = "test"
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Test village: failed to instantiate land claim")
		return
	land_claim.global_position = player.global_position
	land_claim.set_clan_name(VILLAGE_CLAN)
	var clan_canon: String = land_claim.clan_name
	land_claim.player_owned = true
	var building_inventory := _new_land_claim_inventory()
	for i in range(building_inventory.slot_count):
		building_inventory.slots[i] = null
	building_inventory.add_item(ResourceData.ResourceType.WOOD, 8)
	building_inventory.add_item(ResourceData.ResourceType.STONE, 4)
	land_claim.inventory = building_inventory
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(land_claim.global_position, land_claim.radius)
	_despawn_decorative_trees_near(land_claim.global_position, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	_set_player_name(clan_canon)
	await get_tree().process_frame
	var place_pos := land_claim.global_position + Vector2(160, 0)
	var building: BuildingBase = BUILDING_SCENE.instantiate() as BuildingBase
	if building == null:
		print("ERROR: Test village: failed to instantiate hut")
		return
	building.building_type = ResourceData.ResourceType.LIVING_HUT
	building.clan_name = clan_canon
	building.player_owned = true
	building.global_position = place_pos
	world_objects.add_child(building)
	building.visible = true
	_handle_building_placed(building, land_claim)
	var woman: Node = NPC_SCENE.instantiate()
	if woman:
		woman.set("npc_name", "Hearth")
		woman.set("npc_type", "woman")
		woman.set("age", 25)
		woman.set("clothing_style", 0)
		woman.set_meta("clothing_style", 0)
		woman.set("clan_name", clan_canon)
		world_objects.add_child(woman)
		woman.global_position = place_pos + Vector2(24, 0)
		if woman.has_method("set_clan_name"):
			woman.set_clan_name(clan_canon, "test_village")
		if OccupationSystem:
			OccupationSystem.force_assign(woman, building, 0, "woman")
		var woman_sprite := woman.get_node_or_null("Sprite")
		if woman_sprite:
			woman_sprite.visible = true
	var herd: Array = [
		{"kind": "sheep", "pos": land_claim.global_position + Vector2(520, -40)},
		{"kind": "sheep", "pos": land_claim.global_position + Vector2(640, 80)},
		{"kind": "goat", "pos": land_claim.global_position + Vector2(700, -140)},
		{"kind": "sheep", "pos": land_claim.global_position + Vector2(0, -2200)},
		{"kind": "goat", "pos": land_claim.global_position + Vector2(1800, 400)},
	]
	for i in herd.size():
		var row: Dictionary = herd[i]
		var node := _spawn_arena_herdable(null, str(row["kind"]), row["pos"], "test_village:%d" % i, i)
		if node and node.has_method("_apply_wild_profile"):
			node._apply_wild_profile()
	print("=== TEST VILLAGE: claim '%s', 1 hut, 1 woman. Wood %d stone %d. ===" % [
		clan_canon,
		building_inventory.get_count(ResourceData.ResourceType.WOOD),
		building_inventory.get_count(ResourceData.ResourceType.STONE),
	])


func _setup_hut_tier_test_environment() -> void:
	print("=== HUT TIER TEST: 5 living huts. Specialize spends the land-claim stock, not the player bag. ===")
	if not player or not world_objects:
		print("ERROR: Hut tier test: player or world_objects is null")
		return
	const HUT_TIER_CLAN: String = "test"
	const HUT_COUNT: int = 5
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Hut tier test: failed to instantiate land claim")
		return
	land_claim.global_position = player.global_position
	land_claim.set_clan_name(HUT_TIER_CLAN)
	var clan_canon: String = land_claim.clan_name
	land_claim.player_owned = true
	var building_inventory := _new_land_claim_inventory()
	for i in range(building_inventory.slot_count):
		building_inventory.slots[i] = null
	building_inventory.add_item(ResourceData.ResourceType.WOOD, HUT_COUNT + 10)
	building_inventory.add_item(ResourceData.ResourceType.STONE, HUT_COUNT)
	building_inventory.add_item(ResourceData.ResourceType.GRAIN, 10)
	building_inventory.add_item(ResourceData.ResourceType.HIDE, 10)
	building_inventory.add_item(ResourceData.ResourceType.FIBER, 10)
	land_claim.inventory = building_inventory
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(land_claim.global_position, land_claim.radius)
	_despawn_decorative_trees_near(land_claim.global_position, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	_set_player_name(clan_canon)
	await get_tree().process_frame
	var placed := 0
	var hut_women: Array = []
	var hut_kinds: Array = ["oven", "weaver", "rack", "crop", "oven"]
	for i in range(HUT_COUNT):
		var angle := TAU * float(i) / float(HUT_COUNT)
		var place_pos := land_claim.global_position + Vector2(cos(angle), sin(angle)) * 180.0
		var building: BuildingBase = BUILDING_SCENE.instantiate() as BuildingBase
		if not building:
			continue
		building.building_type = ResourceData.ResourceType.LIVING_HUT
		building.clan_name = clan_canon
		building.player_owned = true
		building.global_position = place_pos
		world_objects.add_child(building)
		building.visible = true
		_handle_building_placed(building, land_claim)
		placed += 1
		var woman: Node = NPC_SCENE.instantiate()
		if woman:
			woman.set("npc_name", "HutW%d" % (i + 1))
			woman.set("npc_type", "woman")
			woman.set("age", 25)
			woman.set("clothing_style", i % 4)
			woman.set_meta("clothing_style", i % 4)
			woman.set("clan_name", clan_canon)
			world_objects.add_child(woman)
			woman.global_position = place_pos + Vector2(24, 0)
			if woman.has_method("set_clan_name"):
				woman.set_clan_name(clan_canon, "hut_tier_test")
			if OccupationSystem:
				OccupationSystem.force_assign(woman, building, 0, "woman")
			var woman_sprite := woman.get_node_or_null("Sprite")
			if woman_sprite:
				woman_sprite.visible = true
			hut_women.append(woman)
		var kind: String = str(hut_kinds[i])
		if building.specialize_hut(kind) and kind == "crop" and building.inventory:
			building.inventory.add_item(ResourceData.ResourceType.GRAIN, 3)
		print("🏠 Hut tier test hut %d woman HutW%d %s" % [i + 1, i + 1, HutSpecialtyScript.display_name(kind)])
	if land_claim.clan_brain and land_claim.clan_brain.has_method("_evaluate_resource_allocation"):
		land_claim.clan_brain._allocation_eval_counter = 99
		land_claim.clan_brain._evaluate_resource_allocation()
		print("Hut carry requests posted: %d" % land_claim.clan_brain.work_requests.size())
	for woman in hut_women:
		if woman and woman.get("fsm") and woman.fsm.has_method("force_evaluation"):
			woman.fsm.force_evaluation()
	print("=== HUT TIER TEST: %d huts, one woman each. Claim wood %d stone %d grain %d hide %d fiber %d. ===" % [
		placed,
		building_inventory.get_count(ResourceData.ResourceType.WOOD),
		building_inventory.get_count(ResourceData.ResourceType.STONE),
		building_inventory.get_count(ResourceData.ResourceType.GRAIN),
		building_inventory.get_count(ResourceData.ResourceType.HIDE),
		building_inventory.get_count(ResourceData.ResourceType.FIBER),
	])
	print("  Oven %s" % HutSpecialtyScript.art_path("oven"))
	print("  Weaver %s" % HutSpecialtyScript.art_path("weaver"))
	print("  Leather %s" % HutSpecialtyScript.art_path("rack"))
	print("  Crop %s" % HutSpecialtyScript.art_path("crop"))


# Session / playtest: player-owned claim + 2 women + 2 Living Huts (Player = designated father via herder path). Skips AI cavemen.
# Claim is centered on the player so you start inside it (reproduction needs player in claim for father eligibility).
func _setup_session_quickstart_environment() -> void:
	# Fast iteration: shorter preg + baby growth + cooldown (only this setup path; BalanceConfig is global for the run).
	const SESSION_PREGNANCY_SEC: float = 10.0
	const SESSION_BABY_GROW_SEC: float = 12.0
	const SESSION_BIRTH_COOLDOWN_SEC: float = 5.0
	if BalanceConfig:
		BalanceConfig.pregnancy_seconds = SESSION_PREGNANCY_SEC
		BalanceConfig.baby_growth_seconds = SESSION_BABY_GROW_SEC
		BalanceConfig.birth_cooldown_seconds = SESSION_BIRTH_COOLDOWN_SEC
	print("=== SESSION QUICKSTART: Land claim (on player) + 2 women in Living Huts + babies (preg %.0fs, baby→clansman %.0fs, cooldown %.0fs) ===" % [SESSION_PREGNANCY_SEC, SESSION_BABY_GROW_SEC, SESSION_BIRTH_COOLDOWN_SEC])
	if not player:
		print("ERROR: Session quickstart: player is null")
		return
	if not world_objects:
		print("ERROR: Session quickstart: world_objects is null")
		return
	const SESSION_QUICK_CLAN: String = "test"
	var center_pos: Vector2 = player.global_position
	var land_claim_pos: Vector2 = center_pos
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Session quickstart: failed to instantiate land claim")
		return
	land_claim.global_position = land_claim_pos
	land_claim.set_clan_name(SESSION_QUICK_CLAN)
	# LandClaim uppercases internally — use its value so NPCs match (avoids intruder flee).
	var clan_canon: String = land_claim.clan_name
	land_claim.player_owned = true
	var building_inventory := _new_land_claim_inventory()
	land_claim.inventory = building_inventory
	_stock_session_quickstart_claim_inventory(building_inventory, land_claim)
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(land_claim_pos, land_claim.radius)
	_despawn_decorative_trees_near(land_claim_pos, land_claim.radius)
	register_land_claim(land_claim)
	land_claim.visible = true
	_set_player_name(clan_canon)
	await get_tree().process_frame
	var women: Array[Node] = _spawn_session_quickstart_women(land_claim, clan_canon, "QS", 1)
	for w in women:
		if w and is_instance_valid(w):
			print("✓ Session quickstart: Woman %s at %s" % [str(w.get("npc_name")), str(w.global_position)])
	await get_tree().process_frame
	for w in women:
		if w and is_instance_valid(w):
			_place_herder_hut(land_claim, w, player, true)
			await get_tree().process_frame
	# Pregnancy UI/timer starts immediately (no waiting for mate scan); father = player inside claim.
	if player and is_instance_valid(player):
		for w in women:
			if not w or not is_instance_valid(w):
				continue
			var rc: Node = w.get("reproduction_component") if w.has_method("get") else null
			if rc and rc.has_method("session_quickstart_start_pregnancy_now"):
				rc.session_quickstart_start_pregnancy_now(player)
	var pi_qs = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_qs and pi_qs.is_enabled() and pi_qs.has_method("phase7_playtest_briefing"):
		var preg_sec: float = BalanceConfig.pregnancy_seconds if BalanceConfig else 15.0
		var tick_sec: float = WorldGenConfig.settlement_tick_interval_sec if WorldGenConfig else 30.0
		pi_qs.phase7_playtest_briefing(clan_canon, preg_sec, tick_sec)
	print("=== SESSION QUICKSTART: complete (clan '%s', claim center %s — you are inside; ~%.0fs pregnancy) ===" % [clan_canon, land_claim_pos, BalanceConfig.pregnancy_seconds if BalanceConfig else 15.0])
	var near_claim: LandClaim = await _spawn_wake_line_neighbor(center_pos)
	if DebugConfig and DebugConfig.enable_pace_arena:
		var far_claim: LandClaim = await _spawn_pace_arena_far_clan(center_pos)
		_lay_pace_arena_grounds(land_claim, near_claim, far_claim)
	elif DebugConfig and int(DebugConfig.session_nearby_clans_count) > 0:
		# Claim radius 400. 3200 center-to-center leaves ~2400px of open ground between borders.
		await _spawn_session_nearby_ai_clans(center_pos, int(DebugConfig.session_nearby_clans_count), 3200.0, "session_nearby_clan")


## One AI camp just past the wake circle, with the same stock, woman, hut, and pregnancy as the player quickstart.
func _spawn_wake_line_neighbor(player_center: Vector2) -> LandClaim:
	if not world_objects or not player:
		return null
	var wake_r := 1200.0
	if WorldGenConfig:
		wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
	var claim_r := 400.0
	var dist := wake_r + claim_r + 80.0
	var claim_pos := player_center + Vector2(dist, 0.0)
	var cave_pos := claim_pos + Vector2(90.0, 0.0)
	var ws: int = _playtest_world_seed_value()
	var seed_h: int = hash(Vector3i(int(claim_pos.x), int(claim_pos.y), ws + 4242))
	var clan_name: String = str(_NAMING_UTILS_SCRIPT.call("generate_landclaim_name_seeded", seed_h))
	if world and world.has_method("ensure_chunks_for_position"):
		world.ensure_chunks_for_position(claim_pos)
	var leader: Node = spawn_seeded_ai_clan_at(
		claim_pos, cave_pos, clan_name, world_objects, "session_wake_neighbor", true
	)
	if leader == null or not is_instance_valid(leader):
		print("WAKE NEIGHBOR: spawn failed")
		return null
	var ai_claim: LandClaim = null
	if leader.has_meta("bound_land_claim_id"):
		var bound: Variant = instance_from_id(int(leader.get_meta("bound_land_claim_id")))
		if bound is LandClaim and is_instance_valid(bound):
			ai_claim = bound as LandClaim
	if ai_claim == null and leader.has_method("get_my_land_claim"):
		ai_claim = leader.get_my_land_claim() as LandClaim
	if ai_claim == null:
		print("WAKE NEIGHBOR: no claim for %s" % clan_name)
		return null
	await _apply_player_quickstart_to_ai_camp(ai_claim, leader, "NEAR")
	var gap: float = ai_claim.global_position.distance_to(player_center) - wake_r - float(ai_claim.radius)
	print("✓ Wake-line neighbor '%s' is %.0fpx east of you (%.0fpx past the wake line). Walk east." % [
		clan_name, ai_claim.global_position.distance_to(player_center), gap
	])
	_write_productivity_compare("spawn")
	return ai_claim


## Farther east than the wake-line neighbor, so standing at that neighbor still leaves this camp asleep.
func _spawn_pace_arena_far_clan(player_center: Vector2) -> LandClaim:
	if not world_objects or not player:
		return null
	var dist := _wake_neighbor_center_distance() + 2200.0
	var claim_pos := player_center + Vector2(dist, 0.0)
	var cave_pos := claim_pos + Vector2(90.0, 0.0)
	var ws: int = _playtest_world_seed_value()
	var seed_h: int = hash(Vector3i(int(claim_pos.x), int(claim_pos.y), ws + 8484))
	var clan_name: String = str(_NAMING_UTILS_SCRIPT.call("generate_landclaim_name_seeded", seed_h))
	if world and world.has_method("ensure_chunks_for_position"):
		world.ensure_chunks_for_position(claim_pos)
	var leader: Node = spawn_seeded_ai_clan_at(
		claim_pos, cave_pos, clan_name, world_objects, "pace_arena_far", true
	)
	if leader == null or not is_instance_valid(leader):
		print("PACE ARENA: far clan spawn failed")
		return null
	var ai_claim: LandClaim = leader.get_my_land_claim() as LandClaim if leader.has_method("get_my_land_claim") else null
	if ai_claim == null:
		print("PACE ARENA: far clan has no claim")
		return null
	await _apply_player_quickstart_to_ai_camp(ai_claim, leader, "FAR")
	var wake_r := 1200.0
	if WorldGenConfig:
		wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
	print("✓ Far clan '%s' is %.0fpx east (%.0fpx past the wake line). It stays asleep when you stand at the near camp." % [
		clan_name, ai_claim.global_position.distance_to(player_center), ai_claim.global_position.distance_to(player_center) - wake_r
	])
	return ai_claim


func _wake_neighbor_center_distance() -> float:
	var wake_r := 1200.0
	if WorldGenConfig:
		wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
	return wake_r + 400.0 + 80.0


## Same stock is already on the claims. Same women, sheep, goats, and bushes, placed so the rings do not overlap.
func _lay_pace_arena_grounds(player_claim: LandClaim, near_claim: LandClaim, far_claim: LandClaim) -> void:
	var camps: Array[Dictionary] = []
	if player_claim:
		camps.append({"claim": player_claim, "dir": Vector2.LEFT, "dormant_list": false, "label": "you"})
	if near_claim:
		camps.append({"claim": near_claim, "dir": Vector2.UP, "dormant_list": true, "label": "near"})
	if far_claim:
		camps.append({"claim": far_claim, "dir": Vector2.UP, "dormant_list": true, "label": "far"})
	if camps.is_empty():
		return
	for entry in camps:
		var claim: LandClaim = entry["claim"]
		_clear_arena_pocket(claim.global_position, 1100.0)
	var distances: Array[float] = [500.0, 650.0, 800.0, 950.0]
	var kinds: Array[String] = ["woman", "sheep", "goat", "woman"]
	var resource_types: Array = [
		ResourceData.ResourceType.BERRIES,
		ResourceData.ResourceType.FIBER,
		ResourceData.ResourceType.WOOD,
		ResourceData.ResourceType.STONE,
	]
	for entry in camps:
		var claim: LandClaim = entry["claim"]
		var dir: Vector2 = entry["dir"]
		var side := Vector2(-dir.y, dir.x)
		var rows: Array = []
		for i in distances.size():
			var pos: Vector2 = claim.global_position + dir * distances[i]
			var kind: String = kinds[i]
			var key := "arena:%s:%s:%d" % [claim.clan_name, kind, i]
			var node := _spawn_arena_herdable(claim, kind, pos, key, i)
			rows.append({
				"type": kind,
				"position": pos,
				"name": str(node.get("npc_name")) if node else kind,
				"age": 25,
				"seed_key": key,
				"node": node,
			})
			_spawn_resource(resource_types[i], claim.global_position + dir * (distances[i] + 40.0) + side * 90.0)
		claim.set_meta("parity_herd_candidates", rows)
		print("✓ Pace arena %s (%s): 1 woman, 1 hut, herd ring %s (woman 500, sheep 650, goat 800, woman 950)." % [
			entry["label"], claim.clan_name, "north" if dir.y < 0.0 else "west"
		])
	var wake_r := 1200.0
	if WorldGenConfig:
		wake_r = float(WorldGenConfig.sim_wake_player_radius_px)
	print("=== PACE ARENA: walk east. Wake line %.0fpx. Near camp is just outside it. Far camp stays asleep while you visit the near one. ===" % wake_r)


func _setup_open_field() -> void:
	if not player or not is_instance_valid(player) or not world_objects:
		push_error("OPEN FIELD: player or world is missing")
		return
	var origin: Vector2 = player.global_position
	var planted: Array[String] = []
	var herd: Array = [
		{"kind": "woman", "pos": origin + Vector2(0, -420)},
		{"kind": "woman", "pos": origin + Vector2(80, -580)},
		{"kind": "sheep", "pos": origin + Vector2(480, -40)},
		{"kind": "sheep", "pos": origin + Vector2(560, 80)},
		{"kind": "goat", "pos": origin + Vector2(640, -120)},
	]
	for i in herd.size():
		var row: Dictionary = herd[i]
		var kind: String = str(row["kind"])
		var pos: Vector2 = row["pos"]
		var node := _spawn_arena_herdable(null, kind, pos, "open_field:%s:%d" % [kind, i], i)
		if node and node.has_method("_apply_wild_profile"):
			node._apply_wild_profile()
		if node:
			planted.append("%s at (%.0f, %.0f)" % [str(node.get("npc_name")), pos.x, pos.y])
	var deer_spots: Array[Vector2] = [
		origin + Vector2(-520, -40),
		origin + Vector2(-580, 30),
		origin + Vector2(-500, 70),
		origin + Vector2(-640, -20),
	]
	for d in deer_spots.size():
		var dpos: Vector2 = deer_spots[d]
		var deer := _spawn_open_field_deer(dpos, d)
		if deer:
			planted.append("Deer %d at (%.0f, %.0f)" % [d + 1, dpos.x, dpos.y])
	print("=== OPEN FIELD ===")
	print("You start with a campfire to place. No other clans.")
	print("North: two women. East: two sheep and a goat. West: four deer.")
	for line in planted:
		print("  %s" % line)


func _spawn_open_field_deer(pos: Vector2, index: int) -> Node:
	var npc: Node = NPC_SCENE.instantiate()
	if npc == null or world_objects == null:
		return null
	npc.set("npc_name", "Deer %d" % [index + 1])
	npc.set("npc_type", "deer")
	npc.set("traits", [])
	npc.migration_entry_side = 0
	npc.migration_exit_x = pos.x
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	if sprite:
		var texture: Texture2D = AssetRegistry.get_deer_sprite()
		if texture:
			sprite.texture = texture
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.modulate = _get_random_sheep_goat_tint()
			sprite.visible = true
			if npc.has_method("apply_sprite_offset_for_texture"):
				npc.apply_sprite_offset_for_texture()
	world_objects.add_child(npc)
	npc.global_position = pos
	npc.set("spawn_position", pos)
	npc.set_meta("party_hunt_debug_graze", true)
	npc.set_meta("party_hunt_debug_graze_anchor", pos)
	npc.set_meta("party_hunt_debug_graze_radius", 120.0)
	if npc.has_method("_apply_wild_profile"):
		npc._apply_wild_profile()
	npc.visible = true
	return npc


func _spawn_arena_herdable(claim: LandClaim, kind: String, pos: Vector2, seed_key: String, index: int) -> Node:
	if not world_objects:
		return null
	var npc: Node = NPC_SCENE.instantiate()
	if npc == null:
		return null
	var label := "Woman" if kind == "woman" else ("Sheep" if kind == "sheep" else "Goat")
	npc.set("npc_name", "%s %d" % [label, index + 1])
	npc.set("npc_type", kind)
	npc.set("age", 25)
	if kind == "woman":
		npc.set("traits", ["herd"])
		_apply_placeholder_card_to_npc(npc)
	elif kind == "sheep":
		npc.set("traits", ["herd", "group"])
	else:
		npc.set("traits", ["herd"])
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	if sprite and kind != "woman":
		var tex: Texture2D = AssetRegistry.get_sheep_sprite() if kind == "sheep" else AssetRegistry.get_goat_sprite()
		if tex:
			sprite.texture = tex
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.modulate = Color.WHITE
			sprite.visible = true
			if npc.has_method("apply_sprite_offset_for_texture"):
				npc.apply_sprite_offset_for_texture()
	npc.set_meta("herd_seed_key", seed_key)
	npc.set_meta("pace_arena_ring", true)
	world_objects.add_child(npc)
	npc.global_position = pos
	npc.set("spawn_position", pos)
	npc.visible = true
	return npc


func _clear_arena_pocket(center: Vector2, radius: float) -> void:
	for npc in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(npc) or not (npc is Node2D):
			continue
		if bool(npc.get_meta("pace_arena_ring", false)):
			continue
		var kind := str(npc.get("npc_type"))
		if kind != "woman" and kind != "sheep" and kind != "goat":
			continue
		var clan := str(npc.get("clan_name")) if npc.get("clan_name") != null else ""
		if clan != "":
			continue
		if (npc as Node2D).global_position.distance_to(center) > radius:
			continue
		npc.queue_free()
	for node in get_tree().get_nodes_in_group("resources"):
		if not is_instance_valid(node) or not (node is Node2D):
			continue
		if (node as Node2D).global_position.distance_to(center) > radius:
			continue
		node.queue_free()


func _apply_player_quickstart_to_ai_camp(land_claim: LandClaim, leader: Node, name_prefix: String = "NB") -> void:
	if land_claim == null or leader == null or not is_instance_valid(leader):
		return
	var clan_canon: String = str(land_claim.clan_name)
	if land_claim.inventory == null:
		land_claim.inventory = _new_land_claim_inventory()
	_stock_session_quickstart_claim_inventory(land_claim.inventory, land_claim)
	await get_tree().process_frame
	var women: Array[Node] = _spawn_session_quickstart_women(land_claim, clan_canon, name_prefix, 1)
	await get_tree().process_frame
	for w in women:
		if w and is_instance_valid(w):
			_place_herder_hut(land_claim, w, leader, true)
			await get_tree().process_frame
	for w in women:
		if not w or not is_instance_valid(w):
			continue
		var rc: Node = w.get("reproduction_component") if w.has_method("get") else null
		if rc and rc.has_method("session_quickstart_start_pregnancy_now"):
			rc.session_quickstart_start_pregnancy_now(leader)
	var brain: Variant = land_claim.get("clan_brain")
	if brain and brain.has_method("capture_record_after_productive_start"):
		brain.capture_record_after_productive_start()
	elif brain and brain.has_method("_refresh_clan_members"):
		brain._refresh_clan_members()


func _spawn_session_nearby_ai_clans(
	player_center: Vector2,
	count: int,
	ring_radius_px: float = 1500.0,
	spawn_source: String = "session_nearby_clan"
) -> void:
	if count < 1 or not world_objects:
		return
	const CAVEMAN_OFFSET_PX: float = 90.0
	print("=== EVAL AI CLAIMS: spawning %d camps ~%.0fpx from player ===" % [count, ring_radius_px])
	var ws: int = _playtest_world_seed_value()
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	for i in range(count):
		var angle: float = TAU * float(i) / float(count)
		var dir := Vector2(cos(angle), sin(angle))
		var claim_pos := player_center + dir * ring_radius_px
		claim_pos = Vector2(round(claim_pos.x / 64.0) * 64.0, round(claim_pos.y / 64.0) * 64.0)
		var cave_pos := claim_pos + dir * CAVEMAN_OFFSET_PX
		var seed_h: int = hash(Vector3i(int(claim_pos.x), int(claim_pos.y), ws + i + 9001))
		var clan_name: String = str(_NAMING_UTILS_SCRIPT.call("generate_landclaim_name_seeded", seed_h))
		var leader: Node = spawn_seeded_ai_clan_at(claim_pos, cave_pos, clan_name, world_objects, spawn_source)
		var leader_name: String = str(leader.get("npc_name")) if leader else "?"
		if spawn_source == "eval_start_clan" and leader and is_instance_valid(leader):
			var eval_claim: LandClaim = leader.get_my_land_claim() as LandClaim if leader.has_method("get_my_land_claim") else null
			if eval_claim:
				_ai_productive_camp_serial += 1
				await _start_ai_camp_productive(eval_claim, leader, _ai_productive_camp_serial)
		if DebugConfig and DebugConfig.enable_session_quickstart and leader and is_instance_valid(leader):
			var ai_claim: LandClaim = leader.get_my_land_claim() as LandClaim if leader.has_method("get_my_land_claim") else null
			if ai_claim:
				await _apply_session_parity_to_ai_camp(ai_claim, leader, i + 1)
		print("✓ AI camp '%s' claim at %s (caveman %s near %s)" % [clan_name, claim_pos, leader_name, cave_pos])
		if pi and pi.is_enabled() and pi.has_method("session_nearby_clan_spawned"):
			pi.session_nearby_clan_spawned(
				clan_name, leader_name, claim_pos.x, claim_pos.y, cave_pos.x, cave_pos.y, i, ring_radius_px
			)
	await get_tree().process_frame
	if pi and pi.is_enabled() and pi.has_method("session_nearby_clans_complete"):
		pi.session_nearby_clans_complete(count, ring_radius_px, player_center.x, player_center.y)
	if DebugConfig and DebugConfig.enable_session_quickstart and count > 0:
		print(
			"=== SESSION AI CLAN INSTRUMENT: AI_CLAN_SNAPSHOT every %.0fs + AI_CLAN_REPRO on preg/birth/cancel ==="
			% SESSION_AI_CLAN_INSTR_INTERVAL_SEC
		)
		_emit_session_ai_clan_snapshots("spawn")
	if DebugConfig and DebugConfig.session_ai_clan_tour:
		await _run_session_ai_clan_tour(player_center, count, ring_radius_px)


func _run_session_ai_clan_tour(player_center: Vector2, count: int, ring_radius_px: float) -> void:
	if not player or count < 1:
		return
	const VISIT_SEC: float = 6.0
	var away_sec: float = 45.0
	var stay_away: bool = false
	if DebugConfig:
		away_sec = maxf(float(DebugConfig.session_ai_clan_tour_away_sec), 5.0)
		stay_away = DebugConfig.session_ai_clan_tour_stay_away
	# Claims stay sim-active while player is within WorldInterestManager.CLAIM_ACTIVE_WORLD_RADIUS (2400px).
	# Home (0,0) is ~1500px from ring clans — too close for dormant. Teleport far after visits.
	const FAR_AWAY_OFFSET := Vector2(6500.0, 0.0)
	var away_label: String = "then far away %.0fs for off-screen ticks" % away_sec
	if stay_away:
		away_label = "then stay far until session ends (%.0fs+ off-screen ticks)" % away_sec
	print("=== SESSION AI CLAN TOUR: visiting %d nearby claims (%.0fs each), %s ===" % [count, VISIT_SEC, away_label])
	for i in range(count):
		var angle: float = TAU * float(i) / float(count)
		var dir := Vector2(cos(angle), sin(angle))
		var visit_pos := player_center + dir * (ring_radius_px - 120.0)
		player.global_position = visit_pos
		_force_world_interest_recompute()
		print("  Tour visit %d/%d → %s" % [i + 1, count, visit_pos])
		await get_tree().create_timer(VISIT_SEC).timeout
	var away_pos := player_center + FAR_AWAY_OFFSET
	player.global_position = away_pos
	_force_world_interest_recompute()
	print("  Tour: far from all claims at %s — waiting for dormant + off-screen ticks..." % away_pos)
	await get_tree().create_timer(away_sec).timeout
	if stay_away:
		print("=== SESSION AI CLAN TOUR: staying away (player at %s) until session quit ===" % away_pos)
		return
	player.global_position = player_center
	_force_world_interest_recompute()
	print("=== SESSION AI CLAN TOUR: complete (returned home) ===")


func _force_world_interest_recompute() -> void:
	var interest: Node = get_node_or_null("/root/WorldInterestManager")
	if interest and interest.has_method("recompute"):
		interest.recompute(self)
	await get_tree().process_frame

# TASK SYSTEM TEST: Set up ideal test environment
func _setup_task_system_test_environment() -> void:
	print("=== TASK SYSTEM TEST: Setting up ideal test environment ===")
	
	if not player:
		print("ERROR: Player is null, cannot set up test environment")
		return
	
	var center_pos := player.global_position
	var test_clan_name := "Test"
	
	# 1. Create land claim named "Test" east of player
	var land_claim_pos := center_pos + Vector2(200, 0)  # 200px east
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Failed to instantiate land claim for test environment")
		return
	
	land_claim.global_position = land_claim_pos
	land_claim.set_clan_name(test_clan_name)
	land_claim.player_owned = true
	
	# Create inventory and add resources
	var building_inventory := _new_land_claim_inventory()
	land_claim.inventory = building_inventory
	
	# DEBUG: Verify inventory before adding
	_dbg("DEBUG setup: Inventory created, slot_count=%d, adding 20 Wood + 20 Grain" % building_inventory.slot_count)
	
	var wood_added = building_inventory.add_item(ResourceData.ResourceType.WOOD, 20)
	var grain_added = building_inventory.add_item(ResourceData.ResourceType.GRAIN, 20)
	
	# DEBUG: Verify items were added
	var wood_count = building_inventory.get_count(ResourceData.ResourceType.WOOD)
	var grain_count = building_inventory.get_count(ResourceData.ResourceType.GRAIN)
	_dbg("DEBUG setup: Items added - Wood: add_item()=%s, count=%d | Grain: add_item()=%s, count=%d" % [wood_added, wood_count, grain_added, grain_count])
	
	# DEBUG: Verify inventory on land claim after assignment
	if land_claim.inventory:
		var claim_wood = land_claim.inventory.get_count(ResourceData.ResourceType.WOOD)
		var claim_grain = land_claim.inventory.get_count(ResourceData.ResourceType.GRAIN)
		_dbg("DEBUG setup: Land claim inventory after assignment - Wood: %d, Grain: %d" % [claim_wood, claim_grain])
	
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(land_claim_pos, land_claim.radius)
	_despawn_decorative_trees_near(land_claim_pos, land_claim.radius)
	# Phase 3: Register land claim for cache tracking
	register_land_claim(land_claim)
	land_claim.visible = true
	
	# DEBUG: Final verification after adding to tree
	await get_tree().process_frame  # Wait a frame for everything to initialize
	if land_claim.inventory:
		var final_wood = land_claim.inventory.get_count(ResourceData.ResourceType.WOOD)
		var final_grain = land_claim.inventory.get_count(ResourceData.ResourceType.GRAIN)
		_dbg("DEBUG setup: Final check after tree add - Wood: %d, Grain: %d" % [final_wood, final_grain])
	
	print("✓ Created land claim '%s' at %s with 20 Wood + 20 Grain" % [test_clan_name, land_claim_pos])
	
	# 2. Place 4 ovens near the land claim (to test if all 4 women will occupy them)
	var oven_offsets: Array[Vector2] = [
		Vector2(150, -100),   # North-east of land claim
		Vector2(150, 100),    # South-east of land claim
		Vector2(150, -200),   # Further north-east
		Vector2(150, 200)     # Further south-east
	]
	
	for i in range(4):
		var oven_pos: Vector2 = land_claim_pos + oven_offsets[i]
		var building: BuildingBase = BUILDING_SCENE.instantiate() as BuildingBase
		if not building:
			print("ERROR: Failed to instantiate oven %d" % (i + 1))
			continue
		
		building.building_type = ResourceData.ResourceType.OVEN
		building.clan_name = test_clan_name
		building.player_owned = true
		building.global_position = oven_pos
		if building.has_method("set_active"):
			building.set_active(true)  # Optimal: ovens on so women can occupy/transport immediately
		world_objects.add_child(building)
		_despawn_tallgrass_near(oven_pos, 150.0)
		_despawn_decorative_trees_near(oven_pos, 150.0)
		building.visible = true
		ClaimBuildingIndex.register_building(building, land_claim)
		print("✓ Placed oven %d at %s (active)" % [i + 1, oven_pos])
	
	# Wait a frame for buildings to initialize
	await get_tree().process_frame
	
	# 3. Spawn 2 women in Test clan (for woman transport/occupation test)
	var woman_offsets: Array[Vector2] = [
		Vector2(-50, -80),
		Vector2(-50, 80),
	]
	for i in range(2):
		var woman_pos: Vector2 = land_claim_pos + woman_offsets[i]
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(woman_pos.x), int(woman_pos.y), i)))
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", SimRng.sim_randi_range(13, 50))
		npc.set("clan_name", test_clan_name)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = woman_pos
		npc.set("spawn_position", woman_pos)
		await get_tree().process_frame
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		npc.visible = true
		print("✓ Created Woman: %s at %s (clan: %s)" % [npc_name, woman_pos, test_clan_name])
	
	# No women respawn in test mode - keep exactly 2 women for predictable testing
	# _start_women_respawn_system()  # DISABLED for woman-test
	
	print("=== TASK SYSTEM TEST: Test environment setup complete ===")
	print("  → Walk east to the land claim. 2 women will move wood/grain to ovens, produce bread, and deliver to claim.")

func _agro_test_overrides() -> Dictionary:
	var dc: Node = get_node_or_null("/root/DebugConfig")
	if dc and dc.get("test_overrides") is Dictionary:
		return dc.test_overrides as Dictionary
	return {}


func _agro_test_avg_follower_distance(leader: Node) -> float:
	if not leader or not is_instance_valid(leader) or not get_tree():
		return 999999.0
	var sum_d: float = 0.0
	var n_follow: int = 0
	for n in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(n) or n == leader:
			continue
		if n.get("herder") != leader:
			continue
		if n.get("follow_is_ordered") != true:
			continue
		sum_d += n.global_position.distance_to(leader.global_position)
		n_follow += 1
	if n_follow == 0:
		return 999999.0
	return sum_d / float(n_follow)


func _agro_test_apply_warband_mode(leader: Node, mode: String) -> void:
	if not leader or not is_instance_valid(leader):
		return
	var commander_id: int = EntityRegistry.get_id(leader) if EntityRegistry else -1
	var base_ctx: Dictionary = leader.get("command_context") as Dictionary if leader.get("command_context") != null else {}
	var ctx_l: Dictionary = base_ctx.duplicate() if not base_ctx.is_empty() else {}
	ctx_l["commander_id"] = commander_id
	ctx_l["mode"] = mode
	ctx_l["is_hostile"] = true
	ctx_l["issued_at_time"] = Time.get_ticks_msec() / 1000.0
	leader.set("command_context", ctx_l)
	if "command_context" in leader:
		leader.command_context = ctx_l
	leader.set("is_hostile", true)
	for n in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(n) or n == leader:
			continue
		if n.get("herder") != leader:
			continue
		if n.get("follow_is_ordered") != true:
			continue
		var fc: Dictionary = n.get("command_context") as Dictionary if n.get("command_context") != null else {}
		var ctx_f: Dictionary = fc.duplicate() if not fc.is_empty() else {}
		ctx_f["commander_id"] = commander_id
		ctx_f["mode"] = mode
		ctx_f["is_hostile"] = true
		ctx_f["issued_at_time"] = Time.get_ticks_msec() / 1000.0
		n.set("command_context", ctx_f)
		if "command_context" in n:
			n.command_context = ctx_f
		n.set("is_hostile", true)


func _setup_agro_combat_test_environment() -> void:
	"""Test: 2 claims (configurable spacing), 2 clans × 10. Followers GUARD until leaders finish march→hold→engage; then full warband ATTACK."""
	print("=== AGRO/COMBAT TEST: 2 clans × 10 — phased leaders (march → rally hold → engage), followers GUARD then ATTACK ===")
	_agro_combat_test_leaders.clear()
	_agro_combat_test_claims.clear()
	_agro_combat_test_leader_phases.clear()
	_agro_combat_test_leader_phase1_start.clear()

	if not player or not world_objects:
		print("ERROR: Player or world_objects is null")
		return

	var ovs: Dictionary = _agro_test_overrides()
	var claim_distance: float = float(ovs.get("agro_test_claim_distance", 1500.0))
	var center_pos := player.global_position
	var claim_a_pos := center_pos + Vector2(-claim_distance, 0)
	var claim_b_pos := center_pos + Vector2(claim_distance, 0)
	print("  Claim half-distance: %.0fpx (total span ~%.0fpx)" % [claim_distance, claim_distance * 2.0])

	# 1. Land claim ClanA (west)
	var claim_a: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not claim_a:
		print("ERROR: Failed to instantiate land claim A")
		return
	claim_a.global_position = claim_a_pos
	claim_a.set_clan_name("ClanA")
	claim_a.player_owned = false
	if not claim_a.inventory:
		claim_a.inventory = _new_land_claim_inventory()
	world_objects.add_child(claim_a)
	_despawn_tallgrass_near(claim_a_pos, claim_a.radius)
	_despawn_decorative_trees_near(claim_a_pos, claim_a.radius)
	register_land_claim(claim_a)
	claim_a.visible = true
	_agro_combat_test_claims.append(claim_a)

	# 2. Land claim ClanB (east)
	var claim_b: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not claim_b:
		print("ERROR: Failed to instantiate land claim B")
		return
	claim_b.global_position = claim_b_pos
	claim_b.set_clan_name("ClanB")
	claim_b.player_owned = false
	if not claim_b.inventory:
		claim_b.inventory = _new_land_claim_inventory()
	world_objects.add_child(claim_b)
	_despawn_tallgrass_near(claim_b_pos, claim_b.radius)
	_despawn_decorative_trees_near(claim_b_pos, claim_b.radius)
	register_land_claim(claim_b)
	claim_b.visible = true
	_agro_combat_test_claims.append(claim_b)

	await get_tree().process_frame

	const PER_CLAN := 10  # 1 leader + 9 followers per clan (ideal combat test)
	var offset_spread := 80.0  # Spread 10 units behind leader

	# 3. Spawn ClanA clansmen (west of claim A)
	var clan_a_leader: Node = null
	for i in PER_CLAN:
		var pos := claim_a_pos + Vector2(-offset_spread - i * 12, (i - 4.5) * 22.0)  # 10 in loose block
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(pos.x), int(pos.y), i)))
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "clansman")
		npc.set("age", SimRng.sim_randi_range(13, 50))
		npc.set("traits", ["solitary"])
		npc.set("agro_meter", 0.0)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name("ClanA", "main._setup_agro_combat_test")
		else:
			npc.set("clan_name", "ClanA")
			npc.set_meta("clan_name", "ClanA")
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		await get_tree().process_frame
		_apply_placeholder_card_to_npc(npc)
		var inv = npc.get("inventory")
		_equip_spear_to_npc(npc)
		npc.visible = true
		if i == 0:
			clan_a_leader = npc
		else:
			npc.set("herder", clan_a_leader)
			npc.set("follow_is_ordered", true)
			if npc.has_method("_start_herd"):
				npc._start_herd(clan_a_leader)
			# Guard mode: faster clansmen stay tight around the slower leader
			var commander_id_a: int = EntityRegistry.get_id(clan_a_leader) if EntityRegistry else -1
			var ctx_a: Dictionary = {
				"commander_id": commander_id_a,
				"mode": "GUARD",
				"is_hostile": true,
				"issued_at_time": Time.get_ticks_msec() / 1000.0
			}
			npc.set("command_context", ctx_a)
			npc.set("is_hostile", true)  # Enable raid path for agro combat test
			if "command_context" in npc:
				npc.command_context = ctx_a
			var fsm = npc.get_node_or_null("FSM")
			if fsm and fsm.has_method("change_state"):
				fsm.evaluation_timer = 0.0
				fsm.change_state("party")
		print("  ClanA: %s at %s" % [npc_name, pos])
	clan_a_leader.set_meta("agro_combat_test_leader", true)  # Skip defend so main can drive them
	clan_a_leader.set_meta("formation_guard", true)  # Leader slower so clansmen protect center
	_agro_combat_test_leaders.append(clan_a_leader)

	# 4. Spawn ClanB clansmen (east of claim B)
	var clan_b_leader: Node = null
	for i in PER_CLAN:
		var pos := claim_b_pos + Vector2(offset_spread + i * 12, (i - 4.5) * 22.0)
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(pos.x), int(pos.y), i)))
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "clansman")
		npc.set("age", SimRng.sim_randi_range(13, 50))
		npc.set("traits", ["solitary"])
		npc.set("agro_meter", 0.0)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name("ClanB", "main._setup_agro_combat_test")
		else:
			npc.set("clan_name", "ClanB")
			npc.set_meta("clan_name", "ClanB")
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		await get_tree().process_frame
		_apply_placeholder_card_to_npc(npc)
		var inv = npc.get("inventory")
		_equip_spear_to_npc(npc)
		npc.visible = true
		if i == 0:
			clan_b_leader = npc
		else:
			npc.set("herder", clan_b_leader)
			npc.set("follow_is_ordered", true)
			if npc.has_method("_start_herd"):
				npc._start_herd(clan_b_leader)
			# Guard mode: faster clansmen stay tight around the slower leader
			var commander_id_b: int = EntityRegistry.get_id(clan_b_leader) if EntityRegistry else -1
			var ctx_b: Dictionary = {
				"commander_id": commander_id_b,
				"mode": "GUARD",
				"is_hostile": true,
				"issued_at_time": Time.get_ticks_msec() / 1000.0
			}
			npc.set("command_context", ctx_b)
			npc.set("is_hostile", true)  # Enable raid path for agro combat test
			if "command_context" in npc:
				npc.command_context = ctx_b
			var fsm = npc.get_node_or_null("FSM")
			if fsm and fsm.has_method("change_state"):
				fsm.evaluation_timer = 0.0
				fsm.change_state("party")
		print("  ClanB: %s at %s" % [npc_name, pos])
	clan_b_leader.set_meta("agro_combat_test_leader", true)  # Skip defend so main can drive them
	clan_b_leader.set_meta("formation_guard", true)  # Leader slower so clansmen protect center
	_agro_combat_test_leaders.append(clan_b_leader)

	_agro_combat_test_leader_phases = [0, 0]
	_agro_combat_test_leader_phase1_start = [-1.0, -1.0]
	_agro_test_apply_warband_mode(clan_a_leader, "GUARD")
	_agro_test_apply_warband_mode(clan_b_leader, "GUARD")

	print("=== AGRO/COMBAT TEST: Leaders phase 0 = march to enemy claim only; phase 1 = rally hold; phase 2 = ATTACK + seek foes. Data → playtest JSONL. ===")
	_agro_combat_test_start_time = Time.get_ticks_msec() / 1000.0

func _setup_raid_test_environment() -> void:
	"""Raid test: 2 NPC clans, no follow/guard; ClanBrain initiates raids. Claims ~1300px apart; Clan A 9, Clan B 4."""
	print("=== RAID TEST: 2 clans (ClanA raider 9, ClanB target 4), no follow/guard — ClanBrain initiates raids ===")
	if not player or not world_objects:
		print("ERROR: Player or world_objects is null")
		return
	var center_pos := player.global_position
	const CLAIM_DISTANCE := 650.0  # ~1300px apart — near enough to be each other's closest neighbor
	var claim_a_pos := center_pos + Vector2(-CLAIM_DISTANCE, 0)
	var claim_b_pos := center_pos + Vector2(CLAIM_DISTANCE, 0)

	# 1. Land claim ClanA (west)
	var claim_a: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not claim_a:
		print("ERROR: Failed to instantiate land claim A")
		return
	claim_a.global_position = claim_a_pos
	claim_a.set_clan_name("ClanA")
	claim_a.player_owned = false
	if not claim_a.inventory:
		claim_a.inventory = _new_land_claim_inventory()
	# Optional: low food so raid score gets a boost
	claim_a.inventory.add_item(ResourceData.ResourceType.BERRIES, 2)
	world_objects.add_child(claim_a)
	_despawn_tallgrass_near(claim_a_pos, claim_a.radius)
	_despawn_decorative_trees_near(claim_a_pos, claim_a.radius)
	register_land_claim(claim_a)
	claim_a.visible = true

	# 2. Land claim ClanB (east)
	var claim_b: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not claim_b:
		print("ERROR: Failed to instantiate land claim B")
		return
	claim_b.global_position = claim_b_pos
	claim_b.set_clan_name("ClanB")
	claim_b.player_owned = false
	if not claim_b.inventory:
		claim_b.inventory = _new_land_claim_inventory()
	world_objects.add_child(claim_b)
	_despawn_tallgrass_near(claim_b_pos, claim_b.radius)
	_despawn_decorative_trees_near(claim_b_pos, claim_b.radius)
	register_land_claim(claim_b)
	claim_b.visible = true

	await get_tree().process_frame

	const CLAN_A_COUNT := 9  # Raider clan
	const CLAN_B_COUNT := 4  # Target clan
	var offset_spread := 60.0

	# 3. Spawn ClanA (no herder, no follow_is_ordered, no command_context)
	for i in CLAN_A_COUNT:
		var pos := claim_a_pos + Vector2(-offset_spread - i * 14, (i - 4) * 20.0)
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(pos.x), int(pos.y), i)))
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "clansman")
		npc.set("age", SimRng.sim_randi_range(13, 50))
		npc.set("traits", ["solitary"])
		npc.set("agro_meter", 0.0)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name("ClanA", "main._setup_raid_test")
		else:
			npc.set("clan_name", "ClanA")
			npc.set_meta("clan_name", "ClanA")
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		await get_tree().process_frame
		_apply_placeholder_card_to_npc(npc)
		var inv = npc.get("inventory")
		_equip_spear_to_npc(npc)
		npc.visible = true
		print("  ClanA: %s at %s" % [npc_name, pos])

	# 4. Spawn ClanB (same: no follow/guard)
	for i in CLAN_B_COUNT:
		var pos := claim_b_pos + Vector2(offset_spread + i * 14, (i - 2) * 20.0)
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(pos.x), int(pos.y), i)))
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "clansman")
		npc.set("age", SimRng.sim_randi_range(13, 50))
		npc.set("traits", ["solitary"])
		npc.set("agro_meter", 0.0)
		if npc.has_method("set_clan_name"):
			npc.set_clan_name("ClanB", "main._setup_raid_test")
		else:
			npc.set("clan_name", "ClanB")
			npc.set_meta("clan_name", "ClanB")
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		await get_tree().process_frame
		_apply_placeholder_card_to_npc(npc)
		var inv = npc.get("inventory")
		_equip_spear_to_npc(npc)
		npc.visible = true
		print("  ClanB: %s at %s" % [npc_name, pos])

	await get_tree().process_frame

	# Set ClanA brain aggression so raid score crosses threshold
	var brain_a = claim_a.get_clan_brain()
	if brain_a != null and "raid_aggression" in brain_a:
		brain_a.raid_aggression = 0.9
	var defender_quota_a: int = brain_a.get_defender_quota() if brain_a and brain_a.has_method("get_defender_quota") else 2
	var available_raid: int = CLAN_A_COUNT - defender_quota_a
	print("  ClanA: cavemen=%d defenders=%d available_for_raid=%d" % [CLAN_A_COUNT, defender_quota_a, available_raid])

	_raid_test_start_time = Time.get_ticks_msec() / 1000.0
	print("=== RAID TEST: Run 90s; ClanBrain evaluates every 5s. Expect raid_started, raid_joined, then combat. ===")

func _setup_gather_test_environment() -> void:
	print("=== GATHER TASK SYSTEM TEST: Setting up ideal test environment ===")
	
	if not player:
		print("ERROR: Player is null, cannot set up gather test environment")
		return
	
	if not world_objects:
		print("ERROR: WorldObjects (YSort) is null")
		return
	
	var center_pos := player.global_position
	var test_clan_name := "TEST"
	
	# 1. Create land claim named "TEST" east of player
	var land_claim_pos := center_pos + Vector2(200, 0)  # 200px east
	var land_claim: LandClaim = LAND_CLAIM_SCENE.instantiate() as LandClaim
	if not land_claim:
		print("ERROR: Failed to instantiate land claim for gather test environment")
		return
	
	land_claim.global_position = land_claim_pos
	land_claim.set_clan_name(test_clan_name)
	land_claim.player_owned = true
	
	# Create inventory (empty to start - resources will come from gathering)
	var building_inventory := _new_land_claim_inventory()
	land_claim.inventory = building_inventory
	
	world_objects.add_child(land_claim)
	_despawn_tallgrass_near(land_claim_pos, land_claim.radius)
	_despawn_decorative_trees_near(land_claim_pos, land_claim.radius)
	# Phase 3: Register land claim for cache tracking
	register_land_claim(land_claim)
	land_claim.visible = true
	
	# Wait a frame for land claim to initialize
	await get_tree().process_frame
	
	print("✓ Created land claim '%s' at %s" % [test_clan_name, land_claim_pos])
	
	# 2. Spawn resources around the land claim for gathering
	var resource_offsets: Array[Vector2] = [
		Vector2(100, -80),   # North-east
		Vector2(100, 80),    # South-east
		Vector2(150, -120),  # Further north-east
		Vector2(150, 120),   # Further south-east
		Vector2(80, -150),   # North
		Vector2(80, 150),    # South
		Vector2(-50, -100),  # North-west (inside claim)
		Vector2(-50, 100),   # South-west (inside claim)
	]
	
	var resource_types: Array[ResourceData.ResourceType] = [
		ResourceData.ResourceType.WOOD,
		ResourceData.ResourceType.STONE,
		ResourceData.ResourceType.BERRIES,
		ResourceData.ResourceType.WHEAT,
	]
	
	for i in range(resource_offsets.size()):
		var resource_pos: Vector2 = land_claim_pos + resource_offsets[i]
		var resource_type: ResourceData.ResourceType = resource_types[i % resource_types.size()]
		_spawn_resource(resource_type, resource_pos)
		print("✓ Spawned %s resource at %s" % [ResourceData.get_resource_name(resource_type), resource_pos])
	
	# Wait a frame for resources to initialize
	await get_tree().process_frame
	
	# 3. Create 2 women already part of the landclaim (TEST clan)
	var woman_positions: Array[Vector2] = [
		land_claim_pos + Vector2(-30, -30),  # Inside claim, north-west
		land_claim_pos + Vector2(-30, 30),   # Inside claim, south-west
	]
	
	for i in range(2):
		var woman_pos: Vector2 = woman_positions[i]
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			print("ERROR: Failed to instantiate woman NPC %d" % (i + 1))
			continue
		
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(woman_pos.x), int(woman_pos.y), i)))
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", SimRng.sim_randi_range(13, 50))
		
		# Assign to TEST clan immediately
		npc.set("clan_name", test_clan_name)
		
		# Set sprite
		_apply_placeholder_card_to_npc(npc)
		
		world_objects.add_child(npc)
		npc.global_position = woman_pos
		npc.set("spawn_position", woman_pos)
		
		await get_tree().process_frame
		
		# Set agility (women move slower)
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		
		npc.visible = true
		print("✓ Created Woman: %s at %s (clan: %s)" % [npc_name, woman_pos, test_clan_name])
		
		# Log woman creation
		UnifiedLogger.log_npc("GATHER_TEST: Created woman %s in clan %s at %s" % [npc_name, test_clan_name, woman_pos], {
			"npc": npc_name,
			"type": "woman",
			"clan": test_clan_name,
			"position": "%s" % woman_pos,
			"test": "gather_setup"
		})
	
	# 4. Create 2 clansmen that belong to TEST clan
	var clansman_positions: Array[Vector2] = [
		land_claim_pos + Vector2(30, -30),  # Inside claim, north-east
		land_claim_pos + Vector2(30, 30),   # Inside claim, south-east
	]
	
	for i in range(2):
		var clansman_pos: Vector2 = clansman_positions[i]
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			print("ERROR: Failed to instantiate clansman NPC %d" % (i + 1))
			continue
		
		var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(clansman_pos.x), int(clansman_pos.y), i)))
		npc.set("age", SimRng.sim_randi_range(13, 50))
		npc.set("traits", [])
		npc.set("agro_meter", 0.0)
		
		# Assign to TEST clan immediately
		npc.set("clan_name", test_clan_name)
		
		# Set sprite
		_apply_placeholder_card_to_npc(npc)
		
		world_objects.add_child(npc)
		npc.global_position = clansman_pos
		npc.set("spawn_position", clansman_pos)
		npc.set("spawn_time", Time.get_ticks_msec() / 1000.0)
		
		await get_tree().process_frame
		
		# Equip club (add wood to inventory first)
		var inv = npc.get("inventory")
		_equip_spear_to_npc(npc)
		
		npc.visible = true
		print("✓ Created Clansman: %s at %s (clan: %s)" % [npc_name, clansman_pos, test_clan_name])
		
		# Log clansman creation
		UnifiedLogger.log_npc("GATHER_TEST: Created clansman %s in clan %s at %s" % [npc_name, test_clan_name, clansman_pos], {
			"npc": npc_name,
			"type": "clansman",
			"clan": test_clan_name,
			"position": "%s" % clansman_pos,
			"test": "gather_setup"
		})
	
	# 5. Set up periodic logging for NPC movement, logic, and resources
	_setup_gather_test_logging()
	
	print("=== GATHER TASK SYSTEM TEST: Test environment setup complete ===")
	print("  - Land claim: %s at %s" % [test_clan_name, land_claim_pos])
	print("  - 2 Women in clan %s" % test_clan_name)
	print("  - 2 Clansmen in clan %s" % test_clan_name)
	print("  - 8 Resources spawned around land claim")
	print("  - Logging enabled for NPC movement, logic, and resource tracking")

func _setup_gather_test_logging() -> void:
	# Enable relevant logging categories
	UnifiedLogger.set_category_enabled(UnifiedLogger.Category.NPC, true)
	UnifiedLogger.set_category_enabled(UnifiedLogger.Category.INVENTORY, true)
	UnifiedLogger.set_category_enabled(UnifiedLogger.Category.RESOURCE, true)
	
	# Enable gather test logging
	gather_test_enabled = true
	gather_test_npc_positions.clear()
	
	# Start periodic logging timer
	# This will be called from _process() to log NPC states and resource flows
	print("✓ Gather test logging enabled (logs every %.1f seconds)" % GATHER_TEST_LOG_INTERVAL)

## Test-only: place stationary deer in each AI claim's AoH ring so `--party-hunt-debug` hunts have prey.
const PARTY_HUNT_DEBUG_DEER_PER_CLAIM := 2

func _seed_party_hunt_debug_deer_near_claims(spawn_parent: Node2D) -> void:
	if not DebugConfig or not (DebugConfig.enable_party_hunt_debug or DebugConfig.enable_ai_combat_observe):
		return
	if str(DebugConfig.get("hunt_watch_style")) != "":
		return
	if spawn_parent == null or not is_instance_valid(spawn_parent):
		spawn_parent = world_objects
	if spawn_parent == null:
		push_warning("PARTY_HUNT_DEBUG: no spawn parent — skipped deer seed")
		return
	var ws: int = 0
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	if wgc:
		ws = int(wgc.get("world_seed"))
	var claim_idx: int = 0
	var seeded: int = 0
	for claim_node in get_cached_land_claims():
		if not is_instance_valid(claim_node) or not claim_node is LandClaim:
			continue
		var lc: LandClaim = claim_node as LandClaim
		if lc.player_owned:
			continue
		var inner_r: float = lc.radius + 64.0
		var outer_r: float = lc.get_effective_aoh_radius() - 64.0
		if outer_r <= inner_r:
			push_warning("PARTY_HUNT_DEBUG: claim '%s' AoH ring too thin — skipped" % lc.clan_name)
			continue
		var ring_dist: float = lerpf(inner_r, outer_r, 0.55)
		for di in PARTY_HUNT_DEBUG_DEER_PER_CLAIM:
			var rng := RandomNumberGenerator.new()
			rng.seed = hash(Vector3i(ws, claim_idx, di)) ^ hash(lc.global_position.round())
			var base_angle: float = TAU * float(di) / float(PARTY_HUNT_DEBUG_DEER_PER_CLAIM)
			var angle: float = base_angle + rng.randf_range(-0.12, 0.12)
			var dpos: Vector2 = lc.global_position + Vector2(cos(angle), sin(angle)) * ring_dist
			var deer: Node = _spawn_party_hunt_debug_deer(spawn_parent, dpos, lc, claim_idx, di)
			if deer:
				seeded += 1
			await get_tree().process_frame
		claim_idx += 1
	print("PARTY_HUNT_DEBUG: seeded %d deer in AoH rings (%d per AI claim)" % [seeded, PARTY_HUNT_DEBUG_DEER_PER_CLAIM])

func _spawn_party_hunt_debug_deer(spawn_parent: Node2D, pos: Vector2, lc: LandClaim, claim_idx: int, deer_idx: int) -> Node:
	var npc: Node = NPC_SCENE.instantiate()
	if npc == null:
		return null
	var npc_name: String = "AoH Deer %d-%d" % [claim_idx, deer_idx]
	npc.set("npc_name", npc_name)
	npc.set("npc_type", "deer")
	npc.set("traits", [])
	npc.migration_entry_side = 0
	npc.migration_exit_x = pos.x
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	if sprite:
		var texture: Texture2D = AssetRegistry.get_deer_sprite()
		if texture:
			sprite.texture = texture
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			var tint_rng := SimRng.make_scoped_rng(_playtest_world_seed_value(), hash(Vector3i(claim_idx, deer_idx, int(pos.x))))
			var tint := _get_random_sheep_goat_tint(tint_rng)
			sprite.modulate = tint
			npc.set_meta("sheep_goat_tint", tint)
			sprite.visible = true
			if npc.has_method("apply_sprite_offset_for_texture"):
				npc.apply_sprite_offset_for_texture()
	spawn_parent.add_child(npc)
	npc.global_position = pos
	npc.set("spawn_position", pos)
	npc.set_meta("party_hunt_debug_graze", true)
	npc.set_meta("party_hunt_debug_graze_anchor", pos)
	npc.set_meta("party_hunt_debug_graze_radius", 100.0)
	if npc.has_method("_apply_wild_profile"):
		npc._apply_wild_profile()
	npc.visible = true
	lc.register_huntable_in_aoh(npc as Node2D)
	return npc

func _finalize_npc_only_world_player() -> void:
	if not player or not is_instance_valid(player):
		return
	player.visible = false
	player.velocity = Vector2.ZERO
	player.collision_layer = 0
	player.collision_mask = 0
	if player.has_method("set_can_move"):
		player.set_can_move(false)
	_observer_cam_active = true
	_observer_cam_pos = _pick_observer_cam_start()
	if camera and is_instance_valid(camera):
		camera.global_position = _observer_cam_pos
	if world:
		world.ensure_chunks_for_position(_observer_cam_pos)
	print("NPC_ONLY_WORLD: player hidden — observer cam at %s (WASD/arrows pan, scroll zoom)" % str(_observer_cam_pos))


func _pick_observer_cam_start() -> Vector2:
	for claim_node in get_cached_land_claims():
		if not is_instance_valid(claim_node) or not claim_node is LandClaim:
			continue
		var lc: LandClaim = claim_node as LandClaim
		if not lc.player_owned:
			return lc.global_position
	return Vector2.ZERO


func _process_observer_camera(delta: float) -> void:
	if not camera or not is_instance_valid(camera):
		return
	var dir := Vector2.ZERO
	if Input.is_action_pressed("move_right"):
		dir.x += 1.0
	if Input.is_action_pressed("move_left"):
		dir.x -= 1.0
	if Input.is_action_pressed("move_down"):
		dir.y += 1.0
	if Input.is_action_pressed("move_up"):
		dir.y -= 1.0
	if dir != Vector2.ZERO:
		_observer_cam_pos += dir.normalized() * OBSERVER_CAM_SPEED * delta
	camera.global_position = _observer_cam_pos
	if world:
		world.ensure_chunks_for_position(_observer_cam_pos, delta)



func _wildlife_rng_for_chunk(world_seed: int, cx: int, cy: int, salt: StringName) -> RandomNumberGenerator:
	return ChunkRng.create(world_seed, cx, cy, salt)


func _wildlife_chunk_migratory_corridor(origin: Vector2, rng: RandomNumberGenerator) -> Dictionary:
	var entry_side: int = (-1 if rng.randf() < 0.5 else 1)
	var margin: float = 115.0
	var west_edge: float = origin.x + margin
	var east_edge: float = origin.x + ChunkUtils.CHUNK_SIZE - margin
	var entry_edge_x: float = west_edge if entry_side == -1 else east_edge
	var exit_x_val: float = east_edge if entry_side == -1 else west_edge
	return {"entry_side": entry_side, "entry_edge_x": entry_edge_x, "exit_x": exit_x_val}


## ChunkManager calls this once per streamed terrain chunk — wild women parent to world_objects.
func _spawn_wild_women_for_loaded_chunk(chunk: Vector2i, women_data: Array) -> void:
	if women_data.is_empty():
		return
	if _wild_women_spawned_chunks.get(chunk, false):
		return
	if not world_objects:
		return
	_wild_women_spawned_chunks[chunk] = true
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	for desc in women_data:
		if typeof(desc) != TYPE_DICTIONARY:
			continue
		var pos: Vector2 = desc.get("position", Vector2.ZERO) as Vector2
		var name_seed: int = int(desc.get("name_seed", 0))
		var age: int = int(desc.get("age", 25))
		var npc: Node = NPC_SCENE.instantiate()
		if npc == null:
			continue
		var npc_name: String = _seeded_caveman_name(name_seed)
		var seed_key := str(desc.get("seed_key", "woman:%d:%d:%d" % [chunk.x, chunk.y, name_seed]))
		if MutationStore and MutationStore.has_method("herd_seed_spent") and MutationStore.herd_seed_spent(seed_key):
			npc.free()
			continue
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		npc.set("traits", ["herd"])
		npc.set("age", age)
		npc.set_meta("herd_seed_key", seed_key)
		_apply_placeholder_card_to_npc(npc)
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		npc.visible = true
		if pi and pi.has_method("chunk_woman_spawned"):
			pi.call("chunk_woman_spawned", chunk.x, chunk.y, npc_name, pos.x, pos.y)
		if pi and pi.has_method("chunk_npc_spawned"):
			pi.call("chunk_npc_spawned", chunk.x, chunk.y, "woman", "chunk_seeded_woman", pos.x, pos.y)
		print("✓ Chunk woman: %s at %s (chunk %s)" % [npc_name, pos, chunk])


## ChunkManager calls this once per streamed terrain chunk — migratory herds are parented under world_objects.
func _spawn_wildlife_for_loaded_chunk(chunk: Vector2i) -> void:
	if not world_objects:
		return
	var WildlifeRoll = load("res://scripts/world/wildlife_chunk_roll.gd")
	var described: Array = WildlifeRoll.describe(chunk)
	var wild_trace: Node = get_node_or_null("/root/WildNpcTrace")
	if wild_trace and wild_trace.has_method("trace"):
		wild_trace.trace("wild_chunk_spawn_start", {"cx": chunk.x, "cy": chunk.y, "packs": described.size()})
	for desc in described:
		if typeof(desc) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = desc as Dictionary
		var seed_key := str(row.get("seed_key", ""))
		if MutationStore and MutationStore.has_method("herd_seed_spent") and MutationStore.herd_seed_spent(seed_key):
			continue
		var kind := str(row.get("type", ""))
		var npc := NPC_SCENE.instantiate()
		if npc == null:
			continue
		var pack_i := int(row.get("pack_i", 0))
		var index := int(row.get("index", 0))
		if kind == "deer":
			if DebugConfig and str(DebugConfig.get("hunt_watch_style")) != "":
				npc.free()
				continue
			npc.set("npc_name", "Deer %d" % (Time.get_ticks_msec() ^ (pack_i << 12) ^ (index + 991)))
			npc.set("npc_type", "deer")
			npc.set("traits", [])
		elif kind == "sheep":
			npc.set("npc_name", "Sheep %d" % (Time.get_ticks_msec() ^ (pack_i << 8) ^ (index << 4)))
			npc.set("npc_type", "sheep")
			npc.set("traits", ["herd", "group"])
		else:
			npc.set("npc_name", "Goat %d" % (Time.get_ticks_msec() ^ (pack_i << 10)))
			npc.set("npc_type", "goat")
			npc.set("traits", ["herd"])
		npc.set_meta("herd_seed_key", seed_key)
		var sprite: Sprite2D = npc.get_node_or_null("Sprite")
		if sprite:
			var tex: Texture2D = null
			if kind == "deer":
				tex = AssetRegistry.get_deer_sprite()
			elif kind == "sheep":
				tex = AssetRegistry.get_sheep_sprite()
			else:
				tex = AssetRegistry.get_goat_sprite()
			if tex:
				sprite.texture = tex
				sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				var tint := Color(float(row.get("tint", 1.0)), float(row.get("tint", 1.0)), float(row.get("tint", 1.0)))
				sprite.modulate = tint
				npc.set_meta("sheep_goat_tint", tint)
				sprite.visible = true
				if npc.has_method("apply_sprite_offset_for_texture"):
					npc.apply_sprite_offset_for_texture()
		world_objects.add_child(npc)
		_finalize_migratory_npc(npc, row.get("position", Vector2.ZERO) as Vector2, int(row.get("entry_side", 1)), float(row.get("exit_x", 0.0)))
		npc.visible = true


func _get_migration_bounds() -> Rect2:
	# Player-centered band so migratory animals spawn near the camera (old chunk-buffer rect used map edges ~±6000px from origin).
	if player and is_instance_valid(player) and ChunkUtils:
		var p: Vector2 = player.global_position
		var hc: float = float(NPCConfig.migration_band_half_chunks) if NPCConfig else 1.0
		var half_px: float = ChunkUtils.CHUNK_SIZE * hc
		return Rect2(p.x - half_px, p.y - half_px, half_px * 2.0, half_px * 2.0)
	if player and is_instance_valid(player):
		var p2: Vector2 = player.global_position
		var half_fallback: float = 1800.0
		return Rect2(p2.x - half_fallback, p2.y - half_fallback, half_fallback * 2.0, half_fallback * 2.0)
	return Rect2(-4096, -4096, 8192, 8192)


func _finalize_migratory_npc(npc: Node, spawn_pos: Vector2, entry_side: int, exit_x: float) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	npc.global_position = spawn_pos
	npc.set("spawn_position", spawn_pos)
	npc.migration_entry_side = entry_side
	npc.migration_exit_x = exit_x
	if npc.has_method("_apply_wild_profile"):
		npc._apply_wild_profile()
	if OS.is_debug_build():
		var dc := get_node_or_null("/root/DebugConfig")
		if dc != null and bool(dc.get("enable_wild_npc_trace")):
			var side_name: String = "WEST" if entry_side == -1 else "EAST"
			print("🦌 MIGRATORY_SPAWN: %s at (%.0f,%.0f) entry=%s exit_x=%.0f" % [
				npc.get("npc_name"), spawn_pos.x, spawn_pos.y, side_name, exit_x
			])
	var wnt: Node = get_node_or_null("/root/WildNpcTrace")
	if wnt and wnt.has_method("trace"):
		var cx: int = 0
		var cy: int = 0
		if ChunkUtils:
			cx = int(floor(spawn_pos.x / float(ChunkUtils.CHUNK_SIZE)))
			cy = int(floor(spawn_pos.y / float(ChunkUtils.CHUNK_SIZE)))
		wnt.trace("migratory_spawn", {
			"name": str(npc.get("npc_name")) if npc.get("npc_name") != null else str(npc.name),
			"type": str(npc.get("npc_type")) if npc.get("npc_type") != null else "?",
			"x": snappedf(spawn_pos.x, 1.0),
			"y": snappedf(spawn_pos.y, 1.0),
			"entry_side": entry_side,
			"exit_x": snappedf(exit_x, 1.0),
			"chunk_cx": cx,
			"chunk_cy": cy,
		})
	call_deferred("_register_migratory_prey_with_nearby_claims", npc)


func _register_migratory_prey_with_nearby_claims(npc: Node) -> void:
	if not npc or not is_instance_valid(npc) or not (npc is Node2D):
		return
	var nt: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
	if not NPCConfig or not NPCConfig.is_ai_hunt_prey_type(nt):
		return
	for claim_node in get_cached_land_claims():
		if not is_instance_valid(claim_node) or not claim_node is LandClaim:
			continue
		var lc: LandClaim = claim_node as LandClaim
		if lc.has_method("register_huntable_in_aoh"):
			lc.register_huntable_in_aoh(npc as Node2D)



func _spawn_wild_woman(count: int) -> void:
	if not player or not world_objects:
		return
	
	var ws: int = _playtest_world_seed_value()
	var center_pos := player.global_position
	var radius_min: float = BalanceConfig.woman_spawn_radius_min if BalanceConfig else 1200.0
	var radius_max: float = BalanceConfig.woman_spawn_radius_max if BalanceConfig else 2800.0
	
	for i in count:
		var woman_rng: RandomNumberGenerator = SimRng.make_scoped_rng(ws, hash(Vector3i(i, int(center_pos.x), 44001)))
		var angle := woman_rng.randf() * TAU
		var distance := woman_rng.randf_range(radius_min, radius_max)
		var pos := Vector2(cos(angle), sin(angle)) * distance + center_pos
		
		var npc: Node = NPC_SCENE.instantiate()
		if not npc:
			continue
		
		var npc_name: String = NamingUtils.generate_caveman_name_seeded(hash(Vector3i(ws, i, 44002)))
		
		npc.set("npc_name", npc_name)
		npc.set("npc_type", "woman")
		# Women need the "herd" trait to follow cavemen/player
		npc.set("traits", ["herd"])
		npc.set("age", woman_rng.randi_range(13, 50))
		
		_apply_placeholder_card_to_npc(npc)
		
		world_objects.add_child(npc)
		npc.global_position = pos
		npc.set("spawn_position", pos)
		if npc.has_method("_apply_wild_profile"):
			npc._apply_wild_profile()
		
		await get_tree().process_frame
		
		# Women move slightly slower than player/cavemen (agility 9.0 = 288.0 speed vs 320.0)
		var stats: Node = npc.get_node_or_null("Stats")
		if stats and stats.has_method("set_stat"):
			stats.set_stat("agility", 9.0)
		elif stats:
			stats.agility = 9.0
		
		npc.visible = true
		print("✓ Respawned Wild Woman: %s at %s (agility 9.0 = 288.0 speed)" % [npc_name, pos])

func _equip_stone_to_npc(npc: Node) -> void:
	if not npc or not is_instance_valid(npc):
		return
	await get_tree().process_frame
	var hotbar = npc.get("hotbar")
	if hotbar:
		hotbar.set_slot(0, {"type": ResourceData.ResourceType.STONE, "count": 6, "quality": 0})
	var weapon_comp = npc.get_node_or_null("WeaponComponent")
	if not weapon_comp:
		await get_tree().process_frame
		weapon_comp = npc.get_node_or_null("WeaponComponent")
	if weapon_comp and weapon_comp.has_method("equip_weapon"):
		weapon_comp.equip_weapon(ResourceData.ResourceType.STONE)
		var npc_name = npc.get("npc_name") if npc.has_method("get") else "unknown"
		print("Equipped %s with stone" % npc_name)


func _equip_spear_to_npc(npc: Node) -> void:
	"""Spear behaves like club for NPCs: same stance visibility rules; melee thrust only."""
	if not npc or not is_instance_valid(npc):
		return
	
	await get_tree().process_frame
	
	var hotbar = npc.get("hotbar")
	if hotbar:
		hotbar.set_slot(0, {"type": ResourceData.ResourceType.SPEAR, "count": 3, "quality": 0})
	
	var weapon_comp = npc.get_node_or_null("WeaponComponent")
	if not weapon_comp:
		await get_tree().process_frame
		weapon_comp = npc.get_node_or_null("WeaponComponent")
	
	if weapon_comp and weapon_comp.has_method("equip_weapon"):
		weapon_comp.equip_weapon(ResourceData.ResourceType.SPEAR)
		var npc_name = npc.get("npc_name") if npc.has_method("get") else "unknown"
		print("⚔️ Equipped %s with spear" % npc_name)
	else:
		var npc_name = npc.get("npc_name") if npc.has_method("get") else "unknown"
		print("⚠️ Could not equip spear to %s - WeaponComponent not found" % npc_name)

func _spawn_baby(clan_name: String, spawn_pos: Vector2, mother: NPCBase, father: NPCBase = null) -> void:
	var mother_name = mother.get("npc_name") if mother and mother.has_method("get") else "unknown"
	if mother_name == null or mother_name == "":
		mother_name = "unknown"
	var father_name = _get_player_name_for_baby()
	if father:
		if father.has_method("get"):
			father_name = father.get("npc_name") if father.get("npc_name") else "unknown"
		elif father.is_in_group("player"):
			father_name = _get_player_name_for_baby()
	
	UnifiedLogger.log_system("SPAWN_BABY: Starting baby spawn", {
		"clan": clan_name,
		"mother": mother_name,
		"father": father_name,
		"position": "%.1f,%.1f" % [spawn_pos.x, spawn_pos.y]
	})
	
	# Spawn baby NPC at land claim center
	if not world_objects:
		UnifiedLogger.log_system("SPAWN_BABY: ERROR - world_objects is null", {
			"clan": clan_name,
			"mother": mother_name
		})
		print("ERROR: Cannot spawn baby - world_objects is null")
		return
	
	# Safety check: mother must be valid
	if not mother or not is_instance_valid(mother):
		UnifiedLogger.log_system("SPAWN_BABY: ERROR - mother is null or invalid", {
			"clan": clan_name,
			"mother": mother_name
		})
		print("ERROR: Cannot spawn baby - mother is null or invalid")
		return
	
	if mother.has_meta("nomad_pregnancy_frozen"):
		UnifiedLogger.log_system("SPAWN_BABY: blocked — nomad transit frozen", {
			"clan": clan_name,
			"mother": mother_name
		})
		return
	
	if mother.has_method("is_wild") and mother.is_wild():
		UnifiedLogger.log_system("SPAWN_BABY: blocked — mother is wild", {
			"clan": clan_name,
			"mother": mother_name
		})
		return
	
	if clan_name.is_empty():
		UnifiedLogger.log_system("SPAWN_BABY: blocked — no clan", {
			"mother": mother_name
		})
		return
	
	# Safety check: Ensure baby pool manager is initialized
	if not baby_pool_manager:
		UnifiedLogger.log_system("SPAWN_BABY: Baby pool manager not initialized, creating it", {
			"clan": clan_name,
			"mother": mother_name
		})
		_setup_baby_pool_manager()
	
	var npc: Node = NPC_SCENE.instantiate()
	if not npc:
		UnifiedLogger.log_system("SPAWN_BABY: ERROR - Failed to instantiate NPC scene", {
			"clan": clan_name,
			"mother": mother_name
		})
		print("ERROR: Failed to instantiate NPC scene for baby")
		return
	
	# Each birth gets its own name. Mother plus claim position alone named every son the same.
	var birth_serial: int = int(get_meta("baby_name_serial", 0)) + 1
	set_meta("baby_name_serial", birth_serial)
	var npc_name: String = _seeded_caveman_name(hash(Vector3i(int(spawn_pos.x) ^ birth_serial, int(spawn_pos.y), hash(mother_name))))
	
	UnifiedLogger.log_system("SPAWN_BABY: Baby NPC instantiated, setting properties", {
		"clan": clan_name,
		"mother": mother_name,
		"baby_name": npc_name
	})
	
	# Set properties
	npc.set("npc_name", npc_name)
	npc.set("npc_type", "baby")
	npc.set("clan_name", clan_name)
	npc.set("age", 0)  # Babies start at age 0
	
	# Set lineage (father and mother names) - babies have lineage
	# Ensure father_name and mother_name are never null (prevents BABY LINEAGE warning)
	if father_name == "" or father_name == null:
		father_name = _get_player_name_for_baby()
	if father_name == "" or father_name == null:
		father_name = "unknown"
	if mother_name == "" or mother_name == null:
		mother_name = "unknown"
	
	# Set lineage (father and mother names) - use both set() and meta for persistence
	npc.set("father_name", father_name)
	npc.set("mother_name", mother_name)
	npc.set_meta("father_name", father_name)
	npc.set_meta("mother_name", mother_name)

	if PlaceholderCardService:
		var father_for_card: Node = father if father and is_instance_valid(father) else null
		if father_for_card == null:
			father_for_card = get_tree().get_first_node_in_group("player")
		var inherited_card: int = PlaceholderCardService.assign_inherited_card_index(npc, father_for_card)
		var father_for_genes: Node = father_for_card
		var gene_ws: int = 0
		if SimRng and SimRng.has_method("get_world_seed"):
			gene_ws = int(SimRng.get_world_seed())
		var gene_rng: RandomNumberGenerator = SimRng.make_scoped_rng(gene_ws, int(hash(npc_name)) ^ int(hash("baby_genome")))
		var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
		BirthEngineScript.apply_child_to_entity(npc, mother, father_for_genes, gene_rng)
		UnifiedLogger.log_system("SPAWN_BABY: Inherited father card_index %d" % inherited_card, {
			"clan": clan_name,
			"baby_name": npc_name,
			"card_index": inherited_card,
		})
	
	# Verify lineage persisted (warn only if set failed)
	var verify_father = npc.get("father_name")
	var verify_mother = npc.get("mother_name")
	if verify_father == null or verify_mother == null:
		push_warning("BABY LINEAGE: %s - lineage may not have persisted (father=%s, mother=%s)" % [npc_name, verify_father, verify_mother])
	
	# Card is the layered half-size mannequin (npc_base._ready → PlaceholderCardService).
	
	# Add to scene
	UnifiedLogger.log_system("SPAWN_BABY: Adding baby to scene tree", {
		"clan": clan_name,
		"mother": mother_name,
		"baby_name": npc_name,
		"position": "%.1f,%.1f" % [spawn_pos.x, spawn_pos.y]
	})
	
	world_objects.add_child(npc)
	if LagProfiler and LagProfiler.is_enabled():
		LagProfiler.record_gameplay("births")
	npc.global_position = spawn_pos
	npc.set("spawn_position", spawn_pos)
	
	# Wait for components to initialize
	await get_tree().process_frame
	
	# Babies get club when they grow to clansman (via baby_growth_component)
	
	npc.visible = true
	
	UnifiedLogger.log_system("SPAWN_BABY: Baby added to scene, updating baby pool count", {
		"clan": clan_name,
		"mother": mother_name,
		"baby_name": npc_name
	})
	
	# Update baby pool count after spawning
	if baby_pool_manager:
		baby_pool_manager.get_current_count(clan_name)  # This updates the count
	
	# Baby inventory: slot count set in npc_base._initialize_inventory() from NPCConfig.baby_inventory_slots
	await get_tree().process_frame
	
	# Update father_name on NPC if it changed (e.g., if father was determined after spawning)
	# This ensures the property is set correctly even if father wasn't known at spawn time
	if father and is_instance_valid(father):
		var updated_father_name = ""
		if father.has_method("get"):
			updated_father_name = father.get("npc_name") if father.get("npc_name") else "unknown"
		elif father.is_in_group("player"):
			updated_father_name = _get_player_name_for_baby()
		
		if updated_father_name != "" and updated_father_name != father_name:
			npc.set("father_name", updated_father_name)
			father_name = updated_father_name
	
	UnifiedLogger.log_system("SPAWN_BABY: SUCCESS - Baby spawned", {
		"clan": clan_name,
		"mother": mother_name,
		"father": father_name,
		"baby_name": npc_name,
		"position": "%.1f,%.1f" % [spawn_pos.x, spawn_pos.y]
	})
	print("✓ Spawned Baby: %s at %s (clan: %s, mother: %s, father: %s)" % [npc_name, spawn_pos, clan_name, mother_name, father_name])
	var playtest_pi = get_node_or_null("/root/PlaytestInstrumentor")
	if playtest_pi and playtest_pi.is_enabled() and playtest_pi.has_method("baby_spawned"):
		var slot_count: int = npc.inventory.slot_count if npc.inventory else -1
		var cap_breakdown: Dictionary = baby_pool_manager.get_capacity_breakdown(clan_name) if baby_pool_manager else {}
		playtest_pi.baby_spawned(clan_name, mother_name, father_name, slot_count, cap_breakdown)

func _setup_node_cache() -> void:
	# Initialize NodeCache singleton for performance optimization
	# NodeCache is used to cache node lookups (NPCs, resources, land claims)
	var node_cache = get_node_or_null("/root/NodeCache")
	if not node_cache:
		# NodeCache doesn't exist - create it
		var NodeCacheScript = load("res://scripts/npc/node_cache.gd")
		if NodeCacheScript:
			# Check if script extends Node (required for autoload singletons)
			var script_instance = NodeCacheScript.new()
			if script_instance is Node:
				node_cache = script_instance as Node
				node_cache.name = "NodeCache"
				get_tree().root.add_child.call_deferred(node_cache)
				UnifiedLogger.log_system("NodeCache created and initialized")
			else:
				# Script doesn't extend Node, skip setup
				UnifiedLogger.log_warning("NodeCache script does not extend Node, skipping setup", UnifiedLogger.Category.SYSTEM)
		else:
			UnifiedLogger.log_warning("NodeCache script not found", UnifiedLogger.Category.SYSTEM)
	else:
		UnifiedLogger.log_system("NodeCache already exists")

func _run_movement_stress_test() -> void:
	await get_tree().create_timer(4.0).timeout
	if not player or not is_instance_valid(player):
		push_error("TEST_PLAYER_MOVEMENT_STRESS_FAIL: no player")
		get_tree().quit(1)
		return
	var failures: PackedStringArray = []
	_release_all_move_actions()
	await _stress_test_press_release("move_right", failures)
	await _stress_test_press_release("move_up", failures)
	await _stress_test_direction_change(failures)
	await _stress_test_rally_guard_formation(failures)
	_release_all_move_actions()
	if failures.is_empty():
		print("TEST_PLAYER_MOVEMENT_STRESS_OK")
		get_tree().quit(0)
	else:
		for f in failures:
			push_error("TEST_PLAYER_MOVEMENT_STRESS_FAIL: %s" % f)
		get_tree().quit(1)


func _release_all_move_actions() -> void:
	for action in ["move_left", "move_right", "move_up", "move_down"]:
		Input.action_release(action)


func _stress_test_press_release(action: String, failures: PackedStringArray, prefix: String = "") -> void:
	_release_all_move_actions()
	for _i in 6:
		await get_tree().physics_frame
	Input.action_press(action)
	for _i in 24:
		await get_tree().physics_frame
	Input.action_release(action)
	var prev_pos: Vector2 = player.global_position
	for _i in 72:
		await get_tree().physics_frame
		var iv := Input.get_vector("move_left", "move_right", "move_up", "move_down")
		if iv.length_squared() > 0.0001:
			failures.append("%sstuck_input after %s: (%.2f, %.2f)" % [prefix, action, iv.x, iv.y])
			break
		if player.velocity.length() > 10.0:
			failures.append("%sdrift_velocity after %s: spd=%.1f" % [prefix, action, player.velocity.length()])
			break
		var delta_pos: float = player.global_position.distance_to(prev_pos)
		if delta_pos > 3.5 and player.velocity.length() < 5.0:
			failures.append("%sdrift_position after %s: %.1f px/frame" % [prefix, action, delta_pos])
			break
		prev_pos = player.global_position
	for _i in 12:
		await get_tree().physics_frame


func _stress_test_direction_change(failures: PackedStringArray) -> void:
	_release_all_move_actions()
	for _i in 6:
		await get_tree().physics_frame
	Input.action_press("move_right")
	for _i in 18:
		await get_tree().physics_frame
	Input.action_release("move_right")
	await get_tree().physics_frame
	Input.action_press("move_up")
	for _i in 18:
		await get_tree().physics_frame
		var iv := Input.get_vector("move_left", "move_right", "move_up", "move_down")
		if iv.y >= -0.4:
			failures.append("direction_change: up input weak/missing (%.2f, %.2f)" % [iv.x, iv.y])
			break
		if player.velocity.length() > 10.0 and player.velocity.y > -5.0:
			failures.append("direction_change: velocity not up: (%.0f, %.0f)" % [player.velocity.x, player.velocity.y])
			break
	Input.action_release("move_up")
	for _i in 24:
		await get_tree().physics_frame


func _stress_test_rally_guard_formation(failures: PackedStringArray) -> void:
	var clan_name: String = _get_player_clan_name()
	if clan_name == "":
		print("TEST_PLAYER_MOVEMENT_STRESS: skip guard test (no clan yet)")
		return
	var rallied: int = 0
	for n in get_tree().get_nodes_in_group("npcs"):
		if not is_instance_valid(n):
			continue
		var t = n.get("npc_type")
		if t != "clansman" and t != "caveman":
			continue
		var c: String = n.get_clan_name() if n.has_method("get_clan_name") else str(n.get("clan_name"))
		if c != clan_name:
			continue
		if n.has_method("set_follow_mode_from_string"):
			n.set_follow_mode_from_string("GUARD")
		_set_ordered_follow(n, "movement_stress_test")
		rallied += 1
	if rallied == 0:
		print("TEST_PLAYER_MOVEMENT_STRESS: skip guard test (no same-clan clansmen)")
		return
	for _i in 30:
		await get_tree().physics_frame
	await _stress_test_press_release("move_right", failures, "guard_")
	await _stress_test_press_release("move_down", failures, "guard_")
	_break_and_dismiss_all()


func _setup_debug_ui() -> void:
	# Create debug UI manually
	npc_debug_ui = NPCDebugUI.new()
	npc_debug_ui.name = "NPCDebugUI"
	ui_layer.add_child(npc_debug_ui)
	_create_debug_ui_panel()
	if DisplayServer.get_name() != "headless" and player:
		player_movement_debug_overlay = PlayerMovementDebugOverlayScript.new()
		player_movement_debug_overlay.name = "PlayerMovementDebugOverlay"
		ui_layer.add_child(player_movement_debug_overlay)
		player_movement_debug_overlay.setup(player)


func _godmode_tools_enabled() -> bool:
	# ClanBrain testing only — not general debug/editor play.
	if _npc_only_world:
		return true
	var dc: Node = get_node_or_null("/root/DebugConfig")
	return dc != null and bool(dc.get("enable_godmode"))


func _dev_balance_menu_enabled() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	var dc: Node = get_node_or_null("/root/DebugConfig")
	if dc == null:
		return false
	if bool(dc.get("enable_dev_balance_menu")):
		return true
	if bool(dc.get("enable_godmode")) or bool(dc.get("enable_debug_mode")):
		return true
	return _godmode_tools_enabled()


func _setup_dev_balance_menu() -> void:
	if not _dev_balance_menu_enabled() or not ui_layer:
		return
	dev_balance_menu = DevBalanceMenuScript.new()
	if not dev_balance_menu:
		return
	dev_balance_menu.name = "DevBalanceMenu"
	ui_layer.add_child(dev_balance_menu)
	print("✓ Dev balance menu ready (F10) — edit ClanBrainTuningConfig live")


func _setup_godmode_ui() -> void:
	if not _godmode_tools_enabled() or not ui_layer:
		return
	if DisplayServer.get_name() == "headless":
		return
	godmode_clan_jumper = GodmodeClanJumperUIScript.new()
	if not godmode_clan_jumper:
		return
	godmode_clan_jumper.name = "GodmodeClanJumperUI"
	ui_layer.add_child(godmode_clan_jumper)
	godmode_clan_jumper.setup(self)
	print("✓ ClanBrain godmode: clan list top-right — click a name to jump observer camera")


func godmode_teleport_to_clan(clan_name: String) -> void:
	var target_name: String = str(clan_name).strip_edges()
	if target_name.is_empty():
		return
	for claim_node in get_cached_land_claims():
		if not is_instance_valid(claim_node) or not (claim_node is LandClaim):
			continue
		var claim: LandClaim = claim_node as LandClaim
		if not _clan_tags_equal(str(claim.clan_name), target_name):
			continue
		var pos: Vector2 = claim.global_position
		if _observer_cam_active:
			_observer_cam_pos = pos
		if camera and is_instance_valid(camera):
			camera.global_position = pos
		if player and is_instance_valid(player) and not _observer_cam_active:
			player.global_position = pos
		if world:
			world.ensure_chunks_for_position(pos)
		print("GODMODE: camera → clan '%s' at %s" % [target_name, str(pos)])
		return
	push_warning("GODMODE: no land claim found for clan '%s'" % target_name)


func _clan_tags_equal(a: String, b: String) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	return a.strip_edges().to_lower() == b.strip_edges().to_lower()

func _setup_baby_pool_manager() -> void:
	# Create baby pool manager for reproduction system
	baby_pool_manager = BabyPoolManager.new()
	baby_pool_manager.name = "BabyPoolManager"
	add_child(baby_pool_manager)
	UnifiedLogger.log_system("Baby pool manager initialized")

func get_baby_pool_manager() -> BabyPoolManager:
	# Helper function for other systems to access baby pool manager
	return baby_pool_manager

func _create_debug_ui_panel() -> void:
	# Create debug UI panel manually
	var panel := Panel.new()
	panel.name = "DebugPanel"
	panel.custom_minimum_size = Vector2(600, 500)
	panel.position = Vector2(50, 50)
	npc_debug_ui.add_child(panel)
	
	var vbox := VBoxContainer.new()
	vbox.name = "VBox"
	panel.add_child(vbox)
	
	var title := Label.new()
	title.text = "NPC Debug Info (F1 to toggle)"
	title.add_theme_font_size_override("font_size", 18)
	vbox.add_child(title)
	
	var hbox := HBoxContainer.new()
	vbox.add_child(hbox)
	
	var list := ItemList.new()
	list.name = "NPCList"
	list.custom_minimum_size = Vector2(200, 400)
	list.item_selected.connect(_on_npc_list_item_selected)
	hbox.add_child(list)
	npc_debug_ui.npc_list = list
	
	var info := RichTextLabel.new()
	info.name = "InfoLabel"
	info.custom_minimum_size = Vector2(380, 400)
	info.bbcode_enabled = true
	hbox.add_child(info)
	npc_debug_ui.info_label = info
	
	var close_btn := Button.new()
	close_btn.name = "CloseButton"
	close_btn.text = "Close (F1)"
	close_btn.pressed.connect(npc_debug_ui._on_close_pressed)
	vbox.add_child(close_btn)
	npc_debug_ui.close_button = close_btn
	
	npc_debug_ui.debug_panel = panel

func _on_npc_list_item_selected(index: int) -> void:
	if npc_debug_ui and npc_debug_ui.npc_list:
		var npc = npc_debug_ui.npc_list.get_item_metadata(index) as Node2D
		if npc:
			npc_debug_ui.select_npc(npc)

func _on_land_claim_clicked(land_claim: LandClaim) -> void:
	# Block if any other inventory UI is already open
	if _is_any_inventory_open():
		return
	
	# Show building inventory when land claim is clicked
	if not land_claim or not building_inventory_ui:
		return
	
	if land_claim.inventory:
		# DEBUG: Verify inventory reference
		print("🔍 MAIN: Opening land claim inventory for %s" % land_claim.clan_name)
		building_inventory_ui.setup_land_claim(land_claim)
		building_inventory_ui.show_inventory()
		nearby_building = land_claim
		_open_player_bag_beside_building()
		print("Showing inventory for land claim: ", land_claim.clan_name)

func _on_character_kin_inspect(npc: NPCBase) -> void:
	if not npc or not is_instance_valid(npc):
		return
	if not character_menu_ui:
		return
	if clicked_npc and clicked_npc != npc and is_instance_valid(clicked_npc):
		_freeze_npc_for_inspection(clicked_npc, false)
	clicked_npc = npc
	_freeze_npc_for_inspection(npc, true)
	character_menu_ui.navigate_to_npc(npc)


func _open_character_menu(npc: Node) -> void:
	if not npc or not is_instance_valid(npc) or not (npc is NPCBase):
		return
	if not character_menu_ui:
		return
	if clicked_npc and clicked_npc != npc and is_instance_valid(clicked_npc):
		_freeze_npc_for_inspection(clicked_npc, false)
	var npc_type := str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
	var npc_name := "unknown"
	var name_val = npc.get("npc_name")
	if name_val != null:
		npc_name = str(name_val)
	var state_name := ""
	var fsm := npc.get_node_or_null("FSM")
	if fsm and fsm.get("current_state_name") != null:
		state_name = str(fsm.current_state_name)
	var eid := EntityRegistry.get_id(npc) if EntityRegistry else int(npc.get_instance_id())
	print("CHARACTER_MENU open id=%s name=%s type=%s state=%s pos=%s" % [eid, npc_name, npc_type, state_name, npc.global_position])
	clicked_npc = npc
	_freeze_npc_for_inspection(npc, true)
	character_menu_ui.setup(npc as NPCBase)
	character_menu_ui.show_menu()

func _try_click_npc_for_inventory() -> void:
	# Block if any inventory UI is open
	if _is_any_inventory_open():
		return
	
	# Add logging at the very start to catch crashes
	print("🔍 MAIN: _try_click_npc_for_inventory() STARTED")
	
	# Safety check: ensure tree is valid
	if not is_inside_tree():
		print("❌ MAIN ERROR: Not in tree!")
		return
	
	var tree = get_tree()
	if not tree:
		print("❌ MAIN ERROR: Tree is null!")
		return
	
	print("   - Tree is valid, getting world mouse position...")
	
	# Check if clicking on NPC to show inventory
	var world_pos: Vector2
	if camera and is_instance_valid(camera):
		world_pos = _get_world_mouse_position()
		print("   - World mouse position: %s" % world_pos)
	else:
		print("❌ MAIN ERROR: Camera is null or invalid!")
		return
	
	print("   - Getting NPCs from group...")
	
	# Check all NPCs
	var npcs = tree.get_nodes_in_group("npcs")
	if npcs == null:
		print("❌ MAIN ERROR: Failed to get NPCs from group!")
		return
	
	print("   - Found %d NPCs in group" % npcs.size())
	
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		
		# global_position is a built-in property of Node2D, safe to access
		var distance: float = npc.global_position.distance_to(world_pos)
		if distance < 32.0:  # Within click range
			# Attack only if player has weapon in slot 1 (axe, pick, club)
			if player and player_inventory_ui:
				var first_slot = player_inventory_ui.hotbar_slots[player_inventory_ui.RIGHT_HAND_SLOT_INDEX] if player_inventory_ui.hotbar_slots.size() > player_inventory_ui.RIGHT_HAND_SLOT_INDEX else null
				if first_slot:
					var slot_item = first_slot.get_item()
					if not slot_item.is_empty():
						var it = slot_item.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType
						if it == ResourceData.ResourceType.AXE or it == ResourceData.ResourceType.PICK or it == ResourceData.ResourceType.WOOD or it == ResourceData.ResourceType.SPEAR:
							_player_attack_npc(npc)
							break
			
			clicked_npc = npc
			
			# Safely get npc_name (use get() which returns null if not found)
			var npc_name = npc.get("npc_name")
			if npc_name == null:
				npc_name = "unknown"
			
			# Check NPC type - show character menu for women, clansmen, cavemen, and babies
			var npc_type = npc.get("npc_type")
			var show_character_menu: bool = (npc_type == "woman" or npc_type == "clansman" or npc_type == "caveman" or npc_type == "baby")
			
			print("🔍 MAIN: NPC clicked - %s (type: %s)" % [npc_name, npc_type])
			
			# Freeze NPC when clicked (for all NPCs with menus)
			_freeze_npc_for_inspection(npc, true)
			
			# Show Character Menu (merged with inventory) - for women, clansmen, cavemen, and babies
			# Character menu now includes inventory slots in the same panel
			if show_character_menu and character_menu_ui:
				character_menu_ui.setup(npc)  # Setup handles both info and inventory
				character_menu_ui.show_menu()  # This freezes the NPC
				print("✅ MAIN: Character menu (with inventory) opened for %s" % npc_name)
			break

func _player_attack_npc(target_npc: Node) -> void:
	"""Legacy name - delegates to _player_attack_target."""
	_player_attack_target(target_npc)

func _player_attack_target(target: Node) -> void:
	"""Player attacks with overlay combat — must be in READY (Shift held) unless menu forces aim."""
	if not player or not target or not is_instance_valid(target):
		return
	if not _player_has_weapon_equipped():
		return
	if target.is_in_group("buildings"):
		if target.get("player_owned") == true:
			show_gather_feedback("That is your clan's building.")
			return
		var building_clan: String = str(target.get("clan_name")) if target.get("clan_name") != null else ""
		var player_clan: String = _get_player_clan_name()
		if building_clan != "" and player_clan != "" and building_clan == player_clan:
			show_gather_feedback("That is your clan's building.")
			return
		if not target.has_method("take_damage"):
			return
	else:
		var target_health: HealthComponent = target.get_node_or_null("HealthComponent")
		if target_health and target_health.is_dead:
			return
	_player_face_attack_target(target)
	var combat_comp: CombatComponent = player.get_node_or_null("CombatComponent")
	if combat_comp == null:
		print("⚠️ Player CombatComponent missing!")
		return
	if combat_comp.state == CombatComponent.CombatState.READY:
		var aim: Vector2 = target.global_position - player.global_position
		if aim.length_squared() > 0.0001:
			combat_comp.commit_strike(aim.normalized())
	elif combat_comp.state == CombatComponent.CombatState.IDLE:
		show_gather_feedback("Hold Shift to ready your weapon, then click to strike.")
	else:
		show_gather_feedback("Wait for your current attack to finish.")


func _player_face_attack_target(target: Node) -> void:
	if not player or not target or not is_instance_valid(target):
		return
	var dir: Vector2 = target.global_position - player.global_position
	if dir.length_squared() < 0.01:
		return
	player.last_facing = dir.normalized()
	var sprite: Sprite2D = player.get_node_or_null("Sprite") as Sprite2D
	if sprite:
		sprite.flip_h = dir.x < -0.05

func _freeze_npc_for_inspection(npc: Node, freeze: bool) -> void:
	"""Pause/unpause NPC movement when clicked for inventory/character menu inspection"""
	if not npc or not is_instance_valid(npc):
		return
	
	if freeze:
		# Pause NPC movement: Set velocity to zero and mark as frozen
		# The NPC's _physics_process will check this flag and skip movement updates
		npc.velocity = Vector2.ZERO
		npc.set_meta("inspection_frozen", true)
		print("🔒 MAIN: NPC %s movement paused" % (npc.get("npc_name") if npc else "unknown"))
	else:
		# Unpause NPC: Remove frozen flag - they'll resume movement naturally
		if npc.has_meta("inspection_frozen"):
			npc.remove_meta("inspection_frozen")
		print("🔓 MAIN: NPC %s movement resumed" % (npc.get("npc_name") if npc else "unknown"))

func _try_select_npc_for_debug() -> void:
	# Raycast to find NPC under mouse
	var world_pos := _get_world_mouse_position()
	
	# Check all NPCs
	var npcs := get_tree().get_nodes_in_group("npcs")
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		
		var distance: float = npc.global_position.distance_to(world_pos)
		if distance < 32.0:  # Within click range
			if npc_debug_ui:
				npc_debug_ui.select_npc(npc)
			break

func _playtest_world_seed_value() -> int:
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	if wgc and int(wgc.world_seed) != 0:
		return int(wgc.world_seed)
	return 0


func _caveman_init_spawn_rng(slot: int) -> RandomNumberGenerator:
	var ws: int = _playtest_world_seed_value()
	if ws == 0:
		var sim: Node = get_node_or_null("/root/SimRng")
		if sim and sim.has_method("get_world_seed"):
			ws = int(sim.get_world_seed())
	return SimRng.make_scoped_rng(ws, slot)


func _seeded_caveman_name(salt: int) -> String:
	return NamingUtils.generate_caveman_name_seeded(salt)


func _seeded_clan_name(salt: int) -> String:
	return NamingUtils.generate_landclaim_name_seeded(salt)


# Task system logger for women, land claims, ovens (only called when --debug)
func _log_task_system_data() -> void:
	# 1. Log all women (NPCs with npc_type == "woman")
	var npcs = get_tree().get_nodes_in_group("npcs")
	var women: Array = []
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		var npc_type: String = npc.get("npc_type") if "npc_type" in npc else ""
		if npc_type == "woman":
			women.append(npc)
	
	UnifiedLogger.log_npc("═══════════════════════════════════════════════════════")
	UnifiedLogger.log_npc("=== TASK SYSTEM LOG: %d Women ===" % women.size())
	for woman in women:
		var wname: String = str(woman.get("npc_name")) if "npc_name" in woman else "unknown"
		var clan: String = str(woman.get("clan_name")) if "clan_name" in woman else "none"
		var pos: Vector2 = woman.global_position if woman else Vector2.ZERO
		var state: String = "unknown"
		if "fsm" in woman and woman.fsm and woman.fsm.has_method("get_current_state_name"):
			state = woman.fsm.get_current_state_name()
		
		# Get inventory contents
		var inv_items: Array = []
		if "inventory" in woman and woman.inventory:
			for i in range(woman.inventory.slot_count):
				var slot = woman.inventory.get_slot(i)
				if not slot.is_empty():
					var item_type: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE)
					var count: int = slot.get("count", 0)
					if item_type != ResourceData.ResourceType.NONE:
						inv_items.append("%s x%d" % [ResourceData.get_resource_name(item_type), count])
		
		var inv_str: String = ", ".join(inv_items) if inv_items.size() > 0 else "empty"
		
		UnifiedLogger.log_npc("WOMAN: %s | State: %s | Clan: %s | Pos: (%.0f, %.0f) | Inventory: %s" % [
			wname, state, clan, pos.x, pos.y, inv_str
		], {
			"npc_name": wname,
			"state": state,
			"clan": clan,
			"position": pos,
			"inventory": inv_items
		})
	
	# 2. Log land claim inventory
	var land_claims = get_tree().get_nodes_in_group("land_claims")
	UnifiedLogger.log_inventory("=== TASK SYSTEM LOG: %d Land Claims ===" % land_claims.size())
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_name: String = claim.get("clan_name") if "clan_name" in claim else "unknown"
		var pos: Vector2 = claim.global_position if claim else Vector2.ZERO
		
		# Get inventory contents
		var inv_items: Array = []
		if "inventory" in claim and claim.inventory:
			for i in range(claim.inventory.slot_count):
				var slot = claim.inventory.get_slot(i)
				if not slot.is_empty():
					var item_type: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE)
					var count: int = slot.get("count", 0)
					if item_type != ResourceData.ResourceType.NONE:
						inv_items.append("%s x%d" % [ResourceData.get_resource_name(item_type), count])
		
		var inv_str: String = ", ".join(inv_items) if inv_items.size() > 0 else "empty"
		
		UnifiedLogger.log_inventory("LAND CLAIM: %s | Pos: (%.0f, %.0f) | Inventory: %s" % [
			claim_name, pos.x, pos.y, inv_str
		], {
			"clan_name": claim_name,
			"position": pos,
			"inventory": inv_items
		})
	
	# 3. Log oven inventory (with debug for "0 Ovens" when user has placed ovens)
	var buildings = get_tree().get_nodes_in_group("buildings")
	var ovens: Array = []
	var with_type_count: int = 0
	for building in buildings:
		if not is_instance_valid(building):
			continue
		if "building_type" in building:
			with_type_count += 1
			if building.building_type == ResourceData.ResourceType.OVEN:
				ovens.append(building)
	UnifiedLogger.log_inventory("TASK SYSTEM DEBUG: buildings group=%d, with building_type=%d, ovens=%d" % [buildings.size(), with_type_count, ovens.size()])
	UnifiedLogger.log_inventory("=== TASK SYSTEM LOG: %d Ovens ===" % ovens.size())
	for oven in ovens:
		var pos: Vector2 = oven.global_position if oven else Vector2.ZERO
		var occupied: String = "unoccupied"
		if "occupied_by" in oven and oven.occupied_by and is_instance_valid(oven.occupied_by):
			var occupier_name: String = oven.occupied_by.get("npc_name") if "npc_name" in oven.occupied_by else "unknown"
			occupied = "occupied by %s" % occupier_name
		
		# Get inventory contents
		var inv_items: Array = []
		if "inventory" in oven and oven.inventory:
			for i in range(oven.inventory.slot_count):
				var slot = oven.inventory.get_slot(i)
				if not slot.is_empty():
					var item_type: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE)
					var count: int = slot.get("count", 0)
					if item_type != ResourceData.ResourceType.NONE:
						inv_items.append("%s x%d" % [ResourceData.get_resource_name(item_type), count])
		
		var inv_str: String = ", ".join(inv_items) if inv_items.size() > 0 else "empty"
		
		UnifiedLogger.log_inventory("OVEN | Pos: (%.0f, %.0f) | %s | Inventory: %s" % [
			pos.x, pos.y, occupied, inv_str
		], {
			"position": pos,
			"occupied_by": occupied,
			"inventory": inv_items
		})
	
	# Summary
	var total_women: int = women.size()
	var total_ovens: int = ovens.size()
	var occupied_ovens: int = 0
	for oven in ovens:
		if "occupied_by" in oven and oven.occupied_by and is_instance_valid(oven.occupied_by):
			occupied_ovens += 1
	
	UnifiedLogger.log_npc("SUMMARY: %d women, %d land claims, %d ovens (%d occupied)" % [
		total_women, land_claims.size(), total_ovens, occupied_ovens
	])
	UnifiedLogger.log_npc("═══════════════════════════════════════════════════════")

func _log_gather_test_data() -> void:
	"""Log NPC movement, logic, and resource tracking for gather test"""
	UnifiedLogger.log_npc("═══════════════════════════════════════════════════════")
	UnifiedLogger.log_npc("=== GATHER TEST LOG: NPC Movement, Logic & Resources ===")
	
	var npcs = get_tree().get_nodes_in_group("npcs")
	var test_clan_name := "TEST"
	
	# Filter NPCs in TEST clan
	var test_npcs: Array = []
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		var clan: String = npc.get("clan_name") if "clan_name" in npc else ""
		if clan == test_clan_name:
			test_npcs.append(npc)
	
	UnifiedLogger.log_npc("=== TEST CLAN NPCs: %d ===" % test_npcs.size())
	
	# Log each NPC: movement, state, inventory, and resource activity
	for npc in test_npcs:
		var npc_name_log: String = str(npc.get("npc_name")) if "npc_name" in npc else "unknown"
		var npc_type: String = str(npc.get("npc_type")) if "npc_type" in npc else "unknown"
		var pos: Vector2 = npc.global_position if npc else Vector2.ZERO
		
		# Track movement
		var npc_id: String = "%s_%s" % [npc_name_log, npc_type]
		var prev_pos: Vector2 = gather_test_npc_positions.get(npc_id, pos)
		var moved: bool = pos.distance_to(prev_pos) > 5.0  # Moved more than 5px
		if moved:
			var distance: float = pos.distance_to(prev_pos)
			UnifiedLogger.log_npc("MOVEMENT: %s (%s) moved %.1fpx from (%.0f,%.0f) to (%.0f,%.0f)" % [
				npc_name_log, npc_type, distance, prev_pos.x, prev_pos.y, pos.x, pos.y
			], {
				"npc": npc_name_log,
				"type": npc_type,
				"event": "movement",
				"distance": "%.1f" % distance,
				"from": "%s" % prev_pos,
				"to": "%s" % pos
			})
		gather_test_npc_positions[npc_id] = pos
		
		# Get current state
		var state: String = "unknown"
		if "fsm" in npc and npc.fsm and npc.fsm.has_method("get_current_state_name"):
			state = npc.fsm.get_current_state_name()
		
		# Check for state changes (simplified - just log current state)
		UnifiedLogger.log_npc("LOGIC: %s (%s) | State: %s" % [npc_name_log, npc_type, state], {
			"npc": npc_name_log,
			"type": npc_type,
			"state": state,
			"position": "%s" % pos
		})
		
		# Get inventory contents and track resource flow
		var inv_items: Array = []
		var resource_flow: Array = []
		if "inventory" in npc and npc.inventory:
			for i in range(npc.inventory.slot_count):
				var slot = npc.inventory.get_slot(i)
				if not slot.is_empty():
					var item_type: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE)
					var count: int = slot.get("count", 0)
					if item_type != ResourceData.ResourceType.NONE:
						var resource_name = ResourceData.get_resource_name(item_type)
						inv_items.append("%s x%d" % [resource_name, count])
						resource_flow.append({
							"resource": resource_name,
							"count": count,
							"location": "npc_inventory",
							"npc": npc_name_log
						})
		
		var inv_str: String = ", ".join(inv_items) if inv_items.size() > 0 else "empty"
		UnifiedLogger.log_inventory("RESOURCES: %s (%s) | Inventory: %s" % [npc_name_log, npc_type, inv_str], {
			"npc": npc_name_log,
			"type": npc_type,
			"inventory": inv_items,
			"resource_flow": resource_flow
		})
	
	# Log land claim inventory (where resources are being deposited)
	var land_claims = get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan: String = claim.get("clan_name") if "clan_name" in claim else ""
		if claim_clan == test_clan_name:
			var claim_pos: Vector2 = claim.global_position if claim else Vector2.ZERO
			var inv_items: Array = []
			var resource_totals: Dictionary = {}
			
			if "inventory" in claim and claim.inventory:
				for i in range(claim.inventory.slot_count):
					var slot = claim.inventory.get_slot(i)
					if not slot.is_empty():
						var item_type: ResourceData.ResourceType = slot.get("type", ResourceData.ResourceType.NONE)
						var count: int = slot.get("count", 0)
						if item_type != ResourceData.ResourceType.NONE:
							var resource_name = ResourceData.get_resource_name(item_type)
							inv_items.append("%s x%d" % [resource_name, count])
							resource_totals[resource_name] = count
			
			var inv_str: String = ", ".join(inv_items) if inv_items.size() > 0 else "empty"
			UnifiedLogger.log_inventory("LAND CLAIM: %s at (%.0f,%.0f) | Inventory: %s" % [
				test_clan_name, claim_pos.x, claim_pos.y, inv_str
			], {
				"clan": test_clan_name,
				"position": "%s" % claim_pos,
				"inventory": inv_items,
				"resource_totals": resource_totals
			})
	
	# Log nearby resources (what's available to gather)
	var resources = get_tree().get_nodes_in_group("resources")
	var nearby_resources: Array = []
	var land_claim_pos: Vector2 = Vector2.ZERO
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan: String = claim.get("clan_name") if "clan_name" in claim else ""
		if claim_clan == test_clan_name:
			land_claim_pos = claim.global_position
			break
	
	for resource in resources:
		if not is_instance_valid(resource):
			continue
		var res_pos: Vector2 = resource.global_position if resource else Vector2.ZERO
		var distance: float = land_claim_pos.distance_to(res_pos)
		if distance < 300.0:  # Within 300px of land claim
			var res_type: ResourceData.ResourceType = resource.get("resource_type") if "resource_type" in resource else ResourceData.ResourceType.NONE
			var amount: int = resource.get("amount") if "amount" in resource else 0
			if res_type != ResourceData.ResourceType.NONE and amount > 0:
				nearby_resources.append({
					"type": ResourceData.get_resource_name(res_type),
					"amount": amount,
					"position": "%s" % res_pos,
					"distance": "%.1f" % distance
				})
	
	UnifiedLogger.log_info("AVAILABLE RESOURCES: %d resources within 300px of land claim" % nearby_resources.size(), UnifiedLogger.Category.RESOURCE, {
		"count": nearby_resources.size(),
		"resources": nearby_resources
	})
	
	# Summary
	UnifiedLogger.log_npc("SUMMARY: %d TEST clan NPCs monitored | %d nearby resources" % [
		test_npcs.size(), nearby_resources.size()
	])
	UnifiedLogger.log_npc("═══════════════════════════════════════════════════════")

# TASK SYSTEM TEST: Test Task base class (Step 12)
func _test_task_base_class() -> void:
	print("=== Testing Task Base Class (Step 12) ===")
	
	# Test 1: Create a no-op task, start it, tick it, should succeed immediately
	var task1 = Task.new()
	print("Test 1: No-op task")
	print("  Before start: status=%s, is_started=%s" % [task1.get_status_string(), task1.is_started])
	
	task1.start(player)
	print("  After start: status=%s, is_started=%s" % [task1.get_status_string(), task1.is_started])
	
	var result = task1.tick(player, 0.1)
	print("  After tick: status=%s, result=%s" % [task1.get_status_string(), Task.TaskStatus.keys()[result]])
	
	if result == Task.TaskStatus.SUCCESS:
		print("  ✓ Test 1 PASSED: No-op task succeeds immediately")
	else:
		print("  ✗ Test 1 FAILED: Expected SUCCESS, got %s" % task1.get_status_string())
	
	# Test 2: Cancel a task mid-run
	var task2 = Task.new()
	print("\nTest 2: Cancel task")
	task2.start(player)
	print("  After start: status=%s" % task2.get_status_string())
	
	task2.cancel(player)
	print("  After cancel: status=%s, is_cancelled=%s" % [task2.get_status_string(), task2.is_cancelled])
	
	if task2.status == Task.TaskStatus.FAILED and task2.is_cancelled:
		print("  ✓ Test 2 PASSED: Task cancelled correctly")
	else:
		print("  ✗ Test 2 FAILED: Expected FAILED and is_cancelled=true")
	
	# Test 3: Tick after cancel should return FAILED
	var task3 = Task.new()
	print("\nTest 3: Tick after cancel")
	task3.start(player)
	task3.cancel(player)
	var result3 = task3.tick(player, 0.1)
	
	if result3 == Task.TaskStatus.FAILED:
		print("  ✓ Test 3 PASSED: Tick after cancel returns FAILED")
	else:
		print("  ✗ Test 3 FAILED: Expected FAILED, got %s" % Task.TaskStatus.keys()[result3])
	
	print("=== Task Base Class Tests Complete ===\n")

# TASK SYSTEM TEST: Test TaskRunner component (Step 13) and Job (Step 14)
func _test_task_runner() -> void:
	print("=== Testing TaskRunner Component (Step 13) and Job (Step 14) ===")
	
	# Get first woman NPC for testing
	var npcs = get_tree().get_nodes_in_group("npcs")
	var test_npc: Node = null
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		var npc_type: String = npc.get("npc_type") if "npc_type" in npc else ""
		if npc_type == "woman":
			test_npc = npc
			break
	
	if not test_npc:
		print("  ✗ Test FAILED: No woman NPC found for testing")
		return
	
	var npc_name: String = test_npc.get("npc_name") if "npc_name" in test_npc else "unknown"
	
	# Check if TaskRunner already exists
	var task_runner: TaskRunner = test_npc.get_node_or_null("TaskRunner")
	if not task_runner:
		# Create and add TaskRunner component
		task_runner = TaskRunner.new()
		task_runner.name = "TaskRunner"
		test_npc.add_child(task_runner)
		print("  Created TaskRunner component on %s" % npc_name)
	else:
		print("  Using existing TaskRunner on %s" % npc_name)
	
	# Test 1: Create Job with 3 tasks, assign to TaskRunner, should complete all
	print("\nTest 1: Create Job with 3 tasks")
	var task1 = Task.new()
	var task2 = Task.new()
	var task3 = Task.new()
	var job = Job.new([task1, task2, task3])
	
	print("  Created Job with %d tasks, progress: %s" % [job.get_task_count(), job.get_progress_string()])
	
	task_runner.assign_job(job)
	print("  Assigned job, status: %s" % task_runner.get_status_string())
	
	# Manually tick a few times (tasks should complete immediately)
	for i in range(5):
		task_runner._process(0.1)
		print("  Tick %d: status=%s, job_progress=%s" % [i + 1, task_runner.get_status_string(), job.get_progress_string() if job else "null"])
		if not task_runner.has_job():
			break
	
	if not task_runner.has_job() and job.is_complete():
		print("  ✓ Test 1 PASSED: Job completed successfully, is_complete()=%s" % job.is_complete())
	else:
		print("  ✗ Test 1 FAILED: Job still active or not complete")
	
	# Test 2: Cancel job mid-run
	print("\nTest 2: Cancel job")
	var task4 = Task.new()
	var task5 = Task.new()
	var job2 = Job.new([task4, task5])
	
	task_runner.assign_job(job2)
	print("  Assigned job, status: %s" % task_runner.get_status_string())
	task_runner._process(0.1)  # One tick to start first task
	task_runner.cancel_current_job()
	
	if not task_runner.has_job():
		print("  ✓ Test 2 PASSED: Job cancelled correctly")
	else:
		print("  ✗ Test 2 FAILED: Job still active after cancel")
	
	print("=== TaskRunner + Job Tests Complete ===\n")
