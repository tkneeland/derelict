class_name RoomLayout
extends RefCounted
## A derelict assembled from room chunks (#35). Pure data, deterministic per seed so a server and its clients build
## the same map: a seeded spanning tree over a grid of room cells plus a few loops, a start room, 2-3 extracts (the
## last one powered) and the power switch far from the start, the captain's lair (#34, on the bottom floor when it
## can be), one set piece, and the rest normal rooms. Each cell
## picks a room tagged for its role, preferring rooms not seen last raid (`avoid`, a soft avoid) and not yet used on
## this map, and is mirrored at random. Level paints the tiles and converts the marker tiles to pixels.

const DEFAULT_CELLS := Vector2i(8, 4)
## Extracts sit at least this many rooms (over open sockets) from the start when the map allows it.
const FAR_ROOMS := 4
## Gunners and crawlers per map (the design's 6 and 3).
const GUNNERS := 6
const CRAWLERS := 3
## Scavengers per map (#106), on `m` spots no gunner took: each spot has SCAV_CHANCE, topped up to SCAVS.
const SCAVS := 2
const SCAV_CHANCE := 0.3
## Crates per map (the design's 8), spread over the floors from the `C` spots and the `?` spots that rolled in.
const CRATES := 8
## The vault sits at least this many rooms from the start.
const VAULT_ROOMS := 3
## Chance an open side socket gets a door.
const DOOR_CHANCE := 0.35
## Chance of the 50% variant markers (`?` crate, `l` light).
const MAYBE_CHANCE := 0.5

var cells := DEFAULT_CELLS
var w := 0
var h := 0
## Tile chars, row-major: `#`, `-`, `H` or `.`.
var tiles := PackedByteArray()
## Cell -> placed RoomChunk (already mirrored when is_mirrored).
var rooms := {}
## Cell -> role: "start", "extract", "power", "boss", "vault", "set_piece" or "normal".
var roles := {}
## Open connections, each [a, b] with b right of or below a.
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


static func assemble(seed: int, pool: Array[RoomChunk], grid := DEFAULT_CELLS,
		avoid := PackedStringArray(), smuggler := true) -> RoomLayout:
	var l := RoomLayout.new()
	l._want_smuggler = smuggler
	l.cells = grid
	l.w = grid.x * RoomChunk.W
	l.h = grid.y * RoomChunk.H
	l._rng.seed = seed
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
			var r: RoomChunk = rooms[Vector2i(cx, cy)]
			placed.append("%s%s" % [r.id, "~" if r.is_mirrored else ""])
	return "%s|%s|%s" % [tiles.get_string_from_ascii(), placed, [spawn, switch, mobs, crawlers, scavs, crates, lights, doors, extracts, boss, vents, vault_door, vault_crates]]


func is_open(a: Vector2i, b: Vector2i) -> bool:
	return _open.has(_key(a, b))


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


func _neighbours(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if _in_grid(c + d):
			out.append(c + d)
	return out


## Random depth-first spanning tree, then a few loops.
func _build_graph() -> void:
	var first := Vector2i(_rng.randi_range(0, cells.x - 1), _rng.randi_range(0, cells.y - 1))
	var seen := {first: true}
	var stack: Array[Vector2i] = [first]
	while not stack.is_empty():
		var c: Vector2i = stack[-1]
		var fresh := _neighbours(c).filter(func(n: Vector2i) -> bool: return not seen.has(n))
		if fresh.is_empty():
			stack.pop_back()
			continue
		var n: Vector2i = fresh[_rng.randi_range(0, fresh.size() - 1)]
		_add_edge(c, n)
		seen[n] = true
		stack.append(n)
	var spare: Array = []
	for cy in cells.y:
		for cx in cells.x:
			var c := Vector2i(cx, cy)
			for n in [c + Vector2i.RIGHT, c + Vector2i.DOWN]:
				if _in_grid(n) and not is_open(c, n):
					spare.append([c, n])
	_shuffle(spare)
	var loops := mini(_rng.randi_range(2, 5), spare.size())
	for i in loops:
		_add_edge(spare[i][0], spare[i][1])


func _distances(from: Vector2i) -> Dictionary:
	var dist := {from: 0}
	var queue: Array[Vector2i] = [from]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		for n in _neighbours(c):
			if is_open(c, n) and not dist.has(n):
				dist[n] = dist[c] + 1
				queue.append(n)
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

func _all_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cy in cells.y:
		for cx in cells.x:
			out.append(Vector2i(cx, cy))
	return out


func _assign_roles() -> void:
	var all := _all_cells()
	start = all[_rng.randi_range(0, all.size() - 1)]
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


# --- rooms ----------------------------------------------------------------------

func _pick_rooms(pool: Array[RoomChunk], avoid: PackedStringArray) -> void:
	var uses := {}
	for c in _all_cells():
		var role: String = roles[c]
		var options := pool.filter(func(r: RoomChunk) -> bool: return r.has_tag(role))
		if options.is_empty():
			options = pool.filter(func(r: RoomChunk) -> bool: return r.has_tag("normal"))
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
	for c in _all_cells():
		var r: RoomChunk = rooms[c]
		var role: String = roles[c]
		var o := Vector2i(c.x * RoomChunk.W, c.y * RoomChunk.H)
		var xs: Array[Vector2i] = []
		for y in RoomChunk.H:
			for x in RoomChunk.W:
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
			for y in range(b.y * RoomChunk.H, b.y * RoomChunk.H + RoomChunk.FLOOR_ROW):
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
