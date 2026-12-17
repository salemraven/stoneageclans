extends Node
class_name HealthComponent

const CombatAllyCheck = preload("res://scripts/systems/combat_ally_check.gd")
const PawnDeathAnimation = preload("res://scripts/systems/pawn_death_animation.gd")
const FightOverScript = preload("res://scripts/systems/fight_over.gd")
const CorpseHarvestScript = preload("res://scripts/systems/corpse_harvest.gd")
const MoraleBarScript = preload("res://scripts/combat/morale_bar.gd")
const WoundRecordScript = preload("res://scripts/combat/wound_record.gd")
const RaidRules = preload("res://scripts/ai/raid_motive_picker.gd")
const RaidRoadAnswerScript = preload("res://scripts/ai/raid_road_answer.gd")

# Health Component - tracks HP, handles death, sets corpse sprite

var npc: Node = null  # NPCBase; use Node to avoid circular parse dependency
var max_hp: int = 30  # 3 hits to kill (10 damage per hit)
var current_hp: int = 30
var is_dead: bool = false
var last_attacker: Node = null  # Who last attacked this NPC
var death_weapon: ResourceData.ResourceType = ResourceData.ResourceType.NONE  # Weapon used to kill
var death_cause: String = ""  # Set before calling die() for non-combat deaths (starvation, etc.)

signal health_changed(current_hp: int, max_hp: int)
signal npc_died(npc: Node)

func initialize(npc_ref: Node) -> void:
	npc = npc_ref
	current_hp = max_hp
	is_dead = false

