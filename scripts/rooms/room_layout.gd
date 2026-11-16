class_name RoomLayout
extends RefCounted
## A derelict assembled from room chunks (#35). Pure data, deterministic per seed so a server and its clients build
## the same map: a seeded spanning tree over a grid of room cells plus a few loops, a start room, 2-3 extracts (the
## last one powered) and the power switch far from the start, the captain's lair (#34, on the bottom floor when it
## can be), one set piece, and the rest normal rooms. Each cell
## picks a room tagged for its role, preferring rooms not seen last raid (`avoid`, a soft avoid) and not yet used on
## this map, and is mirrored at random. Level paints the tiles and converts the marker tiles to pixels.
## Big rooms and irregular maps (#118): on a full-size grid a few cells are left empty (solid hull, never cutting the map
## in two) and 2-4 multi-cell rooms (RoomChunk.size) are placed on free cells first; the rest are 1x1 rooms. The graph
## joins rooms, not cells: an edge is still one cell edge (a doorway or a ladder) between two different rooms, and the
## cells inside a big room are one open space. The special roles (start, extracts, power, lair, vault, set piece) go to
## 1x1 cells; big rooms play the normal role.

const DEFAULT_CELLS := Vector2i(8, 4)
## Extracts sit at least this many rooms (over open sockets) from the start when the map allows it.
const FAR_ROOMS := 4
## Gunners and crawlers per map (the design's 6 and 3).
const GUNNERS := 6
const CRAWLERS := 3
## Scavengers per map (#106), on `m` spots no gunner took: each spot has SCAV_CHANCE, topped up to SCAVS.
const SCAVS := 2
const SCAV_CHANCE := 0.3
## Spitters per map (#187), spread over every floor; picked last so every earlier pick is unchanged.
const SPITTERS := 3
## Brutes per map (#189): 0 to BRUTES (rolled by seed), from `b` spots at least BRUTE_MIN_ROOMS rooms from the start; picked after the spitters so every earlier pick is unchanged.
const BRUTES := 2
const BRUTE_MIN_ROOMS := 3
## Crawler swarms per map (#188): 0 to SWARMS (rolled by seed) from `w` spots at least SWARM_MIN_ROOMS rooms from the start, each SWARM_MIN to SWARM_MAX crawlers (rolled by seed). Picked after the brutes so every earlier pick is unchanged.
const SWARMS := 2
const SWARM_MIN_ROOMS := 2
const SWARM_MIN := 5
const SWARM_MAX := 8
## Vent moths per map (#190): 0 to MOTHS (rolled by seed) from the `v` ceiling spots in big rooms (a `v` is only valid in a big room). Picked after the swarms so every earlier pick is unchanged.
const MOTHS := 3
## Crates per map (the design's 8), spread over the floors from the `C` spots and the `?` spots that rolled in.
const CRATES := 8
## The vault sits at least this many rooms from the start.
const VAULT_ROOMS := 3
## Chance an open side socket gets a door.
const DOOR_CHANCE := 0.35
## Chance of the 50% variant markers (`?` crate, `l` light).
const MAYBE_CHANCE := 0.5
## Big rooms and empty cells (#118) only on grids at least this many cells, so small test grids keep every role.
const IRREGULAR_MIN_CELLS := 24
## Empty (solid hull) cells per map, on the grid's border above the bottom floor.
const EMPTY_MIN := 1
const EMPTY_MAX := 4
## Big rooms per map, and the most cells they may cover together.
const BIG_MIN := 2
const BIG_MAX := 4
const BIG_MAX_CELLS := 10
## Bottom-floor cells kept for 1x1 rooms (the lair wants the bottom floor).
const BOTTOM_FREE := 4

