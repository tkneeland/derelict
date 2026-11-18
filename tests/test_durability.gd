extends SceneTree
## Headless gun durability and repair tests (#99). Run: godot --headless --path . -s tests/test_durability.gd
## Saves to its own temp path, never the real profile. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE
const TMP := "user://test_durability_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	Profile.save_path = TMP
	_cleanup()
	test_guns_have_tuned_durability()
	test_spread_multiplier_under_30_percent()
	test_repair_cost_formula()
	test_repair_restores_and_lowers_max()
	test_repair_max_floor_is_half()
	test_repair_refusals()
	test_sell_value_scales_with_durability()
	test_save_round_trip()
	test_old_save_loads_full_durability()
	await test_shot_wears_one_point()
	await test_spread_widens_when_worn()
	await test_jam_at_zero()
	await test_stash_screen_repair_button()
	_cleanup()
	Profile.save_path = "user://profile.json"
	print("durability tests: %d checks, %d failed" % [_checks, _failures])
	Input.flush_buffered_events()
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


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func stack(id: StringName, n := 1) -> ItemStack:
	return ItemStack.new(ItemRegistry.get_def(id), n)


## A stash holding `s`, in a fresh profile with 500 credits.
func profile_with(s: ItemStack) -> Profile:
	var p := Profile.new()
	p.stash.place(s, Vector2i(0, 0))
	return p


func test_guns_have_tuned_durability() -> void:
	check(stack(&"pistol").max_durability == 600.0 and stack(&"pistol").durability == 600.0, "pistol starts at 600/600")
	check(stack(&"smg").max_durability == 800.0, "smg max durability is 800")
	check(stack(&"rifle").max_durability == 800.0, "rifle max durability is 800")
	check(ItemRegistry.get_def(&"pistol").max_durability == 600.0, "the value lives on the item definition")
	check(stack(&"ammo").max_durability == 0.0 and stack(&"scrap").max_durability == 0.0, "non-gear items have no durability")


func test_spread_multiplier_under_30_percent() -> void:
	var g := stack(&"smg") # max 800: 30% = 240
	check(is_equal_approx(g.spread_mult(), 1.0), "full durability: spread x1")
	g.durability = 240.0
	check(is_equal_approx(g.spread_mult(), 1.0), "exactly 30%: spread x1")
	g.durability = 120.0
	check(is_equal_approx(g.spread_mult(), 1.25), "15%: spread x1.25 (halfway up)")
	g.durability = 0.0
	check(is_equal_approx(g.spread_mult(), 1.5), "0: spread x1.5")
	check(g.jammed(), "0 durability is jammed")
	g.durability = 1.0
	check(not g.jammed(), "1 durability is not jammed")


func test_repair_cost_formula() -> void:
	var g := stack(&"pistol") # value 200, max 600
	g.durability = 300.0
	check(Profile.repair_cost(g) == 40, "half worn pistol: 0.5 x 40% x 200 = 40")
	g.durability = 594.0
	check(Profile.repair_cost(g) == 5, "a tiny repair costs the 5 cr minimum (got %d)" % Profile.repair_cost(g))
	var r := stack(&"rifle") # value 700, max 800
	r.durability = 0.0
	check(Profile.repair_cost(r) == 280, "a broken rifle: 1.0 x 40% x 700 = 280")
	var v := stack(&"vest") # value 450, max 60
	v.durability = 30.0
	check(Profile.repair_cost(v) == 90, "armor repairs too: 0.5 x 40% x 450 = 90")
	check(Profile.repair_cost(stack(&"pistol")) == 0, "an undamaged item has nothing to repair")


