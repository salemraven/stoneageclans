extends CharacterBody2D
class_name NPCBase

# Preload PerceptionArea so it resolves before npc_base (avoids "Could not find type" when run from CLI)
const PerceptionArea = preload("res://scripts/npc/components/perception_area.gd")
const HerdableComponentScript = preload("res://scripts/npc/components/herdable_component.gd")
const CombatAllyCheck = preload("res://scripts/systems/combat_ally_check.gd")
const MovementDebugInstrument = preload("res://scripts/debug/movement_debug_instrument.gd")
const CorpseJobs = preload("res://scripts/systems/corpse_job_service.gd")
const FightOverScript = preload("res://scripts/systems/fight_over.gd")
const NPCRoleBodyScript = preload("res://scripts/npc/npc_role_body.gd")
const SoundDetection = preload("res://scripts/systems/sound_detection.gd")
const ClaimFoodAudit = preload("res://scripts/logging/claim_food_audit.gd")
const HuntStyleScript = preload("res://scripts/ai/hunt_style.gd")

# Uses global WalkAnimation (class_name in walk_animation.gd)

# Base class for all NPCs (animals, humans, predators)
# Modular component system - attach components in inspector

@warning_ignore("unused_signal")
signal npc_died(npc: NPCBase)
@warning_ignore("unused_signal")
signal stat_changed(stat_name: String, old_value: float, new_value: float)
@warning_ignore("unused_signal")
signal clan_name_changed(old_clan: String, new_clan: String)  # Emitted when clan_name changes

# Component references (set in inspector or _ready)
var steering_agent: Node = null
var stats_component: Node = null
var reproduction_component: Node = null  # Only for women NPCs
var baby_growth_component: Node = null  # Only for baby NPCs
var fsm: Node = null
var sprite: Sprite2D = null
var task_runner: Node = null  # Task System - Step 17: TaskRunner component (Node type to avoid circular dependency)

# Basic properties
@export var npc_name: String = "NPC"
@export var npc_type: String = "generic"  # "animal", "human", "predator"
@export var age: int = 0  # Age in years (0 for animals, 13+ for humans)
@export var quality_tier: String = "Flawed"  # Flawed, Good, Legendary (age-based, affects stats)
@export var skin_tone: String = "Medium"  # Dark, Medium, Light (visual only)
var card_index: int = 0  # clansmen_card1-18 for caveman/clansman/player lineage
var hair_id: int = 0  # 1–15 grayscale hair styles; shared by men and women
var clothing_style: int = -1  # 0–3 hide garment; clan shares dye only
var hair_tone: String = ""  # Black, DarkBrown, Brown, LightBrown, DirtyBlonde, Auburn, Gray
var genetics_profile: Dictionary = {}  # conception profile; skin_modulate applied in PR3
var _card_foot_y: float = -28.0
var _card_bounce_time: float = 0.0

# Traits array (editable in inspector)
@export var traits: Array[String] = []
## Bravery 0..1 for flee thresholds; &lt;0 = use NPCConfig.flee_default_bravery in logic
var bravery: float = -1.0

# Buffs/Debuffs array: {name, stat, mult, duration, visual}
var buffs_debuffs: Array[Dictionary] = []

## Deterministic RNG for NPC gameplay (seeded from world + identity). Use npc_randf / npc_randi_range in states.
var _gameplay_rng: RandomNumberGenerator = RandomNumberGenerator.new()

# Wants array: {name, meter, max, deplete_rate, threshold}
var wants: Array[Dictionary] = []

# Inventory
var inventory: InventoryData = null
var hotbar: InventoryData = null  # 10-slot equipment hotbar for cavemen and clansmen
var carried_travois_inventory: InventoryData = null  # When set, NPC is carrying a travois (8 slots)

# Clan and herding
var clan_name: String = ""  # Empty = not part of any clan (wild NPCs: women/animals, AI players: cavemen)

# Debug: print assignment flow to Godot Output (toggle false when done)
const DEBUG_ASSIGN_CONSOLE := true

# Animals must be within this range to call add_animal (was 90 - logs showed closest 301px; 220 gives sheep more margin)
const ANIMAL_ENTER_RANGE := 220.0

# Cached "my land claim" lookup (invalidated on clan change)
var _cached_land_claim: Node = null
var _cached_land_claim_clan: String = ""

## LandClaim stores clan_name uppercased; NPC/meta may differ by case — use for all claim vs NPC checks.
func _clan_tags_equal(a: String, b: String) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	return a.strip_edges().to_lower() == b.strip_edges().to_lower()

func uses_placeholder_cards() -> bool:
	if PlaceholderCardService:
		return PlaceholderCardService.uses_placeholder_cards(self)
	return false


func _apply_placeholder_card_deferred() -> void:
	if PlaceholderCardService:
		PlaceholderCardService.apply_to_npc(self)


func _store_sprite_base_position() -> void:
	if sprite:
		_sprite_base_position = sprite.position


func _roll_bravery_if_needed() -> void:
	if npc_type != "caveman" and npc_type != "clansman":
		return
	if bravery >= 0.0:
		return
	var roll: float = npc_randf()
	var hp_bonus: float = 0.0
	var hc: Node = get_node_or_null("HealthComponent")
	if hc and float(hc.get("max_hp")) > 0.0:
		hp_bonus = clampf((float(hc.max_hp) - 50.0) / 80.0, -0.15, 0.2)
	bravery = clampf(0.12 + roll * 0.78 + hp_bonus, 0.08, 0.98)


func _init_gameplay_rng() -> void:
	var ws: int = 0
	var wgc: Node = get_node_or_null("/root/WorldGenConfig")
	if wgc and wgc.get("world_seed") != null:
		ws = int(wgc.world_seed)
	var mix: int = int(hash(npc_name)) ^ int(hash(String(name))) ^ ws ^ int(get_instance_id())
	_gameplay_rng.seed = int(mix)

func npc_randf() -> float:
	return _gameplay_rng.randf()

func npc_randf_range(from_f: float, to_f: float) -> float:
	return lerpf(from_f, to_f, npc_randf())


func npc_randi_range(from_i: int, to_i: int) -> int:
	return _gameplay_rng.randi_range(from_i, to_i)

# Helper function to get clan_name (always checks meta as backup)
func get_clan_name() -> String:
	# A taken prize is not put back in the clan she was taken from.
	if has_meta("raid_capture_taken") and bool(get_meta("raid_capture_taken")):
		return clan_name
	var value = clan_name
	var meta_value = ""
	var backup_value = ""
	
	# ALWAYS check meta property as backup (even if value exists, verify they match)
	if has_meta("clan_name"):
		meta_value = get_meta("clan_name", "")
	if has_meta("land_claim_clan_name"):
		backup_value = get_meta("land_claim_clan_name", "")
	
	if meta_value != "" or backup_value != "":
		if value == "":
			# Value is empty but meta has it - sync it
			var caller = _get_caller_info()
			var recovered_value = backup_value if backup_value != "" else meta_value
			print("⚠️ CLAN_NAME GET: %s.clan_name is EMPTY but meta has '%s' (backup='%s') (caller: %s) - SYNCING" % [npc_name, meta_value, backup_value, caller])
			clan_name = recovered_value
			value = recovered_value
			# Also sync the other meta if needed
			if backup_value != "" and meta_value == "":
				set_meta("clan_name", backup_value)
			elif meta_value != "" and backup_value == "":
				set_meta("land_claim_clan_name", meta_value)
			elif value != meta_value:
				# Mismatch - meta takes precedence (it's more reliable)
				print("⚠️ CLAN_NAME GET: %s.clan_name MISMATCH - direct='%s' but meta='%s' (caller: %s) - USING META" % [npc_name, value, meta_value, caller])
				clan_name = meta_value
				value = meta_value
	return value

# Helper function to set clan_name (always syncs with meta)
func set_clan_name(value: String, caller_name: String = "unknown") -> void:
	_cached_land_claim = null
	_cached_land_claim_clan = ""
	var old_value = clan_name
	var old_meta = get_meta("clan_name", "") if has_meta("clan_name") else ""
	var old_backup = get_meta("land_claim_clan_name", "") if has_meta("land_claim_clan_name") else ""
	
	# Delete the stored name first. A later read must not put the old clan back on her.
	if value == "" and caller_name == "raid_capture":
		if has_meta("clan_name"):
			remove_meta("clan_name")
		if has_meta("land_claim_clan_name"):
			remove_meta("land_claim_clan_name")
		clan_name = ""
		if PlaceholderCardService and PlaceholderCardService.has_method("apply_hide_clan_color"):
			PlaceholderCardService.apply_hide_clan_color(self)
		return
	
	clan_name = value
	if PlaceholderCardService and PlaceholderCardService.has_method("apply_hide_clan_color"):
		PlaceholderCardService.apply_hide_clan_color(self)
	# ALWAYS update meta property (even if value is same, ensure it's synced)
	if value != "":
		set_meta("clan_name", value)
		# Also set backup meta
		set_meta("land_claim_clan_name", value)
		# Verify meta was set
		var meta_check = get_meta("clan_name", "")
		var _backup_check = get_meta("land_claim_clan_name", "")
		if meta_check != value:
			push_error("CRITICAL: Failed to set meta clan_name for %s! Expected '%s', got '%s'" % [npc_name, value, meta_check])
		# Removed verbose set_clan_name log - only log on significant changes
	elif value == "":
		# Capture takes her out of that clan for good. The old name must not come back.
		if caller_name == "raid_capture":
			if has_meta("clan_name"):
				remove_meta("clan_name")
			if has_meta("land_claim_clan_name"):
				remove_meta("land_claim_clan_name")
			return
		# CRITICAL FIX: Don't remove meta if it was set - it might be temporarily empty but should be recovered
		# Check if we had meta before setting to empty
		var had_meta_before = has_meta("clan_name")
		var meta_value_before = get_meta("clan_name", "") if had_meta_before else ""
		if had_meta_before and meta_value_before != "":
			print("⚠️ CLAN_NAME SET TO EMPTY: %s.clan_name set to '' (caller: %s) - KEEPING meta='%s' for recovery" % [npc_name, caller_name, meta_value_before])
		# DO NOT remove meta - allow recovery from meta later
		# This ensures meta properties persist even if direct property is temporarily empty
		print("🔵 SET_CLAN_NAME (EMPTY): %s - direct='%s'->'', meta='%s' (kept), backup='%s' (kept) (caller: %s)" % [npc_name, old_value, old_meta, old_backup, caller_name])

# Unified clan join: wild -> clan -> building assign. Single entry point for all join paths.
# skip_herd_release: when true (e.g. follow_is_ordered), join but keep herding
# Returns true if joined (caller may need to clear herd / change state).
func _try_join_clan_from_claim(skip_herd_release: bool = false) -> bool:
	if not can_join_clan() or clan_name != "":
		return false
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_pos: Vector2 = claim.global_position
		var distance: float = global_position.distance_to(claim_pos)
		var radius: float = claim.get("radius") as float if claim.get("radius") != null else 400.0
		if distance >= radius:
			continue
		var claim_clan: String = claim.get("clan_name") as String if claim.get("clan_name") != null else ""
		if claim_clan == "":
			continue
		var should_join := false
		if is_herded and herder and is_instance_valid(herder):
			var herder_clan: String = ""
			if herder.is_in_group("player"):
				if claim.get("player_owned"):
					herder_clan = claim_clan
			elif herder.has_method("get_clan_name"):
				herder_clan = herder.get_clan_name()
			else:
				var hp = herder.get("clan_name")
				herder_clan = hp as String if hp != null else ""
			should_join = (claim_clan == herder_clan)
		elif not is_herded:
			should_join = claim.get("player_owned") if claim.get("player_owned") != null else false
		if not should_join:
			continue
		# Join
		set_clan_name(claim_clan, "npc_base._try_join_clan_from_claim")
		if has_meta("herd_seed_key"):
			var herd_key := str(get_meta("herd_seed_key"))
			if MutationStore and MutationStore.has_method("spend_herd_seed") and not herd_key.is_empty():
				MutationStore.spend_herd_seed(herd_key)
		var reason := "wandered into player claim" if not is_herded else "entered herder's land claim"
		print("NPC %s joined clan %s (%s)" % [npc_name, claim_clan, reason])
		var join_line := "NPC %s joined clan %s (%s)" % [npc_name, claim_clan, reason]
		var main_j = get_tree().get_first_node_in_group("main") if get_tree() else null
		if main_j and main_j.has_method("register_raid_capture_proof_line"):
			main_j.register_raid_capture_proof_line(join_line)
		# Track herding delivery for leaderboard
		if is_herded and herder and is_instance_valid(herder):
			var herder_name: String = str(herder.get("npc_name")) if herder.get("npc_name") != null else (str(herder.name) if herder else "?")
			if herder.is_in_group("player"):
				herder_name = "Player"
			var herder_clan_for_raid: String = ""
			if herder.has_method("get_clan_name"):
				herder_clan_for_raid = str(herder.get_clan_name())
			elif herder.get("clan_name") != null:
				herder_clan_for_raid = str(herder.get("clan_name"))
			if herder_clan_for_raid == claim_clan and herder.has_meta("raid_joined") and bool(herder.get_meta("raid_joined")):
				var hc: Variant = claim.get_clan_brain() if claim.has_method("get_clan_brain") else claim.get("clan_brain")
				if hc != null and hc.has_method("notify_raid_capture_home_for_npc"):
					hc.notify_raid_capture_home_for_npc(self)
			var ct = get_node_or_null("/root/CompetitionTracker")
			if ct and ct.has_method("record_herding_delivery"):
				ct.record_herding_delivery(herder_name, claim_clan, npc_type)
		var playtest = get_node_or_null("/root/PlaytestInstrumentor")
		if playtest and playtest.is_enabled() and playtest.has_method("npc_joined_clan"):
			playtest.npc_joined_clan(npc_name, claim_clan, npc_type, "herded" if is_herded else "placed_claim")
		var herder_ref_for_hut: Node = null
		if npc_type == "woman":
			if reproduction_component and reproduction_component.has_method("initialize"):
				reproduction_component.initialize(self)
			UnifiedLogger.log_system("Player interaction: npc_joined_clan", {
				"action": "npc_joined_clan", "clan": claim_clan, "npc": npc_name, "npc_type": npc_type,
				"herder": str(herder.name) if herder else "unknown", "land_claim_pos": "%.1f,%.1f" % [claim_pos.x, claim_pos.y]
			})
			# Herder builds a Living Hut per delivered woman (queued on the herder who brought her in).
			if is_herded and herder and is_instance_valid(herder):
				herder_ref_for_hut = herder
				herder.set_meta("wife_brought_home", true)
				var hut_q: Array = []
				if herder.has_meta("build_hut_queue"):
					hut_q = (herder.get_meta("build_hut_queue") as Array).duplicate()
				hut_q.append({"woman": self, "claim": claim})
				herder.set_meta("build_hut_queue", hut_q)
		if is_herded and not skip_herd_release:
			# Phase 3: Delivery cooldown - herder gets cooldown before we clear (animal-side authority)
			if herder and is_instance_valid(herder):
				var cooldown: float = 28.0
				if NPCConfig and "herd_delivery_cooldown_sec" in NPCConfig:
					cooldown = NPCConfig.herd_delivery_cooldown_sec as float
				herder.set_meta("herd_wildnpc_delivery_cooldown_until", Time.get_ticks_msec() / 1000.0 + cooldown)
				var pi = get_node_or_null("/root/PlaytestInstrumentor")
				if pi and pi.is_enabled():
					var hname: String = str(herder.get("npc_name")) if herder.get("npc_name") != null else (str(herder.name) if herder else "?")
					pi.herd_delivery_cooldown(hname, cooldown)
			_clear_herd()
		# Herder who delivered the woman starts timed Living Hut build (herder = builder = designated father).
		if herder_ref_for_hut and is_instance_valid(herder_ref_for_hut) and not skip_herd_release and npc_type == "woman":
			var hut_q_chk: Array = herder_ref_for_hut.get_meta("build_hut_queue", []) if herder_ref_for_hut.has_meta("build_hut_queue") else []
			if hut_q_chk.size() > 0:
				var hfsm = herder_ref_for_hut.get("fsm")
				if hfsm and hfsm.has_method("change_state"):
					hfsm.change_state("build_hut_for_woman")
				elif hfsm and hfsm.has_method("force_evaluation"):
					hfsm.force_evaluation()
		if fsm and not skip_herd_release and fsm.has_method("change_state"):
			if "evaluation_timer" in fsm:
				fsm.evaluation_timer = 0.0
			fsm.change_state("wander")
		# CRITICAL: Sheep/goat/woman get building assignment immediately (clan block also runs, but immediate = smoother)
		if (npc_type == "sheep" or npc_type == "goat" or npc_type == "woman") and not skip_herd_release:
			_check_and_assign_to_building()
		refresh_migration()
		return true
	return false

func _get_caller_info() -> String:
	var stack = get_stack()
	if stack.size() > 1:
		var caller = stack[1]
		if caller is Dictionary and "source" in caller and caller.get("source"):
			var source = caller.get("source")
			var line = caller.get("line", 0)
			if source:
				return "%s:%d" % [source.get_file().get_file(), line]
	return "unknown"

# Cached lookup for this NPC's land claim (by clan). Invalidated when clan changes.
func get_my_land_claim() -> Node:
	var clan: String = get_clan_name()
	if clan == "":
		_cached_land_claim = null
		_cached_land_claim_clan = ""
		return null
	if _cached_land_claim != null and is_instance_valid(_cached_land_claim) and _clan_tags_equal(_cached_land_claim_clan, clan):
		return _cached_land_claim
	_cached_land_claim = null
	_cached_land_claim_clan = ""
	var fallback_campfire: Node = null
	var land_claims = get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan: String = claim.get("clan_name") if "clan_name" in claim else ""
		if not _clan_tags_equal(claim_clan, clan):
			continue
		if claim is LandClaim:
			_cached_land_claim = claim
			_cached_land_claim_clan = clan
			return claim
		fallback_campfire = claim
	if fallback_campfire:
		_cached_land_claim = fallback_campfire
		_cached_land_claim_clan = clan
		return fallback_campfire
	return null


## Sheep/goat that already joined a home claim keep clan when a herder dies.
## En-route (no home claim) may be cleared. Women keep the old clear-if-clanned behavior.
func should_clear_clan_on_herder_death() -> bool:
	var kind: String = str(npc_type if npc_type != null else "")
	if kind == "woman":
		return clan_name != ""
	if kind != "sheep" and kind != "goat":
		return false
	if clan_name == "":
		return false
	var home: Node = get_my_land_claim()
	if home != null and is_instance_valid(home):
		return false
	return true


func invalidate_land_claim_cache() -> void:
	"""Force next get_my_land_claim() to scan the scene (e.g. after RTS Break / clan context change)."""
	_cached_land_claim = null
	_cached_land_claim_clan = ""


# Helper function to check if NPC is dead
func is_dead() -> bool:
	var health_comp: HealthComponent = get_node_or_null("HealthComponent")
	if health_comp:
		return health_comp.is_dead
	return false


func set_npc_type(value: String, source: String = "unknown") -> void:
	var next: String = str(value)
	if str(npc_type) == next:
		ensure_role(source)
		return
	npc_type = next
	set("npc_type", next)
	ensure_role(source)


func role_body_complete() -> bool:
	if not NPCRoleBodyScript.type_needs_health_body(str(npc_type)):
		return true
	var hc: HealthComponent = get_node_or_null("HealthComponent") as HealthComponent
	return hc != null and hc.max_hp > 0


func ensure_role(source: String = "_ready") -> void:
	var had_health: bool = get_node_or_null("HealthComponent") != null
	# HerdableComponent + HerdInfluenceArea for herdables (woman, sheep, goat)
	if npc_type == "woman" or npc_type == "sheep" or npc_type == "goat":
		if not get_node_or_null("HerdableComponent"):
			var hcomp = HerdableComponentScript.new()
			hcomp.name = "HerdableComponent"
			add_child(hcomp)
		var herd_influence = get_node_or_null("HerdInfluenceArea")
		if not herd_influence:
			var hi_script = load("res://scripts/npc/components/herd_influence_area.gd")
			if hi_script:
				herd_influence = hi_script.new()
				herd_influence.name = "HerdInfluenceArea"
				add_child(herd_influence)
	if npc_type == "woman" and not reproduction_component:
		var repro_script = load("res://scripts/npc/components/reproduction_component.gd")
		if repro_script:
			var repro_comp = repro_script.new()
			repro_comp.name = "ReproductionComponent"
			add_child(repro_comp)
			reproduction_component = repro_comp
			if is_inside_tree() and reproduction_component.has_method("initialize"):
				reproduction_component.initialize(self)
	elif reproduction_component == null:
		reproduction_component = get_node_or_null("ReproductionComponent")
	if npc_type == "baby" and not baby_growth_component:
		var growth_script = load("res://scripts/npc/components/baby_growth_component.gd")
		if growth_script:
			var growth_comp = growth_script.new()
			growth_comp.name = "BabyGrowthComponent"
			add_child(growth_comp)
			baby_growth_component = growth_comp
	elif baby_growth_component == null:
		baby_growth_component = get_node_or_null("BabyGrowthComponent")
	if not NPCRoleBodyScript.type_needs_health_body(str(npc_type)):
		return
	var health_comp: HealthComponent = get_node_or_null("HealthComponent") as HealthComponent
	if not health_comp:
		var health_script = load("res://scripts/npc/components/health_component.gd")
		if health_script:
			health_comp = health_script.new()
			health_comp.name = "HealthComponent"
			add_child(health_comp)
	var combat_comp: CombatComponent = get_node_or_null("CombatComponent") as CombatComponent
	if not combat_comp:
		var combat_script = load("res://scripts/npc/components/combat_component.gd")
		if combat_script:
			combat_comp = combat_script.new()
			combat_comp.name = "CombatComponent"
			add_child(combat_comp)
	var weapon_comp: WeaponComponent = null
	if npc_type == "caveman" or npc_type == "clansman":
		weapon_comp = get_node_or_null("WeaponComponent") as WeaponComponent
		if not weapon_comp:
			var weapon_script = load("res://scripts/npc/components/weapon_component.gd")
			if weapon_script:
				weapon_comp = weapon_script.new()
				weapon_comp.name = "WeaponComponent"
				add_child(weapon_comp)
	if health_comp and health_comp.has_method("initialize"):
		if not had_health or health_comp.max_hp <= 0:
			health_comp.initialize(self)
		if npc_type == "mammoth":
			health_comp.max_hp = 100
			health_comp.current_hp = 100
		elif npc_type == "sheep" or npc_type == "goat":
			health_comp.max_hp = 15
			health_comp.current_hp = 15
		elif npc_type == "deer":
			var dh: int = NPCConfig.deer_hp if NPCConfig else 25
			health_comp.max_hp = dh
			health_comp.current_hp = dh
	if combat_comp and combat_comp.has_method("initialize"):
		combat_comp.initialize(self)
		if npc_type == "mammoth":
			combat_comp.attack_range = 150.0
			combat_comp.base_damage = 25
	if weapon_comp and weapon_comp.has_method("initialize"):
		weapon_comp.initialize(self)
	if not had_health and get_node_or_null("HealthComponent") != null and source != "_ready":
		_log_npc_body_repaired(source)


func _log_npc_body_repaired(source: String) -> void:
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("is_enabled") and pi.is_enabled() and pi.has_method("npc_body_repaired"):
		pi.npc_body_repaired(str(npc_name), str(npc_type), source, str(clan_name))


func _log_npc_body_incomplete(source: String) -> void:
	push_warning("NPC %s (%s) incomplete body after ensure_role from %s" % [npc_name, npc_type, source])
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("is_enabled") and pi.is_enabled() and pi.has_method("npc_body_incomplete"):
		pi.npc_body_incomplete(str(npc_name), str(npc_type), source, str(clan_name))


func _verify_role_body_on_first_physics() -> void:
	if has_meta("_role_body_verified"):
		return
	set_meta("_role_body_verified", true)
	if role_body_complete():
		return
	ensure_role("physics_verify")
	if role_body_complete():
		_log_npc_body_repaired("physics_verify")
	else:
		_log_npc_body_incomplete("physics_verify")


func _decision_slot_this_tick() -> bool:
	# ~10Hz: one of every 6 physics ticks, staggered by id so the crowd does not think together.
	var nid: int = get_instance_id()
	if EntityRegistry:
		var rid: int = int(EntityRegistry.get_network_id(self))
		if rid >= 0:
			nid = rid
	return posmod(nid + Engine.get_physics_frames(), 6) == 0


var is_herded: bool = false  # True if being herded by player or clansman
var herder: Node2D = null  # Reference to the NPC/player herding this NPC
var herded_count: int = 0  # Phase 3: Count of NPCs being herded by this NPC (for herders)
var follow_is_ordered: bool = false  # True = player-ordered follow; no distance break, no steal (Step 5)

# Distance-based update scaling (stub): when far from player, run FSM less often
var _distance_based_update_scale: float = 1.0  # 1.0 = full rate; 0.25 = quarter rate when far
var _distance_update_accumulator: float = 0.0
var _distance_update_interval: float = 0.0  # When scale < 1, skip FSM until accumulated >= this
var _sim_dormant: bool = false

# State memory with validation: NPCs remember targets and resume after interruption (e.g. combat)
var state_memory: Dictionary = {}  # state_name -> { target: Node2D, data: Dictionary }

func get_herdable():
	return get_node_or_null("HerdableComponent")


func get_follow_mode_string() -> String:
	match follow_mode:
		FollowMode.GUARD:
			return "GUARD"
		FollowMode.ATTACK:
			return "ATTACK"
		FollowMode.HIDE:
			return "HIDE"
		FollowMode.STALK:
			return "STALK"
		FollowMode.ARC:
			return "ARC"
		FollowMode.AMBUSH:
			return "AMBUSH"
		_:
			return "FOLLOW"


func set_follow_mode_from_string(s: String) -> void:
	var u := s.to_upper()
	if u == "GUARD":
		follow_mode = FollowMode.GUARD
	elif u == "ATTACK":
		follow_mode = FollowMode.ATTACK
	elif u == "HIDE":
		follow_mode = FollowMode.HIDE
	elif u == "STALK":
		follow_mode = FollowMode.STALK
	elif u == "ARC":
		follow_mode = FollowMode.ARC
	elif u == "AMBUSH":
		follow_mode = FollowMode.AMBUSH
	else:
		follow_mode = FollowMode.FOLLOW


# Phase 3: Helper functions for herd management (keeps herded_count in sync)

