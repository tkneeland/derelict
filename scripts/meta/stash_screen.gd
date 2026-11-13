class_name StashScreen
extends Control
## Between-raid screen (640x360): stash, loadout and pouch grids. Click quick-moves an item between stash and
## loadout, shift-click moves it to the pouch. Start Raid / Enter begins the next raid with the loadout.

const CELL := 20
const LOADOUT_HINT := "Guns in your loadout are the guns you raid with."
const MAIN_SCENE := "res://scenes/main.tscn"

var profile: Profile
var _notice: Label
var _hint: Label


func _ready() -> void:
	MouseCapture.release() # menu screen: show the OS cursor (#55)
	get_tree().paused = false
	profile = Profile.get_current()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.07, 0.09)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_add_grid("STASH", profile.stash, Vector2(16, 40))
	_add_grid("LOADOUT", profile.loadout, Vector2(250, 40))
	_add_grid("POUCH (kept on death)", profile.pouch, Vector2(250, 190))
	var help := _label("Click: move stash/loadout   Shift-click: pouch   Enter: start raid", Vector2(16, 8))
	help.add_theme_color_override("font_color", Color(0.6, 0.65, 0.7))
	_notice = _label("", Vector2(250, 250))
	_notice.add_theme_color_override("font_color", Color(1.0, 0.8, 0.3))
	if profile.begin_raid():
		_notice.text = "Free kit issued"
	var btn := Button.new()
	btn.text = "Start Raid"
	btn.add_theme_font_size_override("font_size", 8)
	btn.position = Vector2(16, 320)
	btn.size = Vector2(100, 24)
	btn.pressed.connect(start_raid)
	add_child(btn)
	_hint = _label(LOADOUT_HINT, Vector2(124, 326))
	_hint.add_theme_color_override("font_color", Color(0.6, 0.65, 0.7))


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled() # Esc does nothing here
		return
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER):
		get_viewport().set_input_as_handled()
		start_raid()


func start_raid() -> void:
	profile.begin_raid() # re-check: the gun may have been moved to the stash
	get_tree().change_scene_to_file(MAIN_SCENE)


func short_name(stack: ItemStack) -> String:
	return stack.def.name.substr(0, 3).to_upper() + ("" if stack.count == 1 else "x%d" % stack.count)


func _label(text: String, pos: Vector2) -> Label:
	var l := Label.new()
	l.text = text
	l.position = pos
	l.add_theme_font_size_override("font_size", 8)
	l.add_theme_color_override("font_color", Color(0.9, 0.95, 1))
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 2)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l


func _add_grid(title: String, inv: Inventory, pos: Vector2) -> void:
	_label(title, pos - Vector2(0, 12))
	var g := GridView.new()
	g.inv = inv
	g.screen = self
	g.position = pos
	g.size = Vector2(inv.width, inv.height) * CELL
	g.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(g)
	inv.changed.connect(g.queue_redraw)


func on_item_clicked(stack: ItemStack, shift: bool) -> void:
	profile.quick_move(stack, shift)


## One inventory drawn as cells with item short names.
class GridView extends Control:
	var inv: Inventory
	var screen: StashScreen

	func _draw() -> void:
		for y in inv.height:
			for x in inv.width:
				draw_rect(Rect2(x * CELL, y * CELL, CELL - 1, CELL - 1), Color(0.14, 0.16, 0.2))
		var font := ThemeDB.fallback_font
		for s in inv.items():
			var fp := s.footprint()
			var r := Rect2(Vector2(s.pos) * CELL, Vector2(fp) * CELL - Vector2.ONE)
			draw_rect(r, Color(0.25, 0.4, 0.55))
			draw_string(font, r.position + Vector2(2, 9), screen.short_name(s), HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 2, 8, Color.WHITE)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var cell := Vector2i(event.position / CELL)
			var s := inv.item_at(cell)
			if s != null:
				screen.on_item_clicked(s, event.shift_pressed)