func take_damage(amount: int, attacker: Node = null, weapon_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE) -> void:
	if is_dead:
		return
	var npc_type_str: String = str(npc.get("npc_type")) if npc and npc.get("npc_type") != null else ""
	var durable: bool = npc != null and npc.has_meta("raid_capture_proof_durable") and bool(npc.get_meta("raid_capture_proof_durable"))
	var fighter: bool = npc_type_str == "caveman" or npc_type_str == "clansman"
	# The prize is marked the same way. She does not pick up a target, and she does not lose health.
	if durable and not fighter:
		return
	if npc and npc.is_in_group("player") and DebugConfig and DebugConfig.npcs_ignore_player:
		return
	
	var passive_prey: bool = NPCConfig != null and NPCConfig.is_passive_hunt_prey(npc_type_str)
	
	# Track last attacker and weapon
	if attacker:
		last_attacker = attacker
		if weapon_type != ResourceData.ResourceType.NONE:
			death_weapon = weapon_type
		
		if not passive_prey:
			# Push agro event to CombatTick when attacked (Step 2); skip when combat disabled (testing)
			if npc:
				if not (NPCConfig and NPCConfig.get("combat_disabled")):
					if CombatTick:
						CombatTick.push_agro_event(npc, 50.0, "hit", attacker)
				# Set combat target to attacker only if not an ally (CombatAllyCheck)
				var should_target_attacker: bool = not CombatAllyCheck.is_ally(npc, attacker)
				var keep_prey: bool = npc.has_meta("volley_prey") and not WoundRecordScript.is_person(attacker)
				if keep_prey:
					should_target_attacker = false
				if should_target_attacker and WoundRecordScript.is_person(attacker):
					npc.set_meta("volley_attacker", attacker)
				if should_target_attacker and npc.has_meta("raid_home_posted") and bool(npc.get_meta("raid_home_posted")) and attacker is Node2D:
					var posted_inside: bool = npc.has_method("_village_body_in_own_claim") and bool(npc.call("_village_body_in_own_claim", attacker))
					if not RaidRules.posted_may_fight(true, posted_inside):
						should_target_attacker = false
				if should_target_attacker and _herder_blocks_outside(attacker):
					should_target_attacker = false
				var on_raid_hit: bool = npc.has_meta("raid_joined") and bool(npc.get_meta("raid_joined"))
				if should_target_attacker and on_raid_hit:
					var already_on_a_man: bool = _already_on_living_man(attacker)
					if not RaidRules.raid_may_answer_hit(true, already_on_a_man):
						should_target_attacker = false
				if should_target_attacker and on_raid_hit:
					RaidRoadAnswerScript.begin(npc, attacker)
					should_target_attacker = false
				elif should_target_attacker and int(npc.get("herded_count") if npc.get("herded_count") != null else 0) > 0 and attacker is Node:
					npc.set_meta("herd_fight_man", (attacker as Node).get_instance_id())
					npc.set_meta("herd_no_outside", true)
				if should_target_attacker:
					var tid: int = EntityRegistry.get_id(attacker) if EntityRegistry else -1
					npc.set("combat_target_id", tid)
					npc.set("combat_target", attacker)
					if "combat_target_id" in npc:
						npc.combat_target_id = tid
					if "combat_target" in npc:
						npc.combat_target = attacker
	
	# The proof still keeps a fighter alive. The thrower is already named.
	if durable:
		return
	
	current_hp = max(0, current_hp - amount)
	health_changed.emit(current_hp, max_hp)
	
	# Show red X hitmarker
	_show_hitmarker()
	
	if WoundRecordScript.should_keep(npc, attacker, amount):
		var wound_part: Dictionary = WoundRecordScript.roll_part()
		if current_hp <= 0:
			WoundRecordScript.note_kill(attacker, npc, weapon_type, wound_part)
		elif WoundRecordScript.is_person(npc):
			WoundRecordScript.note_survived_hit(npc, attacker, weapon_type, wound_part)
	if current_hp <= 0:
		die()
		return
	if npc and str(npc.get("npc_type")) == "woman" and npc.get("fsm") != null:
		var woman_fsm = npc.get("fsm")
		if woman_fsm.has_method("change_state"):
			var phi_woman: Node = npc.get_node_or_null("/root/PartyHuntInstrument")
			if phi_woman and phi_woman.has_method("note_fight_break"):
				phi_woman.note_fight_break(npc, "shelter", attacker)
			woman_fsm.change_state("flee_combat", true)
	
	# Passive prey (deer): flee harder — never counter-attack
	if passive_prey and npc_type_str == "deer" and npc and npc.fsm:
		var flee_at: float = 65.0
		if NPCConfig:
			flee_at = clampf(float(NPCConfig.deer_fright_flee_at), 0.5, float(NPCConfig.deer_fright_meter_max) * 0.99)
		npc.deer_fright_meter = maxf(npc.deer_fright_meter, flee_at)
		if npc.fsm.has_method("change_state"):
			npc.fsm.change_state("flee_prey", true)

func _herder_blocks_outside(attacker: Node) -> bool:
	if npc == null or attacker == null or not (attacker is Node2D):
		return false
	var holding: int = int(npc.get("herded_count") if npc.get("herded_count") != null else 0)
	var remembered: bool = holding > 0 or (npc.has_meta("herd_no_outside") and bool(npc.get_meta("herd_no_outside")))
	if not remembered:
		return false
	if not npc.has_method("_village_body_in_own_claim"):
		return false
	var inside: bool = bool(npc.call("_village_body_in_own_claim", attacker))
	return RaidRules.herder_drops_remembered(true, inside)


func _already_on_living_man(attacker: Node) -> bool:
	var current: Variant = npc.get("combat_target") if npc else null
	if not (current is Node) or not is_instance_valid(current) or current == attacker:
		return false
	if (current as Node).has_method("is_dead") and bool((current as Node).call("is_dead")):
		return false
	if (current as Node).is_in_group("player"):
		return true
	var kind: String = str((current as Node).get("npc_type")) if (current as Node).get("npc_type") != null else ""
	return kind == "caveman" or kind == "clansman" or kind == "woman"


func heal(amount: int) -> void:
	if is_dead:
		return
	
	current_hp = min(max_hp, current_hp + amount)
	health_changed.emit(current_hp, max_hp)

