extends Node

const PlaceholderCardRegistryScript = preload("res://scripts/config/placeholder_card_registry.gd")
const CardVisualController = preload("res://scripts/systems/card_visual_controller.gd")
const WeaponOverlayCombat = preload("res://scripts/systems/weapon_overlay_combat.gd")
const TunerMannequinLayoutScript = preload("res://scripts/tools/tuner_mannequin_layout.gd")
const TunerBodyVisualScript = preload("res://scripts/tools/tuner_body_visual.gd")
const TunerIdlePreviewScript = preload("res://scripts/tools/tuner_idle_preview.gd")
const PawnDeathAnimationScript = preload("res://scripts/systems/pawn_death_animation.gd")
const PartsRegistry = preload("res://scripts/config/character_card_parts_registry.gd")
const ProceduralNose = preload("res://scripts/characters/procedural_nose.gd")
const ProceduralArmControllerScript = preload("res://scripts/systems/procedural_arm_controller.gd")
const MannequinPoseRuntimeScript = preload("res://scripts/systems/mannequin_pose_runtime.gd")
const MannequinAnchorResolverScript = preload("res://scripts/systems/mannequin_anchor_resolver.gd")
const LimbPresetCoordsScript = preload("res://scripts/systems/limb_preset_coords.gd")

const CARD_NPC_TYPES: Array[String] = ["caveman", "clansman", "woman", "baby"]
const PROCEDURAL_MANNEQUIN_NPC_TYPES: Array[String] = ["caveman", "clansman", "woman", "baby"]
const LEGACY_BAKED_CARD_NPC_TYPES: Array[String] = []
## Main/gameplay: layered body+head only; procedural IK stays in Limb Tuner.
const PROCEDURAL_MANNEQUIN_ENABLED_IN_GAME := false
var overlay_sync_call_count: int = 0
const RUNTIME_LAYERED_MANNEQUIN_DISPLAY_HEIGHT := PlaceholderCardRegistryScript.RUNTIME_MANNEQUIN_DISPLAY_HEIGHT
const BABY_MANNEQUIN_DISPLAY_HEIGHT := RUNTIME_LAYERED_MANNEQUIN_DISPLAY_HEIGHT * 0.5
## Slightly larger head than the half-size body. Tune after a look, not per baby.
const BABY_HEAD_MUL := 1.22

const NPC_ARM_CULL_DISTANCE_PX := 1400.0

var registry = PlaceholderCardRegistryScript.new()
var _idle_previews: Dictionary = {}
var _mannequin_layout_cache


func uses_placeholder_cards(entity: Node) -> bool:
	if entity == null or not is_instance_valid(entity):
		return false
	if entity.is_in_group("player"):
		return true
	var scr: Variant = entity.get_script()
	if scr is Script and str((scr as Script).resource_path).ends_with("player.gd"):
		return true
	var nt: Variant = entity.get("npc_type")
	return nt != null and str(nt) in CARD_NPC_TYPES


func _eligible_for_layered_mannequin_body(entity: Node) -> bool:
	if entity == null or not is_instance_valid(entity):
		return false
	if not uses_placeholder_cards(entity):
		return false
	if entity.is_in_group("player"):
		return true
	var scr: Variant = entity.get_script()
	if scr is Script and str((scr as Script).resource_path).ends_with("player.gd"):
		return true
	var nt: Variant = entity.get("npc_type")
	return nt != null and str(nt) in PROCEDURAL_MANNEQUIN_NPC_TYPES


func uses_procedural_mannequin(entity: Node) -> bool:
	return PROCEDURAL_MANNEQUIN_ENABLED_IN_GAME and _eligible_for_layered_mannequin_body(entity)


## Gameplay: body+head layers + floating weapon overlay (no procedural arms).
func uses_layered_body_mannequin(entity: Node) -> bool:
	return not PROCEDURAL_MANNEQUIN_ENABLED_IN_GAME and _eligible_for_layered_mannequin_body(entity)


func uses_legacy_baked_card(entity: Node) -> bool:
	if entity == null or not is_instance_valid(entity):
		return false
	var nt: Variant = entity.get("npc_type")
	return nt != null and str(nt) in LEGACY_BAKED_CARD_NPC_TYPES


func entity_is_dead_or_dying(entity: Node) -> bool:
	if entity == null or not is_instance_valid(entity):
		return true
	if entity.get_meta("holdables_hidden_on_death", false):
		return true
	if PawnDeathAnimationScript.is_playing(entity) or PawnDeathAnimationScript.is_pose_locked(entity):
		return true
	if entity.has_method("is_dead") and entity.is_dead():
		return true
	var hc: Node = entity.get_node_or_null("HealthComponent")
	if hc != null and hc.get("is_dead") == true:
		return true
	return bool(entity.get_meta("is_dead", false))


## Hide floating weapon overlay (and procedural arms) when a pawn dies — idempotent.
func hide_holdables_on_death(entity: Node) -> void:
	if entity == null or not is_instance_valid(entity):
		return
	entity.set_meta("holdables_hidden_on_death", true)
	if not uses_placeholder_cards(entity):
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay:
		overlay.visible = false
		overlay.set_meta("card_overlay_thrust_ready_final", false)
	var carry_hold: Sprite2D = sprite.get_node_or_null("CarryHold") as Sprite2D
	if carry_hold:
		carry_hold.visible = false
	WeaponOverlayCombat.set_overlay_state(entity, WeaponOverlayCombat.OverlayState.IDLE)
	_disable_procedural_arms(entity)


func apply_to_npc(npc: Node) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	if not uses_placeholder_cards(npc):
		return
	if uses_procedural_mannequin(npc):
		var card_index: int = _resolve_card_index(npc, true)
		_apply_procedural_mannequin(npc, card_index)
		return
	if uses_layered_body_mannequin(npc):
		var card_index: int = _resolve_card_index(npc, true)
		_apply_layered_body_mannequin(npc, card_index)
		return
	var sprite: Sprite2D = npc.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var npc_type: String = str(npc.get("npc_type")) if npc.get("npc_type") != null else ""
	var texture: Texture2D = _resolve_body_texture(npc, npc_type)
	if texture == null:
		return
	var foot_y: float = CardVisualController.apply_card_layout(sprite, texture, registry)
	npc.set("_card_foot_y", foot_y)
	if npc.has_method("_store_sprite_base_position"):
		npc._store_sprite_base_position()
	elif "_sprite_base_position" in npc:
		npc.set("_sprite_base_position", sprite.position)
	_apply_skin_modulate(npc)
	sync_progress_display_position(npc)


func sync_progress_display_position(entity: Node, extra_above_head_px: float = 0.0) -> void:
	if entity == null or not is_instance_valid(entity):
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	var y: float = -88.0
	var tex: Texture2D = null
	if uses_layered_body_mannequin(entity):
		var foot_y: float = float(entity.get("_card_foot_y")) if entity.get("_card_foot_y") != null else -RUNTIME_LAYERED_MANNEQUIN_DISPLAY_HEIGHT * 0.5
		var display_h: float = RUNTIME_LAYERED_MANNEQUIN_DISPLAY_HEIGHT
		if str(entity.get("npc_type")) == "baby":
			display_h = BABY_MANNEQUIN_DISPLAY_HEIGHT
		var r: float = PlaceholderCardRegistryScript.PROGRESS_CIRCLE_RADIUS
		var gap: float = PlaceholderCardRegistryScript.PROGRESS_CIRCLE_GAP_ABOVE_CARD + maxf(extra_above_head_px, 0.0)
		y = foot_y - display_h - r - gap
	elif uses_procedural_mannequin(entity):
		if _entity_uses_female_mannequin(entity):
			tex = PartsRegistry.load_female_body()
		if tex == null:
			tex = PartsRegistry.load_blank_body()
		if tex:
			y = registry.get_runtime_mannequin_progress_display_y(tex)
			if str(entity.get("npc_type")) == "baby":
				y *= 0.5
			y -= maxf(extra_above_head_px, 0.0)
	elif sprite and sprite.texture:
		tex = sprite.texture
	if tex and not uses_layered_body_mannequin(entity):
		if uses_procedural_mannequin(entity):
			pass
		else:
			y = registry.get_progress_display_y(tex)
			y -= maxf(extra_above_head_px, 0.0)
	var progress: Variant = entity.get("progress_display")
	if progress is Node2D:
		(progress as Node2D).position = Vector2(0.0, y)
		if YSortUtils:
			YSortUtils.update_world_timer_draw_order(progress as CanvasItem)
	var eat_progress: Variant = entity.get("eat_progress_display")
	if eat_progress is Node2D:
		(eat_progress as Node2D).position = Vector2(0.0, y)
		if YSortUtils:
			YSortUtils.update_world_timer_draw_order(eat_progress as CanvasItem)


func apply_to_player(player: Node) -> void:
	if player == null or not is_instance_valid(player):
		return
	var card_index: int = _resolve_card_index(player, false)
	if uses_procedural_mannequin(player):
		_apply_procedural_mannequin(player, card_index)
		return
	if uses_layered_body_mannequin(player):
		_apply_layered_body_mannequin(player, card_index)
		return
	var sprite: Sprite2D = player.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	player.set("card_index", card_index)
	player.set_meta("card_index", card_index)
	var texture: Texture2D = registry.get_clansmen_card(card_index)
	if texture == null:
		return
	var foot_y: float = CardVisualController.apply_card_layout(sprite, texture, registry)
	player.set("_card_foot_y", foot_y)
	if "_sprite_base_position" in player:
		player.set("_sprite_base_position", sprite.position)
	sync_progress_display_position(player)