func try_begin_raid_capture(leader: Node2D, stole_goal: String, victim_brain: Variant) -> bool:
	## Release prize from victim clan and attach to raid leader. Returns false if cap blocks or not a prize type.
	var tp: String = str(npc_type)
	if tp != "woman" and tp != "sheep" and tp != "goat":
		return false
	if leader == null or not is_instance_valid(leader):
		return false
	var victim_clan: String = str(clan_name) if clan_name != null else ""
	if victim_clan.strip_edges() == "":
		return false
	var attacker_clan: String = ""
	if leader.has_method("get_clan_name"):
		attacker_clan = str(leader.get_clan_name())
	elif leader.get("clan_name") != null:
		attacker_clan = str(leader.get("clan_name"))
	if attacker_clan == "" or attacker_clan == victim_clan:
		return false
	if has_meta("raid_capture_taken") and bool(get_meta("raid_capture_taken")):
		return false
	if HerdManager and not HerdManager.can_add_herd_animal(leader, self):
		print("RAID_CAPTURE_FAIL reason=herd_cap prize=%s" % npc_name)
		return false
	var repro := get_node_or_null("ReproductionComponent")
	if repro == null:
		repro = get("reproduction_component")
	if repro and repro.has_method("cancel_pregnancy") and repro.get("is_pregnant"):
		repro.cancel_pregnancy("raid_capture")
	if OccupationSystem and OccupationSystem.has_ref(self):
		OccupationSystem.unassign(self, "raid_capture")
	workplace_building = null
	set_clan_name("", "raid_capture")
	if has_meta("clan_name"):
		remove_meta("clan_name")
	if has_meta("land_claim_clan_name"):
		remove_meta("land_claim_clan_name")
	follow_is_ordered = true
	leader.set_meta("raid_capture_attach", true)
	_start_herd(leader)
	if not is_herded or herder != leader:
		print("RAID_CAPTURE_FAIL reason=herd_attach prize=%s" % npc_name)
		return false
	set_meta("raid_capture_taken", true)
	if DebugConfig and bool(DebugConfig.get("enable_raid_capture_proof")):
		set_meta("raid_capture_proof_durable", true)
	var prize_name: String = str(npc_name)
	print("RAID_CAPTURE victim=%s prize=%s type=%s" % [victim_clan, prize_name, tp])
	var cap_line := "RAID_CAPTURE victim=%s prize=%s type=%s" % [victim_clan, prize_name, tp]
	var main_cap = get_tree().get_first_node_in_group("main") if get_tree() else null
	if main_cap and main_cap.has_method("register_raid_capture_proof_line"):
		main_cap.register_raid_capture_proof_line(cap_line)
	if victim_brain != null and victim_brain.has_method("record_raid_wrong"):
		victim_brain.record_raid_wrong(attacker_clan, "stole", {"stole_goal": stole_goal})
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.is_enabled() and pi.has_method("raid_capture"):
		pi.raid_capture(attacker_clan, victim_clan, prize_name, tp)
	return true


func _start_herd(new_herder: Node2D) -> void:
	"""Start being herded by a new herder. HerdableComponent owns woman/sheep/goat herd state."""
	if new_herder and new_herder.has_meta("hunt_joined") and bool(new_herder.get_meta("hunt_joined")):
		return
	var hc = get_herdable()
	if hc:
		hc.attach(new_herder)
		return
	# Fallback: rare path without HerdableComponent
	if is_herded and herder == new_herder:
		return
	var old_count: int = 0
	if is_herded and herder and is_instance_valid(herder) and herder != new_herder:
		if "herded_count" in herder:
			old_count = herder.herded_count
			herder.herded_count = max(0, herder.herded_count - 1)
			var pi = get_node_or_null("/root/PlaytestInstrumentor")
			if pi and pi.is_enabled():
				var hname: String = str(herder.get("npc_name")) if herder.get("npc_name") != null else (str(herder.name) if herder else "?")
				pi.herd_count_change(hname, old_count, herder.herded_count, "switch_away")
	is_herded = true
	herder = new_herder
	herd_mentality_active = true
	refresh_migration()
	if HerdManager:
		HerdManager.register_follower(new_herder, self)
	if new_herder and is_instance_valid(new_herder) and "herded_count" in new_herder:
		old_count = new_herder.herded_count
		new_herder.herded_count += 1
		var pi2 = get_node_or_null("/root/PlaytestInstrumentor")
		if pi2 and pi2.is_enabled():
			var hname2: String = str(new_herder.get("npc_name")) if new_herder.get("npc_name") != null else (str(new_herder.name) if new_herder else "?")
			pi2.herd_count_change(hname2, old_count, new_herder.herded_count, "attach")
		if not new_herder.is_in_group("player"):
			var herder_type: String = new_herder.get("npc_type") as String if new_herder.get("npc_type") != null else ""
			if herder_type == "caveman" or herder_type == "clansman":
				# Never force-enter herd_wildnpc if ordered to follow player or in ATTACK/GUARD
				var blocked: bool = new_herder.get("follow_is_ordered") as bool if new_herder.get("follow_is_ordered") != null else false
				if not blocked and new_herder.has_meta("raid_joined") and bool(new_herder.get_meta("raid_joined")):
					blocked = true
					var lg: String = str(new_herder.get("npc_name")) if new_herder.get("npc_name") != null else str(new_herder.name)
					print("RAID_LEADER_GUARD leader=%s" % lg)
				if not blocked:
					var ctx_nb: Dictionary = new_herder.get("command_context") if new_herder.get("command_context") != null else {}
					var mode_nb: String = ctx_nb.get("mode", "FOLLOW") as String
					if mode_nb != "FOLLOW":
						blocked = true
				if not blocked:
					var herder_fsm = new_herder.get_node_or_null("FSM")
					if herder_fsm and herder_fsm.has_method("change_state"):
						herder_fsm.change_state("herd_wildnpc")

func _clear_herd(reason: String = "") -> void:
	"""Stop being herded. HerdableComponent or manual for clansmen ordered follow."""
	# Must bail before detach/print: herd_state (and others) may call every frame after break
	# while FSM is still "herd"; HerdableComponent.detach() no-ops but we must not spam roam init + log.
	if not is_herded:
		return
	var was_ordered: bool = follow_is_ordered
	var hc = get_herdable()
	if hc:
		hc.detach()
	else:
		if herder and is_instance_valid(herder):
			if HerdManager:
				HerdManager.unregister_follower(herder, self)
			if "herded_count" in herder:
				var old_c: int = herder.herded_count
				herder.herded_count = max(0, herder.herded_count - 1)
				var pi = get_node_or_null("/root/PlaytestInstrumentor")
				if pi and pi.is_enabled():
					var hname: String = str(herder.get("npc_name")) if herder.get("npc_name") != null else (str(herder.name) if herder else "?")
					pi.herd_count_change(hname, old_c, herder.herded_count, "clear_herd")
		is_herded = false
		herder = null
		follow_is_ordered = false
		herd_mentality_active = false
	if clan_name == "" and ChunkUtils:
		_init_chunk_roaming()
	refresh_migration()
	if was_ordered:
		var phi := get_node_or_null("/root/PartyHuntInstrument")
		if phi and phi.has_method("on_follow_cleared"):
			phi.on_follow_cleared(self, reason if reason != "" else "clear_herd")
	print("🏠 %s: Herd cleared (no longer following)" % npc_name)


func become_wild() -> void:
	"""Clan → wild transition. Clears clan/claim, resets defend/worker, reinitializes chunk roaming."""
	var repro := get_node_or_null("ReproductionComponent")
	if repro == null:
		repro = get("reproduction_component")
	if repro and repro.has_method("cancel_pregnancy") and repro.get("is_pregnant"):
		repro.cancel_pregnancy("went_wild")
	set_clan_name("", "become_wild")
	# An empty set normally keeps the saved clan so a glitch can recover it.
	# Going wild is the real clear: the next read must not put the clan back.
	if has_meta("clan_name"):
		remove_meta("clan_name")
	if has_meta("land_claim_clan_name"):
		remove_meta("land_claim_clan_name")
	clan_name = ""
	_cached_land_claim = null
	_cached_land_claim_clan = ""
	defend_target = null
	assigned_to_search = false
	search_home_claim = null
	workplace_building = null
	if get_herdable():
		_clear_herd()
	else:
		is_herded = false
		herder = null
		follow_is_ordered = false
		herd_mentality_active = false

	_init_chunk_roaming()
	if ChunkUtils:
		roam_radius = ChunkUtils.ROAM_RADIUS  # Overwrite any claim-based radius

	var fsm_node = get_node_or_null("FSM")
	if fsm_node and fsm_node.has_method("change_state"):
		fsm_node.change_state("wander")
	elif fsm_node and fsm_node.has_method("_evaluate_states"):
		fsm_node.evaluation_timer = 0.0
		fsm_node._evaluate_states()
	refresh_migration()


# State memory with validation: get/set/validate so states can resume after interruption
func get_state_memory(state_name: String) -> Dictionary:
	return state_memory.get(state_name, {})

func set_state_memory(state_name: String, data: Dictionary) -> void:
	state_memory[state_name] = data

func validate_state_memory_target(state_name: String) -> bool:
	var mem: Dictionary = get_state_memory(state_name)
	var target = mem.get("target", null)
	return target != null and is_instance_valid(target)

var herd_mentality_active: bool = false  # True when following (herd mentality)
var last_leader_switch_time: float = 0.0  # Time when last switched leaders (cooldown to prevent constant switching)
var leader_switch_cooldown: float = 8.0  # Seconds before can switch again (prevents frequent switching) - increased from 4.0 to 8.0 for more loyalty
var workplace_building: Node2D = null  # OccupationSystem: building this NPC is assigned to (women + animals)
var spawn_time: float = 0.0  # Time when NPC was spawned (for build cooldown)
var build_cooldown_after_spawn: float = 30.0  # Seconds after spawn before cavemen can place land claims
var spawn_position: Vector2 = Vector2.ZERO  # Initial spawn position (for boundary checking)

# Chunk-bound roaming (wild NPCs) — replaces spawn anchoring
var home_chunk: Vector2i = Vector2i.ZERO
var chunk_center: Vector2 = Vector2.ZERO
var roam_radius: float = 0.0
var time_in_current_chunk: float = 0.0

# Wild NPC classification (from NPCConfig.get_wild_profile; migratory spawn sets migration_* before _apply_wild_profile)
var wild_profile_applied: bool = false
var wild_movement: int = 0
var wild_role: int = 0
var is_herdable_type: bool = false
var is_defensive: bool = false
## -1 = entered from west, +1 = from east; 0 = not configured (no migratory despawn).
var migration_entry_side: int = 0
var migration_exit_x: float = 0.0
var migration_active: bool = false

## Deer prey: builds toward flee when humans register in vision (see NPCConfig.deer_fright_*).
var deer_fright_meter: float = 0.0
var territorial_anchor: Vector2 = Vector2.ZERO
var territorial_radius: float = 0.0

# Caveman aggression tracking — single meter drives combat + agro_state; is_agro is derived
var agro_meter: float = 0.0  # Agro meter (0.0 to 100.0) — combat, hostile indicator, agro_state
var rout_meter: float = 0.0  # Legacy; flight uses morale_bar
var morale_bar: float = 50.0
var is_agro: bool:
	get:
		return agro_meter > 0.0001
var agro_target: Node2D = null  # Target to attack when agro
var combat_target: Node2D = null  # NPCBase or player when defending vs intruders (resolve from combat_target_id at edge)
var combat_target_id: int = -1  # Step 3: logic uses ID; resolve to Node at edge only
var combat_locked: bool = false  # True during windup/recovery (prevents FSM state switching)
var fight_over_latched: bool = false
var fight_over_latched_until: float = 0.0
var fight_over_emit_count: int = 0
const FIGHT_OVER_LATCH_SEC: float = 2.5
# Follow / Guard / Attack — persistent per clansman (ordered follow uses command_context.mode)
enum FollowMode { FOLLOW = 0, GUARD = 1, ATTACK = 2, HIDE = 3, STALK = 4, ARC = 5, AMBUSH = 6 }
var follow_mode: int = FollowMode.FOLLOW

# Step 4: CommandContext (commander_id, mode FOLLOW|GUARD|ATTACK, is_hostile, issued_at_time)
var command_context: Dictionary = {}  # Empty or { commander_id, mode, is_hostile, issued_at_time }
var defend_target: Node2D = null  # Land claim to defend (Step 7); when set, NPC holds border
var assigned_to_search: bool = false  # Step 11: player-assigned SEARCHING role

# Step 3: Resolve combat_target from combat_target_id; invalid target → agro 69, clear intent.
func is_fight_over_latched() -> bool:
	if not fight_over_latched:
		return false
	var now_s: float = Time.get_ticks_msec() / 1000.0
	if now_s >= fight_over_latched_until:
		clear_fight_over_latch()
		return false
	return true


func clear_fight_over_latch() -> void:
	fight_over_latched = false
	fight_over_latched_until = 0.0
	set("fight_over_latched", false)


func _silent_clear_combat_slots() -> void:
	combat_locked = false
	set("combat_locked", false)
	combat_target_id = -1
	set("combat_target_id", -1)
	combat_target = null
	set("combat_target", null)
	agro_target = null
	set("agro_target", null)
	var comp: Node = get_node_or_null("CombatComponent")
	if comp and comp.has_method("clear_target"):
		comp.clear_target()


func resolve_combat_target() -> Node2D:
	if combat_target != null and is_instance_valid(combat_target) and FightOverScript.is_living_attack_target(combat_target):
		if combat_target_id < 0 and EntityRegistry:
			combat_target_id = EntityRegistry.get_id(combat_target)
			set("combat_target_id", combat_target_id)
		return combat_target
	if combat_target_id < 0:
		combat_target = null
		return null
	var n: Node = EntityRegistry.get_entity_node(combat_target_id) if EntityRegistry else null
	if not n or not is_instance_valid(n) or not FightOverScript.is_living_attack_target(n):
		end_fight_target_dead(n if n and is_instance_valid(n) else combat_target)
		return null
	combat_target = n as Node2D
	return combat_target

func leave_combat_lost_target() -> void:
	const PlayerPartyHunt = preload("res://scripts/systems/player_party_hunt.gd")
	if PlayerPartyHunt.should_keep_fighting(self):
		return
	_silent_clear_combat_slots()
	if not is_fight_over_latched():
		fight_over_latched = true
		fight_over_latched_until = Time.get_ticks_msec() / 1000.0 + 0.8
		set("fight_over_latched", true)
	if fsm and fsm.has_method("force_evaluation"):
		if "evaluation_timer" in fsm:
			fsm.evaluation_timer = 0.0
		fsm.force_evaluation()

func end_fight_target_dead(corpse: Node = null) -> void:
	if is_fight_over_latched():
		_silent_clear_combat_slots()
		return
	fight_over_latched = true
	fight_over_latched_until = Time.get_ticks_msec() / 1000.0 + FIGHT_OVER_LATCH_SEC
	set("fight_over_latched", true)
	fight_over_emit_count += 1
	combat_locked = false
	set("combat_locked", false)
	var comp: Node = get_node_or_null("CombatComponent")
	if comp:
		if comp.has_method("cancel_ready"):
			comp.cancel_ready()
		if "state" in comp:
			comp.state = 0
		if comp.has_method("clear_target"):
			comp.clear_target()
	combat_target_id = -1
	set("combat_target_id", -1)
	combat_target = null
	set("combat_target", null)
	agro_target = null
	set("agro_target", null)
	reset_agro_after_combat()
	var pi: Node = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("is_enabled") and pi.is_enabled():
		var nstr: String = str(npc_name) if npc_name != null else "unknown"
		var cstr: String = "unknown"
		if corpse and is_instance_valid(corpse) and corpse.get("npc_name") != null:
			cstr = str(corpse.get("npc_name"))
		var fsm_name: String = ""
		if fsm and fsm.has_method("get_current_state_name"):
			fsm_name = str(fsm.get_current_state_name())
		if pi.has_method("fight_over"):
			var extras: Dictionary = {}
			if pi.has_method("morale_of"):
				extras = pi.morale_of(self)
			extras["next_fsm"] = fsm_name
			extras["latched"] = true
			pi.fight_over(nstr, cstr, "target_dead", agro_meter, fsm_name, extras)
	if fsm and fsm.has_method("force_evaluation"):
		if "evaluation_timer" in fsm:
			fsm.evaluation_timer = 0.0
		fsm.force_evaluation()
	elif fsm and fsm.has_method("_evaluate_states"):
		if "evaluation_timer" in fsm:
			fsm.evaluation_timer = 0.0
		fsm._evaluate_states()


func reset_agro_after_combat() -> void:
	"""Leaving a fight drops agro. Stance re-acquires only if a living enemy is still in reach."""
	var v: float = 0.0
	set("agro_meter", v)
	agro_meter = v
	if v <= 0.0001:
		agro_target = null
		set("agro_target", null)


func _apply_sensor_budget() -> void:
	if npc_type == "baby":
		collision_layer = 0
		collision_mask = 0
	var pa: Node = get_node_or_null("DetectionArea")
	if pa is PerceptionArea:
		_apply_fighter_perception_off(pa)
		if npc_type == "baby":
			(pa as PerceptionArea).monitoring = false
			pa.monitorable = false
			pa.set_process(false)
	var hi: Node = get_node_or_null("HerdInfluenceArea")
	if hi and hi is Area2D:
		var herd_on := npc_type == "woman" or npc_type == "sheep" or npc_type == "goat"
		(hi as Area2D).monitoring = herd_on
		(hi as Area2D).monitorable = false
		hi.set_physics_process(herd_on)


func _apply_fighter_perception_off(pa: Node) -> void:
	if pa == null or not (pa is PerceptionArea):
		return
	if npc_type == "caveman" or npc_type == "clansman" or npc_type == "baby":
		(pa as PerceptionArea).monitoring = false
		pa.monitorable = false
		pa.set_process(false)


func _tick_rout_meter(delta: float) -> void:
	if rout_meter <= 0.0:
		return
	var decay: float = 8.0
	if BalanceConfig:
		decay = float(BalanceConfig.rout_decay_per_sec)
	rout_meter = maxf(0.0, rout_meter - decay * delta)
	set("rout_meter", rout_meter)


func apply_village_alarm() -> void:
	## One reaction to the claim's answer. Same intruder does not change state again.
	if npc_type != "caveman" and npc_type != "clansman":
		return
	_enforce_village_call_band()
	var claim: Node = get_my_land_claim()
	var intruder: Node2D = null
	var gate_reason: String = "none"
	if claim != null and is_instance_valid(claim) and claim.has_method("village_gate"):
		var gate: Dictionary = claim.village_gate(self)
		gate_reason = str(gate.get("reason", "none"))
		var raw: Variant = gate.get("target")
		if raw is Node2D and is_instance_valid(raw):
			intruder = raw as Node2D
	elif claim != null and is_instance_valid(claim) and claim.has_method("village_target"):
		var raw_only: Variant = claim.village_target(self)
		if raw_only is Node2D and is_instance_valid(raw_only):
			intruder = raw_only as Node2D
			gate_reason = "call"
	var alarm_up: bool = intruder != null
	if not alarm_up and claim != null and is_instance_valid(claim) and claim.has_method("has_village_intruder"):
		alarm_up = bool(claim.has_village_intruder())
	if alarm_up:
		_log_village_gate(gate_reason, intruder)
	if intruder != null:
		var iid: int = intruder.get_instance_id()
		var current: Node2D = resolve_combat_target()
		set_meta("village_defense", iid)
		if current == intruder:
			return
		assign_combat_target_node(intruder)
		if int(get_meta("village_logged_id", 0)) != iid:
			set_meta("village_logged_id", iid)
			print("NPC_VILLAGE name=%s target=%s gate=%s dist_claim=%.0f dist_man=%.0f in=%s state=%s" % [
				npc_name, str(intruder.get("npc_name")), gate_reason,
				_village_dist_to_own_claim(), global_position.distance_to(intruder.global_position),
				"yes" if _village_body_in_own_claim(intruder) else "no",
				str(fsm.get_current_state_name()) if fsm and fsm.has_method("get_current_state_name") else ""
			])
		var st_name: String = str(fsm.get_current_state_name()) if fsm and fsm.has_method("get_current_state_name") else ""
		if st_name != "combat" and fsm and fsm.has_method("change_state"):
			fsm.change_state("combat")
		return
	if not has_meta("village_defense"):
		return
	_stand_down_village()


func _stand_down_village() -> void:
	var st_name: String = str(fsm.get_current_state_name()) if fsm and fsm.has_method("get_current_state_name") else ""
	var target: Node2D = _marked_village_man()
	if target == null:
		var raw_target: Variant = combat_target
		if raw_target is Node2D and is_instance_valid(raw_target) and FightOverScript.is_living_attack_target(raw_target):
			target = raw_target as Node2D
	# He is still inside the land claim. A man who has left it is not kept.
	if target != null and _village_body_in_own_claim(target):
		var hand_dist: float = global_position.distance_to(target.global_position)
		print("NPC_VILLAGE_HANDOFF name=%s target=%s dist_man=%.0f dist_claim=%.0f target_in=%s state=%s" % [
			npc_name, str(target.get("npc_name")), hand_dist, _village_dist_to_own_claim(),
			"yes" if _village_body_in_own_claim(target) else "no", st_name
		])
		_enforce_village_call_band()
		return
	_silent_clear_combat_slots()
	reset_agro_after_combat()
	if fsm and fsm.has_method("_get_state"):
		var combat_st: Node = fsm._get_state("combat")
		if combat_st:
			combat_st.set("combat_target", null)
	remove_meta("village_defense")
	var clear_why: String = "dead" if target == null else "left"
	var clear_name: String = str(target.get("npc_name")) if target != null else "-"
	var clear_dist: float = global_position.distance_to(target.global_position) if target != null else -1.0
	print("NPC_VILLAGE_CLEAR name=%s why=%s target=%s dist_man=%.0f state=%s" % [npc_name, clear_why, clear_name, clear_dist, st_name])
	if st_name == "combat" and fsm and fsm.has_method("change_state"):
		var defend_st: Node = fsm._get_state("defend") if fsm.has_method("_get_state") else null
		if defend_st and defend_st.has_method("can_enter") and defend_st.can_enter():
			fsm.change_state("defend")
		else:
			fsm.change_state("wander")


func _marked_village_man() -> Node2D:
	if not has_meta("village_defense"):
		return null
	var marked: Variant = instance_from_id(int(get_meta("village_defense")))
	if marked == null or not is_instance_valid(marked) or not (marked is Node2D):
		return null
	if not FightOverScript.is_living_attack_target(marked):
		return null
	return marked as Node2D


func _enforce_village_call_band() -> void:
	if not has_meta("village_defense"):
		return
	var claim: Node = get_my_land_claim()
	if claim == null or not is_instance_valid(claim) or not (claim is Node2D):
		return
	var rad: float = float(claim.get("radius")) if claim.get("radius") != null else 400.0
	var dist_claim: float = (claim as Node2D).global_position.distance_to(global_position)
	if dist_claim <= rad * 2.0:
		return
	var target: Node2D = _marked_village_man()
	var tname: String = str(target.get("npc_name")) if target != null else "-"
	_silent_clear_combat_slots()
	reset_agro_after_combat()
	if fsm and fsm.has_method("_get_state"):
		var combat_st: Node = fsm._get_state("combat")
		if combat_st:
			combat_st.set("combat_target", null)
	remove_meta("village_defense")
	if steering_agent and steering_agent.has_method("set_target_position"):
		steering_agent.set_target_position((claim as Node2D).global_position)
	var st_name: String = str(fsm.get_current_state_name()) if fsm and fsm.has_method("get_current_state_name") else ""
	if st_name == "combat" and fsm and fsm.has_method("change_state"):
		fsm.change_state("wander")
	if not has_meta("village_home_logged"):
		set_meta("village_home_logged", true)
		print("NPC_VILLAGE_HOME name=%s target=%s dist_claim=%.0f state=%s" % [
			npc_name, tname, dist_claim, st_name
		])


func _eating_in_place() -> bool:
	if fsm == null or not fsm.has_method("get_current_state_name"):
		return false
	if str(fsm.get_current_state_name()) != "eat":
		return false
	if not fsm.has_method("_get_state"):
		return false
	var eat_st: Node = fsm._get_state("eat")
	if eat_st == null:
		return false
	return eat_st.get("food_target") == null


func _village_dist_to_own_claim() -> float:
	var claim: Node = get_my_land_claim()
	if claim == null or not is_instance_valid(claim) or not (claim is Node2D):
		return -1.0
	return global_position.distance_to((claim as Node2D).global_position)


func _village_body_in_own_claim(body: Node2D) -> bool:
	var claim: Node = get_my_land_claim()
	if claim == null or not is_instance_valid(claim) or not (claim is Node2D) or body == null:
		return false
	var rad: float = float(claim.get("radius")) if claim.get("radius") != null else 400.0
	return (claim as Node2D).global_position.distance_to(body.global_position) <= rad


func _log_village_gate(reason: String, intruder: Node2D) -> void:
	var tid: int = intruder.get_instance_id() if intruder != null and is_instance_valid(intruder) else 0
	var folded: String = "on" if reason == "call" or reason == "keep" else reason
	var sig: String = "%s|%d" % [folded, tid]
	if str(get_meta("village_gate_sig", "")) == sig:
		return
	set_meta("village_gate_sig", sig)
	var tname: String = str(intruder.get("npc_name")) if intruder != null else "-"
	var st_name: String = str(fsm.get_current_state_name()) if fsm and fsm.has_method("get_current_state_name") else ""
	print("NPC_VILLAGE_GATE name=%s reason=%s target=%s dist_claim=%.0f state=%s" % [
		npc_name, reason, tname, _village_dist_to_own_claim(), st_name
	])


func try_rout_flee() -> void:
	if npc_type != "caveman" and npc_type != "clansman":
		return
	if not fsm or not fsm.has_method("change_state"):
		return
	if fsm.get("current_state_name") == "flee_combat":
		return
	if fsm.has_method("_get_state"):
		var home_st: Node = fsm._get_state("flee_combat")
		if home_st and home_st.has_method("village_holds") and bool(home_st.village_holds()):
			return
	if has_meta("last_flee_combat_time"):
		var lf: float = float(get_meta("last_flee_combat_time", 0.0))
		var cd: float = 3.0
		if NPCConfig and NPCConfig.get("flee_combat_cooldown") != null:
			cd = float(NPCConfig.flee_combat_cooldown)
		if Time.get_ticks_msec() / 1000.0 - lf < cd:
			return
	fsm.change_state("flee_combat")
	show_rout_flash()
	const MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
	MoraleBarScript.apply_ally_entered_flight(self)


func equip_work_weapon_spear() -> void:
	if npc_type != "caveman" and npc_type != "clansman":
		return
	if hotbar:
		var held: Dictionary = hotbar.get_slot(0)
		var held_type: ResourceData.ResourceType = held.get("type", ResourceData.ResourceType.NONE) as ResourceData.ResourceType if not held.is_empty() else ResourceData.ResourceType.NONE
		if held_type == ResourceData.ResourceType.STONE:
			return
		if held.is_empty() or held_type != ResourceData.ResourceType.SPEAR:
			hotbar.set_slot(0, {"type": ResourceData.ResourceType.SPEAR, "count": 3, "quality": 0})
	var weapon_comp: Node = get_node_or_null("WeaponComponent")
	if weapon_comp and weapon_comp.has_method("equip_weapon"):
		weapon_comp.equip_weapon(ResourceData.ResourceType.SPEAR)


func equip_work_weapon_club() -> void:
	if npc_type != "caveman" and npc_type != "clansman":
		return
	if hotbar:
		hotbar.set_slot(0, {"type": ResourceData.ResourceType.WOOD, "count": 1, "quality": 0})
	var weapon_comp: Node = get_node_or_null("WeaponComponent")
	if weapon_comp and weapon_comp.has_method("equip_weapon"):
		weapon_comp.equip_weapon(ResourceData.ResourceType.WOOD)


func assign_combat_target_node(target: Node2D) -> void:
	if not target or not is_instance_valid(target):
		_invalidate_combat_target()
		return
	if not FightOverScript.is_living_attack_target(target):
		end_fight_target_dead(target)
		return
	clear_fight_over_latch()
	var tid: int = EntityRegistry.get_id(target) if EntityRegistry else -1
	set("combat_target_id", tid)
	set("combat_target", target)
	combat_target_id = tid
	combat_target = target

