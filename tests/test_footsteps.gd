extends SceneTree
## Headless footstep-noise tests (#131) against a real fixed Level, a real Player and real mobs.
## Run: godot --headless --path . -s tests/test_footsteps.gd. Exits 1 on any failed check.
## Every mob hears a grounded, moving player through Mob.hear: running 140 px, crouch-walking 40 px; legs `quiet`
## halves the crouch radius and boots `silent` mutes footsteps (gunfire still carries). Sight is off (notice_range 0)
## so only hearing can alert a mob; the player's physics is off after it settles so the test owns its velocity.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row (feet y = 1056)

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_gunner_hears_running_but_crouch_walking_only_up_close()
	await test_every_mob_hears_footsteps()
	await test_standing_still_and_airborne_make_no_noise()
	await test_quiet_legs_halve_the_crouch_radius()
	await test_silent_boots_mute_footsteps_but_not_gunfire()
	test_perks_roll()
	print("footstep tests: %d checks, %d failed" % [_checks, _failures])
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


## Real fixed Level + a real Player settled on the floor at `player_at`, then frozen so the test owns velocity.
func make_world(player_at: Vector2) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = player_at
	await frames(4)
	player.set_physics_process(false)
	return {"root": root_node, "level": level, "player": player}


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


func walk(p: Player, crouch: bool) -> void:
	p._set_crouch(crouch)
	p.velocity = Vector2(60.0, 0.0)


func wear(p: Player, id: StringName, perk: StringName) -> void:
	if p.armor == null:
		p.armor = ArmorSet.new()
	var s := ItemStack.new(ItemRegistry.get_def(id))
	s.perk = perk
	p.armor.wear(s)


## A stationary, blind mob of `scene` on patrol `dx` px from the player, one step apart on the same floor.
func spawn(w: Dictionary, scene: PackedScene, dx: float) -> Mob:
	var m: Mob = scene.instantiate()
	w.root.add_child(m)
	m.global_position = (w.player as Player).global_position + Vector2(dx, 0)
	m.patrol_speed = 0.0
	m.notice_range = 0.0
	m.target = w.player
	return m


## True if a fresh `scene` mob `dx` px away goes ALERT within a few frames.
func alerts(w: Dictionary, scene: PackedScene, dx: float) -> bool:
	var m := spawn(w, scene, dx)
	await frames(3)
	var got := m.state == Mob.State.ALERT
	m.queue_free()
	await frames(1)
	return got


func test_gunner_hears_running_but_crouch_walking_only_up_close() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	walk(p, false)
	check(p.footstep_radius() == Player.FOOTSTEP_RADIUS, "running: footstep radius %s" % p.footstep_radius())
	check(await alerts(w, MOB_SCENE, 100.0), "a gunner on patrol 100 px from a running player alerts")
	walk(p, true)
	check(p.footstep_radius() == Player.FOOTSTEP_CROUCH_RADIUS, "crouch-walking: footstep radius %s" % p.footstep_radius())
	check(not await alerts(w, MOB_SCENE, 100.0), "100 px from a crouch-walking player it does not alert")
	check(await alerts(w, MOB_SCENE, 30.0), "30 px from a crouch-walking player it alerts")
	check(not await alerts(w, MOB_SCENE, 200.0), "200 px from a running player it is out of earshot")
	await teardown(w)


func test_every_mob_hears_footsteps() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	walk(p, false)
	check(await alerts(w, SCAV_SCENE, 100.0), "a scavenger hears a running player at 100 px (unchanged)")
	check(not await alerts(w, SCAV_SCENE, 170.0), "a scavenger at 170 px does not")
	check(await alerts(w, CRAWLER_SCENE, 100.0), "a crawler hears a running player at 100 px")
	walk(p, true)
	check(not await alerts(w, CRAWLER_SCENE, 100.0), "a crawler does not hear a crouch-walker at 100 px")
	await teardown(w)


func test_standing_still_and_airborne_make_no_noise() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	p.velocity = Vector2.ZERO
	check(p.footstep_radius() == 0.0, "standing still: radius 0")
	check(not await alerts(w, MOB_SCENE, 30.0), "a mob next to a player standing still does not alert")
	walk(p, false)
	check(p.is_on_floor() and p.footstep_radius() > 0.0, "fixture: grounded and moving, so it makes noise")
	p.global_position.y -= 100.0
	p.velocity = Vector2.ZERO
	p.set_physics_process(true)
	await frames(1) # leaves the floor
	p.set_physics_process(false)
	p.velocity.x = 60.0
	check(not p.is_on_floor() and p.footstep_radius() == 0.0, "airborne: radius 0")
	await teardown(w)


func test_quiet_legs_halve_the_crouch_radius() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	wear(p, &"pants", &"quiet")
	walk(p, true)
	check(is_equal_approx(p.footstep_radius(), Player.FOOTSTEP_CROUCH_RADIUS / 2.0), "quiet legs: crouch radius %s" % p.footstep_radius())
	check(not await alerts(w, MOB_SCENE, 30.0), "with quiet legs the 30 px crouch case no longer alerts")
	check(await alerts(w, MOB_SCENE, 15.0), "with quiet legs a mob at 15 px still hears it")
	walk(p, false)
	check(p.footstep_radius() == Player.FOOTSTEP_RADIUS, "quiet legs do not change the running radius")
	await teardown(w)


func test_silent_boots_mute_footsteps_but_not_gunfire() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	wear(p, &"runners", &"silent")
	walk(p, false)
	check(p.footstep_radius() == 0.0, "silent boots: radius 0")
	check(not await alerts(w, MOB_SCENE, 100.0), "with silent boots the 100 px running case no longer alerts")
	var s := spawn(w, SCAV_SCENE, 100.0)
	await frames(3)
	check(s.state == Mob.State.PATROL, "fixture: the scavenger has not heard the silent steps")
	p.shot_fired.emit(Vector2.RIGHT)
	check(s.state == Mob.State.ALERT, "a gunshot still alerts it")
	await teardown(w)


func test_perks_roll() -> void:
	check(ArmorSet.PERKS[&"legs"].has(&"quiet") and ArmorSet.PERKS[&"boots"].has(&"silent"), "quiet and silent are in the roll lists")
