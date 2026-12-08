extends RefCounted
class_name ResourceData

enum ResourceType {
	NONE,
	WOOD,
	STONE,
	BERRIES,
	WHEAT,
	GRAIN,
	FIBER,
	MEAT,
	AXE,
	PICK,
	LANDCLAIM,
	LIVING_HUT,
	SUPPLY_HUT,
	SHRINE,
	DAIRY_FARM,
	FARM,
	OVEN,
	BREAD,
	WOOL,
	MILK,
	BLADE,
	OLDOWAN,
	CORDAGE,
	CAMPFIRE,
	HIDE,
	LEATHER,
	BONE,
	TRAVOIS,
	MUSHROOM,
	BUGS,
	NUTS,
	SPEAR,
	DRYING_RACK,
	COOKED_MEAT,
	LEATHER_SHEET,
	FIBER_SHEET,
	WOOL_SHEET
}

enum DietType { HERBIVORE, CARNIVORE, OMNIVORE }

static func get_diet_foods(diet: DietType) -> Array[ResourceType]:
	match diet:
		DietType.HERBIVORE:
			return [
				ResourceType.BERRIES,
				ResourceType.GRAIN,
				ResourceType.FIBER,
				ResourceType.MUSHROOM,
				ResourceType.NUTS,
			]
		DietType.CARNIVORE:
			return [ResourceType.MEAT]
		DietType.OMNIVORE:
			return [
				ResourceType.BERRIES,
				ResourceType.MEAT,
				ResourceType.COOKED_MEAT,
				ResourceType.BREAD,
				ResourceType.MILK,
				ResourceType.MUSHROOM,
				ResourceType.BUGS,
				ResourceType.NUTS,
			]
	return []


static func can_eat(diet: DietType, food_type: ResourceType) -> bool:
	return food_type in get_diet_foods(diet)


static func get_food_calories(type: ResourceType) -> int:
	if BalanceConfig and BalanceConfig.has_method("get_food_calories"):
		return BalanceConfig.get_food_calories(type)
	return 0


static func get_diet_label(diet: DietType) -> String:
	match diet:
		DietType.HERBIVORE:
			return "Herbivore"
		DietType.CARNIVORE:
			return "Carnivore"
		DietType.OMNIVORE:
			return "Omnivore"
	return "Unknown"

static func get_resource_name(type: ResourceType) -> String:
	match type:
		ResourceType.WOOD: return "Wood"
		ResourceType.STONE: return "Stone"
		ResourceType.BERRIES: return "Berries"
		ResourceType.WHEAT: return "Wheat"
		ResourceType.GRAIN: return "Grain"
		ResourceType.FIBER: return "Fiber"
		ResourceType.AXE: return "Axe"
		ResourceType.PICK: return "Pick"
		ResourceType.LANDCLAIM: return "Land Claim"
		ResourceType.LIVING_HUT: return "Living Hut"
		ResourceType.SUPPLY_HUT: return "Supply Hut"
		ResourceType.SHRINE: return "Shrine"
		ResourceType.DAIRY_FARM: return "Dairy Farm"
		ResourceType.FARM: return "Farm"
		ResourceType.OVEN: return "Oven"
		ResourceType.BREAD: return "Bread"
		ResourceType.WOOL: return "Wool"
		ResourceType.MILK: return "Milk"
		ResourceType.BLADE: return "Blade"
		ResourceType.MEAT: return "Meat"
		ResourceType.OLDOWAN: return "Oldowan"
		ResourceType.CORDAGE: return "Cordage"
		ResourceType.CAMPFIRE: return "Campfire"
		ResourceType.HIDE: return "Hide"
		ResourceType.LEATHER: return "Leather"
		ResourceType.BONE: return "Bone"
		ResourceType.DRYING_RACK: return "Drying Rack"
		ResourceType.COOKED_MEAT: return "Cooked Meat"
		ResourceType.TRAVOIS: return "Travois"
		ResourceType.MUSHROOM: return "Mushroom"
		ResourceType.BUGS: return "Bugs"
		ResourceType.NUTS: return "Nuts"
		ResourceType.SPEAR: return "Spear"
		ResourceType.LEATHER_SHEET: return "Leather Sheet"
		ResourceType.FIBER_SHEET: return "Fiber Sheet"
		ResourceType.WOOL_SHEET: return "Wool Sheet"
		_: return "Unknown"