var cells := DEFAULT_CELLS
var w := 0
var h := 0
## Tile chars, row-major: `#`, `-`, `H` or `.`.
var tiles := PackedByteArray()
## Cell -> placed RoomChunk (already mirrored when is_mirrored). Every cell a big room covers maps to the same room;
## empty cells have no entry.
var rooms := {}
## Covered cell -> its room's origin (top-left) cell; a 1x1 room's cell is its own origin.
var origins := {}
## Empty cells (#118): solid hull, no room.
var empty := {}
## Cell -> role: "start", "extract", "power", "boss", "vault", "set_piece" or "normal" (every covered cell).
var roles := {}
## Open connections, each [a, b] with b right of or below a: one cell edge between two different rooms.
var edges: Array = []
var start := Vector2i(-1, -1)
var extract_cells: Array[Vector2i] = []
## Extract cell -> {kind, hidden} (#98); the conditional and smuggler cells.
var extract_kinds := {}
var conditional_cell := Vector2i(-1, -1)
var smuggler_cell := Vector2i(-1, -1)
var power_cell := Vector2i(-1, -1)
var set_piece_cell := Vector2i(-1, -1)
## The boss lair's cell (#34), or (-1, -1) when the map has none.
var lair_cell := Vector2i(-1, -1)
## The vault's cell (#93, at least VAULT_ROOMS rooms from the start), its locked door (`K`) and its 2-3 crate spots (`T`).
var vault_cell := Vector2i(-1, -1)
var vault_door := Vector2i(-1, -1)
var vault_crates: Array[Vector2i] = []
# Markers in tile coords (the standing cell, or the light's cell).
var spawn := Vector2i.ZERO
var switch := Vector2i.ZERO
var mobs: Array[Vector2i] = []
var crawlers: Array[Vector2i] = []
var scavs: Array[Vector2i] = []
var spitters: Array[Vector2i] = []
var brutes: Array[Vector2i] = []
## Crawler swarm spots (#188) and the crawler count of each (parallel arrays).
var swarms: Array[Vector2i] = []
var swarm_sizes: Array[int] = []
## Vent moth perches (#190): the `v` cells (empty, directly under a ceiling tile) picked for this map.
var moths: Array[Vector2i] = []
var crates: Array[Vector2i] = []
var lights: Array[Vector2i] = []
var doors: Array[Vector2i] = []
## The captain's spawn (`B`) and the lair's crawler vents (`V`), from the boss room only (#34).
var boss := Vector2i(-1, -1)
var vents: Array[Vector2i] = []
## {name, tiles: Rect2i (3 tall, standing on the floor), conditional}.
var extracts: Array[Dictionary] = []

var _rng := RandomNumberGenerator.new()
## False skips the paid smuggler extract (#98); the guided first raid (#103) has none.
var _want_smuggler := true
var _open := {}
## Room id -> times used on this map (the pick prefers unused rooms).
var _uses := {}


static func assemble(seed: int, pool: Array[RoomChunk], grid := DEFAULT_CELLS,
		avoid := PackedStringArray(), smuggler := true) -> RoomLayout:
	var l := RoomLayout.new()
	l._want_smuggler = smuggler
	l.cells = grid
	l.w = grid.x * RoomChunk.W
	l.h = grid.y * RoomChunk.H
	l._rng.seed = seed
	l._pick_empty()
	l._place_big(pool, avoid)
	l._build_graph()
	l._assign_roles()
	l._pick_rooms(pool, avoid)
	l._paint()
	l._carve()
	l._pick_mobs()
	return l


## Tile char at (x, y); `#` outside the map.
func tile(x: int, y: int) -> String:
	if x < 0 or y < 0 or x >= w or y >= h:
		return "#"
	return String.chr(tiles[y * w + x])


## Distinct room ids on this map, sorted.
func room_ids() -> PackedStringArray:
	var ids := {}
	for c in rooms:
		ids[rooms[c].id] = true
	var out := PackedStringArray(ids.keys())
	out.sort()
	return out


