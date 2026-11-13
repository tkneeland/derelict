extends RefCounted
## Reachability model of a Level (#58), shared by test_level.gd and test_chunks.gd (#35). Preload it.
## measure_jump() runs the real Player on a flat floor: once standing still (max rise) and once at full run
## (horizontal reach at every height). use_profile() turns a measurement into the jump rule (with a SAFETY_PX margin)
## and flood() fills standing cells over a grid model of the TileMap.
## Moves modelled: walk, jump up and across (rise and gap from the measurement, with headroom),
## fall off edges, drop through one-way platforms, climb ladders.
## Approximation: a crouched player (1 tile) may walk through 1-tile gaps (crouch tunnel);
## jumps need 2 tiles of headroom. A jump to a cell dx columns away must cover the
## (|dx| - 1) * TILE px between the near edges of the two tiles. Door gaps are air, so doors count as open.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const SAFETY_PX := 2.0
const RUN_UP_FRAMES := 30
const MAX_AIR_FRAMES := 240

var level: Level
## Jump profile in use: jump_reach[r] = px of horizontal travel available while at least
## r * TILE + SAFETY_PX above the takeoff (minus SAFETY_PX), or absent if that rise is out of reach.
var jump_reach: Array[float] = []
var graph := {} # standing/ladder cell -> Array[Vector2i] of cells reachable in one move


func _init(lv: Level = null) -> void:
	level = lv


# --- jump measurement ------------------------------------------------------

## Runs the real Player on a flat floor. Returns {weight, rise, gap, arc} where arc is the
## full-run trajectory as Vector2(px travelled, px above takeoff) per physics tick.
static func measure_jump(tree: SceneTree, weight: float) -> Dictionary:
	var still := await _jump_arc(tree, weight, false)
	var run := await _jump_arc(tree, weight, true)
	var rise := 0.0
	for p in still:
		rise = maxf(rise, p.y)
	var gap: float = run[-1].x if not run.is_empty() else 0.0
	print("jump at weight %.1f: max rise %.1f px (%.2f tiles), full-run gap %.1f px (%.2f tiles)" \
		% [weight, rise, rise / Level.TILE, gap, gap / Level.TILE])
	return {"weight": weight, "rise": rise, "gap": gap, "arc": run}


## One jump with jump held from a standstill (or after a run-up to full speed when run is true).
## Records the trajectory until the player lands again.
static func _jump_arc(tree: SceneTree, weight: float, run: bool) -> Array[Vector2]:
	var world := Node2D.new()
	var floor_body := StaticBody2D.new()
	floor_body.collision_layer = Layers.WORLD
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
	tree.root.add_child(world)
	player.global_position = Vector2(-8000 if run else 0, 0)
	for i in 5:
		await tree.physics_frame
	if run:
		Input.action_press("move_right")
		for i in RUN_UP_FRAMES:
			await tree.physics_frame
	var start := player.global_position
	await tree.physics_frame
	Input.action_press("jump")
	var arc: Array[Vector2] = []
	for i in MAX_AIR_FRAMES:
		await tree.physics_frame
		var p := player.global_position - start
		arc.append(Vector2(p.x, -p.y))
		if i > 2 and player.is_on_floor():
			break
	Input.action_release("jump")
	Input.action_release("move_right")
	world.free()
	return arc


## Horizontal px available while at least h px above takeoff, from a full-run arc (-1 = never that high).
static func _reach_at(arc: Array[Vector2], h: float) -> float:
	var best := -1.0
	for p in arc:
		if p.y >= h:
			best = maxf(best, p.x)
	return best


func use_profile(m: Dictionary, quiet := false) -> void:
	jump_reach = []
	var r := 0
	while true:
		var x := _reach_at(m.arc, r * Level.TILE + SAFETY_PX)
		if x < 0.0:
			break
		jump_reach.append(x - SAFETY_PX)
		r += 1
	if not quiet:
		print("weight %.1f profile: rise limit %d tiles, reach px per rise %s" % [m.weight, jump_reach.size() - 1, jump_reach])


# --- queries ------------------------------------------------------------------

## Standing cells not in reach, row-major.
func unreachable_surfaces(reach: Dictionary) -> Array[Vector2i]:
	var missing: Array[Vector2i] = []
	for y in Level.H:
		for x in Level.W:
			var c := Vector2i(x, y)
			if is_standing(c) and not reach.has(c):
				missing.append(c)
	return missing


## Groups cells (row-major order) into horizontal runs Vector3i(x0, row, x1).
static func runs(cells: Array[Vector2i]) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for c in cells:
		if not out.is_empty() and out[-1].y == c.y and out[-1].z == c.x - 1:
			out[-1].z = c.x
		else:
			out.append(Vector3i(c.x, c.y, c.x))
	return out


