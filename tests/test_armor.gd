extends SceneTree
## Headless armor tests (#14): four worn slots (head, chest, legs, boots), soak, durability, weight and perks.
## Run: godot --headless --path . -s tests/test_armor.gd. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE
const TMP := "user://test_armor_profile.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_two_starter_pieces_per_slot_with_values()
	test_chest_carries_the_most_armor()
	test_soak_is_the_sum_of_armor_over_100()
	test_soak_is_capped_at_60_percent()
	test_a_hit_is_soaked_and_wears_the_piece()
	test_a_piece_at_zero_durability_gives_no_soak()
	test_wear_lands_on_one_piece_weighted_by_armor()
	test_a_piece_goes_into_its_own_slot_only()
	test_wearing_takes_the_piece_out_of_its_inventory()
	test_clicking_armor_in_the_stash_wears_it_in_its_slot()
	test_wearing_over_a_piece_returns_the_old_one_to_the_stash()
	test_taking_armor_off_puts_it_in_the_stash()
	test_pockets_add_a_row_to_the_raid_bag()
	test_pockets_cannot_come_off_while_their_row_holds_loot()
	test_perk_and_durability_survive_save_and_load()
	test_a_save_without_armor_loads_with_nothing_worn()
	test_death_loses_worn_armor_and_extract_keeps_it()
	Profile.save_path = "user://profile.json"
	await test_the_player_takes_soaked_damage()
	await test_worn_armor_adds_weight()
	await test_carry_raises_capacity()
	await test_spring_raises_the_jump()
	await test_ears_raise_the_audible_range()
	await test_headlamp_lights_a_dark_level()
	await test_main_wears_the_profile_armor_into_the_raid()
	test_perk_rolls_are_seeded()
	test_perks_roll_only_from_their_slot_list()
	test_armor_is_in_the_crate_table_at_low_weight()
	test_crates_and_bodies_drop_armor_with_rolled_perks()
	await test_stash_screen_shows_four_armor_slots()
	print("armor tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func near(a: float, b: float, eps := 0.001) -> bool:
	return absf(a - b) <= eps


func piece(id: StringName, perk: StringName = &"") -> ItemStack:
	var s := ItemStack.new(ItemRegistry.get_def(id))
	s.perk = perk
	return s


func armor_defs() -> Array:
	return ItemRegistry.all().filter(func(d: ItemDef) -> bool: return d.is_armor())


# --- defs -----------------------------------------------------------------------

func test_two_starter_pieces_per_slot_with_values() -> void:
	for slot in ArmorSet.SLOTS:
		var defs := armor_defs().filter(func(d: ItemDef) -> bool: return d.armor_slot == slot)
		check(defs.size() == 2, "two starter pieces for %s (%d)" % [slot, defs.size()])
		for d in defs:
			check(d.armor > 0.0 and d.weight > 0.0 and d.max_durability > 0.0 and d.value > 0,
				"%s has armor, weight, durability and a value" % d.id)
	check(not ItemRegistry.get_def(&"ammo").is_armor(), "ammo is not armor")


func test_chest_carries_the_most_armor() -> void:
	var best := {}
	for d in armor_defs():
		best[d.armor_slot] = maxf(best.get(d.armor_slot, 0.0), d.armor)
	for slot in [&"head", &"legs", &"boots"]:
		check(best[&"chest"] > best[slot], "the best chest out-armors the best %s" % slot)


# --- soak and durability --------------------------------------------------------

func test_soak_is_the_sum_of_armor_over_100() -> void:
	var a := ArmorSet.new()
	check(near(a.soak(), 0.0), "nothing worn soaks nothing")
	a.wear(piece(&"vest")) # 15
	a.wear(piece(&"cap")) # 4
	check(near(a.soak(), 0.19), "vest 15 + cap 4 soaks 19%% (%s)" % a.soak())


func test_soak_is_capped_at_60_percent() -> void:
	var a := ArmorSet.new()
	for id in [&"helmet", &"plate", &"greaves", &"combat_boots"]: # 12 + 35 + 12 + 6 = 65
		a.wear(piece(id))
	check(near(a.soak(), 0.6), "the heavy set (65 armor) is capped at 60%% (%s)" % a.soak())


func test_a_hit_is_soaked_and_wears_the_piece() -> void:
	var a := ArmorSet.new()
	var plate := piece(&"plate") # 35 armor, 120 durability
	a.wear(plate)
	check(near(plate.durability, 120.0) and near(plate.max_durability, 120.0), "a new plate is at full durability")
	var taken := a.absorb(50.0)
	check(near(taken, 32.5), "a 50 hit through 35%% soak deals 32.5 (%s)" % taken)
	check(near(plate.durability, 111.25), "the plate loses half the absorbed 17.5 (%s)" % plate.durability)


func test_a_piece_at_zero_durability_gives_no_soak() -> void:
	var a := ArmorSet.new()
	var plate := piece(&"plate")
	a.wear(plate)
	plate.durability = 0.0
	check(near(a.soak(), 0.0), "a broken plate soaks nothing")
	check(near(a.absorb(50.0), 50.0), "a hit goes straight through a broken plate")
	check(near(plate.durability, 0.0), "durability never goes below 0")
	var worn := ArmorSet.new()
	var vest := piece(&"vest") # 15 armor, 60 durability
	worn.wear(vest)
	vest.durability = 1.0
	worn.absorb(100.0) # absorbs 15, would take 7.5
	check(near(vest.durability, 0.0), "wear clamps at 0 (%s)" % vest.durability)


func test_wear_lands_on_one_piece_weighted_by_armor() -> void:
	var a := ArmorSet.new()
	a.rng.seed = 7
	var plate := piece(&"plate") # 35
	var runners := piece(&"runners") # 2
	a.wear(plate)
	a.wear(runners)
	var plate_hits := 0
	var runner_hits := 0
	var bad_hits := 0
	for i in 100:
		plate.durability = 120.0
		runners.durability = 20.0
		a.absorb(10.0) # 37% soak: 3.7 absorbed, 1.85 wear
		var dp := 120.0 - plate.durability
		var dr := 20.0 - runners.durability
		if not (near(dp + dr, 1.85) and (near(dp, 0.0) or near(dr, 0.0))):
			bad_hits += 1
		if dp > 0.0:
			plate_hits += 1
		if dr > 0.0:
			runner_hits += 1
	check(bad_hits == 0, "every hit wears exactly one piece by half the absorbed damage (%d bad)" % bad_hits)
	check(plate_hits + runner_hits == 100, "every hit wore a piece (%d + %d)" % [plate_hits, runner_hits])
	check(plate_hits > 80 and runner_hits > 0, "the plate takes most of the wear (%d of 100)" % plate_hits)


func test_a_piece_goes_into_its_own_slot_only() -> void:
	var a := ArmorSet.new()
	var vest := piece(&"vest")
	check(not a.wear(vest, &"head"), "a chest piece will not go on the head")
	check(a.piece(&"head") == null and a.piece(&"chest") == null, "nothing was worn")
	check(a.wear(vest), "a chest piece goes on the chest")
	check(a.piece(&"chest") == vest, "it sits in the chest slot")
	check(not a.wear(ItemStack.new(ItemRegistry.get_def(&"ammo"))), "ammo cannot be worn")
	var plate := piece(&"plate")
	check(a.wear(plate, &"chest") and a.piece(&"chest") == plate, "a second chest piece replaces the first")
	check(a.take_off(&"chest") == plate and a.piece(&"chest") == null, "take_off empties the slot")


func test_wearing_takes_the_piece_out_of_its_inventory() -> void:
	var inv := Inventory.new(4, 4)
	var cap := piece(&"cap")
	inv.auto_place(cap)
	var a := ArmorSet.new()
	a.wear(cap)
	check(inv.items().is_empty() and cap.owner_inventory == null, "the worn cap left the bag")


# --- profile: wearing, pockets, saving -------------------------------------------

func fresh_profile() -> Profile:
	Profile.save_path = TMP
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	return Profile.new()


func test_clicking_armor_in_the_stash_wears_it_in_its_slot() -> void:
	var p := fresh_profile()
	var helmet := piece(&"helmet")
	p.stash.auto_place(helmet)
	check(p.quick_move(helmet), "a click on stash armor wears it")
	check(p.armor.piece(&"head") == helmet and p.stash.items().is_empty() and p.loadout.items().is_empty(),
		"the helmet is on the head, not in a grid")
	var boots := piece(&"runners")
	p.loadout.auto_place(boots)
	check(p.quick_move(boots) and p.armor.piece(&"boots") == boots, "loadout armor is worn too")
	var cap := piece(&"cap")
	p.stash.auto_place(cap)
	check(p.quick_move(cap, true) and cap.owner_inventory == p.pouch, "shift-click still sends armor to the pouch")


func test_wearing_over_a_piece_returns_the_old_one_to_the_stash() -> void:
	var p := fresh_profile()
	var vest := piece(&"vest")
	var plate := piece(&"plate")
	p.stash.auto_place(vest)
	p.stash.auto_place(plate)
	p.quick_move(vest)
	check(p.quick_move(plate), "the plate goes on over the vest")
	check(p.armor.piece(&"chest") == plate and vest.owner_inventory == p.stash, "the vest is back in the stash")


func test_taking_armor_off_puts_it_in_the_stash() -> void:
	var p := fresh_profile()
	var pants := piece(&"pants")
	p.stash.auto_place(pants)
	p.quick_move(pants)
	check(p.take_off_armor(&"legs") and pants.owner_inventory == p.stash and p.armor.piece(&"legs") == null,
		"taking the pants off puts them in the stash")
	check(not p.take_off_armor(&"legs"), "an empty slot has nothing to take off")


func test_pockets_add_a_row_to_the_raid_bag() -> void:
	var p := fresh_profile()
	check(p.loadout.height == 6, "the raid bag starts 6 rows tall")
	var vest := piece(&"vest", &"pockets")
	p.stash.auto_place(vest)
	p.quick_move(vest)
	check(p.loadout.width == 10 and p.loadout.height == 7, "a pockets vest makes it 10x7 (%dx%d)" % [p.loadout.width, p.loadout.height])
	var ammo := ItemStack.new(ItemRegistry.get_def(&"ammo"), 10)
	check(p.loadout.place(ammo, Vector2i(9, 6)), "the new row holds loot")
	p.loadout.remove(ammo)
	check(p.take_off_armor(&"chest") and p.loadout.height == 6, "taking it off shrinks the bag back to 6 rows")
	var plain := piece(&"plate")
	p.stash.auto_place(plain)
	p.quick_move(plain)
	check(p.loadout.height == 6, "a chest piece without pockets adds no row")


func test_pockets_cannot_come_off_while_their_row_holds_loot() -> void:
	var p := fresh_profile()
	var vest := piece(&"vest", &"pockets")
	p.stash.auto_place(vest)
	p.quick_move(vest)
	var ammo := ItemStack.new(ItemRegistry.get_def(&"ammo"), 10)
	p.loadout.place(ammo, Vector2i(0, 6))
	check(not p.take_off_armor(&"chest"), "the pockets vest stays on while its row holds loot")
	check(p.armor.piece(&"chest") == vest and ammo.owner_inventory == p.loadout and p.loadout.height == 7, "nothing moved")


func test_perk_and_durability_survive_save_and_load() -> void:
	var p := fresh_profile()
	var helmet := piece(&"helmet", &"ears")
	p.stash.auto_place(helmet)
	p.quick_move(helmet)
	helmet.durability = 41.5
	var vest := piece(&"vest", &"pockets")
	p.stash.auto_place(vest)
	p.quick_move(vest)
	var ammo := ItemStack.new(ItemRegistry.get_def(&"ammo"), 10)
	p.loadout.place(ammo, Vector2i(3, 6)) # in the pocket row
	var spare := piece(&"runners", &"spring")
	spare.durability = 7.0
	p.stash.auto_place(spare)
	check(p.save(), "the profile saves")
	var q := Profile.load_profile()
	var h := q.armor.piece(&"head")
	check(h != null and h.def.id == &"helmet" and h.perk == &"ears", "the worn helmet keeps its ears perk")
	check(h != null and near(h.durability, 41.5) and near(h.max_durability, 60.0), "and its durability")
	var c := q.armor.piece(&"chest")
	check(c != null and c.perk == &"pockets" and q.loadout.height == 7, "the pockets vest still adds its row")
	var row6 := q.loadout.item_at(Vector2i(3, 6))
	check(row6 != null and row6.def.id == &"ammo", "loot in the pocket row is still there")
	var st := q.stash.items().filter(func(s: ItemStack) -> bool: return s.def.id == &"runners")
	check(st.size() == 1 and st[0].perk == &"spring" and near(st[0].durability, 7.0), "stashed armor keeps its perk and durability")


func test_a_save_without_armor_loads_with_nothing_worn() -> void:
	fresh_profile()
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": Profile.VERSION, "stash": [{"id": "vest", "count": 1, "x": 0, "y": 0, "rot": false}],
		"loadout": [], "pouch": []}))
	f.close()
	var q := Profile.load_profile()
	var st := q.stash.items()
	check(q.armor.pieces().is_empty() and q.loadout.height == 6, "an older save loads with nothing worn")
	check(st.size() == 1 and st[0].perk == &"" and near(st[0].durability, 60.0), "its armor has no perk and full durability")


