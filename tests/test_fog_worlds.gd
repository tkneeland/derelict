extends SceneTree
## Headless tests for per-World2D fog scoping (#261). Run: godot --headless --path . -s tests/test_fog_worlds.gd
## Two SubViewports, each with its own World2D: A has a level, player and enabled fog; B has only a level.
## Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const DUMMY_SCENE := preload("res://scenes/dummy.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_fog_is_scoped_to_its_world()
	await test_compute_sight_matches_fog_polygon()
	await test_door_in_other_world_does_not_change_sight()
	print("fog worlds tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


func step() -> void:
	await physics_frame
	await process_frame
	await physics_frame


func make_viewport() -> SubViewport:
	var vp := SubViewport.new()
	vp.world_2d = World2D.new()
	vp.size = Vector2i(64, 64)
	root.add_child(vp)
	return vp


## World A: level + player + enabled fog (no camera). World B: level only.
func make_worlds(player_feet := feet_on(80, 22)) -> Dictionary:
	var va := make_viewport()
	var vb := make_viewport()
	var ra := Node2D.new()
	var level_a := Level.fixed()
	level_a.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	ra.add_child(level_a)
	ra.add_child(player)
	va.add_child(ra)
	player.global_position = player_feet
	var fog := FogOfWar.new()
	fog.setup(level_a, player, null)
	ra.add_child(fog)
	var rb := Node2D.new()
	var level_b := Level.fixed()
	level_b.name = "Level"
	rb.add_child(level_b)
	vb.add_child(rb)
	await step()
	await step()
	return {"va": va, "vb": vb, "ra": ra, "rb": rb, "player": player, "fog": fog}


func spawn_dummy(parent: Node, feet: Vector2) -> Dummy:
	var d: Dummy = DUMMY_SCENE.instantiate()
	parent.add_child(d)
	d.global_position = feet
	return d


func teardown(w: Dictionary) -> void:
	for k in ["va", "vb"]:
		var n: Node = w[k]
		root.remove_child(n)
		n.free()


func test_fog_is_scoped_to_its_world() -> void:
	var w := await make_worlds()
	check(w.va.world_2d != w.vb.world_2d, "fixture: the two viewports have different World2Ds")
	var feet := feet_on(94, 22) # behind the cover block from A's player
	var p := feet + Vector2(0, -15)
	var da := spawn_dummy(w.ra, feet)
	var db := spawn_dummy(w.rb, feet)
	check(not da.visible, "A: dummy behind cover is hidden on spawn (control)")
	check(db.visible, "B: dummy at the same point stays visible on spawn")
	await step()
	await step()
	check(not da.visible, "A: dummy behind cover stays hidden after frames (control)")
	check(db.visible, "B: dummy stays visible after frames (A's fog pass does not hide it)")
	var pb := Projectile.new()
	pb.setup(p, p, Vector2(1, 0), 0.0, [])
	w.rb.add_child(pb)
	check(pb.visible, "B: projectile at the hidden point is visible on spawn")
	await process_frame
	check(not is_instance_valid(pb) or pb.visible, "B: projectile stays visible after a frame (if still alive)")

	var a_node: Node = w.player
	var b_node: Node = w.rb
	check(FogOfWar.point_in_sight(p, b_node), "point_in_sight(p, B node) is true")
	check(not FogOfWar.hiding_active(b_node), "hiding_active(B node) is false")
	check(not FogOfWar.point_in_sight(p, a_node), "point_in_sight(p, A node) is false")
	check(FogOfWar.hiding_active(a_node), "hiding_active(A node) is true")
	check(not FogOfWar.point_in_sight(p), "point_in_sight(p) with no scope keeps any-world behaviour (false)")
	check(not FogOfWar.point_in_sight(p, w.va.world_2d) and FogOfWar.point_in_sight(p, w.vb.world_2d), "a World2D can be passed as the scope")

	var sink := []
	Sfx.sink = sink
	Sfx.play_at(&"hit_dummy", p, 0.0, false, false, b_node)
	Sfx.play_at(&"hit_dummy", p, 0.0, false, false, a_node)
	Sfx.sink = null
	check(sink.size() == 2 and sink[0].muffled == false, "sound in B is not muffled by A's fog")
	check(sink.size() == 2 and sink[1].muffled == true, "same sound in A is muffled (control)")
	teardown(w)


func test_compute_sight_matches_fog_polygon() -> void:
	var w := await make_worlds()
	var fog: FogOfWar = w.fog
	var player: Player = w.player
	var eye := player.global_position + player.shoulder_local()
	var los := LineOfSight.new(fog._level)
	var space: PhysicsDirectSpaceState2D = w.va.world_2d.direct_space_state
	var poly := FogOfWar.compute_sight(los, space, eye, fog.view_rect())
	check(poly.size() >= 3, "compute_sight returns a polygon")
	check(poly == fog.sight_polygon(), "compute_sight equals the fog's sight polygon")
	teardown(w)


## A closed door in world B must not add its corners to world A's sight polygon (the door filter in _compute).
## Geometry from tests/test_doors.gd: player on the ground storey at column 82, door at column 88.
func test_door_in_other_world_does_not_change_sight() -> void:
	var w := await make_worlds(feet_on(82, 66))
	var fog: FogOfWar = w.fog
	var behind := Vector2(1440, 1048) # low, just past the door
	var before := fog.sight_polygon()
	var db := Door.new()
	w.rb.add_child(db)
	db.global_position = feet_on(88, 66)
	await step()
	check(db.get_world_2d() == w.vb.world_2d, "fixture: the door is in world B")
	check(fog.sight_polygon() == before, "a closed door in world B leaves world A's sight polygon unchanged")
	check(fog.is_point_visible(behind), "A still sees the point behind world B's door")
	var da := Door.new()
	w.ra.add_child(da)
	da.global_position = feet_on(88, 66)
	await step()
	check(not fog.is_point_visible(behind), "control: the same door in world A hides that point")
	teardown(w)
