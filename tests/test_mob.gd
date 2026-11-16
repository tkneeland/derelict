extends SceneTree
## Headless Mob tests (#6) against a real Level and a real Player. Run: godot --headless --path . -s tests/test_mob.gd
## Mobs run under the real physics loop (await physics_frame). Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row (feet y = 1056)

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_patrol_turns_at_a_ledge()
	await test_no_notice_through_a_wall()
	await test_notices_in_the_open_after_the_reaction_delay()
	await test_a_hit_triggers_aggro_at_once()
	await test_shoots_the_player_in_bursts()
	await test_retreats_to_cover_under_30_percent_hp()
	await test_dies_at_zero_hp_and_leaves_a_body()
	await test_bullets_do_not_hurt_other_mobs()
	await test_main_spawns_mobs_across_the_storeys()
	print("mob tests: %d checks, %d failed" % [_checks, _failures])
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


## Real Level (+ a real Player when player_at is a Vector2) under a fresh root.
func make_world(player_at: Variant) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var player: Player = null
	if player_at is Vector2:
		player = PLAYER_SCENE.instantiate()
		player.name = "Player"
		player.level_path = NodePath("../Level")
		root_node.add_child(player)
	root.add_child(root_node)
	if player != null:
		player.global_position = player_at
	return {"root": root_node, "level": level, "player": player}


func spawn_mob(w: Dictionary, feet: Vector2, target: Player) -> Mob:
	var m: Mob = MOB_SCENE.instantiate()
	w.root.add_child(m)
	m.global_position = feet
	m.target = target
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


func sight_blocked(w: Dictionary, from: Vector2, to: Vector2) -> bool:
	var q := PhysicsRayQueryParameters2D.create(from, to, Layers.WORLD)
	return not (w.root as Node2D).get_world_2d().direct_space_state.intersect_ray(q).is_empty()


func shots(sink: Array) -> Array:
	return sink.filter(func(e: Dictionary) -> bool: return e.name == &"shot")


# --- patrol -------------------------------------------------------------------

## Top-storey platform (50, 19, 11): x 800..976, top y 304, open air below it.
func test_patrol_turns_at_a_ledge() -> void:
	var w := make_world(null)
	var m := spawn_mob(w, Vector2(55 * TILE + 8, 19 * TILE), null)
	m.facing = 1.0
	var max_x := m.global_position.x
	var max_y := m.global_position.y
	for i in 300:
		await frames(1)
		max_x = maxf(max_x, m.global_position.x)
		max_y = maxf(max_y, m.global_position.y)
	check(max_x > 940.0, "patrolling mob walks toward the platform's east edge (reached x %.0f)" % max_x)
	check(max_x + 6.0 <= 976.0, "patrolling mob never steps past the ledge (max x %.0f)" % max_x)
	check(max_y <= 304.5, "patrolling mob never drops off the platform (max feet y %.1f)" % max_y)
	check(m.facing < 0.0 and m.global_position.x < max_x - 20.0, "patrolling mob turns at the ledge and walks back")
	check(m.state == Mob.State.PATROL, "mob with no one to see keeps patrolling")
	await teardown(w)


# --- notice -------------------------------------------------------------------

func test_no_notice_through_a_wall() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	add_solid(w, Rect2(81 * TILE, GROUND * TILE - 200, 8, 200))
	var m := spawn_mob(w, feet_on(86, GROUND), p)
	m.patrol_speed = 0.0
	check(m.global_position.distance_to(p.global_position) < m.notice_range, "fixture: the player is within notice range")
	await frames(60)
	check(m.state == Mob.State.PATROL, "mob does not notice the player through a wall (state %s)" % Mob.State.keys()[m.state])
	check(p.hp == p.max_hp, "unseen player is not shot")
	await teardown(w)


func test_notices_in_the_open_after_the_reaction_delay() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	var m := spawn_mob(w, feet_on(86, GROUND), p)
	m.patrol_speed = 0.0
	await frames(15) # 0.25 s: seen, but inside the 0.4 s reaction delay
	check(m.state == Mob.State.ALERT, "mob in the open is alerted but not yet fighting at 0.25 s (state %s)" % Mob.State.keys()[m.state])
	await frames(21) # 0.6 s
	check(m.state == Mob.State.FIGHT, "mob fights once the reaction delay has passed (state %s)" % Mob.State.keys()[m.state])
	check(m.facing < 0.0, "fighting mob faces the player")
	await teardown(w)


func test_a_hit_triggers_aggro_at_once() -> void:
	var w := make_world(feet_on(20, GROUND)) # far out of range
	var p: Player = w.player
	var m := spawn_mob(w, feet_on(86, GROUND), p)
	m.patrol_speed = 0.0
	m.facing = 1.0
	await frames(5)
	check(m.state == Mob.State.PATROL, "fixture: the mob has not noticed the distant player")
	m.take_damage(5.0, Vector2.RIGHT, m.global_position + Vector2(-6, -15)) # shot from the west
	check(m.state == Mob.State.FIGHT, "a hit makes the mob fight at once, with no reaction delay")
	check(m.facing < 0.0, "a hit turns the mob toward the shot")
	await teardown(w)


# --- fight --------------------------------------------------------------------

