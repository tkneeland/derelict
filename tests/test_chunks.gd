extends SceneTree
## Headless room-chunk tests (#35): every room file parses and lines up with its neighbours, mirroring,
## and the seeded assembler. Run: godot --headless --path . -s tests/test_chunks.gd. Exits 1 on any failed check.

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_every_room_file_parses_with_aligned_sockets()
	test_the_pool_has_at_least_16_rooms_and_every_role()
	test_a_broken_room_is_reported()
	test_mirroring_flips_rows_and_moves_markers()
	test_same_seed_gives_the_same_map()
	test_different_seeds_give_different_maps()
	test_every_room_is_connected()
	test_sockets_are_open_on_used_edges_and_sealed_elsewhere()
	test_roles_extracts_far_from_start()
	test_rooms_are_mirrored_per_placement()
	test_last_raid_rooms_are_avoided()
	test_avoid_falls_back_when_the_pool_is_too_small()
	print("chunk tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


# --- room files ---------------------------------------------------------------

func test_every_room_file_parses_with_aligned_sockets() -> void:
	var rooms := RoomLibrary.load_dir(RoomLibrary.DIR)
	check(not rooms.is_empty(), "room files load from %s" % RoomLibrary.DIR)
	var ids := {}
	for r in rooms:
		check(r.rows.size() == 9 and Array(r.rows).all(func(s: String) -> bool: return s.length() == 16),
			"room '%s' is 16x9 tiles" % r.id)
		var errs := r.errors()
		for e in errs:
			printerr("  %s: %s" % [r.id, e])
		check(errs.is_empty(), "room '%s' is valid: borders, door sockets at rows 5-7, ladder shaft at cols 7-8, markers" % r.id)
		# Sockets line up: the left and right walls are solid at the door rows (carved when open), and the
		# tiles just inside are open, so a door at row 5-7 always leads somewhere.
		var sockets_ok := true
		for y in [5, 6, 7]:
			sockets_ok = sockets_ok and r.rows[y][0] == "#" and r.rows[y][15] == "#"
			sockets_ok = sockets_ok and r.rows[y][1] != "#" and r.rows[y][14] != "#"
		for y in range(1, 8):
			sockets_ok = sockets_ok and r.rows[y][7] != "#" and r.rows[y][8] != "#"
		check(sockets_ok, "room '%s' keeps its side sockets and ladder shaft clear" % r.id)
		check(not ids.has(r.id), "room id '%s' is unique" % r.id)
		ids[r.id] = true


func test_the_pool_has_at_least_16_rooms_and_every_role() -> void:
	var rooms := RoomLibrary.load_dir(RoomLibrary.DIR)
	check(rooms.size() >= 16, "at least 16 distinct rooms (got %d)" % rooms.size())
	var count := {}
	var themes := {}
	for r in rooms:
		for t in r.tags:
			count[t] = count.get(t, 0) + 1
		themes[r.theme] = true
	check(count.get("start", 0) >= 1 and count.get("power", 0) >= 1 and count.get("set_piece", 0) >= 1,
		"there are start, power and set-piece rooms (%s)" % count)
	check(count.get("extract", 0) >= 3, "at least 3 extract rooms, so 3 extracts can be distinct (%d)" % count.get("extract", 0))
	check(count.get("normal", 0) >= 10, "at least 10 normal rooms (%d)" % count.get("normal", 0))
	check(themes.size() == 5, "all five themes are used (%s)" % [themes.keys()])


func test_a_broken_room_is_reported() -> void:
	var text := "id: broken\ntags: normal\ntheme: cargo\n" + "\n".join(PackedStringArray([
		"################",
		"#..............#",
		"#..............#",
		"#..............#",
		"#..............#",
		"#......#.......#", # a solid tile in the ladder shaft
		"#..............#",
		"##.............#", # the left door approach is blocked
		"################",
	]))
	var r := RoomChunk.parse(text)
	var errs := r.errors()
	check(errs.size() >= 2, "a room with a blocked shaft and a blocked door approach reports both (%s)" % errs)
	var short := RoomChunk.parse("id: short\ntags: normal\ntheme: cargo\n################\n#..............#")
	check(not short.errors().is_empty(), "a room with the wrong size is reported")


func test_mirroring_flips_rows_and_moves_markers() -> void:
	var text := "id: mirror_me\ntags: normal start\ntheme: quarters\n" + "\n".join(PackedStringArray([
		"################",
		"#..............#",
		"#.L............#",
		"#----..........#",
		"#..............#",
		"#.........---..#",
		"#..............#",
		"#.P..##....m.C.#",
		"################",
	]))
	var r := RoomChunk.parse(text)
	var m := r.mirrored()
	check(m.rows[3] == "#..........----#", "mirroring flips each row (row 3 '%s')" % m.rows[3])
	check(m.rows[7] == "#.C.m....##..P.#", "markers move with the flip (row 7 '%s')" % m.rows[7])
	check(r.cells_of("P") == [Vector2i(2, 7)] and m.cells_of("P") == [Vector2i(13, 7)], "the spawn marker moves from x 2 to x 13")
	check(m.cells_of("L") == [Vector2i(13, 2)], "the light marker moves from x 2 to x 13")
	check(m.is_mirrored and not r.is_mirrored, "the copy knows it is mirrored, the original is untouched")
	check(m.mirrored().rows == r.rows, "mirroring twice gives the original")
	check(m.id == r.id and m.tags == r.tags and m.theme == r.theme, "a mirrored room keeps its id, tags and theme")
	for room in RoomLibrary.load_dir(RoomLibrary.DIR):
		check(room.mirrored().errors().is_empty(), "mirrored room '%s' is still valid" % room.id)


# --- assembler ------------------------------------------------------------------

const SEEDS := 20


func _assemble(seed: int, avoid := PackedStringArray(), cells := Vector2i(8, 4)) -> RoomLayout:
	return RoomLayout.assemble(seed, RoomLibrary.all(), cells, avoid)


func test_same_seed_gives_the_same_map() -> void:
	var a := _assemble(42)
	var b := _assemble(42)
	check(a.signature() == b.signature(), "the same seed gives the same tiles, rooms and markers")
	check(a.w == 128 and a.h == 36, "the default map is 8x4 rooms, 128x36 tiles (got %dx%d)" % [a.w, a.h])


func test_different_seeds_give_different_maps() -> void:
	var seen := {}
	for seed in [1, 2, 3, 4, 5]:
		seen[_assemble(seed).signature()] = true
	check(seen.size() == 5, "five seeds give five different maps (%d distinct)" % seen.size())


## Room graph distances from `from` over the layout's open edges (computed here, not by the assembler).
func _room_distances(l: RoomLayout, from: Vector2i) -> Dictionary:
	var adj := {}
	for e in l.edges:
		adj.get_or_add(e[0], []).append(e[1])
		adj.get_or_add(e[1], []).append(e[0])
	var dist := {from: 0}
	var queue: Array[Vector2i] = [from]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		for n in adj.get(c, []):
			if not dist.has(n):
				dist[n] = dist[c] + 1
				queue.append(n)
	return dist


func test_every_room_is_connected() -> void:
	var ok := true
	var loops_ok := true
	for seed in SEEDS:
		var l := _assemble(seed)
		var n := l.cells.x * l.cells.y
		ok = ok and _room_distances(l, Vector2i.ZERO).size() == n and l.rooms.size() == n
		var loops := l.edges.size() - (n - 1)
		loops_ok = loops_ok and loops >= 2 and loops <= 6
	check(ok, "for %d seeds every room cell is filled and reachable over open sockets" % SEEDS)
	check(loops_ok, "each map is a spanning tree plus 2-6 loops")


func test_sockets_are_open_on_used_edges_and_sealed_elsewhere() -> void:
	var l := _assemble(7)
	var open := {}
	for e in l.edges:
		open[[e[0], e[1]]] = true
		open[[e[1], e[0]]] = true
	var ok := true
	for cy in l.cells.y:
		for cx in l.cells.x:
			var a := Vector2i(cx, cy)
			if cx + 1 < l.cells.x:
				var is_open: bool = open.has([a, a + Vector2i.RIGHT])
				for y in [5, 6, 7]:
					for x in [cx * 16 + 15, cx * 16 + 16]:
						ok = ok and ((l.tile(x, cy * 9 + y) != "#") == is_open)
			if cy + 1 < l.cells.y:
				var is_open: bool = open.has([a, a + Vector2i.DOWN])
				var x := cx * 16 + 7
				ok = ok and ((l.tile(x, cy * 9 + 8) == "-") == is_open) # ladder top in the upper floor
				ok = ok and ((l.tile(x, (cy + 1) * 9) == "H") == is_open) # ladder through the lower ceiling
	check(ok, "used side sockets are 3-tile doorways and used vertical sockets are ladders; unused ones stay solid")


func test_roles_extracts_far_from_start() -> void:
	var ok_counts := true
	var ok_far := true
	var ok_tags := true
	var ok_markers := true
	for seed in SEEDS:
		var l := _assemble(seed)
		var dist := _room_distances(l, l.start)
		var roles := {}
		for c in l.roles:
			roles[l.roles[c]] = roles.get(l.roles[c], 0) + 1
			ok_tags = ok_tags and l.rooms[c].has_tag(l.roles[c])
		var conditional := l.extracts.filter(func(e: Dictionary) -> bool: return e.conditional).size()
		ok_counts = ok_counts and roles.get("start", 0) == 1 and roles.get("power", 0) == 1 \
			and roles.get("set_piece", 0) == 1 and l.extracts.size() in [2, 3] and conditional == 1 \
			and l.extract_cells.size() == l.extracts.size()
		for c in l.extract_cells:
			ok_far = ok_far and dist[c] >= RoomLayout.FAR_ROOMS
		ok_far = ok_far and dist[l.power_cell] >= 3
		ok_markers = ok_markers and _cell_of_tile(l.spawn) == l.start and _cell_of_tile(l.switch) == l.power_cell
		for m in l.mobs + l.crawlers:
			ok_markers = ok_markers and _cell_of_tile(m) != l.start
	check(ok_counts, "every map has 1 start, 2-3 extracts (exactly one powered), 1 power switch room and 1 set piece")
	check(ok_tags, "every room is tagged for the role it plays")
	check(ok_far, "extracts are at least %d rooms from the start, the power switch at least 3" % RoomLayout.FAR_ROOMS)
	check(ok_markers, "the spawn is in the start room, the switch in the power room, and no mob starts in the start room")


func _cell_of_tile(t: Vector2i) -> Vector2i:
	return Vector2i(t.x / 16, t.y / 9)


func test_rooms_are_mirrored_per_placement() -> void:
	var l := _assemble(3)
	var flipped := 0
	for c in l.rooms:
		if l.rooms[c].is_mirrored:
			flipped += 1
	check(flipped > 0 and flipped < l.rooms.size(), "some rooms are placed mirrored, some not (%d of %d)" % [flipped, l.rooms.size()])
	var ok := true
	for c in l.rooms:
		var r: RoomChunk = l.rooms[c]
		for y in 9:
			for x in 16:
				var ch := r.at(x, y)
				if "#-".contains(ch) and l.tile(c.x * 16 + x, c.y * 9 + y) != ch and not (y == 0 or y == 8 or x == 0 or x == 15 or x == 7):
					ok = false
	check(ok, "each room's terrain is painted in its placed orientation")


func test_last_raid_rooms_are_avoided() -> void:
	var small := Vector2i(4, 2)
	var a := _assemble(11, PackedStringArray(), small)
	var last := a.room_ids()
	var b := _assemble(12, last, small)
	var ok := true
	for c in b.rooms:
		var id: String = b.rooms[c].id
		if not last.has(id):
			continue
		# A repeat is allowed only when every room for that role was seen last raid or is already used this raid.
		for r in RoomLibrary.all():
			if r.has_tag(b.roles[c]) and not last.has(r.id) and not b.room_ids().has(r.id):
				ok = false
	check(ok, "a raid avoids the rooms seen last raid while unseen rooms for the role remain (last %s, now %s)" % [last, b.room_ids()])
	var overlap := 0
	for id in b.room_ids():
		if last.has(id):
			overlap += 1
	check(overlap < last.size(), "the next raid is not the same room set (%d of %d repeat)" % [overlap, last.size()])


func test_avoid_falls_back_when_the_pool_is_too_small() -> void:
	var every := PackedStringArray()
	for r in RoomLibrary.all():
		every.append(r.id)
	var l := _assemble(5, every)
	check(l.rooms.size() == 32 and l.extracts.size() >= 2 and l.start != Vector2i(-1, -1),
		"with every room avoided the map still fills all 32 cells with every role")