static func get_resource_color(type: ResourceType) -> Color:
	match type:
		ResourceType.WOOD: return Color(0.4, 0.25, 0.15) # Brown
		ResourceType.STONE: return Color(0.5, 0.5, 0.5) # Gray
		ResourceType.BERRIES: return Color(0.2, 0.6, 0.2) # Green
		ResourceType.WHEAT: return Color(0.9, 0.8, 0.3) # Yellow
		ResourceType.GRAIN: return Color(0.95, 0.85, 0.4) # Light yellow/gold
		ResourceType.BREAD: return Color(0.8, 0.65, 0.4) # Golden brown for bread
		ResourceType.WOOL: return Color(0.95, 0.95, 0.9) # Off-white for wool
		ResourceType.MILK: return Color(1.0, 1.0, 0.98) # Milk white
		ResourceType.FIBER: return Color(0.7, 0.5, 0.3) # Tan/brown for fiber
		ResourceType.AXE: return Color(0.3, 0.2, 0.15) # Dark brown for axe
		ResourceType.PICK: return Color(0.4, 0.4, 0.4) # Gray for pick
		ResourceType.BLADE: return Color(0.6, 0.55, 0.5) # Stone gray for blade
		ResourceType.MEAT: return Color(0.8, 0.35, 0.25) # Red-brown for meat
		ResourceType.OLDOWAN: return Color(0.55, 0.5, 0.45) # Stone gray for oldowan
		ResourceType.CORDAGE: return Color(0.6, 0.45, 0.3) # Tan for cordage
		ResourceType.CAMPFIRE: return Color(0.9, 0.4, 0.1) # Orange for campfire
		ResourceType.HIDE: return Color(0.7, 0.55, 0.4) # Leather brown for hide
		ResourceType.LEATHER: return Color(0.55, 0.4, 0.28) # Dark leather brown
		ResourceType.BONE: return Color(0.95, 0.92, 0.85) # Off-white for bone
		ResourceType.DRYING_RACK: return Color(0.6, 0.45, 0.3)
		ResourceType.COOKED_MEAT: return Color(0.75, 0.3, 0.2) # Cooked red-brown
		ResourceType.TRAVOIS: return Color(0.5, 0.4, 0.3) # Brown for travois
		ResourceType.MUSHROOM: return Color(0.65, 0.35, 0.45)
		ResourceType.BUGS: return Color(0.45, 0.5, 0.35)
		ResourceType.NUTS: return Color(0.55, 0.4, 0.2)
		ResourceType.SPEAR: return Color(0.45, 0.35, 0.25)
		ResourceType.LEATHER_SHEET: return Color(0.55, 0.4, 0.28)
		ResourceType.FIBER_SHEET: return Color(0.75, 0.65, 0.45)
		ResourceType.WOOL_SHEET: return Color(0.92, 0.92, 0.88)
		_: return Color.WHITE

static func get_resource_icon_path(type: ResourceType) -> String:
	match type:
		ResourceType.WOOD: return "res://assets/sprites/wood.png"
		ResourceType.STONE: return "res://assets/sprites/stone.png"
		ResourceType.BERRIES: return "res://assets/sprites/berries.png"
		ResourceType.WHEAT: return "res://assets/sprites/wheat.png"
		ResourceType.GRAIN: return "res://assets/sprites/grain.png"
		ResourceType.FIBER: return "res://assets/sprites/fiber.png"
		ResourceType.AXE: return "res://assets/sprites/axe.png"
		ResourceType.PICK: return "res://assets/sprites/pick.png"
		ResourceType.BLADE: return "res://assets/sprites/blade.png"
		ResourceType.LANDCLAIM: return "res://assets/sprites/landclaim.png"
		ResourceType.LIVING_HUT: return "res://assets/buildings/living hut1.png"
		ResourceType.SUPPLY_HUT: return "res://assets/sprites/supply.png"
		ResourceType.SHRINE: return "res://assets/sprites/shrine.png"
		ResourceType.DAIRY_FARM: return "res://assets/sprites/dairy.png"
		ResourceType.FARM: return "res://assets/sprites/farm1.png"
		ResourceType.OVEN: return "res://assets/sprites/oven.png"
		ResourceType.BREAD: return "res://assets/sprites/bread.png"
		ResourceType.WOOL: return "res://assets/sprites/wool.png"
		ResourceType.MILK: return "res://assets/sprites/milk.png"
		ResourceType.MEAT: return "res://assets/sprites/meat.png"
		ResourceType.OLDOWAN: return "res://assets/sprites/oldowan.png"
		ResourceType.CORDAGE: return "res://assets/sprites/cordage.png"
		ResourceType.CAMPFIRE: return "res://assets/sprites/campfire.png"
		ResourceType.HIDE: return "res://assets/sprites/hide.png"
		ResourceType.LEATHER: return "res://assets/sprites/leather.png"
		ResourceType.BONE: return "res://assets/sprites/bone.png"
		ResourceType.DRYING_RACK: return "res://assets/sprites/drying_rack.png"
		ResourceType.COOKED_MEAT: return "res://assets/sprites/cooked_meat.png"
		ResourceType.TRAVOIS: return "res://assets/sprites/travois.png"
		ResourceType.MUSHROOM: return "res://assets/sprites/mushroom.png"
		ResourceType.BUGS: return "res://assets/sprites/bugs.png"
		ResourceType.NUTS: return "res://assets/sprites/nuts1.png"
		ResourceType.SPEAR: return "res://assets/placeholder_cards/spear.png"
		ResourceType.LEATHER_SHEET, ResourceType.FIBER_SHEET, ResourceType.WOOL_SHEET:
			return "res://assets/sprites/placeholder_sheet.png"
		_: return ""