## Skip proximity/AOA/intrusion pumps while already fighting or fleeing — decay handles exit.
func _skip_agro_meter_pumps() -> bool:
	if is_fight_over_latched():
		return true
	if not fsm or not fsm.has_method("get_current_state_name"):
		return false
	var st: String = str(fsm.get_current_state_name())
	if st == "combat" or st == "flee_combat":
		return true
	var ctx: Dictionary = get("command_context") if get("command_context") != null else {}
	if bool(get("follow_is_ordered")) and str(ctx.get("mode", "FOLLOW")) == "FOLLOW":
		return true
	return false

func _invalidate_combat_target() -> void:
	end_fight_target_dead(null)

# Single source of truth for "work (tasks/jobs) should be aborted" - defending, combat, or ordered follow
func should_abort_work() -> bool:
	# Hunt corpse job site workers must finish butcher → deposit trip even if formerly ordered.
	if has_meta(CorpseJobs.WORKER_META):
		return false
	if has_meta("hunt_loot"):
		return false
	if has_meta("hunt_butchering") and get_meta("hunt_butchering") == true:
		return false
	if defend_target != null and is_instance_valid(defend_target):
		return true
	if FightOverScript.is_living_attack_target(combat_target):
		return true
	if follow_is_ordered == true:
		return true
	# Raid/hunt followers (and led cavefolk): mirrors gather exclusion — don't run claim jobs while herded by a leader.
	if npc_type == "caveman" or npc_type == "clansman":
		return is_herded
	return false
var search_home_claim: Node = null  # Land claim to return to when searching (ant-style loop)
var lost_wildnpc: Node2D = null  # The wild NPC that was lost (to try to get back)
var is_hostile: bool = false  # True when agro level is high enough for hostile mode

# Visual
var _sprite_base_position := Vector2.ZERO
var _walk_timer := 0.0
var _last_facing := Vector2(0, 1)  # For directional sprites when idle (S = down)
var _overlay_sync_inited: bool = false
var _overlay_sync_flip: bool = false
var _overlay_sync_facing: Vector2 = Vector2.ZERO
var _overlay_sync_overlay_state: int = -1
var _overlay_sync_throw: bool = false

func _weapon_overlay_needs_sync(moving: bool) -> bool:
	if moving:
		return true
	if not _overlay_sync_inited:
		return true
	var spr: Sprite2D = get_node_or_null("Sprite") as Sprite2D
	var flip_now: bool = spr.flip_h if spr else false
	var ost: int = int(get_meta("weapon_overlay_state", 0))
	var throw_now: bool = bool(get_meta("throw_stance", false))
	if flip_now != _overlay_sync_flip:
		return true
	if ost != _overlay_sync_overlay_state:
		return true
	if throw_now != _overlay_sync_throw:
		return true
	if _overlay_sync_facing.distance_squared_to(_last_facing) > 0.0004:
		return true
	return false

func _remember_weapon_overlay_sync() -> void:
	_overlay_sync_inited = true
	var spr: Sprite2D = get_node_or_null("Sprite") as Sprite2D
	_overlay_sync_flip = spr.flip_h if spr else false
	_overlay_sync_facing = _last_facing
	_overlay_sync_overlay_state = int(get_meta("weapon_overlay_state", 0))
	_overlay_sync_throw = bool(get_meta("throw_stance", false))
var is_walking_animation: bool = false  # True while showing walk spritesheet (so weapon/combat don't overwrite)
var progress_display: Node2D = null  # Progress circle for eating/harvesting
var follow_line: Line2D = null  # Line showing connection to herder
var _leader_lines_container: Node2D = null
var _leader_line_pool: Array[Line2D] = []
var _decision_accum: float = 0.0
var _inside_claim_cached: Dictionary = {}
var hostile_indicator: Label = null  # "!!!" indicator for hostile mode
var rout_indicator: Label = null  # Yellow flash while routing / flee_combat
var _raid_form_spear: Sprite2D = null
var _raid_form_signal_on: bool = false

func _ready() -> void:
	if EntityRegistry:
		EntityRegistry.register(self)
	if HostileEntityIndex:
		HostileEntityIndex.register(self)
	# CRITICAL: Recover clan_name from meta if direct property is empty
	# This ensures meta properties persist across node recreation or state transitions
	if clan_name == "" and has_meta("clan_name"):
		var meta_clan = get_meta("clan_name", "")
		if meta_clan != "":
			clan_name = meta_clan
			print("🔵 NPC_READY: %s recovered clan_name from meta: '%s'" % [npc_name, meta_clan])
	# Also check backup meta
	if clan_name == "" and has_meta("land_claim_clan_name"):
		var meta_backup = get_meta("land_claim_clan_name", "")
		if meta_backup != "":
			clan_name = meta_backup
			set_meta("clan_name", meta_backup)  # Sync regular meta too
			# Removed verbose NPC_READY backup recovery log
	
	add_to_group("npcs")
	
	# Configure collision so NPCs can pass through each other, buildings, and resources
	# NPCs can walk through everything - separation behavior will prevent stopping on top of objects
	collision_layer = 2  # NPCs are on layer 2 (for detection by other systems if needed)
	collision_mask = 0  # Don't collide with anything - NPCs can walk through everything
	
	# Get component references
	steering_agent = get_node_or_null("SteeringAgent")
	stats_component = get_node_or_null("Stats")
	reproduction_component = get_node_or_null("ReproductionComponent")
	baby_growth_component = get_node_or_null("BabyGrowthComponent")
	fsm = get_node_or_null("FSM")
	sprite = get_node_or_null("Sprite")
	
	ensure_role("_ready")
	
	_sprite_base_position = sprite.position if sprite else Vector2.ZERO
	
	# Make sure sprite is visible
	if sprite:
		sprite.visible = true
	
	# Create progress display for eating/harvesting
	_create_progress_display()
	
	# Create follow line for showing connection to herder
	_create_follow_line()
	
	# Create hostile indicator for agro mode
	_create_hostile_indicator()
	_create_rout_indicator()
	
	# Initialize components
	if stats_component:
		stats_component.initialize(self)
		if npc_type == "deer" and NPCConfig:
			var mult: float = NPCConfig.speed_agility_multiplier
			stats_component.agility = NPCConfig.deer_base_speed / mult
			if stats_component.base_stats.has("agility"):
				stats_component.base_stats["agility"] = stats_component.agility
	if reproduction_component:
		reproduction_component.initialize(self)
	if baby_growth_component:
		baby_growth_component.initialize(self)
	_apply_sensor_budget()
	
	if steering_agent and steering_agent.has_method("initialize"):
		steering_agent.initialize(self)
	elif steering_agent:
		push_warning("NPCBase: SteeringAgent missing initialize() — check scene script on %s" % name)
	if fsm and fsm.has_method("initialize"):
		fsm.initialize(self)
	elif fsm:
		push_warning("NPCBase: FSM missing initialize() — check scene script on %s" % name)
	_init_gameplay_rng()
	_roll_bravery_if_needed()
	
	# Task System - Step 17: Add TaskRunner component if it doesn't exist
	if not task_runner:
		task_runner = get_node_or_null("TaskRunner")
		if not task_runner:
			# Create TaskRunner component programmatically
			var task_runner_script = load("res://scripts/ai/task_runner.gd")
			if task_runner_script:
				var new_task_runner = Node.new()
				new_task_runner.set_script(task_runner_script)
				new_task_runner.name = "TaskRunner"
				add_child(new_task_runner)
				task_runner = new_task_runner
				var dc := get_node_or_null("/root/DebugConfig")
				if dc != null and bool(dc.get("enable_verbose_npc_logging")):
					print("Task System: Created TaskRunner component for %s" % npc_name)
	
	UnifiedLogger.log_npc("NPC initialized at %s (sprite: %s)" % [global_position, "found" if sprite else "missing"], {
		"npc": npc_name,
		"pos": "%.1f,%.1f" % [global_position.x, global_position.y],
		"sprite": "found" if sprite else "missing"
	}, UnifiedLogger.Level.INFO)
	
	# Record spawn time for build cooldown (cavemen must wait 30 seconds before placing land claims)
	spawn_time = Time.get_ticks_msec() / 1000.0
	
	# Record spawn position for boundary checking (wild NPCs should stay within reasonable distance)
	if spawn_position == Vector2.ZERO:
		spawn_position = global_position

	# Initialize chunk-bound roaming for wild NPCs
	if is_wild() and ChunkUtils:
		_init_chunk_roaming()
	call_deferred("_deferred_apply_wild_profile_if_needed")

	# Setup quality tier based on age (stats)
	_update_quality_tier()
	# Layered mannequins: skin from polygenic genome (PlaceholderCardService / BirthEngine).
	if uses_placeholder_cards():
		pass
	elif npc_type != "sheep" and npc_type != "goat" and npc_type != "deer":
		skin_tone = ["Dark", "Medium", "Light"][npc_randi_range(0, 2)]
		_update_visual_tier()
	elif sprite and has_meta("sheep_goat_tint"):
		sprite.modulate = get_meta("sheep_goat_tint")
	
	# Initialize wants (hunger, etc.)
	_initialize_wants()
	
	# Initialize inventory based on NPC type
	_initialize_inventory()

	if uses_placeholder_cards():
		call_deferred("_apply_placeholder_card_deferred")

	# Women use womanwalk.png (frame 0 = idle); set once ready
	if npc_type == "woman" and sprite and not uses_placeholder_cards():
		call_deferred("_apply_woman_idle_once")
	# Goats use goatwalk.png (frame 0 = idle); set once ready
	if npc_type == "goat" and sprite:
		call_deferred("_apply_goat_idle_once")
	# Deer: use placeholder texture if not set by spawner
	if npc_type == "deer" and sprite:
		var dtex: Texture2D = AssetRegistry.get_deer_sprite()
		if dtex:
			sprite.texture = dtex
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.visible = true
			if has_method("apply_sprite_offset_for_texture"):
				apply_sprite_offset_for_texture()
	# Cavemen/clansmen use directional SpriteForge sheets; apply once ready
	if (npc_type == "caveman" or npc_type == "clansman") and sprite and not uses_placeholder_cards():
		call_deferred("_apply_caveman_idle_once")

func _exit_tree() -> void:
	if HostileEntityIndex:
		HostileEntityIndex.unregister(self)
	if EntityRegistry:
		EntityRegistry.unregister(self)
	if task_runner and task_runner.has_method("has_job") and task_runner.has_job():
		if task_runner.has_method("cancel_current_job"):
			task_runner.cancel_current_job("exited_tree")
		if OS.is_debug_build():
			push_warning("NPC %s exited tree with an active job — cancelled for cleanup" % str(npc_name))
	if OccupationSystem:
		var occ_state = OccupationSystem.get_ref_state(self)
		if OS.is_debug_build() and occ_state != OccupationSystem.OccupationState.NONE:
			push_warning("NPC %s exited tree with occupation state %s — unassigning" % [str(npc_name), str(occ_state)])
		OccupationSystem.unassign(self, "exited_tree")


func _tick_spear_pickup(delta: float) -> void:
	if npc_type != "caveman" and npc_type != "clansman":
		return
	if is_in_group("player"):
		return
	var spear_state: String = ""
	if fsm and fsm.has_method("get_current_state_name"):
		spear_state = str(fsm.get_current_state_name())
	const ThrownPickup = preload("res://scripts/combat/thrown_projectile.gd")
	if not ThrownPickup.has_ground_spear():
		return
	if not ThrownPickup.spear_pickup_allowed(spear_state):
		return
	var wait: float = float(get_meta("_spear_pickup_wait", 0.0)) - delta
	if wait > 0.0:
		set_meta("_spear_pickup_wait", wait)
		return
	set_meta("_spear_pickup_wait", 0.25)
	ThrownPickup.try_pickup_spear(self)


func _deer_update_fright_meter_try_flee(delta: float) -> void:
	if npc_type != "deer" or delta <= 0.0:
		return
	if has_meta("party_hunt_debug_graze") and bool(get_meta("party_hunt_debug_graze")):
		deer_fright_meter = 0.0
		return
	if multiplayer.has_multiplayer_peer() and not is_multiplayer_authority():
		return
	if not fsm:
		return
	var max_m: float = 100.0
	var fill: float = 60.0
	var decay: float = 45.0
	var flee_at: float = 65.0
	var r: float = 250.0
	if NPCConfig:
		max_m = maxf(float(NPCConfig.deer_fright_meter_max), 1.0)
		fill = maxf(float(NPCConfig.deer_fright_fill_per_sec), 0.0)
		decay = maxf(float(NPCConfig.deer_fright_decay_per_sec), 0.0)
		flee_at = clampf(float(NPCConfig.deer_fright_flee_at), 0.5, max_m * 0.99)
		r = maxf(float(NPCConfig.deer_perception_visual), 32.0)
	if is_active_hunt_prey():
		fill *= 0.25
		flee_at = minf(max_m * 0.95, flee_at * 1.45)
	var pa := get_node_or_null("DetectionArea") as PerceptionArea
	if pa != null:
		r = pa.detection_range
	if fsm.current_state_name == "flee_prey":
		deer_fright_meter = move_toward(deer_fright_meter, 0.0, decay * delta)
		return
	if is_herded:
		deer_fright_meter = move_toward(deer_fright_meter, 0.0, decay * delta)
		return
	var centroid: Vector2 = Vector2.ZERO
	if pa != null:
		centroid = pa.get_deer_threat_centroid(global_position, r, self)
	var threatened: bool = centroid != Vector2.ZERO
	if threatened:
		var proximity_boost: float = 1.0
		var pnode: Node = get_tree().get_first_node_in_group("player") if get_tree() else null
		if pnode is Node2D and is_instance_valid(pnode):
			var dd: float = global_position.distance_to((pnode as Node2D).global_position)
			proximity_boost += clampf((r - dd) / maxf(r, 1.0), 0.0, 3.5)
		deer_fright_meter = minf(deer_fright_meter + fill * proximity_boost * delta, max_m)
	else:
		deer_fright_meter = maxf(deer_fright_meter - decay * delta, 0.0)
	if deer_fright_meter >= flee_at and fsm.has_method("change_state"):
		fsm.change_state("flee_prey")


func is_sim_dormant() -> bool:
	return _sim_dormant


func set_sim_dormant(dormant: bool) -> void:
	if _sim_dormant == dormant:
		return
	_sim_dormant = dormant
	if dormant:
		set_physics_process(false)
		collision_layer = 0
		collision_mask = 0
		var pa_off: Node = get_node_or_null("DetectionArea")
		if pa_off is PerceptionArea:
			(pa_off as PerceptionArea).monitoring = false
			pa_off.monitorable = false
			pa_off.set_process(false)
		var hi_off: Node = get_node_or_null("HerdInfluenceArea")
		if hi_off:
			hi_off.set_physics_process(false)
			if hi_off is Area2D:
				(hi_off as Area2D).monitoring = false
				(hi_off as Area2D).monitorable = false
		if HostileEntityIndex:
			HostileEntityIndex.unregister(self)
		return
	var health_comp_wake: HealthComponent = get_node_or_null("HealthComponent")
	if health_comp_wake and health_comp_wake.is_dead:
		return
	set_physics_process(true)
	collision_layer = 2
	collision_mask = 0
	var pa_on: Node = get_node_or_null("DetectionArea")
	if pa_on is PerceptionArea:
		_apply_fighter_perception_off(pa_on)
	var hi_on: Node = get_node_or_null("HerdInfluenceArea")
	if hi_on and hi_on is Area2D:
		var herd_on := npc_type == "woman" or npc_type == "sheep" or npc_type == "goat"
		(hi_on as Area2D).monitoring = herd_on
		(hi_on as Area2D).monitorable = false
		hi_on.set_physics_process(herd_on)
	if HostileEntityIndex:
		HostileEntityIndex.register(self)


func _physics_process(delta: float) -> void:
	if LagProfiler and LagProfiler.is_enabled():
		LagProfiler.record_npc_physics_process()
		var t0: int = Time.get_ticks_usec()
		_physics_tick(delta)
		LagProfiler.record_npc_physics_usec(Time.get_ticks_usec() - t0)
		return
	_physics_tick(delta)