func die() -> void:
	if is_dead:
		return
	
	if npc and npc.is_in_group("player"):
		is_dead = true
		current_hp = 0
		health_changed.emit(current_hp, max_hp)
		if PlaceholderCardService:
			PlaceholderCardService.hide_holdables_on_death(npc)
		if PlaceholderCardService and PlaceholderCardService.uses_layered_body_mannequin(npc):
			PlaceholderCardService.play_pawn_death_animation(npc)
		if npc.has_method("on_vitals_death"):
			var cause := death_cause if death_cause != "" else "health"
			npc.call("on_vitals_death", cause)
		var pi_pd: Node = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi_pd and pi_pd.has_method("is_enabled") and pi_pd.is_enabled() and pi_pd.has_method("player_died"):
			var pex: Dictionary = {"hp": current_hp, "max_hp": max_hp}
			if last_attacker and is_instance_valid(last_attacker):
				pex["killer"] = str(last_attacker.get("npc_name")) if last_attacker.get("npc_name") != null else str(last_attacker.name)
			pi_pd.player_died(death_cause if death_cause != "" else "health", pex)
		print("💀 Player died!")
		return
	
	is_dead = true
	current_hp = 0
	
	if PlaceholderCardService and npc:
		PlaceholderCardService.hide_holdables_on_death(npc)
	
	# Emit combat_ended if NPC was in combat (for playtest instrumentation)
	if npc:
		var was_in_combat: bool = false
		var target_name: String = "unknown"
		if npc.fsm and npc.fsm.has_method("get_current_state_name"):
			was_in_combat = npc.fsm.get_current_state_name() == "combat"
		var ct = npc.get("combat_target")
		if ct and is_instance_valid(ct):
			was_in_combat = true
			var ct_name = ct.get("npc_name")
			if ct_name != null:
				target_name = str(ct_name)
		if was_in_combat:
			var pi = npc.get_node_or_null("/root/PlaytestInstrumentor")
			if pi and pi.has_method("is_enabled") and pi.is_enabled():
				var npc_name_str: String = "unknown"
				var name_val = npc.get("npc_name")
				if name_val != null:
					npc_name_str = str(name_val)
				pi.combat_ended(npc_name_str, target_name)
	# Playtest: emit npc_died for all deaths (combat, starvation, etc.)
	if npc:
		var pi = npc.get_node_or_null("/root/PlaytestInstrumentor")
		if pi and pi.has_method("is_enabled") and pi.is_enabled() and pi.has_method("npc_died"):
			var npc_name_str: String = "unknown"
			var clan_str: String = ""
			var cause_str: String = "unknown"
			if npc.get("npc_name") != null:
				npc_name_str = str(npc.get("npc_name"))
			if npc.get("clan_name") != null:
				clan_str = str(npc.get("clan_name"))
			if death_cause != "":
				cause_str = death_cause
			elif last_attacker:
				cause_str = "combat"
			pi.npc_died(npc_name_str, clan_str, cause_str)
			if last_attacker and is_instance_valid(last_attacker) and pi.has_method("npc_kill"):
				var kn: String = str(last_attacker.get("npc_name")) if last_attacker.get("npc_name") != null else "?"
				var kc: String = ""
				if last_attacker.has_method("get_clan_name"):
					kc = str(last_attacker.get_clan_name())
				elif last_attacker.get("clan_name") != null:
					kc = str(last_attacker.get("clan_name"))
				var kfsm: String = ""
				var kf: Node = last_attacker.get_node_or_null("FSM")
				if kf:
					kfsm = str(kf.get("current_state_name"))
				var kpay: Dictionary = {"killer": kn, "killer_clan": kc, "victim": npc_name_str, "victim_clan": clan_str, "victim_type": str(npc.get("npc_type")) if npc.get("npc_type") != null else "", "killer_fsm": kfsm, "cause": cause_str}
				if pi.has_method("morale_of"):
					var km: Dictionary = pi.morale_of(last_attacker)
					kpay["bravery"] = km.get("bravery", 0.5)
					kpay["morale_bar"] = km.get("morale_bar", 50.0)
					kpay["flight_line"] = km.get("flight_line", 50.0)
					kpay["hp_ratio"] = km.get("hp_ratio", 1.0)
				pi.npc_kill(kpay)
	
	if npc:
		var leader_death: bool = str(npc.get("npc_type")) == "caveman"
		if last_attacker and is_instance_valid(last_attacker):
			MoraleBarScript.apply_person_kill(last_attacker, npc)
		MoraleBarScript.apply_clan_man_death(npc, leader_death)
		ClanBrain.on_raider_death(npc)
		ClanBrain.note_member_death(npc)
		if last_attacker and is_instance_valid(last_attacker):
			ClanBrain.on_our_fighter_slain(npc, last_attacker)
	
	# Change sprite to corpse
	_set_corpse_sprite()
	
	# Stop FSM processing
	if npc and npc.fsm:
		npc.fsm.set_process(false)
		npc.fsm.set_physics_process(false)
	
	# Stop steering agent
	if npc and npc.steering_agent:
		if npc.steering_agent.has_method("set_enabled"):
			npc.steering_agent.set_enabled(false)
	
	# Stop weapon component from updating sprite (prevents overriding corpse sprite)
	var weapon_comp = npc.get_node_or_null("WeaponComponent") if npc else null
	if weapon_comp:
		weapon_comp.set_process(false)
	
	# Stop combat component from updating sprite
	# (Combat component doesn't have a _process, but we've already added death checks in _update_combat_sprite)
	
	# OPTIMIZATION: Cancel current job to release resource reservations
	# This ensures resource slots are freed when NPC dies
	if npc and npc.task_runner:
		if npc.task_runner.has_method("cancel_current_job"):
			npc.set_meta("hut_carry_destroy", true)
			npc.task_runner.cancel_current_job("npc_death")
			if npc.has_meta("hut_carry_destroy"):
				npc.remove_meta("hut_carry_destroy")
			var npc_name_str: String = "unknown"
			if npc:
				var name_value = npc.get("npc_name")
				if name_value != null:
					npc_name_str = str(name_value)
			print("💀 NPC %s died - job cancelled, resource reservations released" % npc_name_str)

	# OccupationSystem: clear occupation (reserved or occupied) when NPC dies
	if npc and OccupationSystem:
		OccupationSystem.unassign(npc, "death")
	
	# Drop carried travois at corpse position (like player death)
	if npc and npc.has_method("has_travois") and npc.has_travois():
		_drop_travois_at_corpse(npc)
	
	# Stop movement and clear overlay visuals (!!! and follow lines) immediately
	if npc:
		npc.velocity = Vector2.ZERO
		npc.set_meta("is_dead", true)
		npc.set("agro_meter", 0.0)
		if "agro_meter" in npc:
			npc.agro_meter = 0.0
		npc.set("combat_target_id", -1)
		npc.set("combat_target", null)
		if "combat_target_id" in npc:
			npc.combat_target_id = -1
		if "combat_target" in npc:
			npc.combat_target = null
		npc.set("agro_target", null)
		if "agro_target" in npc:
			npc.agro_target = null
		if npc.has_meta("volley_attacker"):
			npc.remove_meta("volley_attacker")
		if npc.has_meta("volley_prey"):
			npc.remove_meta("volley_prey")
		var dead_cc: Node = npc.get_node_or_null("CombatComponent")
		if dead_cc and dead_cc.has_method("clear_target"):
			dead_cc.clear_target()
		if npc.has_method("_clear_overlay_visuals"):
			npc._clear_overlay_visuals()
	
	# Mark as corpse for loot system
	if npc:
		npc.set_meta("is_corpse", true)
		npc.add_to_group("corpses")
		if HostileEntityIndex:
			HostileEntityIndex.unregister(npc)
		CorpseHarvestScript.apply_death_yields(npc)
		FightOverScript.end_fight_for_all_targeting(npc)
		var src: String = "agro"
		if last_attacker and is_instance_valid(last_attacker):
			if last_attacker.is_in_group("player"):
				src = "player_kill"
			elif last_attacker.get_meta("raid_joined", false) == true:
				src = "raid"
			elif last_attacker.get_meta("hunt_joined", false) == true:
				src = "hunt"
			CorpseHarvestScript.register_kill_candidate(last_attacker, npc, src)
		
		# Store death info (killer and weapon) on the NPC for corpse UI display
		if last_attacker:
			npc.set_meta("killed_by", last_attacker)
			npc.set_meta("death_weapon", death_weapon)
		
		# Verify inventory is preserved for looting
		var npc_inventory = npc.get("inventory")
		if npc_inventory:
			print("💀 CORPSE: %s died - inventory preserved (%d slots, %d items)" % [
				npc.npc_name if npc else "NPC",
				npc_inventory.slot_count if npc_inventory else 0,
				npc_inventory.get_used_slots() if npc_inventory.has_method("get_used_slots") else 0
			])
		else:
			print("⚠️ CORPSE: %s died - WARNING: No inventory found!" % (npc.npc_name if npc else "NPC"))
	
	# Break herd relationships - if this NPC was herding others, release them
	_break_herd_relationships()
	
	# Remove NPC from defender/searcher pool (O(1) - no group lookup)
	var claim = npc.get("defend_target") if npc.get("defend_target") else npc.get("search_home_claim")
	if claim and is_instance_valid(claim) and claim.has_method("remove_npc_from_pools"):
		claim.remove_npc_from_pools(npc)
	
	# Leader succession: If caveman dies, promote oldest clansman to new leader
	if npc:
		var npc_type: String = npc.get("npc_type") if npc else ""
		if npc_type == "caveman":
			if npc.has_meta("raid_joined"):
				npc.remove_meta("raid_joined")
			_select_new_leader()
	
	# Emit death signal
	npc_died.emit(npc)
	
	print("💀 %s died!" % (npc.npc_name if npc else "NPC"))

