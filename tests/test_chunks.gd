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
