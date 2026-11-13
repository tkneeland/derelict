class_name ItemStack
extends RefCounted
## One item instance (or a stack of a stackable item) and where it sits in an Inventory.

var def: ItemDef
var count := 1
## Top-left cell while placed in an Inventory; (-1, -1) when loose.
var pos := Vector2i(-1, -1)
## Rotated 90 degrees: the footprint's width and height are swapped.
var rotated := false
## Rounds left in the magazine of a gun item; -1 = full (never fired). Lets a stashed gun keep its count (#11).
var mag := -1
## Inventory currently holding this stack (null when loose). Held weakly to avoid a reference cycle.
var owner_inventory: Inventory:
	get:
		return _owner_ref.get_ref() if _owner_ref != null else null
	set(value):
		_owner_ref = weakref(value) if value != null else null
var _owner_ref: WeakRef


func _init(p_def: ItemDef = null, p_count := 1) -> void:
	def = p_def
	count = p_count


func footprint(p_rotated: bool = rotated) -> Vector2i:
	var s := def.size
	return Vector2i(s.y, s.x) if p_rotated else s


func total_weight() -> float:
	return def.weight * count


## False for a null or degenerate def or a count outside 1..max_stack.
func is_valid() -> bool:
	return def != null and def.is_valid() and count >= 1 and count <= def.stack_limit()


func space_left() -> int:
	return def.stack_limit() - count