## Reached cells with no route to an extract (needs flood() first).
func stuck_cells(reach: Dictionary) -> Array[Vector2i]:
	var targets: Array[Vector2i] = []
	for c in reach:
		for e in level.extracts:
			if is_standing(c) and centre_in(c, e.rect):
				targets.append(c)
	var back := reverse_reach(targets)
	var stuck: Array[Vector2i] = []
	for c in reach:
		if not back.has(c):
			stuck.append(c)
	return stuck


static func cell_of(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / Level.TILE)), int(floor((p.y - 1) / Level.TILE)))


static func centre_in(c: Vector2i, r: Rect2) -> bool:
	return r.has_point(Vector2(c.x + 0.5, c.y + 0.5) * Level.TILE)


## True when a standing cell (not a mid-air ladder cell) lies in the rect.
func rect_reached(reach: Dictionary, r: Rect2) -> bool:
	for c in reach:
		if is_standing(c) and centre_in(c, r):
			return true
	return false


# --- grid model -------------------------------------------------------------

func _tile(c: Vector2i) -> Vector2i:
	if c.x < 0 or c.y < 0 or c.x >= Level.W or c.y >= Level.H:
		return Level.T_SOLID
	return level.get_cell_atlas_coords(c)


func is_solid(c: Vector2i) -> bool:
	return _tile(c) == Level.T_SOLID


func is_ladder(c: Vector2i) -> bool:
	var t := _tile(c)
	return t == Level.T_LADDER or t == Level.T_LADDER_TOP


func _floor_below(c: Vector2i) -> bool:
	var t := _tile(c + Vector2i.DOWN)
	return t == Level.T_SOLID or t == Level.T_PLATFORM or t == Level.T_LADDER_TOP


func is_standing(c: Vector2i) -> bool:
	return not is_solid(c) and _floor_below(c)


## Forward flood from start over the move graph. Builds graph for the reverse queries.
func flood(start: Vector2i) -> Dictionary:
	graph = {}
	var seen := {start: true}
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		var outs := _moves(c)
		graph[c] = outs
		for n in outs:
			if not seen.has(n):
				seen[n] = true
				queue.append(n)
	return seen


## Cells from which any of targets can be reached (BFS over reversed graph edges).
func reverse_reach(targets: Array[Vector2i]) -> Dictionary:
	var rev := {}
	for c in graph:
		for n in graph[c]:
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
	var can_exit := is_standing(c) or (is_ladder(c) and not is_solid(Vector2i(x, y - 1)))
	if can_exit:
		for dir in [-1, 1]:
			var n := Vector2i(x + dir, y)
			if not is_solid(n) and (is_standing(c) or not is_solid(Vector2i(n.x, n.y - 1))):
				_fall(n, out)
	# Drop down through a one-way platform / down a ladder.
	if not is_solid(c + Vector2i.DOWN):
		_fall(c + Vector2i.DOWN, out)
	# Climb a ladder.
	if is_ladder(c):
		var up := Vector2i(x, y - 1)
		if not is_solid(up) and (is_ladder(up) or _tile(c) == Level.T_LADDER_TOP):
			out.append(up)
	# Jumps: rise r (0..limit); dx columns across when the measured reach at that rise covers the gap.
	if is_standing(c):
		for r in jump_reach.size():
			if not _column_clear(x, y - 1, y - r - 1):
				break
			var max_dx := int(floor(jump_reach[r] / Level.TILE)) + 1
			for dx in range(-max_dx, max_dx + 1):
				if dx == 0 and r == 0:
					continue
				var t := Vector2i(x + dx, y - r)
				if _jump_lands(x, dx, y - r) and is_standing(t):
					out.append(t)
	return out


## All cells in column x from row hi (lower on screen) up to row lo are non-solid.
func _column_clear(x: int, hi: int, lo: int) -> bool:
	for yy in range(lo, hi + 1):
		if is_solid(Vector2i(x, yy)):
			return false
	return true


## Landing cell row ty (and the row above it) free in every column from x to x+dx.
func _jump_lands(x: int, dx: int, ty: int) -> bool:
	var step := 1 if dx > 0 else -1
	var cx := x
	while cx != x + dx:
		cx += step
		if is_solid(Vector2i(cx, ty)) or is_solid(Vector2i(cx, ty - 1)):
			return false
	return true


## Fall down column from c, recording every cell the player can stand on or grab.
func _fall(c: Vector2i, out: Array[Vector2i]) -> void:
	var yy := c.y
	while yy < Level.H:
		var cell := Vector2i(c.x, yy)
		if is_solid(cell):
			return
		if is_ladder(cell) or _floor_below(cell):
			out.append(cell)
		if _tile(cell + Vector2i.DOWN) == Level.T_SOLID:
			return
		yy += 1
