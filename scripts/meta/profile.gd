class_name Profile
extends RefCounted
## Persistent player profile: stash, loadout and secure pouch (docs/design.md, Risk and progression).
## All three are Inventory grids. Saved as versioned JSON. Pure data, no UI.

const VERSION := 2
## Credits a new or migrated (v1) profile starts with.
const STARTING_CREDITS := 500
## Percent of an item's value the trader pays when you sell it.
const SELL_PERCENT := 60
## Trader stock, fixed, sold at full value. Ammo comes as one stack of its max_stack (60 rounds); the rest singly.
const TRADER_STOCK: Array[StringName] = [&"pistol", &"smg", &"rifle", &"ammo", &"bandage", &"medkit", &"frag"]
## XP and levels (#53). Level N needs 100 * N XP to reach level N + 1; the cap is level 10 (XP stops there).
## Levels unlock trader stock only, never raw HP or damage (docs/design.md, Risk and progression).
const XP_PER_LEVEL := 100
const MAX_LEVEL := 10
## XP for extracting, plus 10% of the extracted bag's value (credits, rounded down).
const EXTRACT_XP := 50
const EXTRACT_LOOT_PERCENT := 10
## Level at which each trader item unlocks (missing = level 1).
const UNLOCK_LEVEL := {&"pistol": 1, &"ammo": 1, &"bandage": 1, &"smg": 2, &"frag": 2, &"medkit": 3, &"rifle": 4}
const STASH_SIZE := Vector2i(10, 8)
const LOADOUT_SIZE := Vector2i(10, 6) # same as the raid inventory Main creates for the player
const POUCH_SIZE := Vector2i(2, 2)
const GUN_IDS: Array[StringName] = [&"pistol", &"rifle", &"smg"]
const FREE_AMMO := 24

## Where the profile is saved. Tests redirect this so they never touch the real file.
static var save_path := "user://profile.json"
## Profile in use this session (set when the stash screen or a raid end loads it).
static var current: Profile

var stash := Inventory.new(STASH_SIZE.x, STASH_SIZE.y)
var loadout := Inventory.new(LOADOUT_SIZE.x, LOADOUT_SIZE.y)
var pouch := Inventory.secure_pouch(POUCH_SIZE.x, POUCH_SIZE.y)
## True when the last begin_raid() issued the free kit.
## Trader currency, saved with the profile.
var credits := STARTING_CREDITS
var free_kit_issued := false
## Account XP, saved with the profile (missing in older saves = 0). Capped at the level-10 threshold.
var xp := 0
## True from the moment a raid scene starts until its result is saved. Still set at boot = the raid was quit.
var raid_in_progress := false


static func get_current() -> Profile:
	if current == null:
		current = load_profile()
	return current


## Loads the saved profile; a missing, corrupt or wrong-version file gives a fresh one.
static func load_profile() -> Profile:
	var p := Profile.new()
	if not FileAccess.file_exists(save_path):
		return p
	var f := FileAccess.open(save_path, FileAccess.READ)
	if f == null:
		return p
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY or int(data.get("version", -1)) not in [1, VERSION]:
		return p
	var loaded := Profile.new()
	if not (_read_grid(loaded.stash, data.get("stash")) and _read_grid(loaded.loadout, data.get("loadout")) \
			and _read_grid(loaded.pouch, data.get("pouch"))):
		return p
	# v1 files have no credits: migrate with the starting balance. v2 stores them.
	loaded.credits = STARTING_CREDITS if int(data["version"]) == 1 else int(data.get("credits", STARTING_CREDITS))
	loaded.xp = clampi(int(data.get("xp", 0)), 0, xp_for_level(MAX_LEVEL)) # missing in older v2 and v1 files = 0
	loaded.raid_in_progress = bool(data.get("raid_in_progress", false)) # missing in older v1 files = false
	return loaded


func save() -> bool:
	var data := {
		"version": VERSION,
		"stash": _write_grid(stash),
		"loadout": _write_grid(loadout),
		"pouch": _write_grid(pouch),
		"credits": credits,
		"xp": xp,
		"raid_in_progress": raid_in_progress,
	}
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data))
	f.close()
	return true


## Total XP needed to reach a level (level 1 = 0): 100 * (1 + 2 + ... + (level - 1)).
static func xp_for_level(level: int) -> int:
	var n := clampi(level, 1, MAX_LEVEL) - 1
	return XP_PER_LEVEL * n * (n + 1) / 2


## Level for a total XP, 1..MAX_LEVEL.
static func level_for_xp(total_xp: int) -> int:
	var l := 1
	while l < MAX_LEVEL and total_xp >= xp_for_level(l + 1):
		l += 1
	return l


## Total trader-item value of a bag (credits, value * count).
static func bag_value(inv: Inventory) -> int:
	var v := 0
	if inv == null:
		return 0 # a raid with no inventory attached (tests)
	for s in inv.items():
		v += s.def.value * s.count
	return v


## XP an extract is worth for a bag: 50 plus 10% of its value, rounded down.
static func extract_xp(inv: Inventory) -> int:
	return EXTRACT_XP + bag_value(inv) * EXTRACT_LOOT_PERCENT / 100


func level() -> int:
	return level_for_xp(xp)


## XP into the current level and the XP the level needs (0 needed at the cap).
func level_progress() -> Vector2i:
	var l := level()
	if l >= MAX_LEVEL:
		return Vector2i(0, 0)
	return Vector2i(xp - xp_for_level(l), XP_PER_LEVEL * l)