## Everything that makes the map what it is, for comparing two assemblies.
func signature() -> String:
	var placed := []
	for cy in cells.y:
		for cx in cells.x:
			var c := Vector2i(cx, cy)
			if not rooms.has(c):
				placed.append("_")
				continue
			var r: RoomChunk = rooms[c]
			placed.append("%s%s@%s" % [r.id, "~" if r.is_mirrored else "", origins[c]])
	return "%s|%s|%s" % [tiles.get_string_from_ascii(), placed, [spawn, switch, mobs, crawlers, scavs, crates, lights, doors, extracts, boss, vents, vault_door, vault_crates, spitters, brutes, swarms, swarm_sizes, moths]]


func is_open(a: Vector2i, b: Vector2i) -> bool:
	return _open.has(_key(a, b))


## The origin (top-left) cell of the room covering c; c itself for a 1x1 room or an empty cell.
func origin_of(c: Vector2i) -> Vector2i:
	return origins.get(c, c)


## True when a and b are covered by the same room.
func same_room(a: Vector2i, b: Vector2i) -> bool:
	return origins.has(a) and origins.has(b) and origins[a] == origins[b]


## The room covering tile t (null in an empty cell) and t in that room's own coordinates.
func room_at_tile(t: Vector2i) -> RoomChunk:
	return rooms.get(Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H))


func local_of_tile(t: Vector2i) -> Vector2i:
	var o := origin_of(Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H))
	return t - Vector2i(o.x * RoomChunk.W, o.y * RoomChunk.H)


## Tile rect of the room covering cell c.
func room_rect(c: Vector2i) -> Rect2i:
	var o := origin_of(c)
	var sz: Vector2i = rooms[c].size if rooms.has(c) else Vector2i.ONE
	return Rect2i(o.x * RoomChunk.W, o.y * RoomChunk.H, sz.x * RoomChunk.W, sz.y * RoomChunk.H)


## The placed rooms by origin cell, row-major.
func room_origins() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in _all_cells():
		if origins.get(c, c) == c:
			out.append(c)
	return out


## Cell count per room shape on this map, e.g. {"1x1": 20, "2x1": 2}: counts rooms, not cells.
func shape_counts() -> Dictionary:
	var out := {}
	for o in room_origins():
		var sz: Vector2i = rooms[o].size
		var k := "%dx%d" % [sz.x, sz.y]
		out[k] = out.get(k, 0) + 1
	return out


# --- graph --------------------------------------------------------------------

func _key(a: Vector2i, b: Vector2i) -> Vector4i:
	if b.y < a.y or (b.y == a.y and b.x < a.x):
		var t := a
		a = b
		b = t
	return Vector4i(a.x, a.y, b.x, b.y)


func _add_edge(a: Vector2i, b: Vector2i) -> void:
	var k := _key(a, b)
	_open[k] = true
	edges.append([Vector2i(k.x, k.y), Vector2i(k.z, k.w)])


