extends SceneTree
## Headless workbench tests (#126). Run: godot --headless --path . -s tests/test_workbench.gd
## Saves to its own temp path, never the real profile. Exits 1 on any failed check.

const TMP := "user://test_workbench_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP
	_cleanup()
	test_recipes_balance()
	test_craft_removes_inputs_adds_output_and_survives_save()
	test_missing_inputs()
	test_unlock_levels()
	test_stash_only_inputs()
	test_full_stash_refuses_and_changes_nothing()
	test_freed_cells_let_a_full_stash_craft()
	test_atomic_when_output_does_not_fit()
	test_alloy_makes_three_medkits()
	test_ammo_merges_into_partial_stack()
	test_mid_output_failure_rolls_back()
	test_dry_run_copy_keeps_stack_state()
	test_panel()
	await test_panel_layout()
	_cleanup()
	print("workbench tests: %d checks, %d failed" % [_checks, _failures])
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


func add(p: Profile, id: StringName, n := 1) -> void:
	for i in n:
		var d := ItemRegistry.get_def(id)
		if d.stackable:
			p.stash.auto_place(stack(id, n))
			return
		p.stash.auto_place(stack(id))


func profile_at_level(level: int) -> Profile:
	var p := Profile.new()
	p.xp = Profile.xp_for_level(level)
	return p


func count(p: Profile, id: StringName) -> int:
	return Workbench.have(p, id)


func value_of(id: StringName, n: int) -> int:
	return ItemRegistry.get_def(id).value * n


func fill_with_alloy(p: Profile) -> void:
	while p.stash.auto_place(stack(&"alien_alloy")):
		pass


func test_recipes_balance() -> void:
	for r: Dictionary in Workbench.RECIPES:
		var inv := 0
		for pair in r.inputs:
			check(ItemRegistry.get_def(pair[0]) != null, "input %s exists" % pair[0])
			inv += value_of(pair[0], pair[1])
		var out := value_of(r.output, r.count)
		var label := "%s -> %d %s" % [str(r.inputs), r.count, r.output]
		check(ItemRegistry.get_def(r.output) != null, "output %s exists" % r.output)
		check(out <= inv, "%s: output %d <= input %d (no credits created)" % [label, out, inv])
		check(out * 100 > inv * Profile.SELL_PERCENT, "%s: output %d > 60%% of input %d" % [label, out, inv])


func test_craft_removes_inputs_adds_output_and_survives_save() -> void:
	var p := Profile.new()
	add(p, &"scrap", 3)
	add(p, &"frag", 1) # unrelated stash item stays
	var r: Dictionary = Workbench.RECIPES[1] # 2 scrap -> bandage
	check(Workbench.status(p, r) == Workbench.OK, "bandage recipe available with 3 scrap")
	check(Workbench.craft(p, r) == Workbench.OK, "craft succeeds")
	check(count(p, &"scrap") == 1, "exactly 2 scrap removed (1 left)")
	check(count(p, &"bandage") == 1, "1 bandage added")
	check(count(p, &"frag") == 1, "unrelated item untouched")
	var q := Profile.load_profile()
	check(count(q, &"scrap") == 1 and count(q, &"bandage") == 1 and count(q, &"frag") == 1, "result survives save and load")


func test_missing_inputs() -> void:
	var p := Profile.new()
	add(p, &"scrap", 1)
	var r: Dictionary = Workbench.RECIPES[0] # 2 scrap -> 60 ammo
	check(Workbench.status(p, r) == Workbench.MISSING, "1 scrap: missing")
	check(Workbench.craft(p, r) == Workbench.MISSING, "craft refused")
	check(count(p, &"scrap") == 1 and count(p, &"ammo") == 0, "nothing changed")
	var r3: Dictionary = Workbench.RECIPES[2] # 3 bandage + 1 scrap -> medkit
	var p3 := profile_at_level(3)
	add(p3, &"bandage", 2)
	add(p3, &"scrap", 1)
	check(Workbench.status(p3, r3) == Workbench.MISSING, "2 of 3 bandage: missing")


func test_unlock_levels() -> void:
	var frag: Dictionary = Workbench.RECIPES[3]
	var medkit: Dictionary = Workbench.RECIPES[2]
	check(Workbench.unlock_level(frag) == 2 and Workbench.unlock_level(medkit) == 3, "frag Lvl 2, medkit Lvl 3")
	var p := Profile.new() # level 1
	add(p, &"scrap", 3)
	check(Workbench.status(p, frag) == Workbench.LOCKED, "frag locked at level 1")
	check(Workbench.craft(p, frag) == Workbench.LOCKED and count(p, &"scrap") == 3, "locked craft changes nothing")
	p.xp = Profile.xp_for_level(2)
	check(Workbench.status(p, frag) == Workbench.OK, "frag unlocked at level 2")
	check(Workbench.unlock_level(Workbench.RECIPES[0]) == 1, "ammo recipe is level 1")


