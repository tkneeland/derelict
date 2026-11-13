extends SceneTree
## Headless profile tests. Run: godot --headless --path . -s tests/test_profile.gd
## Saves to a temp path, never the real user://profile.json. Exits 1 on any failed check.

const TMP := "user://test_profile_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP
	_cleanup()
	test_round_trip()
	test_extract_moves_loadout_and_pouch_to_stash()
	test_extract_adopts_raid_inventory()
	test_death_clears_loadout_keeps_pouch()
	test_overflow_stays_in_loadout()
	test_free_kit_when_no_gun()
	test_no_free_kit_with_gun()
	test_quick_move()
	test_bad_files_give_fresh_profile()
	test_carried_guns_are_equipped()
	_cleanup()
	print("profile tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _cleanup() -> void:
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


func stack(id: StringName, n := 1) -> ItemStack:
	return ItemStack.new(ItemRegistry.get_def(id), n)


func write_raw(text: String) -> void:
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func count_id(inv: Inventory, id: StringName) -> int:
	var n := 0
	for s in inv.items():
		if s.def.id == id:
			n += s.count
	return n


func test_round_trip() -> void:
	_cleanup()
	var p := Profile.new()
	check(p.stash.width == 10 and p.stash.height == 8, "stash is 10x8")
	check(p.pouch.width == 2 and p.pouch.height == 2 and p.pouch.secure, "pouch is a secure 2x2")
	check(p.loadout.width == 10 and p.loadout.height == 6, "loadout is 10x6")
	p.stash.place(stack(&"rifle"), Vector2i(3, 1), true)
	p.stash.place(stack(&"ammo", 42), Vector2i(0, 7))
	p.loadout.place(stack(&"pistol"), Vector2i(5, 2))
	p.pouch.place(stack(&"medkit"), Vector2i(1, 0))
	check(p.save(), "save succeeds")
	var q := Profile.load_profile()
	var r := q.stash.item_at(Vector2i(3, 1))
	check(r != null and r.def.id == &"rifle" and r.rotated and r.pos == Vector2i(3, 1), "rotated rifle restored at its position")
	var a := q.stash.item_at(Vector2i(0, 7))
	check(a != null and a.def.id == &"ammo" and a.count == 42, "ammo count restored")
	check(q.loadout.item_at(Vector2i(5, 2)) != null and q.loadout.item_at(Vector2i(5, 2)).def.id == &"pistol", "loadout restored")
	check(q.pouch.item_at(Vector2i(1, 0)) != null and q.pouch.item_at(Vector2i(1, 0)).def.id == &"medkit", "pouch restored")
	var f := FileAccess.open(TMP, FileAccess.READ)
	var d = JSON.parse_string(f.get_as_text())
	f.close()
	check(int(d["version"]) == Profile.VERSION, "file carries the current version (2)")


func test_extract_moves_loadout_and_pouch_to_stash() -> void:
	_cleanup()
	var p := Profile.new()
	p.loadout.place(stack(&"alien_alloy"), Vector2i(0, 0))
	p.loadout.place(stack(&"ammo", 10), Vector2i(4, 0))
	p.pouch.place(stack(&"medkit"), Vector2i(0, 0))
	p.apply_extract()
	check(count_id(p.stash, &"alien_alloy") == 1 and count_id(p.stash, &"ammo") == 10, "loadout items land in the stash")
	check(count_id(p.stash, &"medkit") == 1, "pouch items land in the stash")
	check(p.loadout.items().is_empty() and p.pouch.items().is_empty(), "loadout and pouch are emptied")
	check(Profile.load_profile().stash.items().size() == 3, "extract was saved")


func test_extract_adopts_raid_inventory() -> void:
	_cleanup()
	var p := Profile.new()
	var raid_inv := Inventory.new()
	raid_inv.place(stack(&"scrap"), Vector2i(0, 0))
	p.apply_extract(raid_inv)
	check(count_id(p.stash, &"scrap") == 1, "items from a separate raid inventory reach the stash")


func test_death_clears_loadout_keeps_pouch() -> void:
	_cleanup()
	var p := Profile.new()
	p.stash.place(stack(&"scrap"), Vector2i(0, 0))
	p.loadout.place(stack(&"rifle"), Vector2i(0, 0))
	p.pouch.place(stack(&"medkit"), Vector2i(0, 0))
	p.apply_death()
	check(p.loadout.items().is_empty(), "death clears the loadout")
	check(count_id(p.pouch, &"medkit") == 1, "death keeps the pouch")
	check(count_id(p.stash, &"scrap") == 1, "death keeps the existing stash")
	var q := Profile.load_profile()
	check(q.loadout.items().is_empty() and count_id(q.pouch, &"medkit") == 1, "death was saved")


func test_overflow_stays_in_loadout() -> void:
	_cleanup()
	var p := Profile.new()
	# Fill the 10x8 stash with 20 2x2 alloys (every cell), leaving no room.
	for i in 20:
		p.stash.auto_place(stack(&"alien_alloy"))
	p.loadout.place(stack(&"rifle"), Vector2i(0, 0))
	p.apply_extract()
	check(count_id(p.loadout, &"rifle") == 1, "item that does not fit stays in the loadout")
	check(count_id(p.stash, &"rifle") == 0, "overflow item is not in the stash")


func test_free_kit_when_no_gun() -> void:
	_cleanup()
	var p := Profile.new()
	p.loadout.place(stack(&"scrap"), Vector2i(0, 0))
	check(p.begin_raid(), "free kit issued with no gun")
	check(count_id(p.loadout, &"pistol") == 1 and count_id(p.loadout, &"ammo") == 24, "kit is a pistol and 24 ammo")


func test_no_free_kit_with_gun() -> void:
	for id in [&"pistol", &"rifle", &"smg"]:
		_cleanup()
		var p := Profile.new()
		p.loadout.auto_place(ItemStack.new(ItemDef.make(id, "gun", Vector2i(1, 2), 1.0)) if id == &"smg" else stack(id))
		check(not p.begin_raid(), "no free kit when carrying %s" % id)
		check(count_id(p.loadout, &"ammo") == 0, "no ammo added when carrying %s" % id)


func test_quick_move() -> void:
	_cleanup()
	var p := Profile.new()
	var s := stack(&"scrap")
	p.stash.place(s, Vector2i(0, 0))
	check(p.quick_move(s) and s.owner_inventory == p.loadout, "click moves stash -> loadout")
	check(p.quick_move(s) and s.owner_inventory == p.stash, "click moves loadout -> stash")
	check(p.quick_move(s, true) and s.owner_inventory == p.pouch, "shift-click moves to pouch")
	var big := stack(&"alien_alloy")
	p.stash.place(big, Vector2i(0, 0))
	check(not p.quick_move(big, true) and big.owner_inventory == p.stash, "shift-click that does not fit leaves item put")


func test_bad_files_give_fresh_profile() -> void:
	_cleanup()
	var p := Profile.load_profile()
	check(p.stash.items().is_empty(), "missing file gives a fresh profile")
	write_raw("{not json")
	check(Profile.load_profile().stash.items().is_empty(), "corrupt file gives a fresh profile")
	write_raw("[1,2]")
	check(Profile.load_profile().stash.items().is_empty(), "non-object file gives a fresh profile")
	write_raw('{"version": 99, "stash": [{"id":"rifle","count":1,"x":0,"y":0,"rot":false}], "loadout": [], "pouch": []}')
	check(Profile.load_profile().stash.items().is_empty(), "version mismatch gives a fresh profile")
	write_raw('{"version": 1, "stash": "oops", "loadout": [], "pouch": []}')
	check(Profile.load_profile().stash.items().is_empty(), "malformed grid gives a fresh profile")


func test_carried_guns_are_equipped() -> void:
	var inv := Inventory.new()
	inv.auto_place(stack(&"rifle"))
	inv.auto_place(stack(&"ammo", 30))
	inv.auto_place(stack(&"pistol"))
	var ids := Main.carried_guns(inv).map(func(g: GunDef) -> StringName: return g.id)
	check(ids == [&"pistol", &"rifle"], "carried guns equip in slot order, pistol then rifle (got %s)" % [ids])
	check(Main.carried_guns(Inventory.new()).is_empty(), "an empty bag carries no guns")