func restore_body_after_knap(npc: Node) -> void:
	apply_to_npc(npc)


func apply_card_layout_only(npc: Node) -> void:
	apply_to_npc(npc)


func tick_card_bounce(npc: Node, delta: float, moving: bool) -> void:
	if npc == null or not uses_placeholder_cards(npc):
		return
	if PawnDeathAnimationScript.is_playing(npc) or PawnDeathAnimationScript.is_pose_locked(npc):
		return
	if npc.has_method("is_dead") and npc.is_dead():
		return
	if npc.get_meta("is_crouching", false) == true:
		_tick_crouch_mannequin(npc, delta, moving)
		return
	if WeaponOverlayCombat.get_overlay_state(npc) == WeaponOverlayCombat.OverlayState.STRIKING:
		npc.set("_card_bounce_moving", moving)
		return
	var sprite: Sprite2D = npc.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	if uses_procedural_mannequin(npc) or uses_layered_body_mannequin(npc):
		_tick_layered_body_mannequin(npc, sprite, delta, moving)
		return
	if sprite.texture == null:
		return
	var foot_y: float = float(npc.get("_card_foot_y")) if npc.get("_card_foot_y") != null else registry.get_card_foot_y(sprite.texture)
	var bounce_time: float = float(npc.get("_card_bounce_time")) if npc.get("_card_bounce_time") != null else 0.0
	bounce_time = CardVisualController.tick_walk_bounce(sprite, foot_y, bounce_time, moving, delta)
	npc.set("_card_bounce_time", bounce_time)
	npc.set("_card_bounce_moving", moving)


## Apply flip + optional lagged walk bounce to weapon overlay (call after combat pose updates).
func sync_weapon_overlay_flip(entity: Node) -> void:
	if entity == null or not is_instance_valid(entity) or not uses_placeholder_cards(entity):
		return
	overlay_sync_call_count += 1
	if entity_is_dead_or_dying(entity):
		hide_holdables_on_death(entity)
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay == null or not overlay.visible:
		return
	if WeaponOverlayCombat.get_overlay_state(entity) == WeaponOverlayCombat.OverlayState.STRIKING:
		return
	if overlay.get_meta("card_overlay_thrust_ready_final", false):
		var mirror_ready: bool = true
		if entity.has_method("get_equipped_weapon_type"):
			var wt_ready: ResourceData.ResourceType = entity.get_equipped_weapon_type()
			if wt_ready != ResourceData.ResourceType.NONE:
				mirror_ready = WeaponOverlayCombat.uses_overlay_texture_mirror(registry, wt_ready)
		overlay.flip_h = sprite.flip_h if mirror_ready else false
		overlay.position = overlay.get_meta("card_overlay_offset", Vector2.ZERO)
		return
	var weapon_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE
	if entity.has_method("get_equipped_weapon_type"):
		weapon_type = entity.get_equipped_weapon_type()
	elif entity.get("_equipped_item") != null:
		weapon_type = entity.get("_equipped_item") as ResourceData.ResourceType
	var ostate: int = WeaponOverlayCombat.get_overlay_state(entity)
	var base_offset: Vector2 = overlay.get_meta("card_overlay_offset", Vector2.ZERO)
	# Layered pawn swing weapons: read registry every frame (meta alone ignored Y tuning).
	if (
		uses_layered_body_mannequin(entity)
		and weapon_type != ResourceData.ResourceType.NONE
		and _is_swing_overlay_weapon(weapon_type)
		and ostate != WeaponOverlayCombat.OverlayState.STRIKING
	):
		if ostate == WeaponOverlayCombat.OverlayState.READY:
			# Windup pose (rotation + mirror) comes from apply_ready_pose each frame.
			return
		var local_pos: Vector2 = layered_pawn_tool_overlay_local_pos(sprite, weapon_type)
		overlay.set_meta("card_overlay_offset", Vector2(local_pos.x, local_pos.y))
		overlay.flip_h = false
		overlay.position = _mirrored_layered_overlay_pos(sprite, local_pos)
		return
	var mirror_tex: bool = true
	if weapon_type != ResourceData.ResourceType.NONE:
		mirror_tex = WeaponOverlayCombat.uses_overlay_texture_mirror(registry, weapon_type)
	var bounce_y: float = 0.0
	var swing_delta := Vector2.ZERO
	## Pawn mode: WeaponOverlay is a Sprite child — it inherits body bounce; no extra lag/sway.
	var pawn_mode := uses_layered_body_mannequin(entity)
	if entity.get("_card_bounce_moving") == true and not pawn_mode:
		var bounce_time: float = float(entity.get("_card_bounce_time")) if entity.get("_card_bounce_time") != null else 0.0
		bounce_y = CardVisualController.weapon_overlay_walk_bounce_offset_y(bounce_time, true)
		if weapon_type == ResourceData.ResourceType.SPEAR and LimbPresetRegistry != null and uses_procedural_mannequin(entity):
			var preset := LimbPresetRegistry.get_preset(weapon_type, "clansmen_1")
			if preset != null:
				CardVisualController.sync_weapon_overlay_flip(
					sprite, overlay, base_offset, mirror_tex, bounce_y, Vector2.ZERO
				)
				_apply_spear_overlay_walk_sway(entity, sprite, overlay, preset, bounce_time)
				return
		var shoulder := Vector2.ZERO
		if LimbPresetRegistry != null and weapon_type != ResourceData.ResourceType.NONE:
			var preset := LimbPresetRegistry.get_preset(weapon_type, "clansmen_1")
			if preset != null:
				shoulder = preset.shoulder_offset_px
		swing_delta = CardVisualController.walk_weapon_overlay_sway_delta_display(
			sprite, base_offset, shoulder, bounce_time, true
		)
	CardVisualController.sync_weapon_overlay_flip(sprite, overlay, base_offset, mirror_tex, bounce_y, swing_delta)


func _apply_spear_overlay_walk_sway(
	entity: Node,
	sprite: Sprite2D,
	overlay: Sprite2D,
	preset: WeaponLimbPreset,
	bounce_time: float
) -> void:
	## Move spear art with the grip point (same WalkArmSwing path as the tuner).
	if overlay == null or preset == null:
		return
	var rig := entity as Node2D
	if rig == null:
		return
	var grip_px := preset.hand_grip_offset_px
	var grip_local := Vector2(grip_px.x * overlay.scale.x, grip_px.y * overlay.scale.y)
	var rest_grip_global := overlay.to_global(grip_local)
	var body_visual: Node2D = sprite.get_node_or_null("BodyVisual") as Node2D
	var shoulder_global := MannequinAnchorResolverScript.shoulder_global_from_display(
		sprite, body_visual, preset.shoulder_offset_px
	)
	var travel_sign := 1.0
	if entity is CharacterBody2D:
		var vel := (entity as CharacterBody2D).velocity
		if absf(vel.x) > 1.0:
			travel_sign = signf(vel.x)
	elif sprite.flip_h:
		travel_sign = -1.0
	var swung_global := MannequinPoseRuntimeScript._apply_walk_swing_global(
		rig,
		shoulder_global,
		rest_grip_global,
		bounce_time,
		true,
		travel_sign,
		ResourceData.ResourceType.SPEAR
	)
	overlay.global_position += swung_global - rest_grip_global


## Item icon in the woman's hand while her carry slot has a stack.
func sync_woman_carry_hold(entity: Node) -> void:
	if entity == null or not is_instance_valid(entity) or not uses_placeholder_cards(entity):
		return
	if str(entity.get("npc_type")) != "woman":
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var hold: Sprite2D = sprite.get_node_or_null("CarryHold") as Sprite2D
	if entity_is_dead_or_dying(entity):
		if hold:
			hold.visible = false
		return
	var item_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE
	var count := 0
	var inv = entity.get("inventory")
	if inv != null and inv.has_method("get_slot"):
		var slot: Dictionary = inv.get_slot(0)
		if not slot.is_empty():
			item_type = slot.get("type", ResourceData.ResourceType.NONE)
			count = int(slot.get("count", slot.get("quantity", 0)))
	if item_type == ResourceData.ResourceType.NONE or count <= 0:
		if hold:
			hold.visible = false
		return
	if hold == null:
		hold = Sprite2D.new()
		hold.name = "CarryHold"
		hold.z_index = 3
		hold.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sprite.add_child(hold)
	if int(hold.get_meta("carry_type", -1)) != int(item_type) or hold.texture == null:
		var path := ResourceData.get_resource_icon_path(item_type)
		var tex: Texture2D = null
		if path != "":
			if ResourceLoader.exists(path):
				tex = load(path) as Texture2D
			else:
				var image := Image.new()
				if image.load(ProjectSettings.globalize_path(path)) == OK:
					tex = ImageTexture.create_from_image(image)
		hold.texture = tex
		hold.set_meta("carry_type", int(item_type))
		if tex != null:
			WeaponOverlayCombat.apply_carry_hold_overlay_scale(sprite, hold)
	if hold.texture == null:
		hold.visible = false
		return
	hold.visible = true
	var display_px: Vector2 = registry.get_tool_overlay_offset_px(ResourceData.ResourceType.STONE) * registry.get_runtime_mannequin_display_scale()
	var sx: float = absf(sprite.scale.x)
	if sx < 0.001:
		sx = 1.0
	var local_pos := Vector2(display_px.x / sx, display_px.y / sx)
	hold.flip_h = false
	hold.position = _mirrored_layered_overlay_pos(sprite, local_pos)


