class_name FogOfWar
extends Node2D
## Client-side line-of-sight fog (presentation only; decides no outcome, D6).
## Entities in group GROUP (Dummy, Projectile, Fx) are shown only when one of
## their sample points is inside the exact sight polygon (D4); they are not
## remembered.
## Each physics tick: sight polygon from the player's eye (LineOfSight), grown
## +12 px into a terrain polygon, then every tile in the view rect is classified
## LIT / REMEMBERED / UNSEEN. Remembered terrain is explored memory (D1).
## Drawing (#19): one alpha pixel per tile in a level-sized texture, drawn once
## scaled by Level.TILE with linear filtering, so fog edges are soft. Each tile's
## alpha moves linearly toward its state's target (LIT 0, REMEMBERED
## remembered_alpha, UNSEEN 1): reveal in REVEAL_TIME, re-fog in REFOG_TIME.
## The fade is cosmetic; entity hiding stays instant and exact.
## Scoped to its World2D (#261): a fog hides and reveals only nodes in its own
## world and casts only around its own world's doors, so two views in one process
## never hide each other's entities. The static queries answer for one world when
## given a node or World2D, and for every world when given none. The sight polygon
## is a pure function of (eye, view rect, space state): see compute_sight().

enum { LIT, REMEMBERED, UNSEEN }

const GROUP := "fog_hidden"

const VIEW_GROW := 32.0 # covers shake (<= 4 px) and one frame of camera motion
const EYE_BOX := 16.0
const TERRAIN_GROW := 12.0 # > half a tile diagonal: a partly seen tile is lit
const FALLBACK_VIEW := Vector2(640, 360) # no camera (unit tests)
const REVEAL_TIME := 0.1 # seconds for fog to clear fully (alpha going down)
const REFOG_TIME := 0.3 # seconds for fog to close fully (alpha going up)
## A tile leaving LIT may skip its fade only this far outside the camera's
## screen: covers camera motion before render (look-ahead <= 80 px, scripted
## 200 px flicks in U12) plus the one-tile linear-filter bleed.
const SNAP_GROW := 256.0

@export var enabled := true
## Fog colour; must stay clearly darker than the clear colour (open air).
@export var fog_color := Color(0.02, 0.02, 0.035, 1.0)
## Fog alpha over remembered terrain: readable but obviously dimmer than lit.
@export var remembered_alpha := 0.55
## Every tile starts remembered instead of unseen. Read by setup().
@export var start_explored := false

## Optional clamp on the view: a Callable returning a Rect2 that the camera's view rect is intersected with on every
## compute. Unset offline (the view is exactly the camera's); the networked client sets it to the server's N13 sight
## rect for its avatar (#265), so its fog never shows terrain or entities the server would not send.
var view_clamp: Callable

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
var _lit_cells := PackedInt32Array() # indices lit on the last tick
var _bytes := PackedByteArray() # LA8 image data, [255, alpha 0..255] per tile
var _img: Image
var _tex: ImageTexture
var _anim := PackedInt32Array() # tiles whose alpha may differ from their target
var _in_anim := PackedByteArray() # W*H, 1 while the tile is in _anim
var _rem_byte := 140 # remembered_alpha as a byte, set by setup()
var _snapped := false # an off-screen tile was written outside _fade this tick
## Tiles whose alpha moved on the last tick, and the fade + upload share of
## last_tick_usec (P1 reporting).
var last_tiles_faded := 0
var last_fade_usec := 0


func _init() -> void:
	z_index = 100 # above tiles, entities and Fx (z 10); below CanvasLayers
	process_physics_priority = 100 # after the player and projectiles move
	process_priority = 100
	# Deliberate exception to the project's nearest filtering: the fog texture
	# has one pixel per tile, and linear filtering is what blends its edges
	# softly across a tile (#19). Sprites and tiles stay nearest.
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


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
	_lit_cells = PackedInt32Array()
	_anim = PackedInt32Array()
	_snapped = false
	_in_anim = PackedByteArray()
	_in_anim.resize(Level.W * Level.H)
	_rem_byte = roundi(remembered_alpha * 255.0)
	# Opaque (or dim) whole level before the first physics tick: a frame drawn
	# before any classification never shows unfogged terrain (cycle 4 M1).
	var a0 := _rem_byte / 255.0 if start_explored else 1.0
	_img = Image.create_empty(Level.W, Level.H, false, Image.FORMAT_LA8)
	_img.fill(Color(1, 1, 1, a0))
	_bytes = _img.get_data()
	_tex = ImageTexture.create_from_image(_img)
	queue_redraw()