func _in_grid(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < cells.x and c.y < cells.y


## Grid neighbours of c that are not empty hull.
func _neighbours(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if _in_grid(c + d) and not empty.has(c + d):
			out.append(c + d)
	return out


## Cells covered by the room whose origin is o.
func _room_cells(o: Vector2i) -> Array[Vector2i]:
	var sz: Vector2i = rooms[o].size if rooms.has(o) else Vector2i.ONE
	var out: Array[Vector2i] = []
	for dy in sz.y:
		for dx in sz.x:
			out.append(o + Vector2i(dx, dy))
	return out


## Cell edges [mine, theirs] from the room at origin o to other rooms.
func _links(o: Vector2i) -> Array:
	var out: Array = []
	for c in _room_cells(o):
		for n in _neighbours(c):
			if origin_of(n) != o:
				out.append([c, n])
	return out


## Random depth-first spanning tree over the rooms (a cell edge per step), then a few loops.
func _build_graph() -> void:
	for c in _all_cells():
		if not origins.has(c):
			origins[c] = c
	var nodes := room_origins()
	var first: Vector2i = nodes[_rng.randi_range(0, nodes.size() - 1)]
	var seen := {first: true}
	var stack: Array[Vector2i] = [first]
	while not stack.is_empty():
		var o: Vector2i = stack[-1]
		var fresh := _links(o).filter(func(e: Array) -> bool: return not seen.has(origin_of(e[1])))
		if fresh.is_empty():
			stack.pop_back()
			continue
		var e: Array = fresh[_rng.randi_range(0, fresh.size() - 1)]
		_add_edge(e[0], e[1])
		var n := origin_of(e[1])
		seen[n] = true
		stack.append(n)
	var spare: Array = []
	for c in _all_cells():
		for n in [c + Vector2i.RIGHT, c + Vector2i.DOWN]:
			if _in_grid(n) and not empty.has(n) and not same_room(c, n) and not is_open(c, n):
				spare.append([c, n])
	_shuffle(spare)
	var loops := mini(_rng.randi_range(2, 5), spare.size())
	for i in loops:
		_add_edge(spare[i][0], spare[i][1])


## Rooms (over open sockets) from the room covering `from`, for every covered cell; a big room's cells share a distance.
func _distances(from: Vector2i) -> Dictionary:
	var start_o := origin_of(from)
	var by_room := {start_o: 0}
	var queue: Array[Vector2i] = [start_o]
	while not queue.is_empty():
		var o: Vector2i = queue.pop_front()
		for e in _links(o):
			var n := origin_of(e[1])
			if is_open(e[0], e[1]) and not by_room.has(n):
				by_room[n] = by_room[o] + 1
				queue.append(n)
	var dist := {}
	for c in _all_cells():
		if by_room.has(origin_of(c)):
			dist[c] = by_room[origin_of(c)]
	return dist


func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var t = a[i]
		a[i] = a[j]
		a[j] = t


## Kinds for the picked extract cells (#98): the first is always a visible open exit, the last (with 2+) is powered, a
## middle one is a one-shot half the time, else open and hidden a third of the time.
func _assign_extract_kinds() -> void:
	var n := extract_cells.size()
	for i in n:
		var c := extract_cells[i]
		if i == 0:
			extract_kinds[c] = {"kind": "open", "hidden": false}
		elif i == n - 1:
			conditional_cell = c
			extract_kinds[c] = {"kind": "conditional", "hidden": false}
		elif _rng.randf() < 0.4:
			extract_kinds[c] = {"kind": "oneshot", "hidden": false}
		else:
			extract_kinds[c] = {"kind": "open", "hidden": _rng.randf() < 0.5}


# --- roles --------------------------------------------------------------------

## Covered (non-empty) cells, row-major.
func _all_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cy in cells.y:
		for cx in cells.x:
			if not empty.has(Vector2i(cx, cy)):
				out.append(Vector2i(cx, cy))
	return out


func _assign_roles() -> void:
	var all := _all_cells()
	for c in rooms: # big rooms are placed already and play the normal role
		roles[c] = "normal"
	var free_cells := all.filter(func(c: Vector2i) -> bool: return not roles.has(c))
	start = free_cells[_rng.randi_range(0, free_cells.size() - 1)]
	roles[start] = "start"
	var from_start := _distances(start)
	var far_from: Array[Dictionary] = [from_start]
	var want := _rng.randi_range(2, 3)
	for i in want:
		var c := _pick_far(far_from, FAR_ROOMS)
		if c.x < 0:
			break
		extract_cells.append(c)
		roles[c] = "extract"
		far_from.append(_distances(c))
	_assign_extract_kinds()
	# The paid smuggler (#98): one more extract room, always hidden.
	var sc := _pick_far(far_from, FAR_ROOMS) if _want_smuggler else Vector2i(-1, -1)
	if sc.x >= 0:
		smuggler_cell = sc
		extract_cells.append(sc)
		roles[sc] = "extract"
		extract_kinds[sc] = {"kind": "smuggler", "hidden": true}
		far_from.append(_distances(sc))
	power_cell = _pick_far(far_from, 3)
	roles[power_cell] = "power"
	_pick_lair(from_start)
	_pick_vault(from_start)
	var mid := all.filter(func(c: Vector2i) -> bool: return not roles.has(c) and from_start[c] >= 2)
	if mid.is_empty():
		mid = all.filter(func(c: Vector2i) -> bool: return not roles.has(c))
	if not mid.is_empty():
		set_piece_cell = mid[_rng.randi_range(0, mid.size() - 1)]
		roles[set_piece_cell] = "set_piece"
	for c in all:
		if not roles.has(c):
			roles[c] = "normal"


## The boss lair (#34): a free cell on the bottom floor at least 2 rooms from the start, else any free bottom-floor
## cell, else any free cell. The map is one connected graph, so the lair is always reachable.
func _pick_lair(from_start: Dictionary) -> void:
	var free := _all_cells().filter(func(c: Vector2i) -> bool: return not roles.has(c))
	var bottom := free.filter(func(c: Vector2i) -> bool: return c.y == cells.y - 1)
	var options := bottom.filter(func(c: Vector2i) -> bool: return from_start[c] >= 2)
	if options.is_empty():
		options = bottom
	if options.is_empty():
		options = free
	if options.is_empty():
		return
	lair_cell = options[_rng.randi_range(0, options.size() - 1)]
	roles[lair_cell] = "boss"


## The vault (#93): a free cell at least VAULT_ROOMS rooms from the start, else the farthest free cell.
func _pick_vault(from_start: Dictionary) -> void:
	var free := _all_cells().filter(func(c: Vector2i) -> bool: return not roles.has(c))
	if free.is_empty():
		return
	var far := free.filter(func(c: Vector2i) -> bool: return from_start[c] >= VAULT_ROOMS)
	if far.is_empty():
		var best := 0
		for c in free:
			best = maxi(best, from_start[c])
		far = free.filter(func(c: Vector2i) -> bool: return from_start[c] == best)
	vault_cell = far[_rng.randi_range(0, far.size() - 1)]
	roles[vault_cell] = "vault"


## A free cell far from everything in far_from (scores by the nearest), at least min_start rooms from the start
## when possible; one of the 3 best at random.
func _pick_far(far_from: Array[Dictionary], min_start: int) -> Vector2i:
	var free := _all_cells().filter(func(c: Vector2i) -> bool: return not roles.has(c))
	if free.is_empty():
		return Vector2i(-1, -1)
	var best_start := 0
	for c in free:
		best_start = maxi(best_start, far_from[0][c])
	var need := mini(min_start, best_start)
	var scored: Array = []
	for c in free:
		if far_from[0][c] < need:
			continue
		var s := 1 << 20
		for d in far_from:
			s = mini(s, d[c])
		scored.append([s, c])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] or (a[0] == b[0] and (a[1].y < b[1].y or (a[1].y == b[1].y and a[1].x < b[1].x))))
	return scored[_rng.randi_range(0, mini(3, scored.size()) - 1)][1]


