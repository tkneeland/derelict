class_name BatteryGauge
extends Control
## HUD flashlight state and charge bar (#143), one cell left of the weapon bar in its style (#59 cells, font 8). Reads
## "LT" (on) or "OFF" and a small bar of Player.battery.charge; while a swap runs it reads "SWP" and the bar shows the
## swap's progress. Shown only where the flashlight is carried (a fitted battery, dark raids). Presentation only.

const CELL := Vector2(44, 14)
const BAR := Vector2(18, 4)

var player: Player


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	queue_redraw()


static func cell_rect(vp: Vector2) -> Rect2:
	var first := WeaponBar.cell_rect(0, vp)
	return Rect2(first.position.x - WeaponBar.GAP - CELL.x, first.position.y, CELL.x, CELL.y)


static func state_text(p: Player) -> String:
	if p.battery.swapping:
		return "SWP"
	return "LT" if p.flashlight_on else "OFF"


## Fill of the bar, 0..1: the charge, or the swap's progress mid-swap.
static func fill(p: Player) -> float:
	return p.battery.swap_progress if p.battery.swapping else clampf(p.battery.charge, 0.0, 1.0)


static func bar_color(p: Player) -> Color:
	if p.battery.swapping:
		return Color(1, 0.8, 0.3)
	if p.battery.is_low():
		return Color(1, 0.35, 0.3)
	return Color(1, 0.85, 0.35) if p.battery.charge < 0.5 else Color(0.3, 1.0, 0.5)


func _draw() -> void:
	if player == null or not player.battery.fitted:
		return
	var font := ThemeDB.fallback_font
	var r := cell_rect(size)
	var on := player.flashlight_on
	draw_rect(r, Color(0.1, 0.12, 0.16, 0.85) if on else Color(0.05, 0.06, 0.08, 0.6))
	draw_rect(r, Color(1, 0.85, 0.35) if on else Color(0.55, 0.6, 0.7, 0.8), false, 1.0)
	var t := state_text(player)
	var pos := Vector2(r.position.x + 3.0, r.position.y + 10.0)
	draw_string_outline(font, pos, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, 2, Color.BLACK)
	draw_string(font, pos, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 1, 1) if on else Color(0.85, 0.9, 1))
	var bar := Rect2(r.end.x - BAR.x - 3.0, r.position.y + floorf((r.size.y - BAR.y) / 2.0), BAR.x, BAR.y)
	draw_rect(bar.grow(1.0), Color(0, 0, 0, 0.8))
	draw_rect(Rect2(bar.position, Vector2(roundf(BAR.x * fill(player)), BAR.y)), bar_color(player))
