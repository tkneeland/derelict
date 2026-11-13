class_name ItemDef
extends Resource
## Static description of an item type. Shared by every stack of that item; never mutated in a raid.

@export var id: StringName
@export var name := ""
## Footprint in grid cells, unrotated (x = columns, y = rows). A rifle is Vector2i(1, 4).
@export var size := Vector2i.ONE
## Weight in kg of a single unit.
@export var weight := 0.0
## Units per stack. Stackable means max_stack > 1.
@export var max_stack := 1
## Meds: HP restored on a completed use (0 = not a med) and seconds the use takes.
@export var heal := 0.0
@export var use_time := 0.0
## Trader value in credits for one unit (> 0 for every item).
@export var value := 0
## Derived from max_stack; not stored.
var stackable: bool:
	get:
		return max_stack > 1


static func make(p_id: StringName, p_name: String, p_size: Vector2i, p_weight: float, p_max_stack := 1, p_value := 0) -> ItemDef:
	var d := ItemDef.new()
	d.id = p_id
	d.name = p_name
	d.size = p_size
	d.weight = p_weight
	d.max_stack = maxi(p_max_stack, 1)
	d.value = p_value
	return d


func stack_limit() -> int:
	return maxi(max_stack, 1)


## False for a footprint smaller than 1x1.
func is_valid() -> bool:
	return size.x >= 1 and size.y >= 1


## A med: using it for use_time seconds restores heal HP.
static func make_med(p_id: StringName, p_name: String, p_size: Vector2i, p_weight: float, p_heal: float, p_use_time: float, p_value := 0) -> ItemDef:
	var d := make(p_id, p_name, p_size, p_weight, 1, p_value)
	d.heal = p_heal
	d.use_time = p_use_time
	return d
