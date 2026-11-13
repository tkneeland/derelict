extends SceneTree
## Headless level reachability test. Run: godot --headless --path . -s tests/test_level.gd
## First measures the real jump: a Player on a flat floor jumps with jump held, once standing still
## (max rise) and once at full run (horizontal reach at every height), at weight 0 and weight 1.
## Then flood-fills standing cells over a grid model of the TileMap using those measurements
## (with a SAFETY_PX margin): with an empty bag every standable surface must be reachable from
## player_spawn; with a full bag every extract and the power switch must be reachable, and the
## player must be able to get back out (extract from anywhere, spawn from the ground storey).
## Moves modelled: walk, jump up and across (rise and gap from the measurement, with headroom),
## fall off edges, drop through one-way platforms, climb ladders.
## Approximation: a crouched player (1 tile) may walk through 1-tile gaps (crouch tunnel);
## jumps need 2 tiles of headroom. A jump to a cell dx columns away must cover the
## (|dx| - 1) * TILE px between the near edges of the two tiles.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const SAFETY_PX := 2.0
const RUN_UP_FRAMES := 30
const MAX_AIR_FRAMES := 240

var _failures := 0
var _checks := 0
var _level: Level
## Jump profile in use: _jump_reach[r] = px of horizontal travel available while at least
## r * TILE + SAFETY_PX above the takeoff (minus SAFETY_PX), or absent if that rise is out of reach.
var _jump_reach: Array[float] = []
var _graph := {} # standing/ladder cell -> Array[Vector2i] of cells reachable in one move
var _reach := {}
var _spawn := Vector2i.ZERO


func _initialize() -> void:
	await process_frame
	var empty := await measure_jump(0.0)
	var full := await measure_jump(1.0)
	test_jump_targets(empty, full)

	_level = Level.new()
	root.add_child(_level)
	_spawn = _cell_of(_level.player_spawn)

	_use_profile(empty)
	_reach = _flood(_spawn)
	print("empty bag: reachable cells %d" % _reach.size())
	test_every_surface_reachable_empty()

	_use_profile(full)
	_reach = _flood(_spawn)
	print("full bag: reachable cells %d" % _reach.size())
	test_spawn_is_standing_cell()
	test_extracts_reachable()
	test_power_switch_reachable()
	test_extract_reachable_from_every_cell()
	test_spawn_reachable_from_ground_storey()
	print("level tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


# --- jump measurement ------------------------------------------------------

## Runs the real Player on a flat floor. Returns {weight, rise, gap, arc} where arc is the
## full-run trajectory as Vector2(px travelled, px above takeoff) per physics tick.
func measure_jump(weight: float) -> Dictionary:
	var still := await _jump_arc(weight, false)
	var run := await _jump_arc(weight, true)
	var rise := 0.0
	for p in still:
		rise = maxf(rise, p.y)
	var gap: float = run[-1].x if not run.is_empty() else 0.0
	print("jump at weight %.1f: max rise %.1f px (%.2f tiles), full-run gap %.1f px (%.2f tiles)" \
		% [weight, rise, rise / Level.TILE, gap, gap / Level.TILE])
	return {"weight": weight, "rise": rise, "gap": gap, "arc": run}


## One jump with jump held from a standstill (or after a run-up to full speed when run is true).
## Records the trajectory until the player lands again.
func _jump_arc(weight: float, run: bool) -> Array[Vector2]:
	var world := Node2D.new()
	var floor_body := StaticBody2D.new()
	floor_body.collision_layer = Level.LAYER_WORLD
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(20000, 64)
	shape.shape = rect
	shape.position = Vector2(0, 32)
	floor_body.add_child(shape)
	world.add_child(floor_body)
	var player: Player = PLAYER_SCENE.instantiate()
	player.weight = weight
	world.add_child(player)
	root.add_child(world)
	player.global_position = Vector2(-8000 if run else 0, 0)
	for i in 5:
		await physics_frame
	if run:
		Input.action_press("move_right")
		for i in RUN_UP_FRAMES:
			await physics_frame
	var start := player.global_position
	await physics_frame
	Input.action_press("jump")
	var arc: Array[Vector2] = []
	for i in MAX_AIR_FRAMES:
		await physics_frame
		var p := player.global_position - start
		arc.append(Vector2(p.x, -p.y))
		if i > 2 and player.is_on_floor():
			break
	Input.action_release("jump")
	Input.action_release("move_right")
	world.free()
	return arc


## Horizontal px available while at least h px above takeoff, from a full-run arc (-1 = never that high).
func _reach_at(arc: Array[Vector2], h: float) -> float:
	var best := -1.0
	for p in arc:
		if p.y >= h:
			best = maxf(best, p.x)
	return best


func _use_profile(m: Dictionary) -> void:
	_jump_reach = []
	var r := 0
	while true:
		var x := _reach_at(m.arc, r * Level.TILE + SAFETY_PX)
		if x < 0.0:
			break
		_jump_reach.append(x - SAFETY_PX)
		r += 1
	print("weight %.1f profile: rise limit %d tiles, reach px per rise %s" % [m.weight, _jump_reach.size() - 1, _jump_reach])


func test_jump_targets(empty: Dictionary, full: Dictionary) -> void:
	check(empty.rise >= 3 * Level.TILE + SAFETY_PX, "empty-bag jump clears 3 tiles (%.1f px)" % empty.rise)
	check(full.rise >= 2 * Level.TILE + SAFETY_PX, "full-bag jump clears 2 tiles (%.1f px)" % full.rise)
	check(full.rise < empty.rise, "a full bag jumps lower than an empty one")


func test_every_surface_reachable_empty() -> void:
	var missing: Array[Vector2i] = []
	for y in Level.H:
		for x in Level.W:
			var c := Vector2i(x, y)
			if _is_standing(c) and not _reach.has(c):
				missing.append(c)
	for run in _runs(missing):
		printerr("unreachable surface (empty bag): row %d, x %d..%d" % [run.y, run.x, run.z])
	check(missing.is_empty(), "every standable surface is reachable from spawn with an empty bag (%d cells unreachable)" % missing.size())


## Groups cells (row-major order) into horizontal runs Vector3i(x0, row, x1).
func _runs(cells: Array[Vector2i]) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for c in cells:
		if not out.is_empty() and out[-1].y == c.y and out[-1].z == c.x - 1:
			out[-1].z = c.x
		else:
			out.append(Vector3i(c.x, c.y, c.x))
	return out


func test_spawn_is_standing_cell() -> void:
	check(_reach.has(_spawn) and _is_standing(_spawn), "spawn cell is a standing cell")


func test_extracts_reachable() -> void:
	for e in _level.extracts:
		check(_rect_reached(_reach, e.rect), "extract '%s' reachable with a full bag" % e.name)


func test_power_switch_reachable() -> void:
	var sw := _cell_of(_level.power_switch_pos)
	check(_reach.has(sw) and _is_standing(sw), "power switch reachable with a full bag")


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
	# Jumps: rise r (0..limit); dx columns across when the measured reach at that rise covers the gap.
	if _is_standing(c):
		for r in _jump_reach.size():
			if not _column_clear(x, y - 1, y - r - 1):
				break
			var max_dx := int(floor(_jump_reach[r] / Level.TILE)) + 1
			for dx in range(-max_dx, max_dx + 1):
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