func _physics_tick(delta: float) -> void:
	_verify_role_body_on_first_physics()
	# Check if dead - if so, stop all processing
	var health_comp: HealthComponent = get_node_or_null("HealthComponent")
	if health_comp and health_comp.is_dead:
		# Dead NPCs don't move or process
		velocity = Vector2.ZERO
		move_and_slide()
		return
	if HostileEntityIndex:
		HostileEntityIndex.sync_cell(self)
	_tick_rout_meter(delta)
	_tick_rout_flash(delta)
	_tick_raid_form_signal(delta)
	const MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
	MoraleBarScript.tick_drift(self, delta)
	if fsm and fsm.has_method("get_current_state_name") and str(fsm.get_current_state_name()) == "combat":
		var ct_nudge: Node2D = resolve_combat_target()
		if ct_nudge != null and is_instance_valid(ct_nudge):
			MoraleBarScript.tick_combat_nudge(self, ct_nudge, delta)
	
	# Update stats (hunger depletion, etc.)
	if stats_component:
		stats_component.update(delta)
	
	# Starvation death (NPCs only, not player; 20s safety after spawn)
	if stats_component and stats_component.get_stat("health") <= 0.0:
		var spawn_t: float = get("spawn_time") if get("spawn_time") != null else 0.0
		var elapsed: float = Time.get_ticks_msec() / 1000.0 - spawn_t
		var safety: float = 20.0
		if BalanceConfig:
			safety = BalanceConfig.starvation_safety_seconds
		if elapsed >= safety:
			var hc: HealthComponent = get_node_or_null("HealthComponent")
			if hc:
				hc.death_cause = "starvation"
			die()
	
	# Agro decay: always run. Slower in combat so chasers eventually give up.
	var agro_current_state: String = ""
	if fsm:
		agro_current_state = fsm.get_current_state_name() if fsm.has_method("get_current_state_name") else ""
	
	# Agro decay and threshold (70 enter / 60 exit) moved to CombatTick (Step 2)
	
	# Update reproduction component (for women)
	if reproduction_component:
		# Safety check: ensure component is initialized before updating
		if reproduction_component.has_method("update"):
			var component_npc = reproduction_component.get("npc") if reproduction_component.has_method("get") else null
			if component_npc != null:
				reproduction_component.update(delta)
			else:
				UnifiedLogger.log_system("REPRODUCTION_UPDATE: Component has no npc reference for %s" % npc_name, {
					"npc": npc_name,
					"component_valid": is_instance_valid(reproduction_component)
				})
	
	# Update baby growth component (for babies)
	if baby_growth_component:
		baby_growth_component.update(delta)
	
	# Update wants
	_update_wants(delta)

	_deer_update_fright_meter_try_flee(delta)
	_tick_spear_pickup(delta)

	# Apply buffs/debuffs
	_apply_buffs_debuffs(delta)
	
	# Distance-based update scaling: far NPCs run FSM less often (combat/agro always full rate)
	var combat_t = get("combat_target")
	var is_agro_val = get("is_agro")
	var skip_throttle: bool = (combat_t != null and is_instance_valid(combat_t)) or (is_agro_val == true)
	if not skip_throttle and NPCConfig and NPCConfig.distance_update_scale_enabled:
		var player_ref = get_tree().get_first_node_in_group("player")
		if player_ref and is_instance_valid(player_ref):
			var dist: float = global_position.distance_to(player_ref.global_position)
			var half: float = NPCConfig.distance_threshold_half_rate
			var quarter: float = NPCConfig.distance_threshold_quarter_rate
			if dist > quarter:
				_distance_based_update_scale = 0.25
				_distance_update_interval = 0.4
			elif dist > half:
				_distance_based_update_scale = 0.5
				_distance_update_interval = 0.2
			else:
				_distance_based_update_scale = 1.0
				_distance_update_interval = 0.0
	else:
		_distance_based_update_scale = 1.0
		_distance_update_interval = 0.0
	
	# Update FSM (distance-based scaling: run FSM less often when far from player).
	# Multiplayer: only authority runs AI so clients do not duplicate state evaluation (server is source of truth).
	_decision_accum += delta
	var run_decisions: bool = _decision_slot_this_tick()
	var decision_delta: float = _decision_accum if run_decisions else 0.0
	if fsm:
		var run_fsm: bool = run_decisions
		if multiplayer.has_multiplayer_peer() and not is_multiplayer_authority():
			run_fsm = false
		if run_fsm:
			var effective_delta: float = _decision_accum
			if _distance_based_update_scale < 1.0 and _distance_update_interval > 0.0:
				_distance_update_accumulator += effective_delta
				if _distance_update_accumulator < _distance_update_interval:
					effective_delta = 0.0  # Skip this frame
				else:
					effective_delta = _distance_update_accumulator
					_distance_update_accumulator = 0.0
			if effective_delta > 0.0 and fsm.has_method("update"):
				if LagProfiler and LagProfiler.is_enabled():
					LagProfiler.record_npc_fsm_update()
					var t_fsm: int = Time.get_ticks_usec()
					fsm.update(effective_delta)
					LagProfiler.record_section("fsm", Time.get_ticks_usec() - t_fsm)
					LagProfiler.record_gameplay("decision_ticks")
				else:
					fsm.update(effective_delta)
	if run_decisions:
		_decision_accum = 0.0
	
	# The clan leader is not a follower. A leftover order must not spin the party state.
	# A caveman in the hunting party, behind the leader, keeps Follow until the throw.
	var hunt_follower: bool = bool(get_meta("hunt_joined", false))
	if hunt_follower:
		var claim_now: Node = get_my_land_claim()
		if claim_now != null and claim_now.get_meta("hunt_party_leader", null) == self:
			hunt_follower = false
	var raid_leader: bool = false
	var claim_raid: Node = get_my_land_claim()
	if claim_raid != null and claim_raid.has_meta("raid_party_leader") and claim_raid.get_meta("raid_party_leader") == self:
		raid_leader = true
	var raid_follower: bool = bool(get_meta("raid_joined", false)) and not raid_leader
	# A hunt leader is not a follower. A raid leader is not one either.
	if raid_leader and (is_herded or follow_is_ordered):
		var old_herder: Variant = herder
		if old_herder is Node2D and is_instance_valid(old_herder) and HerdManager:
			HerdManager.unregister_follower(old_herder as Node2D, self)
		is_herded = false
		herder = null
		follow_is_ordered = false
		herd_mentality_active = false
	elif npc_type == "caveman" and (is_herded or follow_is_ordered) and not hunt_follower and not raid_follower:
		if is_herded:
			_clear_herd("leader_not_follower")
		follow_is_ordered = false
		print("Caveman %s: Cleared herded status (cavemen cannot be herded)" % npc_name)
	
	# Check herd break distance for herded NPCs (simplified - direct trigger handles following)
	_check_herd_break_distance()
	
	# Check for caveman aggression (if a wild NPC is lost from the herd)
	# Auto-deposit for cavemen and clansmen
	if run_decisions and (npc_type == "caveman" or npc_type == "clansman"):
		if npc_type == "caveman":
			_check_caveman_aggression()
			# PUSH/BUMP MECHANICS DISABLED - Cavemen cannot push wild NPCs or player
			# if is_agro:
			#	_apply_caveman_push_mechanics(delta)
			#	_apply_caveman_seek_push_behavior(delta)
			
			# Defensive behavior: stay close to women when threats approach
			# This makes cavemen better competitors by reducing chance of women switching
			_apply_defensive_herding_behavior(delta)
		
		# Auto-deposit items when near any land claim (simplified deposit process)
		_check_and_deposit_items()
	
	# When combat is disabled (testing), keep agro at 0 and skip all agro buildup
	if NPCConfig and NPCConfig.get("combat_disabled"):
		agro_meter = 0.0
	elif run_decisions:
		# Check for land claim intrusion and increase agro_meter for defending clansmen
		# This applies to all NPCs with a land claim (cavemen and clansmen)
		if clan_name != "" and (npc_type == "caveman" or npc_type == "clansman"):
			_check_land_claim_intrusion(decision_delta)
			apply_village_alarm()
		
		# Proximity agro: enemy within radius → agro builds (both sides when formations meet). No claim required.
		if npc_type == "caveman" or npc_type == "clansman":
			_check_proximity_agro(decision_delta)
		
		# Area of Agro (AOA): Trigger agro when enemy caveman enters personal space - even outside land claim
		# AOA is smaller than AOP (IMPLEMENTATION_CHECKLIST #2)
		if npc_type == "caveman" or npc_type == "clansman":
			_check_area_of_agro(decision_delta)
		
		# Mammoth agro: triggers when predators, cavemen, or player enter AOP; rate scales with threat count
		if npc_type == "mammoth":
			_check_mammoth_agro(decision_delta)
	
	# If NPC is part of a clan, keep them inside their land claim
	# EXCEPT for cavemen and clansmen - they can leave to gather materials and deposit them in storage
	# CRITICAL: Clansmen must be able to leave to gather and herd
	# Only restrict NPCs that are in a clan AND are NOT caveman AND are NOT clansman
	if clan_name != "" and npc_type != "caveman" and npc_type != "clansman":
		_keep_inside_land_claim()
		
		# Sheep, goats, and women in land claims should check for building assignments (throttled)
		if npc_type == "sheep" or npc_type == "goat" or npc_type == "woman":
			var last_assign: float = get_meta("last_assign_check", 0.0) as float
			var now_sec: float = Time.get_ticks_msec() / 1000.0
			if now_sec - last_assign >= NPCConfig.assignment_check_interval:
				set_meta("last_assign_check", now_sec)
				_check_and_assign_to_building()
	# Apply boundary force for cavemen without land claims (keep them within reasonable distance from spawn)
	# Cavemen should stay near their spawn point until they place a land claim
	elif npc_type == "caveman" and clan_name == "":
		_apply_world_boundary(delta)
	elif is_wild():
		if not is_herded or herder == null:
			if not multiplayer.has_multiplayer_peer() or is_multiplayer_authority():
				if not (is_migratory() and migration_active):
					_update_chunk_boundary(delta)
				_check_migration_despawn()
				var _wtrace: Node = get_tree().root.get_node_or_null("WildNpcTrace")
				if _wtrace and _wtrace.has_method("maybe_sample_migratory"):
					_wtrace.maybe_sample_migratory(self)

	# Periodic clan joining check (every 0.5 seconds)
	# This ensures NPCs join clans when they enter land claims, even if not in herd state
	if not has_meta("last_clan_join_check_time"):
		set_meta("last_clan_join_check_time", 0.0)
	var last_check: float = get_meta("last_clan_join_check_time", 0.0)
	var current_time: float = Time.get_ticks_msec() / 1000.0
	
	if current_time - last_check >= 0.2:  # Check every 0.2 seconds (5x per second) for faster clan joining
		set_meta("last_clan_join_check_time", current_time)
		if is_wild():
			_try_join_clan_from_claim()
	
	# Check if NPC is inside a land claim they must not occupy — force flee out (wild NPCs, etc.)
	# Do NOT `return` from _physics_process here: that skipped all movement for clan members in their own claim.
	if run_decisions:
		if LagProfiler and LagProfiler.is_enabled():
			var t_claim: int = Time.get_ticks_usec()
			_inside_claim_cached = is_inside_land_claim()
			LagProfiler.record_section("claim", Time.get_ticks_usec() - t_claim)
		else:
			_inside_claim_cached = is_inside_land_claim()
	var inside_claim: Dictionary = _inside_claim_cached
	if not inside_claim.is_empty():
		var claim: Node2D = inside_claim.get("land_claim")
		var claim_clan: String = ""
		if claim:
			var clan_name_prop = claim.get("clan_name")
			if clan_name_prop != null:
				claim_clan = clan_name_prop as String
		
		var should_evict_from_claim: bool = true
		if clan_name != "" and _clan_tags_equal(clan_name, claim_clan):
			should_evict_from_claim = false
		elif is_herded and can_join_clan():
			should_evict_from_claim = false
		elif npc_type == "caveman" or npc_type == "clansman":
			should_evict_from_claim = false
		elif (npc_type == "sheep" or npc_type == "goat") and workplace_building and is_instance_valid(workplace_building):
			should_evict_from_claim = false
		
		if should_evict_from_claim and claim:
			var claim_pos: Vector2 = claim.global_position
			var direction: Vector2 = (global_position - claim_pos)
			if direction.length() < 0.1:
				var angle := npc_randf() * TAU
				direction = Vector2(cos(angle), sin(angle))
			else:
				direction = direction.normalized()
			if steering_agent:
				steering_agent.set_flee_target(claim_pos)
				set_meta("eviction_fleeing", true)
	else:
		# Outside forbidden claim - stop eviction FLEE if we were evicting
		if has_meta("eviction_fleeing") and steering_agent:
			remove_meta("eviction_fleeing")
			# FIX: Use center 150px further from nearest claim + radius 200 to avoid wandering back into border
			var w_center: Vector2 = global_position
			var w_radius: float = 200.0
			var land_claims_evict := get_tree().get_nodes_in_group("land_claims")
			var closest: Node2D = null
			var closest_d: float = INF
			for lc in land_claims_evict:
				if not is_instance_valid(lc):
					continue
				var lc_pos: Vector2 = lc.global_position
				# Skip own clan claim
				var lc_clan: String = lc.get("clan_name") as String if lc.get("clan_name") != null else ""
				if clan_name != "" and _clan_tags_equal(lc_clan, clan_name):
					continue
				var d: float = global_position.distance_to(lc_pos)
				if d < closest_d:
					closest_d = d
					closest = lc
			if closest:
				var away: Vector2 = (global_position - closest.global_position).normalized()
				if away.length_squared() > 0.01:
					w_center = global_position + away * 150.0
			steering_agent.set_wander(w_center, w_radius)
	
	# Clean up visuals when dead: clear !!! and follow lines; skip rest of draw updates
	if has_method("is_dead") and is_dead():
		_clear_overlay_visuals()
		return
	# Update follow line if being herded (but not for cavemen or clansmen)
	if follow_line:
		if is_herded and herder and is_instance_valid(herder) and npc_type != "caveman" and npc_type != "clansman":
			# Show line and update points
			if not follow_line.visible:
				follow_line.visible = true
			# Line goes from NPC position to herder position (in local coordinates)
			var npc_pos: Vector2 = Vector2.ZERO  # NPC is at origin in local space
			var herder_pos: Vector2 = to_local(herder.global_position)
			follow_line.points = PackedVector2Array([npc_pos, herder_pos])
		else:
			# Hide line when not following or if caveman
			if follow_line.visible:
				follow_line.visible = false
	
	# If this NPC is a leader (caveman, clansman, or player), draw lines to all followers
	# Skip follow line if we're a leader (mutually exclusive - leader lines show all connections)
	if run_decisions and (npc_type == "caveman" or npc_type == "clansman" or is_in_group("player")):
		_draw_leader_lines()
	
	# Check if in idle state - don't apply movement
	var is_idle: bool = false
	if fsm and fsm.has_method("get_current_state_name"):
		var state_name: String = fsm.get_current_state_name()
		if state_name == "idle":
			is_idle = true
	
	# Check if caveman should back away from player (when player gets too close)
	# Skip when in agro (handles its own) or combat (we're fighting player, don't flee)
	var should_flee_from_player: bool = false
	var player_flee_target: Vector2 = Vector2.ZERO
	if npc_type == "caveman" and fsm and fsm.has_method("get_current_state_name"):
		var flee_current_state: String = fsm.get_current_state_name()
		if flee_current_state != "agro" and flee_current_state != "combat":
			var player_nodes := get_tree().get_nodes_in_group("player")
			var flee_distance: float = 80.0  # Default
			if NPCConfig:
				flee_distance = NPCConfig.caveman_flee_player_distance
			
			for player_node in player_nodes:
				if not is_instance_valid(player_node):
					continue
				if DebugConfig and DebugConfig.is_ignored_by_npcs(player_node):
					continue
				var distance_to_player: float = global_position.distance_to(player_node.global_position)
				if distance_to_player < flee_distance:
					should_flee_from_player = true
					player_flee_target = player_node.global_position
					break
	
	# Check if NPC is frozen for inspection (pause movement only, keep other systems running)
	var is_frozen_for_inspection: bool = has_meta("inspection_frozen")
	if is_frozen_for_inspection:
		# Keep velocity at zero while frozen - skip all movement updates
		velocity = Vector2.ZERO
		move_and_slide()
		return  # Skip rest of movement processing but keep stats/reproduction running
	
	# Dead NPCs don't move (already checked at start, but double-check here)
	if health_comp and health_comp.is_dead:
		velocity = Vector2.ZERO
		move_and_slide()
		return
	
	# Crafting (e.g. knapping), hut build timer in claim, or gathering: NPC must stay in place until finished (agro/combat may interrupt hut build)
	var crafting: bool = get("is_crafting") == true
	if not crafting and task_runner and task_runner.has_method("is_current_task_knap") and task_runner.is_current_task_knap():
		crafting = true  # Knap task active (in case is_crafting not set yet this frame)
	var building_hut: bool = get("is_building_hut") == true
	var gathering: bool = get("is_gathering") == true
	if gathering:
		var gather_job_active: bool = (
			task_runner != null
			and task_runner.has_method("has_job")
			and task_runner.has_job()
		)
		if not gather_job_active:
			# Stale flag after cancel/state exit — unfreeze and hide berry ring
			set("is_gathering", false)
			if progress_display:
				progress_display.stop_collection(false)
			gathering = false
	if npc_type == "woman":
		HutWomanWorkPresence.pre_physics(self, delta)
	
	if crafting or building_hut or gathering:
		if not get_meta("hut_work_presence_active", false):
			velocity = Vector2.ZERO
			move_and_slide()
			return
	
	var dbg_desired_vel := Vector2.ZERO
	var dbg_steering_used := false
	
	# Task controls movement (MoveToTask, DropOffTask walking) - don't overwrite velocity
	if task_runner and task_runner.has_method("controls_movement") and task_runner.controls_movement():
		pass  # Task set velocity; fall through to move_and_slide
	elif npc_type == "woman" and HutWomanWorkPresence.controls_npc(self):
		HutWomanWorkPresence.apply_patrol_velocity(self, delta)
	# Update steering/movement with smooth interpolation
	elif steering_agent and not is_idle:
		var desired_velocity: Vector2
		# If caveman should flee from player, use flee behavior
		if should_flee_from_player:
			steering_agent.set_flee_target(player_flee_target)
		if LagProfiler and LagProfiler.is_enabled():
			var t_steer: int = Time.get_ticks_usec()
			desired_velocity = steering_agent.get_steering_force(delta)
			LagProfiler.record_section("move", Time.get_ticks_usec() - t_steer)
		else:
			desired_velocity = steering_agent.get_steering_force(delta)
		
		# Party leader: match player formation_speed_mult so group moves as one unit
		if HerdManager and HerdManager.has_party_ordered_followers(self):
			var fsm_mult: float = get_meta("formation_speed_mult", 1.0)
			desired_velocity *= fsm_mult
		
		# Stats/action/wild speed modifiers disabled - only herding debuff applies
		
		# Add slight random variation to movement for more organic feel
		# Only add variation when moving (not when idle or stopped)
		# SMOOTHED: Apply variation gradually over time instead of every frame to prevent jitter
		if desired_velocity.length() > 10.0:
			# Initialize variation target if not exists
			if not has_meta("movement_variation_target"):
				set_meta("movement_variation_target", 0.0)
				set_meta("movement_variation_current", 0.0)
				set_meta("last_variation_update", Time.get_ticks_msec() / 1000.0)
			
			var variation_time: float = Time.get_ticks_msec() / 1000.0
			var last_update: float = get_meta("last_variation_update", variation_time)
			var update_interval: float = 0.5  # Update variation target every 0.5 seconds
			
			# Update variation target periodically
			if variation_time - last_update >= update_interval:
				var new_variation: float = npc_randf_range(-0.08, 0.08)  # Slightly reduced range
				set_meta("movement_variation_target", new_variation)
				set_meta("last_variation_update", variation_time)
			
			# Smoothly interpolate current variation toward target
			var variation_target: float = get_meta("movement_variation_target", 0.0)
			var variation_current: float = get_meta("movement_variation_current", 0.0)
			variation_current = lerp(variation_current, variation_target, 2.0 * delta)  # Smooth transition
			set_meta("movement_variation_current", variation_current)
			
			# Apply smoothed variation
			var variation_rotated := desired_velocity.rotated(variation_current)
			desired_velocity = desired_velocity.lerp(variation_rotated, 0.15)  # Slightly more variation but smoother
		
		# Velocity interpolation for smooth, natural, deliberate movement
		# Reduced acceleration for smoother, less robotic movement
		var acceleration: float = 4.5  # Reduced from 8.0 for smoother transitions
		
		# Calculate direction change for momentum and acceleration adjustment
		var current_dir: Vector2 = velocity.normalized() if velocity.length() > 0.1 else Vector2.ZERO
		var desired_dir: Vector2 = desired_velocity.normalized() if desired_velocity.length() > 0.1 else Vector2.ZERO
		var direction_change: float = 1.0  # Default to no change
		
		if current_dir.length() > 0.1 and desired_dir.length() > 0.1:
			direction_change = current_dir.dot(desired_dir)
			# If direction changed by more than 45 degrees, slow down acceleration
			if direction_change < 0.707:  # cos(45°) ≈ 0.707
				acceleration = 3.0  # Slower acceleration for sharp turns
		
		# More deliberate velocity interpolation - slower, more intentional changes
		# Use lower lerp rate for more deliberate acceleration/deceleration
		var lerp_rate: float = acceleration * delta
		lerp_rate = clamp(lerp_rate, 0.0, 0.12)  # Cap at 12% per frame for more deliberate transitions
		
		# Apply momentum - resist sudden direction changes
		if velocity.length() > 20.0 and desired_velocity.length() > 20.0:
			# If changing direction significantly, reduce lerp rate (more momentum)
			if direction_change < 0.7:  # More than ~45 degree turn
				lerp_rate *= 0.6  # 40% slower when changing direction (more deliberate)
		
		velocity = velocity.lerp(desired_velocity, lerp_rate)
		
		# CRITICAL FIX: Prevent oscillation - if velocity is very small, just stop instead of forcing movement
		# This allows NPCs to idle in one place instead of oscillating
		# CRITICAL: Don't force movement if NPC is herded (would break herd)
		@warning_ignore("shadowed_variable")
		var is_herded: bool = false
		var herded_prop = get("is_herded")
		is_herded = herded_prop as bool if herded_prop != null else false
		
		if velocity.length() < 10.0 and desired_velocity.length() < 10.0:
			# Both velocities are very small - might be oscillating
			# Instead of forcing movement, just stop (allow idle in place)
			if fsm and not is_herded and fsm.has_method("get_current_state_name"):
				var oscillation_state: String = fsm.get_current_state_name()
				# FIX: Don't stop NPCs in combat state - they need to move to position for attacks
				# Only apply if in wander or idle (states that might cause oscillation)
				if oscillation_state == "wander" or oscillation_state == "idle":
					# Just stop - set velocity to zero to prevent oscillation
					# NPC will idle in place instead of oscillating
					velocity = Vector2.ZERO
					# Clear steering target to stop movement
					if steering_agent:
						steering_agent.target_node = null
						steering_agent.target_position = global_position  # Stop at current position
				# CRITICAL: In combat state, allow small movements even if velocities are small
				# This prevents NPCs from getting stuck when trying to position for attacks
				elif oscillation_state == "combat":
					# In combat, don't force stop - allow natural movement
					# The combat state will handle positioning
					pass
		
		# Add emergency separation force if NPCs are too close (prevent getting stuck)
		# SMOOTHED: Apply separation force gradually instead of instantly to prevent jerky movement
		var emergency_separation := _timed_emergency_separation()
		if emergency_separation.length() > 0.0:
			# Smooth the separation force over time instead of applying instantly
			if not has_meta("smoothed_separation_force"):
				set_meta("smoothed_separation_force", Vector2.ZERO)
			
			var smoothed_force: Vector2 = get_meta("smoothed_separation_force", Vector2.ZERO)
			# Interpolate toward target separation force
			smoothed_force = smoothed_force.lerp(emergency_separation, 5.0 * delta)
			set_meta("smoothed_separation_force", smoothed_force)
			
			# Apply smoothed force (reduced multiplier for gentler effect)
			velocity += smoothed_force * delta * 60.0  # Reduced from 100.0 for smoother effect
		else:
			# Gradually reduce separation force when not needed
			if has_meta("smoothed_separation_force"):
				var smoothed_force: Vector2 = get_meta("smoothed_separation_force", Vector2.ZERO)
				smoothed_force = smoothed_force.lerp(Vector2.ZERO, 8.0 * delta)
				set_meta("smoothed_separation_force", smoothed_force)
		
		# Sheep grouping behavior - sheep try to stay near other sheep
		# Only apply when not herded and not stuck (velocity is not zero for too long)
		if npc_type == "sheep" and has_trait("group") and not is_herded:
			# Check if sheep is stuck (velocity near zero for too long)
			if not has_meta("stuck_check_time"):
				set_meta("stuck_check_time", 0.0)
				set_meta("last_velocity", Vector2.ZERO)
			var stuck_check_time: float = get_meta("stuck_check_time", 0.0)
			var last_velocity: Vector2 = get_meta("last_velocity", Vector2.ZERO)
			
			# If velocity is very low and hasn't changed much, might be stuck
			if velocity.length() < 5.0 and last_velocity.length() < 5.0:
				stuck_check_time += delta
				if stuck_check_time > 2.0:  # Stuck for 2 seconds
					# Clear steering target and use wander to unstick
					if steering_agent:
						steering_agent.set_wander(global_position, 100.0)
					stuck_check_time = 0.0
			else:
				stuck_check_time = 0.0
			
			set_meta("stuck_check_time", stuck_check_time)
			set_meta("last_velocity", velocity)
			
			_timed_sheep_grouping(delta)
		
		# Add slight velocity damping for more natural deceleration
		# Use a larger threshold to prevent oscillation when arriving at target
		if desired_velocity.length() < 2.0:
			velocity = velocity.lerp(Vector2.ZERO, 6.0 * delta)  # Slightly slower damping for smoother stop
		
		# Ensure minimum movement threshold (but lower for smoother movement)
		# Only apply if desired velocity is significant to prevent oscillation
		# SMOOTHED: Use gradual acceleration instead of instant minimum velocity
		if velocity.length() < 3.0 and desired_velocity.length() > 2.0:
			var min_velocity: Vector2 = desired_velocity.normalized() * 3.0
			velocity = velocity.lerp(min_velocity, 4.0 * delta)  # Smoothly accelerate to minimum
		dbg_desired_vel = desired_velocity
		dbg_steering_used = true
	elif is_idle:
		# In idle, smoothly stop with gradual deceleration
		velocity = velocity.lerp(Vector2.ZERO, 6.0 * delta)  # Slightly slower for smoother stop
	
	var task_controls_movement: bool = (task_runner != null and task_runner.has_method("controls_movement") and task_runner.controls_movement())
	if _eating_in_place():
		velocity = Vector2.ZERO
		if steering_agent and steering_agent.has_method("hold_still"):
			steering_agent.hold_still()
	MovementDebugInstrument.try_log_physics_step(self, delta, dbg_desired_vel, dbg_steering_used, task_controls_movement, is_idle)
	
	# Task (MoveTo/DropOff) already calls move_and_slide - don't double-move.
	# A woman on her hut line is placed directly; sliding would shove her back toward the fire.
	var hut_line_holds: bool = npc_type == "woman" and HutWomanWorkPresence.controls_npc(self)
	if not task_controls_movement and not hut_line_holds:
		if LagProfiler and LagProfiler.is_enabled():
			var t_move: int = Time.get_ticks_usec()
			move_and_slide()
			LagProfiler.record_section("move", Time.get_ticks_usec() - t_move)
			LagProfiler.record_gameplay("move_ticks")
		else:
			move_and_slide()
	SoundDetection.maybe_emit_footstep(self)
	
	if sprite:
		if uses_placeholder_cards() and YSortUtils:
			YSortUtils.update_card_draw_order(sprite, self, _card_foot_y)
		else:
			YSortUtils.update_object_y_sort(sprite, self)
	_sync_world_overlay_draw_order()
	
	# Flip sprite based on movement direction (only if not in idle state)
	# Use hysteresis and target-based flipping in combat to prevent rapid flipping
	if sprite and fsm and fsm.has_method("get_current_state_name"):
		var state_name: String = fsm.get_current_state_name()
		# Mammoth and other animals: always flip based on movement (ensure they face movement direction)
		var force_velocity_flip: bool = (npc_type == "mammoth")
		if force_velocity_flip or state_name != "idle":  # Idle state handles its own sprite flipping
			# In combat, use target direction instead of velocity to prevent oscillation
			if state_name == "combat" and not force_velocity_flip:
				@warning_ignore("shadowed_variable")
				var combat_target = get("combat_target")
				if combat_target and is_instance_valid(combat_target):
					# Face toward target (more stable than velocity-based)
					var direction_to_target = (combat_target.global_position - global_position).normalized()
					# Only flip if target is clearly on one side (prevents rapid flipping)
					if direction_to_target.x < -0.3:  # Target is clearly to the left
						sprite.flip_h = true
					elif direction_to_target.x > 0.3:  # Target is clearly to the right
						sprite.flip_h = false
					# If target is roughly in front/behind (between -0.3 and 0.3), keep current flip state
			elif get_meta("hut_work_presence_active", false) and bool(get_meta("hut_work_walking", false)):
				var hut_vx: float = float(get_meta("hut_work_vx", 0.0))
				if hut_vx < -0.1:
					sprite.flip_h = true
				elif hut_vx > 0.1:
					sprite.flip_h = false
			else:
				# For other states (and mammoth), use velocity with hysteresis
				# Mammoth: use lower threshold (5.0) - smaller scaled NPC may have lower apparent velocity
				var flip_left_threshold: float = -15.0
				var flip_right_threshold: float = 15.0
				if npc_type == "mammoth":
					flip_left_threshold = -5.0
					flip_right_threshold = 5.0
				
				# Only flip if velocity exceeds threshold in the opposite direction
				# flip_h = true when moving left (faces left)
				if velocity.x < flip_left_threshold:
					sprite.flip_h = true
				elif velocity.x > flip_right_threshold:
					sprite.flip_h = false

	# Walk spritesheet for cavemen/clansmen/women/goats when moving (not dead, not in combat)
	var is_caveman_clansman := (npc_type == "caveman" or npc_type == "clansman")
	var is_woman := (npc_type == "woman")
	var is_goat := (npc_type == "goat")
	var combat_comp: Node = get_node_or_null("CombatComponent")
	var combat_idle := true
	if combat_comp and combat_comp.get("state") != null:
		combat_idle = (combat_comp.state == CombatComponent.CombatState.IDLE)
	var moving := velocity.length_squared() > 50.0
	if get_meta("hut_work_presence_active", false):
		moving = bool(get_meta("hut_work_walking", false))
	if moving:
		if get_meta("hut_work_presence_active", false) and bool(get_meta("hut_work_walking", false)):
			var hv: float = float(get_meta("hut_work_vx", 0.0))
			if absf(hv) > 0.1:
				_last_facing = Vector2(signf(hv), 0.0)
		elif absf(velocity.x) > 15.0:
			_last_facing = velocity.normalized()
		else:
			var keep_x: float = _last_facing.x
			if absf(keep_x) <= 0.05 and sprite:
				keep_x = -1.0 if sprite.flip_h else 1.0
			_last_facing = Vector2(keep_x, velocity.y).normalized()
	var fight_state: String = ""
	if fsm and fsm.has_method("get_current_state_name"):
		fight_state = str(fsm.get_current_state_name())
	var in_fight: bool = fight_state == "combat" or fight_state == "flee_combat"
	var should_walk := (is_caveman_clansman or is_woman or is_goat) and moving and combat_idle and not in_fight and not is_dead()
	if uses_placeholder_cards():
		if PlaceholderCardService:
			PlaceholderCardService.tick_card_bounce(self, delta, moving)
	elif should_walk:
		is_walking_animation = true
		if is_woman:
			var dir_sheet := WalkAnimation.get_directional_woman_sheet()
			if dir_sheet and sprite:
				_walk_timer += delta
				var walk_index: int = int(_walk_timer * WalkAnimation.WOMAN_WALK_FPS) % dir_sheet.columns
				if WalkAnimation.apply_directional_walk_frame(sprite, dir_sheet, velocity, walk_index):
					sprite.flip_h = false  # Directional: no flip
					apply_sprite_offset_for_texture()
				else:
					var woman_sheet: Texture2D = WalkAnimation.get_woman_walk_sheet()
					if woman_sheet and sprite:
						var legacy_index: int = int(_walk_timer * WalkAnimation.WOMAN_WALK_FPS) % WalkAnimation.WOMAN_WALK_FRAMES
						WalkAnimation.apply_woman_walk_frame_by_index(sprite, legacy_index)
						sprite.flip_h = velocity.x < -15.0
						apply_sprite_offset_for_texture()
			elif sprite:
				var woman_sheet: Texture2D = WalkAnimation.get_woman_walk_sheet()
				if woman_sheet:
					_walk_timer += delta
					var walk_index: int = int(_walk_timer * WalkAnimation.WOMAN_WALK_FPS) % WalkAnimation.WOMAN_WALK_FRAMES
					WalkAnimation.apply_woman_walk_frame_by_index(sprite, walk_index)
					sprite.flip_h = velocity.x < -15.0
					apply_sprite_offset_for_texture()
		elif is_goat:
			# Goat: no directional sheet yet (add DIRECTIONAL_GOAT_PATH if needed)
			var goat_sheet: Texture2D = WalkAnimation.get_goat_walk_sheet()
			if goat_sheet and sprite:
				_walk_timer += delta
				var walk_index: int = int(_walk_timer * WalkAnimation.GOAT_WALK_FPS) % WalkAnimation.GOAT_WALK_FRAMES
				WalkAnimation.apply_goat_walk_frame_by_index(sprite, walk_index)
				sprite.flip_h = velocity.x < -15.0
				apply_sprite_offset_for_texture()
		else:
			var weapon_comp: Node = get_node_or_null("WeaponComponent")
			var show_club: bool = weapon_comp and weapon_comp.has_method("should_show_club") and weapon_comp.should_show_club()
			var show_spear: bool = false
			var dir_sheet: DirectionalSpriteSheet = null
			if show_club:
				dir_sheet = WalkAnimation.get_directional_club_sheet()
			elif show_spear:
				dir_sheet = WalkAnimation.get_directional_spear_sheet()
			else:
				dir_sheet = WalkAnimation.get_directional_walk_sheet()
			var used_directional := false
			if dir_sheet and sprite:
				_walk_timer += delta
				var walk_index := int(_walk_timer * WalkAnimation.WALK_FPS) % dir_sheet.columns
				if WalkAnimation.apply_directional_walk_frame(sprite, dir_sheet, velocity, walk_index):
					used_directional = true
					sprite.flip_h = false
					apply_sprite_offset_for_texture()
			if not used_directional and sprite:
				if show_club:
					var club_sheet := WalkAnimation.get_club_walk_sheet()
					if club_sheet:
						_walk_timer += delta
						var walk_index := int(_walk_timer * WalkAnimation.CLUB_WALK_FPS) % WalkAnimation.CLUB_WALK_FRAMES
						WalkAnimation.apply_club_walk_frame_by_index(sprite, walk_index)
						sprite.flip_h = velocity.x < -15.0
						apply_sprite_offset_for_texture()
				elif show_spear:
					var spear_sheet := WalkAnimation.get_spear_walk_sheet()
					if spear_sheet:
						_walk_timer += delta
						var spi := int(_walk_timer * WalkAnimation.SPEAR_WALK_FPS) % WalkAnimation.SPEAR_WALK_FRAMES
						WalkAnimation.apply_spear_walk_frame_by_index(sprite, spi)
						sprite.flip_h = velocity.x < -15.0
						apply_sprite_offset_for_texture()
				else:
					var sheet := WalkAnimation.get_walk_sheet()
					if sheet:
						_walk_timer += delta
						var frame_index := int(_walk_timer * WalkAnimation.WALK_FPS) % WalkAnimation.WALK_CYCLE_FRAMES
						WalkAnimation.apply_walk_frame_by_index(sprite, sheet, frame_index)
						sprite.flip_h = velocity.x < -15.0
						apply_sprite_offset_for_texture()
	else:
		if is_walking_animation:
			is_walking_animation = false
			var dir_sheet: DirectionalSpriteSheet = null
			if is_woman:
				dir_sheet = WalkAnimation.get_directional_woman_sheet()
				if dir_sheet and WalkAnimation.apply_directional_idle(sprite, dir_sheet, _last_facing):
					apply_sprite_offset_for_texture()
				else:
					WalkAnimation.apply_woman_idle(sprite)
					apply_sprite_offset_for_texture()
			elif is_goat:
				WalkAnimation.apply_goat_idle(sprite)
				apply_sprite_offset_for_texture()
			else:
				var weapon_comp: Node = get_node_or_null("WeaponComponent")
				var show_club: bool = weapon_comp and weapon_comp.has_method("should_show_club") and weapon_comp.should_show_club()
				var show_spear: bool = false
				dir_sheet = null
				if show_club:
					dir_sheet = WalkAnimation.get_directional_club_sheet()
				elif show_spear:
					dir_sheet = WalkAnimation.get_directional_spear_sheet()
				else:
					dir_sheet = WalkAnimation.get_directional_idle_sheet()
				if dir_sheet and WalkAnimation.apply_directional_idle(sprite, dir_sheet, _last_facing):
					apply_sprite_offset_for_texture()
				elif weapon_comp and weapon_comp.has_method("force_apply_idle"):
					weapon_comp.force_apply_idle()
		_walk_timer = 0.0
	if uses_placeholder_cards() and PlaceholderCardService:
		if PlaceholderCardService.uses_layered_body_mannequin(self) or not PlaceholderCardService.uses_procedural_mannequin(self):
			if _weapon_overlay_needs_sync(moving):
				PlaceholderCardService.sync_weapon_overlay_flip(self)
				_remember_weapon_overlay_sync()
		if npc_type == "woman" and PlaceholderCardService.has_method("sync_woman_carry_hold"):
			PlaceholderCardService.sync_woman_carry_hold(self)

func _apply_woman_idle_once() -> void:
	"""Apply woman idle (womanwalk frame 0) once after _ready. Used for women."""
	if uses_placeholder_cards():
		return
	if npc_type != "woman" or not sprite:
		return
	WalkAnimation.apply_woman_idle(sprite)
	apply_sprite_offset_for_texture()

func _apply_goat_idle_once() -> void:
	"""Apply goat idle (goatwalk frame 0) once after _ready. Used for goats."""
	if npc_type != "goat" or not sprite:
		return
	WalkAnimation.apply_goat_idle(sprite)
	apply_sprite_offset_for_texture()