func _set_corpse_sprite() -> void:
	if not npc:
		return
	
	var sprite: Sprite2D = npc.get_node_or_null("Sprite")
	if not sprite:
		print("⚠️ CORPSE: No sprite node found for %s" % (npc.npc_name if npc else "NPC"))
		return
	
	var npc_type: String = npc.get("npc_type") if npc else ""
	if npc_type in ["woman", "sheep", "goat", "deer"]:
		# Dark grey modulate of original sprite (keep texture) — corpse stays in place for butchering
		sprite.modulate = Color(0.35, 0.35, 0.35)
		var name_str: String = npc.get("npc_name") if npc else "NPC"
		print("💀 CORPSE: Dark grey modulate for %s (%s)" % [name_str, npc_type])
	elif PlaceholderCardService and PlaceholderCardService.uses_layered_body_mannequin(npc):
		if PawnDeathAnimation.play(npc):
			print("💀 CORPSE: Pawn death fall for %s" % (npc.npc_name if npc else "NPC"))
		else:
			_apply_legacy_caveman_corpse_sprite(sprite, npc)
	else:
		_apply_legacy_caveman_corpse_sprite(sprite, npc)


func _apply_legacy_caveman_corpse_sprite(sprite: Sprite2D, npc: Node) -> void:
	if sprite == null:
		return
	if PlaceholderCardService and npc:
		PlaceholderCardService.hide_holdables_on_death(npc)
	# Cavemen: corpsecm.png
	var corpse_texture = AssetRegistry.get_corpse_caveman_sprite()
	if corpse_texture:
		sprite.texture = corpse_texture
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		if npc and npc.has_method("apply_sprite_offset_for_texture"):
			npc.apply_sprite_offset_for_texture()
		print("💀 CORPSE: Set corpse sprite for %s" % (npc.npc_name if npc else "NPC"))
	else:
		print("❌ CORPSE: Failed to load corpse texture for %s" % (npc.npc_name if npc else "NPC"))