func test_death_loses_worn_armor_and_extract_keeps_it() -> void:
	var p := fresh_profile()
	var vest := piece(&"vest", &"pockets")
	p.stash.auto_place(vest)
	p.quick_move(vest)
	p.apply_extract()
	check(p.armor.piece(&"chest") == vest and p.loadout.height == 7, "extracting keeps the vest on")
	p.apply_death()
	check(p.armor.pieces().is_empty(), "dying loses worn armor")
	check(p.loadout.height == 6, "and the pocket row with it")


# --- player ---------------------------------------------------------------------

## Real Level + Player (physics off) with an empty 10x6 bag and nothing worn.
func make_world(dark := true) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	level.dark = dark
	root_node.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	player.set_physics_process(false)
	player.inventory = Inventory.new(10, 6)
	player.armor = ArmorSet.new()
	return {"root": root_node, "level": level, "player": player}


func teardown(w: Dictionary) -> void:
	(w.root as Node).queue_free()
	await process_frame


func test_the_player_takes_soaked_damage() -> void:
	var w := make_world()
	var p: Player = w.player
	var plate := piece(&"plate")
	p.armor.wear(plate)
	p.take_damage(50.0)
	check(near(p.hp, 67.5), "a 50 hit through a plate leaves 67.5 HP (%s)" % p.hp)
	check(near(plate.durability, 111.25), "and wears the plate (%s)" % plate.durability)
	await teardown(w)


