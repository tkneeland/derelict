class_name RoomChunk
extends RefCounted
## A hand-made room (#35): a 16x9 text grid (one 256x144 px screen of 16 px tiles) plus a header of tags and a
## theme. Rooms are authored as `data/rooms/*.txt` and assembled into a derelict by RoomLayout.
##
## Legend: `#` solid, `-` one-way platform, `H` ladder, `.` empty. Markers sit on empty cells:
## `P` player spawn, `m` gunner mob spawn, `c` crawler spawn, `C` crate, `?` crate (50%), `X` extract zone (a run on one
## row), `S` power switch, `L` emergency light, `l` emergency light (50%), `D` door (feet; the 3 cells above it must be
## a gap under a solid tile), `B` the infested captain's spawn and `V` a crawler vent (#34, boss rooms only), `K` the vault's locked door (feet; same gap rule as `D`) and `T` a vault crate spot (#93, vault rooms only), `a` spitter spawn (#187), `b` brute spawn (#189), `w` a crawler swarm spawn (#188), `v` a vent moth perch (#190, big rooms only: on an empty cell directly under a solid tile).
## Sockets: row 0 and row 8 are the ceiling and floor, columns 0 and 15 the walls, all solid in the file. A left/right
## socket is rows 5-7 of a wall (carved when used); a top/bottom socket is a ladder in column 7, so columns 7-8 stay
## free of solid tiles in rows 1-7 (either mirroring keeps the shaft on 7-8).
## Big rooms (#118): a `size: 2x1` header (cells across x down, each 1-3) makes a room span several 16x9 cells, so it is
## size.x * 16 wide and size.y * 9 tall. Its outer ring is solid and its inside is open across the inner cell lines. The
## socket rules hold per covered cell: rows 5-7 of each cell row on both walls, and columns 7-8 of each cell column free
## of solid tiles from the ceiling to the floor (a ladder from above runs down the whole room).

const W := 16
const H := 9
const FLOOR_ROW := 8
const DOOR_ROWS: Array[int] = [5, 6, 7]
const SHAFT_COLS: Array[int] = [7, 8]
## The column the assembler runs a ladder up when two rooms connect vertically.
const SHAFT_COL := 7
const TAGS: Array[String] = ["start", "extract", "power", "set_piece", "boss", "vault", "normal"]
const THEMES: Array[String] = ["quarters", "engine", "cargo", "medbay", "bridge"]
const TILES := "#-H."
const MARKERS := "PmcC?XSLlDBVKTabwv"
## Markers that need a floor (solid or one-way) under them.
const STANDING_MARKERS := "PmcC?XSDBVKTabw"

var id := ""
## Display name, used for extract labels; defaults to the id.
var name := ""
var tags := PackedStringArray()
var theme := ""
var rows := PackedStringArray()
var is_mirrored := false
## Size in grid cells (#118); 1x1 unless the file has a `size:` header.
var size := Vector2i.ONE


static func parse(text: String) -> RoomChunk:
	var r := RoomChunk.new()
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line.is_empty():
			continue
		var colon := line.find(":")
		if colon < 0:
			r.rows.append(line)
			continue
		var key := line.substr(0, colon).strip_edges()
		var value := line.substr(colon + 1).strip_edges()
		match key:
			"id": r.id = value
			"name": r.name = value
			"theme": r.theme = value
			"tags": r.tags = value.split(" ", false)
			"size": r.size = parse_size(value)
	if r.name.is_empty():
		r.name = r.id.to_upper().replace("_", " ")
	return r


## "2x1" -> Vector2i(2, 1); (0, 0) when malformed (reported by errors()).
static func parse_size(value: String) -> Vector2i:
	var parts := value.to_lower().split("x")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return Vector2i.ZERO
	return Vector2i(parts[0].to_int(), parts[1].to_int())


## Width and height in tiles.
func width() -> int:
	return size.x * W


func height() -> int:
	return size.y * H


func is_big() -> bool:
	return size != Vector2i.ONE


func has_tag(tag: String) -> bool:
	return tags.has(tag)


## Character at (x, y), or `#` outside the room.
func at(x: int, y: int) -> String:
	if y < 0 or y >= rows.size() or x < 0 or x >= rows[y].length():
		return "#"
	return rows[y][x]


## Cells holding ch, row-major.
func cells_of(ch: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] == ch:
				out.append(Vector2i(x, y))
	return out


