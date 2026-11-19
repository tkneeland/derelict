class_name WorkbenchPanel
extends Control
## Workbench panel on the stash screen (#126): one button per Workbench recipe, showing the output and the have/need
## count of every input ("scrap 2/3"). Disabled while locked ("Lvl N"), short of inputs or without room. Crafting itself
## is Workbench.craft; this only draws and reports.

const ROW_H := 26 # two text lines: the output, then the inputs (#56 pixel font is too wide for one)

var profile: Profile
var _status: Label
var _bg: ColorRect
var _rows := {} # entry index -> Button
var _entries: Array = [] # {"recipe": Dictionary} per craftable recipe, then {"learn": blueprint id} per unlearned blueprint (#378)
var _key := ""
var pad_anchor: Control # the Workbench toggle: Left, Up and B from a recipe row land here (#299)


func setup(p_profile: Profile) -> void:
	profile = p_profile
	_bg = ColorRect.new()
	_bg.color = Color(0.06, 0.07, 0.09)
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg)
	var head := Label.new()
	head.text = "WORKBENCH (stash salvage)"
	head.add_theme_font_size_override("font_size", 8)
	add_child(head)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 8)
	_status.add_theme_color_override("font_color", Color(1.0, 0.8, 0.3))
	add_child(_status)
	profile.stash.changed.connect(refresh)
	profile.recipes_changed.connect(refresh)
	visibility_changed.connect(refresh) # the level may have changed since it was last open
	refresh()


func _make_entries() -> Array:
	var out := []
	for r in Workbench.recipes(profile):
		out.append({"recipe": r})
	for id in Workbench.learnable(profile):
		out.append({"learn": id})
	return out


static func _entries_key(entries: Array) -> String:
	var parts: Array[String] = []
	for e: Dictionary in entries:
		parts.append("L%s" % e.learn if e.has("learn") else "%s%s" % [e.recipe.output, e.recipe.inputs])
	return "|".join(parts)


## Rebuilds the rows when the recipe list changed (a blueprint learned, or one arrived in the stash).
func _build(entries: Array) -> void:
	var vp := get_viewport() if is_inside_tree() else null
	var had_focus: Control = vp.gui_get_focus_owner() if vp != null else null
	var focus_lost := false
	for b: Button in _rows.values():
		focus_lost = focus_lost or b == had_focus
		remove_child(b)
		b.queue_free()
	_rows.clear()
	_entries = entries
	size = Vector2(168, 12 + _entries.size() * ROW_H + 12)
	_bg.size = size
	for i in _entries.size():
		var b := Button.new()
		b.add_theme_font_size_override("font_size", 8)
		b.position = Vector2(0, 12 + i * ROW_H)
		b.clip_text = true
		b.focus_mode = Control.FOCUS_NONE # relink_pad_focus sets FOCUS_ALL while the pad is active and the row usable (#299)
		b.gui_input.connect(_row_input)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(craft.bind(i))
		add_child(b)
		b.size = Vector2(size.x, ROW_H - 2) # after add_child, so the font minimum does not override it
		_rows[i] = b
	_status.position = Vector2(0, 12 + _entries.size() * ROW_H)
	_key = _entries_key(entries)
	if focus_lost and pad_anchor != null:
		pad_anchor.grab_focus.call_deferred() # the focused row is gone: park focus on the toggle


## The button for a recipe index.
func row(i: int) -> Button:
	return _rows[i]


## Row text on two lines: the output (after the unlocking level while locked), then each input as have/need.
func row_text(recipe: Dictionary) -> String:
	var parts: Array[String] = []
	for pair in recipe.inputs:
		parts.append("%s %d/%d" % [pair[0], Workbench.have(profile, pair[0]), pair[1]])
	var out := ItemRegistry.get_def(recipe.output).name
	var head := "%s%s" % [out, "" if recipe.count == 1 else " x%d" % recipe.count]
	if not profile.has_reward_level(Workbench.unlock_level(recipe)):
		head = "Lvl %d  %s" % [Workbench.unlock_level(recipe), head]
	return "%s\n%s" % [head, "  ".join(parts)]