func test_repair_restores_and_lowers_max() -> void:
	var g := stack(&"pistol")
	g.durability = 300.0
	var p := profile_with(g)
	check(p.repair(g) == 40 and p.credits == 460, "repair charges 40")
	check(g.max_durability == 570.0 and g.durability == 570.0, "max drops 5% of the original (30), gun restored to it")
	g.durability = 285.0
	check(Profile.repair_cost(g) == 40, "next cost uses the current max: half of 570 missing is still 40")
	p.repair(g)
	check(g.max_durability == 540.0 and g.durability == 540.0, "second repair: max 540")


func test_repair_max_floor_is_half() -> void:
	var g := stack(&"pistol")
	var p := profile_with(g)
	p.credits = 100000
	for i in 14:
		g.durability = 0.0
		p.repair(g)
	check(g.max_durability == 300.0 and g.durability == 300.0, "max never goes below half of the original (got %f)" % g.max_durability)


func test_repair_refusals() -> void:
	var g := stack(&"pistol")
	g.durability = 0.0
	var p := profile_with(g)
	p.credits = 39
	check(p.repair(g) == 0 and p.credits == 39 and g.durability == 0.0 and g.max_durability == 600.0, "too few credits: no change")
	p.credits = 1000
	var full := stack(&"smg")
	p.stash.auto_place(full)
	check(p.repair(full) == 0 and p.credits == 1000 and full.max_durability == 800.0, "a full item is not repaired, no max lost")
	var loose := stack(&"rifle")
	loose.durability = 0.0
	p.loadout.auto_place(loose)
	check(p.repair(loose) == 0 and loose.durability == 0.0, "only stash items are repaired")
	var ammo := stack(&"ammo", 5)
	p.stash.auto_place(ammo)
	check(p.repair(ammo) == 0, "an item without durability cannot be repaired")


func test_sell_value_scales_with_durability() -> void:
	var g := stack(&"pistol") # 200 -> 120 at full
	check(Profile.sell_price(g) == 80, "full durability sells for 80")
	g.durability = 300.0
	check(Profile.sell_price(g) == 40, "half durability sells for 40")
	g.durability = 0.0
	check(Profile.sell_price(g) == 0, "a broken gun sells for 0")
	var r := stack(&"rifle")
	r.max_durability = 400.0 # repaired down to 50%
	r.durability = 400.0
	check(Profile.sell_price(r) == 140, "scaled by durability over the ORIGINAL max: 280 x 0.5 = 140")
	var p := profile_with(g)
	g.durability = 300.0
	check(p.sell(g) == 40 and p.credits == 540, "selling pays the scaled price")


func test_save_round_trip() -> void:
	_cleanup()
	var g := stack(&"rifle")
	g.durability = 123.0
	g.max_durability = 760.0
	var p := profile_with(g)
	p.save()
	var back := Profile.load_profile().stash.items()[0]
	check(back.durability == 123.0 and back.max_durability == 760.0, "gun durability and max survive save and load")
	_cleanup()


func test_old_save_loads_full_durability() -> void:
	_cleanup()
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"version": 2, "stash": [{"id":"smg","count":1,"x":0,"y":0,"rot":false}], "loadout": [], "pouch": [], "armor": {}}')
	f.close()
	var s := Profile.load_profile().stash.items()[0]
	check(s.durability == 800.0 and s.max_durability == 800.0, "a save without durability fields loads full")
	_cleanup()


## Real Level + one Player on the floor, carrying `gun_stack` in a real inventory. Returns {root, player, dirs}.
func make_world(gun_stack: ItemStack, id: StringName) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	player.inventory = Inventory.new()
	player.inventory.auto_place(gun_stack)
	player.inventory.auto_place(stack(&"ammo", 60))
	player.equip([GunRegistry.get_def(id)])
	var dirs := []
	player.shot_fired.connect(func(d: Vector2) -> void: dirs.append(d))
	await frames(2)
	return {"root": root_node, "player": player, "dirs": dirs}


func teardown(w: Dictionary) -> void:
	Input.action_release("fire")
	Sfx.sink = null
	w.root.queue_free()


