extends SceneTree
## Headless trader tests (#44). Run: godot --headless --path . -s tests/test_trader.gd
## Saves to its own temp path, never the real profile. Exits 1 on any failed check.

const TMP := "user://test_trader_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP
	_cleanup()
	test_every_item_has_a_value()
	test_sell_credits()
	test_sell_from_pouch_and_loadout()
	test_ammo_sells_per_stack_at_sensible_prices()
	test_trader_shows_the_stack_price()
	test_buy_places_and_deducts()
	test_broke_buy_fails()
	test_full_stash_buy_fails()
	test_partial_ammo_room_buy_fails_cleanly()
	test_new_profile_credits()
	test_v1_migration()
	test_credits_round_trip()
	_cleanup()
	print("trader tests: %d checks, %d failed" % [_checks, _failures])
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


func test_every_item_has_a_value() -> void:
	for d in ItemRegistry.all():
		check(d.value > 0, "%s has a value (%d)" % [d.id, d.value])
	for id in Profile.TRADER_STOCK:
		check(ItemRegistry.get_def(id) != null, "stock item %s exists" % id)


func test_sell_credits() -> void:
	var p := Profile.new()
	var rifle := stack(&"rifle") # value 700 -> 420
	p.stash.place(rifle, Vector2i(0, 0))
	check(p.sell(rifle) == 420, "selling a rifle pays 420")
	check(p.credits == 920 and p.stash.items().is_empty(), "rifle gone, credits 500 -> 920")
	var ammo := stack(&"ammo", 60) # 60% of the stack's 60 credits
	p.stash.place(ammo, Vector2i(0, 0))
	check(p.sell(ammo) == 36, "a 60 round ammo stack pays 36")
	var bandage := stack(&"bandage", 1) # 40 -> 24
	p.stash.place(bandage, Vector2i(0, 0))
	check(p.sell(bandage) == 24, "bandage pays 24")
	var frag := stack(&"frag", 3) # 80 -> 48 each, 144
	p.stash.place(frag, Vector2i(0, 0))
	check(p.sell(frag) == 144 and p.credits == 500 + 420 + 36 + 24 + 144, "frag x3 pays 144, balance adds up")


func test_sell_from_pouch_and_loadout() -> void:
	var p := Profile.new()
	var s := stack(&"scrap") # 30 -> 18
	p.pouch.place(s, Vector2i(0, 0))
	check(p.sell(s) == 18, "pouch item can be sold")
	var l := stack(&"scrap")
	p.loadout.place(l, Vector2i(0, 0))
	check(p.sell(l) == 0 and l.owner_inventory == p.loadout and p.credits == 518, "loadout item is not sold")


func test_ammo_sells_per_stack_at_sensible_prices() -> void:
	var full := Profile.sell_price(stack(&"ammo", 60))
	check(full >= 15 and full <= 40, "a full ammo stack sells for 15-40 cr (%d)" % full)
	# Rounding happens once per stack, not per round: 7 rounds at 60% of 1 cr is 4, not 7 x 0.
	check(Profile.sell_price(stack(&"ammo", 7)) == 4, "a partial stack is priced as a whole (7 rounds -> 4)")
	check(Profile.sell_price(stack(&"ammo", 1)) == 0, "a single round is not worth a credit")
	check(Profile.sell_price(stack(&"frag", 3)) == 144, "other stacks keep their price")
	check(Profile.buy_price(&"ammo") > full, "buying a stack costs more than selling one back")


func test_trader_shows_the_stack_price() -> void:
	Profile.current = Profile.new()
	var s := StashScreen.new()
	root.add_child(s)
	var full := stack(&"ammo", 60)
	check(s.sell_label(full) == "%d" % Profile.sell_price(full) and s.sell_label(full) != "", "the trader labels a stack with its total price")
	s.free()
	Profile.current = null


func test_buy_places_and_deducts() -> void:
	var p := Profile.new()
	check(p.buy(&"pistol") and p.credits == 300, "buying a pistol costs 200")
	check(p.stash.items().size() == 1 and p.stash.items()[0].def.id == &"pistol", "pistol is in the stash")
	check(p.buy(&"ammo") and p.credits == 240, "buying ammo costs 60")
	var n := 0
	for s in p.stash.items():
		if s.def.id == &"ammo":
			n = s.count
	check(n == 60, "ammo arrives as one 60 round stack")
	check(not p.buy(&"alien_alloy") and p.credits == 240, "an item not in stock cannot be bought")


func test_broke_buy_fails() -> void:
	var p := Profile.new()
	p.credits = 199
	check(not p.buy(&"pistol"), "buy with 199 credits for a 200 pistol fails")
	check(p.credits == 199 and p.stash.items().is_empty(), "no credits taken, nothing placed")


func test_full_stash_buy_fails() -> void:
	var p := Profile.new()
	while p.stash.auto_place(stack(&"alien_alloy")):
		pass
	var before := p.stash.items().size()
	p.credits = 5000
	p.xp = Profile.xp_for_level(4) # rifle unlocks at level 4
	check(not p.buy(&"rifle"), "buy into a full stash fails")
	check(p.credits == 5000 and p.stash.items().size() == before, "credits and stash unchanged")


func test_partial_ammo_room_buy_fails_cleanly() -> void:
	var p := Profile.new()
	while p.stash.auto_place(stack(&"bandage")):
		pass
	p.stash.remove(p.stash.items()[0])
	var ammo := stack(&"ammo", 50)
	p.stash.place(ammo, Vector2i(0, 0))
	check(not p.buy(&"ammo"), "ammo buy with only 10 rounds of room fails")
	check(ammo.count == 50 and p.credits == 500, "existing ammo stack and credits untouched")


func test_new_profile_credits() -> void:
	_cleanup()
	check(Profile.new().credits == 500, "a new profile starts with 500 credits")
	check(Profile.load_profile().credits == 500, "a missing file loads with 500 credits")


func test_v1_migration() -> void:
	_cleanup()
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"version": 1, "stash": [{"id":"rifle","count":1,"x":3,"y":1,"rot":false}], "loadout": [], "pouch": []}')
	f.close()
	var p := Profile.load_profile()
	check(p.credits == 500, "v1 profile migrates with 500 credits")
	check(p.stash.items().size() == 1 and p.stash.items()[0].def.id == &"rifle", "v1 stash is kept")
	p.save()
	var data = JSON.parse_string(FileAccess.get_file_as_string(TMP))
	check(int(data["version"]) == Profile.VERSION, "re-saved file carries the current version")


func test_credits_round_trip() -> void:
	_cleanup()
	var p := Profile.new()
	p.credits = 1234
	p.save()
	check(Profile.load_profile().credits == 1234, "credits survive save and load")
	_cleanup()