static func is_equipment(type: ResourceType) -> bool:
	return type == ResourceType.AXE or type == ResourceType.PICK or type == ResourceType.WOOD or type == ResourceType.BLADE or type == ResourceType.OLDOWAN or type == ResourceType.TRAVOIS or type == ResourceType.SPEAR or type == ResourceType.STONE


static func is_throwable(type: ResourceType) -> bool:
	return type == ResourceType.STONE or type == ResourceType.SPEAR


static func is_ammo(type: ResourceType) -> bool:
	return is_throwable(type)


const THROWABLE_MAX_STACK := 10

static func get_resource_tier(_type: ResourceType) -> int:
	# All basic resources are tier 0 (grey border)
	match _type:
		ResourceType.AXE: return 1
		ResourceType.PICK: return 1
		ResourceType.LANDCLAIM: return 1
		ResourceType.LIVING_HUT: return 1
		ResourceType.SUPPLY_HUT: return 1
		ResourceType.SHRINE: return 1
		ResourceType.DAIRY_FARM: return 1
		ResourceType.FARM: return 1
		ResourceType.OVEN: return 1
		ResourceType.BREAD: return 1
		ResourceType.WOOL: return 1
		ResourceType.MILK: return 1
		ResourceType.BLADE: return 1
		ResourceType.MEAT: return 1
		ResourceType.OLDOWAN: return 1
		ResourceType.CORDAGE: return 1
		ResourceType.CAMPFIRE: return 1
		ResourceType.HIDE: return 0
		ResourceType.LEATHER: return 1
		ResourceType.BONE: return 0
		ResourceType.DRYING_RACK: return 1
		ResourceType.COOKED_MEAT: return 1
		ResourceType.TRAVOIS: return 1
		ResourceType.MUSHROOM: return 0
		ResourceType.BUGS: return 0
		ResourceType.NUTS: return 0
		ResourceType.SPEAR: return 1
		ResourceType.LEATHER_SHEET, ResourceType.FIBER_SHEET, ResourceType.WOOL_SHEET:
			return 1
		_: return 0

static func get_tier_border_color(tier: int) -> Color:
	match tier:
		0: return Color(0.6, 0.6, 0.6) # Grey
		1: return Color(0.9, 0.9, 0.9) # White
		2: return Color(0.6, 0.8, 1.0) # Light blue
		3: return Color(0.8, 0.6, 1.0) # Purple
		_: return Color(0.6, 0.6, 0.6)

