extends SceneTree
## Captures for big rooms and irregular maps (#118).
##   godot --path . -s tests/capture_bigrooms.gd
## Saves test-results/bigrooms-overview/screenshot.png: three assembled maps drawn from their tiles in the minimap's
## colours (works headless), each room outlined (big rooms amber, 1x1 rooms grey), empty hull cells hatched red, the
## spawn green and the extracts cyan. With a display it also saves test-results/bigrooms-map-screenshot/screenshot.png
## (a whole real Level, zoomed out) and test-results/bigrooms-room-screenshot/screenshot.png (one 2x2 room up close).

const SEEDS: Array[int] = [1001, 1004, 1013]
const SCALE := 5
const BIG_COLOR := Color(1.0, 0.72, 0.2)
const SMALL_COLOR := Color(0.45, 0.48, 0.55)
const EMPTY_COLOR := Color(0.55, 0.12, 0.12)
const SPAWN_COLOR := Color(0.3, 1.0, 0.4)
const EXTRACT_COLOR := Color(0.3, 0.9, 1.0)
const MOB_COLOR := Color(1.0, 0.3, 0.3)

var _failures := 0


func _initialize() -> void:
	await process_frame
	capture_overview()
	if DisplayServer.get_name() != "headless":
		await capture_level()
	else:
		print("headless: skipping the windowed Level captures")
	print("capture_bigrooms: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func settle(n: int) -> void:
	for i in n:
		await process_frame


func _dir(dir_name: String) -> String:
	var dir := ProjectSettings.globalize_path("res://test-results/" + dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


# --- overview from tiles (headless) ----------------------------------------------

func capture_overview() -> void:
	var maps: Array[Image] = []
	for seed in SEEDS:
		var lv := Level.new()
		lv.layout_seed = seed
		root.add_child(lv)
		maps.append(_map_image(lv))
		var l := lv.room_layout
		print("seed %d: shapes %s, empty cells %s" % [seed, l.shape_counts(), l.empty.keys()])
		lv.free()
	var gap := 8
	var out := Image.create_empty(maps[0].get_width() + gap * 2, (maps[0].get_height() + gap) * maps.size() + gap, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.05, 0.05, 0.07))
	for i in maps.size():
		out.blit_rect(maps[i], Rect2i(Vector2i.ZERO, maps[i].get_size()), Vector2i(gap, gap + i * (maps[i].get_height() + gap)))
	var path := _dir("bigrooms-overview") + "/screenshot.png"
	check(out.save_png(path) == OK, "saved test-results/bigrooms-overview/screenshot.png (%dx%d, seeds %s)" % [out.get_width(), out.get_height(), SEEDS])


func _map_image(lv: Level) -> Image:
	var l := lv.room_layout
	var mm := Minimap.new()
	mm.setup(lv, null, null)
	var terrain := Image.create_from_data(Level.W, Level.H, false, Image.FORMAT_RGBA8, mm._build_terrain())
	mm.free()
	var img := Image.create_empty(Level.W * SCALE, Level.H * SCALE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.08, 0.08, 0.1))
	for y in Level.H:
		for x in Level.W:
			img.fill_rect(Rect2i(x * SCALE, y * SCALE, SCALE, SCALE), terrain.get_pixel(x, y))
	for c: Vector2i in l.empty:
		var r := Rect2i(c.x * 16 * SCALE, c.y * 9 * SCALE, 16 * SCALE, 9 * SCALE)
		img.fill_rect(r, Color(0.2, 0.06, 0.06))
		for i in range(-r.size.y, r.size.x, 8):
			for t in r.size.y:
				var px := r.position.x + i + t
				if px >= r.position.x and px < r.end.x:
					img.set_pixel(px, r.position.y + t, EMPTY_COLOR)
	for o in l.room_origins():
		var rr := l.room_rect(o)
		var big: bool = l.rooms[o].is_big()
		_outline(img, Rect2i(rr.position * SCALE, rr.size * SCALE), BIG_COLOR if big else SMALL_COLOR, 2 if big else 1)
	for e in lv.extracts:
		var er: Rect2 = e.rect
		img.fill_rect(Rect2i(Vector2i(er.position / Level.TILE * SCALE), Vector2i(er.size / Level.TILE * SCALE)), Color(EXTRACT_COLOR, 0.8))
	for p in lv.mob_spawns + lv.crawler_spawns + lv.scav_spawns:
		_dot(img, p, MOB_COLOR)
	_dot(img, lv.player_spawn, SPAWN_COLOR, 3)
	return img


func _outline(img: Image, r: Rect2i, c: Color, w: int) -> void:
	img.fill_rect(Rect2i(r.position.x, r.position.y, r.size.x, w), c)
	img.fill_rect(Rect2i(r.position.x, r.end.y - w, r.size.x, w), c)
	img.fill_rect(Rect2i(r.position.x, r.position.y, w, r.size.y), c)
	img.fill_rect(Rect2i(r.end.x - w, r.position.y, w, r.size.y), c)


func _dot(img: Image, feet: Vector2, c: Color, half := 2) -> void:
	var t := Vector2i(int(feet.x / Level.TILE * SCALE), int((feet.y - 8.0) / Level.TILE * SCALE))
	img.fill_rect(Rect2i(t - Vector2i(half, half), Vector2i(half * 2, half * 2)), c)


# --- a real Level in a window -----------------------------------------------------

func capture_level() -> void:
	var seed := _seed_with_2x2()
	check(seed >= 0, "a seed with a 2x2 room exists (%d)" % seed)
	if seed < 0:
		return
	var lv := Level.new()
	lv.layout_seed = seed
	root.add_child(lv)
	var cam := Camera2D.new()
	root.add_child(cam)
	cam.make_current()
	var vp := Vector2(root.get_visible_rect().size)
	var world := lv.world_rect()
	var z := minf(vp.x / world.size.x, vp.y / world.size.y)
	cam.zoom = Vector2(z, z)
	cam.position = world.get_center()
	await settle(10)
	_save_window("bigrooms-map-screenshot")
	var l := lv.room_layout
	var big := Rect2i()
	for o in l.room_origins():
		if l.rooms[o].size == Vector2i(2, 2):
			big = l.room_rect(o)
			break
	var px := Rect2(Vector2(big.position) * Level.TILE, Vector2(big.size) * Level.TILE).grow(24)
	var z2 := minf(vp.x / px.size.x, vp.y / px.size.y)
	cam.zoom = Vector2(z2, z2)
	cam.position = px.get_center()
	await settle(10)
	_save_window("bigrooms-room-screenshot")
	print("level capture: seed %d, 2x2 room %s at %s" % [seed, l.rooms[Vector2i(big.position.x / 16, big.position.y / 9)].id, big])
	cam.free()
	lv.free()


func _seed_with_2x2() -> int:
	for seed in range(1000, 1100):
		var l := RoomLayout.assemble(seed, RoomLibrary.all())
		if l.shape_counts().has("2x2"):
			return seed
	return -1


func _save_window(dir_name: String) -> void:
	var img := root.get_texture().get_image()
	check(img.save_png(_dir(dir_name) + "/screenshot.png") == OK, "saved test-results/%s/screenshot.png (%dx%d)" % [dir_name, img.get_width(), img.get_height()])
