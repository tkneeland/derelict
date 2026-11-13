extends SceneTree
## Headless Door tests (#45) against a real Level, Player, FogOfWar, Looting and Mob. Run:
## godot --headless --path . -s tests/test_doors.gd
## A closed door is 1 tile wide and 3 tall: it blocks movement, bullets and the fog's sight rays. E within 24 px
## toggles it (a container in range takes E first); it slides for 0.25 s and only then changes collision. Mobs open a
## door blocking their patrol, crawlers can't, and the door's sound alerts mobs within 120 px. Exits 1 on any failure.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row (feet y = 1056)
const DOOR_COL := 88 # a free-standing test door on the open ground storey, x 1408..1424

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_closed_door_blocks_sight_and_open_door_does_not()
	await test_closed_door_stops_a_bullet_and_open_door_lets_it_pass()
	await test_e_within_24_px_toggles_the_door_and_outside_does_nothing()
	await test_a_container_in_range_takes_e_before_the_door()
	await test_a_mob_opens_a_door_blocking_its_patrol()
	await test_a_crawler_cannot_open_a_door()
	await test_the_door_sound_alerts_mobs_within_120_px()
	await test_level_places_4_doors_in_wall_gaps_and_main_spawns_them()
	print("door tests: %d checks, %d failed" % [_checks, _failures])
	Sfx.sink = null
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func step() -> void:
	await physics_frame
	await process_frame
	await physics_frame


func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


## Real Level + Player + Looting + FogOfWar (no camera) under a fresh root.
func make_world(player_at: Vector2) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	player.inventory = Inventory.new(10, 6)
	root_node.add_child(player)
	var looting := Looting.new()
	looting.setup(player)
	root_node.add_child(looting)
	root.add_child(root_node)
	player.global_position = player_at
	var fog := FogOfWar.new()
	fog.setup(level, player, null) # after the level is built: LineOfSight reads its tiles
	root_node.add_child(fog)
	await step()
	return {"root": root_node, "level": level, "player": player, "looting": looting, "fog": fog}


func add_door(w: Dictionary, col: int, floor_row: int) -> Door:
	var d := Door.new()
	w.root.add_child(d)
	d.global_position = feet_on(col, floor_row)
	return d


func spawn(w: Dictionary, scene: PackedScene, feet: Vector2, facing: float) -> Mob:
	var m: Mob = scene.instantiate()
	w.root.add_child(m)
	m.global_position = feet
	m.facing = facing
	return m


## Waits out a slide (0.25 s) with margin.
func slide() -> void:
	await frames(24)


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


func only(sink: Array, sound: StringName) -> Array:
	return sink.filter(func(e: Dictionary) -> bool: return e.name == sound)


# --- sight ----------------------------------------------------------------------

func test_closed_door_blocks_sight_and_open_door_does_not() -> void:
	var w := await make_world(feet_on(82, GROUND))
	var fog: FogOfWar = w.fog
	var door := add_door(w, DOOR_COL, GROUND)
	await step()
	var behind := Vector2(1440, 1048) # low, just past the door
	var in_front := Vector2(1402, 1052) # at the door's foot, on the player's side
	check(not fog.is_point_visible(behind), "a closed door hides a point behind it from the fog's sight query")
	check(fog.is_point_visible(in_front), "a closed door still lets you see the floor in front of it")
	door.toggle()
	await frames(6) # 0.1 s into the 0.25 s slide
	await step()
	check(not fog.is_point_visible(behind), "a sliding door keeps blocking sight until the slide finishes")
	await slide()
	await step()
	check(door.is_open, "the door is open once the 0.25 s slide has finished")
	check(fog.is_point_visible(behind), "an open door does not block sight")
	await teardown(w)


# --- bullets --------------------------------------------------------------------

func fire_east(w: Dictionary, from: Vector2) -> Array:
	var sink: Array = []
	Sfx.sink = sink
	var b := Projectile.new()
	b.setup(from, from + Vector2(4, 0), Vector2(900, 0), 10.0, [])
	w.root.add_child(b)
	await frames(30)
	Sfx.sink = null
	return only(sink, &"impact_wall")


func test_closed_door_stops_a_bullet_and_open_door_lets_it_pass() -> void:
	var w := await make_world(feet_on(80, GROUND))
	var door := add_door(w, DOOR_COL, GROUND)
	await frames(2)
	var hits := await fire_east(w, Vector2(1340, 1036))
	check(hits.size() == 1 and absf(hits[0].pos.x - 1405.0) <= 2.0, "a closed door stops a bullet at its face like a wall (%s)" % [hits])
	door.toggle()
	await slide()
	hits = await fire_east(w, Vector2(1340, 1036))
	var early := hits.filter(func(e: Dictionary) -> bool: return e.pos.x < 1500.0)
	check(early.is_empty(), "an open door lets a bullet pass (%s)" % [hits])
	await teardown(w)


# --- interact -------------------------------------------------------------------

