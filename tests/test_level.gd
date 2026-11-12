extends SceneTree
## Headless level reachability test. Run: godot --headless --path . -s tests/test_level.gd
## Flood-fills standing cells from player_spawn over a grid model of the TileMap and
## checks every extract and the power switch are reachable by a fully loaded player,
## and that the player can get back out (extract from anywhere, spawn from the ground storey).
## Moves modelled: walk, step/jump up (rise <= max-weight limit, with headroom),
## fall off edges, drop through one-way platforms, climb ladders.
## Approximation: a crouched player (1 tile) may walk through 1-tile gaps (crouch tunnel);
## jumps and step-ups need 2 tiles of headroom.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAX_JUMP_DX := 2

var _failures := 0
var _checks := 0
var _level: Level
var _rise_limit := 0
var _graph := {} # standing/ladder cell -> Array[Vector2i] of cells reachable in one move
var _reach := {}
var _spawn := Vector2i.ZERO


func _initialize() -> void:
	await process_frame
	var player: Player = PLAYER_SCENE.instantiate()
	player.weight = 1.0
	var v := player.jump_velocity()
	var max_height := v * v / (2.0 * player.gravity)
	_rise_limit = int(floor(max_height / Level.TILE))
	player.free()
	print("max-weight jump height %.1fpx -> rise limit %d tiles" % [max_height, _rise_limit])

	_level = Level.new()
	root.add_child(_level)
	_spawn = _cell_of(_level.player_spawn)
	_reach = _flood(_spawn)
	print("reachable cells: %d" % _reach.size())
	test_spawn_is_standing_cell()
	test_extracts_reachable()
	test_power_switch_reachable()
	test_extract_reachable_from_every_cell()
	test_spawn_reachable_from_ground_storey()
	print("level tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func test_spawn_is_standing_cell() -> void:
	check(_reach.has(_spawn) and _is_standing(_spawn), "spawn cell is a standing cell")


func test_extracts_reachable() -> void:
	for e in _level.extracts:
		check(_rect_reached(_reach, e.rect), "extract '%s' reachable at max weight" % e.name)


func test_power_switch_reachable() -> void:
	var sw := _cell_of(_level.power_switch_pos)
	check(_reach.has(sw) and _is_standing(sw), "power switch reachable at max weight")


func test_extract_reachable_from_every_cell() -> void:
	var targets: Array[Vector2i] = []
	for c in _reach:
		for e in _level.extracts:
			if _is_standing(c) and _centre_in(c, e.rect):
				targets.append(c)
	var back := _reverse_reach(targets)
	var stuck: Array[Vector2i] = []
	for c in _reach:
		if not back.has(c):
			stuck.append(c)
	if not stuck.is_empty():
		printerr("cells with no route to an extract (first 10 of %d): %s" % [stuck.size(), stuck.slice(0, 10)])
	check(stuck.is_empty(), "an extract is reachable from every reachable cell")


func test_spawn_reachable_from_ground_storey() -> void:
	var back := _reverse_reach([_spawn])
	var stuck: Array[Vector2i] = []
	for c in _reach:
		# Ground storey: rows 46+, west of the shaft (x < 116).
		if c.y >= 46 and c.x < 116 and not back.has(c):
			stuck.append(c)
	if not stuck.is_empty():
		printerr("ground-storey cells with no route back to spawn (first 10 of %d): %s" % [stuck.size(), stuck.slice(0, 10)])
	check(stuck.is_empty(), "spawn is reachable from every ground-storey cell west of the shaft")


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _cell_of(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / Level.TILE)), int(floor((p.y - 1) / Level.TILE)))


func _centre_in(c: Vector2i, r: Rect2) -> bool:
	return r.has_point(Vector2(c.x + 0.5, c.y + 0.5) * Level.TILE)


## True when a standing cell (not a mid-air ladder cell) lies in the rect.
func _rect_reached(reach: Dictionary, r: Rect2) -> bool:
	for c in reach:
		if _is_standing(c) and _centre_in(c, r):
			return true
	return false


# --- grid model -------------------------------------------------------------

