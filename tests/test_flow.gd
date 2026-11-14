extends SceneTree
## Headless game-flow tests (#40). Run: godot --headless --path . -s tests/test_flow.gd
## Saves to a temp path, never the real user://profile.json. Exits 1 on any failed check.

const TMP := "user://test_flow_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP
	_cleanup()
	test_boot_routing()
	test_flag_round_trips_and_defaults_false()
	test_abandoned_raid_is_a_death()
	test_flag_cleared_on_extract()
	test_flag_cleared_on_death()
	test_normal_boot_changes_nothing()
	test_undock_hint_flag_round_trips()
	await test_hub_no_raid_start()
	_cleanup()
	print("flow tests: %d checks, %d failed" % [_checks, _failures])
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


func count_id(inv: Inventory, id: StringName) -> int:
	var n := 0
	for s in inv.items():
		if s.def.id == id:
			n += s.count
	return n


func test_boot_routing() -> void:
	check(Boot.route(true) == "res://scenes/space_map.tscn", "saved profile with the tutorial done boots into space")
	check(Boot.route(true, false) == "res://scenes/stash_screen.tscn", "saved profile with the tutorial pending boots to the stash screen")
	check(Boot.route(false) == "res://scenes/main.tscn", "first launch goes straight into a raid")
	check(Boot.profile_path_for("headless") == "user://profile_headless.json", "headless runs use their own profile, never the player's")
	check(Boot.profile_path_for("macOS") == Profile.save_path, "windowed runs keep the normal profile path")


func test_flag_round_trips_and_defaults_false() -> void:
	_cleanup()
	var p := Profile.new()
	check(not p.raid_in_progress, "new profile has no raid in progress")
	p.mark_raid_started()
	check(Profile.load_profile().raid_in_progress, "raid in progress is saved")
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"version":1,"stash":[],"loadout":[],"pouch":[]}')
	f.close()
	check(not Profile.load_profile().raid_in_progress, "a v1 file without the flag loads as false")


func test_abandoned_raid_is_a_death() -> void:
	_cleanup()
	var p := Profile.new()
	p.stash.place(stack(&"scrap"), Vector2i(0, 0))
	p.loadout.place(stack(&"rifle"), Vector2i(0, 0))
	p.pouch.place(stack(&"medkit"), Vector2i(0, 0))
	p.mark_raid_started() # ...then the window is closed
	var next := Profile.load_profile() # next launch
	check(next.resolve_abandoned_raid(), "an in-progress raid is resolved on the next launch")
	check(next.loadout.items().is_empty(), "abandoned raid loses the loadout")
	check(count_id(next.pouch, &"medkit") == 1, "abandoned raid keeps the pouch")
	check(count_id(next.stash, &"scrap") == 1, "abandoned raid keeps the stash")
	var again := Profile.load_profile()
	check(not again.raid_in_progress and again.loadout.items().is_empty(), "resolution was saved and cleared the flag")
	check(not again.resolve_abandoned_raid(), "a second boot resolves nothing")


func test_flag_cleared_on_extract() -> void:
	_cleanup()
	var p := Profile.new()
	p.loadout.place(stack(&"rifle"), Vector2i(0, 0))
	p.mark_raid_started()
	p.apply_extract()
	check(not Profile.load_profile().raid_in_progress, "extract clears the flag in the same save")
	check(count_id(Profile.load_profile().stash, &"rifle") == 1, "extract still banks the loot")


func test_flag_cleared_on_death() -> void:
	_cleanup()
	var p := Profile.new()
	p.loadout.place(stack(&"rifle"), Vector2i(0, 0))
	p.mark_raid_started()
	p.apply_death()
	var q := Profile.load_profile()
	check(not q.raid_in_progress and q.loadout.items().is_empty(), "death clears the flag and the loadout in one save")


func test_normal_boot_changes_nothing() -> void:
	_cleanup()
	var p := Profile.new()
	p.loadout.place(stack(&"rifle"), Vector2i(0, 0))
	p.save()
	var q := Profile.load_profile()
	check(not q.resolve_abandoned_raid() and count_id(q.loadout, &"rifle") == 1, "no raid in progress leaves the loadout alone")


func test_undock_hint_flag_round_trips() -> void:
	_cleanup()
	var p := Profile.new()
	check(not p.undock_hint_seen, "a new profile has not seen the first-undock hint (#203)")
	p.mark_undock_hint_seen()
	check(Profile.load_profile().undock_hint_seen, "the hint flag is saved the moment it is marked")
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"version":1,"stash":[],"loadout":[],"pouch":[]}')
	f.close()
	check(not Profile.load_profile().undock_hint_seen, "a save from before the hint loads as unseen")


## #199: past the tutorial the stash cannot start a raid (button hidden, Enter inert); Undock stays.
func test_hub_no_raid_start() -> void:
	check(not StashScreen.raid_start_allowed(true, false), "past the tutorial, release build: no direct raid start")
	check(StashScreen.raid_start_allowed(false, false), "guided first raid still starts from the stash")
	check(StashScreen.raid_start_allowed(true, true), "debug still starts a raid")
	Profile.current = Profile.new()
	Profile.current.tutorial_done = true
	var s := StashScreen.new()
	root.add_child(s)
	await process_frame
	var buttons := s.get_children().filter(func(n: Node) -> bool: return n is Button)
	var raid_btn: Button = buttons.filter(func(b: Button) -> bool: return b.text == "Start Raid")[0]
	var undock_btn: Button = buttons.filter(func(b: Button) -> bool: return b.text == "Undock")[0]
	check(undock_btn.visible, "Undock is shown")
	check(raid_btn.visible == DebugGate.on(), "Start Raid button visible only in debug when past the tutorial")
	if not DebugGate.on():
		var ev := InputEventKey.new()
		ev.keycode = KEY_ENTER
		ev.pressed = true
		s._unhandled_key_input(ev)
		check(current_scene == null, "Enter does not start a raid past the tutorial")
	s.queue_free()
