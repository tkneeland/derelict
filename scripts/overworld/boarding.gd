class_name Boarding
extends RefCounted
## Boarding (#161): the rules that do not need a scene. A pirate docked with a stalled ship sends 2-4 boarders; a lost
## boarding costs half the hold (D7: a stack is one item).

const BOARDERS_MIN := 2
const BOARDERS_MAX := 4
const TIME := 300.0
const HOLD_LOSS_FRACTION := 0.5

## {"boarders": int, "seed": int}; empty = no boarding pending.
static var pending := {}


static func begin(boarders: int, seed_value: int) -> void:
	pending = {"boarders": boarders, "seed": seed_value}


static func active() -> bool:
	return not pending.is_empty()


static func finish() -> void:
	pending = {}


## 2..4 boarders, decided by the seed.
static func boarders_for(seed_value: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng.randi_range(BOARDERS_MIN, BOARDERS_MAX)


## D7: ceil(stacks * fraction) stacks are removed from `hold` at random and returned.
static func hold_loss(hold: Inventory, fraction: float, rng: RandomNumberGenerator) -> Array[ItemStack]:
	var lost: Array[ItemStack] = []
	var stacks := hold.items()
	var n := mini(stacks.size(), ceili(stacks.size() * fraction))
	for i in n:
		var pick := rng.randi_range(0, stacks.size() - 1)
		var s: ItemStack = stacks[pick]
		stacks.remove_at(pick)
		hold.remove(s)
		lost.append(s)
	return lost
