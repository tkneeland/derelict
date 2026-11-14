class_name PauseMenu
extends CanvasLayer
## Esc menu (#108): Resume, Settings, Controls, Quit to desktop. Raids are live, so in a raid this does NOT pause
## the tree: the simulation keeps running under the menu and the menu says so. It only opens the panel and releases
## the mouse (the Esc that opens it is the same one MouseCapture reacts to). In a debug build a "freeze" toggle
## truly pauses. On the stash screen there is no raid and nothing to pause.
## Esc while a loot panel or bag is open is consumed there first and never reaches this node.

const FONT := 8
## Controls page rows: [label, action]. Read-only; bindings come from the InputMap.
const CONTROL_ACTIONS := [
	["Move left", &"move_left"], ["Move right", &"move_right"], ["Move up (ladder)", &"move_up"],
	["Move down (ladder)", &"move_down"], ["Jump", &"jump"], ["Fire", &"fire"], ["Reload", &"reload"],
	["Heal (hold: pick)", &"use_med"], ["Throw (hold: pick)", &"throw_grenade"], ["Use item (no items yet)", &"use_item"],
	["Interact / loot", &"interact"],
	["Inventory", &"inventory"], ["Flashlight", &"flashlight"], ["Minimap", &"toggle_minimap"],
	["Screen shake", &"toggle_shake"], ["Ambience", &"toggle_ambience"],
	["SFX volume down", &"sfx_volume_down"], ["SFX volume up", &"sfx_volume_up"], ["Restart (result)", &"restart"],
]

## The raid this menu sits in, or null on the stash screen.
var raid: Raid
var settings: Node
var is_open := false

var _page := "main"
var _panel: PanelContainer
var _body: VBoxContainer
var _true_pause := false


## [label, binding text] rows for the controls page; Esc is listed too (fixed, not rebindable).
static func controls() -> Array:
	var rows := [["Menu / release mouse", "Esc"]]
	for r in CONTROL_ACTIONS:
		var parts: Array[String] = []
		if InputMap.has_action(r[1]):
			for e in InputMap.action_get_events(r[1]):
				var n := short_binding(e)
				if n != "" and not parts.has(n):
					parts.append(n)
		rows.append([r[0], " / ".join(parts) if not parts.is_empty() else "unbound"])
	return rows


## Short readable name for one input event (keys, mouse, pad) so the controls page fits 640x360.
static func short_binding(e: InputEvent) -> String:
	if e is InputEventKey:
		var k := e as InputEventKey
		var code: Key = k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
		return OS.get_keycode_string(code)
	if e is InputEventMouseButton:
		match (e as InputEventMouseButton).button_index:
			MOUSE_BUTTON_LEFT: return "Mouse L"
			MOUSE_BUTTON_RIGHT: return "Mouse R"
			MOUSE_BUTTON_MIDDLE: return "Mouse M"
			MOUSE_BUTTON_WHEEL_UP: return "Wheel Up"
			MOUSE_BUTTON_WHEEL_DOWN: return "Wheel Down"
		return "Mouse %d" % (e as InputEventMouseButton).button_index
	if e is InputEventJoypadButton:
		var names := {JOY_BUTTON_A: "A", JOY_BUTTON_B: "B", JOY_BUTTON_X: "X", JOY_BUTTON_Y: "Y",
				JOY_BUTTON_LEFT_SHOULDER: "LB", JOY_BUTTON_RIGHT_SHOULDER: "RB",
				JOY_BUTTON_BACK: "Back", JOY_BUTTON_START: "Start",
				JOY_BUTTON_LEFT_STICK: "L3", JOY_BUTTON_RIGHT_STICK: "R3",
				JOY_BUTTON_DPAD_UP: "D-Up", JOY_BUTTON_DPAD_DOWN: "D-Down",
				JOY_BUTTON_DPAD_LEFT: "D-Left", JOY_BUTTON_DPAD_RIGHT: "D-Right"}
		var b: int = (e as InputEventJoypadButton).button_index
		return "Pad " + String(names.get(b, str(b)))
	if e is InputEventJoypadMotion:
		match (e as InputEventJoypadMotion).axis:
			JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y: return "L Stick"
			JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y: return "R Stick"
			JOY_AXIS_TRIGGER_LEFT: return "LT"
			JOY_AXIS_TRIGGER_RIGHT: return "RT"
		return "Pad axis"
	return e.as_text().replace(" (Physical)", "")


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.visible = false
	add_child(_panel)
	_body = VBoxContainer.new()
	_panel.add_child(_body)


