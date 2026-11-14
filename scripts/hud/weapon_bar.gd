class_name WeaponBar
extends Control
## HUD weapon bar (#59): one cell per slot at the bottom centre, "N SHORT mag/size", the gun in hand highlighted and
## empty slots dimmed. Presentation only: reads Player.guns / slot / mag(), never changes the player.

enum { EMPTY, HELD, CURRENT }

const CELL := Vector2(60, 14)
const GAP := 4.0
const BOTTOM := 6.0 # px from the screen's bottom edge

var player: Player


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	queue_redraw()


static func short_name(g: GunDef) -> String:
	var d := ItemRegistry.get_def(g.id)
	return d.short if d != null else "?"


static func slot_state(p: Player, i: int) -> int:
	if i < 0 or i >= p.guns.size():
		return EMPTY
	return CURRENT if i == p.slot else HELD


static func slot_text(p: Player, i: int) -> String:
	if i < 0 or i >= p.guns.size():
		return "%d -" % (i + 1)
	var g := p.guns[i]
	return "%d %s %d/%d" % [i + 1, short_name(g), p.mag(i), g.magazine_size]


## The line above the bar: reserve ammo, gun wear, RELOADING / NO GUN. "ammo 60  DUR 80%"; debug builds with an empty
## bag show an infinite reserve.
static func ammo_text(p: Player) -> String:
	var g := p.gun
	if g == null:
		return "NO GUN"
	if p.reloading:
		return "RELOADING"
	var reserve := p.reserve_ammo()
	var text := "AMMO %s" % ("inf" if reserve <= 0 and DebugGate.on() else str(reserve))
	var st := p.gun_stack()
	if st != null and st.max_durability > 0.0:
		text += "  JAMMED" if st.jammed() else "  DUR %d%%" % roundi(st.durability / st.max_durability * 100.0)
	return text


## Where ammo_text sits: centred just above the cells.
static func ammo_pos(vp: Vector2, text_w: float) -> Vector2:
	return Vector2(floorf((vp.x - text_w) / 2.0), vp.y - BOTTOM - CELL.y - 3.0)


static func cell_rect(i: int, vp: Vector2) -> Rect2:
	var total := Player.MAX_SLOTS * CELL.x + (Player.MAX_SLOTS - 1) * GAP
	var x := floorf((vp.x - total) / 2.0) + i * (CELL.x + GAP)
	return Rect2(x, vp.y - BOTTOM - CELL.y, CELL.x, CELL.y)


func _draw() -> void:
	if player == null:
		return
	var font := ThemeDB.fallback_font
	for i in Player.MAX_SLOTS:
		var r := cell_rect(i, size)
		var bg: Color
		var border: Color
		var fg: Color
		match slot_state(player, i):
			CURRENT:
				bg = Color(0.1, 0.12, 0.16, 0.85)
				border = Color(1, 0.85, 0.35)
				fg = Color(1, 1, 1)
			HELD:
				bg = Color(0.05, 0.06, 0.08, 0.6)
				border = Color(0.55, 0.6, 0.7, 0.8)
				fg = Color(0.85, 0.9, 1)
			_:
				bg = Color(0.05, 0.06, 0.08, 0.3)
				border = Color(0.4, 0.42, 0.48, 0.35)
				fg = Color(0.6, 0.62, 0.68, 0.45)
		draw_rect(r, bg)
		draw_rect(r, border, false, 1.0)
		var t := slot_text(player, i)
		var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
		var pos := Vector2(r.position.x + floorf((r.size.x - tw) / 2.0), r.position.y + 10.0)
		draw_string_outline(font, pos, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, 2, Color.BLACK)
		draw_string(font, pos, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, fg)
	var at := ammo_text(player)
	var aw := font.get_string_size(at, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
	var ap := ammo_pos(size, aw)
	draw_string_outline(font, ap, at, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, 2, Color.BLACK)
	draw_string(font, ap, at, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 0.9, 0.6) if player.reloading or player.gun == null else Color(0.9, 0.95, 1))
