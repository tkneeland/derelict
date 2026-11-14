class_name NavMarkers
extends Control
## HUD edge markers (#203): for every dock that is off screen, an arrow at the screen edge pointing at it, with its
## name, distance and the fuel needed. A dock on screen shows its name in the world instead, so it gets no marker.
## `layout` is pure (no nodes), so tests check direction and text without a window.

const VIEW := Vector2(640, 360)
## Arrow tips stay inside this rect: clear of the fuel gauge rows on top and the hint rows at the bottom.
const AREA := Rect2(12, 34, 616, 292)
const TEXT_AREA := Rect2(4, 34, 632, 292)
## A dock this close to the screen edge counts as off screen: its world label would be cut off.
const ON_SCREEN_MARGIN := 24.0
const FONT_SIZE := 8
const LINE_H := 10.0
const GAP := 8.0
const LOW_COLOR := Color(0.95, 0.35, 0.3)

var markers: Array[Dictionary] = []


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


static func text_width(lines: PackedStringArray) -> float:
	var w := 0.0
	for line in lines:
		w = maxf(w, ThemeDB.fallback_font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x)
	return w


## One marker per off-screen dock for a ship at `ship_pos` (the camera is centred on it): id, kind, dir (unit vector
## from the ship), tip (arrow tip on screen), lines (name, then "N km  fuel F"), text_rect, color, reachable.
static func layout(ship_pos: Vector2, fuel: float, view := VIEW) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var center := view * 0.5
	for e in NavInfo.entries(ship_pos):
		var delta: Vector2 = e.position - ship_pos
		if absf(delta.x) <= center.x - ON_SCREEN_MARGIN and absf(delta.y) <= center.y - ON_SCREEN_MARGIN:
			continue
		var dir := delta.normalized()
		var t := INF
		if absf(dir.x) > 0.0001:
			t = minf(t, ((AREA.end.x - center.x) if dir.x > 0.0 else (center.x - AREA.position.x)) / absf(dir.x))
		if absf(dir.y) > 0.0001:
			t = minf(t, ((AREA.end.y - center.y) if dir.y > 0.0 else (center.y - AREA.position.y)) / absf(dir.y))
		var tip := center + dir * t
		var lines := PackedStringArray([e.title, NavInfo.detail(e)])
		var size := Vector2(text_width(lines), LINE_H * 2.0)
		var mid := tip - Vector2(dir.x * (size.x * 0.5 + GAP), dir.y * (size.y * 0.5 + GAP))
		var pos := mid - size * 0.5
		pos.x = clampf(pos.x, TEXT_AREA.position.x, TEXT_AREA.end.x - size.x)
		pos.y = clampf(pos.y, TEXT_AREA.position.y, TEXT_AREA.end.y - size.y)
		# Markers bunched along one edge stack inward instead of printing over each other.
		var step := (size.y + 2.0) * (1.0 if dir.y < 0.0 else -1.0)
		for _try in out.size():
			var hit := false
			for prev in out:
				if Rect2(pos, size).grow(1.0).intersects(prev.text_rect):
					hit = true
			if not hit:
				break
			pos.y = clampf(pos.y + step, TEXT_AREA.position.y, TEXT_AREA.end.y - size.y)
		var reachable: bool = e.fuel <= fuel
		out.append({
			"id": e.id,
			"kind": e.kind,
			"dir": dir,
			"tip": tip,
			"lines": lines,
			"text_rect": Rect2(pos, size),
			"color": NavInfo.dock_color(e.kind) if reachable else LOW_COLOR,
			"reachable": reachable,
		})
	return out


func refresh(ship_pos: Vector2, fuel: float) -> void:
	markers = layout(ship_pos, fuel, size if size.x > 0.0 else VIEW)
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	for m in markers:
		var dir: Vector2 = m.dir
		var side := dir.orthogonal()
		var tip: Vector2 = m.tip
		var col: Color = m.color
		draw_colored_polygon(PackedVector2Array([tip, tip - dir * 9.0 + side * 5.0, tip - dir * 6.0, tip - dir * 9.0 - side * 5.0]), col)
		var r: Rect2 = m.text_rect
		draw_rect(r.grow(1.0), Color(0, 0, 0, 0.55))
		for i in 2:
			draw_string(font, Vector2(r.position.x, r.position.y + font.get_ascent(FONT_SIZE) + LINE_H * i), m.lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, col)
