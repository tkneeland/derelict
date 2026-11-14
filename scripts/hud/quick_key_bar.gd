class_name QuickKeyBar
extends Control
## HUD quick-use cells (#182): Heal, Throw and Use, just right of the weapon bar. Each shows its key and the icon of what
## a tap would use now (Heal on Auto shows the med best_med() would pick, marked "A"); empty cells are dimmed "-".
## Presentation only: reads Player.quick / quick_stack(), never changes the player.

const CELL := Vector2(28, 18)
const GAP := 3.0
const MARGIN := 6.0 # px between the weapon bar and the first cell


var player: Player


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	queue_redraw()


## Cell `i` (0 = Heal, 1 = Throw, 2 = Use), bottom-aligned with the weapon bar.
static func cell_rect(i: int, vp: Vector2) -> Rect2:
	var x := WeaponBar.cell_rect(Player.MAX_SLOTS - 1, vp).end.x + MARGIN + i * (CELL.x + GAP)
	return Rect2(x, vp.y - WeaponBar.BOTTOM - CELL.y, CELL.x, CELL.y)


## The key's first keyboard binding, e.g. "F".
static func key_text(cat: StringName) -> String:
	var act: StringName = QuickSlots.ACTIONS[cat]
	if InputMap.has_action(act):
		for e in InputMap.action_get_events(act):
			if e is InputEventKey:
				return PauseMenu.short_binding(e)
	return "?"


## The def a tap would use now (Auto shows best_med()'s), or null when there is nothing to use.
static func item_def(p: Player, cat: StringName) -> ItemDef:
	var s := p.quick_stack(cat)
	return s.def if s != null else null


## True for the Heal key while it follows best_med() (nothing chosen, or the chosen med is gone).
static func is_auto(p: Player, cat: StringName) -> bool:
	return cat == ItemDef.QUICK_HEAL and p.quick.effective_id(cat, p.inventory) == QuickSlots.AUTO


func _draw() -> void:
	if player == null:
		return
	var font := ThemeDB.fallback_font
	for i in QuickSlots.CATEGORIES.size():
		var cat: StringName = QuickSlots.CATEGORIES[i]
		var r := cell_rect(i, size)
		var def := item_def(player, cat)
		var open: bool = player.quick.open_category == cat
		var live := def != null
		draw_rect(r, Color(0.1, 0.12, 0.16, 0.85) if live else Color(0.05, 0.06, 0.08, 0.35))
		draw_rect(r, Color(1, 0.85, 0.35) if open else (Color(0.55, 0.6, 0.7, 0.8) if live else Color(0.4, 0.42, 0.48, 0.35)), false, 1.0)
		var fg := Color(0.85, 0.9, 1) if live else Color(0.6, 0.62, 0.68, 0.45)
		draw_string(font, (r.position + Vector2(2, 7)).floor(), key_text(cat), HORIZONTAL_ALIGNMENT_LEFT, -1, 8, fg)
		if live:
			var icon := Rect2(r.position + Vector2(r.size.x - 17, 1), Vector2(16, 16))
			ItemIcons.draw(self, def, icon)
			var n := QuickSlots.count_of(player.inventory, def.id)
			if n > 1:
				draw_string(font, (r.position + Vector2(r.size.x - 8, r.size.y - 1)).floor(), str(n), HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 0.9, 0.5))
			if is_auto(player, cat):
				draw_string(font, (r.position + Vector2(2, r.size.y - 2)).floor(), "A", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.5, 1, 0.6))
		else:
			draw_string(font, (r.position + Vector2(r.size.x - 9, 12)).floor(), "-", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, fg)
