extends SceneTree
## Headless level reachability test. Run: godot --headless --path . -s tests/test_level.gd
## Flood-fills standing cells from player_spawn over a grid model of the TileMap and
## checks every extract and the power switch are reachable by a fully loaded player.
## Moves modelled: walk, step/jump up (rise <= max-weight limit, with headroom),
## fall off edges, drop through one-way platforms, climb ladders.
## Approximation: a crouched player (1 tile) may walk through 1-tile gaps (crouch tunnel);
## jumps and step-ups need 2 tiles of headroom.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAX_JUMP_DX := 2

var _failures := 0
var _checks := 0
var _level: Level


func _initialize() -> void:
	await process_frame
	var player: Player = PLAYER_SCENE.instantiate()
	# Upward velocity scales by heavy_jump_factor at weight 1.0, so height scales by its square.
	var max_height := player.jump_height * player.heavy_jump_factor * player.heavy_jump_factor
	var rise_limit := int(floor(max_height / Level.TILE))
	player.free()
	print("max-weight jump height %.1fpx -> rise limit %d tiles" % [max_height, rise_limit])

	_level = Level.new()
	root.add_child(_level)
	var spawn := Vector2i(
		int(floor(_level.player_spawn.x / Level.TILE)),
		int(floor((_level.player_spawn.y - 1) / Level.TILE)))
	var reach := _flood(spawn, rise_limit)
	print("reachable cells: %d" % reach.size())
	check(reach.has(spawn), "spawn cell is a standing cell")
	for e in _level.extracts:
		check(_rect_reached(reach, e.rect), "extract '%s' reachable at max weight" % e.name)
	var sw := Vector2i(
		int(floor(_level.power_switch_pos.x / Level.TILE)),
		int(floor((_level.power_switch_pos.y - 1) / Level.TILE)))
	check(reach.has(sw), "power switch reachable at max weight")
	print("level tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _rect_reached(reach: Dictionary, r: Rect2) -> bool:
	for c in reach:
		var centre := Vector2(c.x + 0.5, c.y + 0.5) * Level.TILE
		if r.has_point(centre):
			return true
	return false


# --- grid model -------------------------------------------------------------

func _tile(c: Vector2i) -> Vector2i:
	if c.x < 0 or c.y < 0 or c.x >= Level.W or c.y >= Level.H:
		return Level.T_SOLID
	return _level.get_cell_atlas_coords(c)


func _solid(c: Vector2i) -> bool:
	return _tile(c) == Level.T_SOLID


func _ladder(c: Vector2i) -> bool:
	var t := _tile(c)
	return t == Level.T_LADDER or t == Level.T_LADDER_TOP


func _floor_below(c: Vector2i) -> bool:
	var t := _tile(c + Vector2i.DOWN)
	return t == Level.T_SOLID or t == Level.T_PLATFORM or t == Level.T_LADDER_TOP


func _standing(c: Vector2i) -> bool:
	return not _solid(c) and _floor_below(c)


func _flood(start: Vector2i, rise_limit: int) -> Dictionary:
	var seen := {}
	var queue: Array[Vector2i] = []
	_add(start, seen, queue)
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		var x := c.x
		var y := c.y
		for dir in [-1, 1]:
			# Walk or step off an edge (falls until it lands).
			var n := Vector2i(x + dir, y)
			if not _solid(n):
				_fall(n, seen, queue)
		# Drop down through a one-way platform / down a ladder.
		if not _solid(c + Vector2i.DOWN):
			_fall(c + Vector2i.DOWN, seen, queue)
		# Ladders.
		if _ladder(c):
			var up := Vector2i(x, y - 1)
			if not _solid(up) and (_ladder(up) or _tile(c) == Level.T_LADDER_TOP):
				_add(up, seen, queue)
		# Jumps: rise r (0..limit), horizontal distance up to MAX_JUMP_DX.
		if _standing(c):
			for r in range(0, rise_limit + 1):
				if not _column_clear(x, y - 1, y - r - 1):
					break
				for dx in range(-MAX_JUMP_DX, MAX_JUMP_DX + 1):
					if dx == 0 and r == 0:
						continue
					var t := Vector2i(x + dx, y - r)
					if _jump_lands(x, dx, y - r) and _standing(t):
						_add(t, seen, queue)
	return seen


## All cells in column x from row hi (lower on screen) up to row lo are non-solid.
func _column_clear(x: int, hi: int, lo: int) -> bool:
	for yy in range(lo, hi + 1):
		if _solid(Vector2i(x, yy)):
			return false
	return true


## Landing cell row ty (and the row above it) free in every column from x to x+dx.
func _jump_lands(x: int, dx: int, ty: int) -> bool:
	var step := 1 if dx > 0 else -1
	var cx := x
	while cx != x + dx:
		cx += step
		if _solid(Vector2i(cx, ty)) or _solid(Vector2i(cx, ty - 1)):
			return false
	return true


## Fall down column from c, recording every cell the player can stand on or grab.
func _fall(c: Vector2i, seen: Dictionary, queue: Array[Vector2i]) -> void:
	var yy := c.y
	while yy < Level.H:
		var cell := Vector2i(c.x, yy)
		if _solid(cell):
			return
		if _ladder(cell) or _floor_below(cell):
			_add(cell, seen, queue)
		if _tile(cell + Vector2i.DOWN) == Level.T_SOLID:
			return
		yy += 1


func _add(c: Vector2i, seen: Dictionary, queue: Array[Vector2i]) -> void:
	if not seen.has(c):
		seen[c] = true
		queue.append(c)
