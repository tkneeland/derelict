extends SceneTree
## Headless pad tests for the pause menu (#318): focus on open and on page rebuilds, d-pad rows, A, B and Start,
## slider and checkbox control, device switching. Run: godot --headless --path . -s tests/test_pause_pad.gd.
## Events go through Input.parse_input_event so they reach the GUI like real ones.

const TMP := "user://test_pause_pad_settings.cfg"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_open_focus_follows_device()
	await test_main_page_navigation()
	await test_settings_page()
	await test_device_switch_while_open()
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	print("pause pad tests: %d checks, %d failed" % [_checks, _failures])
	Input.flush_buffered_events()
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func pad_tap(b: JoyButton) -> void:
	for pressed in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = 0
		e.button_index = b
		e.pressed = pressed
		_send(e)


func use_pad() -> void:
	pad_tap(JOY_BUTTON_GUIDE)


func use_keyboard() -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_SHIFT
		e.physical_keycode = KEY_SHIFT
		e.pressed = pressed
		_send(e)


func settle() -> void:
	await process_frame
	await process_frame


func make_menu() -> PauseMenu:
	var s: Node = (load("res://scripts/settings.gd") as GDScript).new()
	s.path = TMP
	var m := PauseMenu.new()
	m.settings = s
	root.add_child(m)
	root.add_child(s)
	return m


func focus() -> Control:
	return root.gui_get_focus_owner()


func focus_ok(m: PauseMenu) -> bool:
	var f := focus()
	return f != null and is_instance_valid(f) and f.is_inside_tree() and m.is_ancestor_of(f)


func free_menu(m: PauseMenu) -> void:
	m.close()
	m.settings.queue_free()
	m.queue_free()
	await settle()


func test_open_focus_follows_device() -> void:
	use_keyboard()
	var m := make_menu()
	await settle()
	m.open()
	await settle()
	check(focus() == null, "keyboard/mouse: open() does not force focus")
	m.close()
	use_pad()
	m.open()
	await settle()
	check(focus() is Button and (focus() as Button).text == "Resume", "pad: open() focuses Resume")
	await free_menu(m)


func test_main_page_navigation() -> void:
	use_pad()
	var m := make_menu()
	await settle()
	m.open()
	await settle()
	pad_tap(JOY_BUTTON_DPAD_DOWN)
	pad_tap(JOY_BUTTON_DPAD_DOWN)
	await settle()
	check(focus() is Button and (focus() as Button).text == "Controls", "d-pad down x2 reaches Controls")
	pad_tap(JOY_BUTTON_A)
	await settle()
	check(m._page == "controls", "A opens the Controls page")
	check(focus_ok(m) and (focus() as Button).text == "Back", "Controls page focuses Back, a live control")
	pad_tap(JOY_BUTTON_B)
	await settle()
	check(m.is_open and m._page == "main", "B returns to the main page")
	check(focus_ok(m), "focus is live after the rebuild")
	pad_tap(JOY_BUTTON_B)
	await settle()
	check(not m.is_open, "a second B closes the menu")
	await free_menu(m)


func test_settings_page() -> void:
	use_pad()
	var m := make_menu()
	await settle()
	m.open()
	await settle()
	pad_tap(JOY_BUTTON_DPAD_DOWN)
	pad_tap(JOY_BUTTON_A)
	await settle()
	check(m._page == "settings", "A on Settings opens it")
	check(focus() is HSlider, "the first Settings control (a slider) has focus")
	var top: float = m.settings.master # the default sits at the slider's maximum, so step down first
	pad_tap(JOY_BUTTON_DPAD_LEFT)
	await settle()
	var lowered: float = m.settings.master
	check(lowered < top, "d-pad left lowers the focused slider and the Settings field")
	pad_tap(JOY_BUTTON_DPAD_RIGHT)
	await settle()
	check(m.settings.master > lowered, "d-pad right raises the focused slider and the Settings field")
	# four sliders, then Fullscreen and Integer scale; the last checkbox is the harmless one
	for i in 6:
		pad_tap(JOY_BUTTON_DPAD_DOWN)
	await settle()
	check(focus() is CheckBox and (focus() as CheckBox).text == "Show damage numbers", "d-pad down reaches a checkbox")
	var dn: bool = m.settings.damage_numbers
	pad_tap(JOY_BUTTON_A)
	await settle()
	check(m.settings.damage_numbers != dn, "A on a checkbox flips its setting")
	await free_menu(m)


func test_device_switch_while_open() -> void:
	use_pad()
	var m := make_menu()
	await settle()
	m.open()
	await settle()
	check(focus_ok(m), "pad: focus held")
	use_keyboard()
	await settle()
	check(focus() == null, "switching to keyboard/mouse releases the grabbed focus")
	use_pad()
	await settle()
	check(focus_ok(m) and (focus() as Button).text == "Resume", "switching back to the pad re-grabs focus")
	await free_menu(m)
