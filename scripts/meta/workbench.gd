class_name Workbench
extends RefCounted
## Hub workbench, slice 1 (#126): turns salvage in the stash into ammo and meds. Pure data and rules, no UI. It runs in the
## meta/profile layer only (never inside a raid, never on a raid client), so what crafting consumes and yields is decided here.
## Inputs come from the stash only (not the loadout or pouch). Balance rule for every recipe, asserted in tests/test_workbench.gd:
## 0.6 x input value < output value <= input value (never creates credits, still beats "sell the inputs, buy the output").

## inputs: [item id, count] pairs; output: item id; count: units made. A recipe unlocks at its output's trader level.
const RECIPES: Array[Dictionary] = [
	{"inputs": [[&"scrap", 2]], "output": &"ammo", "count": 60},
	{"inputs": [[&"scrap", 2]], "output": &"bandage", "count": 1},
	{"inputs": [[&"bandage", 3], [&"scrap", 1]], "output": &"medkit", "count": 1},
	{"inputs": [[&"scrap", 3]], "output": &"frag", "count": 1},
	{"inputs": [[&"alien_alloy", 1]], "output": &"medkit", "count": 3},
]

const OK := &"ok"
const LOCKED := &"locked"
const MISSING := &"missing"
const FULL := &"full"


## Level a recipe unlocks at: its output's trader unlock level.
static func unlock_level(recipe: Dictionary) -> int:
	return Profile.unlock_level(recipe.output)


## Units of an item in the stash (all stacks).
static func have(profile: Profile, id: StringName) -> int:
	var n := 0
	for s in profile.stash.items():
		if s.def.id == id:
			n += s.count
	return n


## OK, or why the recipe can't be crafted right now: LOCKED (level), MISSING (inputs) or FULL (the result won't fit
## even after the inputs are taken out). Changes nothing.
static func status(profile: Profile, recipe: Dictionary) -> StringName:
	if profile.level() < unlock_level(recipe):
		return LOCKED
	for pair in recipe.inputs:
		if have(profile, pair[0]) < pair[1]:
			return MISSING
	var scratch := _copy(profile.stash) # dry run on a copy: the real stash and its signals stay untouched
	for pair in recipe.inputs:
		_take(scratch, pair[0], pair[1])
	for s in _output_stacks(recipe):
		if not scratch.auto_place(s):
			return FULL
	return OK


## Crafts a recipe: removes exactly its inputs from the stash, adds the output and saves the profile. Atomic: returns
## OK on success, otherwise the reason (see status) with the stash exactly as it was.
static func craft(profile: Profile, recipe: Dictionary) -> StringName:
	var st := status(profile, recipe)
	if st != OK:
		return st
	var undo: Array = []
	for pair in recipe.inputs:
		undo.append_array(_take(profile.stash, pair[0], pair[1]))
	for s in _output_stacks(recipe):
		if not profile.stash.auto_place(s): # not expected after the dry run; put the inputs back anyway
			_restore(profile.stash, undo)
			return FULL
	profile.save()
	return OK


## The output as stacks no bigger than the item's max_stack.
static func _output_stacks(recipe: Dictionary) -> Array[ItemStack]:
	var def := ItemRegistry.get_def(recipe.output)
	var out: Array[ItemStack] = []
	var left: int = recipe.count
	while left > 0:
		var n := mini(left, def.max_stack)
		out.append(ItemStack.new(def, n))
		left -= n
	return out


## Takes `n` units of an item out of `inv`. Returns undo records for _restore.
static func _take(inv: Inventory, id: StringName, n: int) -> Array:
	var undo: Array = []
	for s in inv.items():
		if n <= 0:
			break
		if s.def.id != id:
			continue
		var k := mini(s.count, n)
		undo.append({"stack": s, "take": k, "pos": s.pos, "rotated": s.rotated, "removed": k == s.count})
		n -= k
		if k == s.count:
			inv.remove(s)
		else:
			s.count -= k
	return undo


static func _restore(inv: Inventory, undo: Array) -> void:
	for u in undo:
		if u.removed:
			inv.place(u.stack, u.pos, u.rotated)
		else:
			u.stack.count += u.take


## A signal-free copy of a grid (same stacks at the same cells), for dry runs.
static func _copy(inv: Inventory) -> Inventory:
	var c := Inventory.new(inv.width, inv.height)
	for s in inv.items():
		var d := ItemStack.new(s.def, s.count)
		c.place(d, s.pos, s.rotated)
	return c