func _enter_tree() -> void:
	_live.append(self)


func _exit_tree() -> void:
	_live.erase(self)


## The World2D `where` names: a World2D itself, a CanvasItem or other Node inside
## the tree (its viewport's world), or null when `where` is null or not in the tree.
static func _world_of(where: Variant) -> World2D:
	if where is World2D:
		return where
	if where is Node and is_instance_valid(where) and (where as Node).is_inside_tree():
		if where is CanvasItem:
			return (where as CanvasItem).get_world_2d()
		var vp := (where as Node).get_viewport()
		return vp.find_world_2d() if vp != null else null
	return null


## True while a live FogOfWar is enabled. `where` (see _world_of) limits it to
## fogs of that world; null (or a node outside the tree) counts every world.
static func hiding_active(where: Variant = null) -> bool:
	var world := _world_of(where)
	for f in _live:
		if f.enabled and (world == null or f.get_world_2d() == world):
			return true
	return false


## True when no enabled fog is live (in `where`'s world), or p is in sight of an
## enabled live fog of that world. Sound uses it to muffle out-of-sight sources (#20).
static func point_in_sight(p: Vector2, where: Variant = null) -> bool:
	var world := _world_of(where)
	var any := false
	for f in _live:
		if f.enabled and (world == null or f.get_world_2d() == world):
			any = true
			if f.is_point_visible(p):
				return true
	return not any


## Called by fog-occluded entities before or on entering the tree. Hides the node
## until the next fog pass, but only while an enabled fog is live in its world (D8),
## so a node spawned outside physics never flashes for a frame. Outside the tree
## the check waits for tree_entered, when the node's world is known.
static func register(node: CanvasItem) -> void:
	node.add_to_group(GROUP)
	if node.is_inside_tree():
		if hiding_active(node):
			node.visible = false
	else:
		node.tree_entered.connect(func() -> void:
			if hiding_active(node):
				node.visible = false, CONNECT_ONE_SHOT)


## The exact sight polygon for an eye: the view rect is merged with the EYE_BOX
## around the eye, then LineOfSight casts against `space`. Needs no camera, node
## or texture, so the server can call it. door_corners: closed-door corners (#45).
static func compute_sight(los: LineOfSight, space: PhysicsDirectSpaceState2D, eye: Vector2, view: Rect2,
		door_corners := PackedVector2Array()) -> PackedVector2Array:
	return los.polygon(space, eye, sight_view(view, eye), door_corners)


## The rect the sight polygon is cast in: the view merged with the EYE_BOX around the eye.
static func sight_view(view: Rect2, eye: Vector2) -> Rect2:
	return view.merge(Rect2(eye - Vector2.ONE * EYE_BOX / 2.0, Vector2.ONE * EYE_BOX))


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


## Fog alpha uploaded for cell (0 = clear, 1 = opaque), as rendered at the
## tile's centre. 0 when the fog is disabled or the cell is off the level.
func drawn_alpha(cell: Vector2i) -> float:
	if not enabled or _bytes.is_empty() or cell.x < 0 or cell.y < 0 or cell.x >= Level.W or cell.y >= Level.H:
		return 0.0
	return _bytes[(cell.y * Level.W + cell.x) * 2 + 1] / 255.0


## Terrain memory, one byte per tile (1 = seen at least once), row-major
## Level.W x Level.H. Shared by reference: read it, never write it (#23).
func seen_memory() -> PackedByteArray:
	return _seen


# --- compute -------------------------------------------------------------------

## Timed tick: classification, fade step and texture upload.
func _physics_process(delta: float) -> void:
	if not enabled or _level == null or not is_instance_valid(_player):
		return
	var t0 := Time.get_ticks_usec()
	_compute()
	var t1 := Time.get_ticks_usec()
	_fade(delta)
	last_fade_usec = Time.get_ticks_usec() - t1
	last_tick_usec = Time.get_ticks_usec() - t0


## Entity pass after every node's physics and process, so nodes spawned this
## frame are classified before it renders.
func _process(_delta: float) -> void:
	if not enabled:
		if not _revealed:
			var world := get_world_2d()
			for n in get_tree().get_nodes_in_group(GROUP):
				if (n as CanvasItem).get_world_2d() == world:
					(n as CanvasItem).visible = true
			_revealed = true
			queue_redraw() # clears the fog
		return
	if _revealed:
		_revealed = false
		queue_redraw()
	var world := get_world_2d()
	for n in get_tree().get_nodes_in_group(GROUP):
		if (n as CanvasItem).get_world_2d() == world:
			(n as CanvasItem).visible = _entity_visible(n)