func refresh() -> void:
	var entries := _make_entries()
	if _entries_key(entries) != _key:
		_build(entries)
	for i in _rows:
		var e: Dictionary = _entries[i]
		if e.has("learn"):
			_rows[i].text = learn_text(e.learn)
			_rows[i].disabled = false
		else:
			_rows[i].text = row_text(e.recipe)
			_rows[i].disabled = Workbench.status(profile, e.recipe) != Workbench.OK
	relink_pad_focus()


## Two-line text of a learn row: the blueprint, then the recipe it adds.
func learn_text(id: StringName) -> String:
	var r := Blueprints.recipe(id)
	return "Learn %s\nnew recipe: %s" % [_bp_name(id), ItemRegistry.get_def(r.output).name]


func _bp_name(id: StringName) -> String:
	return ItemRegistry.get_def(id).name.trim_suffix(" Blueprint")


func _row_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and pad_anchor != null and InputDevice.is_pad():
		get_viewport().set_input_as_handled()
		pad_anchor.grab_focus()


## Pad focus (#299): only usable rows (not locked, short of inputs or full) take focus while the pad is active,
## chained top to bottom, so focus never rests on a button that just became disabled. A focused row that was just
## disabled (the craft used its inputs) hands focus to the nearest usable row, else the toggle.
func relink_pad_focus() -> void:
	if pad_anchor == null:
		return
	var pad := InputDevice.is_pad()
	var vp := get_viewport() if is_inside_tree() else null
	var had_focus: Control = vp.gui_get_focus_owner() if vp != null else null
	var focused_i := -1
	var usable: Array[Button] = []
	for i in _rows:
		var b: Button = _rows[i]
		var ok := pad and is_visible_in_tree() and not b.disabled
		b.focus_mode = Control.FOCUS_ALL if ok else Control.FOCUS_NONE
		if ok:
			usable.append(b)
		if b == had_focus:
			focused_i = i
	for k in usable.size():
		var b := usable[k]
		var up: Control = usable[k - 1] if k > 0 else pad_anchor
		var down: Control = usable[k + 1] if k < usable.size() - 1 else b
		b.set_focus_neighbor(SIDE_TOP, b.get_path_to(up))
		b.set_focus_neighbor(SIDE_BOTTOM, b.get_path_to(down))
		b.set_focus_neighbor(SIDE_LEFT, b.get_path_to(pad_anchor))
		b.set_focus_neighbor(SIDE_RIGHT, b.get_path_to(b))
	var first: Control = usable[0] if not usable.is_empty() else pad_anchor
	pad_anchor.set_focus_neighbor(SIDE_BOTTOM, pad_anchor.get_path_to(first))
	if focused_i >= 0 and _rows[focused_i].focus_mode == Control.FOCUS_NONE:
		var target: Control = pad_anchor
		for i in range(focused_i - 1, -1, -1): # nearest usable row above, else below
			if _rows[i].focus_mode == Control.FOCUS_ALL:
				target = _rows[i]
				break
		if target == pad_anchor:
			for i in range(focused_i + 1, _rows.size()):
				if _rows[i].focus_mode == Control.FOCUS_ALL:
					target = _rows[i]
					break
		target.grab_focus()


func craft(i: int) -> void:
	var e: Dictionary = _entries[i]
	if e.has("learn"):
		if Workbench.learn(profile, e.learn):
			_status.text = "Learned %s" % _bp_name(e.learn)
		refresh()
		return
	var r: Dictionary = e.recipe
	var st := Workbench.craft(profile, r)
	if st == Workbench.OK:
		_status.text = "Crafted %s" % ItemRegistry.get_def(r.output).name
	elif st == Workbench.FULL:
		_status.text = "No room for the result"
	elif st == Workbench.LOCKED:
		_status.text = "Unlocks at Lvl %d" % Workbench.unlock_level(r)
	else:
		_status.text = "Missing inputs"
	refresh()
