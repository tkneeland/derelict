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
	await test_fog_fades_monotonically_to_target()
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
	var level := Level.fixed()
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
	var level := Level.fixed()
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
	# One-way platform _platform(50, 19, 11): row 19, x tiles 50-60.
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
	# Floor B: player in the ground storey 9 tiles below floor B (mid-air; checked the step after the move), dummy on floor B above.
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


# --- drawing (U12, U13) ------------------------------------------------------------

## Spec values (#19): fog alpha per state, and fade times at 60 physics ticks/s.
const ALPHA_REMEMBERED := 0.55
const REVEAL_STEP := 1.0 / 6.0 # 0.1 s from opaque to clear
const REFOG_STEP := 1.0 / 18.0 # 0.3 s from clear to opaque
const LATE_TICKS := 19 # 0.3 s + one frame
const EPS := 1.5 / 255.0 # 8-bit alpha quantization
const BYTE := 1.0 / 255.0 # one byte of rounding


## Records one cell's drawn alpha and state after every fog physics tick.
class AlphaTrace extends Node:
	var fog: FogOfWar
	var cell: Vector2i
	var alpha := PackedFloat32Array()
	var state := PackedInt32Array()

	func _init() -> void:
		process_physics_priority = 200

	func _physics_process(_delta: float) -> void:
		alpha.append(fog.drawn_alpha(cell))
		state.append(fog.tile_state(cell))


## Traces cell for n ticks after moving the player to feet; returns the trace.
func trace_after_move(w: Dictionary, cell: Vector2i, feet: Vector2, n: int) -> AlphaTrace:
	var tr := AlphaTrace.new()
	tr.fog = w.fog
	tr.cell = cell
	w.root.add_child(tr)
	w.player.global_position = feet
	for i in n:
		await physics_frame
	await physics_frame
	w.root.remove_child(tr)
	tr.queue_free()
	return tr


## Checks one fade leg: monotonic from `from` to `to`, at most `step` per tick,
## first tick moved exactly one step, and settled within max_ticks.
func check_fade(tr: AlphaTrace, from: float, to: float, step: float, max_ticks: int, label: String) -> void:
	var a := tr.alpha
	var prev := from
	var monotonic := true
	var max_jump := 0.0
	var settled_at := -1
	for i in a.size():
		var d := a[i] - prev
		max_jump = maxf(max_jump, absf(d))
		if (to > from and d < -EPS) or (to < from and d > EPS):
			monotonic = false
		if settled_at < 0 and absf(a[i] - to) <= EPS:
			settled_at = i
		prev = a[i]
	var first_expected := move_toward(from, to, step)
	check(a.size() > 0 and absf(a[0] - first_expected) <= EPS, "U13 %s: first tick moves one step %.3f -> %.3f (got %.3f)" % [label, from, first_expected, a[0] if a.size() > 0 else -1.0])
	check(monotonic, "U13 %s: drawn alpha moves monotonically toward %.2f" % [label, to])
	check(max_jump <= step + EPS, "U13 %s: no jump larger than one tick's step %.3f (max %.3f)" % [label, step, max_jump])
	check(settled_at >= 0 and settled_at < max_ticks, "U13 %s: reaches %.2f within %d ticks (tick %d)" % [label, to, max_ticks, settled_at])
	check(absf(a[a.size() - 1] - to) <= EPS, "U13 %s: and stays at %.2f (last %.3f)" % [label, to, a[a.size() - 1]])


