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
	test_panel()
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


func _snapshot(p: Profile) -> Array:
	var out := []
	for s in p.stash.items():
		out.append([str(s.def.id), s.count, s.pos, s.rotated])
	out.sort()
	return out