func _tile(c: Vector2i) -> Vector2i:
	if c.x < 0 or c.y < 0 or c.x >= Level.W or c.y >= Level.H:
		return Level.T_SOLID
	return _level.get_cell_atlas_coords(c)


func _is_solid(c: Vector2i) -> bool:
	return _tile(c) == Level.T_SOLID


func _is_ladder(c: Vector2i) -> bool:
	var t := _tile(c)
	return t == Level.T_LADDER or t == Level.T_LADDER_TOP


func _floor_below(c: Vector2i) -> bool:
	var t := _tile(c + Vector2i.DOWN)
	return t == Level.T_SOLID or t == Level.T_PLATFORM or t == Level.T_LADDER_TOP


func _is_standing(c: Vector2i) -> bool:
	return not _is_solid(c) and _floor_below(c)


## Forward flood from start over the move graph. Builds _graph for the reverse queries.
func _flood(start: Vector2i) -> Dictionary:
	_graph = {}
	var seen := {start: true}
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		var outs := _moves(c)
		_graph[c] = outs
		for n in outs:
			if not seen.has(n):
				seen[n] = true
				queue.append(n)
	return seen


## Cells from which any of targets can be reached (BFS over reversed _graph edges).
func _reverse_reach(targets: Array[Vector2i]) -> Dictionary:
	var rev := {}
	for c in _graph:
		for n in _graph[c]:
			if not rev.has(n):
				rev[n] = []
			rev[n].append(c)
	var seen := {}
	var queue: Array[Vector2i] = []
	for t in targets:
		seen[t] = true
		queue.append(t)
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		for p in rev.get(c, []):
			if not seen.has(p):
				seen[p] = true
				queue.append(p)
	return seen


## Every cell the player can get to from c in one move.
func _moves(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var x := c.x
	var y := c.y
	# Sideways exit: walk from a standing cell, or jump off a ladder with headroom.
	var can_exit := _is_standing(c) or (_is_ladder(c) and not _is_solid(Vector2i(x, y - 1)))
	if can_exit:
		for dir in [-1, 1]:
			var n := Vector2i(x + dir, y)
			if not _is_solid(n) and (_is_standing(c) or not _is_solid(Vector2i(n.x, n.y - 1))):
				_fall(n, out)
	# Drop down through a one-way platform / down a ladder.
	if not _is_solid(c + Vector2i.DOWN):
		_fall(c + Vector2i.DOWN, out)
	# Climb a ladder.
	if _is_ladder(c):
		var up := Vector2i(x, y - 1)
		if not _is_solid(up) and (_is_ladder(up) or _tile(c) == Level.T_LADDER_TOP):
			out.append(up)
	# Jumps: rise r (0..limit), horizontal distance up to MAX_JUMP_DX.
	if _is_standing(c):
		for r in range(0, _rise_limit + 1):
			if not _column_clear(x, y - 1, y - r - 1):
				break
			for dx in range(-MAX_JUMP_DX, MAX_JUMP_DX + 1):
				if dx == 0 and r == 0:
					continue
				var t := Vector2i(x + dx, y - r)
				if _jump_lands(x, dx, y - r) and _is_standing(t):
					out.append(t)
	return out


## All cells in column x from row hi (lower on screen) up to row lo are non-solid.
func _column_clear(x: int, hi: int, lo: int) -> bool:
	for yy in range(lo, hi + 1):
		if _is_solid(Vector2i(x, yy)):
			return false
	return true


## Landing cell row ty (and the row above it) free in every column from x to x+dx.
func _jump_lands(x: int, dx: int, ty: int) -> bool:
	var step := 1 if dx > 0 else -1
	var cx := x
	while cx != x + dx:
		cx += step
		if _is_solid(Vector2i(cx, ty)) or _is_solid(Vector2i(cx, ty - 1)):
			return false
	return true


## Fall down column from c, recording every cell the player can stand on or grab.
func _fall(c: Vector2i, out: Array[Vector2i]) -> void:
	var yy := c.y
	while yy < Level.H:
		var cell := Vector2i(c.x, yy)
		if _is_solid(cell):
			return
		if _is_ladder(cell) or _floor_below(cell):
			out.append(cell)
		if _tile(cell + Vector2i.DOWN) == Level.T_SOLID:
			return
		yy += 1