## Show/hide the WeaponOverlay child on card entities (body card stays unchanged).
func sync_weapon_overlay(entity: Node, weapon_type: ResourceData.ResourceType, should_show: bool) -> void:
	if entity == null or not is_instance_valid(entity) or not uses_placeholder_cards(entity):
		return
	if entity_is_dead_or_dying(entity):
		hide_holdables_on_death(entity)
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay == null:
		return
	if not should_show or weapon_type == ResourceData.ResourceType.NONE:
		overlay.visible = false
		_sync_procedural_arm_process(entity)
		return
	var tex: Texture2D = registry.get_tool_overlay(weapon_type)
	if tex == null:
		overlay.visible = false
		_sync_procedural_arm_process(entity)
		return
	overlay.texture = tex
	# Body sprite is already card-scaled in apply_card_layout; large overlays match that grid.
	if (
		uses_layered_body_mannequin(entity)
		and weapon_type == ResourceData.ResourceType.STONE
	):
		WeaponOverlayCombat.apply_stone_overlay_scale(sprite, overlay)
	else:
		var overlay_scale: float = (
			registry.get_runtime_tool_overlay_scale(weapon_type)
			if uses_layered_body_mannequin(entity)
			else registry.get_tool_overlay_scale(weapon_type)
		)
		overlay.scale = Vector2(overlay_scale, overlay_scale)
	overlay.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	overlay.visible = true
	var ostate: int = WeaponOverlayCombat.get_overlay_state(entity)
	# Never clobber strike tween or ready pose with idle corner placement.
	if ostate == WeaponOverlayCombat.OverlayState.STRIKING:
		return
	if ostate == WeaponOverlayCombat.OverlayState.READY:
		_apply_overlay_combat_pose(entity, weapon_type, overlay)
		return
	if ostate == WeaponOverlayCombat.OverlayState.RECOVERING:
		_apply_overlay_combat_pose(entity, weapon_type, overlay)
		return
	if uses_procedural_mannequin(entity):
		_apply_overlay_combat_pose(entity, weapon_type, overlay)
		_sync_procedural_arm_process(entity)
		return
	var base_offset: Vector2 = _overlay_local_offset(sprite, _effective_overlay_offset_px(entity, weapon_type))
	if uses_layered_body_mannequin(entity):
		_disable_procedural_arms(entity)
	overlay.set_meta("card_overlay_offset", base_offset)
	CardVisualController.sync_weapon_overlay_flip(sprite, overlay, base_offset)
	_apply_overlay_combat_pose(entity, weapon_type, overlay)
	_sync_procedural_arm_process(entity)


## Update overlay rotation for ready/strike/idle combat poses.
func update_weapon_overlay_combat(entity: Node, weapon_type: ResourceData.ResourceType, aim_dir: Vector2) -> void:
	if entity == null or not is_instance_valid(entity) or not uses_placeholder_cards(entity):
		return
	if entity_is_dead_or_dying(entity):
		hide_holdables_on_death(entity)
		return
	if weapon_type == ResourceData.ResourceType.NONE or weapon_type == ResourceData.ResourceType.TRAVOIS:
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay == null or not overlay.visible:
		return
	var ostate: int = WeaponOverlayCombat.get_overlay_state(entity)
	if ostate == WeaponOverlayCombat.OverlayState.STRIKING:
		return
	if uses_procedural_mannequin(entity):
		_apply_overlay_combat_pose(entity, weapon_type, overlay, aim_dir)
		return
	if ostate == WeaponOverlayCombat.OverlayState.READY:
		WeaponOverlayCombat.apply_ready_pose(sprite, overlay, registry, weapon_type, aim_dir)
	elif ostate == WeaponOverlayCombat.OverlayState.RECOVERING:
		if WeaponOverlayCombat.should_hold_weapon_ready(entity):
			WeaponOverlayCombat.apply_ready_pose(sprite, overlay, registry, weapon_type, aim_dir)
		else:
			WeaponOverlayCombat.apply_idle_pose(sprite, overlay, registry, weapon_type)
	elif ostate == WeaponOverlayCombat.OverlayState.IDLE:
		WeaponOverlayCombat.apply_idle_pose(sprite, overlay, registry, weapon_type)


func play_weapon_overlay_strike(
	entity: Node,
	weapon_type: ResourceData.ResourceType,
	aim_dir: Vector2,
	on_hit: Callable,
	on_recovery_done: Callable = Callable()
) -> void:
	if entity == null or not is_instance_valid(entity):
		return
	if entity_is_dead_or_dying(entity):
		hide_holdables_on_death(entity)
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay == null:
		return
	var profile: Dictionary = registry.get_weapon_combat_profile(weapon_type)
	if LimbPresetRegistry:
		profile = LimbPresetRegistry.apply_combat_profile_overrides(profile, weapon_type)
	var keyframed_club := (
		weapon_type == ResourceData.ResourceType.WOOD
		and WeaponOverlayCombat.uses_club_keyframed_strike(profile)
	)
	if not keyframed_club:
		sync_weapon_overlay(entity, weapon_type, true)
	var combat_recovery_d: float = float(profile.get("combat_recovery_duration", 0.12))
	var combat_recovery_ready_d: float = float(profile.get("combat_recovery_duration_ready", combat_recovery_d))
	var strike_done := func() -> void:
		if not entity or not is_instance_valid(entity):
			return
		# Strike tween already retracts to ready — extra recovery poses caused visible bounce.
		var after: int = WeaponOverlayCombat.OverlayState.READY
		if (
			weapon_type == ResourceData.ResourceType.STONE
			or WeaponOverlayCombat.entity_in_throw_stance(entity)
		):
			after = WeaponOverlayCombat.OverlayState.IDLE
		WeaponOverlayCombat.set_overlay_state(entity, after)
		if on_recovery_done.is_valid():
			var unlock_d: float = combat_recovery_ready_d if WeaponOverlayCombat.should_hold_weapon_ready(entity) else combat_recovery_d
			var unlock_t := entity.get_tree().create_timer(maxf(unlock_d, 0.03))
			unlock_t.timeout.connect(func() -> void:
				if on_recovery_done.is_valid() and entity and is_instance_valid(entity):
					on_recovery_done.call()
			)
	WeaponOverlayCombat.play_strike(entity, sprite, overlay, registry, weapon_type, aim_dir, on_hit, strike_done)


func set_overlay_combat_state(entity: Node, st: int) -> void:
	WeaponOverlayCombat.set_overlay_state(entity, st)


func _apply_overlay_combat_pose(
	entity: Node,
	weapon_type: ResourceData.ResourceType,
	overlay: Sprite2D,
	aim_override: Vector2 = Vector2.INF
) -> void:
	if entity == null or overlay == null:
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var ostate: int = WeaponOverlayCombat.get_overlay_state(entity)
	if ostate == WeaponOverlayCombat.OverlayState.STRIKING:
		return
	if uses_procedural_mannequin(entity):
		var preset: WeaponLimbPreset = _mannequin_limb_preset(weapon_type)
		if preset != null:
			var aim: Vector2 = _resolve_overlay_aim(entity, aim_override)
			match ostate:
				WeaponOverlayCombat.OverlayState.READY:
					MannequinPoseRuntimeScript.apply_ready_overlay(
						sprite, overlay, registry, preset, weapon_type, aim, entity
					)
				WeaponOverlayCombat.OverlayState.RECOVERING:
					if WeaponOverlayCombat.should_hold_weapon_ready(entity):
						MannequinPoseRuntimeScript.apply_ready_overlay(
							sprite, overlay, registry, preset, weapon_type, aim, entity
						)
					else:
						MannequinPoseRuntimeScript.apply_idle_overlay(
							sprite, overlay, registry, preset, weapon_type, entity
						)
				_:
					MannequinPoseRuntimeScript.apply_idle_overlay(
						sprite, overlay, registry, preset, weapon_type, entity
					)
					WeaponOverlayCombat.set_overlay_state(entity, WeaponOverlayCombat.OverlayState.IDLE)
			return
	if ostate == WeaponOverlayCombat.OverlayState.READY:
		var aim: Vector2 = Vector2(1, 0)
		if entity.get("aim_dir") != null:
			aim = entity.get("aim_dir") as Vector2
		elif entity.get("last_facing") != null:
			aim = entity.get("last_facing") as Vector2
		WeaponOverlayCombat.apply_ready_pose(sprite, overlay, registry, weapon_type, aim)
	elif ostate == WeaponOverlayCombat.OverlayState.RECOVERING:
		if WeaponOverlayCombat.should_hold_weapon_ready(entity):
			var aim_r: Vector2 = WeaponOverlayCombat.resolve_recovery_aim(entity, Vector2(1, 0))
			WeaponOverlayCombat.apply_ready_pose(sprite, overlay, registry, weapon_type, aim_r)
		else:
			WeaponOverlayCombat.apply_idle_pose(sprite, overlay, registry, weapon_type)
	else:
		WeaponOverlayCombat.apply_idle_pose(sprite, overlay, registry, weapon_type)
		WeaponOverlayCombat.set_overlay_state(entity, WeaponOverlayCombat.OverlayState.IDLE)


func _mannequin_limb_preset(weapon_type: ResourceData.ResourceType) -> WeaponLimbPreset:
	if LimbPresetRegistry == null:
		return null
	return LimbPresetRegistry.get_preset(weapon_type, "clansmen_1")