func _drop_travois_at_corpse(npc_ref: Node) -> void:
	"""Spawn TravoisGround at corpse position, transfer carried inventory, clear carried state"""
	if not npc_ref or not npc_ref.get("carried_travois_inventory"):
		return
	var inv = npc_ref.get("carried_travois_inventory")
	if not inv:
		return
	var scene = load("res://scenes/TravoisGround.tscn") as PackedScene
	if not scene:
		return
	var tg = scene.instantiate()
	if not tg is TravoisGround:
		tg.queue_free()
		return
	tg.global_position = npc_ref.global_position
	tg.inventory = inv
	npc_ref.set("carried_travois_inventory", null)
	var hb = npc_ref.get("hotbar")
	if hb and hb.has_method("set_slot"):
		hb.set_slot(0, {})
		hb.set_slot(1, {})
	var parent = npc_ref.get_parent()
	if parent:
		parent.add_child(tg)
		print("💀 %s died - dropped travois at corpse" % (npc_ref.get("npc_name") if npc_ref else "NPC"))

func _break_herd_relationships() -> void:
	"""Break herd relationships when this NPC dies - release all NPCs that were following this herder"""
	if not npc:
		return
	
	# Find all NPCs that have this NPC as their herder
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	var released_count = 0
	
	for other_npc in all_npcs:
		if not is_instance_valid(other_npc):
			continue
		if other_npc == npc:
			continue
		
		var other_herder = other_npc.get("herder")
		if other_herder == npc:
			var clear_clan: bool = false
			if other_npc.has_method("should_clear_clan_on_herder_death"):
				clear_clan = bool(other_npc.should_clear_clan_on_herder_death())
			if other_npc.has_method("_clear_herd"):
				other_npc._clear_herd()
			else:
				other_npc.set("is_herded", false)
				other_npc.set("herder", null)
				other_npc.set("herd_mentality_active", false)
			if clear_clan:
				var old_clan = other_npc.get("clan_name") if other_npc else ""
				if other_npc.has_method("set_clan_name"):
					other_npc.set_clan_name("", "herder_died")
				else:
					other_npc.set("clan_name", "")
				print("🔄 %s released from herd - became wild (was in clan: %s)" % [
					other_npc.get("npc_name") if other_npc else "NPC",
					old_clan
				])
			elif str(other_npc.get("npc_type")) in ["sheep", "goat"] and str(other_npc.get("clan_name")) != "":
				print("🔄 %s released from herd - kept clan (herder died)" % (other_npc.get("npc_name") if other_npc else "NPC"))
			
			# Force FSM to re-evaluate state
			var other_fsm = other_npc.get("fsm")
			if other_fsm:
				other_fsm.evaluation_timer = 0.0
			
			released_count += 1
	
	if released_count > 0:
		print("💀 Herder %s died - released %d NPCs from herd" % [npc.npc_name if npc else "NPC", released_count])

