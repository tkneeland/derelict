class_name LootTable
extends RefCounted
## Weighted loot tables (#5). Simulation only: a container's contents are rolled here from a seeded RNG,
## never by the UI. The seed comes from the level's loot seed plus the container's index, so the same
## level seed always gives the same crates.

## Crate rolls: {id, weight, min, max} (min/max = stack count).
const CRATE := [
	{"id": &"ammo", "weight": 40, "min": 10, "max": 40},
	{"id": &"medkit", "weight": 20, "min": 1, "max": 1},
	{"id": &"bandage", "weight": 12, "min": 1, "max": 1},
	{"id": &"scrap", "weight": 20, "min": 1, "max": 1},
	{"id": &"alien_alloy", "weight": 8, "min": 1, "max": 1},
	{"id": &"frag", "weight": 6, "min": 1, "max": 1},
	{"id": &"pistol", "weight": 5, "min": 1, "max": 1},
	{"id": &"smg", "weight": 4, "min": 1, "max": 1},
	{"id": &"rifle", "weight": 3, "min": 1, "max": 1},
]
const CRATE_ROLLS_MIN := 2
const CRATE_ROLLS_MAX := 4

## A mob body: one gun from this table, plus ammo.
const MOB_GUN := [
	{"id": &"pistol", "weight": 50, "min": 1, "max": 1},
	{"id": &"smg", "weight": 35, "min": 1, "max": 1},
	{"id": &"rifle", "weight": 15, "min": 1, "max": 1},
]
const MOB_AMMO_MIN := 15
const MOB_AMMO_MAX := 45

## A crawler's body (#43): creature loot, never a gun. 1-2 rolls.
const CRAWLER := [
	{"id": &"scrap", "weight": 70, "min": 1, "max": 1},
	{"id": &"alien_alloy", "weight": 30, "min": 1, "max": 1},
]
const CRAWLER_ROLLS_MIN := 1
const CRAWLER_ROLLS_MAX := 2


## Seed for the container at `index` in a level whose loot seed is `level_seed`.
static func seed_for(level_seed: int, index: int) -> int:
	return hash([level_seed, index])


## Fills `inv` with 2-4 weighted crate rolls. Rolls that do not fit are dropped.
static func fill_crate(inv: Inventory, seed: int) -> void:
	var rng := _rng(seed)
	for i in rng.randi_range(CRATE_ROLLS_MIN, CRATE_ROLLS_MAX):
		inv.auto_place(_stack(rng, _pick(rng, CRATE)))


## Fills `inv` with one gun from MOB_GUN and a stack of ammo.
static func fill_mob(inv: Inventory, seed: int) -> void:
	var rng := _rng(seed)
	inv.auto_place(_stack(rng, _pick(rng, MOB_GUN)))
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), rng.randi_range(MOB_AMMO_MIN, MOB_AMMO_MAX)))


## Fills `inv` with 1-2 rolls from CRAWLER (scrap or alien alloy).
static func fill_crawler(inv: Inventory, seed: int) -> void:
	var rng := _rng(seed)
	for i in rng.randi_range(CRAWLER_ROLLS_MIN, CRAWLER_ROLLS_MAX):
		inv.auto_place(_stack(rng, _pick(rng, CRAWLER)))


static func _rng(seed: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	return rng


static func _pick(rng: RandomNumberGenerator, table: Array) -> Dictionary:
	var total := 0
	for e in table:
		total += int(e.weight)
	var r := rng.randi_range(1, total)
	for e in table:
		r -= int(e.weight)
		if r <= 0:
			return e
	return table[-1]


static func _stack(rng: RandomNumberGenerator, entry: Dictionary) -> ItemStack:
	return ItemStack.new(ItemRegistry.get_def(entry.id), rng.randi_range(int(entry.min), int(entry.max)))
