extends Area2D
class_name GroundItem

# Ground items (stone, wood, mushrooms) — walk up, Space + timer, then pickup (like loose wood/stone piles)
# Players and NPCs must gather them with a timer before picking them up

const CollectionProgressScript = preload("res://scripts/collection_progress.gd")

@export var item_type: ResourceData.ResourceType = ResourceData.ResourceType.STONE
@export var collection_time: float = 1.0  # Time to gather

# For compatibility with resource system - NPCs look for resource_type
var resource_type: ResourceData.ResourceType:
	get:
		return item_type
	set(value):
		item_type = value

@onready var sprite: Sprite2D = $"Sprite"
var collision: CollisionShape2D = null  # Will be created in _setup_collision()

var is_picked_up: bool = false
var is_collecting: bool = false
var collection_progress: Node2D = null
var nearby_player: Node2D = null
var gathering_player: Node2D = null
var collection_start_position: Vector2 = Vector2.ZERO
const MOVE_CANCEL_THRESHOLD: float = 20.0
var last_gather_press_time := 0.0
const GATHER_COOLDOWN := 0.2  # Small cooldown to prevent double-presses
var _sim_monitoring_enabled: bool = false  # Player pickup uses ResourceIndex spatial queries.

func _ready() -> void:
	add_to_group("ground_items")
	add_to_group("resources")  # Also add to resources group so NPCs can find them
	if ResourceIndex:
		ResourceIndex.register(self)
	_setup_visuals()
	_setup_collision()
	_setup_collection_progress()
	
	monitoring = false
	monitorable = false
	
	# Manual z_index by sprite foot (draw_order.md)
	if sprite:
		sprite.z_as_relative = false
		YSortUtils.update_draw_order(sprite, self)
	set_process(false)


func apply_sim_monitoring(enabled: bool) -> void:
	if _sim_monitoring_enabled == enabled:
		return
	_sim_monitoring_enabled = enabled
	monitoring = false
	if not enabled:
		if nearby_player != null:
			nearby_player = null
			var main := get_tree().get_first_node_in_group("main")
			if main and main.get("active_collection_resource") == self:
				main.active_collection_resource = null
			if is_collecting:
				_stop_collection(true)
		_sync_interaction_process()


func get_gather_radius() -> float:
	return 40.0


func is_player_in_gather_range(player_pos: Vector2) -> bool:
	return global_position.distance_to(player_pos) <= get_gather_radius()


func set_player_proximity(player: Node2D) -> void:
	if is_picked_up or player == null:
		return
	nearby_player = player
	_sync_interaction_process()


func clear_player_proximity() -> void:
	if is_collecting:
		return
	if nearby_player != null:
		nearby_player = null
		_sync_interaction_process()


func player_left_gather_range() -> void:
	var main := get_tree().get_first_node_in_group("main")
	if main and main.get("active_collection_resource") == self:
		main.active_collection_resource = null
	if is_collecting:
		_stop_collection(true)
	else:
		clear_player_proximity()


func _sync_interaction_process() -> void:
	set_process(nearby_player != null or is_collecting)


func _update_active_collection_target(main: Node, player: Node2D) -> void:
	if main == null or player == null:
		return
	var ar: Variant = main.get("active_collection_resource")
	if ar != null and not is_instance_valid(ar):
		main.active_collection_resource = null
	var player_pos := player.global_position
	var this_distance := player_pos.distance_to(global_position)
	if main.active_collection_resource == null:
		main.active_collection_resource = self
	elif main.active_collection_resource != self:
		var other: Variant = main.active_collection_resource
		if other == null or not is_instance_valid(other):
			main.active_collection_resource = self
		else:
			var other_distance := player_pos.distance_to((other as Node2D).global_position)
			if this_distance < other_distance:
				main.active_collection_resource = self