func _get_land_claims() -> Array:
	"""Get land claims - use main's cache when available, else fallback to group lookup."""
	if not npc or not npc.get_tree():
		return []
	var main = npc.get_tree().get_first_node_in_group("main")
	if main and main.has_method("get_cached_land_claims"):
		return main.get_cached_land_claims()
	return npc.get_tree().get_nodes_in_group("land_claims")

func _select_new_leader() -> void:
	"""When a caveman dies, select the oldest clansman in the same clan as the new leader"""
	if not npc:
		return
	
	var dead_caveman_clan: String = npc.get("clan_name") if npc else ""
	if dead_caveman_clan == "":
		return  # No clan, no succession needed
	
	# Find all clansmen in the same clan
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	var candidates: Array = []
	
	for other_npc in all_npcs:
		if not is_instance_valid(other_npc):
			continue
		if other_npc == npc:
			continue  # Skip the dead caveman
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue  # Skip dead NPCs
		
		var other_type: String = other_npc.get("npc_type") if other_npc else ""
		var other_clan: String = other_npc.get("clan_name") if other_npc else ""
		
		# Only consider clansmen in the same clan
		if other_type == "clansman" and other_clan == dead_caveman_clan:
			candidates.append(other_npc)
	
	if candidates.size() == 0:
		# No cavemen, no clansmen - clan dies (Phase 1). Babies persist until land claim building destroyed.
		print("💀 CLAN DEATH: Clan %s has no cavemen and no clansmen - clan dies" % dead_caveman_clan)
		_handle_clan_death(dead_caveman_clan)
		return
	
	# Find the oldest clansman
	var oldest_clansman: Node2D = null
	var oldest_age: int = -1
	
	for candidate in candidates:
		if not is_instance_valid(candidate):
			continue
		var candidate_age: int = candidate.get("age") if candidate else 0
		if candidate_age > oldest_age:
			oldest_age = candidate_age
			oldest_clansman = candidate
	
	if not oldest_clansman:
		print("💀 Leader succession: Failed to find oldest clansman")
		return
	
	# Promote the oldest clansman to caveman
	var new_leader_name: String = oldest_clansman.get("npc_name") if oldest_clansman else "unknown"
	oldest_clansman.set("npc_type", "caveman")
	print("👑 Leader succession: %s (age %d) promoted to caveman (new leader of clan %s)" % [
		new_leader_name, oldest_age, dead_caveman_clan
	])
	
	# Update land claim ownership if the dead caveman owned it
	var land_claims = _get_land_claims()
	var new_leader_node: Node2D = oldest_clansman
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan_prop = claim.get("clan_name")
		var claim_clan: String = claim_clan_prop as String if claim_clan_prop != null else ""
		if claim_clan == dead_caveman_clan:
			# Update owner reference
			var old_owner = claim.get("owner_npc")
			if old_owner == npc:
				claim.set("owner_npc", oldest_clansman)
				claim.set("owner_npc_name", new_leader_name)
				print("👑 Leader succession: Land claim ownership transferred to %s" % new_leader_name)
			# If old_owner doesn't match, land claim ownership remains unchanged
			var brain: Variant = claim.get_clan_brain() if claim.has_method("get_clan_brain") else claim.get("clan_brain")
			if brain and brain.has_method("hand_raid_party_to_new_leader"):
				brain.hand_raid_party_to_new_leader(new_leader_node, str(npc.get("npc_name")))
			if brain and brain.has_method("apply_leader_death_shock"):
				brain.apply_leader_death_shock(str(npc.get("npc_name")))