## A left-right flipped copy. Markers are symmetric characters, so flipping the rows moves them with the terrain.
func mirrored() -> RoomChunk:
	var m := RoomChunk.new()
	m.id = id
	m.name = name
	m.tags = tags
	m.theme = theme
	m.is_mirrored = not is_mirrored
	m.size = size
	for row in rows:
		var flipped := ""
		for i in range(row.length() - 1, -1, -1):
			flipped += row[i]
		m.rows.append(flipped)
	return m


## Authoring problems; empty when the room is usable.
func errors() -> PackedStringArray:
	var out := PackedStringArray()
	if id.is_empty():
		out.append("missing id")
	if not THEMES.has(theme):
		out.append("unknown theme '%s'" % theme)
	if tags.is_empty():
		out.append("no tags")
	for t in tags:
		if not TAGS.has(t):
			out.append("unknown tag '%s'" % t)
	if size.x < 1 or size.y < 1 or size.x > 3 or size.y > 3:
		out.append("size %s must be 1-3 cells each way" % [size])
		return out
	if is_big() and tags != PackedStringArray(["normal"]):
		out.append("a big room may only be tagged normal")
	var rw := width()
	var rh := height()
	var floor_row := rh - 1
	if rows.size() != rh:
		out.append("%d rows, want %d" % [rows.size(), rh])
		return out
	for y in rh:
		if rows[y].length() != rw:
			out.append("row %d is %d wide, want %d" % [y, rows[y].length(), rw])
			return out
		for x in rw:
			if not (TILES + MARKERS).contains(rows[y][x]):
				out.append("unknown char '%s' at %d,%d" % [rows[y][x], x, y])
	for x in rw:
		if at(x, 0) != "#" or at(x, floor_row) != "#":
			out.append("ceiling and floor must be solid (column %d)" % x)
			break
	for y in rh:
		if at(0, y) != "#" or at(rw - 1, y) != "#":
			out.append("side walls must be solid (row %d)" % y)
			break
	for cy in size.y:
		for dy in DOOR_ROWS:
			var y := cy * H + dy
			if at(1, y) == "#" or at(rw - 2, y) == "#":
				out.append("door approach blocked at row %d (columns 1 and %d must be open)" % [y, rw - 2])
	for cx in size.x:
		for sx in SHAFT_COLS:
			var x := cx * W + sx
			for y in range(1, floor_row):
				if at(x, y) == "#":
					out.append("solid tile in the ladder shaft at %d,%d" % [x, y])
				elif MARKERS.contains(at(x, y)) and not "Ll".contains(at(x, y)):
					out.append("marker '%s' in the ladder shaft at %d,%d" % [at(x, y), x, y])
			if at(x, floor_row - 1) == "-":
				out.append("platform on the standing row of the ladder shaft at %d" % x)
	for y in rh:
		for x in rw:
			var ch := at(x, y)
			if STANDING_MARKERS.contains(ch) and not "#-".contains(at(x, y + 1)):
				out.append("marker '%s' at %d,%d has no floor under it" % [ch, x, y])
			if ch == "v" and at(x, y - 1) != "#":
				out.append("vent moth perch at %d,%d has no ceiling tile above it" % [x, y])
	if not is_big() and not cells_of("v").is_empty():
		out.append("a vent moth perch (v) is only allowed in a big room")
	for d in cells_of("D") + cells_of("K"):
		if at(d.x, d.y - 1) == "#" or at(d.x, d.y - 2) == "#" or at(d.x, d.y - 3) != "#":
			out.append("door at %d,%d needs a 3-tile gap under a solid tile" % [d.x, d.y])
	if has_tag("start") and cells_of("P").size() != 1:
		out.append("a start room needs exactly one P")
	if has_tag("boss") and (cells_of("B").size() != 1 or cells_of("V").size() < 2):
		out.append("a boss room needs exactly one B and at least 2 V")
	if has_tag("vault") and (cells_of("K").size() != 1 or cells_of("T").size() < 2 or cells_of("T").size() > 3):
		out.append("a vault room needs exactly one K and 2-3 T")
	if has_tag("power") and cells_of("S").size() != 1:
		out.append("a power room needs exactly one S")
	if has_tag("extract"):
		var xs := cells_of("X")
		var one_run := not xs.is_empty()
		for i in range(1, xs.size()):
			one_run = one_run and xs[i] == xs[i - 1] + Vector2i.RIGHT
		if not one_run or xs.size() < 3:
			out.append("an extract room needs one run of at least 3 X on a row")
	return out