func _apply_caveman_idle_once() -> void:
	"""Apply directional idle once after _ready. Used for cavemen/clansmen."""
	if uses_placeholder_cards():
		return
	if npc_type != "caveman" and npc_type != "clansman" or not sprite:
		return
	var show_club: bool = false
	var show_spear: bool = false
	var weapon_comp: Node = get_node_or_null("WeaponComponent")
	if weapon_comp and weapon_comp.has_method("should_show_club"):
		show_club = weapon_comp.should_show_club()
	show_spear = false
	var dir_sheet: DirectionalSpriteSheet = null
	if show_club:
		dir_sheet = WalkAnimation.get_directional_club_sheet()
	elif show_spear:
		dir_sheet = WalkAnimation.get_directional_spear_sheet()
	else:
		dir_sheet = WalkAnimation.get_directional_idle_sheet()
	if dir_sheet and WalkAnimation.apply_directional_idle(sprite, dir_sheet, _last_facing):
		apply_sprite_offset_for_texture()
	elif show_spear and WalkAnimation.get_spear_walk_sheet():
		WalkAnimation.apply_spear_idle(sprite)
		apply_sprite_offset_for_texture()

func apply_sprite_offset_for_texture() -> void:
	if not sprite or not sprite.texture:
		return
	if uses_placeholder_cards():
		if PlaceholderCardService:
			PlaceholderCardService.apply_card_layout_only(self)
		return
	sprite.position = Vector2.ZERO
	# If texture is from walk/club sheet (AtlasTexture), scale already set to 0.46 by apply_*_idle — don't overwrite.
	# Otherwise (e.g. axe) use 0.46 so all character sprites match walk size.
	if not (sprite.texture is AtlasTexture):
		var tex := sprite.texture
		var h := tex.get_height() if tex else 0
		# 128px+ (cavemen): 0.46. 64px (sheep, goat, baby): 1.0 so they're visible, not tiny
		sprite.scale = Vector2(0.46, 0.46) if h >= 128 else Vector2(1.0, 1.0)
	_sprite_base_position = sprite.position

func _initialize_wants() -> void:
	var max_meter: float = 100.0
	var meter_val: float = max_meter
	if stats_component:
		meter_val = clampf(stats_component.get_hunger_percent(), 0.0, max_meter)
	var deplete: float = 1.0
	var thresh: float = 80.0
	if NPCConfig:
		deplete = float(NPCConfig.hunger_deplete_rate)
		thresh = float(NPCConfig.hunger_gather_threshold)
	wants.append({
		"name": "hunger",
		"meter": meter_val,
		"max": max_meter,
		"deplete_rate": deplete,
		"threshold": thresh
	})

func _initialize_inventory() -> void:
	# Initialize inventory based on NPC type
	var slot_count: int = 10  # Default for humans
	var can_stack: bool = false
	var max_stack: int = 1
	
	# Set inventory size based on NPC type
	match npc_type:
		"caveman", "human":
			slot_count = 5  # Reduced from 10 per UI.md spec
			can_stack = false
			max_stack = 1
		"woman":
			slot_count = 1
			can_stack = true
			max_stack = 5
		"baby":
			slot_count = NPCConfig.baby_inventory_slots if NPCConfig else 2  # Babies: configurable slots for food
			can_stack = false
			max_stack = 1
		"sheep", "goat", "deer":
			slot_count = 5  # Sheep, goats, deer
			can_stack = false
			max_stack = 1
		_:
			# Default for other types
			slot_count = 5
			can_stack = false
			max_stack = 1
	
	inventory = InventoryData.new(slot_count, can_stack, max_stack)
	
	# Initialize hotbar for cavemen and clansmen (10 equipment slots)
	if npc_type == "caveman" or npc_type == "clansman" or npc_type == "human":
		hotbar = InventoryData.new(10, false, 1)  # 10 slots, no stacking
		# Hotbar slots: 1=right hand, 2=left hand, 3=head, 4=body, 5=legs, 6=feet, 7=neck, 8=backpack, 9=consumable, 0=consumable
	
	# Give NPCs 1 berry to start with (hunger tutorial) — skip deer/mammoth (wild prey)
	var berry_item: Dictionary = {
		"type": ResourceData.ResourceType.BERRIES,
		"quantity": 1
	}
	if npc_type != "deer" and npc_type != "mammoth" and npc_type != "woman" and inventory:
		inventory.set_slot(0, berry_item)
	
	# Cavemen start with a land claim item only if not pre-assigned to a claim (AI spawn = claim + caveman together)
	if npc_type == "caveman" and inventory and not get_meta("has_land_claim", false):
		inventory.add_item(ResourceData.ResourceType.LANDCLAIM, 1)
	
	UnifiedLogger.log_npc("NPC inventory initialized: %d slots (started with 1 berry)" % slot_count, {
		"npc": npc_name,
		"slot_count": str(slot_count),
		"starting_item": "berries"
	}, UnifiedLogger.Level.INFO)

func is_part_of_clan() -> bool:
	# Returns true if NPC belongs to a clan
	return clan_name != ""

func has_travois() -> bool:
	"""True when NPC is carrying a travois (2-handed, cannot defend)."""
	return carried_travois_inventory != null

func can_join_clan() -> bool:
	# Only women and herdable animals (sheep, goats) can join clans
	# Cavemen cannot join clans - they start their own
	return npc_type == "woman" or npc_type == "sheep" or npc_type == "goat"

func can_enter_land_claim(land_claim: Node2D) -> bool:
	# NPCs can enter land claims if:
	# 1. They belong to that clan, OR
	# 2. They are being herded AND can join clans (women, sheep, goats), OR
	# 3. They are cavemen, clansmen, or player (can enter enemy land claims)
	if not land_claim:
		return false
	
	# Try to get clan_name property (it's an @export var on LandClaim)
	var claim_clan: String = ""
	var clan_name_prop = land_claim.get("clan_name")
	if clan_name_prop != null:
		claim_clan = clan_name_prop as String
	
	# Check if NPC belongs to this clan
	if clan_name != "" and _clan_tags_equal(clan_name, claim_clan):
		return true
	
	# CAVEMEN, CLANSMEN, AND PLAYER CAN ENTER ENEMY LAND CLAIMS
	# They can cross into land claims for raiding/gathering
	# This allows raiding mechanics - intruders will trigger agro
	if npc_type == "caveman" or npc_type == "clansman":
		# Cavemen and clansmen can enter enemy land claims (triggers agro for defenders)
		return true
	
	# Check if NPC is being herded AND can join clans
	# Cavemen cannot join clans even if herded
	if is_herded and can_join_clan():
		return true
	
	# Wild NPCs cannot enter
	return false

func is_inside_land_claim() -> Dictionary:
	# Returns {land_claim: Node2D, distance: float} if inside any land claim, {} otherwise
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		
		var claim_pos: Vector2 = claim.global_position
		var distance: float = global_position.distance_to(claim_pos)
		var radius: float = 400.0
		var radius_prop = claim.get("radius")
		if radius_prop != null:
			radius = radius_prop as float
		
		if distance < radius:
			# Inside this land claim
			if not can_enter_land_claim(claim):
				return {"land_claim": claim, "distance": distance, "radius": radius}
	
	return {}

func _keep_inside_land_claim() -> void:
	# Keep clan members inside their land claim - they cannot leave on their own
	# CAVEMEN CAN LEAVE - they need to gather and herd women outside their land claim
	# Only women and other NPCs in clans are restricted to stay inside
	# Corpses stay where they fell. Future raid carry sets leash_broken or raid_prize to skip this clamp.
	if is_dead() or (has_meta("is_corpse") and bool(get_meta("is_corpse"))):
		velocity = Vector2.ZERO
		return
	if (has_meta("leash_broken") and bool(get_meta("leash_broken"))) or (has_meta("raid_prize") and bool(get_meta("raid_prize"))):
		return
	if clan_name == "":
		return  # Not in a clan, no restriction
	
	# Don't override steering when sheep/goat/woman is headed to building (Farm/Dairy/Living Hut)
	if (npc_type == "sheep" or npc_type == "goat" or npc_type == "woman") and workplace_building and is_instance_valid(workplace_building):
		return
	
	# Cavemen and clansmen can leave their land claim to gather and herd
	# CRITICAL: Cavemen/clansmen in herd_wildnpc state should be able to leave to search for wild NPCs
	if npc_type == "caveman" or npc_type == "clansman":
		# Check if caveman/clansman is actively herding - if so, allow them to leave the land claim
		if fsm and fsm.current_state_name == "herd_wildnpc":
			return  # Caveman/clansman is actively searching for wild NPCs - allow leaving land claim
		# Also allow leaving for gather state (they need resources outside)
		if fsm and fsm.current_state_name == "gather":
			return  # Caveman/clansman is gathering resources - allow leaving land claim
		# For other states (wander, deposit, etc.), cavemen/clansmen can also leave
		return  # Cavemen/clansmen are not restricted - they can leave to gather and herd
	
	# Find the land claim for this clan
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	var my_claim: Node2D = null
	var claim_radius: float = 400.0
	
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		
		var claim_clan: String = ""
		var clan_name_prop = claim.get("clan_name")
		if clan_name_prop != null:
			claim_clan = clan_name_prop as String
		
		if _clan_tags_equal(claim_clan, clan_name):
			# Found our land claim
			my_claim = claim
			var radius_prop = claim.get("radius")
			if radius_prop != null:
				claim_radius = radius_prop as float
			break
	
	if not my_claim:
		return  # No land claim found for this clan
	
	# Check if we're at or near the boundary
	var claim_pos: Vector2 = my_claim.global_position
	var distance: float = global_position.distance_to(claim_pos)
	var boundary_threshold: float = claim_radius * 0.95  # Start applying force at 95% of radius
	
	if distance >= boundary_threshold:
		# Near or at boundary - apply strong force to keep inside (no teleporting)
		# The steering agent will handle the boundary force, but we also clamp position here
		# Clamp position to stay inside (but don't teleport - just prevent further movement out)
		if distance >= claim_radius:
			# At or past boundary - use steering agent to move back inside (prevents oscillation)
			var direction_from_center: Vector2 = (global_position - claim_pos).normalized()
			if direction_from_center.length() > 0.1:
				# Calculate target position inside boundary
				var target_pos: Vector2 = claim_pos + direction_from_center * (claim_radius * 0.8)  # Move to 80% of radius
				
				# CRITICAL FIX: Always use steering agent for boundary enforcement to prevent oscillation
				# Direct position modification (lerp) conflicts with steering and causes back-and-forth movement
				if steering_agent:
					# Check if we're already moving toward the target (prevent rapid target switching)
					var current_target: Vector2 = steering_agent.target_position if steering_agent else Vector2.ZERO
					var distance_to_current_target: float = current_target.distance_to(target_pos) if current_target != Vector2.ZERO else INF
					
					# Only update target if it's significantly different (prevents oscillation)
					if distance_to_current_target > 20.0:  # Only change target if >20px different
						steering_agent.set_arrive_target(target_pos)
				else:
					# No steering agent - use lerp as fallback (shouldn't happen, but handle it)
					var max_lerp_distance: float = claim_radius * 2.0
					if distance <= max_lerp_distance:
						global_position = global_position.lerp(target_pos, 0.2)  # Slower lerp to reduce oscillation
				# Log boundary enforcement
				UnifiedLogger.log_npc("Boundary enforcement: land_claim pushed_back", {
					"npc": npc_name,
					"boundary_type": "land_claim",
					"action": "pushed_back",
					"distance": "%.1f" % distance,
					"radius": "%.1f" % claim_radius,
					"clan": clan_name,
					"method": "lerp" if distance <= (claim_radius * 2.0) else "steering"
				}, UnifiedLogger.Level.DEBUG)
		elif not has_meta("last_boundary_warn_time"):
			set_meta("last_boundary_warn_time", 0.0)
		var last_warn: float = get_meta("last_boundary_warn_time", 0.0) if has_meta("last_boundary_warn_time") else 0.0
		var current_time: float = Time.get_ticks_msec() / 1000.0
		if current_time - last_warn > 5.0:  # Log every 5 seconds
			UnifiedLogger.log_npc("Boundary enforcement: land_claim near_boundary", {
				"npc": npc_name,
				"boundary_type": "land_claim",
				"action": "near_boundary",
				"distance": "%.1f" % distance,
				"threshold": "%.1f" % boundary_threshold,
				"radius": "%.1f" % claim_radius,
				"clan": clan_name
			}, UnifiedLogger.Level.DEBUG)
			set_meta("last_boundary_warn_time", current_time)

func _init_chunk_roaming() -> void:
	"""Initialize chunk-bound roaming from current position. Always zeros time_in_current_chunk."""
	if not ChunkUtils:
		return
	if wild_profile_applied and NPCConfig != null and wild_movement == NPCConfig.WildMovement.MIGRATORY:
		return
	home_chunk = ChunkUtils.get_chunk_coords(global_position)
	chunk_center = ChunkUtils.get_chunk_center(home_chunk)
	roam_radius = ChunkUtils.ROAM_RADIUS
	time_in_current_chunk = 0.0


func _update_chunk_boundary(delta: float) -> void:
	"""Chunk-bound roaming: update home_chunk if NPC stays in new chunk for HOME_UPDATE_TIME."""
	if is_migratory() and migration_active:
		return
	if not ChunkUtils:
		return
	var current_chunk: Vector2i = ChunkUtils.get_chunk_coords(global_position)
	if current_chunk != home_chunk:
		time_in_current_chunk += delta
		if time_in_current_chunk >= ChunkUtils.HOME_UPDATE_TIME:
			home_chunk = current_chunk
			chunk_center = ChunkUtils.get_chunk_center(home_chunk)
			time_in_current_chunk = 0.0
	else:
		time_in_current_chunk = 0.0

func _apply_world_boundary(delta: float) -> void:
	# Only cavemen without claim use world boundary (keep them near spawn until they place a land claim)
	if npc_type != "caveman":
		return
	if spawn_position == Vector2.ZERO:
		return
	var max_distance: float = 2000.0
	if NPCConfig:
		max_distance = NPCConfig.max_wander_distance_from_spawn
	var distance_from_spawn: float = global_position.distance_to(spawn_position)
	var boundary_threshold: float = max_distance * 0.95
	if distance_from_spawn < boundary_threshold:
		return
	var direction_to_spawn: Vector2 = (spawn_position - global_position).normalized()
	var boundary_force: float = 200.0
	if distance_from_spawn >= max_distance:
		boundary_force = 400.0
		var target_pos: Vector2 = spawn_position + direction_to_spawn * (max_distance * 0.99)
		if steering_agent:
			steering_agent.set_arrive_target(target_pos)
		else:
			global_position = global_position.lerp(target_pos, 0.1)
	if steering_agent:
		var target_velocity: Vector2 = velocity + direction_to_spawn * boundary_force * delta
		velocity = velocity.lerp(target_velocity, 0.4)

func _sync_world_overlay_draw_order() -> void:
	if not YSortUtils:
		return
	if progress_display and progress_display.visible:
		YSortUtils.update_world_timer_draw_order(progress_display)
	if rout_indicator and rout_indicator.visible:
		YSortUtils.update_overlay_draw_order(rout_indicator, self, rout_indicator.position.y, _card_foot_y)
	if hostile_indicator and hostile_indicator.visible:
		YSortUtils.update_overlay_draw_order(
			hostile_indicator, self, hostile_indicator.position.y, _card_foot_y
		)


func _create_progress_display() -> void:
	# Create a progress display node for eating/harvesting
	progress_display = Node2D.new()
	progress_display.name = "ProgressDisplay"
	progress_display.position = Vector2(0, -88)  # Synced to card height via PlaceholderCardService
	progress_display.visible = false
	progress_display.z_as_relative = false
	progress_display.z_as_relative = false
	add_child(progress_display)
	
	# Add script to draw progress circle
	var progress_script := load("res://scripts/collection_progress.gd")
	if progress_script:
		progress_display.set_script(progress_script)
		# Make sure it can draw
		progress_display.set_process_mode(Node.PROCESS_MODE_INHERIT)

func _create_follow_line() -> void:
	# Create a Line2D node for showing connection to herder
	follow_line = Line2D.new()
	follow_line.name = "FollowLine"
	follow_line.width = YSortUtils.WORLD_OVERLAY_LINE_WIDTH_PX
	follow_line.default_color = YSortUtils.WORLD_OVERLAY_LINE_HERD_COLOR
	follow_line.visible = false
	follow_line.z_as_relative = false
	follow_line.z_index = YSortUtils.Z_BEHIND_ENTITIES
	follow_line.points = PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
	add_child(follow_line)
	
	# Create leader lines container for drawing lines to followers (only for leaders)
	if npc_type == "caveman" or is_in_group("player"):
		var leader_lines_container = Node2D.new()
		leader_lines_container.name = "LeaderLines"
		add_child(leader_lines_container)

func _create_rout_indicator() -> void:
	# Yellow "!!" above the head. Pulses so it is not the same as red hostile "!!!".
	rout_indicator = Label.new()
	rout_indicator.name = "RoutIndicator"
	rout_indicator.text = "!!"
	rout_indicator.position = Vector2(-14, -72)
	rout_indicator.add_theme_color_override("font_color", Color(1.0, 0.92, 0.2, 1.0))
	rout_indicator.add_theme_font_size_override("font_size", 28)
	rout_indicator.z_as_relative = false
	rout_indicator.z_as_relative = false
	rout_indicator.visible = false
	add_child(rout_indicator)


func show_rout_flash() -> void:
	if rout_indicator == null:
		_create_rout_indicator()
	if hostile_indicator:
		hostile_indicator.visible = false
	rout_indicator.visible = true
	rout_indicator.modulate = Color(1, 1, 1, 1)


func hide_rout_flash() -> void:
	if rout_indicator and rout_indicator.visible:
		rout_indicator.visible = false
		rout_indicator.modulate = Color.WHITE


func set_raid_form_signal(on: bool) -> void:
	_raid_form_signal_on = on
	set_meta("raid_form_signal", on)
	if not on:
		if _raid_form_spear:
			_raid_form_spear.visible = false
		return
	if _raid_form_spear == null:
		_ensure_raid_form_spear()
	if _raid_form_spear:
		_raid_form_spear.visible = true


func _ensure_raid_form_spear() -> void:
	# The little raid-form spear picture was assets/sprites/spear.png. That file is gone.
	return


func _tick_raid_form_signal(_delta: float) -> void:
	if not _raid_form_signal_on:
		if _raid_form_spear and _raid_form_spear.visible:
			_raid_form_spear.visible = false
		return
	if _raid_form_spear == null:
		_ensure_raid_form_spear()
	if _raid_form_spear:
		_raid_form_spear.visible = true
		var bob: float = sin(Time.get_ticks_msec() / 1000.0 * TAU * 1.2) * 6.0
		_raid_form_spear.position = Vector2(-16, -72 + bob)
	if hostile_indicator == null:
		_create_hostile_indicator()
	if hostile_indicator:
		hostile_indicator.visible = true
		var pulse: float = 0.45 + 0.55 * absf(sin(Time.get_ticks_msec() / 1000.0 * TAU * 2.5))
		hostile_indicator.modulate = Color(1, 1, 1, pulse)


func _tick_rout_flash(_delta: float) -> void:
	if rout_indicator == null or not rout_indicator.visible:
		return
	# ~4 flashes per second
	var pulse: float = 0.4 + 0.6 * absf(sin(Time.get_ticks_msec() / 1000.0 * TAU * 2.0))
	rout_indicator.modulate = Color(1, 1, 1, pulse)


func _create_hostile_indicator() -> void:
	# Create a Label to show "!!!" when in hostile mode
	hostile_indicator = Label.new()
	hostile_indicator.name = "HostileIndicator"
	hostile_indicator.text = "!!!"
	hostile_indicator.position = Vector2(-20, -60)  # Above NPC head, centered
	hostile_indicator.add_theme_color_override("font_color", Color(1.0, 0.0, 0.0, 1.0))  # Red
	hostile_indicator.add_theme_font_size_override("font_size", 30)  # Larger for visibility
	hostile_indicator.z_as_relative = false
	hostile_indicator.z_as_relative = false
	hostile_indicator.visible = false
	add_child(hostile_indicator)

func _clear_overlay_visuals() -> void:
	"""Hide follow line and hostile (!!!) indicator. Call when NPC dies or when overlays should be cleared."""
	if follow_line and follow_line.visible:
		follow_line.visible = false
	if hostile_indicator and hostile_indicator.visible:
		hostile_indicator.visible = false
	hide_rout_flash()
	for line in _leader_line_pool:
		if is_instance_valid(line) and line.visible:
			line.visible = false

func _update_wants(delta: float) -> void:
	# Wild NPCs don't have wants/hunger - they just wander
	if is_wild():
		return
	
	for want in wants:
		var wname: String = str(want.get("name", ""))
		var max_meter: float = float(want.get("max", 100.0))
		if wname == "hunger" and stats_component:
			want["meter"] = clampf(stats_component.get_hunger_percent(), 0.0, max_meter)
			continue
		var deplete_rate: float = want.get("deplete_rate", 0.0) as float
		var meter: float = want.get("meter", 0.0) as float
		meter = max(0.0, meter - (deplete_rate * delta / 60.0))  # Convert to per-second
		want["meter"] = meter

func _apply_buffs_debuffs(delta: float) -> void:
	# Remove expired buffs
	var expired: Array[int] = []
	for i in range(buffs_debuffs.size()):
		var buff: Dictionary = buffs_debuffs[i] as Dictionary
		var duration: float = buff.get("duration", 0.0) as float
		duration -= delta
		if duration <= 0.0:
			expired.append(i)
		else:
			buffs_debuffs[i]["duration"] = duration
	
	# Remove expired buffs (reverse order to maintain indices)
	for i in range(expired.size() - 1, -1, -1):
		buffs_debuffs.remove_at(expired[i])

func _update_quality_tier() -> void:
	# Age-based quality tiers (affects stats via StatsComponent)
	if age < 13:
		quality_tier = "Flawed"
	elif age < 46:
		quality_tier = "Good"
	else:
		quality_tier = "Legendary"

func _update_visual_tier() -> void:
	# Skin tone modulates sprite (Dark, Medium, Light)
	if sprite:
		match skin_tone:
			"Dark":
				sprite.modulate = Color(0.55, 0.42, 0.35, 1.0)  # Dark skin
			"Light":
				sprite.modulate = Color(1.05, 0.92, 0.82, 1.0)  # Light skin
			"Medium":
				sprite.modulate = Color(0.88, 0.72, 0.58, 1.0)  # Medium skin
			_:
				sprite.modulate = Color(0.88, 0.72, 0.58, 1.0)  # Default medium

## Restore sprite modulate after selection outline clear (ESC). Preserves skin tone and sheep/goat tint.
func restore_sprite_modulate() -> void:
	if not sprite:
		return
	if npc_type == "sheep" or npc_type == "goat":
		if has_meta("sheep_goat_tint"):
			sprite.modulate = get_meta("sheep_goat_tint")
		else:
			sprite.modulate = Color.WHITE
		return
	var pcs: Node = get_node_or_null("/root/PlaceholderCardService")
	if pcs and pcs.has_method("uses_layered_body_mannequin") and pcs.uses_layered_body_mannequin(self):
		pcs.call("_apply_skin_modulate", self)
		return
	if npc_type == "caveman" or npc_type == "clansman" or npc_type == "woman":
		_update_visual_tier()
	else:
		sprite.modulate = Color.WHITE

func take_damage(amount: float) -> void:
	# Old damage system - use health component instead
	var health_comp: HealthComponent = get_node_or_null("HealthComponent")
	if health_comp:
		health_comp.take_damage(int(amount))
	elif stats_component:
		stats_component.modify_stat("health", -amount)
		if stats_component.get_stat("health") <= 0.0:
			die()

func die() -> void:
	# Health component handles death - this is old method, keep for compatibility
	# Health component will handle death properly
	var health_comp: HealthComponent = get_node_or_null("HealthComponent")
	if health_comp:
		health_comp.die()
	else:
		# Fallback for NPCs without health component
		npc_died.emit(self)
		queue_free()

func get_stat(stat_name: String) -> float:
	if stats_component:
		return stats_component.get_stat(stat_name)
	return 0.0

func modify_stat(stat_name: String, amount: float) -> void:
	if stats_component:
		stats_component.modify_stat(stat_name, amount)

@warning_ignore("shadowed_variable_base_class")
func add_buff_debuff(name: String, stat: String, mult: float, duration: float, visual: String = "") -> void:
	buffs_debuffs.append({
		"name": name,
		"stat": stat,
		"mult": mult,
		"duration": duration,
		"visual": visual
	})

func has_trait(trait_name: String) -> bool:
	return trait_name in traits

func is_wild() -> bool:
	# NPC is wild if: not in a clan, outside land claim, and is a woman or animal
	# CAVEMEN ARE NEVER WILD - they are AI players, not wild NPCs
	if npc_type == "caveman":
		return false  # Cavemen are AI players, never wild
	
	if clan_name != "":
		return false  # Part of a clan
	
	# Check if inside any land claim (regardless of whether we can enter it)
	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_pos: Vector2 = claim.global_position
		var distance: float = global_position.distance_to(claim_pos)
		var radius: float = 400.0
		var radius_prop = claim.get("radius")
		if radius_prop != null:
			radius = radius_prop as float
		if distance < radius:
			return false  # Inside a land claim
	
	# Only women and wild animals (not clansmen fighting without clan tag, etc.)
	if npc_type != "woman" and npc_type != "sheep" and npc_type != "goat" and npc_type != "deer" and npc_type != "mammoth" and npc_type != "baby":
		return false
	return true


func is_migratory() -> bool:
	return wild_profile_applied and NPCConfig != null and wild_movement == NPCConfig.WildMovement.MIGRATORY


## True when this prey is the active ClanBrain hunt target (reduced flee during coordinated hunts).
func is_active_hunt_prey() -> bool:
	if has_meta("active_hunt_prey"):
		var tag: Variant = get_meta("active_hunt_prey")
		if tag != null and str(tag) != "":
			return true
	var tree := get_tree()
	if tree == null:
		return false
	for claim_node in tree.get_nodes_in_group("land_claims"):
		if not is_instance_valid(claim_node):
			continue
		var hi: Variant = claim_node.get_meta("hunt_intent") if claim_node.has_meta("hunt_intent") else null
		if hi is Dictionary:
			var tgt = (hi as Dictionary).get("target")
			if tgt == self:
				return true
	for node in tree.get_nodes_in_group("npcs"):
		if not is_instance_valid(node) or node == self:
			continue
		var tgt_v: Variant = node.get("combat_target")
		if tgt_v == self:
			return true
	return false


func is_territorial_movement() -> bool:
	return wild_profile_applied and NPCConfig != null and wild_movement == NPCConfig.WildMovement.TERRITORIAL


func is_prey_npc() -> bool:
	return wild_profile_applied and NPCConfig != null and wild_role == NPCConfig.WildRole.PREY


func is_predator_npc() -> bool:
	return wild_profile_applied and NPCConfig != null and wild_role == NPCConfig.WildRole.PREDATOR


func pause_migration() -> void:
	refresh_migration()


func resume_migration() -> void:
	refresh_migration()


## The crossing is on only for a wild sheep or goat that nobody is herding.
func refresh_migration() -> void:
	var kind := str(npc_type).to_lower()
	var herdable_kind := kind == "sheep" or kind == "goat"
	var clan := clan_name.strip_edges()
	migration_active = herdable_kind and migration_entry_side != 0 and clan == "" and not is_herded


## Apply wild classification from NPCConfig; call after npc_type/global_position valid. Migratory expects migration_entry_side/exit_x set first when using despawn corridor.
func begin_deer_stock_entry(chunk: Vector2i, goal: Vector2) -> void:
	set_meta("deer_stock_chunk", chunk)
	set_meta("deer_stock_goal", goal)
	_begin_stock_stay(goal)


## A sheep or goat that walks in to restock a chunk stays there. It does not take a crossing.
func begin_livestock_stock_entry(chunk: Vector2i, goal: Vector2) -> void:
	set_meta("livestock_stock_chunk", chunk)
	set_meta("livestock_stock_goal", goal)
	_begin_stock_stay(goal)