func _resolve_overlay_aim(entity: Node, aim_override: Vector2) -> Vector2:
	if aim_override != Vector2.INF and aim_override.length_squared() > 0.0001:
		return aim_override.normalized()
	if entity.get("aim_dir") != null:
		var aim: Vector2 = entity.get("aim_dir") as Vector2
		if aim.length_squared() > 0.0001:
			return aim.normalized()
	if entity.get("last_facing") != null:
		var facing: Vector2 = entity.get("last_facing") as Vector2
		if facing.length_squared() > 0.0001:
			return facing.normalized()
	return Vector2(1, 0)


func layered_pawn_tool_overlay_display_px(weapon_type: ResourceData.ResourceType) -> Vector2:
	return registry.get_tool_overlay_offset_px(weapon_type) * registry.get_runtime_mannequin_display_scale()


func layered_pawn_tool_overlay_local_pos(sprite: Sprite2D, weapon_type: ResourceData.ResourceType) -> Vector2:
	if sprite == null:
		return Vector2.ZERO
	var display_px: Vector2 = layered_pawn_tool_overlay_display_px(weapon_type)
	var sx: float = absf(sprite.scale.x)
	if sx < 0.001:
		sx = 1.0
	# Unflipped side-slot base (+X = registry right). Mirror once in _mirrored_layered_overlay_pos.
	return Vector2(display_px.x / sx, display_px.y / sx)


func _mirrored_layered_overlay_pos(sprite: Sprite2D, local_pos: Vector2) -> Vector2:
	## Body flip_h mirrors texture only — child WeaponOverlay must mirror local X manually.
	if sprite != null and sprite.flip_h:
		return Vector2(-local_pos.x, local_pos.y)
	return local_pos


func apply_layered_pawn_tool_overlay_position(
	sprite: Sprite2D,
	overlay: Sprite2D,
	weapon_type: ResourceData.ResourceType
) -> Vector2:
	if sprite == null or overlay == null:
		return Vector2.ZERO
	var local_pos: Vector2 = layered_pawn_tool_overlay_local_pos(sprite, weapon_type)
	overlay.set_meta("card_overlay_offset", Vector2(local_pos.x, local_pos.y))
	overlay.flip_h = false
	overlay.position = _mirrored_layered_overlay_pos(sprite, local_pos)
	return local_pos


func _effective_overlay_offset_px(entity: Node, weapon_type: ResourceData.ResourceType) -> Vector2:
	var offset_px: Vector2 = registry.get_tool_overlay_offset_px(weapon_type)
	if not uses_layered_body_mannequin(entity) and LimbPresetRegistry:
		offset_px = LimbPresetRegistry.get_overlay_offset_idle_px(weapon_type)
	return offset_px * get_runtime_display_scale(entity)


func _is_swing_overlay_weapon(weapon_type: ResourceData.ResourceType) -> bool:
	var profile: Dictionary = registry.get_weapon_combat_profile(weapon_type)
	return int(profile.get("attack_kind", WeaponOverlayCombat.AttackKind.SWING_DOWN)) == WeaponOverlayCombat.AttackKind.SWING_DOWN


func get_runtime_display_scale(entity: Node) -> float:
	if uses_layered_body_mannequin(entity):
		return registry.get_runtime_mannequin_display_scale()
	return 1.0


func play_pawn_death_animation(entity: Node, on_complete: Callable = Callable()) -> bool:
	return PawnDeathAnimationScript.play(entity, on_complete)


func _entity_uses_female_mannequin(entity: Node) -> bool:
	if entity == null or not is_instance_valid(entity):
		return false
	if entity.is_in_group("player"):
		return false
	var nt: Variant = entity.get("npc_type")
	return nt != null and str(nt) == "woman"


func _runtime_layered_mannequin_layout(card_index: int, entity: Node = null):
	var layout = TunerMannequinLayoutScript.from_registry(registry, card_index)
	var display_h: float = RUNTIME_LAYERED_MANNEQUIN_DISPLAY_HEIGHT
	if entity != null and str(entity.get("npc_type")) == "baby":
		display_h = BABY_MANNEQUIN_DISPLAY_HEIGHT
	layout.display_height = display_h
	layout.sprite_scale = layout.display_height / layout.ref_texture_height
	layout.foot_y = -layout.display_height * 0.5
	return layout


func _resolve_hair_id(entity: Node, allow_npc_rng: bool) -> int:
	var hair_id: int = 0
	if entity != null and entity.has_meta("hair_id"):
		hair_id = int(entity.get_meta("hair_id"))
	if hair_id <= 0 and entity != null and entity.get("hair_id") != null:
		hair_id = int(entity.get("hair_id"))
	if hair_id < 1 or hair_id > PartsRegistry.HAIR_STYLE_COUNT:
		hair_id = 0
	if hair_id <= 0:
		if allow_npc_rng and entity != null and entity.has_method("npc_randi_range"):
			hair_id = entity.npc_randi_range(1, PartsRegistry.HAIR_STYLE_COUNT)
		else:
			var ws: int = 0
			if SimRng and SimRng.has_method("get_world_seed"):
				ws = int(SimRng.get_world_seed())
			var salt: int = 0
			if EntityRegistry:
				salt = int(EntityRegistry.get_id(entity))
			else:
				salt = int(hash(entity.get_instance_id())) if entity else 0
			salt = int(salt) ^ int(hash("hair_style"))
			hair_id = SimRng.make_scoped_rng(ws, salt).randi_range(1, PartsRegistry.HAIR_STYLE_COUNT)
	if entity != null:
		entity.set("hair_id", hair_id)
		entity.set_meta("hair_id", hair_id)
	return hair_id


func _resolve_hair_tone(entity: Node, allow_npc_rng: bool) -> String:
	var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	var GenomeOpsScript = load("res://scripts/genetics/genome_ops.gd")
	var forced := entity != null and bool(entity.get_meta("hair_tone_forced", false))
	var tone := ""
	if entity != null and entity.has_meta("hair_tone"):
		tone = str(entity.get_meta("hair_tone"))
	if tone.is_empty() and entity != null and entity.get("hair_tone") != null:
		tone = str(entity.get("hair_tone"))
	tone = tone.strip_edges()
	var known := false
	for id in PartsRegistry.HAIR_TONE_IDS:
		if id == tone:
			known = true
			break
	var rng := _hair_genetics_rng(entity, allow_npc_rng)
	if entity != null:
		BirthEngineScript.ensure_genome(entity, rng)
	if not forced:
		var genome: Dictionary = BirthEngineScript.genome_from_entity(entity)
		if GenomeOpsScript.has_complete_genome(genome):
			tone = PhenotypeScript.hair_tone_from_genome(genome)
			known = true
	if not known:
		tone = "Brown"
	tone = PartsRegistry.normalize_hair_tone(tone)
	if entity != null:
		entity.set("hair_tone", tone)
		entity.set_meta("hair_tone", tone)
	return tone


func _hair_genetics_rng(entity: Node, allow_npc_rng: bool) -> RandomNumberGenerator:
	if allow_npc_rng and entity != null and entity.has_method("npc_randi_range"):
		var seeded := RandomNumberGenerator.new()
		if entity.get("_gameplay_rng") is RandomNumberGenerator:
			seeded.seed = int((entity.get("_gameplay_rng") as RandomNumberGenerator).seed) ^ int(hash("hair_genome"))
		else:
			seeded.seed = int(entity.get_instance_id())
		return seeded
	var ws: int = 0
	if SimRng and SimRng.has_method("get_world_seed"):
		ws = int(SimRng.get_world_seed())
	var salt: int = 0
	if EntityRegistry and entity != null:
		salt = int(EntityRegistry.get_id(entity))
	elif entity != null:
		salt = int(hash(entity.get_instance_id()))
	salt = int(salt) ^ int(hash("hair_genome"))
	return SimRng.make_scoped_rng(ws, salt)


func _layer_layout_for_entity(entity: Node) -> CharacterCardLayerLayout:
	var allow_rng := not (entity != null and entity.is_in_group("player"))
	var layout: CharacterCardLayerLayout
	if entity != null and str(entity.get("npc_type")) == "baby":
		layout = PartsRegistry.clone_layout(PartsRegistry.get_layout())
		layout.hair_texture_path = ""
	else:
		var hair_id: int = _resolve_hair_id(entity, allow_rng)
		_resolve_hair_tone(entity, allow_rng)
		layout = PartsRegistry.layout_with_hair(hair_id, _entity_uses_female_mannequin(entity))
	_apply_genetic_face(layout, entity)
	return layout