## One texture rect over the whole level; the texture's content changes, the
## draw command does not. Reads no camera state (cycle 3 B1).
func _draw() -> void:
	if not enabled or _level == null or _tex == null:
		return
	var o := to_local(_level.global_position)
	draw_texture_rect(_tex, Rect2(o, Vector2(Level.W, Level.H) * Level.TILE), false, fog_color)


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
	if view_clamp.is_valid():
		view = view.intersection(view_clamp.call())
	_view = sight_view(view, eye)
	var world := get_world_2d()
	var door_corners := PackedVector2Array()
	for d in get_tree().get_nodes_in_group(Door.GROUP):
		if (d as Door).get_world_2d() == world:
			door_corners.append_array((d as Door).sight_corners())
	_poly = compute_sight(_los, world.direct_space_state, eye, view, door_corners)
	_terrain = _grow(_poly)
	var was_lit := _lit_cells
	_classify() # queues newly lit tiles that are not yet clear
	# Only tiles lit last tick or this tick can have changed target. A tile that
	# left LIT more than SNAP_GROW outside the camera's current screen snaps to
	# its target: nobody sees that fade, and it only adds fog.
	var scr := _view
	if _camera != null:
		scr = LineOfSight.screen_rect(_camera, get_viewport().get_visible_rect().size)
	scr = scr.grow(SNAP_GROW)
	var o := _level.global_position
	var t := float(Level.TILE)
	var sx0 := int(floor((scr.position.x - o.x) / t))
	var sx1 := int(floor((scr.end.x - o.x) / t))
	var sy0 := int(floor((scr.position.y - o.y) / t))
	var sy1 := int(floor((scr.end.y - o.y) / t))
	var rem := _rem_byte
	for i: int in was_lit:
		if _lit[i] or _in_anim[i]:
			continue
		var x := i % Level.W
		var y := i / Level.W
		if x < sx0 or x > sx1 or y < sy0 or y > sy1:
			_bytes[i * 2 + 1] = rem if _seen[i] else 255
			_snapped = true
		else:
			_in_anim[i] = 1
			_anim.append(i)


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
	for i in _lit_cells: # every cell lit last tick is listed (same as clearing its rect)
		_lit[i] = 0
	var origin := _level.global_position
	var t := float(Level.TILE)
	var c0 := clampi(int(floor((_view.position.x - origin.x) / t)), 0, Level.W - 1)
	var c1 := clampi(int(floor((_view.end.x - origin.x) / t)), 0, Level.W - 1)
	var r0 := clampi(int(floor((_view.position.y - origin.y) / t)), 0, Level.H - 1)
	var r1 := clampi(int(floor((_view.end.y - origin.y) / t)), 0, Level.H - 1)
	_lit_rect = Rect2i(c0, r0, c1 - c0 + 1, r1 - r0 + 1)
	_lit_cells = PackedInt32Array()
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
			for i in range(base + ca, base + cb + 1):
				_lit[i] = 1
				_seen[i] = 1
				_lit_cells.append(i)
				if _bytes[i * 2 + 1] != 0 and not _in_anim[i]:
					_in_anim[i] = 1
					_anim.append(i)
			k += 2


## Moves every animating tile's alpha toward its target (linear, reveal faster
## than re-fog), writes those pixels and uploads the texture if any moved.
## Alpha lives only in the image bytes; steps are in byte units.
func _fade(delta: float) -> void:
	last_tiles_faded = _anim.size()
	if _anim.is_empty():
		if _snapped:
			_snapped = false
			_img.set_data(Level.W, Level.H, false, Image.FORMAT_LA8, _bytes)
			_tex.update(_img)
		return
	_snapped = false
	var down := delta / REVEAL_TIME * 255.0
	var up := delta / REFOG_TIME * 255.0
	var rem := _rem_byte
	var keep := PackedInt32Array()
	for i: int in _anim:
		var t := 0 if _lit[i] else (rem if _seen[i] else 255)
		var k := i * 2 + 1
		var a := _bytes[k]
		if a < t:
			a = mini(roundi(a + up), t)
		elif a > t:
			a = maxi(roundi(a - down), t)
		_bytes[k] = a
		if a == t:
			_in_anim[i] = 0
		else:
			keep.append(i)
	_anim = keep
	_img.set_data(Level.W, Level.H, false, Image.FORMAT_LA8, _bytes)
	_tex.update(_img)