func _setup_visuals() -> void:
	# Ensure sprite exists
	if not sprite:
		sprite = get_node_or_null("Sprite")
		if not sprite:
			sprite = Sprite2D.new()
			sprite.name = "Sprite"
			add_child(sprite)
	
	var sprite_path := ""
	match item_type:
		ResourceData.ResourceType.STONE:
			sprite_path = "res://assets/sprites/stone.png"
		ResourceData.ResourceType.WOOD:
			sprite_path = "res://assets/sprites/wood.png"
		ResourceData.ResourceType.MUSHROOM:
			var mush_paths: Array[String] = [
				"res://assets/sprites/mushroom.png",
				"res://assets/sprites/mushroom2.png"
			]
			sprite_path = mush_paths[randi() % mush_paths.size()]
		ResourceData.ResourceType.SPEAR:
			sprite_path = ResourceData.get_resource_icon_path(item_type)
		_:
			return  # Not a valid ground item type
	
	if sprite_path != "":
		var loaded_texture: Resource = load(sprite_path)
		if loaded_texture is Texture2D:
			var tex: Texture2D = loaded_texture as Texture2D
			sprite.texture = tex
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.centered = true
			var wps: float = YSortUtils.get_world_prop_scale() if YSortUtils else 1.15
			var base_scale: float = (2.0 / 3.0 if item_type == ResourceData.ResourceType.MUSHROOM else 1.0) * wps
			sprite.scale = Vector2(base_scale, base_scale)
			sprite.position = YSortUtils.get_grass_sprite_position_for_texture(tex, base_scale)
			# spear.png is the hand picture, 471×835. Stone and wood are 32. The same scale draws a huge spear.
			if item_type == ResourceData.ResourceType.SPEAR:
				var flight: Vector2 = get_meta("thrown_visual_scale", Vector2.ZERO) as Vector2
				if flight.length_squared() <= 0.0001:
					flight = Vector2(0.12, 0.12)
				var parent_scale: Vector2 = global_scale.abs()
				if parent_scale.x > 0.001 and parent_scale.y > 0.001:
					sprite.scale = Vector2(flight.x / parent_scale.x, flight.y / parent_scale.y)
				else:
					sprite.scale = flight
				sprite.rotation = float(get_meta("thrown_visual_rotation", 0.0))
				sprite.position = Vector2.ZERO
			sprite.visible = true

func _setup_collision() -> void:
	# Check if collision already exists
	var existing_collision := get_node_or_null("CollisionShape2D")
	if existing_collision:
		collision = existing_collision
		return
	
	collision = CollisionShape2D.new()
	collision.name = "CollisionShape2D"
	var shape := CircleShape2D.new()
	shape.radius = 32.0  # Interaction range
	collision.shape = shape
	add_child(collision)

func _setup_collection_progress() -> void:
	var progress_node := Node2D.new()
	progress_node.set_script(CollectionProgressScript)
	collection_progress = progress_node
	
	if collection_progress:
		collection_progress.set("collection_time", collection_time)
		# Position above the item
		var offset_y: float = -40.0
		if sprite and sprite.texture:
			offset_y = -sprite.texture.get_height() / 2.0 - 40.0
		collection_progress.position = Vector2(0, offset_y)
		collection_progress.z_as_relative = false
		add_child(collection_progress)
		collection_progress.visible = false

func _exit_tree() -> void:
	var main_node := get_tree().get_first_node_in_group("main")
	if main_node and main_node.get("active_collection_resource") == self:
		main_node.active_collection_resource = null
	if ResourceIndex:
		ResourceIndex.unregister(self)

func _on_body_entered(body: Node2D) -> void:
	if is_picked_up:
		return
	if body.is_in_group("player"):
		nearby_player = body
		var main := get_tree().get_first_node_in_group("main")
		_update_active_collection_target(main, body)
		_sync_interaction_process()

func _on_body_exited(body: Node2D) -> void:
	if body == nearby_player:
		nearby_player = null
		var main := get_tree().get_first_node_in_group("main")
		if main and main.active_collection_resource == self:
			main.active_collection_resource = null
		_stop_collection(true)
		_sync_interaction_process()

func _process(_delta: float) -> void:
	if is_picked_up:
		return
	var main: Node = get_tree().get_first_node_in_group("main")
	var range_player: Node2D = nearby_player
	if range_player == null and main and main.get("player") != null:
		range_player = main.get("player") as Node2D
	if range_player and not is_player_in_gather_range(range_player.global_position):
		player_left_gather_range()
		return
	if is_collecting and gathering_player:
		var moved := gathering_player.global_position.distance_to(collection_start_position)
		if moved > MOVE_CANCEL_THRESHOLD:
			var main_move: Node = get_tree().get_first_node_in_group("main")
			if main_move and main_move.has_method("show_gather_feedback"):
				main_move.show_gather_feedback("Stand still to finish gathering.")
			_stop_collection(true)
	elif is_collecting:
		_stop_collection(true)


func try_player_gather_press(main: Node) -> void:
	var player_node: Node2D = main.get("player") as Node2D if main and main.get("player") != null else null
	if is_picked_up or player_node == null:
		return
	if not is_player_in_gather_range(player_node.global_position):
		return
	nearby_player = player_node
	if main == null or main.get("active_collection_resource") != self:
		return
	if Input.is_action_pressed("weapon_ready"):
		if main.has_method("show_gather_feedback"):
			main.show_gather_feedback("Release Shift before gathering.")
		return
	var current_time := Time.get_ticks_msec() / 1000.0
	if current_time - last_gather_press_time < GATHER_COOLDOWN:
		return
	last_gather_press_time = current_time
	_collect_one_item()