func _apply_genetic_face(layout: CharacterCardLayerLayout, entity: Node) -> void:
	if layout == null or entity == null:
		return
	var BirthEngineScript = load("res://scripts/genetics/birth_engine.gd")
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	var GenomeOpsScript = load("res://scripts/genetics/genome_ops.gd")
	var allow_rng := not entity.is_in_group("player")
	BirthEngineScript.ensure_genome(entity, _hair_genetics_rng(entity, allow_rng))
	var genome: Dictionary = BirthEngineScript.genome_from_entity(entity)
	if not GenomeOpsScript.has_complete_genome(genome):
		return
	var nose_id: String = PhenotypeScript.nose_id_from_genome(genome)
	var brow_id: String = PhenotypeScript.brow_id_from_genome(genome)
	layout.nose_texture_path = PhenotypeScript.nose_texture_path(nose_id)
	layout.brow_texture_path = PhenotypeScript.brow_texture_path(brow_id)
	layout.eye_scale_mul = PhenotypeScript.eye_scale_from_genome(genome)
	layout.eye_aspect = PhenotypeScript.eye_aspect_from_genome(genome)
	layout.pupil_color = PhenotypeScript.pupil_color_from_genome(genome)
	layout.nose_scale_mul = PhenotypeScript.nose_scale_from_genome(genome)
	layout.mouth_scale_mul = PhenotypeScript.mouth_scale_from_genome(genome)
	layout.mouth_visible = true
	## Procedural line noses — family from genome; pin from shared layered layout.
	if PhenotypeScript.USE_PROCEDURAL_NOSE:
		entity.set_meta("procedural_nose_params", PhenotypeScript.nose_params_from_genome(genome))
	elif entity.has_meta("procedural_nose_params"):
		entity.remove_meta("procedural_nose_params")


func _overlay_local_offset(sprite: Sprite2D, offset_px: Vector2) -> Vector2:
	if offset_px == Vector2.ZERO or sprite == null:
		return Vector2.ZERO
	var sx: float = absf(sprite.scale.x)
	if sx < 0.001:
		sx = 1.0
	return Vector2(offset_px.x / sx, offset_px.y / sx)


func get_card_index_from_texture_path(path: String) -> int:
	if path.is_empty():
		return 0
	var base: String = path.get_file().get_basename()
	if base.begins_with("clansmen_card"):
		var num_str: String = base.trim_prefix("clansmen_card")
		if num_str.is_valid_int():
			return int(num_str)
	return 0


func get_card_index_from_entity(entity: Node) -> int:
	if entity == null or not is_instance_valid(entity):
		return 0
	if entity.has_meta("card_index"):
		var meta_idx: int = int(entity.get_meta("card_index"))
		if meta_idx > 0:
			return meta_idx
	if entity.get("card_index") != null:
		var prop_idx: int = int(entity.get("card_index"))
		if prop_idx > 0:
			return prop_idx
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite and sprite.texture:
		var from_tex: int = get_card_index_from_texture_path(sprite.texture.resource_path)
		if from_tex > 0:
			return from_tex
	return 0


func _find_player_node() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	var player: Node = tree.get_first_node_in_group("player")
	if player:
		return player
	return tree.root.find_child("Player", true, false)


## Father NPC or player (when reproduction passes null for player). Sons inherit this card_index.
func resolve_father_card_index(father: Node) -> int:
	var idx: int = get_card_index_from_entity(father)
	if idx > 0:
		return idx
	var player: Node = _find_player_node()
	idx = get_card_index_from_entity(player)
	if idx > 0:
		return idx
	var ws: int = 0
	if SimRng and SimRng.has_method("get_world_seed"):
		ws = int(SimRng.get_world_seed())
	return SimRng.make_scoped_rng(ws, hash("father_card_fallback")).randi_range(1, registry.CLANSMEN_CARD_COUNT)


func assign_inherited_card_index(child: Node, father: Node) -> int:
	var idx: int = resolve_father_card_index(father)
	if child:
		child.set("card_index", idx)
		child.set_meta("card_index", idx)
	return idx


func _resolve_body_texture(npc: Node, npc_type: String) -> Texture2D:
	match npc_type:
		"woman":
			return registry.get_woman_card()
		"baby":
			return registry.get_baby_card()
		"caveman", "clansman":
			var card_index: int = _resolve_card_index(npc, true)
			npc.set("card_index", card_index)
			npc.set_meta("card_index", card_index)
			return registry.get_clansmen_card(card_index)
		_:
			return null


func _resolve_card_index(entity: Node, allow_npc_rng: bool) -> int:
	var card_index: int = 0
	if entity.has_meta("card_index"):
		card_index = int(entity.get_meta("card_index"))
	if card_index <= 0 and entity.get("card_index") != null:
		card_index = int(entity.get("card_index"))
	if card_index <= 0:
		if allow_npc_rng and entity.has_method("npc_randi_range"):
			card_index = entity.npc_randi_range(1, registry.CLANSMEN_CARD_COUNT)
		else:
			var ws: int = 0
			if SimRng and SimRng.has_method("get_world_seed"):
				ws = int(SimRng.get_world_seed())
			var salt: int = EntityRegistry.get_id(entity) if EntityRegistry else hash(entity.get_instance_id())
			card_index = SimRng.make_scoped_rng(ws, salt).randi_range(1, registry.CLANSMEN_CARD_COUNT)
	entity.set("card_index", card_index)
	entity.set_meta("card_index", card_index)
	return card_index


func _apply_procedural_mannequin(entity: Node, card_index: int) -> void:
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	entity.set("card_index", card_index)
	entity.set_meta("card_index", card_index)
	var layout = TunerMannequinLayoutScript.from_registry(registry, card_index)
	sprite.texture = null
	sprite.region_enabled = false
	sprite.hframes = 1
	sprite.vframes = 1
	sprite.frame = 0
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.scale = Vector2.ONE * layout.sprite_scale
	var foot_y: float = layout.foot_y
	sprite.position = Vector2(0.0, foot_y)
	entity.set("_card_foot_y", foot_y)
	_ensure_procedural_rig(entity)
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	if body_visual and body_visual.has_method("apply_layout"):
		body_visual.call("apply_layout", layout, _layer_layout_for_entity(entity))
	if body_visual and body_visual.has_method("apply_runtime_draw_layers"):
		body_visual.call("apply_runtime_draw_layers")
	if body_visual and body_visual.has_method("sync_head_draw_transform"):
		body_visual.call("sync_head_draw_transform")
	var arm_ctrl: Node = entity.get_node_or_null("ProceduralArmController")
	if arm_ctrl:
		arm_ctrl.set("body_card_id", "clansmen_1")
	if entity.has_method("_store_sprite_base_position"):
		entity._store_sprite_base_position()
	elif "_sprite_base_position" in entity:
		entity.set("_sprite_base_position", sprite.position)
	if entity.get("npc_type") != null:
		_apply_skin_modulate(entity)
	sync_progress_display_position(entity)
	var preview = _get_idle_preview(entity)
	preview.set_playing(true)
	preview.reset()
	_sync_procedural_arm_process(entity)


func _apply_layered_body_mannequin(entity: Node, card_index: int) -> void:
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	entity.set("card_index", card_index)
	entity.set_meta("card_index", card_index)
	var layout = _runtime_layered_mannequin_layout(card_index, entity)
	sprite.texture = null
	sprite.region_enabled = false
	sprite.hframes = 1
	sprite.vframes = 1
	sprite.frame = 0
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.scale = Vector2.ONE * layout.sprite_scale
	var foot_y: float = layout.foot_y
	sprite.position = Vector2(0.0, foot_y)
	entity.set("_card_foot_y", foot_y)
	_ensure_body_visual_rig(entity)
	_disable_procedural_arms(entity)
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	if body_visual and body_visual.has_method("apply_layout"):
		body_visual.call("apply_layout", layout, _layer_layout_for_entity(entity))
	_apply_procedural_nose_texture(entity, body_visual)
	if body_visual and body_visual.has_method("apply_runtime_draw_layers"):
		body_visual.call("apply_runtime_draw_layers")
	if body_visual and body_visual.has_method("sync_head_draw_transform"):
		body_visual.call("sync_head_draw_transform")
	if entity.has_method("_store_sprite_base_position"):
		entity._store_sprite_base_position()
	elif "_sprite_base_position" in entity:
		entity.set("_sprite_base_position", sprite.position)
	_apply_skin_modulate(entity)
	_apply_body_build_scale(entity)
	sync_progress_display_position(entity)


func _apply_procedural_nose_texture(entity: Node, body_visual: Node) -> void:
	if entity == null or body_visual == null:
		return
	if not entity.has_meta("procedural_nose_params"):
		return
	if not body_visual.has_method("set_nose_texture"):
		return
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	if not PhenotypeScript.USE_PROCEDURAL_NOSE:
		return
	var ProceduralNose = load("res://scripts/characters/procedural_nose.gd")
	var params: Dictionary = entity.get_meta("procedural_nose_params")
	body_visual.call("set_nose_texture", ProceduralNose.texture_for_params(params))
	## Grey-144 outline art — same skin modulate as head (not white-mask ink tint).
	if body_visual.has_method("set_procedural_nose_ink"):
		body_visual.call("set_procedural_nose_ink", false)


func _disable_procedural_arms(entity: Node) -> void:
	var arm_ctrl: Node = entity.get_node_or_null("ProceduralArmController")
	if arm_ctrl == null:
		return
	arm_ctrl.set("enabled", false)
	arm_ctrl.set("force_show_arms", false)
	arm_ctrl.set_process(false)
	if arm_ctrl.has_method("_set_arms_visible"):
		arm_ctrl.call("_set_arms_visible", false)


func _ensure_body_visual_rig(entity: Node) -> void:
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	if body_visual == null:
		body_visual = TunerBodyVisualScript.new()
		body_visual.name = "BodyVisual"
		sprite.add_child(body_visual)
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay:
		overlay.z_as_relative = true
		overlay.z_index = TunerBodyVisualScript.WEAPON_DRAW_Z_INDEX
		sprite.move_child(overlay, -1)