func test_worn_armor_adds_weight() -> void:
	var w := make_world()
	var p: Player = w.player
	check(near(p.weight, 0.0), "nothing carried weighs nothing")
	p.armor.wear(piece(&"plate")) # 8 kg of a 40 kg capacity
	check(near(p.weight, 0.2), "a worn 8 kg plate is weight 0.2 (%s)" % p.weight)
	var jump_plate := p.jump_velocity()
	p.armor.take_off(&"chest")
	check(p.jump_velocity() > jump_plate, "and it lowers the jump")
	await teardown(w)


func test_carry_raises_capacity() -> void:
	var w := make_world()
	var p: Player = w.player
	var bulk := ItemDef.make(&"test_load", "Load", Vector2i(1, 1), 20.0)
	p.inventory.auto_place(ItemStack.new(bulk))
	p.armor.wear(piece(&"greaves")) # 3 kg
	check(near(p.weight, 0.575), "23 kg of 40 is weight 0.575 (%s)" % p.weight)
	p.armor.wear(piece(&"greaves", &"carry"))
	check(near(p.carry_capacity(), 48.0), "carry raises capacity to 48 kg (%s)" % p.carry_capacity())
	check(near(p.weight, 23.0 / 48.0), "the same 23 kg is weight 0.479 (%s)" % p.weight)
	await teardown(w)