func test_stash_only_inputs() -> void:
	var p := Profile.new()
	p.loadout.auto_place(stack(&"scrap"))
	p.loadout.auto_place(stack(&"scrap"))
	p.pouch.auto_place(stack(&"scrap"))
	check(count(p, &"scrap") == 0, "scrap in loadout/pouch is not counted")
	check(Workbench.status(p, Workbench.RECIPES[0]) == Workbench.MISSING, "inputs outside the stash do not count")


func test_full_stash_refuses_and_changes_nothing() -> void:
	var p := profile_at_level(3)
	fill_with_alloy(p) # 2x2 alloys fill the 10x8 grid exactly
	check(p.stash.auto_place(stack(&"scrap")) == false, "stash is full")
	var snap := _snapshot(p)
	# removing one alloy frees 4 cells; 3 medkits (1x2 each) need 6
	check(Workbench.status(p, Workbench.RECIPES[4]) == Workbench.FULL, "3 medkits do not fit in one freed 2x2: FULL")
	check(Workbench.craft(p, Workbench.RECIPES[4]) == Workbench.FULL, "craft refused")
	check(_snapshot(p) == snap, "full stash: nothing changed")
	# 2 scrap in a full stash free 4 cells, so a 1x1 ammo stack still fits
	var q := Profile.new()
	fill_with_alloy(q)
	q.stash.remove(q.stash.items()[0])
	check(q.stash.auto_place(stack(&"scrap")) and q.stash.auto_place(stack(&"scrap")), "2 scrap fill the gap")
	check(Workbench.craft(q, Workbench.RECIPES[0]) == Workbench.OK and count(q, &"ammo") == 60, "ammo fits in the freed cells")


func test_freed_cells_let_a_full_stash_craft() -> void:
	var p := profile_at_level(3)
	fill_with_alloy(p)
	# alloy -> 3 medkits needs 6 cells. Free a second alloy to make room (8 cells) and the first recipe still takes one.
	var extra: ItemStack = p.stash.items()[1]
	p.stash.remove(extra)
	check(Workbench.craft(p, Workbench.RECIPES[4]) == Workbench.OK, "with one free 2x2 plus the freed alloy cells, 3 medkits fit")
	check(count(p, &"medkit") == 3 and count(p, &"alien_alloy") == 18, "alloy 20 -> 18 (one removed by hand, one consumed), 3 medkits")


func test_atomic_when_output_does_not_fit() -> void:
	var p := profile_at_level(3)
	fill_with_alloy(p)
	var snap := _snapshot(p)
	var r: Dictionary = Workbench.RECIPES[4]
	check(Workbench.craft(p, r) == Workbench.FULL, "refused when the output does not fit")
	check(_snapshot(p) == snap, "inputs not consumed, positions unchanged")


func test_alloy_makes_three_medkits() -> void:
	var p := profile_at_level(3)
	add(p, &"alien_alloy", 1)
	check(Workbench.craft(p, Workbench.RECIPES[4]) == Workbench.OK, "alloy crafts")
	check(count(p, &"alien_alloy") == 0 and count(p, &"medkit") == 3, "1 alloy -> 3 medkits")
	# medkit recipe from bandages
	add(p, &"bandage", 3)
	add(p, &"scrap", 1)
	check(Workbench.craft(p, Workbench.RECIPES[2]) == Workbench.OK, "3 bandage + 1 scrap crafts")
	check(count(p, &"bandage") == 0 and count(p, &"scrap") == 0 and count(p, &"medkit") == 4, "inputs gone, 4 medkits")


func test_ammo_merges_into_partial_stack() -> void:
	var p := Profile.new()
	p.stash.auto_place(stack(&"ammo", 30))
	add(p, &"scrap", 2)
	check(Workbench.craft(p, Workbench.RECIPES[0]) == Workbench.OK, "ammo crafts next to a partial stack")
	check(count(p, &"ammo") == 90, "30 + 60 = 90 rounds, none lost")


func test_panel() -> void:
	var p := Profile.new()
	add(p, &"scrap", 2)
	var panel := WorkbenchPanel.new()
	panel.setup(p)
	check("scrap 2/2" in panel.row(0).text, "row shows have/need: " + panel.row(0).text)
	check(not panel.row(0).disabled, "ammo row enabled with the inputs")
	check(panel.row(3).disabled and panel.row(3).text.begins_with("Lvl 2"), "frag row locked, shows Lvl 2: " + panel.row(3).text)
	check(panel.row(2).disabled and "bandage 0/3" in panel.row(2).text, "medkit row disabled: " + panel.row(2).text)
	panel.row(0).pressed.emit()
	check(count(p, &"ammo") == 60 and count(p, &"scrap") == 0, "pressing the row crafts")
	check(panel.row(0).disabled and "scrap 0/2" in panel.row(0).text, "row disables and updates after")
	panel.free()