## U13 (#19): a tile's drawn fog fades to its target instead of popping:
## reveal ~0.1 s, re-fog ~0.3 s, monotonic, never more than one tick's step.
## The tile is the floor-level air just past the cover block, which stays on
## screen while the player steps behind the block (off-screen tiles may snap).
func test_fog_fades_monotonically_to_target() -> void:
	var w := await make_world(feet_on(10, 66))
	var fog: FogOfWar = w.fog
	var cell := Vector2i(95, 21)
	for i in 30:
		await physics_frame
	check(fog.tile_state(cell) == FogOfWar.UNSEEN and absf(fog.drawn_alpha(cell) - 1.0) <= EPS, "U13: tile never seen is drawn opaque (%.3f)" % fog.drawn_alpha(cell))
	var tr := await trace_after_move(w, cell, feet_on(96, 22), 25)
	check(tr.state[0] == FogOfWar.LIT, "U13 reveal: tile is LIT from the first tick")
	check_fade(tr, 1.0, 0.0, REVEAL_STEP, 7, "reveal unseen")
	tr = await trace_after_move(w, cell, feet_on(80, 22), 40)
	check(tr.state[0] == FogOfWar.REMEMBERED, "U13 re-fog: tile behind the cover block is REMEMBERED from the first tick")
	check(fog.view_rect().has_point(cell_centre(cell)), "U13 re-fog: the tile stays inside the view rect (on screen)")
	check_fade(tr, 0.0, ALPHA_REMEMBERED, REFOG_STEP, LATE_TICKS, "re-fog remembered")
	tr = await trace_after_move(w, cell, feet_on(96, 22), 25)
	check_fade(tr, ALPHA_REMEMBERED, 0.0, REVEAL_STEP, 7, "reveal remembered")
	teardown(w)


## Checks the fade invariant over the whole level after every fog physics tick.
class FadeProbe extends Node:
	var fog: FogOfWar
	var prev := PackedFloat32Array()
	var prev_target := PackedFloat32Array()
	var since := PackedInt32Array() # ticks since the cell's target last changed
	var ticks := 0
	var below := 0 # non-LIT cell drawn below min(target, previous alpha)
	var pending := PackedInt32Array() # cells that moved more than one tick's step this frame
	var away := 0 # moved away from its target
	var late := 0 # off target longer than the fade time + one frame
	var settled := {} # settled alpha values seen (0, 0.55, 1)

	func _init() -> void:
		process_physics_priority = 200

	func _physics_process(_delta: float) -> void:
		var n := Level.W * Level.H
		var first := prev.is_empty()
		if first:
			prev.resize(n)
			prev_target.resize(n)
			since.resize(n)
		for y in Level.H:
			for x in Level.W:
				var i := y * Level.W + x
				var c := Vector2i(x, y)
				var s := fog.tile_state(c)
				var a := fog.drawn_alpha(c)
				var t := 0.0 if s == FogOfWar.LIT else (ALPHA_REMEMBERED if s == FogOfWar.REMEMBERED else 1.0)
				if not first:
					var p := prev[i]
					if s != FogOfWar.LIT and a < minf(t, p) - EPS:
						below += 1
					if a - p > REFOG_STEP + BYTE or p - a > REVEAL_STEP + BYTE:
						pending.append(i)
					if absf(a - t) > absf(p - t) + EPS:
						away += 1
					since[i] = 0 if absf(t - prev_target[i]) > 0.001 else since[i] + 1
					if absf(a - t) > EPS and since[i] > LATE_TICKS:
						late += 1
				if absf(a - t) <= EPS:
					settled[s] = true
				prev[i] = a
				prev_target[i] = t
		ticks += 1


## Runs last in each frame's _process, after the camera has moved, so the canvas
## transform is the one this frame renders with. Counts the over-step cells of
## this frame's fog ticks that are on that canvas, grown by one tile for the
## linear-filter bleed.
class CanvasProbe extends Node:
	var fade: FadeProbe
	var level: Level
	var jumps := 0

	func _init() -> void:
		process_priority = 1000

	func _process(_delta: float) -> void:
		var vp := get_viewport().get_visible_rect().size
		var canvas: Rect2 = get_viewport().get_canvas_transform().affine_inverse() * Rect2(Vector2.ZERO, vp)
		var o := level.global_position
		var x0 := int(floor((canvas.position.x - o.x) / Level.TILE)) - 1
		var x1 := int(floor((canvas.end.x - o.x) / Level.TILE)) + 1
		var y0 := int(floor((canvas.position.y - o.y) / Level.TILE)) - 1
		var y1 := int(floor((canvas.end.y - o.y) / Level.TILE)) + 1
		for i in fade.pending:
			var x := i % Level.W
			var y := i / Level.W
			if x >= x0 and x <= x1 and y >= y0 and y <= y1:
				jumps += 1
		fade.pending.clear()


