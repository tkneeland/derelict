class_name NavMarkers
extends Control
## HUD edge markers (#203): for every dock that is off screen, an arrow at the screen edge pointing at it, with its
## name, distance and the fuel needed. A dock on screen shows its name in the world instead, so it gets no marker.
## `layout` is pure (no nodes), so tests check direction and text without a window.

## Arrow tips stay inside this rect: clear of the fuel gauge rows on top and the hint rows at the bottom.
const AREA := Rect2(12, 34, 616, 292)
const TEXT_AREA := Rect2(4, 34, 632, 292)
## A dock this close to the screen edge counts as off screen: its world label would be cut off.
const ON_SCREEN_MARGIN := 24.0
const LINE_H := 10.0
const GAP := 8.0

var markers: Array[Dictionary] = []


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## One marker per off-screen dock for a ship at `ship_pos` (the camera is centred on it): id, kind, dir (unit vector
## from the ship), tip (arrow tip on screen), lines (name, then "N km  fuel F"), text_rect, color, reachable.
static func layout(ship_pos: Vector2, fuel: float, view := NavInfo.VIEW, waypoint := &"") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var center := view * 0.5
	for e in NavInfo.entries(ship_pos):
		var delta: Vector2 = e.position - ship_pos
		# The dock's world label (the waypoint form is the widest) has to fit the screen too, or it is cut off (#311).
		var wl := NavMap.world_label_rect(NavMap.world_label_text(e.title, true), center + delta)
		if absf(delta.x) <= center.x - ON_SCREEN_MARGIN and absf(delta.y) <= center.y - ON_SCREEN_MARGIN \
				and Rect2(Vector2.ZERO, view).grow(-2.0).encloses(wl):
			continue
		var dir := delta.normalized()
		var t := INF
		if absf(dir.x) > 0.0001:
			t = minf(t, ((AREA.end.x - center.x) if dir.x > 0.0 else (center.x - AREA.position.x)) / absf(dir.x))
		if absf(dir.y) > 0.0001:
			t = minf(t, ((AREA.end.y - center.y) if dir.y > 0.0 else (center.y - AREA.position.y)) / absf(dir.y))
		var tip := center + dir * t
		var is_wp: bool = e.id == waypoint # the player's waypoint (#201) carries a "WP" tag and a yellow outline
		var lines := PackedStringArray([("WP " if is_wp else "") + e.title, NavInfo.detail(e)])
		var size := Vector2(NavInfo.text_width("\n".join(lines)), LINE_H * 2.0)
		var mid := tip - Vector2(dir.x * (size.x * 0.5 + GAP), dir.y * (size.y * 0.5 + GAP))
		var pos := mid - size * 0.5
		pos.x = clampf(pos.x, TEXT_AREA.position.x, TEXT_AREA.end.x - size.x)
		pos.y = clampf(pos.y, TEXT_AREA.position.y, TEXT_AREA.end.y - size.y)
		# Markers bunched together stack: try the slots inward from the edge first, then the other way.
		var step := (size.y + 2.0) * (1.0 if dir.y < 0.0 else -1.0)
		var base_y := pos.y
		for k in [0, 1, -1, 2, -2, 3, -3]:
			var y: float = base_y + step * k
			if y < TEXT_AREA.position.y or y > TEXT_AREA.end.y - size.y:
				continue
			var hit := false
			for prev in out:
				if Rect2(Vector2(pos.x, y), size).grow(1.0).intersects(prev.text_rect):
					hit = true
			if not hit:
				pos.y = y
				break
		var reachable: bool = e.fuel <= fuel
		out.append({
			"id": e.id,
			"kind": e.kind,
			"dir": dir,
			"tip": tip,
			"lines": lines,
			"text_rect": Rect2(pos, size),
			"color": NavInfo.dock_color(e.kind) if reachable else NavInfo.LOW_COLOR,
			"reachable": reachable,
			"waypoint": is_wp,
		})
	return out


func refresh(ship_pos: Vector2, fuel: float, waypoint := &"") -> void:
	markers = layout(ship_pos, fuel, size if size.x > 0.0 else NavInfo.VIEW, waypoint)
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	for m in markers:
		var dir: Vector2 = m.dir
		var side := dir.orthogonal()
		var tip: Vector2 = m.tip
		var col: Color = m.color
		draw_colored_polygon(PackedVector2Array([tip, tip - dir * 9.0 + side * 5.0, tip - dir * 6.0, tip - dir * 9.0 - side * 5.0]), col)
		if m.waypoint:
			draw_polyline(PackedVector2Array([tip, tip - dir * 9.0 + side * 5.0, tip - dir * 6.0, tip - dir * 9.0 - side * 5.0, tip]), NavMap.WAYPOINT_COLOR, 1.0)
		var r: Rect2 = m.text_rect
		draw_rect(r.grow(1.0), Color(0, 0, 0, 0.55))
		for i in 2:
			draw_string(font, Vector2(r.position.x, r.position.y + font.get_ascent(NavInfo.FONT_SIZE) + LINE_H * i), m.lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, NavInfo.FONT_SIZE, col)