func test_mid_output_failure_rolls_back() -> void:
	var p := profile_at_level(3)
	add(p, &"alien_alloy", 1)
	p.stash.auto_place(stack(&"ammo", 30))
	var gun := stack(&"rifle")
	gun.durability = 12.0
	gun.max_durability = 20.0
	p.stash.auto_place(gun)
	var snap := _snapshot(p)
	var rows := p.stash.items().size()
	Workbench.fail_output_at = 2 # the third of the three medkits fails after two were already placed
	var res := Workbench.craft(p, Workbench.RECIPES[4])
	Workbench.fail_output_at = -1
	check(res == Workbench.FULL, "forced failure reports FULL")
	check(_snapshot(p) == snap and p.stash.items().size() == rows, "stash exactly as before: alloy back, no medkits left behind")
	check(count(p, &"medkit") == 0 and count(p, &"alien_alloy") == 1, "no half-crafted output")
	check(gun.durability == 12.0 and gun.owner_inventory == p.stash, "unrelated stack state kept")
	check(Workbench.craft(p, Workbench.RECIPES[4]) == Workbench.OK and count(p, &"medkit") == 3, "crafting works again afterwards")
	# merged ammo is restored too
	var q := Profile.new()
	q.stash.auto_place(stack(&"ammo", 30))
	add(q, &"scrap", 2)
	Workbench.fail_output_at = 0
	Workbench.craft(q, Workbench.RECIPES[0])
	Workbench.fail_output_at = -1
	check(count(q, &"ammo") == 30 and count(q, &"scrap") == 2, "ammo stack count and scrap restored")


func test_dry_run_copy_keeps_stack_state() -> void:
	var p := Profile.new()
	var gun := stack(&"rifle")
	gun.durability = 7.0
	gun.max_durability = 18.0
	gun.mag = 3
	p.stash.auto_place(gun)
	var c := Workbench._copy(p.stash)
	var d: ItemStack = c.items()[0]
	check(d.durability == 7.0 and d.max_durability == 18.0 and d.mag == 3 and d.pos == gun.pos, "dry-run copy keeps durability, mag and place")


func test_panel_layout() -> void:
	var s: StashScreen = load("res://scenes/stash_screen.tscn").instantiate()
	Profile.current = Profile.new()
	await process_frame # the tree is not up inside _initialize
	root.add_child(s)
	var bench: Button
	var trader: Button
	for b in s.find_children("*", "Button", true, false):
		if b.text == "Workbench":
			bench = b
		elif b.text == "Trader":
			trader = b
	var panel: WorkbenchPanel
	for c in s.get_children():
		if c is WorkbenchPanel:
			panel = c
	check(not panel.visible, "panel starts closed")
	bench.button_pressed = true
	check(panel.visible, "Workbench button opens the panel")
	var pr := Rect2(panel.global_position, panel.size)
	var n := 0
	for c in s.find_children("*", "Control", true, false):
		if c is StashScreen.GridView or c is StashScreen.ArmorSlotView:
			n += 1
			check(not pr.intersects(Rect2(c.global_position, c.size)), "panel overlaps no grid or armor slot (%s)" % c.get_class())
	check(n >= 7, "found stash, loadout, pouch and 4 armor rects (%d)" % n)
	check(Rect2(Vector2.ZERO, Vector2(640, 360)).encloses(pr), "panel is on screen")
	for i in Workbench.RECIPES.size(): # every row, locked or not, fits its button in the project font (#56)
		var b := panel.row(i)
		check(pr.encloses(Rect2(b.global_position, b.size)), "row %d stays inside the panel (%s)" % [i, b.size])
		var font := b.get_theme_font("font")
		var fs := b.get_theme_font_size("font_size")
		for line in b.text.split("\n"):
			var w := font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			check(w <= b.size.x - 8.0, "row %d line fits: \"%s\" is %.0f px of %.0f" % [i, line, w, b.size.x])
		var locked := panel.row_text(Workbench.RECIPES[i]) # the "Lvl N" variant is the widest
		check(locked.split("\n").size() == 2, "row %d text has two lines" % i)
	trader.button_pressed = true
	check(not panel.visible and not bench.button_pressed, "opening Trader closes the Workbench")
	bench.button_pressed = true
	check(panel.visible and not trader.button_pressed, "opening Workbench closes the Trader")
	s.free()
	Profile.current = null


func _snapshot(p: Profile) -> Array:
	var out := []
	for s in p.stash.items():
		out.append([str(s.def.id), s.count, s.pos, s.rotated])
	out.sort()
	return out
