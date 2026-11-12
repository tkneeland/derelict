class_name FogOfWar
extends Node2D
## Client-side line-of-sight fog (presentation only; decides no outcome, D6).
## Entities in group GROUP (Dummy, Projectile, Fx) are shown only when one of
## their sample points is inside the exact sight polygon (D4); they are not
## remembered.
## Each physics tick: sight polygon from the player's eye (LineOfSight), grown
## +12 px into a terrain polygon, then every tile in the view rect is classified
## LIT / REMEMBERED / UNSEEN. Remembered terrain is explored memory (D1).

enum { LIT, REMEMBERED, UNSEEN }

const GROUP := "fog_hidden"

const VIEW_GROW := 32.0 # covers shake (<= 4 px) and one frame of camera motion
const EYE_BOX := 16.0
const TERRAIN_GROW := 12.0 # > half a tile diagonal: a partly seen tile is lit
const FALLBACK_VIEW := Vector2(640, 360) # no camera (unit tests)

@export var enabled := true
@export var fog_color := Color(0.05, 0.05, 0.08, 0.72)
## Every tile starts remembered instead of unseen. Read by setup().
@export var start_explored := false

## Duration of the last physics-tick compute, in microseconds.
var last_tick_usec := 0

## Every FogOfWar currently in a tree. A list, not a flag, so the deferred
## teardown of another world cannot switch hiding off (cycle 3 W1).
static var _live: Array[FogOfWar] = []

var _level: Level
var _player: Player
var _camera: Camera2D
var _los: LineOfSight
var _poly := PackedVector2Array() # exact sight polygon (entities, D4)
var _terrain := PackedVector2Array() # grown polygon (tiles)
var _view := Rect2()
var _lit := PackedByteArray() # W*H, 1 = lit this tick
var _seen := PackedByteArray() # W*H, 1 = lit at least once
var _lit_rect := Rect2i() # cells classified on the last tick (only these can be lit)
var _revealed := false # disabled fog has already shown every hidden entity


func _init() -> void:
	z_index = 100 # above tiles, entities and Fx (z 10); below CanvasLayers
	process_physics_priority = 100 # after the player and projectiles move
	process_priority = 100


## camera may be null: the view rect then falls back to 640x360 around the eye.
func setup(level: Level, player: Player, camera: Camera2D) -> void:
	_level = level
	_player = player
	_camera = camera
	_los = LineOfSight.new(level)
	_lit = PackedByteArray()
	_lit.resize(Level.W * Level.H)
	_seen = PackedByteArray()
	_seen.resize(Level.W * Level.H)
	_seen.fill(1 if start_explored else 0)
	_poly = PackedVector2Array()
	_terrain = PackedVector2Array()
	_lit_rect = Rect2i()


func _enter_tree() -> void:
	_live.append(self)


func _exit_tree() -> void:
	_live.erase(self)


## True while any live FogOfWar is enabled.
static func hiding_active() -> bool:
	for f in _live:
		if f.enabled:
			return true
	return false


## Called by fog-occluded entities before or on entering the tree. Hides the node
## until the next fog pass, but only while an enabled fog is live (D8), so a
## node spawned outside physics never flashes for a frame.
static func register(node: CanvasItem) -> void:
	node.add_to_group(GROUP)
	if hiding_active():
		node.visible = false


# --- test / query API ---------------------------------------------------------

func sight_polygon() -> PackedVector2Array:
	return _poly


## True when p is inside the exact sight polygon. False before the first tick.
func is_point_visible(p: Vector2) -> bool:
	return _poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, _poly)


func tile_state(cell: Vector2i) -> int:
	if cell.x < 0 or cell.y < 0 or cell.x >= Level.W or cell.y >= Level.H:
		return UNSEEN
	var i := cell.y * Level.W + cell.x
	if _lit[i]:
		return LIT
	return REMEMBERED if _seen[i] else UNSEEN


func view_rect() -> Rect2:
	return _view


# --- compute -------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if not enabled or _level == null or _player == null:
		return
	var t0 := Time.get_ticks_usec()
	_compute()
	last_tick_usec = Time.get_ticks_usec() - t0


## Entity pass after every node's physics and process, so nodes spawned this
## frame are classified before it renders.
func _process(_delta: float) -> void:
	if not enabled:
		if not _revealed:
			for n in get_tree().get_nodes_in_group(GROUP):
				(n as CanvasItem).visible = true
			_revealed = true
		return
	_revealed = false
	for n in get_tree().get_nodes_in_group(GROUP):
		(n as CanvasItem).visible = _entity_visible(n)
	queue_redraw()


