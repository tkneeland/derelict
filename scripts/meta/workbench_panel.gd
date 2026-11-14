class_name WorkbenchPanel
extends Control
## Workbench panel on the stash screen (#126): one button per Workbench recipe, showing the output and the have/need
## count of every input ("scrap 2/3"). Disabled while locked ("Lvl N"), short of inputs or without room. Crafting itself
## is Workbench.craft; this only draws and reports.

const ROW_H := 26 # two text lines: the output, then the inputs (#56 pixel font is too wide for one)

var profile: Profile
var _status: Label
var _rows := {} # recipe index -> Button


func setup(p_profile: Profile) -> void:
	profile = p_profile
	size = Vector2(168, 12 + Workbench.RECIPES.size() * ROW_H + 12)
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.07, 0.09)
	bg.size = size
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var head := Label.new()
	head.text = "WORKBENCH (stash salvage)"
	head.add_theme_font_size_override("font_size", 8)
	add_child(head)
	for i in Workbench.RECIPES.size():
		var b := Button.new()
		b.add_theme_font_size_override("font_size", 8)
		b.position = Vector2(0, 12 + i * ROW_H)
		b.clip_text = true
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(craft.bind(i))
		add_child(b)
		b.size = Vector2(size.x, ROW_H - 2) # after add_child, so the font minimum does not override it
		_rows[i] = b
	_status = Label.new()
	_status.position = Vector2(0, 12 + Workbench.RECIPES.size() * ROW_H)
	_status.add_theme_font_size_override("font_size", 8)
	_status.add_theme_color_override("font_color", Color(1.0, 0.8, 0.3))
	add_child(_status)
	profile.stash.changed.connect(refresh)
	visibility_changed.connect(refresh) # the level may have changed since it was last open
	refresh()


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
	for i in _rows:
		var r: Dictionary = Workbench.RECIPES[i]
		_rows[i].text = row_text(r)
		_rows[i].disabled = Workbench.status(profile, r) != Workbench.OK


func craft(i: int) -> void:
	var r: Dictionary = Workbench.RECIPES[i]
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