func _begin_stock_stay(goal: Vector2) -> void:
	migration_entry_side = 0
	migration_exit_x = 0.0
	_apply_wild_profile()
	if NPCConfig:
		wild_movement = NPCConfig.WildMovement.TERRITORIAL
	migration_active = false
	territorial_anchor = goal
	territorial_radius = 640.0
	_init_chunk_roaming()


func _apply_wild_profile() -> void:
	if not NPCConfig:
		return
	var profile: Dictionary = NPCConfig.get_wild_profile(npc_type)
	wild_profile_applied = true
	wild_movement = int(profile.get("movement", NPCConfig.WildMovement.TERRITORIAL))
	wild_role = int(profile.get("role", NPCConfig.WildRole.NONE))
	is_herdable_type = bool(profile.get("herdable", false))
	is_defensive = bool(profile.get("defensive", false))
	if is_migratory():
		refresh_migration()
		if ChunkUtils:
			roam_radius = ChunkUtils.ROAM_RADIUS
	elif is_territorial_movement():
		territorial_anchor = global_position
		territorial_radius = float(NPCConfig.territorial_chunk_radius) * (ChunkUtils.CHUNK_SIZE if ChunkUtils else 2048.0)
		if ChunkUtils:
			_init_chunk_roaming()
	if OS.is_debug_build():
		var dc := get_node_or_null("/root/DebugConfig")
		if dc != null and bool(dc.get("enable_wild_npc_trace")):
			print("🦌 %s: wild_profile movement=%s role=%s herdable=%s defensive=%s migr_active=%s" % [
				npc_name, wild_movement, wild_role, is_herdable_type, is_defensive, migration_active
			])


func _deferred_apply_wild_profile_if_needed() -> void:
	if not NPCConfig or wild_profile_applied:
		return
	if npc_type in NPCConfig.wild_npc_profiles:
		_apply_wild_profile()


func _has_migration_corridor() -> bool:
	return is_migratory() and migration_active and migration_entry_side != 0 and not is_herded


func _check_migration_despawn() -> void:
	if not _has_migration_corridor():
		return
	var combat_comp: CombatComponent = get_node_or_null("CombatComponent") as CombatComponent
	if combat_comp and combat_comp.state != CombatComponent.CombatState.IDLE:
		return
	# Still targeted / hunted — delay despawn until target clears (matches plan: hunt at exit edge).
	if has_method("resolve_combat_target"):
		resolve_combat_target()
	var ct_node: Variant = get("combat_target")
	if ct_node != null and is_instance_valid(ct_node):
		return
	if has_meta("hunt_target_of"):
		var hunters: Variant = get_meta("hunt_target_of", [])
		if hunters is Array:
			for h in hunters:
				if is_instance_valid(h):
					return
	var margin: float = NPCConfig.migration_despawn_margin if NPCConfig else 200.0
	var past_exit: bool = false
	if migration_entry_side == -1:
		past_exit = global_position.x > migration_exit_x + margin
	else:
		past_exit = global_position.x < migration_exit_x - margin
	if past_exit:
		_despawn_migratory()


func _despawn_migratory() -> void:
	if OS.is_debug_build():
		print("🦌 MIGRATION_COMPLETE: %s despawn x=%.0f exit_x=%.0f" % [npc_name, global_position.x, migration_exit_x])
	var tree: SceneTree = get_tree()
	if tree:
		var pi: Node = tree.root.get_node_or_null("PlaytestInstrumentor")
		if pi and pi.is_enabled() and pi.has_method("log_event"):
			pi.log_event("migration_complete", {
				"npc": npc_name,
				"type": npc_type,
				"x": snappedf(global_position.x, 1.0),
				"y": snappedf(global_position.y, 1.0),
				"exit_x": snappedf(migration_exit_x, 1.0),
			})
		var wnt: Node = tree.root.get_node_or_null("WildNpcTrace")
		if wnt and wnt.has_method("trace"):
			wnt.trace("migration_complete", {
				"npc": npc_name,
				"type": npc_type,
				"x": snappedf(global_position.x, 1.0),
				"y": snappedf(global_position.y, 1.0),
				"exit_x": snappedf(migration_exit_x, 1.0),
			})
	if EntityRegistry:
		EntityRegistry.unregister(self)
	queue_free()


## Simple chance-based herding — roll chance every frame when caveman is close.
# Chance increases with proximity, allows stealing back and forth
# force_influence_transfer: when true (from HerdInfluenceArea), skip random roll - deterministic transfer
func _try_herd_chance(leader: Node2D, force_influence_transfer: bool = false) -> bool:
	# Safety checks
	if not is_instance_valid(self) or not is_instance_valid(leader):
		return false
	
	# Never attach to dead herder (fixes re-target loop when herder corpse stays in scene)
	if leader.has_method("is_dead") and leader.is_dead():
		return false
	
	# Only wild NPCs can be herded
	if not is_wild():
		return false
	
	# Only women, sheep, goats can be herded (not cavemen)
	if npc_type == "caveman":
		return false
	if wild_profile_applied and not is_herdable_type:
		return false
	
	var distance: float = global_position.distance_to(leader.global_position)
	var max_range: float = 150.0  # Max herding range (150px - must get close to "capture")
	var influence_range: float = 200.0  # HerdInfluenceArea radius - allow when force_influence_transfer
	if NPCConfig and "herd_mentality_detection_range" in NPCConfig:
		influence_range = NPCConfig.herd_mentality_detection_range as float
	const BODY_RADIUS_BUFFER: float = 60.0  # Align with HerdInfluenceArea overlap (shape vs center-distance)
	influence_range += BODY_RADIUS_BUFFER
	# Too far away (influence-driven transfer uses larger range)
	if not force_influence_transfer and distance > max_range:
		return false
	if force_influence_transfer and distance > influence_range:
		return false
	
	# Ordered follow: cannot be stolen by another leader
	if follow_is_ordered and is_herded and herder != null and herder != leader and is_instance_valid(herder):
		return false
	
	# No stealing within same clan: if already herded by a clansman, do not allow another same-clan to steal
	if is_herded and herder != leader and is_instance_valid(herder):
		var herder_clan: String = herder.get_clan_name() if herder.has_method("get_clan_name") else (herder.get("clan_name") as String if herder.get("clan_name") != null else "")
		var leader_clan: String = leader.get_clan_name() if leader.has_method("get_clan_name") else (leader.get("clan_name") as String if leader.get("clan_name") != null else "")
		if herder_clan != "" and herder_clan == leader_clan:
			return false  # Same clan - never steal from a clan mate
	
	# Calculate chance based on proximity (closer = higher chance)
	var base_chance: float = 0.10  # 10% at max range (150px)
	var max_chance: float = 0.80   # 80% at very close range (<50px)
	var proximity_factor: float = 1.0 - (distance / max_range)  # 1.0 at 0px, 0.0 at 150px
	var chance: float = base_chance + (max_chance - base_chance) * proximity_factor
	
	# STEALING MECHANICS: If already herded by someone else
	if is_herded and herder != leader and is_instance_valid(herder):
		# Stealer must be closer than current herder to have a chance
		var herder_distance: float = global_position.distance_to(herder.global_position)
		if distance >= herder_distance:
			return false  # Stealer not closer than herder - can't steal
		
		# Base steal chance is much lower (25% of normal)
		chance *= 0.25
		
		# PROXIMITY-BASED PROTECTION: If herder is close, make stealing much harder
		var protection_distance: float = 150.0  # Protection radius
		if herder_distance < protection_distance:
			# Herder is close - apply protection multiplier
			# At 0px from herder: 0.1x chance (very hard to steal)
			# At 150px from herder: 1.0x chance (normal steal difficulty)
			var protection_factor: float = herder_distance / protection_distance
			chance *= (0.1 + 0.9 * protection_factor)  # Range: 0.1x to 1.0x
		
		# STEALING REQUIRES VERY CLOSE PROXIMITY: Reduce chance if stealer is not very close
		var steal_close_range: float = 100.0  # Must be within 100px to steal effectively
		if distance > steal_close_range:
			# Stealer is too far - heavily reduce chance
			var distance_penalty: float = (distance - steal_close_range) / (max_range - steal_close_range)  # 0.0 at 100px, 1.0 at 150px
			chance *= (1.0 - distance_penalty * 0.8)  # Reduce by up to 80% if at max range
	
	# Prevent rapid back-and-forth stealing with cooldown
	var current_time: float = Time.get_ticks_msec() / 1000.0
	var stealing_cooldown: float = 1.0  # 1 second cooldown between steals
	if is_herded and herder != leader and is_instance_valid(herder):
		if current_time - last_leader_switch_time < stealing_cooldown:
			return false  # Still on cooldown, can't steal yet
	
	# Roll the chance (skip when influence-driven transfer)
	var roll_success: bool = force_influence_transfer or (npc_randf() < chance)
	if roll_success:
		# Resist: chance animal resists; cooldown prevents spam. Disabled during playtests for deterministic transport.
		var resist_chance: float = 0.0
		var resist_disabled: bool = false
		var dc = get_node_or_null("/root/DebugConfig")
		if dc and dc.get("test_overrides") is Dictionary:
			resist_disabled = dc.test_overrides.get("herd_resist_disabled", false)
		if not resist_disabled and NPCConfig and "herd_resist_chance_base" in NPCConfig:
			resist_chance = NPCConfig.herd_resist_chance_base as float
		var resist_cooldown: float = 2.0
		if NPCConfig and "herd_resist_cooldown_sec" in NPCConfig:
			resist_cooldown = NPCConfig.herd_resist_cooldown_sec as float
		var last_resist: float = get_meta("herd_last_resist_time", -999.0)
		var on_cooldown: bool = (current_time - last_resist) < resist_cooldown
		if resist_chance > 0 and not on_cooldown and npc_randf() < resist_chance:
			set_meta("herd_last_resist_time", current_time)
			var herder_id: String = str(leader.get("npc_name")) if leader.get("npc_name") != null else (str(leader.name) if leader else "?")
			if leader.is_in_group("player"):
				herder_id = "Player"
			# Skip log in headless when player is herder (no human to see it; reduces log noise)
			var args: PackedStringArray = OS.get_cmdline_user_args()
			if not (args.has("--headless") and leader.is_in_group("player")):
				print("🐑 Resist: %s resisted herding by %s (%.0f%% base)" % [npc_name, herder_id, resist_chance * 100])
			return false  # Animal resisted - no transfer
		# Only log and set herder if not already herded by this leader
		var already_herded_by_leader: bool = (is_herded and herder == leader)
		
		if not already_herded_by_leader:
			# Capture old herder before overwriting (for agro recover trigger)
			var old_herder: Node2D = null
			var old_herder_name: String = ""
			if is_herded and herder != leader and is_instance_valid(herder):
				old_herder = herder
				@warning_ignore("incompatible_ternary")
				old_herder_name = herder.name if herder else "unknown"
			
			_start_herd(leader)  # Updates herded_count on both old and new herder
			last_leader_switch_time = current_time  # Update cooldown timer
			
			# Agro escalation: successful steal - push to CombatTick (Step 2)
			if old_herder and is_instance_valid(old_herder):
				var agro_add: float = 40.0
				if NPCConfig and "agro_steal_success" in NPCConfig:
					agro_add = NPCConfig.agro_steal_success as float
				if CombatTick:
					CombatTick.push_agro_event(old_herder, agro_add, "herd_steal_success", null)
			
			# Agro recover: notify old herder (caveman/clansman) that they lost this NPC so they can try to recover
			if old_herder and is_instance_valid(old_herder) and old_herder.get("npc_type") in ["caveman", "clansman"]:
				old_herder.set("lost_wildnpc", self)
				old_herder.set("agro_target", leader)
				# agro_meter > 0 from herd_steal_success push above makes is_agro true
				var old_fsm = old_herder.get("fsm")
				if old_fsm and "evaluation_timer" in old_fsm:
					old_fsm.evaluation_timer = 0.0

			
			var leader_name: String = str(leader.name) if leader else "unknown"
			if old_herder_name != "":
				UnifiedLogger.log_npc("NPC switched leaders (stolen): %s -> %s (chance: %.1f%%, distance: %.1f)" % [
					old_herder_name, leader_name, chance * 100.0, distance
				], {
					"npc": npc_name,
					"from": old_herder_name,
					"to": leader_name,
					"chance_percent": "%.1f" % (chance * 100.0),
					"distance": "%.1f" % distance
				}, UnifiedLogger.Level.INFO)
			else:
				UnifiedLogger.log_npc("NPC started following %s (chance: %.1f%%, distance: %.1f)" % [
					leader_name, chance * 100.0, distance
				], {
					"npc": npc_name,
					"leader": leader_name,
					"chance_percent": "%.1f" % (chance * 100.0),
					"distance": "%.1f" % distance
				}, UnifiedLogger.Level.INFO)
			
			var pi = get_node_or_null("/root/PlaytestInstrumentor")
			if pi and pi.is_enabled():
				var lname: String = str(leader.get("npc_name")) if leader.get("npc_name") != null else (str(leader.name) if leader else "?")
				pi.herd_try_chance(npc_name, lname, true, force_influence_transfer)
			# Force immediate FSM evaluation and state change to herd_state (high priority follow mode)
			# NPC must go into high priority follow mode as soon as they are put into a herd
			if fsm:
				# Immediately force state change to herd (bypass normal evaluation)
				# Herd state has priority 11.0 (high priority) and should always be entered when is_herded is true
				if is_herded and herder and is_instance_valid(herder):
					# Check if herd state can be entered (it should always be able to if is_herded is true)
					var states_dict = fsm.get("states")
					if states_dict and states_dict.has("herd"):
						var herd_state = states_dict.get("herd")
						if herd_state and herd_state.has_method("can_enter") and herd_state.can_enter():
							# Only log when we actually transition into herd (change_state no-ops if already herd)
							var prev_fsm: String = fsm.get_current_state_name() if fsm.has_method("get_current_state_name") else ""
							fsm.change_state("herd")
							var now_fsm: String = fsm.get_current_state_name() if fsm.has_method("get_current_state_name") else ""
							if prev_fsm != "herd" and now_fsm == "herd":
								print("🚨 HIGH PRIORITY FOLLOW: %s immediately entered herd state (following %s)" % [
									npc_name, leader_name
								])
					else:
						# Can't enter herd state - force FSM evaluation to find best state
						if "evaluation_timer" in fsm: fsm.evaluation_timer = 0.0
						if fsm.has_method("_evaluate_states"): fsm._evaluate_states()
				else:
					# No herd state found - force FSM evaluation
					if "evaluation_timer" in fsm: fsm.evaluation_timer = 0.0
					if fsm.has_method("_evaluate_states"): fsm._evaluate_states()
			else:
				# Not properly herded - force FSM evaluation
				if "evaluation_timer" in fsm: fsm.evaluation_timer = 0.0
				if fsm.has_method("_evaluate_states"): fsm._evaluate_states()
		
		return true
	else:
		# Failed steal attempt - add agro to herder (current owner) when challenger is NPC, not player
		if is_herded and herder != leader and is_instance_valid(herder):
			var is_player_leader: bool = leader.is_in_group("player") if leader else false
			var leader_type: String = leader.get("npc_type") as String if leader else ""
			if not is_player_leader and leader_type in ["caveman", "clansman"]:
				var agro_add: float = 20.0
				if NPCConfig and "agro_steal_attempt" in NPCConfig:
					agro_add = NPCConfig.agro_steal_attempt as float
				if CombatTick:
					CombatTick.push_agro_event(herder, agro_add, "herd_steal_attempt", null)
	return false

# Simplified herd break check - breaks herd if herder is too far away or dead
func _check_herd_break_distance() -> void:
	# Only check if being herded
	if not is_herded or not herder or not is_instance_valid(herder):
		return
	
	# Check if herder is dead - break herd immediately
	if herder.has_method("is_dead") and herder.is_dead():
		var herder_name: String = str(herder.name) if herder else "unknown"
		UnifiedLogger.log_npc("NPC lost herder %s (herder died)" % herder_name, {
			"npc": npc_name,
			"leader": herder_name,
			"reason": "herder_died"
		}, UnifiedLogger.Level.WARNING)
		if should_clear_clan_on_herder_death():
			var old_clan = clan_name
			set_clan_name("", "herder_died")
			print("🔄 %s released from herd - became wild (herder died, was in clan: %s)" % [npc_name, old_clan])
		elif (npc_type == "sheep" or npc_type == "goat") and clan_name != "":
			print("🔄 %s released from herd - kept clan %s (herder died)" % [npc_name, clan_name])
		else:
			print("🔄 %s released from herd - became wild (herder died)" % npc_name)
		_clear_herd()
		if fsm and "evaluation_timer" in fsm:
			fsm.evaluation_timer = 0.0
		return
	
	# Ordered follow: never break on distance; only on herder death (handled above)
	if follow_is_ordered:
		return
	
	# Only applies to NPCs with "herd" trait (women, sheep, goats)
	if not has_trait("herd") or (npc_type != "woman" and npc_type != "sheep" and npc_type != "goat"):
		return
	
	# Check if herder is still in range - break herd if out of range
	var herder_distance: float = global_position.distance_to(herder.global_position)
	var herd_break_distance: float = 600.0  # Herd breaks at 600px (per plan)
	if NPCConfig:
		var config_break = NPCConfig.get("herd_max_distance_before_break")
		if config_break != null:
			herd_break_distance = config_break as float
	
	if herder_distance > herd_break_distance:
		# Herder is outside herd break distance (600px) - break the herd
		@warning_ignore("incompatible_ternary")
		var herder_name_str: String = herder.name if herder else "unknown"
		UnifiedLogger.log_npc("NPC lost herder %s (outside range: %.1f > %.1f)" % [
			herder_name_str, herder_distance, herd_break_distance
		], {
			"npc": npc_name,
			"leader": herder_name_str,
			"distance": "%.1f" % herder_distance,
			"max_distance": "%.1f" % herd_break_distance
		}, UnifiedLogger.Level.WARNING)
		
		# Log herd break
		var herder_name: String = str(herder.name) if herder else "unknown"
		UnifiedLogger.log_herding("Herd detection: herd_broken_distance", {
			"npc": npc_name,
			"leader": herder_name,
			"event": "herd_broken_distance",
			"distance": "%.1f" % herder_distance,
			"herd_break_distance": "%.1f" % herd_break_distance
		})
		_clear_herd()
		if fsm and "evaluation_timer" in fsm:
			fsm.evaluation_timer = 0.0

# OLD HERD MENTALITY CODE REMOVED - Using direct trigger system instead
# The direct trigger system in herd_wildnpc_state.gd handles all herding now
# This function has been replaced with _check_herd_break_distance() above

# OLD HERD MENTALITY CODE REMOVED - All orphaned code deleted

func _apply_caveman_seek_push_behavior(_delta: float) -> void:
	# Cavemen actively seek out nearby entities to push them
	# This makes them move toward women and other cavemen to bump into them
	# ONLY active when in agro mode (pushing is basic combat)
	
	# Only seek/push when in agro mode
	if not is_agro:
		return
	
	# CRITICAL FIX: Don't seek push if target is also agro at us (prevents mutual push loops)
	if agro_target and is_instance_valid(agro_target):
		var target_is_agro: bool = agro_target.get("is_agro") if agro_target else false
		var target_agro_target = agro_target.get("agro_target") if agro_target else null
		if target_is_agro and target_agro_target == self:
			# Target is also agro at us - don't seek push (prevents mutual loops)
			# Let agro state handle movement instead
			return
	
	# Don't override important states (agro, build, etc.)
	if fsm:
		var current_state: String = fsm.current_state_name if fsm else ""
		if current_state in ["agro", "build"]:
			return  # Let these states handle movement
	
	# Only do this occasionally (not every frame) to avoid constant direction changes
	if not has_meta("last_seek_push_time"):
		set_meta("last_seek_push_time", 0.0)
	
	var current_time := Time.get_ticks_msec() / 1000.0
	var last_seek_time: float = get_meta("last_seek_push_time", 0.0)
	var seek_interval: float = 0.5  # Check every 0.5 seconds
	
	if current_time - last_seek_time < seek_interval:
		return
	
	set_meta("last_seek_push_time", current_time)
	
	# Get config values
	var seek_range: float = 200.0
	var seek_priority: float = 0.3
	if NPCConfig:
		seek_range = NPCConfig.caveman_seek_push_range
		seek_priority = NPCConfig.caveman_push_seek_priority
	
	# Roll chance to seek push target
	if npc_randf() > seek_priority:
		return  # Skip this check
	
	# Find nearby entities to push (within seek_range)
	var entities := get_tree().get_nodes_in_group("npcs")
	entities.append_array(get_tree().get_nodes_in_group("player"))
	
	var closest_target: Node2D = null
	var closest_distance: float = seek_range
	
	for entity in entities:
		if entity == self or not is_instance_valid(entity):
			continue
		# Skip dead NPCs
		if entity.has_method("is_dead") and entity.is_dead():
			continue
		var distance: float = global_position.distance_to(entity.global_position)
		if distance < closest_distance:
			closest_distance = distance
			closest_target = entity
	
	# If found a target, move toward it to push
	if closest_target and steering_agent:
		steering_agent.set_arrive_target(closest_target.global_position)

# OLD HERD MENTALITY CODE REMOVED - All orphaned attraction-based code deleted
# Direct trigger system in herd_wildnpc_state.gd handles all herding now

func _apply_caveman_push_mechanics(delta: float) -> void:
	# Cavemen push/bump into nearby entities (women, other cavemen, player)
	# ONLY active when in agro mode (cavemen push when aggressive)
	# Note: This function is only called when is_agro is true
	
	# Get push parameters from config
	var push_radius: float = 60.0
	var push_force: float = 500.0
	var agro_multiplier: float = 1.5
	if NPCConfig:
		push_radius = NPCConfig.caveman_push_radius
		push_force = NPCConfig.caveman_push_force
		agro_multiplier = NPCConfig.caveman_push_agro_multiplier
	
	# Apply agro multiplier (always active since this is only called in agro mode)
	push_force *= agro_multiplier
	
	var caveman_pos: Vector2 = global_position
	
	# Push women NPCs (use squared distance for performance)
	var npcs := get_tree().get_nodes_in_group("npcs")
	var push_radius_squared: float = push_radius * push_radius
	var min_distance_squared: float = 0.1 * 0.1
	
	for other_npc in npcs:
		if other_npc == self or not is_instance_valid(other_npc):
			continue
		# Skip dead NPCs
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue
		
		var other_type: String = other_npc.get("npc_type") if other_npc else ""
		# Only push other cavemen (not women or animals)
		if other_type != "caveman":
			continue  # Skip women, sheep, goats, etc.
		
		# Skip if same clan (don't push clan members)
		var other_clan: String = other_npc.get("clan_name") if other_npc else ""
		if other_clan != "" and other_clan == clan_name:
			continue  # Same clan, don't push
		# Don't push NPCs that are gathering or crafting (they must stay still)
		if other_npc.get("is_gathering") == true or other_npc.get("is_crafting") == true:
			continue
		
		if true:  # Only push cavemen
			var distance_squared: float = caveman_pos.distance_squared_to(other_npc.global_position)
			if distance_squared < push_radius_squared and distance_squared > min_distance_squared:
				var distance: float = sqrt(distance_squared)
				# Calculate push direction (away from caveman)
				var push_direction: Vector2 = (other_npc.global_position - caveman_pos).normalized()
				# Apply stronger push when closer
				var distance_factor: float = 1.0 - (distance / push_radius)  # 1.0 at 0 distance, 0.0 at push_radius
				var effective_force: float = push_force * distance_factor
				
				# Apply push to NPC velocity
				if other_npc is CharacterBody2D:
					var npc_velocity: Vector2 = other_npc.velocity
					npc_velocity += push_direction * effective_force * delta
					other_npc.velocity = npc_velocity
				
				# Also apply a small position offset for immediate feedback
				other_npc.global_position += push_direction * effective_force * delta * 0.1
	
	# Push player
	var player_nodes := get_tree().get_nodes_in_group("player")
	for player_node in player_nodes:
		if not is_instance_valid(player_node):
			continue
		
		var distance: float = caveman_pos.distance_to(player_node.global_position)
		if distance < push_radius and distance > 0.1:
			# Calculate push direction (away from caveman)
			var push_direction: Vector2 = (player_node.global_position - caveman_pos).normalized()
			# Apply stronger push when closer
			var distance_factor: float = 1.0 - (distance / push_radius)  # 1.0 at 0 distance, 0.0 at push_radius
			var effective_force: float = push_force * distance_factor
			
			# Apply push to player velocity
			if player_node is CharacterBody2D:
				var player_velocity: Vector2 = player_node.velocity
				player_velocity += push_direction * effective_force * delta
				player_node.velocity = player_velocity
			
			# Also apply a small position offset for immediate feedback
			player_node.global_position += push_direction * effective_force * delta * 0.1

func _timed_emergency_separation() -> Vector2:
	if LagProfiler and LagProfiler.is_enabled():
		var t0: int = Time.get_ticks_usec()
		var force: Vector2 = _get_emergency_separation_force()
		LagProfiler.record_section("separation", Time.get_ticks_usec() - t0)
		return force
	return _get_emergency_separation_force()


func _timed_sheep_grouping(delta: float) -> void:
	if LagProfiler and LagProfiler.is_enabled():
		var t0: int = Time.get_ticks_usec()
		_apply_sheep_grouping_behavior(delta)
		LagProfiler.record_section("sheep", Time.get_ticks_usec() - t0)
		return
	_apply_sheep_grouping_behavior(delta)


func _get_emergency_separation_force() -> Vector2:
	# Emergency separation force when NPCs are too close (prevents getting stuck)
	# This is a direct push-away force, stronger than normal separation
	var emergency_force := Vector2.ZERO
	var min_safe_distance: float = 25.0  # Minimum safe distance between NPCs
	var push_strength: float = 166.67  # 500/3 - reduced by 2/3; NPCs move 1/3 as far when pushed
	
	var neighbors: Array = []
	if HostileEntityIndex:
		neighbors = HostileEntityIndex.get_in_range(
			global_position, min_safe_distance, HostileEntityIndex.FILTER_NEARBY, self
		)
	else:
		neighbors = get_tree().get_nodes_in_group("npcs")
		neighbors.append_array(get_tree().get_nodes_in_group("player"))
	for other_npc in neighbors:
		if other_npc == self or not is_instance_valid(other_npc):
			continue
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue
		if not (other_npc is Node2D):
			continue
		var distance: float = global_position.distance_to((other_npc as Node2D).global_position)
		if distance < min_safe_distance and distance > 0.0:
			var direction: Vector2 = (global_position - (other_npc as Node2D).global_position).normalized()
			var push_force: float = (min_safe_distance - distance) / min_safe_distance * push_strength
			emergency_force += direction * push_force
	return emergency_force

func _count_herd_size(leader: Node2D) -> int:
	if HerdManager and leader and is_instance_valid(leader):
		return HerdManager.get_herd_size(leader)
	var count: int = 0
	var all_npcs := get_tree().get_nodes_in_group("npcs")
	for npc in all_npcs:
		if not is_instance_valid(npc):
			continue
		if npc.has_method("is_dead") and npc.is_dead():
			continue
		if npc.get("is_herded") != null and npc.is_herded:
			if npc.get("herder") != null and npc.herder == leader:
				count += 1
	return count

