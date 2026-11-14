class_name StackCursor
extends RefCounted
## Minecraft-style slot management (#179): the stack held on the cursor and the gestures that move it between cells.
## Pure data, no UI: the stash screen and the loot panel only translate mouse events into these calls, and every count
## change goes through ItemStack / Inventory methods, so a server can own the same gestures. Units are conserved: what
## leaves a grid is in `held` or in another grid, never created or lost.

## The stack on the cursor; loose (owned by no Inventory). Null when the hand is empty.
var held: ItemStack
## Where the held stack came from, so release() can put it back.
var origin: Inventory
var origin_pos := Vector2i(-1, -1)
var origin_rot := false


func is_holding() -> bool:
	return held != null


## Left click on `cell` of `inv`. Empty hand: pick up the whole stack. Holding: place it (swap with a different item,
## merge into the same item up to the stack limit).
func left(inv: Inventory, cell: Vector2i) -> bool:
	if inv == null:
		return false
	if held == null:
		return _pick(inv, cell, false)
	var t := inv.item_at(cell)
	if t != null and t.def == held.def and held.def.stackable:
		return _merge(inv, t, -1)
	return _place_or_swap(inv, cell)


## Right click. Empty hand: pick up half the stack (rounded up); a 1-item or non-stackable stack comes up whole.
## Holding a stack of two or more: put down one item (an empty cell, or the same item with room). Anything else
## behaves like a left click.
func right(inv: Inventory, cell: Vector2i) -> bool:
	if inv == null:
		return false
	if held == null:
		return _pick(inv, cell, true)
	if not held.def.stackable or held.count <= 1:
		return left(inv, cell)
	var t := inv.item_at(cell)
	if t != null and t.def == held.def:
		return _merge(inv, t, 1)
	if t == null and inv.footprint_in_bounds(held, cell, held.rotated) and inv.overlapping(held, cell, held.rotated).is_empty():
		var one := held.split(1)
		if not inv.place(one, cell, held.rotated):
			held.count += one.count # cannot happen after the checks above, but never lose the unit
			return false
		return true
	return _place_or_swap(inv, cell)


## Drag-painting with the held stack over `targets` (each {inv: Inventory, cell: Vector2i}, in drag order). Empty cells
## and same-item stacks with room take part; others are skipped. Left drag (one_each = false) spreads the stack evenly,
## the remainder stays held; right drag (one_each = true) drops one in each. Returns true if anything was placed.
func paint(targets: Array, one_each := false) -> bool:
	if held == null or not held.def.stackable:
		return false
	var slots: Array[Dictionary] = []
	for t in targets:
		var inv: Inventory = t.inv
		var cell: Vector2i = t.cell
		var occ := inv.item_at(cell)
		var slot := {}
		if occ != null:
			if occ.def == held.def and occ.space_left() > 0:
				slot = {"inv": inv, "stack": occ}
		elif inv.footprint_in_bounds(held, cell, held.rotated) and inv.overlapping(held, cell, held.rotated).is_empty():
			slot = {"inv": inv, "cell": cell}
		if slot.is_empty() or _has_slot(slots, slot):
			continue
		slots.append(slot)
	if slots.is_empty():
		return false
	var per := 1 if one_each else maxi(1, floori(held.count / float(slots.size())))
	var placed_any := false
	for slot in slots:
		if held.count <= 0:
			break
		var inv: Inventory = slot.inv
		if slot.has("stack"):
			if inv.merge_stacks(slot.stack, held, per) > 0:
				placed_any = true
		else:
			var give := mini(mini(per, held.count), held.def.stack_limit())
			var piece := held.split(give)
			if inv.place(piece, slot.cell, held.rotated):
				placed_any = true
			else:
				held.count += piece.count
	if held.count <= 0:
		held = null
	return placed_any


## Puts the held stack back: its origin cell if free, else a merge or the first fit in the origin, then in each of
## `fallbacks` in order. Returns true when the hand is empty afterwards.
func release(fallbacks: Array = []) -> bool:
	if held == null:
		return true
	var dests: Array = []
	if origin != null:
		dests.append(origin)
	for f in fallbacks:
		if f != null and not dests.has(f):
			dests.append(f)
	for d: Inventory in dests:
		if held.count <= 0:
			break
		if d == origin and origin_pos.x >= 0 and d.can_place(held, origin_pos, origin_rot):
			d.place(held, origin_pos, origin_rot)
			held = null
			return true
		if d.auto_place(held): # tops up same-item stacks first, then takes the rest in the first fit
			held = null
			return true
	if held.count <= 0:
		held = null
	return held == null


## release(), then the `drop` Callable (stack -> bool) for whatever still does not fit: the game's drop-to-world path.
## The hand is never emptied without the stack landing somewhere; false (and an error) only if even that fails.
func release_or_drop(fallbacks: Array, drop: Callable) -> bool:
	if release(fallbacks):
		return true
	if drop.is_valid() and drop.call(held):
		held = null
		return true
	push_error("StackCursor: could not place or drop the held stack %s x%d" % [held.def.id, held.count])
	return false


func _has_slot(slots: Array[Dictionary], slot: Dictionary) -> bool:
	for o in slots:
		if o.inv != slot.inv:
			continue
		if slot.has("stack") and o.get("stack") == slot.stack:
			return true
		if slot.has("cell") and o.get("cell") == slot.cell:
			return true
	return false


func _pick(inv: Inventory, cell: Vector2i, half: bool) -> bool:
	var s := inv.item_at(cell)
	if s == null:
		return false
	var pos := s.pos
	var rot := s.rotated
	if half and s.def.stackable and s.count > 1:
		held = inv.split_stack(s, ceili(s.count / 2.0))
	elif inv.remove(s):
		held = s
	if held == null:
		return false
	origin = inv # only once the pick worked, so a failed pick never redirects a later release
	origin_pos = pos
	origin_rot = rot
	return true


## Merge up to `limit` units (all when < 0) of the held stack into `target`.
func _merge(inv: Inventory, target: ItemStack, limit: int) -> bool:
	var n := inv.merge_stacks(target, held, limit)
	if held.count <= 0:
		held = null
	return n > 0


## Place the whole held stack with its top-left on `cell`; one stack in the way is swapped into the hand.
func _place_or_swap(inv: Inventory, cell: Vector2i) -> bool:
	if not inv.footprint_in_bounds(held, cell, held.rotated):
		return false
	var over := inv.overlapping(held, cell, held.rotated)
	if over.is_empty():
		if not inv.place(held, cell, held.rotated):
			return false
		held = null
		return true
	if over.size() > 1:
		return false
	var t := over[0]
	var t_pos := t.pos
	var t_rot := t.rotated
	inv.remove(t)
	if not inv.place(held, cell, held.rotated):
		inv.place(t, t_pos, t_rot)
		return false
	held = t
	origin = inv
	origin_pos = t_pos
	origin_rot = t_rot
	return true