# --- shape: empty cells and big rooms (#118) -------------------------------------------

func _irregular() -> bool:
	return cells.x * cells.y >= IRREGULAR_MIN_CELLS


## EMPTY_MIN..EMPTY_MAX cells on the grid's border above the bottom floor become solid hull, each only if the rest
## stays one connected piece.
func _pick_empty() -> void:
	if not _irregular():
		return
	var want := _rng.randi_range(EMPTY_MIN, EMPTY_MAX)
	var options: Array = []
	for c in _all_cells():
		if c.y < cells.y - 1 and (c.y == 0 or c.x == 0 or c.x == cells.x - 1):
			options.append(c)
	_shuffle(options)
	for c: Vector2i in options:
		if empty.size() >= want:
			break
		empty[c] = true
		if not _cells_connected():
			empty.erase(c)


## True when every covered cell is reachable from the first over grid neighbours.
func _cells_connected() -> bool:
	var all := _all_cells()
	if all.is_empty():
		return false
	var seen := {all[0]: true}
	var queue: Array[Vector2i] = [all[0]]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		for n in _neighbours(c):
			if not seen.has(n):
				seen[n] = true
				queue.append(n)
	return seen.size() == all.size()


## BIG_MIN..BIG_MAX big rooms on free cells, before any 1x1 room: each pick prefers rooms not used on this map and not
## seen last raid (the same soft avoid as 1x1 rooms), takes a random spot it fits, and is mirrored at random. Together
## they cover at most BIG_MAX_CELLS cells and leave BOTTOM_FREE bottom-floor cells for 1x1 rooms.
func _place_big(pool: Array[RoomChunk], avoid: PackedStringArray) -> void:
	if not _irregular():
		return
	var bigs := pool.filter(func(r: RoomChunk) -> bool: return r.is_big() and r.has_tag("normal"))
	var want := _rng.randi_range(BIG_MIN, BIG_MAX)
	var covered := 0
	for i in want:
		var scored: Array = []
		for r: RoomChunk in bigs:
			scored.append([_uses.get(r.id, 0) * 2 + (1 if avoid.has(r.id) else 0), _rng.randi(), r])
		scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
		for e in scored:
			var r: RoomChunk = e[2]
			if covered + r.size.x * r.size.y > BIG_MAX_CELLS:
				continue
			var spots := _spots_for(r.size)
			if spots.is_empty():
				continue
			var o: Vector2i = spots[_rng.randi_range(0, spots.size() - 1)]
			var placed := r.mirrored() if _rng.randf() < 0.5 else r
			for dy in r.size.y:
				for dx in r.size.x:
					rooms[o + Vector2i(dx, dy)] = placed
					origins[o + Vector2i(dx, dy)] = o
			_uses[r.id] = _uses.get(r.id, 0) + 1
			covered += r.size.x * r.size.y
			break