func _sync_procedural_arm_process(entity: Node) -> void:
	if not uses_procedural_mannequin(entity):
		return
	var arm_ctrl: Node = entity.get_node_or_null("ProceduralArmController")
	if arm_ctrl == null:
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		arm_ctrl.set_process(false)
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	var weapon_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE
	if entity.has_method("get_equipped_weapon_type"):
		weapon_type = entity.get_equipped_weapon_type()
	elif entity.get("_equipped_item") != null:
		weapon_type = entity.get("_equipped_item") as ResourceData.ResourceType
	var show_arms := (
		overlay != null
		and overlay.visible
		and (
			weapon_type == ResourceData.ResourceType.SPEAR
			or weapon_type == ResourceData.ResourceType.WOOD
		)
	)
	if arm_ctrl.get("force_show_arms") == true:
		show_arms = true
	show_arms = _should_process_procedural_arms(entity, show_arms)
	arm_ctrl.set_process(show_arms)


func _should_process_procedural_arms(entity: Node, show_arms: bool) -> bool:
	if not show_arms:
		return false
	if entity.is_in_group("player"):
		return true
	if not (entity is Node2D):
		return show_arms
	var tree := entity.get_tree()
	if tree == null:
		return show_arms
	var player := tree.get_first_node_in_group("player") as Node2D
	if player == null or not is_instance_valid(player):
		return show_arms
	var cull_sq: float = NPC_ARM_CULL_DISTANCE_PX * NPC_ARM_CULL_DISTANCE_PX
	return (entity as Node2D).global_position.distance_squared_to(player.global_position) <= cull_sq


func _ensure_procedural_rig(entity: Node) -> void:
	_ensure_body_visual_rig(entity)
	var arm_ctrl: Node = entity.get_node_or_null("ProceduralArmController")
	if arm_ctrl == null:
		arm_ctrl = ProceduralArmControllerScript.new()
		arm_ctrl.name = "ProceduralArmController"
		arm_ctrl.use_tuner_arm_layers = true
		arm_ctrl.body_card_id = "clansmen_1"
		entity.add_child(arm_ctrl)
	elif arm_ctrl.get("use_tuner_arm_layers") != true:
		arm_ctrl.set("use_tuner_arm_layers", true)
		if arm_ctrl.has_method("initialize_tuner_arm_layers"):
			arm_ctrl.initialize_tuner_arm_layers()
	elif arm_ctrl.has_method("is_tuner_arm_layers_ready") and not arm_ctrl.is_tuner_arm_layers_ready():
		arm_ctrl.initialize_tuner_arm_layers()
	if arm_ctrl:
		arm_ctrl.set("body_card_id", "clansmen_1")


func _hut_work_motion_mul(entity: Node) -> float:
	if entity == null or not entity.get_meta("hut_work_presence_active", false):
		return 1.0
	return float(entity.get_meta("hut_work_motion_scale", HutWomanWorkPresence.WORK_IDLE_MOTION_MUL))


func _tick_hut_work_idle_mannequin(entity: Node, sprite: Sprite2D, delta: float, foot_y: float) -> void:
	var motion_mul: float = _hut_work_motion_mul(entity)
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	var card_index: int = get_card_index_from_entity(entity)
	if card_index <= 0:
		card_index = 1
	var layout = _get_mannequin_layout(card_index)
	var pose_info: Dictionary = HutWomanWorkPresence.get_idle_pose_for_visual(entity)
	var pose: int = int(pose_info.get("pose", 0))
	var t: float = float(pose_info.get("time", 0.0))
	sprite.position.y = roundf(foot_y)
	entity.set("_card_bounce_moving", false)
	if pose == 1 and body_visual and body_visual.has_method("set_gather_state"):
		var bend: float = (sin(t * 2.2) * 0.11 + 0.08) * motion_mul
		var head_fwd: float = (sin(t * 1.7) * layout.display_to_local(5.0) + layout.display_to_local(7.0)) * motion_mul
		body_visual.call("set_gather_state", bend, head_fwd)
		return
	var preview = _get_idle_preview(entity)
	var lookaround := pose == 2
	if lookaround:
		preview.set_variant(TunerIdlePreviewScript.VARIANT_ID)
		preview.set_sun_shield_scan_mode(true)
		preview.set_look_hold_sec(0.9)
		preview.begin_sun_shield_raise_if_idle()
	else:
		preview.set_variant(TunerIdlePreviewScript.VARIANT_BASE)
		preview.set_sun_shield_scan_mode(false)
	preview.tick(delta)
	var body_amp: float = layout.display_to_local(TunerIdlePreviewScript.BODY_BOUNCE_DISPLAY_PX)
	var head_amp: float = layout.display_to_local(TunerIdlePreviewScript.HEAD_BOB_DISPLAY_PX)
	sprite.position.y = roundf(foot_y + preview.body_bounce_offset(body_amp) * motion_mul)
	var look_right: bool = preview.head_look_right()
	if sprite.flip_h:
		look_right = not preview.head_look_right()
	if lookaround:
		preview.tick_hand_shade_slide(delta, sprite.flip_h, look_right)
	var scan_mul: float = motion_mul * 0.55 if lookaround else 0.0
	entity.set("_idle_arm2_raise_blend", (preview.arm2_raise_blend() * motion_mul) if lookaround else 0.0)
	entity.set("_idle_scan_blend", preview.scan_blend() * scan_mul if lookaround else 0.0)
	entity.set("_idle_arm2_lowering", preview.is_arm2_lowering() if lookaround else false)
	entity.set_meta("_idle_sun_shield_scan_active", lookaround and preview.is_sun_shield_scan_mode())
	if body_visual and body_visual.has_method("set_idle_state"):
		body_visual.call(
			"set_idle_state",
			preview.head_bob_offset(head_amp) * motion_mul,
			preview.body_sway_rad() * motion_mul,
			look_right
		)
	if uses_procedural_mannequin(entity):
		_sync_procedural_arm_process(entity)


func _tick_layered_body_mannequin(entity: Node, sprite: Sprite2D, delta: float, moving: bool) -> void:
	if uses_layered_body_mannequin(entity):
		_tick_pawn_body_mannequin(entity, sprite, delta, moving)
		return
	var foot_y: float = float(entity.get("_card_foot_y")) if entity.get("_card_foot_y") != null else -PlaceholderCardRegistryScript.RUNTIME_MANNEQUIN_DISPLAY_HEIGHT * 0.5
	if entity.get_meta("hut_work_presence_active", false) and not moving:
		_tick_hut_work_idle_mannequin(entity, sprite, delta, foot_y)
		return
	var bounce_time: float = float(entity.get("_card_bounce_time")) if entity.get("_card_bounce_time") != null else 0.0
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	var card_index: int = get_card_index_from_entity(entity)
	if card_index <= 0:
		card_index = 1
	var layout = _get_mannequin_layout(card_index)
	var direction: int = -1 if sprite.flip_h else 1
	if moving:
		bounce_time = CardVisualController.tick_walk_bounce(sprite, foot_y, bounce_time, true, delta)
		var preview = _get_idle_preview(entity)
		preview.reset()
		entity.set("_idle_arm2_raise_blend", 0.0)
		entity.set("_idle_scan_blend", 0.0)
		entity.set("_idle_arm2_lowering", false)
		entity.set_meta("_idle_sun_shield_scan_active", false)
		if body_visual and body_visual.has_method("set_walk_state"):
			body_visual.call("set_walk_state", true, bounce_time, direction)
		if uses_procedural_mannequin(entity):
			_sync_mannequin_weapon_overlay_bounce(entity, sprite, layout, true, bounce_time, preview)
		else:
			entity.set("_card_bounce_time", bounce_time)
			entity.set("_card_bounce_moving", true)
			sync_weapon_overlay_flip(entity)
			entity.set("_card_bounce_moving", moving)
	else:
		bounce_time = 0.0
		sprite.position.y = roundf(foot_y)
		var preview = _get_idle_preview(entity)
		var weapon_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE
		if entity.has_method("get_equipped_weapon_type"):
			weapon_type = entity.get_equipped_weapon_type()
		elif entity.get("_equipped_item") != null:
			weapon_type = entity.get("_equipped_item") as ResourceData.ResourceType
		var lookaround := _idle_lookaround_enabled(entity, weapon_type, false)
		if lookaround:
			preview.set_variant(TunerIdlePreviewScript.VARIANT_ID)
			preview.set_sun_shield_scan_mode(true)
			preview.begin_sun_shield_raise_if_idle()
		else:
			preview.set_variant(TunerIdlePreviewScript.VARIANT_BASE)
			preview.set_sun_shield_scan_mode(false)
		preview.tick(delta)
		var body_amp: float = layout.display_to_local(TunerIdlePreviewScript.BODY_BOUNCE_DISPLAY_PX)
		var head_amp: float = layout.display_to_local(TunerIdlePreviewScript.HEAD_BOB_DISPLAY_PX)
		sprite.position.y = roundf(foot_y + preview.body_bounce_offset(body_amp))
		var look_right: bool = not sprite.flip_h
		if lookaround and preview.get_variant_id() == TunerIdlePreviewScript.VARIANT_ID:
			look_right = preview.head_look_right()
			if sprite.flip_h:
				look_right = not preview.head_look_right()
		var scan_blend := 0.0
		if lookaround:
			preview.tick_hand_shade_slide(delta, sprite.flip_h, look_right)
			scan_blend = preview.scan_blend()
		entity.set("_idle_arm2_raise_blend", preview.arm2_raise_blend() if lookaround else 0.0)
		entity.set("_idle_scan_blend", scan_blend)
		entity.set("_idle_arm2_lowering", preview.is_arm2_lowering() if lookaround else false)
		entity.set_meta("_idle_sun_shield_scan_active", lookaround and preview.is_sun_shield_scan_mode())
		if body_visual and body_visual.has_method("set_idle_state"):
			body_visual.call(
				"set_idle_state",
				preview.head_bob_offset(head_amp),
				preview.body_sway_rad(),
				look_right
			)
		if uses_procedural_mannequin(entity):
			_sync_mannequin_weapon_overlay_bounce(entity, sprite, layout, false, bounce_time, preview)
		else:
			entity.set("_card_bounce_time", bounce_time)
			entity.set("_card_bounce_moving", false)
			sync_weapon_overlay_flip(entity)
	if uses_procedural_mannequin(entity):
		_sync_procedural_arm_process(entity)
	entity.set("_card_bounce_time", bounce_time)
	entity.set("_card_bounce_moving", moving)


