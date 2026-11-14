extends SceneTree
## Headless tests for the weapon bar and mouse-wheel switching (#59).
## Run: godot --headless --path . -s tests/test_weapon_bar.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const STASH_SCENE := preload("res://scenes/stash_screen.tscn")
const T := Level.TILE
const TMP_PROFILE := "user://test_weapon_bar_profile.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_wheel_wraps_forward_and_back()
	await test_wheel_skips_empty_slots()
	await test_wheel_edge_cases()
	await test_wheel_follows_switch_rules()
	await test_bar_text_matches_guns()
	await test_bar_follows_mid_raid_pickup()
	await test_bar_highlight_and_dim()
	await test_wheel_debounce_and_pan_gesture()
	await test_real_input_pipeline()
	await test_bar_placement_in_main()
	await test_stash_hint()
	print("weapon bar tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func gun(id: StringName) -> GunDef:
	return GunRegistry.get_def(id)


func make_player(loadout: Array) -> Player:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	player.equip(loadout)
	await frames(2)
	return player


func free_player(p: Player) -> void:
	p.get_parent().queue_free()
	await frames(1)


func wheel_event(button: int) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = true
	e.position = Vector2(320, 180)
	e.global_position = e.position
	return e


func send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func press_action(action: StringName) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	send(e)
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	send(up)


func test_wheel_wraps_forward_and_back() -> void:
	var p := await make_player([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	var seen := []
	for i in 3:
		p.cycle_slot(1)
		seen.append(p.slot)
	check(seen == [1, 2, 0], "V1: next x3 from slot 0 goes 1, 2, 0 (got %s)" % [seen])
	p.cycle_slot(-1)
	check(p.slot == 2, "V1b: previous from slot 0 wraps to slot 2")
	await free_player(p)


func test_wheel_skips_empty_slots() -> void:
	var p := await make_player([gun(&"pistol"), gun(&"rifle")])
	p.select_slot(1)
	p.cycle_slot(1)
	check(p.slot == 0, "V2: next from the last held gun wraps to 0, not the empty slot 2")
	p.cycle_slot(-1)
	check(p.slot == 1, "V2: previous from slot 0 lands on the last held gun, never slot 2")
	await free_player(p)


func test_wheel_edge_cases() -> void:
	var p := await make_player([gun(&"smg")])
	p.cycle_slot(1)
	p.cycle_slot(-1)
	check(p.slot == 0 and not p.switching, "V2b: one gun, the wheel does nothing")
	await free_player(p)
	p = await make_player([])
	p.cycle_slot(1)
	check(p.slot == 0 and not p.switching, "V2b: no guns, the wheel does nothing")
	await free_player(p)


func test_wheel_follows_switch_rules() -> void:
	var p := await make_player([gun(&"pistol"), gun(&"smg")])
	p.ammo = 1
	p.reloading = true
	p.cycle_slot(1)
	check(not p.reloading and p.switching and p.slot == 1, "V2c: a wheel step cancels a reload and starts the switch timer")
	await free_player(p)


func expected_text(p: Player, i: int) -> String:
	if i < p.guns.size():
		var g := p.guns[i]
		return "%d %s %d/%d" % [i + 1, ItemRegistry.get_def(g.id).short, p.mag(i), g.magazine_size]
	return "%d -" % (i + 1)


func text_matches(p: Player) -> bool:
	for i in Player.MAX_SLOTS:
		if WeaponBar.slot_text(p, i) != expected_text(p, i):
			return false
	return true


func test_bar_text_matches_guns() -> void:
	var loadouts := [[], [gun(&"smg")], [gun(&"pistol"), gun(&"rifle")], [gun(&"pistol"), gun(&"smg"), gun(&"rifle")]]
	for l in loadouts:
		var p := await make_player(l)
		check(text_matches(p), "V4: bar text matches guns for %d guns" % l.size())
		if not l.is_empty():
			p.ammo = 7
			check(text_matches(p), "V4: bar text follows the magazine after firing")
			check(WeaponBar.slot_text(p, 0).ends_with(" 7/%d" % p.guns[0].magazine_size), "V4: slot 1 shows 7 rounds")
		await free_player(p)
	var p2 := await make_player([gun(&"pistol")])
	check(WeaponBar.slot_text(p2, 0) == "1 PST 12/12", "V4: pistol cell reads '1 PST 12/12' (got '%s')" % WeaponBar.slot_text(p2, 0))
	check(WeaponBar.slot_text(p2, 2) == "3 -", "V4: empty cell reads '3 -'")
	await free_player(p2)


func test_bar_follows_mid_raid_pickup() -> void:
	var p := await make_player([])
	p.equip([gun(&"smg")])
	p.sync_guns([gun(&"pistol"), gun(&"smg")])
	check(text_matches(p) and WeaponBar.slot_state(p, 1) == WeaponBar.CURRENT, "V4c: pistol picked up, smg stays current")
	p.sync_guns([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	check(text_matches(p) and WeaponBar.slot_state(p, 1) == WeaponBar.CURRENT, "V4c: rifle picked up, smg stays current")
	await free_player(p)


func test_bar_highlight_and_dim() -> void:
	var loadouts := [[], [gun(&"smg")], [gun(&"pistol"), gun(&"rifle")], [gun(&"pistol"), gun(&"smg"), gun(&"rifle")]]
	for l in loadouts:
		var p := await make_player(l)
		for s in maxi(l.size(), 1):
			p.select_slot(s)
			var ok := true
			for i in Player.MAX_SLOTS:
				var want := WeaponBar.EMPTY
				if i < l.size():
					want = WeaponBar.CURRENT if i == p.slot else WeaponBar.HELD
				ok = ok and WeaponBar.slot_state(p, i) == want
			check(ok, "V4b: %d guns, slot %d: highlight on the gun in hand, empty slots dimmed" % [l.size(), s])
		await free_player(p)


func test_wheel_debounce_and_pan_gesture() -> void:
	var p := await make_player([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	p._unhandled_input(wheel_event(MOUSE_BUTTON_WHEEL_DOWN))
	p._unhandled_input(wheel_event(MOUSE_BUTTON_WHEEL_DOWN))
	check(p.slot == 1, "V3b: two wheel events back to back make one step (slot %d)" % p.slot)
	await create_timer(0.2).timeout
	p._unhandled_input(wheel_event(MOUSE_BUTTON_WHEEL_DOWN))
	check(p.slot == 2, "V3b: after the repeat window another step lands")
	await free_player(p)

	p = await make_player([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	var pan := InputEventPanGesture.new()
	pan.delta = Vector2(0, 0.4)
	p._unhandled_input(pan)
	p._unhandled_input(pan)
	check(p.slot == 0, "V3e: a 0.8 pan does not step yet")
	await create_timer(0.2).timeout
	p._unhandled_input(pan)
	check(p.slot == 1, "V3e: pan reaching 1.2 steps once (slot %d)" % p.slot)
	# Momentum tail (review): deltas right after a pan step are dropped, so a flick steps once.
	for k in 5:
		p._unhandled_input(pan)
	check(p.slot == 1, "V3e: momentum right after a pan step is dropped (slot %d)" % p.slot)
	var back := InputEventPanGesture.new()
	back.delta = Vector2(0, -1.0)
	await create_timer(0.35).timeout
	p._unhandled_input(back)
	check(p.slot == 0, "V3e: an upward pan steps back (slot %d)" % p.slot)
	await create_timer(0.35).timeout
	p._unhandled_input(pan)
	await create_timer(0.4).timeout
	p._unhandled_input(pan)
	check(p.slot == 0, "V3e: a stale partial pan is forgotten (slot %d)" % p.slot)
	await free_player(p)


var _old_profile_path := ""
var _old_profile: Profile


## Instances main with a temp profile holding the default (fresh) loadout, so no machine profile leaks in (#168).
## Pair with restore_profile() once the test is done with main.
func load_main() -> Node:
	_old_profile_path = Profile.save_path
	_old_profile = Profile.current
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	Profile.current.save()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(10)
	return main


## Undoes load_main()'s profile redirect and deletes the temp file (#168).
func restore_profile() -> void:
	Profile.current = _old_profile
	Profile.save_path = _old_profile_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))


func test_real_input_pipeline() -> void:
	root.get_node("/root/Debug").enabled = true # debug builds with no gun carried start with all three (#119 made the gate opt-in)
	var main := await load_main()
	var player: Player = main.get_node("Player")
	check(player.guns.size() == 3 and player.slot == 0, "V3: main starts with three guns, slot 0 (%d guns)" % player.guns.size())
	send(wheel_event(MOUSE_BUTTON_WHEEL_DOWN))
	await frames(2)
	check(player.slot == 1, "V3: wheel down through the viewport selects slot 1 (slot %d)" % player.slot)
	await create_timer(0.2).timeout
	send(wheel_event(MOUSE_BUTTON_WHEEL_UP))
	await frames(2)
	check(player.slot == 0, "V3: wheel up selects slot 0 (slot %d)" % player.slot)
	press_action(&"weapon_3")
	await frames(2)
	check(player.slot == 2, "V3c: key 3 still selects slot 2 (slot %d)" % player.slot)

	# V3d: with the loot / bag panel open the wheel does not switch, the keys still do.
	var looting: Looting = null
	for n in main.get_children():
		if n is Looting:
			looting = n
	check(looting != null and looting.open_bag(), "V3d: the bag panel opens")
	if looting != null:
		player.select_slot(0)
		await create_timer(0.2).timeout
		await frames(2)
		send(wheel_event(MOUSE_BUTTON_WHEEL_DOWN))
		await frames(2)
		check(player.slot == 0, "V3d: wheel does nothing while the panel is open (slot %d)" % player.slot)
		press_action(&"weapon_2")
		await frames(2)
		check(player.slot == 1, "V3d: key 2 still switches while the panel is open (slot %d)" % player.slot)
		looting.close_bag()
		await create_timer(0.2).timeout
		send(wheel_event(MOUSE_BUTTON_WHEEL_DOWN))
		await frames(2)
		check(player.slot == 2, "V3d: the wheel works again once the panel closes (slot %d)" % player.slot)
	main.queue_free()
	restore_profile()
	root.get_node("/root/Debug").enabled = OS.is_debug_build() and "--dev" in OS.get_cmdline_user_args()
	await frames(2)


func test_bar_placement_in_main() -> void:
	var main := await load_main()
	var hud: Node = main.get_node("HUD")
	var bars := hud.get_children().filter(func(n: Node) -> bool: return n is WeaponBar)
	check(bars.size() == 1, "V5: the HUD has exactly one WeaponBar")
	if bars.size() == 1:
		var bar: WeaponBar = bars[0]
		check(bar.mouse_filter == Control.MOUSE_FILTER_IGNORE, "V5: the bar ignores the mouse")
		check(bar.get_index() < hud.get_node("Crosshair").get_index(), "V5: the bar draws below the crosshair")
	var vp := Vector2(640, 360)
	var u := WeaponBar.cell_rect(0, vp)
	for i in range(1, Player.MAX_SLOTS):
		u = u.merge(WeaponBar.cell_rect(i, vp))
	check(absf(u.get_center().x - vp.x / 2.0) <= 1.0, "V5: the bar is horizontally centred")
	check(u.end.y >= vp.y - 12.0 and Rect2(Vector2.ZERO, vp).encloses(u), "V5: the bar sits at the bottom, inside the viewport")
	check(not u.intersects(Rect2((vp.x - 160) / 2.0, vp.y - 72, 160, 18)), "V5: the bar clears the extract bar")
	main.queue_free()
	restore_profile()
	await frames(2)


func test_stash_hint() -> void:
	var old_path := Profile.save_path
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	var s: StashScreen = STASH_SCENE.instantiate()
	root.add_child(s)
	await frames(2)
	check(s._hint != null and s._hint.text == StashScreen.LOADOUT_HINT, "V6: the stash screen has the hint label")
	check(StashScreen.LOADOUT_HINT == "Guns in your loadout are the guns you raid with.", "V6: hint text is the specified sentence")
	var screen := Rect2(0, 0, 640, 360)
	var r := s._hint.get_global_rect()
	check(s._hint.is_visible_in_tree() and screen.encloses(r), "V6: the hint is visible and on screen (%s)" % [r])
	var clear := true
	for c in s.get_children():
		var other := c as Control
		if other == null or other == s._hint or not other.is_visible_in_tree():
			continue
		var solid := other is Button or other is StashScreen.GridView or other is ProgressBar \
				or (other is Label and (other as Label).text != "")
		if solid and r.intersects(other.get_global_rect()):
			clear = false
			print("V6 overlap: %s %s" % [other, other.get_global_rect()])
	check(clear, "V6: the hint overlaps no button, grid, label or bar")
	s.queue_free()
	await frames(2)
	Profile.current = null
	Profile.save_path = old_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))