func test_spring_raises_the_jump() -> void:
	var w := make_world()
	var p: Player = w.player
	p.armor.wear(piece(&"runners"))
	var plain := p.jump_velocity()
	p.armor.wear(piece(&"runners", &"spring"))
	check(near(p.jump_velocity() / plain, 1.1), "spring boots jump 10%% faster (%s)" % (p.jump_velocity() / plain))
	await teardown(w)


func test_ears_raise_the_audible_range() -> void:
	var w := make_world()
	var p: Player = w.player
	check(near(p.audible_range(), 900.0), "the audible range is 900 px")
	p.armor.wear(piece(&"cap", &"ears"))
	check(near(p.audible_range(), 1350.0), "ears raise it 1.5x to 1350 px (%s)" % p.audible_range())
	Sfx.set_audible_range(p.audible_range())
	check(near(Sfx.audible_range, 1350.0), "Sfx uses it for world sounds")
	Sfx.set_audible_range(Sfx.MAX_DISTANCE)
	await teardown(w)


func test_headlamp_lights_a_dark_level() -> void:
	var w := make_world(true)
	var p: Player = w.player
	check(Headlamp.attach(p, w.level) == null, "no headlamp perk: no light")
	p.armor.wear(piece(&"helmet", &"headlamp"))
	var lamp := Headlamp.attach(p, w.level)
	check(lamp != null and lamp.get_parent() == p and lamp is PointLight2D, "a headlamp adds a light on the player in a dark level")
	check(lamp != null and lamp.enabled and lamp.texture != null, "the light is on")
	await teardown(w)
	var lit := make_world(false)
	(lit.player as Player).armor.wear(piece(&"helmet", &"headlamp"))
	check(Headlamp.attach(lit.player, lit.level) == null, "a lit level gets no headlamp light")
	await teardown(lit)