func _collect_one_item() -> void:
	# This should already be the active resource, but double-check
	var main := get_tree().get_first_node_in_group("main")
	if main and main.active_collection_resource != self:
		if main.has_method("show_gather_feedback"):
			main.show_gather_feedback("Gather from the nearest pile (one at a time).")
		print("Not the active resource, cannot collect")
		return  # Not the active resource, don't collect
	
	# Start collection progress visual — use the same texture as the world sprite when set (mushroom1 vs mushroom2, etc.)
	gathering_player = nearby_player
	if gathering_player:
		collection_start_position = gathering_player.global_position
		gathering_player.set("is_gathering", true)
	if collection_progress:
		var icon: Texture2D = null
		if sprite and sprite.texture:
			icon = sprite.texture
		else:
			var icon_path: String = ResourceData.get_resource_icon_path(item_type)
			if icon_path != "":
				icon = load(icon_path) as Texture2D
		collection_progress.start_collection(icon, collection_time)
		if YSortUtils:
			YSortUtils.update_world_timer_draw_order(collection_progress)
	
	is_collecting = true
	_sync_interaction_process()
	var timer := get_tree().create_timer(collection_time)
	timer.timeout.connect(func(): _finish_collection())

func _finish_collection() -> void:
	if not is_collecting:
		return
	var main := get_tree().get_first_node_in_group("main")
	# Moved before pickup completes — cancel
	if gathering_player != null and is_instance_valid(gathering_player):
		var moved := gathering_player.global_position.distance_to(collection_start_position)
		if moved > MOVE_CANCEL_THRESHOLD:
			if main and main.has_method("show_gather_feedback"):
				main.show_gather_feedback("Stand still to finish gathering.")
			is_collecting = false
			if collection_progress:
				collection_progress.stop_collection(true)
			_clear_gathering_player()
			return
	# Collection complete, give item to player
	if not main:
		_clear_gathering_player()
		return
	
	# Give exactly 1 item
	if main and main.has_method("add_to_inventory"):
		main.add_to_inventory(item_type, 1)
	
	# Stop collection visual
	is_collecting = false
	if collection_progress:
		collection_progress.stop_collection(false)
	_clear_gathering_player()
	
	# Make sprite disappear and remove from world
	is_picked_up = true
	sprite.visible = false
	if main.active_collection_resource == self:
		main.active_collection_resource = null
	_note_pool_pickup()
	queue_free()
	print("Player gathered %s" % ResourceData.get_resource_name(item_type))

func _clear_gathering_player() -> void:
	if gathering_player != null and is_instance_valid(gathering_player):
		gathering_player.set("is_gathering", false)
	gathering_player = null

func _stop_collection(cancelled: bool = true) -> void:
	is_collecting = false
	if collection_progress:
		collection_progress.stop_collection(cancelled)
	_clear_gathering_player()
	_sync_interaction_process()

# NPC interaction methods
func is_harvestable() -> bool:
	return (
		item_type == ResourceData.ResourceType.STONE
		or item_type == ResourceData.ResourceType.WOOD
		or item_type == ResourceData.ResourceType.MUSHROOM
	)

func harvest() -> int:
	# NPCs harvest ground items, returns yield amount
	# Note: The NPC gather_state handles the timer and progress display
	# This method is called AFTER the timer completes, so we just remove the item
	if is_collecting and gathering_player != null:
		return 0
	# Make sprite disappear and remove from world
	is_picked_up = true
	sprite.visible = false
	_note_pool_pickup()
	queue_free()
	return 1  # Ground items give 1 item


func _note_pool_pickup() -> void:
	if has_meta(&"stable_id") and MutationStore:
		MutationStore.deplete_stable_id(str(get_meta(&"stable_id")))
	if MutationStore == null or not MutationStore.has_method("note_visible_harvest"):
		return
	var pool_key := "stone"
	match item_type:
		ResourceData.ResourceType.WOOD:
			pool_key = "wood"
		ResourceData.ResourceType.BERRIES:
			pool_key = "berries"
		ResourceData.ResourceType.WHEAT:
			pool_key = "grain"
		ResourceData.ResourceType.FIBER:
			pool_key = "fiber"
	MutationStore.note_visible_harvest(self, pool_key)
