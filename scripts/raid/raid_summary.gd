class_name RaidSummary
extends CanvasLayer
## The raid summary screen (#139): shown when a raid ends, and at boot for a raid that was quit mid-way. It only
## displays a RaidStats; every number and sentence comes from there. One Continue button (also Enter, Space, Esc and R;
## Start, A and B on a pad, #344); the hint under it follows the active device.

signal continued

const FONT := 8
const MARGIN := 40 # px each side of the text column on the 640 px screen (#185)
const GREEN := Color(0.3, 1.0, 0.5)
const AMBER := Color(1.0, 0.7, 0.25)
const TUTORIAL_OVER := "Tutorial over. Next: sell your loot and gear up in the hub, then Undock to find a derelict."
const RED := Color(1.0, 0.3, 0.25)

var continue_button: Button
## The text column (title and body lines); tests measure it against the Continue button.
var box: VBoxContainer
## The key/pad hint under Continue; re-worded when the active device changes (#344).
var hint: Label
## The "tutorial is over" line, null unless add_tutorial_over_line ran (#692).
var tutorial_over_label: Label
var _done := false


func _init() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS # the tree is paused when a raid ends


func setup(stats: RaidStats) -> void:
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.8)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var col := RED
	if stats.is_extracted():
		col = GREEN
	elif stats.outcome == Raid.Outcome.MIA:
		col = AMBER

	box = VBoxContainer.new()
	box.position = Vector2(MARGIN, 32)
	box.custom_minimum_size = Vector2(640 - 2 * MARGIN, 0)
	box.add_theme_constant_override("separation", 2)
	add_child(box)
	box.add_child(_label(stats.title(), 16, col, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(_label("", FONT, col))
	for line in stats.lines():
		var l := _label(line, FONT, Color(0.9, 0.95, 1.0))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # long exit lines (zone names, #185) wrap inside the column
		box.add_child(l)

	continue_button = Button.new()
	continue_button.text = "Continue"
	continue_button.add_theme_font_size_override("font_size", FONT)
	continue_button.position = Vector2(280, 312)
	continue_button.size = Vector2(80, 20)
	continue_button.focus_mode = Control.FOCUS_NONE # Enter is handled here, not by a focused button (as the stash screen, #100)
	continue_button.pressed.connect(continue_now)
	add_child(continue_button)
	hint = _label(InputGlyphs.fill("{continue}"), FONT, Color(0.6, 0.65, 0.7), HORIZONTAL_ALIGNMENT_CENTER)
	hint.position = Vector2(160, 336)
	hint.custom_minimum_size = Vector2(320, 0)
	add_child(hint)
	InputDevice.hub.device_changed.connect(_apply_device)


## The guided raid's closing line (#692): the tutorial is over and what comes next. Main adds it once, after the guided raid.
func add_tutorial_over_line() -> void:
	box.add_child(_label("", FONT, GREEN))
	var l := _label(TUTORIAL_OVER, FONT, GREEN)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(l)
	tutorial_over_label = l


## The hint follows the active device (#152, #344).
func _apply_device(_device: int) -> void:
	hint.text = InputGlyphs.fill("{continue}")


func _label(text: String, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 2)
	return l


func _unhandled_input(event: InputEvent) -> void:
	var pad := event as InputEventJoypadButton
	if pad != null: # Start (restart), A (ui_accept) and B (ui_cancel) on a pad (#344)
		var go := (event.is_action_pressed("restart") or event.is_action_pressed("ui_accept")
				or event.is_action_pressed("ui_cancel"))
		if pad.pressed and go:
			if is_inside_tree():
				get_viewport().set_input_as_handled()
			continue_now()
		return
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var plain_restart := event.is_action_pressed("restart") and not k.shift_pressed # Shift+R is the debug restart (Raid)
	if plain_restart or k.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		continue_now()


## The one way out of the summary (button, Enter, Space, Esc, R, pad Start/A/B): fires `continued` once.
func continue_now() -> void:
	if _done:
		return
	_done = true
	continued.emit()