## In-game pawn: body+head layers, walk bounce, floating weapon (RimWorld-style side slot).
func _tick_crouch_mannequin(entity: Node, delta: float, moving: bool) -> void:
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var foot_y: float = float(entity.get("_card_foot_y")) if entity.get("_card_foot_y") != null else -PlaceholderCardRegistryScript.RUNTIME_MANNEQUIN_DISPLAY_HEIGHT * 0.5
	var bounce_time: float = float(entity.get("_card_bounce_time")) if entity.get("_card_bounce_time") != null else 0.0
	var direction: int = -1 if sprite.flip_h else 1
	if moving:
		bounce_time = CardVisualController.tick_walk_bounce(sprite, foot_y, bounce_time, true, delta * 0.55)
	else:
		bounce_time = 0.0
		sprite.position.y = roundf(foot_y)
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	if body_visual and body_visual.has_method("set_crouch_state"):
		body_visual.call("set_crouch_state", true, moving, bounce_time, direction)
	entity.set("_card_bounce_time", bounce_time)
	entity.set("_card_bounce_moving", moving)
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay and not bool(entity.get_meta("hunt_joined", false)):
		overlay.visible = false


func _tick_pawn_body_mannequin(entity: Node, sprite: Sprite2D, delta: float, moving: bool) -> void:
	var foot_y: float = float(entity.get("_card_foot_y")) if entity.get("_card_foot_y") != null else -PlaceholderCardRegistryScript.RUNTIME_MANNEQUIN_DISPLAY_HEIGHT * 0.5
	if entity.get_meta("hut_work_presence_active", false) and not moving:
		_tick_hut_work_idle_mannequin(entity, sprite, delta, foot_y)
		return
	var motion_mul: float = _hut_work_motion_mul(entity) if entity.get_meta("hut_work_presence_active", false) else 1.0
	var bounce_time: float = float(entity.get("_card_bounce_time")) if entity.get("_card_bounce_time") != null else 0.0
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	var direction: int = -1 if sprite.flip_h else 1
	if moving:
		var bounce_delta: float = delta * motion_mul if entity.get_meta("hut_work_presence_active", false) else delta
		bounce_time = CardVisualController.tick_walk_bounce(sprite, foot_y, bounce_time, true, bounce_delta)
		if body_visual and body_visual.has_method("set_walk_state"):
			body_visual.call("set_walk_state", true, bounce_time, direction, motion_mul)
	else:
		bounce_time = 0.0
		sprite.position.y = roundf(foot_y)
		if body_visual and body_visual.has_method("clear_motion_state"):
			body_visual.call("clear_motion_state")
	entity.set("_card_bounce_time", bounce_time)
	entity.set("_card_bounce_moving", moving)
	var ostate: int = WeaponOverlayCombat.get_overlay_state(entity)
	if ostate == WeaponOverlayCombat.OverlayState.STRIKING:
		return
	# Layered pawn: keep swing overlay anchored to registry in idle AND ready (Shift).
	if uses_layered_body_mannequin(entity):
		sync_weapon_overlay_flip(entity)
	elif ostate != WeaponOverlayCombat.OverlayState.READY:
		sync_weapon_overlay_flip(entity)


func _get_mannequin_layout(card_index: int):
	if not PROCEDURAL_MANNEQUIN_ENABLED_IN_GAME:
		return _runtime_layered_mannequin_layout(card_index)
	if _mannequin_layout_cache == null:
		_mannequin_layout_cache = TunerMannequinLayoutScript.from_registry(registry, card_index)
	return _mannequin_layout_cache


func _idle_lookaround_enabled(entity: Node, weapon_type: ResourceData.ResourceType, moving: bool) -> bool:
	if moving or entity == null:
		return false
	if WeaponOverlayCombat.get_overlay_state(entity) != WeaponOverlayCombat.OverlayState.IDLE:
		return false
	var combat: CombatComponent = entity.get_node_or_null("CombatComponent") as CombatComponent
	if combat != null and combat.state != CombatComponent.CombatState.IDLE:
		return false
	return (
		weapon_type == ResourceData.ResourceType.SPEAR
		or weapon_type == ResourceData.ResourceType.NONE
	)


func _get_idle_preview(entity: Node):
	var key: int = entity.get_instance_id()
	if not _idle_previews.has(key):
		var preview = TunerIdlePreviewScript.new()
		preview.set_playing(true)
		_idle_previews[key] = preview
		var exit_key := key
		entity.tree_exiting.connect(func() -> void:
			_idle_previews.erase(exit_key)
		)
	return _idle_previews[key]


func _sync_mannequin_head_draw(body_visual: Node) -> void:
	if body_visual and body_visual.has_method("sync_head_draw_transform"):
		body_visual.call("sync_head_draw_transform")


func _sync_mannequin_weapon_overlay_bounce(
	entity: Node,
	sprite: Sprite2D,
	layout,
	moving: bool,
	bounce_time: float,
	preview
) -> void:
	if entity == null or sprite == null:
		return
	var overlay: Sprite2D = sprite.get_node_or_null("WeaponOverlay") as Sprite2D
	if overlay == null or not overlay.visible:
		return
	if WeaponOverlayCombat.get_overlay_state(entity) == WeaponOverlayCombat.OverlayState.STRIKING:
		return
	var base_offset: Vector2 = overlay.get_meta("card_overlay_offset", Vector2.ZERO)
	var bounce_y: float = 0.0
	if moving:
		bounce_y = CardVisualController.weapon_overlay_walk_bounce_offset_y(bounce_time, true)
	elif preview != null:
		var weapon_amp: float = layout.display_to_local(TunerIdlePreviewScript.WEAPON_EXTRA_BOUNCE_DISPLAY_PX)
		bounce_y = preview.weapon_bounce_offset(weapon_amp)
	var weapon_type: ResourceData.ResourceType = ResourceData.ResourceType.NONE
	if entity.has_method("get_equipped_weapon_type"):
		weapon_type = entity.get_equipped_weapon_type()
	elif entity.get("_equipped_item") != null:
		weapon_type = entity.get("_equipped_item") as ResourceData.ResourceType
	var mirror_tex: bool = true
	if weapon_type != ResourceData.ResourceType.NONE:
		mirror_tex = WeaponOverlayCombat.uses_overlay_texture_mirror(registry, weapon_type)
	if moving and weapon_type == ResourceData.ResourceType.SPEAR and LimbPresetRegistry != null and uses_procedural_mannequin(entity):
		var spear_preset := LimbPresetRegistry.get_preset(weapon_type, "clansmen_1")
		if spear_preset != null:
			CardVisualController.sync_weapon_overlay_flip(
				sprite, overlay, base_offset, mirror_tex, bounce_y, Vector2.ZERO
			)
			_apply_spear_overlay_walk_sway(entity, sprite, overlay, spear_preset, bounce_time)
			return
	var swing_delta := Vector2.ZERO
	if moving and weapon_type == ResourceData.ResourceType.WOOD and LimbPresetRegistry != null:
		var club_preset := LimbPresetRegistry.get_preset(weapon_type, "clansmen_1")
		if club_preset != null and MannequinPoseRuntimeScript.uses_walk1_keyframe_walk(club_preset):
			var hand_g: Vector2
			if club_preset.uses_club_walk_off_arm_travel_swing():
				hand_g = LimbPresetCoordsScript.body_global_from_display(
					sprite, club_preset.resolve_club_carry_body_hand_px()
				)
			else:
				var shoulder_g := MannequinAnchorResolverScript.shoulder_global_from_display(
					sprite,
					_body_visual_for_sprite(sprite),
					club_preset.shoulder_offset_px
				)
				hand_g = MannequinPoseRuntimeScript.walk1_keyframe_hand_global(
					entity as Node2D, sprite, club_preset, shoulder_g, true, bounce_time
				)
			MannequinPoseRuntimeScript.align_overlay_grip_to_hand_global(
				sprite,
				overlay,
				club_preset.resolve_club_overlay_grip_px(
					WeaponLimbPreset.TunerAnimMode.IDLE
				),
				hand_g
			)
			CardVisualController.sync_weapon_overlay_flip(
				sprite, overlay, base_offset, mirror_tex, bounce_y, Vector2.ZERO
			)
			return
		if club_preset != null:
			swing_delta = CardVisualController.walk_weapon_overlay_sway_delta_display(
				sprite, base_offset, club_preset.shoulder_offset_px, bounce_time, true
			)
	CardVisualController.sync_weapon_overlay_flip(sprite, overlay, base_offset, mirror_tex, bounce_y, swing_delta)


