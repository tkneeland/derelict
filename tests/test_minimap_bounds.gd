extends SceneTree
## Headless minimap bounds tests (#184). Run: godot --headless --path . -s tests/test_minimap_bounds.gd
## The minimap window clamps to the placed rooms' bounding box, never the whole grid,
## and the panel shrinks when the map is smaller than the window.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_assembled_seeds()
	await test_small_map()
	await test_fixed_layout()
	print("minimap bounds tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func make_world(level: Level, trim_empty := false) -> Dictionary:
	var root_node := Node2D.new()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	if trim_empty: # empty the bottom grid row and the east column: the map is then smaller than the grid
		for c: Vector2i in level.room_layout.rooms.keys():
			if c.y == level.room_layout.cells.y - 1 or c.x == level.room_layout.cells.x - 1:
				level.room_layout.rooms.erase(c)
	var hud := CanvasLayer.new()
	root_node.add_child(hud)
	var mm := Minimap.new()
	mm.setup(level, player, null, null) # no fog: whole map shown
	hud.add_child(mm)
	await physics_frame
	await process_frame
	await physics_frame
	return {"root": root_node, "level": level, "player": player, "minimap": mm}


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	root.remove_child(r)
	r.free()


## Rooms' bounding box in tiles, straight from the layout.
func rooms_box(level: Level) -> Rect2i:
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := Vector2i(-1, -1)
	for c: Vector2i in level.room_layout.rooms:
		lo = Vector2i(mini(lo.x, c.x), mini(lo.y, c.y))
		hi = Vector2i(maxi(hi.x, c.x), maxi(hi.y, c.y))
	var s := Vector2i(RoomChunk.W, RoomChunk.H)
	return Rect2i(lo * s, (hi - lo + Vector2i.ONE) * s)


## Put the player at tile t and report whether the window stays inside box and
## its corner pixels are all drawn (no filler).
func window_ok(w: Dictionary, t: Vector2i, box: Rect2i) -> bool:
	var level: Level = w.level
	var mm: Minimap = w.minimap
	w.player.global_position = level.global_position + Vector2(t * TILE) + Vector2(8, TILE)
	var o := mm.view_origin()
	var v := mm.view_size()
	if not box.encloses(Rect2i(o, v)):
		return false
	for y in [o.y, o.y + v.y - 1]:
		for x in [o.x, o.x + v.x - 1]:
			if mm.pixel(Vector2i(x, y)).a <= 0.0:
				return false
	return true


func test_assembled_seeds() -> void:
	for s in 12:
		var level := Level.new()
		level.layout_seed = s + 1
		var w := await make_world(level)
		var mm: Minimap = w.minimap
		var box := rooms_box(level)
		check(mm.map_bounds() == box, "seed %d: map bounds are the rooms' bounding box %s" % [s + 1, box])
		var corners := [box.position, Vector2i(box.end.x - 1, box.position.y), Vector2i(box.position.x, box.end.y - 1), box.end - Vector2i.ONE]
		var ok := true
		for c: Vector2i in corners:
			ok = ok and window_ok(w, c, box)
		check(ok, "seed %d: window stays inside the box and fully drawn at the four corners" % [s + 1])
		var v := mm.view_size()
		check(v == Vector2i(mini(Minimap.VIEW.x, box.size.x), mini(Minimap.VIEW.y, box.size.y)), "seed %d: window size %s" % [s + 1, v])
		teardown(w)
	# Empty grid cells below and east of the last placed room are excluded from the window.
	var level := Level.new()
	level.layout_seed = 1
	var w := await make_world(level, true)
	var mm: Minimap = w.minimap
	var box := rooms_box(level)
	var grid := Rect2i(0, 0, Level.W, Level.H)
	check(box.end.y < grid.end.y and box.end.x < grid.end.x, "trimmed fixture: box %s is inside grid %s" % [box, grid])
	check(mm.map_bounds() == box, "trimmed: bounds follow the placed rooms")
	var ok := true
	for c: Vector2i in [box.position, Vector2i(box.end.x - 1, box.position.y), Vector2i(box.position.x, box.end.y - 1), box.end - Vector2i.ONE]:
		ok = ok and window_ok(w, c, box)
	check(ok, "trimmed: window never reaches the empty bottom row or east column")
	teardown(w)


func test_small_map() -> void:
	var level := Level.new()
	level.layout_seed = 3
	level.cells = Vector2i(3, 2)
	var w := await make_world(level)
	var mm: Minimap = w.minimap
	var box := rooms_box(level)
	var v := mm.view_size()
	check(box.size.x < Minimap.VIEW.x or box.size.y < Minimap.VIEW.y, "fixture map %s is smaller than the window" % [box.size])
	check(v.x <= box.size.x and v.y <= box.size.y, "window %s fits the small map %s" % [v, box.size])
	check(mm.size.x == v.x + 2 and mm.size.y == v.y + 2, "panel %s follows the map (window + border)" % [mm.size])
	check(window_ok(w, box.position, box) and window_ok(w, box.end - Vector2i.ONE, box), "small map: no filler at either corner")
	teardown(w)


func test_fixed_layout() -> void:
	var w := await make_world(Level.fixed())
	var mm: Minimap = w.minimap
	check(mm.map_bounds() == Rect2i(0, 0, Level.W, Level.H), "fixed layout: bounds are the whole level")
	check(mm.view_size() == Minimap.VIEW, "fixed layout: full 128x64 window")
	check(window_ok(w, Vector2i(Level.W - 1, Level.H - 1), mm.map_bounds()), "fixed layout: bottom-right corner has no filler")
	teardown(w)
