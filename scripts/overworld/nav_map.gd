class_name NavMap
extends Control
## The sector map (#203): a full-screen overlay opened with M (sector_map). Lists every dock in Sector by name with the
## distance and fuel cost from the ship, and draws the sector with each dock and the ship on it. M or Esc closes it
## (SpaceMap handles the keys). Later it opens the planet card (out of scope here).

## The sector (4000x3000) at 0.08.
const MAP_RECT := Rect2(300, 56, 320, 240)
const LIST_X := 16.0
const LIST_Y := 64.0
const ROW_H := 36.0
## Footer template; footer_text() fills in the active device's buttons (#152).
const FOOTER := "{sector_map} / {menu}: close"

var entries: Array[Dictionary] = []
var ship_pos := Vector2.ZERO
var ship_heading := 0.0
var fuel := 0.0


static func footer_text(pad := InputDevice.is_pad()) -> String:
	return InputGlyphs.fill_for(FOOTER, pad)


func _on_device_changed(_device: int) -> void:
	queue_redraw()


func _init() -> void:
	InputDevice.hub.device_changed.connect(_on_device_changed)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func open(p_ship_pos: Vector2, p_heading: float, p_fuel: float) -> void:
	ship_pos = p_ship_pos
	ship_heading = p_heading
	fuel = p_fuel
	entries = NavInfo.entries(ship_pos)
	visible = true
	queue_redraw()


func close() -> void:
	visible = false


## Sector position to map overlay position.
static func map_point(p: Vector2) -> Vector2:
	return MAP_RECT.position + p * (MAP_RECT.size.x / Sector.SIZE.x)


static func header_text(p_fuel: float) -> String:
	return "Fuel in tank: %d. Red: not enough for a straight burn." % roundi(p_fuel)



## The text rect of a dock's name on the map: centred above its dot, kept inside the map.
static func label_rect(title: String, p: Vector2) -> Rect2:
	var w := NavInfo.text_width(title)
	var r := Rect2(p + Vector2(-w * 0.5, -16.0), Vector2(w, 8.0))
	r.position.x = clampf(r.position.x, MAP_RECT.position.x + 2.0, MAP_RECT.end.x - 2.0 - w)
	r.position.y = clampf(r.position.y, MAP_RECT.position.y + 2.0, MAP_RECT.end.y - 10.0)
	return r


## The "YOU" tag under the ship's dot, kept inside the map.
static func ship_label_rect(p: Vector2) -> Rect2:
	var w := NavInfo.text_width("YOU")
	var r := Rect2(p + Vector2(-w * 0.5, 7.0), Vector2(w, 8.0))
	r.position.x = clampf(r.position.x, MAP_RECT.position.x + 2.0, MAP_RECT.end.x - 2.0 - w)
	r.position.y = clampf(r.position.y, MAP_RECT.position.y + 2.0, MAP_RECT.end.y - 10.0)
	return r


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var asc := font.get_ascent(NavInfo.FONT_SIZE)
	draw_rect(Rect2(Vector2.ZERO, NavInfo.VIEW), Color(0.02, 0.02, 0.06))
	draw_string(font, Vector2(LIST_X, 30), "SECTOR MAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.9, 0.9, 0.95))
	draw_string(font, Vector2(LIST_X, 46), header_text(fuel), HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, Color(0.6, 0.65, 0.75))
	draw_rect(MAP_RECT, Color(0.04, 0.05, 0.1))
	draw_rect(MAP_RECT, Color(0.3, 0.35, 0.5), false, 1.0)
	for i in entries.size():
		var e: Dictionary = entries[i]
		var kind_col := NavInfo.dock_color(e.kind)
		var detail_col: Color = kind_col if e.fuel <= fuel else NavInfo.LOW_COLOR
		var y := LIST_Y + ROW_H * i
		draw_string(font, Vector2(LIST_X, y + asc), e.title, HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, kind_col)
		draw_string(font, Vector2(LIST_X, y + asc + 12.0), NavInfo.detail(e), HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, detail_col)
		var p := map_point(e.position)
		draw_circle(p, 4.0 if e.kind == Sector.HUB else 3.0, kind_col)
		var lr := label_rect(e.title, p)
		draw_string(font, Vector2(lr.position.x, lr.position.y + asc), e.title, HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, kind_col)
	var sp := map_point(ship_pos)
	var fwd := Vector2.UP.rotated(ship_heading)
	var side := fwd.orthogonal()
	draw_colored_polygon(PackedVector2Array([sp + fwd * 5.0, sp - fwd * 3.5 + side * 3.0, sp - fwd * 2.0, sp - fwd * 3.5 - side * 3.0]), Color(0.95, 0.95, 1.0))
	var yr := ship_label_rect(sp)
	draw_string(font, Vector2(yr.position.x, yr.position.y + asc), "YOU", HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, Color(0.95, 0.95, 1.0))
	draw_string(font, Vector2(LIST_X, 344), footer_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, Color(0.6, 0.65, 0.75))
