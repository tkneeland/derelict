class_name Profile
extends RefCounted
## Persistent player profile: stash, loadout and secure pouch (docs/design.md, Risk and progression).
## All three are Inventory grids. Saved as versioned JSON. Pure data, no UI.

const VERSION := 1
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
var free_kit_issued := false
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
	if typeof(data) != TYPE_DICTIONARY or int(data.get("version", -1)) != VERSION:
		return p
	var loaded := Profile.new()
	if not (_read_grid(loaded.stash, data.get("stash")) and _read_grid(loaded.loadout, data.get("loadout")) \
			and _read_grid(loaded.pouch, data.get("pouch"))):
		return p
	loaded.raid_in_progress = bool(data.get("raid_in_progress", false)) # missing in older v1 files = false
	return loaded


func save() -> bool:
	var data := {
		"version": VERSION,
		"stash": _write_grid(stash),
		"loadout": _write_grid(loadout),
		"pouch": _write_grid(pouch),
		"raid_in_progress": raid_in_progress,
	}
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data))
	f.close()
	return true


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
