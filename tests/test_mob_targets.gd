extends SceneTree
## Headless mob multi-target tests (#263, N14): a mob with several registered avatars notices the nearest one it can see,
## re-picks when it dies, ignores one behind a wall and hears footsteps from any of them.
## Run: godot --headless --path . -s tests/test_mob_targets.gd. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const STALKER_SCENE := preload("res://scenes/stalker.tscn")
const CAPTAIN_SCENE := preload("res://scenes/captain.tscn")
const MOTH_SCENE := preload("res://scenes/vent_moth.tscn")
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
	await test_re_picks_when_the_target_is_lost_for_the_memory_time()
	await test_re_picks_when_the_target_leaves()
	await test_a_hit_from_a_non_target_engages_that_avatar()
	await test_stalker_sees_through_a_live_avatar_when_the_target_is_dead()
	await test_vent_crawlers_inherit_the_captains_candidates()
	await test_moth_hears_gunfire_of_a_non_target()
	await test_moth_wakes_on_the_avatar_it_notices()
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


## Registers A then B (the first becomes the default `target`), or B then A when `b_first`.
func spawn(w: Dictionary, scene: PackedScene, feet: Vector2, b_first := false) -> Mob:
	var m: Mob = scene.instantiate()
	w.root.add_child(m)
	m.global_position = feet
	if b_first:
		m.add_target(w.b)
		m.add_target(w.a)
	else:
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
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND), true) # the far B is registered first
	m.patrol_speed = 0.0
	await frames(90)
	check(m.target == w.a, "mob engages the avatar it notices (A), not the unseen one registered first")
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
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND), true) # the walled-off B is registered first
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
	var s: Stalker = spawn(w, STALKER_SCENE, feet_on(86, GROUND))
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


func test_re_picks_when_the_target_is_lost_for_the_memory_time() -> void:
	var w := make_world(feet_on(78, GROUND), feet_on(95, GROUND)) # A 128 px west, B 144 px east, both in sight
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(90)
	check(m.target == w.a and m.state == Mob.State.FIGHT, "fixture: the mob fights A")
	w.a.global_position = feet_on(30, GROUND) # A is lost: far out of sight
	await frames(int(m.lose_sight_time * 60.0) + 40)
	check(m.target == w.b, "mob re-targets the visible B once A is lost for its memory time")
	check(m.state == Mob.State.FIGHT, "mob is still fighting (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_re_picks_when_the_target_leaves() -> void:
	var w := make_world(feet_on(78, GROUND), feet_on(95, GROUND))
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(90)
	check(m.target == w.a and m.state == Mob.State.FIGHT, "fixture: the mob fights A")
	var a: Player = w.a
	a.get_parent().remove_child(a)
	a.queue_free()
	await frames(1)
	await frames(120) # a script error here would stop the mob progressing
	check(m.target == w.b and m.state == Mob.State.FIGHT, "mob re-targets B once A has left and been freed (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_a_hit_from_a_non_target_engages_that_avatar() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(102, GROUND)) # A far away, B 256 px east: beyond notice, within fight range
	w.b.flashlight_on = false # dark: notice range is 60% of base, so B is surely unnoticed
	var m := spawn(w, MOB_SCENE, feet_on(86, GROUND))
	m.patrol_speed = 0.0
	await frames(10)
	check(m.target == w.a and m.state == Mob.State.PATROL, "fixture: the mob patrols, A its first target (target %s, state %s)" % [m.target.name, Mob.State.keys()[m.state]])
	m.take_damage(5.0, Vector2.LEFT, m.centre_global(), w.b)
	check(m.target == w.b, "a hit from B makes B the target")
	check(m.state == Mob.State.FIGHT, "the mob fights at once (state %s)" % Mob.State.keys()[m.state])
	await frames(5)
	check(m.target == w.b and m.state == Mob.State.FIGHT, "it stays on B")
	await teardown(w)


func test_stalker_sees_through_a_live_avatar_when_the_target_is_dead() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(80, GROUND)) # A far away, B 96 px west of the stalker
	var s: Stalker = spawn(w, STALKER_SCENE, feet_on(86, GROUND))
	await frames(2)
	check(s.target == w.a, "fixture: A is the stalker's engaged target")
	w.a.hp = 0.0
	check(s.player_sees(s.centre_global()), "B, alive with a clear view, still sees the stalker when A is dead")
	await teardown(w)


func test_vent_crawlers_inherit_the_captains_candidates() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(130, GROUND))
	var c: Captain = spawn(w, CAPTAIN_SCENE, feet_on(78, GROUND))
	c.vents = [feet_on(100, GROUND), feet_on(106, GROUND)] as Array[Vector2]
	c.vent_interval = 1.0
	await frames(2)
	c.take_damage(c.hp - c.max_hp * 0.6, Vector2.LEFT) # phase 2 opens the vents
	await frames(3)
	var vents := c.vent_crawlers()
	check(not vents.is_empty(), "fixture: a vent wave came out (got %d)" % vents.size())
	var both := not vents.is_empty()
	for v in vents:
		both = both and v.targets.has(w.a) and v.targets.has(w.b)
	check(both, "every vent crawler has both avatars as candidates")
	check(vents.is_empty() or vents[0].target == c.target, "and is engaged on the captain's target")
	await teardown(w)


func test_moth_hears_gunfire_of_a_non_target() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(78, GROUND)) # A far out of earshot; B 128 px west behind a wall
	add_solid(w, Rect2(82 * TILE, GROUND * TILE - 200, 8, 200))
	await frames(2)
	var m: VentMoth = spawn(w, MOTH_SCENE, feet_on(86, GROUND) + Vector2(0, -40))
	await frames(5)
	check(m.target == w.a and m.phase == VentMoth.Phase.PERCH, "fixture: the moth hangs, A its first target and out of earshot")
	w.b.shot_fired.emit(Vector2.RIGHT)
	check(m.phase == VentMoth.Phase.TELEGRAPH, "moth wakes on B's gunshot although A is its first target (phase %d)" % m.phase)
	await teardown(w)


func test_moth_wakes_on_the_avatar_it_notices() -> void:
	var w := make_world(feet_on(30, GROUND), feet_on(83, GROUND)) # A far away; B 48 px west in clear sight
	var m: VentMoth = spawn(w, MOTH_SCENE, feet_on(86, GROUND) + Vector2(0, -40))
	await frames(5)
	check(m.phase == VentMoth.Phase.TELEGRAPH, "moth wakes on B in sight although A is its first target (phase %d)" % m.phase)
	check(m.target == w.b, "and B becomes the avatar it swoops at")
	await teardown(w)