func _process(_delta: float) -> void:
	if is_open and MouseCapture.captured:
		MouseCapture.release() # a click on the menu must not recapture the mouse underneath it


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if raid != null and raid.is_over():
		return # the result screen owns the keyboard
	get_viewport().set_input_as_handled()
	if is_open and _page != "main":
		_show("main")
	elif is_open:
		close()
	else:
		open()


func open() -> void:
	if is_open:
		return
	is_open = true
	MouseCapture.release()
	_show("main")
	_panel.visible = true


func close() -> void:
	if not is_open:
		return
	is_open = false
	_panel.visible = false
	set_true_pause(false)
	if raid != null:
		MouseCapture.recapture()


func status_text() -> String:
	return "Paused" if _true_pause else ("Game is not paused: raid continues" if raid != null else "Menu")


func can_true_pause() -> bool:
	return raid != null and DebugGate.on()


func set_true_pause(on: bool) -> void:
	if on and not can_true_pause():
		return
	_true_pause = on
	get_tree().paused = on


func quit_to_desktop() -> void:
	get_tree().quit()


func set_master_percent(v: float) -> void:
	_settings().master = v / 100.0
	_commit()


func set_sfx_percent(v: float) -> void:
	_settings().sfx = v / 100.0
	_commit()


func set_ambience_percent(v: float) -> void:
	_settings().ambience = v / 100.0
	_commit()


func set_shake_percent(v: float) -> void:
	_settings().shake_intensity = v / 100.0
	_commit()


func set_fullscreen(on: bool) -> void:
	_settings().fullscreen = on
	_commit()


func set_integer_scale(on: bool) -> void:
	_settings().integer_scale = on
	_commit()


func set_damage_numbers(on: bool) -> void:
	_settings().damage_numbers = on
	_commit()


func _settings() -> Node:
	if settings == null:
		settings = get_node_or_null("/root/Settings")
	if settings == null: # no autoload (tests, odd launches): a private instance on the default file
		settings = (load("res://scripts/settings.gd") as GDScript).new()
		add_child(settings)
	return settings


func _commit() -> void:
	_settings().apply()
	_settings().save()


# --- pages ---------------------------------------------------------------------

func _show(page: String) -> void:
	_page = page
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	_add_label(status_text() if page == "main" else page.capitalize(), Color(1.0, 0.8, 0.3))
	match page:
		"settings":
			_build_settings()
		"controls":
			_build_controls()
		_:
			_build_main()


func _build_main() -> void:
	_add_button("Resume", close)
	_add_button("Settings", _show.bind("settings"))
	_add_button("Controls", _show.bind("controls"))
	if can_true_pause():
		_add_check("Freeze game (debug)", _true_pause, set_true_pause)
	_add_button("Quit to desktop", quit_to_desktop)


func _build_settings() -> void:
	var s := _settings()
	_add_slider("Master volume", s.master, set_master_percent)
	_add_slider("SFX volume", s.sfx, set_sfx_percent)
	_add_slider("Ambience volume", s.ambience, set_ambience_percent)
	_add_slider("Screen shake", s.shake_intensity, set_shake_percent)
	_add_check("Fullscreen", s.fullscreen, set_fullscreen)
	_add_check("Integer scale lock", s.integer_scale, set_integer_scale)
	_add_check("Show damage numbers", s.damage_numbers, set_damage_numbers)
	_add_button("Back", _show.bind("main"))


func _build_controls() -> void:
	for r in controls():
		var row := HBoxContainer.new()
		var a := _label(String(r[0]))
		a.custom_minimum_size.x = 110
		row.add_child(a)
		row.add_child(_label(String(r[1])))
		_body.add_child(row)
	_add_button("Back", _show.bind("main"))


func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", FONT)
	return l


func _add_label(text: String, col: Color) -> void:
	var l := _label(text)
	l.add_theme_color_override("font_color", col)
	_body.add_child(l)


func _add_button(text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", FONT)
	b.pressed.connect(cb)
	_body.add_child(b)


func _add_check(text: String, on: bool, cb: Callable) -> void:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = on
	c.add_theme_font_size_override("font_size", FONT)
	c.toggled.connect(cb)
	_body.add_child(c)


func _add_slider(text: String, value01: float, cb: Callable) -> void:
	var row := HBoxContainer.new()
	var l := _label(text)
	l.custom_minimum_size.x = 90
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = 0
	s.max_value = 100
	s.step = 1
	s.value = roundf(value01 * 100.0)
	s.custom_minimum_size = Vector2(100, 10)
	s.value_changed.connect(cb)
	row.add_child(s)
	_body.add_child(row)
