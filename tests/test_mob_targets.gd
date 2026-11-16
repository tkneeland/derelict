extends SceneTree
## Headless mob multi-target tests (#263, N14): a mob with several registered avatars notices the nearest one it can see,
## re-picks when it dies, ignores one behind a wall and hears footsteps from any of them.
## Run: godot --headless --path . -s tests/test_mob_targets.gd. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row (feet y = 1056)

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_engages_the_one_it_notices()
	await test_switches_when_that_one_dies()
	await test_ignores_one_behind_a_wall()
	await test_hears_footsteps_of_a_non_target()
	await test_crawler_switches_when_that_one_dies()
	await test_scavenger_hears_gunfire_of_a_non_target()
	await test_stalker_strikes_the_avatar_in_reach()
	print("mob target tests: %d checks, %d failed" % [_checks, _failures])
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


func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


## Real Level plus two real Players (A, B) under a fresh root.
func make_world(a_at: Vector2, b_at: Vector2) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var players: Array[Player] = []
	for n in ["PlayerA", "PlayerB"]:
		var p: Player = PLAYER_SCENE.instantiate()
		p.name = n
		p.level_path = NodePath("../Level")
		root_node.add_child(p)
		players.append(p)
	root.add_child(root_node)
	players[0].global_position = a_at
	players[1].global_position = b_at
	return {"root": root_node, "level": level, "a": players[0], "b": players[1]}


func spawn(w: Dictionary, scene: PackedScene, feet: Vector2) -> Mob:
	var m: Mob = scene.instantiate()
	w.root.add_child(m)
	m.global_position = feet
	m.add_target(w.a)
	m.add_target(w.b)
	return m


## A solid (world-layer) box, like a solid tile: blocks movement, bullets and sight.
func add_solid(w: Dictionary, rect: Rect2) -> void:
	var body := StaticBody2D.new()
	body.collision_layer = Layers.WORLD
	var shape := CollisionShape2D.new()
	var box := RectangleShape2D.new()
	box.size = rect.size
	shape.shape = box
	body.add_child(shape)
	w.root.add_child(body)
	body.global_position = rect.get_center()


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


func test_engages_the_one_it_notices() -> void:
	var w := make_world(feet_on(78, GROUND), feet_on(130, GROUND)) # B is 44 tiles away
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(90)
	check(m.target == w.a, "mob engages the avatar it notices (A), not the unseen one")
	check(m.state == Mob.State.FIGHT, "mob fights the noticed avatar (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_switches_when_that_one_dies() -> void:
	var w := make_world(feet_on(78, GROUND), feet_on(95, GROUND)) # A 128 px west, B 144 px east
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(90)
	check(m.target == w.a and m.state == Mob.State.FIGHT, "fixture: the mob fights the nearer avatar A")
	w.a.hp = 0.0
	await frames(120)
	check(m.target == w.b, "mob re-targets B once A is dead")
	check(m.state == Mob.State.FIGHT, "mob keeps fighting, now B (state %s)" % Mob.State.keys()[m.state])
	check(w.b.hp < w.b.max_hp, "B is the one being shot")
	await teardown(w)


func test_ignores_one_behind_a_wall() -> void:
	var w := make_world(feet_on(94, GROUND), feet_on(82, GROUND)) # B 64 px west behind a wall, A 128 px east in sight
	add_solid(w, Rect2(84 * TILE, GROUND * TILE - 200, 8, 200))
	await frames(2) # let the wall register in the physics space before the mob looks
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(60)
	check(m.global_position.distance_to(w.b.global_position) < m.global_position.distance_to(w.a.global_position), "fixture: B is nearer")
	check(m.target == w.a, "mob picks the farther avatar in sight over the nearer one behind a wall")
	check(m.state != Mob.State.PATROL, "mob noticed A (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_hears_footsteps_of_a_non_target() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(80, GROUND)) # A far away; B 96 px west behind a wall
	add_solid(w, Rect2(83 * TILE, GROUND * TILE - 200, 8, 200))
	await frames(2) # let the wall register in the physics space before the mob looks
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(10) # both land on the floor
	w.b.set_physics_process(false)
	w.b.velocity.x = 100.0 # running: footstep radius 140 px
	check(w.b.footstep_radius() > 0.0, "fixture: B's footsteps carry")
	check(m.target == w.a and m.state == Mob.State.PATROL, "fixture: the mob patrols, engaged with no one nearby")
	await frames(3)
	check(m.state == Mob.State.ALERT, "mob hears B's footsteps although A is its first target (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_crawler_switches_when_that_one_dies() -> void:
	var w := make_world(feet_on(82, GROUND), feet_on(91, GROUND)) # A 64 px west, B 80 px east
	var c := spawn(w, CRAWLER_SCENE, feet_on(86, GROUND))
	c.patrol_speed = 0.0
	await frames(90)
	check(c.target == w.a and c.state == Mob.State.FIGHT, "fixture: the crawler fights the nearer avatar A (state %s)" % Mob.State.keys()[c.state])
	w.a.hp = 0.0
	await frames(60)
	check(c.target == w.b and c.state == Mob.State.FIGHT, "crawler re-targets B once A is dead (state %s)" % Mob.State.keys()[c.state])
	await teardown(w)


func test_scavenger_hears_gunfire_of_a_non_target() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(78, GROUND)) # A far out of earshot; B 128 px west behind a wall
	add_solid(w, Rect2(82 * TILE, GROUND * TILE - 200, 8, 200))
	await frames(2) # let the wall register in the physics space before the mob looks
	var s: Scavenger = spawn(w, preload("res://scenes/scavenger.tscn"), feet_on(86, GROUND))
	s.patrol_speed = 0.0
	s.facing = 1.0
	await frames(10)
	check(s.target == w.a and s.state == Mob.State.PATROL, "fixture: the scavenger patrols, A its first target and out of earshot")
	w.b.shot_fired.emit(Vector2.RIGHT)
	check(s.state == Mob.State.ALERT, "scavenger hears B's gunshot although A is its first target (state %s)" % Mob.State.keys()[s.state])
	check(s.facing < 0.0, "it turns toward B's gunshot")
	await teardown(w)


func test_stalker_strikes_the_avatar_in_reach() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(87, GROUND)) # A far away; B right beside the stalker
	var s: Stalker = spawn(w, preload("res://scenes/stalker.tscn"), feet_on(86, GROUND))
	check(s.target == w.a, "fixture: A is the stalker's first target")
	var hit := false
	for i in 300:
		await physics_frame
		if w.b.hp < w.b.max_hp:
			hit = true
			break
	check(hit, "the stalker strikes B, the avatar in reach")
	check(w.a.hp == w.a.max_hp, "A, far away, is untouched")
	await teardown(w)
