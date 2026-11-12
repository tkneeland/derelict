class_name ItemDef
extends Resource
## Static description of an item type. Shared by every stack of that item; never mutated in a raid.

@export var id: StringName
@export var name := ""
## Footprint in grid cells, unrotated (x = columns, y = rows). A rifle is Vector2i(1, 4).
@export var size := Vector2i.ONE
## Weight in kg of a single unit.
@export var weight := 0.0
@export var stackable := false
## Units per stack when stackable (ignored otherwise).
@export var max_stack := 1


static func make(p_id: StringName, p_name: String, p_size: Vector2i, p_weight: float, p_max_stack := 1) -> ItemDef:
	var d := ItemDef.new()
	d.id = p_id
	d.name = p_name
	d.size = p_size
	d.weight = p_weight
	d.stackable = p_max_stack > 1
	d.max_stack = maxi(p_max_stack, 1)
	return d


func stack_limit() -> int:
	return max_stack if stackable else 1