func test_e_within_24_px_toggles_the_door_and_outside_does_nothing() -> void:
	var w := await make_world(Vector2(1416 - 30, 1056))
	var looting: Looting = w.looting
	var door := add_door(w, DOOR_COL, GROUND)
	await frames(2)
	check(not looting.interact() and not door.target_open, "E 30 px from the door does nothing")
	w.player.global_position = Vector2(1416 - 20, 1056)
	await frames(1)
	var sink: Array = []
	Sfx.sink = sink
	check(looting.interact() and door.target_open, "E 20 px from the door opens it")
	var opened := only(sink, &"door_open")
	check(opened.size() == 1 and opened[0].positional, "opening plays a positional door_open")
	await slide()
	check(door.is_open, "the opened door is passable after the slide")
	w.player.global_position = Vector2(1416 - 20, 1056)
	await frames(1)
	sink.clear()
	check(looting.interact() and not door.target_open, "E again closes it")
	check(only(sink, &"door_close").size() == 1, "closing plays door_close")
	await slide()
	check(not door.is_open, "the closed door blocks again after the slide")
	await teardown(w)


func test_a_container_in_range_takes_e_before_the_door() -> void:
	var w := await make_world(Vector2(1416 - 20, 1056))
	var looting: Looting = w.looting
	var door := add_door(w, DOOR_COL, GROUND)
	var crate := LootContainer.crate(1)
	w.root.add_child(crate)
	crate.global_position = Vector2(1416 - 34, 1056) # 14 px from the player, 34 px from the door
	await frames(2)
	check(looting.interact() and looting.current == crate, "E with a crate and a door in range opens the crate")
	check(not door.target_open, "the door is left alone while a container is in range")
	looting.close()
	crate.global_position = Vector2(1416 - 60, 1056) # out of range
	await frames(1)
	check(looting.interact() and door.target_open and looting.current == null, "with no container in range E opens the door")
	await teardown(w)


# --- mobs -----------------------------------------------------------------------

func test_a_mob_opens_a_door_blocking_its_patrol() -> void:
	var w := await make_world(feet_on(30, GROUND)) # player far away; the mob has no target
	var door := add_door(w, DOOR_COL, GROUND)
	var m := spawn(w, MOB_SCENE, feet_on(84, GROUND), 1.0)
	var passed := false
	for i in 240:
		await frames(1)
		if m.global_position.x > 1430.0:
			passed = true
			break
	check(door.is_open, "a patrolling mob opens the door in its way")
	check(passed, "the mob walks on through the open door (x %.0f)" % m.global_position.x)
	check(m.state == Mob.State.PATROL, "a mob is not alerted by its own door")
	await teardown(w)


func test_a_crawler_cannot_open_a_door() -> void:
	var w := await make_world(feet_on(30, GROUND))
	var door := add_door(w, DOOR_COL, GROUND)
	var c := spawn(w, CRAWLER_SCENE, feet_on(85, GROUND), 1.0)
	check(not c.can_open_doors, "a crawler can't open doors")
	var max_x := c.global_position.x
	for i in 180:
		await frames(1)
		max_x = maxf(max_x, c.global_position.x)
	check(not door.target_open and not door.is_open, "a crawler leaves the door closed")
	check(max_x < 1408.0 and c.facing < 0.0, "the crawler turns back at the door (max x %.0f)" % max_x)
	await teardown(w)


func test_the_door_sound_alerts_mobs_within_120_px() -> void:
	var w := await make_world(feet_on(30, GROUND))
	var door := add_door(w, DOOR_COL, GROUND)
	var near := spawn(w, MOB_SCENE, Vector2(1416 + 100, 1056), 1.0)
	var far := spawn(w, MOB_SCENE, Vector2(1416 - 150, 1056), -1.0)
	await frames(2)
	door.toggle(w.player)
	check(near.state == Mob.State.ALERT, "a mob 100 px from the door hears it and goes ALERT")
	check(far.state == Mob.State.PATROL, "a mob 150 px away does not hear it")
	await teardown(w)


# --- placement ------------------------------------------------------------------

func test_level_places_4_doors_in_wall_gaps_and_main_spawns_them() -> void:
	var w := await make_world(feet_on(6, GROUND))
	var level: Level = w.level
	check(level.door_spawns.size() == 4, "the level places 4 doors (got %d)" % level.door_spawns.size())
	for at in level.door_spawns:
		var cell := level.local_to_map(level.to_local(at + Vector2(0, -8)))
		var gap := true
		for dy in 3:
			if level.get_cell_source_id(cell + Vector2i(0, -dy)) != -1:
				gap = false
		var in_wall := level.get_cell_atlas_coords(cell + Vector2i(0, -3)) == Level.T_SOLID \
				and level.get_cell_atlas_coords(cell + Vector2i(0, 1)) == Level.T_SOLID
		check(gap and in_wall, "door at %s fills a 3-tile gap in a wall, on a solid floor" % at)
		check(at.y > 22 * TILE + 1, "door at %s is on the middle or ground storey" % at)
	await teardown(w)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(10)
	var doors := get_nodes_in_group(Door.GROUP).filter(func(n: Node) -> bool: return not n is VaultDoor) # the vault door (#93) is its own
	var main_level: Level = main.get_node("Level")
	# Main builds the assembled map (#35): its door count depends on the seed; main spawns one door per spot.
	check(not doors.is_empty() and doors.size() == main_level.door_spawns.size(),
		"main spawns the level's doors (got %d of %d)" % [doors.size(), main_level.door_spawns.size()])
	main.queue_free()
	await frames(2)