func _body_visual_for_sprite(sprite: Sprite2D) -> Node:
	return MannequinPoseRuntimeScript.get_body_visual(sprite)


func _apply_body_build_scale(entity: Node) -> void:
	if entity == null:
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	if body_visual == null or not body_visual.has_method("apply_body_build_scale"):
		return
	var body_sc := Vector2.ONE
	var head_sc := Vector2.ONE
	var profile: Variant = entity.get("genetics_profile")
	if profile is Dictionary:
		var p: Dictionary = profile
		if p.has("body_scale") and p["body_scale"] is Vector2:
			body_sc = p["body_scale"]
		if p.has("head_scale") and p["head_scale"] is Vector2:
			head_sc = p["head_scale"]
	if str(entity.get("npc_type")) == "baby":
		head_sc = head_sc * BABY_HEAD_MUL
	body_visual.call("apply_body_build_scale", body_sc, head_sc)


func _apply_skin_modulate(entity: Node) -> void:
	if entity == null:
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var skin: Color = _resolve_skin_modulate(entity)
	var hair_color: Color = _resolve_hair_modulate(entity)
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	var head: Node = sprite.get_node_or_null("HeadPivot")
	if body_visual != null and head != null:
		sprite.modulate = Color.WHITE
		var body_sprite: Sprite2D = body_visual.get_node_or_null("BodySprite") as Sprite2D
		if body_sprite:
			body_sprite.modulate = skin
		var head_sprite: Sprite2D = head.get_node_or_null("HeadSprite") as Sprite2D
		if head_sprite:
			head_sprite.modulate = skin
		var hair_sprite: Sprite2D = head.get_node_or_null("HairFront") as Sprite2D
		if hair_sprite:
			hair_sprite.modulate = hair_color
		for eye_name in ["EyeLeft", "EyeRight"]:
			var eye_sprite: Sprite2D = head.get_node_or_null(eye_name) as Sprite2D
			if eye_sprite:
				eye_sprite.modulate = Color.WHITE
				eye_sprite.visible = true
		var nose_sprite: Sprite2D = head.get_node_or_null("Nose") as Sprite2D
		if nose_sprite:
			nose_sprite.modulate = ProceduralNose.tint_for_skin(skin)
			nose_sprite.visible = true
		var brow_sprite: Sprite2D = head.get_node_or_null("Brow") as Sprite2D
		if brow_sprite:
			brow_sprite.modulate = skin
			brow_sprite.visible = true
		_apply_hide_clan_color(entity)
		return
	sprite.modulate = skin


## Same clan shares one dye. Next clan gets the next earth color. No neon.
const HIDE3_CLOTHING_STYLE := 2
const HIDE_CLOTHING_DYE_SHADER := preload("res://assets/shaders/hide_clothing_dye.gdshader")
## hide3 teeth stay near-white; leather takes clan dye.
const HIDE3_TEETH_PRESERVE_MIN := 0.91

## One earth dye per clan. Everyone in that clan wears the same color. The player picks theirs when the clan is named.
const CLAN_HIDE_DYES: Array[Color] = [
	Color(0.92, 0.72, 0.48),
	Color(0.88, 0.58, 0.46),
	Color(0.74, 0.54, 0.42),
	Color(0.72, 0.80, 0.52),
	Color(0.60, 0.74, 0.52),
	Color(0.96, 0.86, 0.64),
	Color(0.88, 0.56, 0.48),
	Color(0.70, 0.76, 0.78),
	Color(0.68, 0.56, 0.46),
	Color(0.92, 0.82, 0.54),
]

var _chosen_dye_index: Dictionary = {}


func dye_option_count() -> int:
	return CLAN_HIDE_DYES.size()


func dye_option_color(index: int) -> Color:
	if CLAN_HIDE_DYES.is_empty():
		return Color.WHITE
	return CLAN_HIDE_DYES[clampi(index, 0, CLAN_HIDE_DYES.size() - 1)]


func choose_clan_dye(clan_name: String, index: int) -> void:
	var key := clan_name.strip_edges().to_lower()
	if key.is_empty():
		return
	_chosen_dye_index[key] = clampi(index, 0, CLAN_HIDE_DYES.size() - 1)


func hide_dye_for_clan(clan_name: String) -> Color:
	return _hide_dye_for_clan(clan_name)


func apply_hide_clan_color(entity: Node) -> void:
	_apply_hide_clan_color(entity)


func _apply_hide_clan_color(entity: Node) -> void:
	if entity == null or not is_instance_valid(entity):
		return
	var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
	if sprite == null:
		return
	var clothing: Sprite2D = sprite.get_node_or_null("BodyVisual/HideClothing") as Sprite2D
	if clothing == null:
		return
	var clan := _clan_name_of(entity)
	var body_visual: Node = sprite.get_node_or_null("BodyVisual")
	var allow_style_rng := entity != null and not entity.is_in_group("player")
	var style := _resolve_clothing_style(entity, allow_style_rng)
	if body_visual and body_visual.has_method("set_clothing_style"):
		body_visual.call("set_clothing_style", style)
	var dye := _hide_dye_for_clan(clan)
	_apply_clothing_dye_to_sprite(clothing, style, dye)


func _apply_clothing_dye_to_sprite(clothing: Sprite2D, style: int, dye: Color) -> void:
	if clothing == null or not is_instance_valid(clothing):
		return
	if style == HIDE3_CLOTHING_STYLE:
		var mat := clothing.material as ShaderMaterial
		if mat == null or mat.shader != HIDE_CLOTHING_DYE_SHADER:
			mat = ShaderMaterial.new()
			mat.shader = HIDE_CLOTHING_DYE_SHADER
			clothing.material = mat
		mat.set_shader_parameter("dye_color", dye)
		mat.set_shader_parameter("preserve_bright_min", HIDE3_TEETH_PRESERVE_MIN)
		clothing.modulate = Color.WHITE
	else:
		clothing.material = null
		clothing.modulate = dye


func _clan_name_of(entity: Node) -> String:
	if entity.has_method("get_clan_name"):
		return str(entity.get_clan_name()).strip_edges()
	var raw: Variant = entity.get("clan_name")
	if raw == null:
		return ""
	return str(raw).strip_edges()


func _hide_dye_for_clan(clan_name: String) -> Color:
	var key := clan_name.strip_edges().to_lower()
	if key.is_empty():
		return Color.WHITE
	var n := CLAN_HIDE_DYES.size()
	if n <= 0:
		return Color.WHITE
	if _chosen_dye_index.has(key):
		return dye_option_color(int(_chosen_dye_index[key]))
	var idx := absi(key.hash()) % n
	return CLAN_HIDE_DYES[idx]


const CLOTHING_STYLE_COUNT := 4


## Per-NPC garment (0–3); clan dye is separate via _hide_dye_for_clan.
func _resolve_clothing_style(entity: Node, allow_npc_rng: bool) -> int:
	var style: int = -1
	if entity != null and entity.has_meta("clothing_style"):
		style = int(entity.get_meta("clothing_style"))
	if style < 0 and entity != null and entity.get("clothing_style") != null:
		style = int(entity.get("clothing_style"))
	if style < 0 or style >= CLOTHING_STYLE_COUNT:
		style = -1
	if style < 0:
		if allow_npc_rng and entity != null and entity.has_method("npc_randi_range"):
			style = entity.npc_randi_range(0, CLOTHING_STYLE_COUNT - 1)
		else:
			var ws: int = 0
			if SimRng and SimRng.has_method("get_world_seed"):
				ws = int(SimRng.get_world_seed())
			var salt: int = 0
			if EntityRegistry:
				salt = int(EntityRegistry.get_id(entity))
			else:
				salt = int(hash(entity.get_instance_id())) if entity else 0
			salt = int(salt) ^ int(hash("clothing_style"))
			style = SimRng.make_scoped_rng(ws, salt).randi_range(0, CLOTHING_STYLE_COUNT - 1)
	if entity != null:
		entity.set("clothing_style", style)
		entity.set_meta("clothing_style", style)
	return style


func _resolve_hair_modulate(entity: Node) -> Color:
	var profile: Variant = entity.get("genetics_profile")
	if profile is Dictionary and (profile as Dictionary).has("hair_modulate"):
		return (profile as Dictionary)["hair_modulate"]
	var allow_rng := not (entity != null and entity.is_in_group("player"))
	return PartsRegistry.hair_tone_to_color(_resolve_hair_tone(entity, allow_rng))


func _resolve_skin_modulate(entity: Node) -> Color:
	var profile: Variant = entity.get("genetics_profile")
	if profile is Dictionary and (profile as Dictionary).has("skin_modulate"):
		return (profile as Dictionary)["skin_modulate"]
	var tone: Variant = entity.get("skin_tone")
	if tone != null and str(tone) != "":
		return _skin_tone_to_color(str(tone))
	if entity.has_method("_update_visual_tier"):
		entity._update_visual_tier()
		var sprite: Sprite2D = entity.get_node_or_null("Sprite") as Sprite2D
		if sprite:
			return sprite.modulate
	return _skin_tone_to_color("Medium")


func _skin_tone_to_color(tone: String) -> Color:
	var PhenotypeScript = load("res://scripts/genetics/phenotype.gd")
	match tone:
		"Dark":
			return PhenotypeScript.SKIN_DARK
		"Light":
			return PhenotypeScript.SKIN_LIGHT
		"Medium":
			return PhenotypeScript.SKIN_MID
		_:
			return PhenotypeScript.SKIN_MID