func _check_caveman_aggression() -> void:
	# FIXED: Cavemen should NOT agro at wild NPCs (women, goats, sheep)
	# They should ONLY agro at other cavemen intruders in their land claim
	# This function now only tracks herd size for reference, but does NOT trigger agro
	# Agro is only triggered by _check_land_claim_intrusion() when another caveman enters our land claim
	
	if not is_instance_valid(self):
		return
	
	# Only check for cavemen
	if npc_type != "caveman":
		return
	
	var _current_herd_size: int = _count_herd_size(self)
	# Reference only — agro is from land claim intrusion, not herd size changes

func _apply_defensive_herding_behavior(_delta: float) -> void:
	# AGRO DISABLED: System not ready for implementation
	# Defensive behavior logging disabled to prevent spam
	return
	
	# Cavemen should stay close to their women when threats (player or other cavemen) approach
	# Being closer increases proximity bonus and reduces chance of woman switching
	@warning_ignore("unreachable_code")
	if not is_instance_valid(self):
		return
	
	# Only apply when not in agro state (agro has its own behavior)
	if is_agro:
		return
	
	# Only apply when in herd_wildnpc state or when we have herded NPCs following us
	var current_state_name: String = ""
	if fsm and fsm.current_state:
		current_state_name = fsm.current_state.name if fsm.current_state.has_method("get") else ""
	
	var has_herded_women: bool = _count_herd_size(self) > 0
	
	# If we're not in herd_wildnpc state and have no herded NPCs, skip
	if current_state_name != "herd_wildnpc" and not has_herded_women:
		return
	
	# Find women that are following us (cache this check)
	# Only check periodically to reduce O(n) operations
	if not has_meta("last_herded_women_check_time"):
		set_meta("last_herded_women_check_time", 0.0)
	var last_check: float = get_meta("last_herded_women_check_time", 0.0)
	var current_time: float = Time.get_ticks_msec() / 1000.0
	
	# Cache herded women list and only update every 1 second
	var herded_women: Array[Node2D] = []
	var all_npcs: Array = []  # Declare once at function scope (get_nodes_in_group returns Array[Node])
	if current_time - last_check >= 1.0:
		all_npcs = get_tree().get_nodes_in_group("npcs")
		for npc_check in all_npcs:
			if not is_instance_valid(npc_check):
				continue
			# Skip dead NPCs
			if npc_check.has_method("is_dead") and npc_check.is_dead():
				continue
			var npc_type_str: String = npc_check.get("npc_type") if npc_check else ""
			# Check for all herdable NPCs (women, sheep, goats)
			if npc_type_str == "woman" or npc_type_str == "sheep" or npc_type_str == "goat":
				var npc_herder = npc_check.get("herder")
				if npc_herder == self:
					herded_women.append(npc_check)
		set_meta("last_herded_women_check_time", current_time)
		set_meta("cached_herded_women", herded_women)
	else:
		# Use cached list
		var cached = get_meta("cached_herded_women", [])
		herded_women = cached as Array[Node2D] if cached else []
	
	# Early exit if no herded women (before paying for the threat scan)
	if herded_women.is_empty():
		return
	if all_npcs.is_empty():
		all_npcs = get_tree().get_nodes_in_group("npcs") as Array
	
	# Check each herded woman for nearby threats
	var threat_detection_range: float = 300.0
	var threat_detection_range_squared: float = threat_detection_range * threat_detection_range
	var defensive_distance: float = 100.0  # Stay within this distance when defending
	
	# Cache player list once
	var player_nodes := get_tree().get_nodes_in_group("player")
	
	for woman in herded_women:
		if not is_instance_valid(woman):
			continue
		
		var threat_nearby: bool = false
		var woman_pos: Vector2 = woman.global_position
		
		# Check player (usually only 1)
		for player_node in player_nodes:
			if not is_instance_valid(player_node):
				continue
			var distance_squared: float = woman_pos.distance_squared_to(player_node.global_position)
			if distance_squared <= threat_detection_range_squared:
				threat_nearby = true
				break
		
		# Check other cavemen (only if player not a threat)
		if not threat_nearby:
			for other_npc in all_npcs:
				if other_npc == self or not is_instance_valid(other_npc):
					continue
				# Skip dead NPCs - they don't count as cavemen
				if other_npc.has_method("is_dead") and other_npc.is_dead():
					continue
				var other_type_prop = other_npc.get("npc_type")
				var other_type: String = other_type_prop as String if other_type_prop != null else ""
				if other_type == "caveman":
					var distance_squared: float = woman_pos.distance_squared_to(other_npc.global_position)
					if distance_squared <= threat_detection_range_squared:
						threat_nearby = true
						break
		
		# If threat detected, move closer to woman to defend her
		if threat_nearby:
			var distance_to_woman: float = global_position.distance_to(woman.global_position)
			if distance_to_woman > defensive_distance:
				# Move closer to woman - being closer increases our proximity bonus
				if steering_agent:
					steering_agent.set_target_node(woman)
					
					# AGRO DISABLED: System not ready for implementation
					# Log defensive behavior
					# var woman_name: String = woman.get("npc_name") if woman else "unknown"
					# UnifiedLogger.log("Caveman agro triggered: defending_herded_woman (target: %s, level: 0.0)" % woman_name, UnifiedLogger.Category.COMBAT, UnifiedLogger.Level.INFO, {
					# 	"npc": npc_name,
					# 	"trigger": "defending_herded_woman",
					# 	"target": woman_name,
					# 	"agro_level": "0.0"
					# })

func _find_agro_target() -> void:
	# Archived to backups/find_agro_target_20260921.gd — no callers.
	return

func get_want(want_name: String) -> Dictionary:
	for want in wants:
		if want.get("name") == want_name:
			return want
	return {}

func get_want_meter(want_name: String) -> float:
	var want := get_want(want_name)
	return want.get("meter", 0.0)

func get_debug_info() -> Dictionary:
	# Returns comprehensive debug info about this NPC
	var info := {
		"name": npc_name,
		"type": npc_type,
		"age": age,
		"quality_tier": quality_tier,
		"position": global_position,
		"velocity": velocity,
		"traits": traits.duplicate(),
		"wants": [],
		"buffs_debuffs": [],
		"stats": {}
	}
	
	# Add wants info
	for want in wants:
		info["wants"].append({
			"name": want.get("name"),
			"meter": want.get("meter"),
			"max": want.get("max"),
			"percent": (want.get("meter", 0.0) / want.get("max", 1.0)) * 100.0
		})
	
	# Add buffs/debuffs info
	for buff in buffs_debuffs:
		info["buffs_debuffs"].append({
			"name": buff.get("name"),
			"stat": buff.get("stat"),
			"mult": buff.get("mult"),
			"duration": buff.get("duration", 0.0)
		})
	
	# Add stats info
	if stats_component:
		info["stats"] = stats_component.get_all_stats()
	
	# Add FSM state
	if fsm:
		info["current_state"] = fsm.get_current_state_name()
		info["state_data"] = fsm.get_state_data()
	
	# Add inventory info
	if inventory:
		info["inventory_slots"] = inventory.slot_count
		info["inventory_items"] = []
		for i in range(inventory.slot_count):
			var slot = inventory.slots[i]
			if slot != null:
				info["inventory_items"].append({
					"slot": i,
					"type": slot.get("type"),
					"count": slot.get("count", 1)
				})
	
	return info


func _follower_is_party_rts_line_follower(follower: Node) -> bool:
	if not follower or not is_instance_valid(follower):
		return false
	var t: String = str(follower.get("npc_type")) if follower.get("npc_type") != null else ""
	if t != "caveman" and t != "clansman":
		return false
	return follower.get("follow_is_ordered") == true


func _leader_line_color_for_follower(follower: Node) -> Color:
	if _follower_is_party_rts_line_follower(follower):
		return YSortUtils.WORLD_OVERLAY_LINE_PARTY_COLOR
	return YSortUtils.WORLD_OVERLAY_LINE_HERD_COLOR


func _leader_line_width_for_follower(follower: Node) -> float:
	if _follower_is_party_rts_line_follower(follower):
		return YSortUtils.WORLD_OVERLAY_LINE_PARTY_WIDTH_PX
	return YSortUtils.WORLD_OVERLAY_LINE_WIDTH_PX


func _draw_leader_lines() -> void:
	# Draw lines from this leader to all their followers
	# Only for cavemen, clansmen, and player; skip when dead or when herded
	if (npc_type != "caveman" and npc_type != "clansman" and not is_in_group("player")) or is_herded:
		return
	if has_method("is_dead") and is_dead():
		return
	
	var followers: Array[Node2D] = _get_leader_line_followers()
	var n: int = followers.size()
	if n == 0:
		for line in _leader_line_pool:
			line.visible = false
		return
	for i in range(n):
		var follower: Node2D = followers[i]
		var line: Line2D = _ensure_leader_line(i)
		if not is_instance_valid(follower):
			line.visible = false
			continue
		line.visible = true
		line.default_color = _leader_line_color_for_follower(follower)
		line.width = _leader_line_width_for_follower(follower)
		line.points = PackedVector2Array([Vector2.ZERO, to_local(follower.global_position)])
	for i in range(n, _leader_line_pool.size()):
		_leader_line_pool[i].visible = false


func _get_leader_line_followers() -> Array[Node2D]:
	var followers: Array[Node2D] = []
	if HerdManager:
		followers.assign(HerdManager.get_herd(self))
		return followers
	var all_npcs := get_tree().get_nodes_in_group("npcs")
	for npc_check in all_npcs:
		if not is_instance_valid(npc_check) or npc_check == self:
			continue
		var is_herded_prop = npc_check.get("is_herded")
		var npc_is_herded: bool = is_herded_prop as bool if is_herded_prop != null else false
		if npc_is_herded and npc_check.get("herder") == self:
			followers.append(npc_check)
	return followers


func _ensure_leader_line(i: int) -> Line2D:
	if _leader_lines_container == null or not is_instance_valid(_leader_lines_container):
		_leader_lines_container = get_node_or_null("LeaderLines")
		if _leader_lines_container == null:
			_leader_lines_container = Node2D.new()
			_leader_lines_container.name = "LeaderLines"
			add_child(_leader_lines_container)
	while _leader_line_pool.size() <= i:
		var line := Line2D.new()
		line.width = YSortUtils.WORLD_OVERLAY_LINE_WIDTH_PX
		line.default_color = YSortUtils.WORLD_OVERLAY_LINE_HERD_COLOR
		line.z_as_relative = false
		line.z_index = YSortUtils.Z_BEHIND_ENTITIES
		_leader_lines_container.add_child(line)
		_leader_line_pool.append(line)
	return _leader_line_pool[i]

## Puts what he is carrying into the land claim's building inventory. Spears and stones stay. No-op until he is inside deposit range.
func dump_hunt_cargo() -> void:
	if (npc_type != "caveman" and npc_type != "clansman") or inventory == null:
		return
	var my_clan: String = get_clan_name()
	if my_clan == "":
		return
	var land_claim: Node2D = _find_land_claim_for_deposit(my_clan)
	if land_claim == null:
		return
	var claim_inventory = land_claim.get("inventory")
	if claim_inventory == null:
		return
	var items_to_deposit: Dictionary = {}
	var slot_n: int = inventory.slot_count
	for i in slot_n:
		var slot = inventory.slots[i]
		if slot == null or not slot is Dictionary:
			continue
		var item_type = slot.get("type")
		var item_count: int = int(slot.get("count", 0))
		if item_type == null or item_count <= 0:
			continue
		if not HuntStyleScript.bag_holds_for_hunt(int(item_type)):
			continue
		items_to_deposit[item_type] = int(items_to_deposit.get(item_type, 0)) + item_count
	if items_to_deposit.is_empty():
		return
	claim_inventory.consolidate_stacks()
	var total_deposited: int = 0
	var deposited_by_name: Dictionary = {}
	for item_type in items_to_deposit:
		var amount: int = int(items_to_deposit[item_type])
		if amount <= 0 or not claim_inventory.can_add_item(item_type, amount):
			continue
		if not claim_inventory.add_item(item_type, amount):
			continue
		if not inventory.remove_item(item_type, amount):
			claim_inventory.remove_item(item_type, amount)
			continue
		if ResourceData.is_food(item_type):
			ClaimFoodAudit.record(
				land_claim,
				claim_inventory,
				item_type as ResourceData.ResourceType,
				amount,
				"npc_deposit",
				{"npc": npc_name, "npc_type": npc_type}
			)
		total_deposited += amount
		var res_nm: String = ResourceData.get_resource_name(item_type)
		deposited_by_name[res_nm] = int(deposited_by_name.get(res_nm, 0)) + amount
	if total_deposited <= 0:
		return
	var pi_dep = get_node_or_null("/root/PlaytestInstrumentor")
	if pi_dep and pi_dep.is_enabled() and pi_dep.has_method("deposit_completed"):
		pi_dep.deposit_completed(npc_name, my_clan, deposited_by_name, total_deposited, npc_type)


# SIMPLIFIED AUTO-DEPOSIT: Clean flow - Check → Find claim → Group items → Deposit → Done
func _check_and_deposit_items() -> void:
	# SIMPLIFIED: Consolidate early returns - check everything upfront
	# Babies cannot deposit - only cavemen and clansmen can
	var is_clansman = (npc_type == "clansman")
	if (npc_type != "caveman" and npc_type != "clansman") or not inventory:
		return
	# Don't deposit while crafting - NPC needs stones to knap; deposit runs after exiting craft
	if fsm and "current_state_name" in fsm and fsm.current_state_name == "craft":
		return
	
	# SIMPLIFIED: Cooldown check (prevent multiple rapid deposits)
	var current_time: float = Time.get_ticks_msec() / 1000.0
	var last_deposit: float = get_meta("last_deposit_time", 0.0)
	if current_time - last_deposit < 1.0:  # 1 second cooldown
		return
	
	# CRITICAL FIX: Check interval - prioritize deposit when inventory is full
	# Check more frequently (0.1s) when inventory is full to prevent getting stuck at perimeter
	var last_check: float = get_meta("last_deposit_check_time", 0.0)
	var check_interval: float = 0.5  # Default 0.5 seconds
	var inv_used_slots: int = inventory.get_used_slots() if inventory.has_method("get_used_slots") else 0
	# 80% of 5 slots normally; when herding 2+, treat as "should deposit" with any items (not 80% full)
	var inventory_full_threshold: int = 4
	var herding_two_plus: bool = herded_count >= 2
	if herding_two_plus:
		inventory_full_threshold = 1  # Any occupied slot → eligible for deposit cadence
	
	# Frequent checks when near-full (4+) or herding 2+ with any items (threshold 1)
	if inv_used_slots >= inventory_full_threshold:
		check_interval = 0.1
	elif _inventory_has_depositable_food():
		var claim_food_total: int = _claim_food_total()
		var needs_bootstrap: bool = BalanceConfig != null and claim_food_total < maxi(1, int(BalanceConfig.claim_food_bootstrap_min_items))
		if needs_bootstrap or _claim_food_days_buffer() < _claim_food_buffer_critical_days():
			check_interval = 0.15
	
	if current_time - last_check < check_interval:
		return
	set_meta("last_deposit_check_time", current_time)
	
	# SIMPLIFIED: Early exit if no items (use helper function if available)
	if inventory.has_method("get_used_slots") and inventory.get_used_slots() == 0:
		return
	
	# SIMPLIFIED: Find land claim (extract to helper)
	var my_clan: String = get_clan_name()
	if my_clan == "":
		return
	
	var land_claim: Node2D = _find_land_claim_for_deposit(my_clan)
	if not land_claim:
		return
	
	var claim_inventory = land_claim.get("inventory")
	if not claim_inventory:
		return
	
	# Group ALL items by type (keep personal food only when claim buffer is healthy)
	var claim_buffer: float = _claim_food_days_buffer()
	var claim_food_total: int = _claim_food_total()
	var food_to_keep: int = 1
	if BalanceConfig and BalanceConfig.has_method("get_deposit_food_keep_count"):
		food_to_keep = BalanceConfig.get_deposit_food_keep_count(claim_buffer, claim_food_total)
	elif NPCConfig:
		food_to_keep = NPCConfig.food_items_to_keep_in_inventory
	var items_to_deposit: Dictionary = {}  # Type -> Amount
	var total_items_before: int = 0
	var _total_food_items: int = 0  # Track total food items across all slots (for future use)
	
	# First pass: Count total food items first (needed to keep only 1 food total)
	for i in range(inventory.slot_count):
		var slot = inventory.slots[i]
		if slot == null or not slot is Dictionary:
			continue
		var item_type = slot.get("type")
		var item_count: int = slot.get("count", 0) as int
		if item_type != null and item_count > 0 and ResourceData.is_food(item_type):
			_total_food_items += item_count
	
	# Second pass: Collect ALL items and group by type (deposit all except 1 food total)
	var food_kept: int = 0  # Track how many food items we've kept
	for i in range(inventory.slot_count):
		var slot = inventory.slots[i]
		if slot == null or not slot is Dictionary:
			continue
		
		var item_type = slot.get("type")
		var item_count: int = slot.get("count", 0) as int
		
		if item_type == null or item_count <= 0:
			continue
		
		total_items_before += item_count
		var is_food: bool = ResourceData.is_food(item_type)
		var amount_to_deposit: int = item_count
		
		# For food: keep only 1 food item TOTAL across all food types
		if is_food:
			var food_to_deposit_from_slot: int = item_count
			if food_kept < food_to_keep:
				# Keep some food from this slot
				var food_to_keep_from_slot: int = mini(food_to_keep - food_kept, item_count)
				food_kept += food_to_keep_from_slot
				food_to_deposit_from_slot = item_count - food_to_keep_from_slot
			amount_to_deposit = food_to_deposit_from_slot
		
		# Group by type (sum amounts for same type across multiple slots)
		if amount_to_deposit > 0:
			items_to_deposit[item_type] = items_to_deposit.get(item_type, 0) + amount_to_deposit
	
	if items_to_deposit.is_empty():
		return
	
	# CRITICAL: Check if land claim inventory has space before attempting deposit
	claim_inventory.consolidate_stacks()
	var blocked_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE
	for item_type in items_to_deposit:
		var amount: int = items_to_deposit[item_type]
		if amount > 0 and not claim_inventory.can_add_item(item_type, amount):
			blocked_type = item_type
			break
	if blocked_type != ResourceData.ResourceType.NONE:
		var used_slots = claim_inventory.get_used_slots()
		var total_slots = claim_inventory.slot_count
		var last_full_warning: float = get_meta("last_full_claim_warning", 0.0)
		if current_time - last_full_warning >= 5.0:
			if DebugConfig and DebugConfig.has_method("allow_gameplay_prints") and DebugConfig.allow_gameplay_prints():
				print("⚠️ AUTO-DEPOSIT: %s cannot deposit - land claim '%s' has no room for %s (%d/%d slots used)" % [
					npc_name, my_clan, ResourceData.get_resource_name(blocked_type), used_slots, total_slots
				])
			set_meta("last_full_claim_warning", current_time)
		var pi_full = get_node_or_null("/root/PlaytestInstrumentor")
		if pi_full and pi_full.is_enabled() and pi_full.has_method("deposit_failed"):
			pi_full.deposit_failed(npc_name, my_clan, "claim_full")
		return
	
	# Deposit grouped items (single transaction per type)
	var total_deposited: int = 0
	var distance: float = global_position.distance_to(land_claim.global_position)
	var deposited_by_name: Dictionary = {}
	
	for item_type in items_to_deposit:
		var amount: int = items_to_deposit[item_type]
		if amount <= 0:
			continue
		
		# Add to land claim first
		if not claim_inventory.add_item(item_type, amount):
			if DebugConfig and DebugConfig.has_method("allow_gameplay_prints") and DebugConfig.allow_gameplay_prints():
				print("⚠️ AUTO-DEPOSIT: %s failed to add %d %s to land claim '%s' - inventory became full during deposit (used: %d/%d slots)" % [
				npc_name, amount, ResourceData.get_resource_name(item_type) if item_type != null else "items",
				my_clan, claim_inventory.get_used_slots(), claim_inventory.slot_count
			])
			var pi_add = get_node_or_null("/root/PlaytestInstrumentor")
			if pi_add and pi_add.is_enabled() and pi_add.has_method("deposit_failed"):
				pi_add.deposit_failed(npc_name, my_clan, "claim_inventory_full", item_type as int, amount)
			break
		if land_claim and ResourceData.is_food(item_type):
			ClaimFoodAudit.record(
				land_claim,
				claim_inventory,
				item_type as ResourceData.ResourceType,
				amount,
				"npc_deposit",
				{"npc": npc_name, "npc_type": npc_type}
			)
		
		# Then remove from NPC inventory (this handles multiple slots automatically)
		if not inventory.remove_item(item_type, amount):
			print("⚠️ AUTO-DEPOSIT: %s failed to remove %d %s from inventory" % [npc_name, amount, ResourceData.get_resource_name(item_type) if item_type != null else "items"])
			var pi_rm = get_node_or_null("/root/PlaytestInstrumentor")
			if pi_rm and pi_rm.is_enabled() and pi_rm.has_method("deposit_failed"):
				pi_rm.deposit_failed(npc_name, my_clan, "inventory_remove_failed", item_type as int, amount)
			# Rollback: remove from land claim if remove failed
			claim_inventory.remove_item(item_type, amount)
			continue
		
		total_deposited += amount
		if ResourceData.is_food(item_type) and land_claim:
			land_claim.set_meta("session_food_deposited", int(land_claim.get_meta("session_food_deposited", 0)) + amount)
		var res_nm: String = ResourceData.get_resource_name(item_type) if item_type != null else str(item_type)
		deposited_by_name[res_nm] = int(deposited_by_name.get(res_nm, 0)) + amount
		
		# Track deposit by resource type in competition tracker
		var competition_tracker = get_node_or_null("/root/CompetitionTracker")
		if competition_tracker and competition_tracker.has_method("record_deposit"):
			competition_tracker.record_deposit(npc_name, my_clan, item_type, amount)
	
	# SIMPLIFIED: Log and set cooldown if deposit succeeded
	if total_deposited > 0:
		set_meta("last_deposit_time", current_time)
		var pi_dep = get_node_or_null("/root/PlaytestInstrumentor")
		if pi_dep and pi_dep.is_enabled() and pi_dep.has_method("deposit_completed"):
			pi_dep.deposit_completed(npc_name, my_clan, deposited_by_name, total_deposited, npc_type)
		if herding_two_plus:
			if pi_dep and pi_dep.has_method("deposit_while_herding"):
				pi_dep.deposit_while_herding(npc_name, herded_count, total_deposited)
		var activity_tracker = get_node_or_null("/root/NPCActivityTracker")
		if activity_tracker and activity_tracker.has_method("log_deposit"):
			activity_tracker.log_deposit(str(get_instance_id()), total_deposited)
		var hunt_u: int = int(get_meta("hunt_butcher_units", 0))
		if hunt_u > 0:
			var pi_hunt = get_node_or_null("/root/PlaytestInstrumentor")
			if pi_hunt and pi_hunt.is_enabled() and pi_hunt.has_method("hunt_deposit"):
				var hunt_items_by_name: Dictionary = {}
				for itype in items_to_deposit.keys():
					var nm: String = ResourceData.get_resource_name(itype) if itype != null else str(itype)
					hunt_items_by_name[nm] = int(items_to_deposit[itype])
				pi_hunt.hunt_deposit(npc_name, hunt_items_by_name, hunt_u)
			if has_meta("hunt_butcher_units"):
				remove_meta("hunt_butcher_units")
			for lk in ["hunt_loot_meat", "hunt_loot_hide", "hunt_loot_bone"]:
				if has_meta(lk):
					remove_meta(lk)
		var remaining_items: int = inventory.get_used_slots() if inventory.has_method("get_used_slots") else 0
		var log_msg = "✅ AUTO-DEPOSIT: %s deposited %d items (%d total before, %d remaining) to land claim '%s' (distance: %.1fpx)" % [
			npc_name, total_deposited, total_items_before, remaining_items, my_clan, distance
		]
		if DebugConfig and DebugConfig.has_method("allow_gameplay_prints") and DebugConfig.allow_gameplay_prints():
			print(log_msg)
		if is_clansman:
			UnifiedLogger.log_npc("🧑 CLANSMAN DEPOSIT: %s deposited %d items (%d before, %d remaining) to '%s' (%.1fpx)" % [
				npc_name, total_deposited, total_items_before, remaining_items, my_clan, distance
			], {
				"npc": npc_name, "action": "deposit", "items_deposited": total_deposited,
				"items_before": total_items_before, "items_remaining": remaining_items, "clan": my_clan, "distance": "%.1f" % distance
			}, UnifiedLogger.Level.INFO)
		
		# USER REQUIREMENT: After deposit, immediately go back to herd mode
		# Trigger immediate FSM evaluation to check if herd_wildnpc can enter
		# Clear any deposit-related flags
		remove_meta("moving_to_deposit")
		if has_meta("is_depositing"):
			remove_meta("is_depositing")
		
		# Force immediate state evaluation - caveman should go back to herding
		if fsm and "evaluation_timer" in fsm:
			fsm.evaluation_timer = 0.0  # Force immediate evaluation
		if fsm and fsm.has_method("_evaluate_states"):
			fsm._evaluate_states()  # Evaluate now - herd_wildnpc (10.6) should take priority
	else:
		# No items deposited - check if it's just 1 food item (expected behavior, don't warn)
		if total_items_before == 0:
			return  # No items at all (expected)
		
		# Check if remaining item is food (we keep 1 food item, so this is expected)
		var remaining_items: int = inventory.get_used_slots() if inventory.has_method("get_used_slots") else 0
		
		# Check if all remaining items are food (we keep 1 food total, so if all remaining are food, it's expected)
		if remaining_items > 0:
			var all_food: bool = true
			var total_food_count: int = 0
			for i in range(inventory.slot_count):
				var slot = inventory.slots[i]
				if slot != null and slot is Dictionary:
					var item_type = slot.get("type")
					var item_count: int = slot.get("count", 0) as int
					if item_type != null and item_count > 0:
						if ResourceData.is_food(item_type):
							total_food_count += item_count
						else:
							all_food = false
							break
			
			# If all remaining items are food and we have 1 or less food item, that's expected (we keep 1 food)
			if all_food and total_food_count <= 1:
				return  # All remaining items are food and we're keeping 1 - expected, don't warn
		
		# Single item check (backup)
		if remaining_items == 1 and total_items_before == 1:
			# Only 1 item remains - check if it's food (expected to keep 1 food)
			var has_food: bool = false
			for i in range(inventory.slot_count):
				var slot = inventory.slots[i]
				if slot != null and slot is Dictionary:
					var item_type = slot.get("type")
					if item_type != null and ResourceData.is_food(item_type):
						has_food = true
						break
			if has_food:
				return  # Only 1 food item kept - this is expected, don't warn
		
		# Otherwise, something might be wrong - log it
		print("⚠️ AUTO-DEPOSIT: %s has %d items but deposited 0 (remaining: %d slots) - check if deposit failed" % [npc_name, total_items_before, remaining_items])
		var pi_zero = get_node_or_null("/root/PlaytestInstrumentor")
		if pi_zero and pi_zero.is_enabled() and pi_zero.has_method("deposit_failed"):
			pi_zero.deposit_failed(npc_name, my_clan, "deposit_zero")

func _claim_food_days_buffer() -> float:
	var my_clan: String = get_clan_name()
	if my_clan == "":
		return 99.0
	var claim: Node2D = _find_land_claim_for_deposit(my_clan)
	if claim and claim.has_meta("food_days_buffer"):
		return float(claim.get_meta("food_days_buffer"))
	return 99.0