func _entity_visible(n: Node) -> bool:
	if n.has_method("fog_sample_points"):
		for p: Vector2 in n.call("fog_sample_points"):
			if is_point_visible(p):
				return true
		return false
	return is_point_visible((n as Node2D).global_position)


func _compute() -> void:
	var eye := _player.global_position + _player.shoulder_local()
	var view: Rect2
	if _camera != null:
		view = LineOfSight.screen_rect(_camera, get_viewport().get_visible_rect().size).grow(VIEW_GROW)
	else:
		view = Rect2(eye - FALLBACK_VIEW / 2.0, FALLBACK_VIEW)
	_view = view.merge(Rect2(eye - Vector2.ONE * EYE_BOX / 2.0, Vector2.ONE * EYE_BOX))
	_poly = _los.polygon(get_world_2d().direct_space_state, eye, _view)
	_terrain = _grow(_poly)
	_classify()


## +TERRAIN_GROW px offset. More than one result has not been observed for
## star-shaped input; if it happens, keep the largest and warn (never assert).
func _grow(poly: PackedVector2Array) -> PackedVector2Array:
	if poly.size() < 3:
		return PackedVector2Array()
	var parts := Geometry2D.offset_polygon(poly, TERRAIN_GROW)
	if parts.is_empty():
		return PackedVector2Array()
	if parts.size() > 1:
		push_warning("FogOfWar: offset_polygon returned %d polygons; using the largest" % parts.size())
	var best: PackedVector2Array = parts[0]
	var best_area := _area(best)
	for i in range(1, parts.size()):
		var a := _area(parts[i])
		if a > best_area:
			best = parts[i]
			best_area = a
	return best


func _area(p: PackedVector2Array) -> float:
	var s := 0.0
	for i in p.size():
		var a := p[i]
		var b := p[(i + 1) % p.size()]
		s += a.x * b.y - b.x * a.y
	return absf(s) * 0.5


## Clears last tick's lit cells, then lights every cell in the view rect whose
## centre is inside the terrain polygon (scanline per row) and marks it seen.
func _classify() -> void:
	for y in range(_lit_rect.position.y, _lit_rect.end.y):
		var base := y * Level.W
		for x in range(_lit_rect.position.x, _lit_rect.end.x):
			_lit[base + x] = 0
	var origin := _level.global_position
	var t := float(Level.TILE)
	var c0 := clampi(int(floor((_view.position.x - origin.x) / t)), 0, Level.W - 1)
	var c1 := clampi(int(floor((_view.end.x - origin.x) / t)), 0, Level.W - 1)
	var r0 := clampi(int(floor((_view.position.y - origin.y) / t)), 0, Level.H - 1)
	var r1 := clampi(int(floor((_view.end.y - origin.y) / t)), 0, Level.H - 1)
	_lit_rect = Rect2i(c0, r0, c1 - c0 + 1, r1 - r0 + 1)
	var n := _terrain.size()
	if n < 3:
		return
	# Bucket each edge's crossings with the tile-row centre lines.
	var xs: Array[PackedFloat32Array] = []
	xs.resize(r1 - r0 + 1)
	for i in xs.size():
		xs[i] = PackedFloat32Array()
	for i in n:
		var a := _terrain[i] - origin
		var b := _terrain[(i + 1) % n] - origin
		if a.y == b.y:
			continue
		var lo := minf(a.y, b.y)
		var hi := maxf(a.y, b.y)
		# rows whose centre yc satisfies lo <= yc < hi
		var ra := maxi(int(ceil((lo - t / 2.0) / t)), r0)
		var rb := mini(int(ceil((hi - t / 2.0) / t)) - 1, r1)
		for r in range(ra, rb + 1):
			var yc := r * t + t / 2.0
			xs[r - r0].append(a.x + (yc - a.y) * (b.x - a.x) / (b.y - a.y))
	for r in range(r0, r1 + 1):
		var row := xs[r - r0]
		if row.size() < 2:
			continue
		row.sort()
		var base := r * Level.W
		var k := 0
		while k + 1 < row.size():
			# columns whose centre lies in [row[k], row[k+1]]
			var ca := maxi(int(ceil((row[k] - t / 2.0) / t)), c0)
			var cb := mini(int(floor((row[k + 1] - t / 2.0) / t)), c1)
			for c in range(ca, cb + 1):
				_lit[base + c] = 1
				_seen[base + c] = 1
			k += 2
