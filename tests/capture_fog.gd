extends SceneTree
## Windowed fog capture (V5 screenshots, V6 frame times). Needs a display:
##   godot --path . -s tests/capture_fog.gd
## Screenshots only (skip V6): godot --path . -s tests/capture_fog.gd -- --v5-only
## Minimap screenshot only (#23): godot --path . -s tests/capture_fog.gd -- --minimap
##   saves test-results/minimap/screenshot.png mid-exploration.
## Instantiates main.tscn. Camera look-ahead is set to 0 in every phase so the
## real cursor position cannot skew screenshots or the frame-time runs.
## V5: saves test-results/fog-{behind-cover,in-los,memory,spawn-edge}/screenshot.png.
## V6: one discarded warm-up run, then baseline/fog x3 alternating, 30 s each,
## teleporting the player along a path through all storeys every 0.25 s while
## holding fire with the dummy present. Exits 1 on any failed check.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const TILE := 16
const RUN_SECONDS := 30.0
const TELEPORT_EVERY := 0.25
const WARMUP_FRAMES := 60
const HITCH := 1.5 / 60.0

var _failures := 0
var _main: Node2D
var _level: Level
var _player: Player
var _camera: GameCamera
var _fog: FogOfWar


func _initialize() -> void:
	await process_frame
	_main = MAIN_SCENE.instantiate()
	root.add_child(_main)
	await process_frame
	_level = _main.get_node("Level")
	_player = _main.get_node("Player")
	_camera = _main.get_node("GameCamera")
	for c in _main.get_children():
		if c is FogOfWar:
			_fog = c
	check(_fog != null, "V5: main.tscn has a FogOfWar")
	if _fog == null:
		quit(1)
		return
	_camera.look_ahead = 0.0
	# main.tscn spawns mobs (#6), not the dummy: swap them for the dummy these captures were written around.
	for c in _main.get_children():
		if c is Mob:
			c.free()
	var d: Dummy = preload("res://scenes/dummy.tscn").instantiate()
	_main.add_child(d)
	d.global_position = _level.enemy_spawn
	print("window size=%s viewport=%s" % [DisplayServer.window_get_size(), root.get_visible_rect().size])
	if OS.get_cmdline_user_args().has("--minimap"):
		await capture_minimap()
		print("capture_fog: %d failed" % _failures)
		quit(1 if _failures > 0 else 0)
		return
	await capture_screens()
	if not OS.get_cmdline_user_args().has("--v5-only"):
		await frame_time_runs()
	print("capture_fog: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


func dummy() -> Dummy:
	for c in _main.get_children():
		if c is Dummy and not c.is_queued_for_deletion():
			return c
	return null


func frames(n: int) -> void:
	for i in n:
		await process_frame


func place(player_at: Vector2, dummy_at: Vector2) -> void:
	_player.global_position = player_at
	_player.velocity = Vector2.ZERO
	var d := dummy()
	if d != null:
		d.global_position = dummy_at
		d.velocity = Vector2.ZERO
	_camera.global_position = player_at + Vector2(0, _camera.vertical_offset)


## Fresh terrain memory (re-runs setup on the live fog).
func reset_memory() -> void:
	_fog.setup(_level, _player, _camera)


func screenshot(dir_name: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var dir := ProjectSettings.globalize_path("res://test-results/%s" % dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + "/screenshot.png"
	var err := img.save_png(path)
	# Project-relative in the output: committed evidence must not carry long absolute paths.
	check(err == OK, "V5: saved test-results/%s/screenshot.png (%dx%d)" % [dir_name, img.get_width(), img.get_height()])
	return img


## Viewport pixel at the centre of a tile, using the canvas transform of the frame.
func tile_pixel(img: Image, cell: Vector2i) -> Color:
	var p := root.get_canvas_transform() * Vector2(cell.x * TILE + 8, cell.y * TILE + 8)
	var q := Vector2i(clampi(int(p.x), 0, img.get_width() - 1), clampi(int(p.y), 0, img.get_height() - 1))
	return img.get_pixelv(q)


## First solid tile on screen in the given state, or (-1, -1).
func solid_tile_on_screen(state: int) -> Vector2i:
	var canvas: Rect2 = root.get_canvas_transform().affine_inverse() * root.get_visible_rect()
	for y in range(int(canvas.position.y) / TILE + 1, int(canvas.end.y) / TILE - 1):
		for x in range(int(canvas.position.x) / TILE + 1, int(canvas.end.x) / TILE - 1):
			var c := Vector2i(x, y)
			if _level.get_cell_atlas_coords(c) == Level.T_SOLID and _fog.tile_state(c) == state:
				return c
	return Vector2i(-1, -1)


## First empty (no tile) cell on screen in the given state whose 3x3
## neighbourhood is also empty and in that state, at least 4 tiles from the
## player and below the HUD text, or (-1, -1). Its centre pixel shows the
## state's fog with nothing drawn over it.
func open_air_on_screen(state: int) -> Vector2i:
	var canvas: Rect2 = root.get_canvas_transform().affine_inverse() * root.get_visible_rect()
	var pc := _level.local_to_map(_player.global_position)
	for y in range(int(canvas.position.y) / TILE + 4, int(canvas.end.y) / TILE - 1):
		for x in range(int(canvas.position.x) / TILE + 2, int(canvas.end.x) / TILE - 1):
			if absi(x - pc.x) < 4 and absi(y - pc.y) < 4:
				continue
			var ok := true
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var c := Vector2i(x + dx, y + dy)
					if _level.get_cell_source_id(c) != -1 or _fog.tile_state(c) != state:
						ok = false
			if ok:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


# --- V5 ----------------------------------------------------------------------

func capture_screens() -> void:
	# behind-cover: player west of the stair-fronted cover block, dummy east of it.
	reset_memory()
	place(feet_on(80, 22), feet_on(94, 22))
	await frames(60)
	var d := dummy()
	check(d != null and not d.visible, "V5 behind-cover: dummy hidden")
	check(_fog.tile_state(Vector2i(82, 20)) == FogOfWar.LIT, "V5 behind-cover: front stair west face LIT")
	check(_fog.tile_state(Vector2i(95, 21)) != FogOfWar.LIT, "V5 behind-cover: floor past the block not LIT")
	await screenshot("fog-behind-cover")

	# in-los: player east of the block, dummy in clear line of sight.
	place(feet_on(97, 22), feet_on(94, 22))
	await frames(30)
	d = dummy()
	check(d != null and d.visible, "V5 in-los: dummy drawn")
	await screenshot("fog-in-los")

	# memory: explore the ground storey at spawn, then stand on the middle storey.
	reset_memory()
	place(_level.player_spawn, _level.enemy_spawn)
	await frames(30)
	place(feet_on(40, 44), feet_on(94, 22))
	await frames(60)
	var img := await screenshot("fog-memory")
	var rem := solid_tile_on_screen(FogOfWar.REMEMBERED)
	var uns := solid_tile_on_screen(FogOfWar.UNSEEN)
	var lit := solid_tile_on_screen(FogOfWar.LIT)
	var air := open_air_on_screen(FogOfWar.LIT)
	check(rem.x >= 0 and uns.x >= 0 and lit.x >= 0 and air.x >= 0, "V5 memory: remembered %s, unseen %s, lit %s solid tiles and lit open air %s on screen" % [rem, uns, lit, air])
	if rem.x >= 0 and uns.x >= 0 and lit.x >= 0 and air.x >= 0:
		var cr := tile_pixel(img, rem)
		var cu := tile_pixel(img, uns)
		var cl := tile_pixel(img, lit)
		var ca := tile_pixel(img, air)
		var fogc := Color(_fog.fog_color, 1.0)
		var clear: Color = ProjectSettings.get_setting("rendering/environment/defaults/default_clear_color")
		print("V5 memory pixels: lit_air=%s lit_solid=%s remembered=%s unseen=%s fog=%s clear=%s" % [ca, cl, cr, cu, fogc, clear])
		print("V5 memory luminance: lit_air=%.3f lit_solid=%.3f remembered=%.3f unseen=%.3f" % [ca.get_luminance(), cl.get_luminance(), cr.get_luminance(), cu.get_luminance()])
		check(absf(cu.r - fogc.r) < 0.02 and absf(cu.g - fogc.g) < 0.02 and absf(cu.b - fogc.b) < 0.02, "V5 memory: unseen tile is opaque fog")
		check(absf(ca.r - clear.r) < 0.02 and absf(ca.g - clear.g) < 0.02 and absf(ca.b - clear.b) < 0.02, "V5 memory: lit open air is the clear colour (no fog over it)")
		check(ca.get_luminance() > cu.get_luminance() + 0.06, "V5 memory: unseen fog is visibly darker than lit open air")
		check(cr.get_luminance() > cu.get_luminance() + 0.01, "V5 memory: remembered tile is dimly visible")
		check(cr.get_luminance() < cl.get_luminance() - 0.05, "V5 memory: remembered tile is visibly dimmer than a lit one")

	# spawn-edge: clamped camera at the level's left edge, open-air dummy at x = 600.
	reset_memory()
	place(_level.player_spawn, Vector2(600, 1056))
	await frames(60)
	d = dummy()
	check(d != null and d.visible, "V5 spawn-edge: open-air dummy at x=600 drawn")
	check(_fog.view_rect().encloses(Rect2(0, 728, 640, 360)), "V5 spawn-edge: view rect covers the clamped screen")
	await screenshot("fog-spawn-edge")


# --- minimap (#23) ------------------------------------------------------------

## Explores the ground storey and climbs to the middle storey, then shoots the
## HUD with the minimap partly revealed.
func capture_minimap() -> void:
	var mm: Minimap = null
	for c in _main.get_node("HUD").get_children():
		if c is Minimap:
			mm = c
	check(mm != null and mm.visible, "minimap: main.tscn HUD shows a Minimap")
	if mm == null:
		return
	reset_memory()
	var path: Array[Vector2] = [
		_level.player_spawn, feet_on(30, 66), feet_on(50, 66), feet_on(80, 66), feet_on(96, 66),
		feet_on(96, 44), feet_on(80, 44), feet_on(60, 44),
	]
	for p in path:
		place(p, _level.enemy_spawn)
		await frames(20)
	await frames(10)
	var names: Array[String] = []
	for m in mm.markers():
		names.append(m.name)
	print("minimap markers: %s" % [names])
	check(mm.pixel(Vector2i(1, 10)).a == 0.0, "minimap: the unexplored top storey is not drawn")
	check(mm.pixel(Vector2i(40, 66)).a > 0.0, "minimap: the explored ground floor is drawn")
	check(names.has("GROUND EAST"), "minimap: the seen GROUND EAST extract has a marker")
	await screenshot("minimap")


# --- V6 ----------------------------------------------------------------------

func path_points() -> Array[Vector2]:
	var pts: Array[Vector2] = []
	for floor_row in [22, 44, 66]:
		for x in range(6, Level.W - 6, 12):
			if _level.get_cell_atlas_coords(Vector2i(x, floor_row - 1)) == Level.T_SOLID:
				continue
			if _level.get_cell_atlas_coords(Vector2i(x, floor_row - 2)) == Level.T_SOLID:
				continue
			pts.append(feet_on(x, floor_row))
	return pts


## One 30 s run. Returns {hitches, mean_ms, frames}.
func run(fog_on: bool, pts: Array[Vector2]) -> Dictionary:
	_fog.enabled = fog_on
	var d := dummy()
	if d != null:
		d.global_position = _level.enemy_spawn
	Input.action_press("fire")
	var t := 0.0
	var next_tp := 0.0
	var i := 0
	var n := 0
	var deltas := PackedFloat64Array()
	while t < RUN_SECONDS:
		await process_frame
		var dt := root.get_process_delta_time()
		n += 1
		if n > WARMUP_FRAMES:
			deltas.append(dt)
			t += dt
		next_tp -= dt
		if next_tp <= 0.0:
			next_tp = TELEPORT_EVERY
			_player.global_position = pts[i % pts.size()]
			_player.velocity = Vector2.ZERO
			i += 1
	Input.action_release("fire")
	var hitches := 0
	var total := 0.0
	for x in deltas:
		total += x
		if x > HITCH:
			hitches += 1
	return {"hitches": hitches, "mean_ms": total / deltas.size() * 1000.0, "frames": deltas.size()}


func frame_time_runs() -> void:
	var pts := path_points()
	print("V6 path: %d points, teleport every %.2f s, %.0f s per run, fire held" % [pts.size(), TELEPORT_EVERY, RUN_SECONDS])
	var warm := await run(true, pts)
	print("V6 warm-up (discarded): fog frames=%d hitches=%d mean_ms=%.3f" % [warm.frames, warm.hitches, warm.mean_ms])
	var base_h := 0
	var fog_h := 0
	var base_means: Array[float] = []
	var fog_means: Array[float] = []
	for k in 6:
		var fog_on := k % 2 == 1
		var r := await run(fog_on, pts)
		print("V6 run %d %s: frames=%d hitches=%d mean_ms=%.3f" % [k + 1, "fog" if fog_on else "baseline", r.frames, r.hitches, r.mean_ms])
		if fog_on:
			fog_h += r.hitches
			fog_means.append(r.mean_ms)
		else:
			base_h += r.hitches
			base_means.append(r.mean_ms)
	_fog.enabled = true
	base_means.sort()
	fog_means.sort()
	var base_med: float = base_means[1]
	var fog_med: float = fog_means[1]
	print("V6 totals: baseline hitches=%d fog hitches=%d; median mean_ms baseline=%.3f fog=%.3f" % [base_h, fog_h, base_med, fog_med])
	check(fog_h <= base_h, "V6: fog hitches %d <= baseline hitches %d" % [fog_h, base_h])
	check(fog_med <= base_med + 1.0, "V6: fog median-run mean %.3f ms <= baseline %.3f ms + 1.0 ms" % [fog_med, base_med])
