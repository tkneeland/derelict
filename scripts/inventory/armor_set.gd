class_name ArmorSet
extends RefCounted
## Worn armor (#14): four slots, head, chest, legs and boots, one piece each. Pure data, no UI.
## A worn piece is an ItemStack outside any Inventory. Soak, wear and perks live here; the Player reads them.

## Emitted after a piece is worn or taken off, and after a hit wears a piece.
signal changed

const SLOTS: Array[StringName] = [&"head", &"chest", &"legs", &"boots"]
## Total soak never goes above this fraction of incoming damage.
const SOAK_CAP := 0.6
## Chance that a rolled piece gets a perk.
const PERK_CHANCE := 0.5
## Perks that can roll, per slot. Only perks with a working hook are listed; the pending ones (night vision,
## no fall damage) are in docs/design.md.
const PERKS := {
	&"head": [&"headlamp", &"ears"],
	&"chest": [&"pockets"],
	&"legs": [&"carry", &"quiet"],
	&"boots": [&"spring", &"silent"],
}
## carry: weight capacity before the slowdown.
const CARRY_MULT := 1.2
## spring: jump velocity.
const SPRING_MULT := 1.1
## ears: audible range of world sounds.
const EARS_MULT := 1.5
## quiet: scales the crouch-walk footstep radius mobs hear (Player.footstep_radius).
const QUIET_MULT := 0.5
## pockets: extra raid bag rows.
const POCKET_ROWS := 1

## Picks which piece a hit wears. Tests seed it.
var rng := RandomNumberGenerator.new()
var _worn := {}


## The piece in `slot`, or null.
func piece(slot: StringName) -> ItemStack:
	return _worn.get(slot)


## Worn pieces in slot order.
func pieces() -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	for slot in SLOTS:
		if _worn.has(slot):
			out.append(_worn[slot])
	return out


## True if `stack` is armor for `slot` (its own slot when `slot` is empty).
static func fits(stack: ItemStack, slot: StringName = &"") -> bool:
	if stack == null or stack.def == null or not stack.def.is_armor():
		return false
	return slot == &"" or stack.def.armor_slot == slot


## Wears `stack` in its slot, replacing (and dropping) any piece there; take the old one off first to keep it.
## The stack leaves its inventory. False, with no change, for non-armor or the wrong slot.
func wear(stack: ItemStack, slot: StringName = &"") -> bool:
	if not fits(stack, slot):
		return false
	var src := stack.owner_inventory
	if src != null:
		src.remove(stack)
	_worn[stack.def.armor_slot] = stack
	changed.emit()
	return true


## Takes the piece off `slot` and returns it (null if empty).
func take_off(slot: StringName) -> ItemStack:
	var s: ItemStack = _worn.get(slot)
	if s != null:
		_worn.erase(slot)
		changed.emit()
	return s


## Takes everything off (death).
func clear() -> void:
	if _worn.is_empty():
		return
	_worn.clear()
	changed.emit()


## Fraction of incoming damage soaked: min(0.6, sum of armor / 100) over pieces with durability left.
func soak() -> float:
	var total := 0.0
	for s in pieces():
		if s.durability > 0.0:
			total += s.def.armor
	return minf(SOAK_CAP, total / 100.0)


## Applies a hit of `amount`: returns the damage that gets through, and wears one random piece (weighted by
## armor, among pieces with durability left) by half the absorbed amount.
func absorb(amount: float) -> float:
	var absorbed := amount * soak()
	if absorbed <= 0.0:
		return amount
	var live := pieces().filter(func(s: ItemStack) -> bool: return s.durability > 0.0 and s.def.armor > 0.0)
	var total := 0.0
	for s in live:
		total += s.def.armor
	var r := rng.randf() * total
	var hit: ItemStack = live[-1]
	for s in live:
		r -= s.def.armor
		if r < 0.0:
			hit = s
			break
	hit.durability = maxf(hit.durability - absorbed / 2.0, 0.0)
	changed.emit()
	return amount - absorbed


func total_weight() -> float:
	var w := 0.0
	for s in pieces():
		w += s.total_weight()
	return w


## True if a worn piece carries `perk`.
func has_perk(perk: StringName) -> bool:
	for s in pieces():
		if s.perk == perk:
			return true
	return false


## Rolls a perk for a piece of `slot`: none with chance 1 - PERK_CHANCE, else one from PERKS[slot].
static func roll_perk(slot: StringName, rng_: RandomNumberGenerator) -> StringName:
	var options: Array = PERKS.get(slot, [])
	if options.is_empty() or rng_.randf() >= PERK_CHANCE:
		return &""
	return options[rng_.randi_range(0, options.size() - 1)]
