class_name LootPanel
extends Control
## HUD loot panel (#5, and the Tab bag view #57): the open container's grid and the player's grid side by side, one cell per grid
## cell, items labelled with a short name. Click an item to quick-move it to the other grid (Looting
## does the move). E or Esc closes it; it consumes that key in _input, before Player._input feeds
## MouseCapture, so the Esc that closes the panel never releases the mouse. Presentation only.

const CELL := 20 # fits a 3-letter label in the 8 px pixel font (#56)
const GAP := 24
const PAD := 8
const TITLE_H := 12
const HINT_H := 12 # the controls hint line under the grids
const SHORT := {
	&"ammo": "AMO", &"medkit": "MED", &"pistol": "PST", &"smg": "SMG", &"rifle": "RFL",
	&"alien_alloy": "ALY", &"scrap": "SCR",
}

var looting: Looting
var player: Player


func setup(p_looting: Looting, p_player: Player) -> void:
	looting = p_looting
	player = p_player


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP # only while visible: hidden Controls get no input
	visible = false
	if looting != null:
		looting.opened.connect(func(_c: LootContainer) -> void: _show(true))
		looting.closed.connect(func(_c: LootContainer) -> void: _show(false))
		looting.bag_opened.connect(func() -> void: _show(true))
		looting.bag_closed.connect(func() -> void: _show(false))


func _show(on: bool) -> void:
	visible = on
	queue_redraw()


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


func _input(event: InputEvent) -> void:
	if not visible or looting == null:
		return
	if looting.bag_open:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("inventory"):
			get_viewport().set_input_as_handled()
			looting.close_bag()
		elif event.is_action_pressed("interact"):
			get_viewport().set_input_as_handled()
			looting.interact() # closes the bag, then opens a container in range
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("interact"):
		get_viewport().set_input_as_handled()
		looting.close()


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or looting == null:
		return
	if mb.button_index != MOUSE_BUTTON_LEFT and not (mb.button_index == MOUSE_BUTTON_RIGHT and looting.bag_open):
		return
	accept_event()
	var s := stack_at(mb.position)
	if s == null:
		return
	if not looting.bag_open:
		looting.transfer(s)
	elif mb.button_index == MOUSE_BUTTON_LEFT:
		looting.bag_move(s)
	else:
		looting.drop(s)


## The two grids shown (either may be null). Container mode: [container, player]. Bag mode (#57, Tab):
## [player, secure pouch], the pouch null (hidden) with no profile.
func grids() -> Array:
	if looting != null and looting.bag_open:
		return [player.inventory if player != null else null, looting.pouch]
	var c: Inventory = looting.current.inventory if looting != null and looting.current != null else null
	var p: Inventory = player.inventory if player != null else null
	return [c, p]


## Top-left of grid i (0 = container, 1 = player) in panel coordinates; the pair is centred.
func grid_origin(i: int) -> Vector2:
	var g := grids()
	var w0 := _grid_px(g[0]).x
	var total := w0 + GAP + _grid_px(g[1]).x
	var h := maxf(_grid_px(g[0]).y, _grid_px(g[1]).y)
	var o := ((size - Vector2(total, h + TITLE_H)) / 2.0).floor() + Vector2(0, TITLE_H)
	return o if i == 0 else o + Vector2(w0 + GAP, 0)


## Stack under a point in panel coordinates, or null.
func stack_at(pos: Vector2) -> ItemStack:
	var g := grids()
	for i in 2:
		var inv: Inventory = g[i]
		if inv == null:
			continue
		var cell := Vector2i(((pos - grid_origin(i)) / CELL).floor())
		var s := inv.item_at(cell)
		if s != null:
			return s
	return null


func _grid_px(inv: Inventory) -> Vector2:
	return Vector2(inv.width, inv.height) * CELL if inv != null else Vector2.ZERO


func _draw() -> void:
	if looting == null or (looting.current == null and not looting.bag_open):
		return
	var g := grids()
	var a := grid_origin(0)
	var b := grid_origin(1)
	var box := Rect2(a, _grid_px(g[0])).merge(Rect2(b, _grid_px(g[1])))
	var font := ThemeDB.fallback_font
	# Short grid titles above each grid; the controls hint sits under the grids, and the box widens to fit it.
	var hint := "click: move  E/Esc: close"
	var titles := []
	if looting.bag_open:
		hint = "click: pouch  right-click: drop  Tab/Esc: close"
		titles.append(["BAG", a, Color(0.6, 0.9, 1)])
		if g[1] != null:
			titles.append(["POUCH", b, Color(0.9, 0.85, 0.6)])
	else:
		var title := "BODY"
		if looting.current.kind == LootContainer.Kind.CRATE:
			title = "CRATE"
		elif looting.current.kind == LootContainer.Kind.PILE:
			title = "PILE"
		titles.append([title, a, Color(0.9, 0.85, 0.6)])
		titles.append(["YOU", b, Color(0.6, 0.9, 1)])
	var hint_at := Vector2(box.position.x, box.end.y + HINT_H)
	box = box.merge(Rect2(hint_at, Vector2(font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x, 1)))
	box = Rect2(box.position - Vector2(PAD, PAD + TITLE_H), box.size + Vector2(PAD * 2, PAD * 2 + TITLE_H))
	draw_rect(box, Color(0.04, 0.05, 0.07, 0.88))
	draw_rect(box, Color(0.5, 0.55, 0.6), false, 1.0)
	for t in titles:
		draw_string(font, t[1] + Vector2(0, -4), t[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 8, t[2])
	draw_string(font, hint_at, hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.6, 0.65, 0.7))
	_draw_grid(g[0], a)
	_draw_grid(g[1], b)


func _draw_grid(inv: Inventory, o: Vector2) -> void:
	if inv == null:
		return
	for y in inv.height:
		for x in inv.width:
			draw_rect(Rect2(o + Vector2(x, y) * CELL, Vector2(CELL, CELL)), Color(0.3, 0.33, 0.38, 0.8), false, 1.0)
	var font := ThemeDB.fallback_font
	for s in inv.items():
		var r := Rect2(o + Vector2(s.pos) * CELL, Vector2(s.footprint()) * CELL).grow(-1.0)
		draw_rect(r, Color(0.22, 0.3, 0.26, 0.95))
		draw_rect(r, Color(0.55, 0.75, 0.6), false, 1.0)
		draw_string(font, r.position + Vector2(1, 8), SHORT.get(s.def.id, str(s.def.id).left(3).to_upper()),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color.WHITE)
		if s.def.stackable:
			draw_string(font, r.position + Vector2(1, 16), str(s.count), HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 0.9, 0.5))
