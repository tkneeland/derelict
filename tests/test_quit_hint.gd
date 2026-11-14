extends SceneTree
## Discoverable quit (#186): the stash screen has a Quit button that saves the profile and takes the Esc menu's
## quit_to_desktop path (a PauseMenu spy stands in so the test does not quit), plus an "Esc: menu" hint; the raid
## HUD has the same hint, gated like the debug controls hints. Run: godot --headless --path . -s tests/test_quit_hint.gd

const SAVE := "user://test_quit_hint_tmp.json"

var _failures := 0
var _checks := 0


class SpyMenu extends PauseMenu:
	var quits := 0
	var saved_credits_at_quit := -1 # what was on disk at the moment quit_to_desktop ran

	func quit_to_desktop() -> void:
		quits += 1
		saved_credits_at_quit = Profile.load_profile().credits if FileAccess.file_exists(SAVE) else -1


func _initialize() -> void:
	await process_frame
	await test_quit_button_saves_then_quits()
	await test_stash_esc_hint()
	await test_stash_pad_reaches_quit()
	await test_hud_esc_hint()
	print("quit hint tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func find_label(n: Node, text: String) -> Label:
	if n is Label and n.text == text:
		return n
	for c in n.get_children():
		var l := find_label(c, text)
		if l != null:
			return l
	return null


func make_stash() -> Control:
	Profile.save_path = SAVE
	Profile.current = Profile.new()
	var screen: Control = load("res://scenes/stash_screen.tscn").instantiate()
	root.add_child(screen)
	await process_frame
	await process_frame
	return screen


func cleanup(screen: Node) -> void:
	screen.free()
	Profile.current = null
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func test_quit_button_saves_then_quits() -> void:
	var screen := await make_stash()
	var spy := SpyMenu.new()
	screen.add_child(spy)
	screen.pause_menu = spy
	var btn: Button = screen.quit_btn
	check(btn != null and btn.text == "Quit" and btn.is_visible_in_tree(), "the stash screen has a visible Quit button")
	screen.profile.credits = 1234
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE)) # the screen may have saved on open; start clean
	btn.pressed.emit()
	check(spy.quits == 1, "pressing Quit calls the Esc menu's quit_to_desktop once")
	check(spy.saved_credits_at_quit == 1234, "the profile was already saved when quit_to_desktop ran")
	cleanup(screen)


func test_stash_esc_hint() -> void:
	var screen := await make_stash()
	var l := find_label(screen, "Esc: menu")
	check(l != null and l.is_visible_in_tree(), "the stash screen shows the 'Esc: menu' hint")
	if l != null:
		var r := l.get_global_rect()
		check(r.position.x >= 0.0 and r.end.x <= 640.0 and r.end.y <= 360.0, "the stash hint %s fits 640x360" % r)
		check(not r.intersects((screen.quit_btn as Button).get_global_rect()), "the hint does not overlap the Quit button")
	cleanup(screen)


func test_stash_pad_reaches_quit() -> void:
	var screen := await make_stash()
	var spy := SpyMenu.new()
	screen.add_child(spy)
	screen.pause_menu = spy
	var btn: Button = screen.quit_btn
	check(btn in screen._pad_nav, "Quit is in the pad focus set")
	check(screen._pad_nav[0] != btn, "Quit does not take the initial pad focus")
	btn.focus_mode = Control.FOCUS_ALL # what _apply_device does for every _pad_nav control while the pad is active
	btn.grab_focus()
	check(btn.has_focus() and btn.is_visible_in_tree(), "Quit can take pad focus, so A (ui_accept) presses it")
	cleanup(screen)


func test_hud_esc_hint() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await physics_frame
	var hud: Node = main.get_node("HUD")
	var l := find_label(hud, "Esc: menu")
	check(l != null, "the raid HUD has the 'Esc: menu' hint")
	if l != null:
		var dbg := root.get_node_or_null("/root/Debug")
		check(dbg != null, "the Debug autoload exists")
		if dbg != null:
			var old: bool = dbg.enabled
			dbg.enabled = true
			hud._process(0.0)
			check(l.visible == OS.is_debug_build(), "the HUD hint shows with the debug controls hints (debug build + gate on)")
			dbg.enabled = false
			hud._process(0.0)
			check(not l.visible, "the HUD hint is hidden with the gate off, like the controls hints")
			if OS.is_debug_build():
				dbg.enabled = true
				hud._player = null # no player: the hint must still update
				hud._process(0.0)
				check(l.visible, "the HUD hint updates even with no player")
			dbg.enabled = old
		var w := ThemeDB.fallback_font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
		check(l.position.x + w <= 640.0 and l.position.y + 12.0 <= 360.0, "the HUD hint fits 640x360")
	main.queue_free()
	await process_frame