func test_main_wears_the_profile_armor_into_the_raid() -> void:
	var prof := fresh_profile()
	var helmet := piece(&"helmet", &"headlamp")
	prof.stash.auto_place(helmet)
	prof.quick_move(helmet)
	Profile.current = prof
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var p: Player = main.get_node("Player")
	check(p.armor == prof.armor and p.armor.piece(&"head") == helmet, "the raid player wears the profile's armor")
	check(p.get_children().any(func(n: Node) -> bool: return n is Headlamp), "and its headlamp lights the dark raid")
	main.queue_free()
	await process_frame
	Profile.current = null
	Profile.save_path = "user://profile.json"
	Sfx.set_audible_range(Sfx.MAX_DISTANCE)


# --- loot and perk rolls --------------------------------------------------------

func rolls(slot: StringName, seed: int, n: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var out := []
	for i in n:
		out.append(ArmorSet.roll_perk(slot, rng))
	return out


func test_perk_rolls_are_seeded() -> void:
	check(rolls(&"head", 42, 20) == rolls(&"head", 42, 20), "the same seed rolls the same perks")
	check(rolls(&"head", 42, 20) != rolls(&"head", 43, 20), "another seed rolls differently")
	var a := Inventory.new(4, 3)
	var b := Inventory.new(4, 3)
	var seed := _crate_seed_with_armor()
	LootTable.fill_crate(a, seed)
	LootTable.fill_crate(b, seed)
	var fa := a.items().map(func(s: ItemStack) -> String: return "%s:%s:%s" % [s.def.id, s.perk, s.pos])
	var fb := b.items().map(func(s: ItemStack) -> String: return "%s:%s:%s" % [s.def.id, s.perk, s.pos])
	check(seed >= 0 and fa == fb, "a crate seed always gives the same armor and perks (%s)" % [fa])


func test_perks_roll_only_from_their_slot_list() -> void:
	for slot in ArmorSet.SLOTS:
		var seen := {}
		for p in rolls(slot, 9, 400):
			seen[p] = true
		var bad := seen.keys().filter(func(p: StringName) -> bool: return p != &"" and not ArmorSet.PERKS[slot].has(p))
		check(bad.is_empty(), "%s rolls only its own perks (%s)" % [slot, seen.keys()])
		check(seen.has(&"") and seen.size() == ArmorSet.PERKS[slot].size() + 1, "%s rolls every perk and sometimes none" % slot)
	check(ArmorSet.PERKS[&"chest"].has(&"pockets") and ArmorSet.PERKS[&"legs"].has(&"carry")
		and ArmorSet.PERKS[&"boots"].has(&"spring") and ArmorSet.PERKS[&"head"].has(&"headlamp"),
		"the implemented perks are in their slot lists")


func test_armor_is_in_the_crate_table_at_low_weight() -> void:
	var total := 0
	var armor_w := 0
	var ids := {}
	for e in LootTable.CRATE:
		total += int(e.weight)
		if ItemRegistry.get_def(e.id).is_armor():
			armor_w += int(e.weight)
			ids[e.id] = true
			check(int(e.weight) <= 3, "%s is a low-weight crate roll (%d)" % [e.id, e.weight])
	check(ids.size() == 8, "all 8 armor pieces can come out of a crate (%d)" % ids.size())
	check(armor_w * 100 < total * 15, "armor is under 15%% of crate rolls (%d of %d)" % [armor_w, total])
	check(LootTable.MOB_ARMOR_CHANCE > 0.0 and LootTable.MOB_ARMOR_CHANCE <= 0.2, "a mob body sometimes wears armor")


## First crate seed (0..999) whose roll includes armor, or -1.
func _crate_seed_with_armor() -> int:
	for seed in 1000:
		var inv := Inventory.new(4, 3)
		LootTable.fill_crate(inv, seed)
		if inv.items().any(func(s: ItemStack) -> bool: return s.def.is_armor()):
			return seed
	return -1


func test_crates_and_bodies_drop_armor_with_rolled_perks() -> void:
	var found := []
	for seed in 1000:
		var inv := Inventory.new(4, 3)
		LootTable.fill_crate(inv, seed)
		found.append_array(inv.items().filter(func(s: ItemStack) -> bool: return s.def.is_armor()))
	check(found.size() > 0, "crates drop armor (%d pieces in 1000 crates)" % found.size())
	var perked := found.filter(func(s: ItemStack) -> bool: return s.perk != &"")
	check(perked.size() > 0 and perked.size() < found.size(), "some dropped pieces have a perk, some none (%d of %d)" % [perked.size(), found.size()])
	check(found.all(func(s: ItemStack) -> bool: return s.perk == &"" or ArmorSet.PERKS[s.def.armor_slot].has(s.perk)),
		"every dropped perk is valid for its slot")
	check(found.all(func(s: ItemStack) -> bool: return near(s.durability, s.def.max_durability)), "dropped armor is at full durability")
	var bodies := 0
	for seed in 400:
		var inv := Inventory.new(4, 3)
		LootTable.fill_mob(inv, seed)
		if inv.items().any(func(s: ItemStack) -> bool: return s.def.is_armor()):
			bodies += 1
	check(bodies > 0 and bodies < 120, "some mob bodies carry a piece of armor (%d of 400)" % bodies)


# --- stash screen ---------------------------------------------------------------

func test_stash_screen_shows_four_armor_slots() -> void:
	var prof := fresh_profile()
	var vest := piece(&"vest", &"pockets")
	prof.stash.auto_place(vest)
	Profile.current = prof
	var screen := StashScreen.new()
	root.add_child(screen)
	await process_frame
	var slots := screen.get_children().filter(func(n: Node) -> bool: return n is StashScreen.ArmorSlotView)
	check(slots.map(func(v: StashScreen.ArmorSlotView) -> StringName: return v.slot) == [&"head", &"chest", &"legs", &"boots"],
		"the stash screen shows head, chest, legs and boots slots")
	screen.on_item_clicked(vest, false)
	check(prof.armor.piece(&"chest") == vest, "clicking the vest in the stash wears it")
	screen.on_armor_slot_clicked(&"chest")
	check(prof.armor.piece(&"chest") == null and vest.owner_inventory == prof.stash, "clicking the chest slot takes it off")
	screen.queue_free()
	await process_frame
	Profile.current = null
	Profile.save_path = "user://profile.json"
