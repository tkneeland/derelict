class_name QuickWheel
extends Control
## HUD radial wheel (#182): shown while a quick key is held (Player.quick.is_open()), centred on the 640x360 view. One
## icon per entry around a dark disc, the lit entry ringed in amber, its name in the middle. Presentation only.

const RADIUS := QuickSlots.WHEEL_RADIUS
const ICON_RADIUS := 26.0
const ICON := Vector2(16, 16)

var player: Player


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	var open := player != null and player.quick.is_open()
	if open != visible:
		visible = open
	if open:
		queue_redraw()


## Label for an entry: the item name, or "AUTO: <med it would pick now>" for Auto.
static func entry_label(p: Player, id: StringName) -> String:
	if p == null:
		return ""
	if id == QuickSlots.AUTO:
		var s := p.best_med()
		return "AUTO: %s" % (s.def.name if s != null else "none")
	var d := ItemRegistry.get_def(id)
	return d.name if d != null else String(id)


static func centre(vp: Vector2) -> Vector2:
	return (vp / 2.0).floor()


func _draw() -> void:
	if player == null or not player.quick.is_open():
		return
	var q := player.quick
	var c := centre(size)
	var n := q.open_entries.size()
	draw_circle(c, RADIUS + 14.0, Color(0.03, 0.04, 0.06, 0.8))
	draw_arc(c, RADIUS + 14.0, 0.0, TAU, 48, Color(0.55, 0.6, 0.7, 0.8), 1.0)
	var font := ThemeDB.fallback_font
	for i in n:
		var id := q.open_entries[i]
		var pos := QuickSlots.entry_pos(i, n, c, ICON_RADIUS)
		var lit := i == q.highlight
		var chosen := id == q.selection(q.open_category)
		var box := Rect2(pos - ICON / 2.0, ICON)
		if lit:
			draw_rect(box.grow(2.0), Color(1, 0.85, 0.35), false, 1.0)
		elif chosen:
			draw_rect(box.grow(2.0), Color(0.55, 0.6, 0.7, 0.8), false, 1.0)
		if id == QuickSlots.AUTO:
			draw_string(font, (pos + Vector2(-4, 3)).floor(), "A", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.5, 1, 0.6))
		else:
			var st := QuickSlots.stack_of(player.inventory, id)
			if st != null:
				ItemIcons.draw(self, st.def, box)
	var label := entry_label(player, q.open_entries[q.highlight]) if q.highlight >= 0 and q.highlight < n else ""
	if label != "":
		var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
		draw_string(font, (c + Vector2(-w / 2.0, RADIUS + 26.0)).floor(), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 0.9, 0.5))