static func get_resource_description(type: ResourceType) -> String:
	match type:
		ResourceType.AXE: return "Tool for wood. Basic weapon."
		ResourceType.LANDCLAIM: return "Place to start a clan."
		ResourceType.BERRIES: return "Consumable"
		ResourceType.WOOD: return "Resource. Equip in slot 1 to use as club."
		ResourceType.STONE: return "Resource"
		ResourceType.GRAIN: return "Consumable"
		ResourceType.FIBER: return "Resource"
		ResourceType.PICK: return "Tool for stone."
		ResourceType.WHEAT: return "Resource"
		ResourceType.LIVING_HUT: return "Provides +5 Baby Pool."
		ResourceType.SUPPLY_HUT: return "Provides extra storage."
		ResourceType.SHRINE: return "A place of worship."
		ResourceType.DAIRY_FARM: return "Fiber to milk. Requires goats and women."
		ResourceType.FARM: return "Fiber to wool. Requires sheep and women."
		ResourceType.OVEN: return "Produces bread from wood and grain. Requires 1 woman."
		ResourceType.BREAD: return "Best food in the game. Made from wood and grain."
		ResourceType.WOOL: return "From sheep at a farm or a pen. Used for cloth."
		ResourceType.MILK: return "From goats at a dairy or a pen. Used for cheese and butter."
		ResourceType.BLADE: return "Stone blade. Gather meat from corpses. Crafted by knapping stones."
		ResourceType.MEAT: return "Consumable from animals. Gather with blade from corpses."
		ResourceType.OLDOWAN: return "Crude hand axe. Gather wood, stone, meat, hide. Crafted from 2 stone."
		ResourceType.CORDAGE: return "Twisted fiber rope. Used for land claim. Crafted from 3 fiber."
		ResourceType.CAMPFIRE: return "Place to cook and upgrade to land claim. Crafted from 2 wood, 2 stone."
		ResourceType.HIDE: return "Animal hide from corpses. Used for land claim and leather."
		ResourceType.LEATHER: return "Processed hide from a drying rack. Used for crafts."
		ResourceType.BONE: return "Bone from corpses. Used for future crafts."
		ResourceType.DRYING_RACK: return "Dries hide into leather over time. No woman needed at the rack."
		ResourceType.COOKED_MEAT: return "Cooked meat. Better food than raw meat."
		ResourceType.TRAVOIS: return "Portable storage. 2 wood + 2 cordage. 2-handed."
		ResourceType.MUSHROOM: return "Foraged mushroom. Food."
		ResourceType.BUGS: return "Insects from tall grass. Food."
		ResourceType.NUTS: return "Tree nuts. Food."
		ResourceType.SPEAR: return "Melee spear (thrust). Longer reach than a club. Equip in slot 1. Crafted from 1 wood while you hold an Oldowan. The Oldowan stays. Spear throwing is not in the game yet."
		_: return ""

# Get nutrient value for food items (higher = better)
# NPCs prefer higher nutrient foods when maintaining inventory
# Nutrition values:
#   Berries = 5 points (least)
#   Grain = 7 points (medium)
#   Meat = 10 points (highest) - when implemented
# Note: FIBER is NOT a food item - it's a crafting resource
static func get_food_nutrient_value(type: ResourceType) -> int:
	return get_food_calories(type)

# Get hunger restoration amount for food items (as percentage of max hunger)
static func get_food_hunger_restore_percent(type: ResourceType) -> float:
	if BalanceConfig and BalanceConfig.has_method("get_food_hunger_restore_percent"):
		return BalanceConfig.get_food_hunger_restore_percent(type)
	var cal: int = get_food_calories(type)
	if cal <= 0:
		return 0.0
	return clampf((float(cal) / 2200.0) * 100.0, 0.0, 100.0)

# All edible food types (single source of truth for iteration)
const EDIBLE_FOOD_TYPES: Array[ResourceType] = [
	ResourceType.BERRIES,
	ResourceType.MEAT,
	ResourceType.COOKED_MEAT,
	ResourceType.BREAD,
	ResourceType.MILK,
	ResourceType.MUSHROOM,
	ResourceType.BUGS,
	ResourceType.NUTS
]

# Check if a resource type is edible food
static func is_food(type: ResourceType) -> bool:
	return type in EDIBLE_FOOD_TYPES
	# Note: GRAIN comes from harvesting WHEAT, but GRAIN is the food item stored in inventory
	# FIBER is NOT a consumable - it's a resource used for crafting


static func is_building_item(type: ResourceType) -> bool:
	match type:
		ResourceType.LANDCLAIM, ResourceType.LIVING_HUT, ResourceType.SUPPLY_HUT, \
		ResourceType.SHRINE, ResourceType.DAIRY_FARM, ResourceType.FARM, \
		ResourceType.OVEN, ResourceType.CAMPFIRE, ResourceType.DRYING_RACK:
			return true
		_:
			return false


static func is_tool_item(type: ResourceType) -> bool:
	match type:
		ResourceType.AXE, ResourceType.PICK, ResourceType.BLADE, \
		ResourceType.OLDOWAN, ResourceType.SPEAR, ResourceType.TRAVOIS:
			return true
		_:
			return false


## One-word inventory class for tight list rows (building stock).
static func get_item_class(type: ResourceType) -> String:
	if is_food(type):
		return "Food"
	if is_building_item(type):
		return "Building"
	if is_tool_item(type):
		return "Tool"
	if type == ResourceType.NONE:
		return ""
	return "Resource"