## Origins where a room of size sz fits on covered cells no room holds yet, keeping BOTTOM_FREE bottom-floor cells.
func _spots_for(sz: Vector2i) -> Array[Vector2i]:
	var bottom_free := 0
	for x in cells.x:
		var c := Vector2i(x, cells.y - 1)
		if not empty.has(c) and not rooms.has(c):
			bottom_free += 1
	var out: Array[Vector2i] = []
	for o in _all_cells():
		var fits := true
		for dy in sz.y:
			for dx in sz.x:
				var c := o + Vector2i(dx, dy)
				fits = fits and _in_grid(c) and not empty.has(c) and not rooms.has(c)
		if fits and o.y + sz.y == cells.y and bottom_free - sz.x < BOTTOM_FREE:
			fits = false
		if fits:
			out.append(o)
	return out


# --- rooms ----------------------------------------------------------------------

func _pick_rooms(pool: Array[RoomChunk], avoid: PackedStringArray) -> void:
	var uses := _uses
	var small := pool.filter(func(r: RoomChunk) -> bool: return not r.is_big())
	for c in _all_cells():
		if rooms.has(c):
			continue
		var role: String = roles[c]
		var options := small.filter(func(r: RoomChunk) -> bool: return r.has_tag(role))
		if options.is_empty():
			options = small.filter(func(r: RoomChunk) -> bool: return r.has_tag("normal"))
		var near := {}
		for n in [c + Vector2i.LEFT, c + Vector2i.UP]:
			if rooms.has(n):
				near[rooms[n].id] = true
		var best := 1 << 20
		var picks: Array = []
		for r: RoomChunk in options:
			var score: int = uses.get(r.id, 0) * 2 + (1 if avoid.has(r.id) else 0) + (4 if near.has(r.id) else 0)
			if score < best:
				best = score
				picks = [r]
			elif score == best:
				picks.append(r)
		var room: RoomChunk = picks[_rng.randi_range(0, picks.size() - 1)]
		uses[room.id] = uses.get(room.id, 0) + 1
		rooms[c] = room.mirrored() if _rng.randf() < 0.5 else room


# --- tiles and markers ------------------------------------------------------

func _put(x: int, y: int, ch: String) -> void:
	tiles[y * w + x] = ch.unicode_at(0)


