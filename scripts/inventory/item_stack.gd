class_name ItemStack
extends RefCounted
## One item instance (or a stack of a stackable item) and where it sits in an Inventory.

var def: ItemDef
var count := 1
## Top-left cell while placed in an Inventory; (-1, -1) when loose.
var pos := Vector2i(-1, -1)
## Rotated 90 degrees: the footprint's width and height are swapped.
var rotated := false


func _init(p_def: ItemDef = null, p_count := 1) -> void:
	def = p_def
	count = p_count


func footprint(p_rotated: bool = rotated) -> Vector2i:
	var s := def.size
	return Vector2i(s.y, s.x) if p_rotated else s


func total_weight() -> float:
	return def.weight * count


func space_left() -> int:
	return def.stack_limit() - count