## Level a trader item unlocks at.
static func unlock_level(item_id: StringName) -> int:
	return int(UNLOCK_LEVEL.get(item_id, 1))


func is_unlocked(item_id: StringName) -> bool:
	return level() >= unlock_level(item_id)


## Adds XP (never negative, capped) and saves. Returns the levels gained.
func award_xp(amount: int) -> int:
	var before := level()
	xp = clampi(xp + maxi(amount, 0), 0, xp_for_level(MAX_LEVEL))
	save()
	return level() - before


## Extract: everything in the raid inventory and the pouch goes to the stash. Leftovers stay put.
func apply_extract(raid_inventory: Inventory = null) -> void:
	_adopt(raid_inventory)
	raid_in_progress = false
	_move_all(loadout, stash)
	_move_all(pouch, stash)
	save()


## Death or MIA: the loadout is lost, the pouch is kept.
func apply_death(raid_inventory: Inventory = null) -> void:
	_adopt(raid_inventory)
	raid_in_progress = false
	for s in loadout.items():
		loadout.remove(s)
	save()


## Marks a raid as started and saves, so quitting mid-raid can be resolved as a death on the next launch.
func mark_raid_started() -> void:
	raid_in_progress = true
	save()


## Next-launch check: a raid still marked in progress was quit, so it counts as a death (loadout lost,
## pouch kept). Returns true if one was resolved.
func resolve_abandoned_raid() -> bool:
	if not raid_in_progress:
		return false
	apply_death()
	return true


## Called when a raid starts: issues the free kit if the loadout holds no gun. Returns true if issued.
func begin_raid() -> bool:
	free_kit_issued = false
	for s in loadout.items():
		if GUN_IDS.has(s.def.id):
			save()
			return false
	var gun := ItemStack.new(ItemRegistry.get_def(&"pistol"))
	var ammo := ItemStack.new(ItemRegistry.get_def(&"ammo"), FREE_AMMO)
	free_kit_issued = loadout.auto_place(gun) and loadout.auto_place(ammo)
	save()
	return free_kit_issued


## Quick-move for the stash screen. Plain: stash <-> loadout (pouch -> stash). Shift: into the pouch
## (out of the pouch -> stash). Returns true if the whole stack moved.
func quick_move(stack: ItemStack, to_pouch := false) -> bool:
	var src := stack.owner_inventory
	var dst: Inventory
	if src == pouch:
		dst = stash
	elif to_pouch:
		dst = pouch
	else:
		dst = loadout if src == stash else stash
	if src == null or dst.auto_place(stack):
		save()
		return src != null
	save()
	return false


## Credits the trader pays for a stack: 60% of unit value, rounded down, times the count.
static func sell_price(stack: ItemStack) -> int:
	return stack.def.value * SELL_PERCENT / 100 * stack.count


## Units in one bought stack: ammo is a full stack, everything else a single item.
static func buy_count(def: ItemDef) -> int:
	return def.max_stack if def.id == &"ammo" else 1


## Credits the trader charges for one bought stack: full value per unit.
static func buy_price(item_id: StringName) -> int:
	var def := ItemRegistry.get_def(item_id)
	return 0 if def == null else def.value * buy_count(def)


## Sells a whole stack from the stash or the pouch. Returns the credits paid, 0 (and no change) if the stack is
## not in either.
func sell(stack: ItemStack) -> int:
	var src := stack.owner_inventory
	if src == null or (src != stash and src != pouch):
		return 0
	var price := sell_price(stack)
	src.remove(stack)
	credits += price
	save()
	return price


## Buys one stock item into the stash. False, with no change, for an item not in stock, still locked by level, too few credits or no room.
func buy(item_id: StringName) -> bool:
	if not TRADER_STOCK.has(item_id) or not is_unlocked(item_id):
		return false
	var def := ItemRegistry.get_def(item_id)
	var price := buy_price(item_id)
	if def == null or credits < price:
		return false
	var bought := ItemStack.new(def, buy_count(def))
	# auto_place tops up stacks before it fails, so only call it once the whole stack is known to fit.
	var merge_room := 0
	for s in stash.items():
		if s.def == def:
			merge_room += s.space_left()
	if merge_room < bought.count and stash.find_fit(bought).is_empty():
		return false
	if not stash.auto_place(bought):
		return false
	credits -= price
	save()
	return true


## The raid's inventory becomes the loadout; any previous loadout contents go to the stash first.
func _adopt(raid_inventory: Inventory) -> void:
	if raid_inventory == null or raid_inventory == loadout:
		return
	_move_all(loadout, stash)
	loadout = raid_inventory


static func _move_all(from: Inventory, to: Inventory) -> void:
	for s in from.items():
		to.auto_place(s)


static func _write_grid(inv: Inventory) -> Array:
	var out := []
	for s in inv.items():
		out.append({"id": str(s.def.id), "count": s.count, "x": s.pos.x, "y": s.pos.y, "rot": s.rotated})
	return out


static func _read_grid(inv: Inventory, rows) -> bool:
	if typeof(rows) != TYPE_ARRAY:
		return false
	for r in rows:
		if typeof(r) != TYPE_DICTIONARY:
			return false
		var def := ItemRegistry.get_def(StringName(str(r.get("id", ""))))
		if def == null:
			continue # item removed from the game: drop it
		var s := ItemStack.new(def, int(r.get("count", 1)))
		if not s.is_valid():
			continue
		var pos := Vector2i(int(r.get("x", -1)), int(r.get("y", -1)))
		if not inv.place(s, pos, bool(r.get("rot", false))):
			inv.auto_place(s)
	return true