func _claim_food_total() -> int:
	var my_clan: String = get_clan_name()
	if my_clan == "":
		return 0
	var claim: Node2D = _find_land_claim_for_deposit(my_clan)
	if not claim:
		# Fall back to any claim in clan (may be outside deposit range while herding).
		for c in get_tree().get_nodes_in_group("land_claims"):
			if not is_instance_valid(c):
				continue
			var cc: String = c.get("clan_name") as String if c.get("clan_name") != null else ""
			if cc == my_clan:
				claim = c
				break
	if not claim:
		return 0
	var inv = claim.get("inventory")
	if not inv or not inv.has_method("get_count"):
		return 0
	return (
		inv.get_count(ResourceData.ResourceType.BERRIES)
		+ inv.get_count(ResourceData.ResourceType.GRAIN)
		+ inv.get_count(ResourceData.ResourceType.BREAD)
		+ inv.get_count(ResourceData.ResourceType.MUSHROOM)
		+ inv.get_count(ResourceData.ResourceType.BUGS)
		+ inv.get_count(ResourceData.ResourceType.NUTS)
		+ inv.get_count(ResourceData.ResourceType.MEAT)
		+ inv.get_count(ResourceData.ResourceType.MILK)
	)


func _claim_food_buffer_critical_days() -> float:
	if BalanceConfig:
		return maxf(float(BalanceConfig.clan_food_buffer_critical_days), 0.1)
	return 0.5


func _inventory_has_depositable_food() -> bool:
	if not inventory:
		return false
	for food_type in ResourceData.EDIBLE_FOOD_TYPES:
		if inventory.get_count(food_type) > 0:
			return true
	return false


# Helper to find land claim for deposit (NPCs must be within deposit_range of center)
@warning_ignore("shadowed_variable")
func _find_land_claim_for_deposit(clan_name: String) -> Node2D:
	var deposit_dist: float = 100.0
	if NPCConfig:
		deposit_dist = NPCConfig.deposit_range

	var land_claims := get_tree().get_nodes_in_group("land_claims")
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		
		var claim_clan: String = claim.get("clan_name") as String if claim.get("clan_name") != null else ""
		if claim_clan != clan_name:
			continue
		
		var distance: float = global_position.distance_to(claim.global_position)
		if distance <= deposit_dist:
			return claim
	
	return null

func _apply_sheep_grouping_behavior(_delta: float) -> void:
	# Sheep try to stay near other sheep (grouping behavior)
	# This makes sheep naturally cluster together
	if not is_instance_valid(self):
		return
	
	# Only apply when not herded (herded sheep follow their leader)
	if is_herded:
		return
	
	# Don't override steering when headed to a farm/dairy - building assignment takes priority
	if workplace_building and is_instance_valid(workplace_building):
		return
	
	var nearby_sheep: Array[Node2D] = []
	var grouping_range: float = 150.0
	var my_pos: Vector2 = global_position
	var candidates: Array = []
	if HostileEntityIndex:
		candidates = HostileEntityIndex.get_in_range(
			my_pos, grouping_range, HostileEntityIndex.FILTER_NEARBY, self
		)
	else:
		candidates = get_tree().get_nodes_in_group("npcs")
	for other_npc in candidates:
		if other_npc == self or not is_instance_valid(other_npc):
			continue
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue
		var other_type: String = str(other_npc.get("npc_type")) if other_npc.get("npc_type") != null else ""
		if other_type == "sheep" and other_npc is Node2D:
			nearby_sheep.append(other_npc as Node2D)
	
	# Log grouping behavior occasionally
	if not has_meta("last_grouping_log_time"):
		set_meta("last_grouping_log_time", 0.0)
	var last_grouping_log: float = get_meta("last_grouping_log_time", 0.0)
	var current_time: float = Time.get_ticks_msec() / 1000.0
	if current_time - last_grouping_log > 10.0:  # Log every 10 seconds
		UnifiedLogger.log_herding("Herd detection: sheep_grouping", {
			"npc": npc_name,
			"leader": "grouping",
			"event": "sheep_grouping",
			"nearby_sheep": str(nearby_sheep.size()),
			"grouping_range": "%.1f" % grouping_range
		}, UnifiedLogger.Level.DEBUG)
		set_meta("last_grouping_log_time", current_time)
	
	# If we found nearby sheep, move toward the group center
	if nearby_sheep.size() > 0:
		var group_center: Vector2 = Vector2.ZERO
		for sheep in nearby_sheep:
			group_center += sheep.global_position
		group_center /= nearby_sheep.size()
		
		# Move toward group center (but not too close - maintain some spacing)
		var distance_to_center: float = global_position.distance_to(group_center)
		var desired_distance: float = 40.0  # Desired distance from group center
		
		if distance_to_center > desired_distance:
			# Move toward group center
			var direction: Vector2 = (group_center - global_position).normalized()
			if steering_agent:
				# Use steering to move toward group center
				var target_pos: Vector2 = group_center - direction * desired_distance
				steering_agent.set_target_position(target_pos)
		else:
			# Close enough to group center - clear target to prevent getting stuck
			if steering_agent:
				# Set to wander mode if close enough to group
				steering_agent.set_wander(global_position, 50.0)  # Small wander radius when grouped

func _check_and_assign_to_building() -> void:
	# OccupationSystem: animals and women request slot, path, confirm on arrival
	if not is_instance_valid(self):
		return
	if npc_type != "sheep" and npc_type != "goat" and npc_type != "woman":
		return
	if clan_name == "":
		return
	if not OccupationSystem:
		return
	var target: Node2D = OccupationSystem.get_workplace(self) as Node2D
	if target:
		# Already OCCUPIED = we're in the building, don't steer
		if OccupationSystem.get_ref_state(self) == OccupationSystem.OccupationState.OCCUPIED:
			workplace_building = null
			return
		# RESERVED - path and try confirm when close
		workplace_building = target
		var dist: float = global_position.distance_to(target.global_position)
		var living_hut_walk: bool = npc_type == "woman" and int(target.get("building_type")) == int(ResourceData.ResourceType.LIVING_HUT)
		if living_hut_walk:
			HutWomanWorkPresence.steer_to_hut_foot(self)
		elif steering_agent and not (npc_type == "woman" and HutWomanWorkPresence.is_living_hut_occupant(self)):
			steering_agent.set_target_position(target.global_position)
		# Timeout: unassign after 12s if not close (was 5s - too aggressive for distant animals)
		var assign_time: float = get_meta("assigned_building_since", 0.0) as float
		var now_sec: float = Time.get_ticks_msec() / 1000.0
		if assign_time > 0.0 and (now_sec - assign_time) > 12.0 and dist >= ANIMAL_ENTER_RANGE:
			OccupationDiagLogger.log("ANIMAL_ASSIGN_TIMEOUT", {"npc": npc_name, "building": target.name, "dist": roundf(dist), "elapsed_s": roundf(now_sec - assign_time)})
			OccupationSystem.unassign(self, "timeout")
			workplace_building = null
			remove_meta("assigned_building_since")
			return
		if dist < ANIMAL_ENTER_RANGE:
			if OccupationSystem.get_ref_state(self) == OccupationSystem.OccupationState.RESERVED:
				var ok: bool = OccupationSystem.confirm_arrival(self)
				if ok:
					OccupationDiagLogger.log("ANIMAL_ENTERED_BUILDING", {"npc": npc_name, "building": target.name, "type": npc_type})
					workplace_building = null
					remove_meta("assigned_building_since")
					if npc_type == "woman" and int(target.get("building_type")) == int(ResourceData.ResourceType.LIVING_HUT):
						HutWomanWorkPresence.steer_to_hut_foot(self)
					elif steering_agent:
						var graze_at: Vector2 = target.global_position if target is Node2D else global_position
						steering_agent.set_wander(graze_at, 96.0)
		return
	# No assignment - retry throttle
	var now: float = Time.get_ticks_msec() / 1000.0
	var next_retry: float = get_meta("next_occupation_retry_time", 0.0) as float
	if now < next_retry:
		return
	var result: Dictionary = OccupationSystem.request_slot(self)
	if result.is_empty():
		set_meta("next_occupation_retry_time", now + 1.5)
		return
	var bld: BuildingBase = result.get("building") as BuildingBase
	if not bld or not is_instance_valid(bld):
		return
	workplace_building = bld as Node2D
	set_meta("assigned_building_since", now)
	set_meta("next_occupation_retry_time", now + 1.5)
	if steering_agent:
		steering_agent.set_target_position(bld.global_position)
	OccupationDiagLogger.log("ANIMAL_ASSIGNED_TO_BUILDING", {"npc": npc_name, "type": npc_type, "building": bld.name})
	var bt = bld.get("building_type")
	var building_type_name: String = ResourceData.get_resource_name(bt) if bt != null else "unknown"
	UnifiedLogger.log_npc("Action started: assign_to_building (building: %s)" % building_type_name, {
		"npc": npc_name,
		"action": "assign_to_building",
		"target": building_type_name,
		"npc_type": npc_type,
		"building": str(bld.name),
		"distance": "%.1f" % global_position.distance_to(bld.global_position)
	})

func _building_is_physically_full(building: Node2D) -> bool:
	"""True when all animal slots have animals (ignores reservations). Used for 'give up' check."""
	if not building or not is_instance_valid(building):
		return true
	# Only Farm/Dairy have animal_slots; LandClaim etc. return false (don't give up)
	var bt = building.get("building_type")
	if bt == null or (bt != ResourceData.ResourceType.FARM and bt != ResourceData.ResourceType.DAIRY_FARM):
		return false
	if not "animal_slots" in building or building.animal_slots.size() == 0:
		return false
	var filled := 0
	var slots: Array = building.animal_slots
	for i in slots.size():
		var n = slots[i]
		if n != null and is_instance_valid(n):
			filled += 1
	return filled >= slots.size()

func _check_land_claim_intrusion(delta: float) -> void:
	# Check if any intruders (player, enemy cavemen, enemy clansmen) are in our land claim
	# If so, rapidly increase agro_meter for combat entry
	var my_claim: Node2D = null
	var claim_pos: Vector2 = Vector2.ZERO
	var claim_radius: float = 400.0
	var filter_clan: String = clan_name if clan_name else ""
	
	# Defenders use defend_target as the claim they're defending (Step 7). Run even without clan_name.
	var dt = get("defend_target")
	if dt != null and is_instance_valid(dt):
		my_claim = dt
		claim_pos = my_claim.global_position
		var rp = my_claim.get("radius")
		if rp != null:
			claim_radius = rp as float
		var cp = my_claim.get("clan_name")
		if cp != null and cp is String and (cp as String) != "":
			filter_clan = cp as String
	elif clan_name and clan_name != "":
		# Match get_my_land_claim(): prefer LandClaim, else Campfire (same clan)
		var land_claims := get_tree().get_nodes_in_group("land_claims")
		var fallback_territory: Node2D = null
		for claim in land_claims:
			if not is_instance_valid(claim):
				continue
			var claim_clan_prop = claim.get("clan_name")
			var c: String = claim_clan_prop as String if claim_clan_prop != null else ""
			if c != clan_name:
				continue
			if claim is LandClaim:
				my_claim = claim as Node2D
				claim_pos = my_claim.global_position
				var radius_prop = my_claim.get("radius")
				if radius_prop != null:
					claim_radius = radius_prop as float
				filter_clan = clan_name
				break
			fallback_territory = claim as Node2D
		if not my_claim and fallback_territory:
			my_claim = fallback_territory
			claim_pos = my_claim.global_position
			var rp2 = my_claim.get("radius")
			if rp2 != null:
				claim_radius = rp2 as float
			filter_clan = clan_name
	
	if not my_claim:
		return  # No territory (flag/campfire) found

	# Step 5: Prefer EnemiesInClaim (event-driven) when available; else scan
	var intruders: Array = []
	if my_claim.has_method("get_enemies_in_claim"):
		intruders = my_claim.get_enemies_in_claim()
	else:
		var all_npcs := get_tree().get_nodes_in_group("npcs")
		var player_nodes := get_tree().get_nodes_in_group("player")
		for other_npc in all_npcs:
			if not is_instance_valid(other_npc) or other_npc == self:
				continue
			if other_npc.has_method("is_dead") and other_npc.is_dead():
				continue
			var other_type: String = other_npc.get("npc_type") if other_npc else ""
			if other_type != "caveman" and other_type != "clansman":
				continue
			var other_clan: String = other_npc.get("clan_name") if other_npc else ""
			if filter_clan != "" and other_clan == filter_clan:
				continue
			if claim_pos.distance_to(other_npc.global_position) <= claim_radius:
				intruders.append(other_npc)
		for player_node in player_nodes:
			if not is_instance_valid(player_node):
				continue
			if claim_pos.distance_to(player_node.global_position) <= claim_radius:
				if not my_claim.get("player_owned"):
					intruders.append(player_node)
	
	# If intruders found, report to land claim for emergency defend (throttling at claim)
	if intruders.size() > 0 and my_claim and my_claim.has_method("report_raid"):
		if intruders.size() >= 2:
			my_claim.report_raid()
		else:
			my_claim.report_intruder()
	
	# If intruders found, push agro event only when within our perception range
	if intruders.size() > 0:
		var perception_range: float = 300.0
		if NPCConfig:
			var pr = NPCConfig.get("agro_perception_range")
			if pr != null:
				perception_range = pr as float
		var agro_increase_rate: float = 50.0
		var nearest_intruder: Node2D = null
		var nearest_distance: float = INF
		for intruder in intruders:
			if not is_instance_valid(intruder):
				continue
			var d: float = global_position.distance_to(intruder.global_position)
			if d < nearest_distance and d <= perception_range:
				nearest_distance = d
				nearest_intruder = intruder
		if nearest_intruder and CombatTick and not _skip_agro_meter_pumps():
			CombatTick.push_agro_event(self, agro_increase_rate * delta, "intrusion", nearest_intruder)

func _check_proximity_agro(delta: float) -> void:
	"""Proximity agro: enemy within config radius of this NPC builds agro. No claim required. Capped by agro_perception_range."""
	if npc_type != "caveman" and npc_type != "clansman":
		return
	if _skip_agro_meter_pumps():
		return
	var radius: float = 380.0
	var rate: float = 50.0
	if NPCConfig:
		var r = NPCConfig.get("proximity_agro_radius")
		if r != null:
			radius = r as float
		var rt = NPCConfig.get("proximity_agro_rate")
		if rt != null:
			rate = rt as float
		var pr = NPCConfig.get("agro_perception_range")
		if pr != null:
			radius = minf(radius, pr as float)
	var enemies: Array = []
	if HostileEntityIndex:
		enemies = HostileEntityIndex.get_enemies_in_range(global_position, radius, self)
	else:
		var pa: PerceptionArea = get_node_or_null("DetectionArea") as PerceptionArea
		if pa:
			enemies = pa.get_enemies_in_range(global_position, radius, self)
	var nearest_enemy: Node2D = null
	var nearest_d: float = radius + 1.0
	for other in enemies:
		if not is_instance_valid(other):
			continue
		var d: float = global_position.distance_to(other.global_position)
		if d < nearest_d:
			nearest_d = d
			nearest_enemy = other as Node2D
	if nearest_enemy and CombatTick:
		var pi = get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.has_method("perception_query"):
			pi.perception_query(npc_name, "proximity", enemies.size(), radius)
		var rate_mult: float = 1.0
		var ctx = get("command_context") if get("command_context") != null else {}
		if ctx.get("mode") == "GUARD":
			rate_mult = 1.5  # Agro raises faster in guard mode
		CombatTick.push_agro_event(self, rate * rate_mult * delta, "proximity", nearest_enemy)

func _check_area_of_agro(delta: float) -> void:
	"""AOA: (1) On claim — inner zone vs enemies near us while we have a claim. (2) Wilderness — personal-space bubble for cavemen/clansmen vs hostile cavemen/clansmen even with no claim."""
	if _skip_agro_meter_pumps():
		return
	var aoa_radius: float = 200.0
	var perception_cap: float = 300.0
	if NPCConfig:
		var r = NPCConfig.get("area_of_agro_radius")
		if r != null:
			aoa_radius = r as float
		var pr = NPCConfig.get("agro_perception_range")
		if pr != null:
			perception_cap = pr as float
	aoa_radius = minf(aoa_radius, perception_cap)

	if HostileEntityIndex == null:
		var pa: PerceptionArea = get_node_or_null("DetectionArea") as PerceptionArea
		if not pa:
			return

	# AOP = our land claim radius when we have a claim
	var aop_radius: float = 400.0
	var claim: Node2D = get("defend_target") if get("defend_target") != null else null
	if not claim and clan_name != "":
		var claims := get_tree().get_nodes_in_group("land_claims")
		for c in claims:
			if not is_instance_valid(c):
				continue
			if c.get("clan_name") == clan_name:
				claim = c as Node2D
				break
	if claim and is_instance_valid(claim):
		var rp = claim.get("radius")
		if rp != null:
			aop_radius = rp as float

	# Wilderness personal space: cavemen/clansmen without a valid claim still get tight AOA vs enemies (not claim-only)
	if not claim or not is_instance_valid(claim):
		if npc_type == "caveman" or npc_type == "clansman":
			_push_aoa_agro_for_enemies(delta, aoa_radius, "aoa_wilderness")
		return

	var claim_aoa: float = minf(aoa_radius, aop_radius)
	var nearby_enemies: Array = []
	if HostileEntityIndex:
		nearby_enemies = HostileEntityIndex.get_enemies_in_range(global_position, claim_aoa, self)
	else:
		var pa2: PerceptionArea = get_node_or_null("DetectionArea") as PerceptionArea
		if pa2:
			nearby_enemies = pa2.get_enemies_in_range(global_position, claim_aoa, self)
	if nearby_enemies.size() > 0:
		var agro_increase_rate: float = 50.0
		var nearest_enemy: Node2D = null
		var nearest_distance: float = INF
		for enemy in nearby_enemies:
			if not is_instance_valid(enemy):
				continue
			var d: float = global_position.distance_to(enemy.global_position)
			if d < nearest_distance:
				nearest_distance = d
				nearest_enemy = enemy
		if CombatTick and nearest_enemy:
			var pi = get_node_or_null("/root/PlaytestInstrumentor")
			if pi and pi.has_method("perception_query"):
				pi.perception_query(npc_name, "aoa", nearby_enemies.size(), claim_aoa)
			CombatTick.push_agro_event(self, agro_increase_rate * delta, "aoa", nearest_enemy)

func _push_aoa_agro_for_enemies(delta: float, range_px: float, reason: String) -> void:
	if _skip_agro_meter_pumps():
		return
	var nearby_enemies: Array = []
	if HostileEntityIndex:
		nearby_enemies = HostileEntityIndex.get_enemies_in_range(global_position, range_px, self)
	else:
		var pa_inner: PerceptionArea = get_node_or_null("DetectionArea") as PerceptionArea
		if pa_inner:
			nearby_enemies = pa_inner.get_enemies_in_range(global_position, range_px, self)
	if nearby_enemies.is_empty():
		return
	var agro_increase_rate: float = 50.0
	var nearest_enemy: Node2D = null
	var nearest_distance: float = INF
	for enemy in nearby_enemies:
		if not is_instance_valid(enemy):
			continue
		var d: float = global_position.distance_to(enemy.global_position)
		if d < nearest_distance:
			nearest_distance = d
			nearest_enemy = enemy as Node2D
	if not nearest_enemy or not CombatTick:
		return
	var pi = get_node_or_null("/root/PlaytestInstrumentor")
	if pi and pi.has_method("perception_query"):
		pi.perception_query(npc_name, reason, nearby_enemies.size(), range_px)
	CombatTick.push_agro_event(self, agro_increase_rate * delta, reason, nearest_enemy)

func _check_mammoth_agro(delta: float) -> void:
	"""Mammoth agro: when threats enter AOP and within perception, agro increases. Rate scales with threat count."""
	if _skip_agro_meter_pumps():
		return
	var aop_radius: float = 600.0
	var base_rate: float = 30.0
	if NPCConfig:
		var r = NPCConfig.get("mammoth_aop_radius")
		if r != null:
			aop_radius = r as float
		var pr = NPCConfig.get("agro_perception_range")
		if pr != null:
			aop_radius = minf(aop_radius, pr as float)
		var br = NPCConfig.get("mammoth_base_agro_rate")
		if br != null:
			base_rate = br as float

	var pa: PerceptionArea = get_node_or_null("DetectionArea") as PerceptionArea
	if not pa:
		UnifiedLogger.log_npc("PerceptionArea null - skipping mammoth agro check", {"npc": npc_name}, UnifiedLogger.Level.WARNING)
		return
	var threats: Array = pa.get_threats_in_range(global_position, aop_radius, self)

	if threats.size() > 0:
		var agro_rate: float = base_rate * threats.size()
		var nearest: Node2D = null
		var nearest_dist: float = INF
		for threat in threats:
			if not is_instance_valid(threat):
				continue
			var d: float = global_position.distance_to(threat.global_position)
			if d < nearest_dist:
				nearest_dist = d
				nearest = threat
		if CombatTick:
			var pi = get_node_or_null("/root/PlaytestInstrumentor")
			if pi and pi.has_method("perception_query"):
				pi.perception_query(npc_name, "mammoth", threats.size(), aop_radius)
			CombatTick.push_agro_event(self, agro_rate * delta, "mammoth", nearest)

# Get combat target candidates in range (Step 5: HostileEntityIndex; fallback PerceptionArea/legacy).
func get_combat_target_candidates(center: Vector2, radius: float) -> Array:
	if LagProfiler and LagProfiler.is_enabled():
		var t0: int = Time.get_ticks_usec()
		var found: Array = _combat_target_candidates_inner(center, radius)
		LagProfiler.record_section("combat_query", Time.get_ticks_usec() - t0)
		return found
	return _combat_target_candidates_inner(center, radius)


func _combat_target_candidates_inner(center: Vector2, radius: float) -> Array:
	if HostileEntityIndex:
		return HostileEntityIndex.get_enemies_in_range(center, radius, self)
	var pa: PerceptionArea = get_node_or_null("DetectionArea") as PerceptionArea
	if pa:
		return pa.get_enemies_in_range(center, radius, self)
	# Legacy: no index
	var out: Array = []
	var all_npcs = get_tree().get_nodes_in_group("npcs")
	var player_nodes = get_tree().get_nodes_in_group("player")
	for target in all_npcs + player_nodes:
		if not is_instance_valid(target) or target == self:
			continue
		var target_type: String = target.get("npc_type") as String if target.get("npc_type") != null else ""
		var is_player: bool = target.is_in_group("player")
		if DebugConfig and DebugConfig.is_ignored_by_npcs(target):
			continue
		if target_type != "caveman" and target_type != "clansman" and not is_player:
			continue
		if CombatAllyCheck.is_ally(self, target):
			continue
		var th: HealthComponent = target.get_node_or_null("HealthComponent")
		if th and th.is_dead:
			continue
		if center.distance_to(target.global_position) <= radius:
			out.append(target)
	return out

# NOTE: Removed duplicate _trigger_follow_directly function - using the one defined earlier at line 953


func serialize_to_sleep_data() -> Dictionary:
	var nid: int = EntityRegistry.get_network_id(self) if EntityRegistry else -1
	var hp: float = 100.0
	var hunger_pct: float = 1.0
	var hc: HealthComponent = get_node_or_null("HealthComponent")
	if hc:
		hp = float(hc.current_hp)
	if stats_component and stats_component.has_method("get_hunger_percent"):
		hunger_pct = float(stats_component.get_hunger_percent())
	return {
		"network_id": nid,
		"npc_name": npc_name,
		"npc_type": npc_type,
		"age": age,
		"quality_tier": quality_tier,
		"skin_tone": skin_tone,
		"card_index": card_index,
		"hair_id": hair_id,
		"clothing_style": clothing_style,
		"hair_tone": hair_tone,
		"genetics_profile": genetics_profile.duplicate(true) if genetics_profile is Dictionary else {},
		"traits": traits.duplicate(),
		"clan_name": clan_name,
		"position": global_position,
		"hp": hp,
		"hunger_percent": hunger_pct,
		"pen_building_id": _pen_building_id_for_sleep(),
	}


func _pen_building_id_for_sleep() -> int:
	if not is_inside_tree():
		return 0
	var occ: Node = get_tree().root.get_node_or_null("OccupationSystem")
	if occ == null or not occ.has_method("get_workplace"):
		return 0
	var workplace: Variant = occ.call("get_workplace", self)
	if workplace is Node and is_instance_valid(workplace) and workplace.has_method("is_pen_hut") and workplace.call("is_pen_hut"):
		return workplace.get_instance_id()
	return 0


func apply_sleep_data(data: Dictionary) -> void:
	var hc: HealthComponent = get_node_or_null("HealthComponent")
	if hc and data.has("hp"):
		hc.current_hp = int(data.get("hp", hc.current_hp))
	if stats_component and stats_component.has_method("set_hunger_percent") and data.has("hunger_percent"):
		stats_component.set_hunger_percent(float(data.get("hunger_percent", 1.0)))
	elif stats_component and stats_component.has_method("restore_hunger") and data.has("hunger_percent"):
		stats_component.restore_hunger(float(data.get("hunger_percent", 1.0)))
	if data.has("age"):
		set("age", int(data.get("age", age)))
	if data.has("settlement_member_id"):
		set_meta("settlement_member_id", int(data.get("settlement_member_id", 0)))
	var repro: Node = get_node_or_null("ReproductionComponent")
	if repro:
		var pt: float = float(data.get("pregnancy_timer", -1.0))
		if pt > 0.0:
			repro.is_pregnant = true
			repro.birth_timer = pt
		else:
			repro.is_pregnant = false
			repro.birth_timer = 0.0
		if data.has("last_birth_time"):
			repro.last_birth_time = float(data.get("last_birth_time", -1.0))
	ensure_role("apply_sleep_data")
	if str(npc_type) == "baby" or str(data.get("npc_type", "")) == "baby":
		var gt: float = float(data.get("growth_timer", -1.0))
		if gt >= 0.0:
			var growth: Node = get_node_or_null("BabyGrowthComponent")
			if growth == null:
				var growth_script: GDScript = load("res://scripts/npc/components/baby_growth_component.gd") as GDScript
				if growth_script:
					growth = growth_script.new()
					growth.name = "BabyGrowthComponent"
					add_child(growth)
					if growth.has_method("initialize"):
						growth.call("initialize", self)
			if growth:
				growth.growth_timer = gt
		var mother_name: String = str(data.get("mother_name", ""))
		var father_name: String = str(data.get("father_name", ""))
		if not mother_name.is_empty():
			set("mother_name", mother_name)
			set_meta("mother_name", mother_name)
		if not father_name.is_empty():
			set("father_name", father_name)
			set_meta("father_name", father_name)
	_sync_roster_adult_type_on_wake(data)


func _sync_roster_adult_type_on_wake(data: Dictionary) -> void:
	var roster_type: String = str(data.get("npc_type", ""))
	if roster_type != "clansman" or str(npc_type) != "baby":
		return
	_promote_baby_to_clansman_on_wake()


func _promote_baby_to_clansman_on_wake() -> void:
	var growth: Node = get_node_or_null("BabyGrowthComponent")
	if growth == null:
		var growth_script: GDScript = load("res://scripts/npc/components/baby_growth_component.gd") as GDScript
		if growth_script:
			growth = growth_script.new()
			growth.name = "BabyGrowthComponent"
			add_child(growth)
			if growth.has_method("initialize"):
				growth.call("initialize", self)
			baby_growth_component = growth
	if growth and growth.has_method("promote_to_clansman_now"):
		growth.call("promote_to_clansman_now", "wake_sync")
		return
	push_warning("NPC %s: roster clansman wake sync failed — no BabyGrowthComponent" % str(npc_name))