func test_shoots_the_player_in_bursts() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	var sink: Array = []
	Sfx.sink = sink
	var m := spawn_mob(w, feet_on(86, GROUND), p)
	m.patrol_speed = 0.0
	await frames(90) # 1.5 s: delay, one burst, inside the 1.2 s cooldown
	check(shots(sink).size() == 3, "mob fires one burst of 3 (got %d shots)" % shots(sink).size())
	var lost := p.max_hp - p.hp
	check(lost > 0.0, "mob bullets damage the player")
	check(is_equal_approx(fmod(lost, 8.0), 0.0), "each mob bullet deals 8 damage (player lost %.1f)" % lost)
	var s: Array = shots(sink)
	check(not s.is_empty() and s[0].positional, "mob gunshot is a positional world sound")
	await frames(60) # 2.5 s: the cooldown has passed, second burst fired
	check(shots(sink).size() == 6, "mob fires a second burst of 3 after the cooldown (got %d shots)" % shots(sink).size())
	await teardown(w)


## Player on a thin ledge 160 px up; a solid slab hangs 40 px above the ground east
## of the mob. Under the slab the mob is out of the player's sight.
func test_retreats_to_cover_under_30_percent_hp() -> void:
	var player_at := Vector2(1250, 896)
	var w := make_world(player_at)
	var p: Player = w.player
	add_solid(w, Rect2(1230, 896, 32, 4)) # the player's ledge
	add_solid(w, Rect2(1440, 980, 260, 36)) # the overhang
	var m := spawn_mob(w, Vector2(1400, GROUND * TILE), p)
	m.patrol_speed = 0.0
	await frames(3)
	check(not sight_blocked(w, m.eye_global(), p.global_position + p.shoulder_local()), "fixture: mob starts in the player's sight")
	m.take_damage(45.0, Vector2.RIGHT, m.global_position) # 60 -> 15 HP (25%)
	check(m.state == Mob.State.RETREAT, "mob below 30%% HP retreats (state %s)" % Mob.State.keys()[m.state])
	await frames(120) # 2 s
	check(m.global_position.x > 1400.0, "retreating mob moves away from the player")
	check(sight_blocked(w, m.eye_global(), p.global_position + p.shoulder_local()), "retreating mob reaches cover that blocks line of sight (x %.0f)" % m.global_position.x)
	check(m.state == Mob.State.RETREAT, "mob is still retreating at 2 s")
	await frames(90) # 3.5 s
	check(m.state != Mob.State.RETREAT, "retreat ends after 3 s (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_dies_at_zero_hp_and_leaves_a_body() -> void:
	var w := make_world(feet_on(20, GROUND))
	var sink: Array = []
	Sfx.sink = sink
	var m := spawn_mob(w, feet_on(86, GROUND), w.player)
	m.patrol_speed = 0.0
	await frames(3)
	var deaths: Array = []
	m.died.connect(func(at: Vector2) -> void: deaths.append(at))
	m.take_damage(30.0, Vector2.LEFT, m.global_position)
	check(deaths.is_empty() and m.state != Mob.State.DEAD, "mob at 30 HP is alive")
	m.take_damage(30.0, Vector2.LEFT, m.global_position)
	check(m.state == Mob.State.DEAD, "mob at 0 HP is dead")
	check(deaths.size() == 1 and deaths[0].distance_to(feet_on(86, GROUND)) < 2.0, "died is emitted once with where the mob fell")
	check(sink.any(func(e: Dictionary) -> bool: return e.name == &"dummy_death" and e.positional), "the death sound plays as a world sound")
	m.take_damage(10.0, Vector2.LEFT, m.global_position)
	check(deaths.size() == 1, "a dead mob does not die again")
	await frames(30)
	check(is_instance_valid(m) and not m.is_queued_for_deletion() and m.is_inside_tree(), "the body remains as a marker")
	await teardown(w)


func test_bullets_do_not_hurt_other_mobs() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	var shooter := spawn_mob(w, feet_on(86, GROUND), p)
	var bystander := spawn_mob(w, feet_on(81, GROUND), null) # in the line of fire, never notices anyone
	shooter.patrol_speed = 0.0
	bystander.patrol_speed = 0.0
	await frames(90)
	check(p.hp < p.max_hp, "shots fired past the bystander reach the player")
	check(bystander.hp == bystander.max_hp, "mob bullets pass through another mob without hurting it")
	check(shooter.hp == shooter.max_hp, "the shooter is unhurt")
	await teardown(w)


# --- level ----------------------------------------------------------------------

func test_main_spawns_mobs_across_the_storeys() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(30)
	var mobs: Array[Mob] = []
	for c in main.get_children():
		if c is Mob and not c is Crawler and not c is Captain and not c is Scavenger and not c is Stalker and not c is Spitter and not c is Brute and not c is VentMoth: # crawlers (#43), the captain (#34), scavengers (#106), the stalker (#141), spitters (#187), brutes (#189) and vent moths (#190) have their own spawn tests
			mobs.append(c)
	check(mobs.size() >= 4 and mobs.size() <= 6, "main spawns 4 to 6 mobs (got %d)" % mobs.size())
	var storeys := {}
	var grounded := true
	for m in mobs:
		grounded = grounded and m.is_on_floor() and m.state != Mob.State.DEAD
		storeys[int(m.global_position.y - 1) / (RoomChunk.H * TILE)] = true # main builds the assembled map (#35)
		check(m.target == main.get_node("Player"), "spawned mob hunts the player")
	check(grounded, "every spawned mob stands on a floor")
	check(storeys.size() == Level.H / RoomChunk.H, "mobs are spread over all %d floors (got %d)" % [Level.H / RoomChunk.H, storeys.size()])
	main.queue_free()
	await frames(2)