func _show_hitmarker() -> void:
	# Red X above hurt NPC. Use UI layer + screen position so it's always visible.
	if not npc or not is_instance_valid(npc) or not npc.is_inside_tree():
		return
	
	var tree = npc.get_tree()
	var main = tree.current_scene
	var ui = main.get_node_or_null("UI") if main else null
	
	var hitmarker = Label.new()
	hitmarker.text = "X"
	hitmarker.add_theme_color_override("font_color", Color.RED)
	hitmarker.add_theme_font_size_override("font_size", 36)
	# When added to UI (CanvasLayer): z_index 100 is fine. When fallback to NPC: needs Z_ABOVE_WORLD
	hitmarker.z_index = 100
	
	if ui:
		# Viewport/screen position above NPC (always visible)
		var xform: Transform2D = npc.get_viewport().get_canvas_transform()
		var pos: Vector2 = xform * npc.global_position
		pos -= Vector2(14, 44)  # Center X, above head
		hitmarker.set_anchors_preset(Control.PRESET_TOP_LEFT)
		ui.add_child(hitmarker)
		hitmarker.position = pos
		var end_pos := pos + Vector2(0, -36)
		var tween = hitmarker.create_tween()
		if tween:
			tween.tween_property(hitmarker, "position", end_pos, 0.4)
			tween.tween_callback(func():
				if is_instance_valid(hitmarker):
					hitmarker.queue_free()
			)
	else:
		# Fallback: attach to NPC (may be less visible) - needs high z to appear above Y-sorted sprite
		hitmarker.z_as_relative = false
		npc.add_child(hitmarker)
		if YSortUtils:
			YSortUtils.update_world_timer_draw_order(hitmarker)
		hitmarker.position = Vector2(-12, -36)
		var tween = create_tween()
		if tween:
			tween.tween_property(hitmarker, "position", hitmarker.position + Vector2(0, -24), 0.4)
			tween.tween_callback(func():
				if is_instance_valid(hitmarker):
					hitmarker.queue_free()
			)

