extends SceneTree
## Headless fog-of-war tests. Run: godot --headless --path . -s tests/test_fog.gd
## Builds real Level/Player/Dummy worlds and drives real physics/process frames.
## Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const DUMMY_SCENE := preload("res://scenes/dummy.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame # let the root enter the tree before building nodes
	await test_wall_blocks_sight()
	await test_floor_blocks_sight()
	await test_platforms_and_ladders_do_not_block_sight()
	await test_sight_matches_direct_raycast_oracle()
	await test_terrain_memory()
	await test_lit_face_and_visible_area_never_fogged()
	await test_view_rect_covers_clamped_camera_screen()
	await test_dummy_hidden_until_in_line_of_sight()
	await test_projectiles_occluded()
	await test_entities_not_remembered_and_sparks()
	await test_no_first_frame_flash_and_disabled_fog()
	await test_moving_camera_never_exposes_unfogged_terrain()
	print("fog tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


# --- fixtures ---------------------------------------------------------------

## Pixel position of a tile's bottom-centre (where feet stand on the row below).
func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


func cell_centre(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + 8, cell.y * TILE + 8)


## A Level alone under a fresh root, with its collision registered in physics.
func make_level_world() -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.new()
	level.name = "Level"
	root_node.add_child(level)
	root.add_child(root_node)
	await physics_frame
	await physics_frame
	return {"root": root_node, "level": level}


## Frees a test world synchronously so nothing from it survives into the next test.
func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()


## Level + real Player (+ optional real GameCamera) + FogOfWar under a fresh root.
func make_world(player_at: Vector2, with_camera := false, start_explored := false) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.new()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = player_at
	var cam: GameCamera = null
	if with_camera:
		cam = GameCamera.new()
		var r := level.world_rect()
		cam.limit_left = int(r.position.x)
		cam.limit_top = int(r.position.y)
		cam.limit_right = int(r.end.x)
		cam.limit_bottom = int(r.end.y)
		cam.target_path = NodePath("../Player")
		root_node.add_child(cam)
	var fog := FogOfWar.new()
	fog.start_explored = start_explored
	fog.setup(level, player, cam)
	root_node.add_child(fog)
	await step()
	return {"root": root_node, "level": level, "player": player, "camera": cam, "fog": fog}


## Guarantees at least one full physics tick and one full process frame have
## run since the call (changes made before it are seen by both).
func step() -> void:
	await physics_frame
	await process_frame
	await physics_frame


func spawn_dummy(parent: Node, feet: Vector2) -> Dummy:
	var d: Dummy = DUMMY_SCENE.instantiate()
	parent.add_child(d)
	d.global_position = feet
	return d


func spawn_projectile(parent: Node, at: Vector2) -> Projectile:
	var b := Projectile.new()
	b.setup(at, at, Vector2(1, 0), 0.0, [])
	parent.add_child(b)
	return b


## The newest Fx child of parent (Fx.spark returns nothing).
func last_fx(parent: Node) -> Fx:
	for i in range(parent.get_child_count() - 1, -1, -1):
		if parent.get_child(i) is Fx:
			return parent.get_child(i)
	return null


func eye_of(player: Player) -> Vector2:
	return player.global_position + player.shoulder_local()


func space() -> PhysicsDirectSpaceState2D:
	return root.get_world_2d().direct_space_state


func sees(los: LineOfSight, eye: Vector2, view: Rect2, p: Vector2) -> bool:
	return Geometry2D.is_point_in_polygon(p, los.polygon(space(), eye, view))


# --- LineOfSight (U1-U3, U9) -------------------------------------------------

## U1: the cover block (tiles 86-89, rows 16-21, with 2-wide stairs either side)
## hides what is behind it.
func test_wall_blocks_sight() -> void:
	var w := await make_level_world()
	var los := LineOfSight.new(w.level)
	var eye := feet_on(80, 22) + Vector2(0, -20)
	var view := Rect2(eye - Vector2(352, 212), Vector2(704, 424))
	check(not sees(los, eye, view, feet_on(94, 22) + Vector2(0, -15)), "U1: dummy centre east of the cover block is not in sight")
	check(sees(los, eye, view, feet_on(74, 22) + Vector2(0, -15)), "U1: open-air point on the same storey, west of the eye, is in sight")
	var poly := los.polygon(space(), eye, view)
	var inside := true
	for v in poly:
		if v.x < view.position.x - 0.01 or v.x > view.end.x + 0.01 or v.y < view.position.y - 0.01 or v.y > view.end.y + 0.01:
			inside = false
	check(poly.size() >= 3 and inside, "U1: every polygon vertex lies inside or on the view rect")
	teardown(w)


## U2: floor B (rows 44-45) hides the middle storey from the ground storey.
func test_floor_blocks_sight() -> void:
	var w := await make_level_world()
	var los := LineOfSight.new(w.level)
	var eye := feet_on(20, 66) + Vector2(0, -20)
	var view := Rect2(eye - Vector2(320, 400), Vector2(640, 600))
	check(not sees(los, eye, view, Vector2(20 * TILE + 8, 43 * TILE)), "U2: point just above floor B is not in sight from the ground storey")
	check(sees(los, eye, view, Vector2(20 * TILE + 8, 47 * TILE)), "U2: point just below floor B is in sight")
	teardown(w)


## U3 (D2): one-way platforms and ladders do not occlude.
func test_platforms_and_ladders_do_not_block_sight() -> void:
	var w := await make_level_world()
	var los := LineOfSight.new(w.level)
	# One-way platform _platform(50, 16, 11): row 16, x tiles 50-60.
	var eye := feet_on(55, 22) + Vector2(0, -20)
	var view := Rect2(eye - Vector2(320, 300), Vector2(640, 400))
	check(sees(los, eye, view, Vector2(55 * TILE + 8, 13 * TILE)), "U3: eye below the one-way platform sees above it")
	# Ladder column 40 runs through floor A (rows 22-23) down to row 43.
	var eye2 := feet_on(40, 44) + Vector2(0, -20)
	var view2 := Rect2(eye2 - Vector2(320, 500), Vector2(640, 600))
	check(sees(los, eye2, view2, Vector2(40 * TILE + 8, 18 * TILE)), "U3: eye on the ladder sees through the ladder hole in floor A")
	var eye3 := feet_on(37, 44) + Vector2(0, -20)
	check(sees(los, eye3, view2, feet_on(43, 44) + Vector2(0, -20)), "U3: a ladder column does not occlude sight across it")
	teardown(w)


## U9: the exact sight polygon agrees with a direct raycast from the eye, in both
## directions, for 69 eyes x 60 random open-air points inside camera-derived view rects.
func test_sight_matches_direct_raycast_oracle() -> void:
	var w := await make_level_world()
	var level: Level = w.level
	var los := LineOfSight.new(level)
	var cam := Camera2D.new()
	var r := level.world_rect()
	cam.limit_left = int(r.position.x)
	cam.limit_top = int(r.position.y)
	cam.limit_right = int(r.end.x)
	cam.limit_bottom = int(r.end.y)
	w.root.add_child(cam)
	var vp := Vector2(640, 360)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	var eyes := 0
	var truly_visible := 0
	var false_shown := 0
	var false_hidden := 0
	var ss := space()
	for row in [20, 42, 64]:
		for col in range(0, Level.W, 6):
			var cell := Vector2i(col, row)
			if level.get_cell_atlas_coords(cell) == Level.T_SOLID:
				continue
			eyes += 1
			var eye := cell_centre(cell)
			cam.global_position = eye + Vector2(0, -24)
			cam.force_update_scroll()
			var view := LineOfSight.screen_rect(cam, vp).grow(32.0).merge(Rect2(eye - Vector2(8, 8), Vector2(16, 16)))
			var poly := los.polygon(ss, eye, view)
			var n := 0
			while n < 60:
				var p := Vector2(rng.randf_range(view.position.x, view.end.x), rng.randf_range(view.position.y, view.end.y))
				if level.get_cell_atlas_coords(level.local_to_map(p)) == Level.T_SOLID:
					continue
				n += 1
				var q := PhysicsRayQueryParameters2D.create(eye, p, 1)
				var truth := ss.intersect_ray(q).is_empty()
				var shown := Geometry2D.is_point_in_polygon(p, poly)
				if truth:
					truly_visible += 1
					if not shown:
						false_hidden += 1
				elif shown:
					false_shown += 1
	print("U9 oracle: eyes=%d truly_visible=%d false_shown=%d false_hidden=%d" % [eyes, truly_visible, false_shown, false_hidden])
	check(eyes == 69, "U9: 69 open-air eyes (got %d)" % eyes)
	check(false_shown == 0, "U9: no point outside line of sight is shown (got %d)" % false_shown)
	check(false_hidden <= truly_visible * 0.002, "U9: false-hidden <= 0.2%% of truly visible (%d / %d)" % [false_hidden, truly_visible])
	teardown(w)


# --- FogOfWar compute (U4, U5, U10) -------------------------------------------

## U4 (D1): lit tiles stay remembered after you leave; never-lit tiles are unseen.
func test_terrain_memory() -> void:
	var w := await make_world(feet_on(80, 22))
	var fog: FogOfWar = w.fog
	var near := Vector2i(78, 20)
	var far := Vector2i(150, 30)
	check(fog.tile_state(near) == FogOfWar.LIT, "U4: tile in view is LIT")
	check(fog.tile_state(far) == FogOfWar.UNSEEN, "U4: far tile never in view is UNSEEN")
	w.player.global_position = feet_on(10, 66)
	await step()
	check(fog.tile_state(near) == FogOfWar.REMEMBERED, "U4: tile is REMEMBERED after moving away")
	check(fog.tile_state(far) == FogOfWar.UNSEEN, "U4: far tile is still UNSEEN")
	teardown(w)
	var w2 := await make_world(feet_on(80, 22), false, true)
	var unseen := 0
	for y in Level.H:
		for x in Level.W:
			if w2.fog.tile_state(Vector2i(x, y)) == FogOfWar.UNSEEN:
				unseen += 1
	check(unseen == 0, "U4: with start_explored no tile is UNSEEN (got %d)" % unseen)
	teardown(w2)


## U5 (W2): the wall face you look at and every tile you can see into is LIT.
func test_lit_face_and_visible_area_never_fogged() -> void:
	var w := await make_world(feet_on(80, 22))
	var fog: FogOfWar = w.fog
	# The cover block (86-89) is stair-fronted: the face the eye looks at is the
	# west face of the first stair (82-83, rows 20-21).
	check(fog.tile_state(Vector2i(82, 20)) == FogOfWar.LIT, "U5: west-face tile of the stair in front of the cover block is LIT")
	check(fog.tile_state(Vector2i(82, 21)) == FogOfWar.LIT, "U5: lower west-face tile of the stair in front of the cover block is LIT")
	check(fog.tile_state(Vector2i(80, 22)) == FogOfWar.LIT, "U5: floor tile under the player is LIT")
	var poly := fog.sight_polygon()
	check(Geometry2D.offset_polygon(poly, 12.0).size() == 1, "U5: +12 px grow of the sight polygon is a single polygon")
	var view := fog.view_rect()
	var violations := 0
	var tested := 0
	for y in range(int(view.position.y) / TILE, int(view.end.y) / TILE + 1):
		for x in range(int(view.position.x) / TILE, int(view.end.x) / TILE + 1):
			var cell := Vector2i(x, y)
			var o := Vector2(x * TILE, y * TILE)
			for c in [o, o + Vector2(TILE, 0), o + Vector2(0, TILE), o + Vector2(TILE, TILE)]:
				if Geometry2D.is_point_in_polygon(c, poly):
					tested += 1
					if fog.tile_state(cell) != FogOfWar.LIT:
						violations += 1
					break
	check(tested > 100 and violations == 0, "U5: every tile with a corner in sight is LIT (%d tiles, %d violations)" % [tested, violations])
	teardown(w)


## U10: at the clamped spawn edge the view rect covers the real camera screen
## (x 0..640, y 728..1088), not just an eye-centred rect.
func test_view_rect_covers_clamped_camera_screen() -> void:
	var probe := await make_level_world()
	var spawn: Vector2 = probe.level.player_spawn
	teardown(probe)
	var w := await make_world(spawn, true)
	var fog: FogOfWar = w.fog
	var view := fog.view_rect()
	check(view.encloses(Rect2(0, 728, 640, 360)), "U10: view rect %s contains the clamped screen rect (0,728)-(640,1088)" % view)
	check(view.has_point(eye_of(w.player)), "U10: view rect contains the eye")
	check(fog.is_point_visible(Vector2(600, 1040)), "U10: open-air point at x=600 on the ground storey is visible")
	check(fog.tile_state(Vector2i(20, 46)) == FogOfWar.LIT, "U10: tile in LOS near the top screen edge is LIT")
	var d := spawn_dummy(w.root, Vector2(600, 1056))
	await step()
	check(d.visible, "U10: open-air dummy at x=600 in LOS is visible")
	teardown(w)


# --- entities (U6, U7, U8, U11) -------------------------------------------------

## U6 (AC1): a real Dummy behind a wall or floor is hidden until it is in line of sight.
func test_dummy_hidden_until_in_line_of_sight() -> void:
	var w := await make_world(feet_on(80, 22))
	var p: Player = w.player
	var d := spawn_dummy(w.root, feet_on(94, 22))
	await step()
	check(not d.visible, "U6: dummy behind the cover block is hidden")
	p.global_position = feet_on(96, 22)
	await step()
	check(d.visible, "U6: dummy is visible once in line of sight")
	p.global_position = feet_on(80, 22)
	await step()
	check(not d.visible, "U6: dummy is hidden again behind the cover block")
	# Floor B: player on the ground-storey platform at row 53, dummy on floor B above.
	p.global_position = feet_on(43, 53)
	d.global_position = feet_on(43, 44)
	await step()
	check(w.fog.view_rect().has_point(d.global_position + Vector2(0, -15)), "U6: floor-B dummy is inside the view rect (not hidden by range)")
	check(not d.visible, "U6: dummy on floor B is hidden from the ground storey")
	p.global_position = feet_on(37, 44)
	await step()
	check(d.visible, "U6: dummy on floor B is visible from the middle storey")
	p.global_position = feet_on(43, 53)
	await step()
	check(not d.visible, "U6: dummy on floor B is hidden again from the ground storey")
	teardown(w)


## U7: projectiles are occluded like enemies.
func test_projectiles_occluded() -> void:
	var w := await make_world(feet_on(80, 22))
	var hidden := spawn_projectile(w.root, Vector2(1512, 330))
	var shown := spawn_projectile(w.root, Vector2(1340, 300))
	await step()
	check(is_instance_valid(hidden) and not hidden.visible, "U7: projectile behind the cover block is hidden")
	check(is_instance_valid(shown) and shown.visible, "U7: projectile in line of sight is visible")
	teardown(w)


## U8: entities on remembered terrain are hidden; Fx are occluded; a spark on a
## visible wall face is kept (W3 nudge).
func test_entities_not_remembered_and_sparks() -> void:
	var w := await make_world(feet_on(80, 22))
	var p: Player = w.player
	p.global_position = feet_on(10, 66)
	await step()
	var d := spawn_dummy(w.root, feet_on(76, 22))
	await step()
	check(w.fog.tile_state(Vector2i(76, 21)) == FogOfWar.REMEMBERED, "U8: dummy stands on a REMEMBERED tile")
	check(not d.visible, "U8: dummy on remembered terrain is hidden")
	p.global_position = feet_on(80, 22)
	await step()
	# Exposed east face of the cover block (x 1440, rows 16-19, above the east stair).
	Fx.spark(w.root, Vector2(1440, 280), Vector2(1, 0))
	var far := last_fx(w.root)
	check(far != null and not far.visible, "U8: spark on the far (east) face is hidden in the frame it spawns")
	# Exposed west face of the stair in front of the cover block (x 1312, rows 20-21).
	Fx.spark(w.root, Vector2(1312, 336), Vector2(-1, 0))
	var near := last_fx(w.root)
	await step()
	check(is_instance_valid(far) and not far.visible, "U8: spark on the far (east) face stays hidden")
	check(is_instance_valid(near) and near.visible, "U8: spark on the lit west face of the stair is visible")
	teardown(w)


## U11 (D8): no first-frame flash while an enabled fog is live; no hiding otherwise.
func test_no_first_frame_flash_and_disabled_fog() -> void:
	# (a) Spawn from a SceneTree timer callback (outside physics), behind cover.
	var w := await make_world(feet_on(80, 22))
	var box := {}
	var t := create_timer(0.02)
	t.timeout.connect(func() -> void:
		box.d = spawn_dummy(w.root, feet_on(94, 22))
		box.vis = box.d.visible)
	await t.timeout
	check(box.has("vis") and box.vis == false, "U11a: dummy spawned from a timer is hidden before any fog pass")
	await step()
	check(not box.d.visible, "U11a: and still hidden after a frame")
	teardown(w)
	# (b) No FogOfWar in the tree.
	var bare := await make_level_world()
	check(not FogOfWar.hiding_active(), "U11b: no live fog means hiding is inactive")
	var d2 := spawn_dummy(bare.root, feet_on(94, 22))
	check(d2.visible, "U11b: new dummy is visible without a fog")
	await step()
	check(d2.visible, "U11b: and stays visible")
	teardown(bare)
	# (c) A disabled fog hides nothing new and reveals what it hid.
	var w3 := await make_world(feet_on(80, 22))
	var before := spawn_dummy(w3.root, feet_on(94, 22))
	await step()
	check(not before.visible, "U11c: dummy behind cover hidden while enabled")
	w3.fog.enabled = false
	await step()
	check(not FogOfWar.hiding_active(), "U11c: disabled fog does not make hiding active")
	check(before.visible, "U11c: disabling the fog reveals hidden entities")
	var b := spawn_projectile(w3.root, Vector2(1512, 330))
	Fx.spark(w3.root, Vector2(1440, 280), Vector2(1, 0))
	var sp := last_fx(w3.root)
	var d3 := spawn_dummy(w3.root, feet_on(95, 22))
	check(b.visible and sp.visible and d3.visible, "U11c: new projectile, spark and dummy are visible on spawn")
	await step()
	check((not is_instance_valid(b) or b.visible) and (not is_instance_valid(sp) or sp.visible) and d3.visible, "U11c: and stay visible")
	teardown(w3)
	# (d) A leftover world's deferred teardown does not clear another live fog.
	var w4 := await make_world(feet_on(80, 22))
	var w5 := await make_world(feet_on(80, 22))
	var old_root: Node = w4.root
	old_root.queue_free()
	await process_frame
	await process_frame
	check(not is_instance_valid(old_root), "U11d: the first world is gone")
	check(FogOfWar.hiding_active(), "U11d: hiding is still active for the second world's fog")
	teardown(w5)
	check(not FogOfWar.hiding_active(), "U11d: hiding is inactive once every fog has left the tree")


# --- drawing (U12) ---------------------------------------------------------------

## Runs after the fog's and the camera's _process (both lower priority), so it
## sees the classification and camera exactly as the frame's _draw and render do.
class FrameProbe extends Node:
	var fog: FogOfWar
	var state := PackedByteArray() # tile_state per cell this frame
	var view := Rect2()
	var frames := 0

	func _init() -> void:
		process_priority = 200

	func _process(_delta: float) -> void:
		state.resize(Level.W * Level.H)
		for y in Level.H:
			for x in Level.W:
				state[y * Level.W + x] = fog.tile_state(Vector2i(x, y))
		view = fog.view_rect()
		frames += 1


## U12: real frames with a moving GameCamera (falls, 200 px look-ahead jumps, a
## teleport) never show terrain that is neither LIT by the last classification
## nor covered by a drawn REMEMBERED/UNSEEN run.
func test_moving_camera_never_exposes_unfogged_terrain() -> void:
	var w := await make_world(feet_on(30, 22) + Vector2(0, -160), true)
	var fog: FogOfWar = w.fog
	var cam: GameCamera = w.camera
	var p: Player = w.player
	var probe := FrameProbe.new()
	probe.fog = fog
	w.root.add_child(probe)
	await physics_frame
	await process_frame
	var vp := root.get_visible_rect().size
	var frames := 0
	var exposed := 0 # canvas tiles shown unfogged that were not LIT
	var mismatched := 0 # drawn state differs from the classification it was drawn from
	var beyond := 0 # frames whose canvas rect left the classified view rect
	var seen_states := {}
	for f in 120:
		await physics_frame
		await process_frame
		# The previous frame has rendered: its canvas rect, its _draw and the
		# probe's snapshot all describe that same frame.
		var canvas: Rect2 = root.get_canvas_transform().affine_inverse() * Rect2(Vector2.ZERO, vp)
		if not probe.view.encloses(canvas):
			beyond += 1
		var x0 := maxi(int(floor(canvas.position.x / TILE)), 0)
		var x1 := mini(int(floor(canvas.end.x / TILE)), Level.W - 1)
		var y0 := maxi(int(floor(canvas.position.y / TILE)), 0)
		var y1 := mini(int(floor(canvas.end.y / TILE)), Level.H - 1)
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				if fog.drawn_tile_state(Vector2i(x, y)) == FogOfWar.LIT and probe.state[y * Level.W + x] != FogOfWar.LIT:
					exposed += 1
		for y in Level.H:
			for x in Level.W:
				var s := fog.drawn_tile_state(Vector2i(x, y))
				seen_states[s] = true
				if s != probe.state[y * Level.W + x]:
					mismatched += 1
		frames += 1
		# Scripted motion for this frame, applied after its physics tick.
		if f % 10 == 5:
			cam.global_position += Vector2(200, 0) if (f / 10) % 2 == 0 else Vector2(-200, 120)
		if f == 40:
			p.global_position = feet_on(140, 66) # teleport to the ground storey
		if f == 70:
			p.global_position = feet_on(60, 44) + Vector2(0, -150) # fall in the middle storey
	print("U12: frames=%d beyond_view=%d exposed=%d mismatched=%d" % [frames, beyond, exposed, mismatched])
	check(frames == 120, "U12: 120 real frames checked")
	check(beyond > 0, "U12: the camera left the classified view rect on some frames (%d)" % beyond)
	check(seen_states.has(FogOfWar.LIT) and seen_states.has(FogOfWar.REMEMBERED) and seen_states.has(FogOfWar.UNSEEN), "U12: lit, remembered and unseen tiles were all drawn")
	check(exposed == 0, "U12: no canvas tile is shown unfogged unless LIT (got %d)" % exposed)
	check(mismatched == 0, "U12: drawn runs match the classification across the whole level (got %d)" % mismatched)
	teardown(w)