func _paint() -> void:
	tiles.resize(w * h)
	tiles.fill("#".unicode_at(0))
	for c in room_origins():
		var r: RoomChunk = rooms[c]
		var role: String = roles[c]
		var o := Vector2i(c.x * RoomChunk.W, c.y * RoomChunk.H)
		var xs: Array[Vector2i] = []
		for y in r.height():
			for x in r.width():
				var ch := r.at(x, y)
				var t := o + Vector2i(x, y)
				if RoomChunk.TILES.contains(ch):
					_put(t.x, t.y, ch)
					continue
				_put(t.x, t.y, ".")
				match ch:
					"P":
						if role == "start":
							spawn = t
					"S":
						if role == "power":
							switch = t
							lights.append(t + Vector2i(0, -2))
					"X":
						if role == "extract":
							xs.append(t)
					"m":
						if role != "start":
							mobs.append(t)
					"c":
						if role != "start":
							crawlers.append(t)
					"b":
						if role != "start":
							brutes.append(t)
					"w":
						if role != "start":
							swarms.append(t)
					"v":
						if role != "start":
							moths.append(t)
					"a":
						if role != "start":
							spitters.append(t)
					"C":
						crates.append(t)
					"?":
						if _rng.randf() < MAYBE_CHANCE:
							crates.append(t)
					"L":
						lights.append(t)
					"l":
						if _rng.randf() < MAYBE_CHANCE:
							lights.append(t)
					"D":
						doors.append(t)
					"B":
						if role == "boss":
							boss = t
					"V":
						if role == "boss":
							vents.append(t)
					"K":
						if role == "vault":
							vault_door = t
					"T":
						if role == "vault":
							vault_crates.append(t)
		if not xs.is_empty():
			var zone := Rect2i(xs[0].x, xs[0].y - 2, xs.size(), 3)
			extracts.append({"name": r.name, "tiles": zone, "conditional": false, "kind": "open", "hidden": false})
			lights.append(Vector2i(zone.position.x + zone.size.x / 2, zone.position.y - 1))
	# The extract farthest down the pick order is the powered one; names stay unique.
	var names := {}
	for i in extracts.size():
		var n: String = extracts[i].name
		if names.has(n):
			n = "%s %d" % [n, i + 1]
		names[n] = true
		extracts[i].name = n
	for e in extracts:
		var zc: Vector2i = e.tiles.position
		var k: Dictionary = extract_kinds.get(Vector2i(zc.x / RoomChunk.W, zc.y / RoomChunk.H), {"kind": "open", "hidden": false})
		e.kind = k.kind
		e.hidden = k.hidden
		e.conditional = k.kind == "conditional"


## Opens the used sockets: a 3-tile doorway (some with a door) between side neighbours, a ladder between stacked ones.
## An edge is a cell edge, so a big room's sockets line up with its neighbours' cell by cell.
func _carve() -> void:
	for e in edges:
		var a: Vector2i = e[0]
		var b: Vector2i = e[1]
		if a.y == b.y:
			var x := a.x * RoomChunk.W + RoomChunk.W - 1
			for y in RoomChunk.DOOR_ROWS:
				_put(x, a.y * RoomChunk.H + y, ".")
				_put(x + 1, a.y * RoomChunk.H + y, ".")
			if _rng.randf() < DOOR_CHANCE:
				doors.append(Vector2i(x, a.y * RoomChunk.H + RoomChunk.FLOOR_ROW - 1))
		else:
			var x := a.x * RoomChunk.W + RoomChunk.SHAFT_COL
			_put(x, a.y * RoomChunk.H + RoomChunk.FLOOR_ROW, "-") # ladder top in the upper room's floor
			# Down to the lower room's floor: a tall room (#118) gets the ladder through its whole height.
			for y in range(b.y * RoomChunk.H, room_rect(b).end.y - 1):
				if tile(x, y) != "-":
					_put(x, y, "H")