func _clan_has_babies(clan_name: String) -> bool:
	"""Check if clan has any babies (potential future leaders)"""
	if not npc or clan_name == "":
		return false
	
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	for other_npc in all_npcs:
		if not is_instance_valid(other_npc):
			continue
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue  # Skip dead NPCs
		
		var other_type: String = other_npc.get("npc_type") if other_npc else ""
		var other_clan: String = other_npc.get("clan_name") if other_npc else ""
		
		# Check for babies in the same clan
		if other_type == "baby" and other_clan == clan_name:
			return true
	
	return false

func _handle_clan_death(clan_name: String) -> void:
	"""Handle clan death: make women/animals wild, hide land claim circle, start building decay"""
	if not npc or clan_name == "":
		return
	
	# Make all women and animals in the clan wild again (herdable)
	_make_clan_members_wild(clan_name)
	
	# Find land claim and all buildings for this clan
	var land_claims = _get_land_claims()
	var buildings = npc.get_tree().get_nodes_in_group("buildings")
	
	var extinction_recorded := false
	for claim in land_claims:
		if not is_instance_valid(claim):
			continue
		var claim_clan_prop = claim.get("clan_name")
		var claim_clan: String = claim_clan_prop as String if claim_clan_prop != null else ""
		if claim_clan == clan_name:
			if not extinction_recorded and claim.has_method("try_record_clan_extinction"):
				extinction_recorded = claim.try_record_clan_extinction("soft_last_caveman")
			# Hide the area circle
			if claim.has_method("hide_area_circle"):
				claim.hide_area_circle()
			# Start building decay (land claim decays slowest)
			if claim.has_method("start_decay"):
				claim.start_decay()
			print("💀 CLAN DEATH: Land claim for clan %s is now decaying" % clan_name)
	
	# Start decay for all buildings in the clan
	for building in buildings:
		if not is_instance_valid(building):
			continue
		var building_clan_prop = building.get("clan_name")
		var building_clan: String = building_clan_prop as String if building_clan_prop != null else ""
		if building_clan == clan_name:
			# Start building decay (different rates per building type)
			if building.has_method("start_decay"):
				building.start_decay()
			print("💀 CLAN DEATH: Building for clan %s is now decaying" % clan_name)

func _make_clan_members_wild(clan_name: String) -> void:
	"""Make all women and animals in the clan wild again (herdable)"""
	if not npc:
		return
	
	var all_npcs = npc.get_tree().get_nodes_in_group("npcs")
	var made_wild_count = 0
	
	for other_npc in all_npcs:
		if not is_instance_valid(other_npc):
			continue
		if other_npc.has_method("is_dead") and other_npc.is_dead():
			continue  # Skip dead NPCs
		
		var other_type: String = other_npc.get("npc_type") if other_npc else ""
		var other_clan: String = other_npc.get("clan_name") if other_npc else ""
		
		# Only make women, sheep, and goats wild (herdable NPCs)
		if other_clan == clan_name and (other_type == "woman" or other_type == "sheep" or other_type == "goat"):
			var taken: bool = other_npc.has_meta("raid_capture_taken") and bool(other_npc.get_meta("raid_capture_taken"))
			if RaidRules.prize_kept_when_clan_dies(taken):
				continue
			# Clear clan name (make wild)
			other_npc.set("clan_name", "")
			# Clear herd relationships
			other_npc.set("is_herded", false)
			other_npc.set("herder", null)
			other_npc.set("herd_mentality_active", false)
			
			# Force FSM to re-evaluate state
			var other_fsm = other_npc.get("fsm")
			if other_fsm:
				other_fsm.evaluation_timer = 0.0
			
			made_wild_count += 1
			print("🔄 %s became wild (clan %s died)" % [
				other_npc.get("npc_name") if other_npc else "NPC",
				clan_name
			])
	
	if made_wild_count > 0:
		print("💀 CLAN DEATH: Made %d NPCs wild from clan %s" % [made_wild_count, clan_name])