func test_shot_wears_one_point() -> void:
	var g := stack(&"smg")
	var w := await make_world(g, &"smg")
	Input.action_press("fire")
	await frames(3)
	Input.action_release("fire")
	await frames(1)
	var shots: int = w.dirs.size()
	check(shots >= 1 and g.durability == 800.0 - shots, "each shot wears 1 point (%d shots, durability %f)" % [shots, g.durability])
	teardown(w)
	await frames(1)


func test_spread_widens_when_worn() -> void:
	var g := stack(&"smg")
	g.durability = 40.0 # 5%: x1.44
	var w := await make_world(g, &"smg")
	var p: Player = w.player
	# Deterministic (#317): the shot's spread comes through the player's spread_provider hook (N12), so record the
	# computed spread and fire the full +/- extremes instead of sampling randf_range.
	var spreads: Array[float] = []
	p.spread_provider = func(spread: float) -> float:
		spreads.append(spread)
		return spread if spreads.size() % 2 == 1 else -spread
	Input.action_press("fire")
	await frames(90)
	Input.action_release("fire")
	var widest := 0.0
	for d: Vector2 in w.dirs:
		widest = maxf(widest, absf(rad_to_deg(angle_difference(p.aim_angle, d.angle()))))
	check(w.dirs.size() >= 10, "fixture: fired a burst (%d)" % w.dirs.size())
	var base_spread := GunRegistry.get_def(&"smg").spread_deg
	var in_band := not spreads.is_empty()
	for sp in spreads: # wear drifts a little per shot (x1.44 at the start), so a band rather than one value
		in_band = in_band and sp > base_spread * 1.4 and sp <= base_spread * 1.5 + 0.001
	check(in_band, "computed spread is the base widened by ~x1.44 and never past x1.5 (%s)" % [spreads])
	check(widest > 1.5 and widest <= 1.5 * 1.5 + 0.01, "worn gun scatters past its base 1.5 deg but within x1.5 (got %f)" % widest)
	teardown(w)
	await frames(1)


func test_jam_at_zero() -> void:
	var g := stack(&"pistol")
	g.durability = 1.0
	var w := await make_world(g, &"pistol")
	var p: Player = w.player
	var sink: Array = []
	Sfx.sink = sink
	Input.action_press("fire")
	await frames(10)
	Input.action_release("fire")
	await frames(3)
	check(w.dirs.size() == 1 and g.durability == 0.0, "the last point of durability fires one shot")
	var ammo_before := p.ammo
	Input.action_press("fire")
	await frames(10)
	check(w.dirs.size() == 1 and p.ammo == ammo_before, "at 0 the gun jams: no shot, no ammo spent")
	check(sink.any(func(e: Dictionary) -> bool: return e.name == &"empty_click"), "a jam clicks")
	check(p.gun_jammed(), "the player reports the jam (HUD reads it)")
	Input.action_release("fire")
	g.durability = 100.0
	check(not p.gun_jammed(), "repaired, the jam clears")
	teardown(w)
	await frames(1)


func test_stash_screen_repair_button() -> void:
	var g := stack(&"pistol")
	g.durability = 300.0
	var prof := profile_with(g)
	Profile.current = prof
	var screen := StashScreen.new()
	root.add_child(screen)
	await process_frame
	var b := screen.repair_button(g)
	check(b != null and not b.disabled and b.text.contains("40"), "a worn gun gets a Repair row showing its price (%s)" % (b.text if b else "none"))
	prof.credits = 10
	screen.refresh_repairs()
	b = screen.repair_button(g)
	check(b != null and b.disabled and b.text.contains("40"), "with too few credits the button is disabled and still shows the price")
	prof.credits = 100
	screen.refresh_repairs()
	screen.repair_item(g)
	check(g.durability == 570.0 and prof.credits == 60, "pressing it repairs and charges")
	check(screen.repair_button(g) == null, "a repaired item leaves the list")
	screen.queue_free()
	await process_frame
	Profile.current = null
