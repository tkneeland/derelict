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
## Armor (#14) and guns (#99): current / maximum durability (0 for items that do not wear), and the armor perk
## rolled for the piece (&"" = none). Saved with the profile.
var perk: StringName = &""
var durability := 0.0
var max_durability := 0.0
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
	if p_def != null and p_def.has_durability():
		max_durability = p_def.max_durability
		durability = max_durability


## Spread grows once durability is under 30% of max: x1 at 30%, rising linearly to x1.5 at 0.
const WORN_FRACTION := 0.3
const WORN_SPREAD_MAX := 1.5


func spread_mult() -> float:
	if max_durability <= 0.0 or durability >= max_durability * WORN_FRACTION:
		return 1.0
	return 1.0 + (WORN_SPREAD_MAX - 1.0) * (1.0 - durability / (max_durability * WORN_FRACTION))


## A gun at 0 durability will not fire until repaired.
func jammed() -> bool:
	return max_durability > 0.0 and durability <= 0.0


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