## Keeps CRATES crate spots and GUNNERS mob spots spread round-robin over every floor and CRAWLERS crawler spots over the floors below the
## top one (one per floor first), chosen by seed from the room markers.
func _pick_mobs() -> void:
	crates = _spread(crates, CRATES, 0)
	var m_spots: Array[Vector2i] = mobs.duplicate()
	mobs = _spread(mobs, GUNNERS, 0)
	crawlers = _spread(crawlers, CRAWLERS, 1)
	_shuffle(vault_crates)
	vault_crates.resize(mini(vault_crates.size(), _rng.randi_range(2, 3)))
	_pick_scavs(m_spots) # last, so every earlier pick stays what it was before scavengers (#106)
	spitters = _spread(spitters, SPITTERS, 0) # after the scavengers: earlier picks are unchanged (#187)
	_pick_brutes()
	_pick_swarms() # so every earlier pick is unchanged (#188)
	_pick_moths() # last, so every earlier pick is unchanged (#190)


## SCAVS scavenger spots from the `m` spots the gunners left: each has a SCAV_CHANCE roll in seeded order until SCAVS
## are placed, then the rest top up. Gunner spots are untouched.
func _pick_scavs(m_spots: Array[Vector2i]) -> void:
	var left := m_spots.filter(func(t: Vector2i) -> bool: return not mobs.has(t))
	_shuffle(left)
	var rest: Array[Vector2i] = []
	for t: Vector2i in left:
		if scavs.size() < SCAVS and _rng.randf() < SCAV_CHANCE:
			scavs.append(t)
		else:
			rest.append(t)
	for t in rest:
		if scavs.size() >= SCAVS:
			break
		scavs.append(t)


func _spread(spots: Array[Vector2i], budget: int, top_floor: int) -> Array[Vector2i]:
	_shuffle(spots)
	var by_floor: Array = []
	for f in cells.y:
		by_floor.append([])
	for t in spots:
		var f := t.y / RoomChunk.H
		if f >= top_floor:
			by_floor[f].append(t)
	var out: Array[Vector2i] = []
	var progress := true
	while out.size() < budget and progress:
		progress = false
		for f in by_floor.size():
			if out.size() < budget and not by_floor[f].is_empty():
				out.append(by_floor[f].pop_front())
				progress = true
	return out


## 0 to BRUTES brutes (#189, a seeded roll) from the `b` spots at least BRUTE_MIN_ROOMS rooms from the start, spread over
## the floors. Last pick, so every earlier pick (gunners, crawlers, crates, scavengers, spitters) is unchanged.
func _pick_brutes() -> void:
	var count := _rng.randi_range(0, BRUTES)
	var from_start := _distances(start)
	var far: Array[Vector2i] = brutes.filter(func(t: Vector2i) -> bool:
		return from_start.get(Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H), 0) >= BRUTE_MIN_ROOMS)
	brutes = _spread(far, count, 0)


## 0 to SWARMS crawler swarms (#188, a seeded roll) from the `w` spots at least SWARM_MIN_ROOMS rooms from the start, spread
## over the floors, each with SWARM_MIN to SWARM_MAX crawlers rolled by seed. Last pick of all.
func _pick_swarms() -> void:
	var count := _rng.randi_range(0, SWARMS)
	var from_start := _distances(start)
	var far: Array[Vector2i] = swarms.filter(func(t: Vector2i) -> bool:
		return from_start.get(Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H), 0) >= SWARM_MIN_ROOMS)
	swarms = _spread(far, count, 0)
	swarm_sizes = []
	for i in swarms.size():
		swarm_sizes.append(_rng.randi_range(SWARM_MIN, SWARM_MAX))


## 0 to MOTHS vent moths (#190, a seeded roll) from the `v` ceiling spots (big rooms only), spread over the floors.
## Last pick of all, so every earlier pick is unchanged.
func _pick_moths() -> void:
	var count := _rng.randi_range(0, MOTHS)
	moths = _spread(moths, count, 0)
