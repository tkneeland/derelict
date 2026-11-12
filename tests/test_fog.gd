extends SceneTree
## Headless fog-of-war tests. Run: godot --headless --path . -s tests/test_fog.gd
## Builds real Level/Player/Dummy worlds and drives real physics/process frames.
## Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame # let the root enter the tree before building nodes
	await test_wall_blocks_sight()
	await test_floor_blocks_sight()
	await test_platforms_and_ladders_do_not_block_sight()
	await test_sight_matches_direct_raycast_oracle()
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


func space() -> PhysicsDirectSpaceState2D:
	return root.get_world_2d().direct_space_state


func sees(los: LineOfSight, eye: Vector2, view: Rect2, p: Vector2) -> bool:
	return Geometry2D.is_point_in_polygon(p, los.polygon(space(), eye, view))


# --- LineOfSight (U1-U3, U9) -------------------------------------------------

## U1: the cover block (tiles 86-89, rows 16-21) hides what is behind it.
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
## directions, for 73 eyes x 60 random open-air points inside camera-derived view rects.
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
	check(eyes == 73, "U9: 73 open-air eyes (got %d)" % eyes)
	check(false_shown == 0, "U9: no point outside line of sight is shown (got %d)" % false_shown)
	check(false_hidden <= truly_visible * 0.002, "U9: false-hidden <= 0.2%% of truly visible (%d / %d)" % [false_hidden, truly_visible])
	teardown(w)