## Snapshots the classified view rect in the frame's _process (after the fog).
class FrameProbe extends Node:
	var fog: FogOfWar
	var view := Rect2()

	func _init() -> void:
		process_priority = 200

	func _process(_delta: float) -> void:
		view = fog.view_rect()


## U12 (#19 fade invariant): over real frames with a moving GameCamera (falls,
## 200 px look-ahead jumps, flicks there and back, a teleport), no tile that is not LIT is ever drawn
## with less fog than min(its target, its previous alpha): fog only thins while
## revealing a LIT tile. Every tile moves toward its target, by at most one
## tick's step (re-fog or reveal, + 1 byte) while on the rendered canvas
## (off-screen tiles may snap to it), and reaches it within the fade time plus
## one frame.
func test_moving_camera_never_exposes_unfogged_terrain() -> void:
	var w := await make_world(feet_on(30, 22) + Vector2(0, -160), true)
	var fog: FogOfWar = w.fog
	var cam: GameCamera = w.camera
	var p: Player = w.player
	var fp := FrameProbe.new()
	fp.fog = fog
	w.root.add_child(fp)
	var probe := FadeProbe.new()
	probe.fog = fog
	w.root.add_child(probe)
	var cp := CanvasProbe.new()
	cp.fade = probe
	cp.level = w.level
	w.root.add_child(cp)
	await physics_frame
	await process_frame
	var vp := root.get_visible_rect().size
	var frames := 0
	var beyond := 0 # frames whose canvas rect left the classified view rect
	for f in 120:
		await physics_frame
		await process_frame
		var canvas: Rect2 = root.get_canvas_transform().affine_inverse() * Rect2(Vector2.ZERO, vp)
		if not fp.view.encloses(canvas):
			beyond += 1
		frames += 1
		# Scripted motion for this frame, applied after its physics tick.
		if f % 10 == 5:
			cam.global_position += Vector2(200, 0) if (f / 10) % 2 == 0 else Vector2(-200, 120)
		if f == 40:
			p.global_position = feet_on(140, 66) # teleport to the ground storey
		if f == 70:
			p.global_position = feet_on(60, 44) + Vector2(0, -150) # fall in the middle storey
		# Look-ahead flicks there and back: the canvas returns over tiles the
		# shifted view had just dropped out of LIT.
		if f == 100 or f == 110:
			cam.global_position += Vector2(200, 0) if f == 100 else Vector2(0, 120)
		if f == 101 or f == 111:
			cam.global_position -= Vector2(200, 0) if f == 101 else Vector2(0, 120)
	print("U12: frames=%d ticks=%d beyond_view=%d below=%d jumps=%d away=%d late=%d" % [frames, probe.ticks, beyond, probe.below, cp.jumps, probe.away, probe.late])
	check(frames == 120 and probe.ticks >= 120, "U12: 120 real frames and %d fog ticks checked" % probe.ticks)
	check(beyond > 0, "U12: the camera left the classified view rect on some frames (%d)" % beyond)
	check(probe.settled.has(FogOfWar.LIT) and probe.settled.has(FogOfWar.REMEMBERED) and probe.settled.has(FogOfWar.UNSEEN), "U12: clear, remembered and opaque fog were all drawn")
	check(probe.below == 0, "U12: no non-LIT tile is drawn below min(target, previous alpha) (got %d)" % probe.below)
	check(cp.jumps == 0, "U12: no tile's alpha jumps more than one tick's step (got %d)" % cp.jumps)
	check(probe.away == 0, "U12: no tile's alpha moves away from its target (got %d)" % probe.away)
	check(probe.late == 0, "U12: every tile reaches its target within the fade time + one frame (got %d)" % probe.late)
	teardown(w)
