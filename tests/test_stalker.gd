extends SceneTree
## Headless Stalker tests (#141) against real Levels and a real Player. Run: godot --headless --path . -s tests/test_stalker.gd
## The stalker is a rare, unkillable Mob that hunts by sound only: spawn rate and placement, no lasting damage,
## moving to a heard noise (then searching and drifting away), one heavy hit then a retreat, and the dread cues.
## Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const STALKER_SCENE := preload("res://scenes/stalker.tscn")
const TILE := 16
const GROUND := 66 # fixed layout: ground storey floor row
const MIDDLE := 44 # fixed layout: middle storey floor row

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_spawn_rate_is_about_one_raid_in_eight()
	await test_spawn_placement_on_assembled_maps()
	await test_roam_spots_include_spitter_and_brute_spawns()
	await test_debug_flag_forces_it_only_in_debug()
	await test_main_spawns_at_most_one_forced_stalker()
	await test_damage_only_staggers_it()
	await test_moves_toward_a_heard_noise_then_searches_and_drifts_away()
	await test_hears_doors_and_gunfire_but_never_sees()
	await test_one_heavy_hit_then_retreats_out_of_sight_for_a_cooldown()
	test_dread_volume_rises_with_proximity()
	await test_lights_near_it_flicker()
	test_breath_sound_is_registered()
	print("stalker tests: %d checks, %d failed" % [_checks, _failures])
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


## Real fixed Level (+ a real Player when player_at is a Vector2) under a fresh root.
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


func spawn_stalker(w: Dictionary, feet: Vector2, target: Player) -> Stalker:
	var s: Stalker = STALKER_SCENE.instantiate()
	w.root.add_child(s)
	s.global_position = feet
	s.target = target
	return s


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


## Steps physics frames until cond() holds or max_frames pass; returns whether it held.
func until(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await physics_frame
	return cond.call()


# --- spawn ----------------------------------------------------------------------

func test_spawn_rate_is_about_one_raid_in_eight() -> void:
	var n := 4000
	var hits := 0
	for s in n:
		if Stalker.rolls(s):
			hits += 1
	var rate := float(hits) / n
	check(rate > 0.10 and rate < 0.15, "a stalker rolls in about 1 raid in 8 (%.3f over %d seeds)" % [rate, n])
	check(Stalker.rolls(77) == Stalker.rolls(77), "the roll is seeded: the same layout seed gives the same answer")


func test_spawn_placement_on_assembled_maps() -> void:
	var placed := 0
	var ok_room := true
	var ok_spot := true
	var ok_lair := true
	var ok_roll := true
	var ok_seeded := true
	for seed in [3, 11, 42, 97, 1234, 5150, 8080, 31337]:
		var lv := Level.new()
		lv.layout_seed = seed
		root.add_child(lv)
		var at: Variant = Stalker.spawn_for(lv, true)
		var unforced: Variant = Stalker.spawn_for(lv, false)
		var start := Stalker.start_room(lv)
		if at != null:
			placed += 1
			var p: Vector2 = at
			ok_room = ok_room and not start.has_point(p - Vector2(0, 1))
			ok_spot = ok_spot and Stalker.roam_spots(lv).has(p)
			ok_lair = ok_lair and not lv.lair_rect.has_point(p - Vector2(0, 1)) and not lv.vault_rect.has_point(p - Vector2(0, 1))
			ok_seeded = ok_seeded and Stalker.spawn_for(lv, true) == at
		ok_roll = ok_roll and ((unforced != null) == Stalker.rolls(seed)) and (unforced == null or unforced == at)
		check(start.has_point(lv.player_spawn - Vector2(0, 1)), "seed %d: the start room holds the player's spawn" % seed)
		lv.queue_free()
		await process_frame
	check(placed == 8, "forced, every assembled map places a stalker (%d of 8)" % placed)
	check(ok_room, "the stalker never spawns in the player's start room")
	check(ok_spot, "the stalker spawns on a mob floor spot")
	check(ok_lair, "the stalker never spawns in the boss lair or the vault")
	check(ok_roll, "unforced, a map has a stalker exactly when its seed rolls one")
	check(ok_seeded, "the spot is seeded from the layout seed")


## #224: spitter and brute spawns are roam spots too, except inside the lair or the vault.
func test_roam_spots_include_spitter_and_brute_spawns() -> void:
	var lv := Level.new()
	lv.layout_seed = 42
	root.add_child(lv)
	check(lv.has_lair() and lv.has_vault(), "seed 42 assembles a map with a boss lair and a vault")
	var outside := lv.mob_spawns[0] # a mob spot, so already outside both rooms
	var outside_c := outside - Vector2(0, 1)
	check(not lv.lair_rect.has_point(outside_c) and not lv.vault_rect.has_point(outside_c), "the reference mob spot is outside the lair and the vault")
	var spitter_out := outside + Vector2(TILE, 0)
	var brute_out := outside + Vector2(-TILE, 0)
	var spitter_lair := lv.lair_rect.get_center() + Vector2(0, 1)
	var brute_vault := lv.vault_rect.get_center() + Vector2(0, 1)
	lv.spitter_spawns.append(spitter_out)
	lv.spitter_spawns.append(spitter_lair)
	lv.brute_spawns.append(brute_out)
	lv.brute_spawns.append(brute_vault)
	var swarm_out := outside + Vector2(2 * TILE, 0)
	var swarm_lair := lv.lair_rect.get_center() + Vector2(0, 1)
	lv.swarm_spawns.append(swarm_out)
	lv.swarm_spawns.append(swarm_lair)
	var spots := Stalker.roam_spots(lv)
	check(spots.has(spitter_out), "a spitter spawn outside the lair and vault is a roam spot")
	check(spots.has(brute_out), "a brute spawn outside the lair and vault is a roam spot")
	check(not spots.has(spitter_lair), "a spitter spawn inside the boss lair is not a roam spot")
	check(not spots.has(brute_vault), "a brute spawn inside the vault is not a roam spot")
	check(spots.has(outside), "a mob spawn is still a roam spot")
	check(spots.has(swarm_out), "a swarm spawn outside the lair and vault is a roam spot")
	check(not spots.has(swarm_lair), "a swarm spawn inside the boss lair is not a roam spot")
	check(lv.all_mob_spawns().size() == lv.mob_spawns.size() + lv.crawler_spawns.size() + lv.scav_spawns.size() + lv.spitter_spawns.size() + lv.brute_spawns.size() + lv.swarm_spawns.size(), "Level.all_mob_spawns lists every kind, swarms included")
	lv.queue_free()
	await process_frame


func test_debug_flag_forces_it_only_in_debug() -> void:
	var dbg := root.get_node("/root/Debug")
	dbg.enabled = true
	dbg.force_stalker = true
	check(Stalker.forced(), "Debug.force_stalker forces a stalker in a debug build")
	dbg.enabled = false
	check(not Stalker.forced(), "the flag is ignored when debug is off (release builds)")
	dbg.force_stalker = false
	dbg.enabled = OS.is_debug_build()
	check(not Stalker.forced(), "no stalker is forced by default")


func test_main_spawns_at_most_one_forced_stalker() -> void:
	var dbg := root.get_node("/root/Debug")
	dbg.enabled = true
	dbg.force_stalker = true
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(20)
	var stalkers: Array[Stalker] = []
	for n in main.get_children():
		if n is Stalker:
			stalkers.append(n)
	check(stalkers.size() == 1, "a forced raid has exactly one stalker (got %d)" % stalkers.size())
	if stalkers.size() == 1:
		var s := stalkers[0]
		var lv: Level = main.get_node("Level")
		check(not Stalker.start_room(lv).has_point(s.global_position - Vector2(0, 1)),
			"main's stalker starts outside the start room (%s)" % s.global_position)
		check(s.target == main.get_node("Player"), "the stalker hunts the player")
		check(not s.spots.is_empty(), "the stalker knows the map's floor spots to vent to")
		check(main.get_node_or_null("StalkerDread") != null, "main adds the dread cues for its stalker")
	dbg.force_stalker = false
	dbg.enabled = OS.is_debug_build()
	main.queue_free()
	await frames(2)


# --- unkillable -----------------------------------------------------------------

func test_damage_only_staggers_it() -> void:
	var w := make_world(null)
	var s := spawn_stalker(w, feet_on(30, GROUND), null)
	var died := [false]
	s.died.connect(func(_at: Vector2) -> void: died[0] = true)
	await frames(10)
	var hp0 := s.hp
	s.take_damage(500.0, Vector2(1, 0), s.centre_global())
	check(s.hp == hp0, "a 500-damage hit leaves its HP unchanged (%.1f)" % s.hp)
	check(s.is_staggered(), "a hit staggers it")
	check(s.velocity.x > 0.0, "a hit from the left knocks it right (vx %.1f)" % s.velocity.x)
	var x0 := s.global_position.x
	await frames(6)
	check(s.global_position.x > x0 + 2.0, "the knockback moves it (%.1f px)" % (s.global_position.x - x0))
	for i in 20:
		s.take_damage(100.0, Vector2(-1, 0), s.centre_global())
	Grenade.explode(w.root, s.centre_global())
	check(s.mode == Stalker.Mode.HUNT, "the grenade's blast is a noise it hunts")
	await frames(30)
	check(s.state != Mob.State.DEAD and not died[0], "bullets and a point-blank grenade never kill it")
	check(s.hp == hp0 and s.collision_layer == Layers.ENEMY, "no lasting damage: full HP and still hittable")
	check(not s.is_staggered(), "the stagger is brief (over within half a second)")
	await teardown(w)


# --- hunting by sound -----------------------------------------------------------

func test_moves_toward_a_heard_noise_then_searches_and_drifts_away() -> void:
	var w := make_world(null)
	var s := spawn_stalker(w, feet_on(20, GROUND), null)
	s.spots = [feet_on(140, MIDDLE)]
	s.search_time = 1.0
	s.drift_time = 1.0
	await frames(10)
	check(s.mode == Stalker.Mode.PROWL, "with nothing heard it prowls")
	var x0 := s.global_position.x
	var noise := feet_on(40, GROUND)
	s.hear(noise)
	check(s.mode == Stalker.Mode.HUNT and s.goal == noise, "a heard noise makes it hunt toward that spot")
	await frames(60)
	check(s.global_position.x > x0 + 40.0, "it walks toward the noise (moved %.0f px)" % (s.global_position.x - x0))
	var searched := await until(func() -> bool: return s.mode == Stalker.Mode.SEARCH, 600)
	check(searched, "at the heard spot it searches")
	check(absf(s.global_position.x - noise.x) < 24.0, "it searches where the noise was (%.0f px off)" % absf(s.global_position.x - noise.x))
	var drifting := await until(func() -> bool: return s.mode == Stalker.Mode.PROWL, 120)
	check(drifting, "after searching a few seconds it gives up")
	var vented := await until(func() -> bool: return s.is_venting(), 120)
	check(vented, "then it drifts off and slips into the vents")
	var out := await until(func() -> bool: return not s.is_venting(), 200)
	check(out and s.global_position.distance_to(feet_on(140, MIDDLE)) < 24.0,
		"and comes out in another room (%s)" % s.global_position)
	await teardown(w)


func test_hears_doors_and_gunfire_but_never_sees() -> void:
	var w := make_world(feet_on(26, GROUND))
	var p: Player = w.player
	var s := spawn_stalker(w, feet_on(20, GROUND), p)
	s.facing = -1.0
	await frames(90) # 1.5 s: the player stands in plain view, 96 px away, silent
	check(s.mode == Stalker.Mode.PROWL, "a silent player in plain view is not noticed (sound only)")
	p.shot_fired.emit(Vector2.RIGHT)
	check(s.mode == Stalker.Mode.HUNT and s.goal == p.global_position, "a gunshot makes it hunt the shooter's spot")
	await teardown(w)
	var w2 := make_world(null)
	var s2 := spawn_stalker(w2, feet_on(20, GROUND), null)
	var door := Door.new()
	w2.root.add_child(door)
	door.global_position = feet_on(26, GROUND)
	await frames(10)
	door.toggle()
	check(s2.mode == Stalker.Mode.HUNT and s2.goal == door.centre_global(), "a door opening nearby is a noise it hunts")
	await teardown(w2)


# --- ambush ---------------------------------------------------------------------

func test_one_heavy_hit_then_retreats_out_of_sight_for_a_cooldown() -> void:
	check(Stalker.heavy_hit(100.0) >= 50.0 and Stalker.heavy_hit(100.0) < 100.0,
		"the hit is heavy but never a one-shot from full HP (%.0f of 100)" % Stalker.heavy_hit(100.0))
	var w := make_world(feet_on(30, GROUND))
	var p: Player = w.player
	var s := spawn_stalker(w, feet_on(24, GROUND), p)
	s.spots = [feet_on(140, MIDDLE)]
	await frames(10)
	s.hear(p.global_position)
	var hit := await until(func() -> bool: return p.hp < p.max_hp, 300)
	check(hit, "on reaching the player it strikes")
	check(is_equal_approx(p.hp, p.max_hp * 0.4), "one heavy hit: 60%% of max HP (hp %.0f)" % p.hp)
	check(p.hp > 0.0, "the player survives a hit from full HP")
	check(s.mode == Stalker.Mode.RETREAT and s.cooldown_left > 0.0, "after the hit it retreats on a cooldown")
	var d0 := absf(s.global_position.x - p.global_position.x)
	await frames(40)
	check(absf(s.global_position.x - p.global_position.x) > d0 + 20.0, "it backs away from the player")
	var gone := await until(func() -> bool: return s.is_venting(), 360)
	check(gone, "it leaves out of sight (into the vents)")
	var hp_after := p.hp
	s.hear(p.global_position)
	check(s.mode == Stalker.Mode.VENT, "during the cooldown it ignores noises")
	await until(func() -> bool: return not s.is_venting(), 200)
	s.hear(p.global_position)
	check(s.mode != Stalker.Mode.HUNT, "still cooling down after it comes out: it does not hunt")
	check(p.hp == hp_after, "no second hit during the cooldown")
	s.cooldown_left = 0.0
	s.hear(p.global_position)
	check(s.mode == Stalker.Mode.HUNT, "once the cooldown is over it hunts again")
	await teardown(w)


# --- dread cues -----------------------------------------------------------------

func test_dread_volume_rises_with_proximity() -> void:
	var far := StalkerDread.dread_db(StalkerDread.RANGE + 10.0)
	check(far == StalkerDread.SILENT_DB, "out of range the drone is silent")
	var prev := StalkerDread.SILENT_DB
	var rising := true
	for d in [500.0, 400.0, 300.0, 200.0, 100.0, 0.0]:
		var db := StalkerDread.dread_db(d)
		rising = rising and db > prev
		prev = db
	check(rising, "the drone grows louder as the stalker gets nearer")
	check(StalkerDread.dread_db(0.0) <= 0.0, "it tops out at no more than 0 dB")


func test_lights_near_it_flicker() -> void:
	var w := make_world(null)
	var s := spawn_stalker(w, feet_on(30, GROUND), null)
	var listener := Node2D.new()
	w.root.add_child(listener)
	listener.global_position = feet_on(50, GROUND)
	var near := PointLight2D.new()
	var far := PointLight2D.new()
	near.color = Color(1, 0.2, 0.2)
	far.color = Color(1, 0.2, 0.2)
	w.root.add_child(near)
	w.root.add_child(far)
	near.global_position = s.centre_global() + Vector2(40, -20)
	far.global_position = s.centre_global() + Vector2(900, 0)
	var dread := StalkerDread.new()
	dread.setup(s, listener, [near, far])
	w.root.add_child(dread)
	await frames(2)
	var dips := 0
	var far_changed := false
	for i in 60:
		dread.tick(1.0 / StalkerDread.FLICKER_RATE)
		if near.color.r < 0.99:
			dips += 1
		far_changed = far_changed or far.color != Color(1, 0.2, 0.2)
	check(dips >= 10, "a light beside the stalker flickers (%d dips in 60 steps)" % dips)
	check(not far_changed, "a light far from it is left alone")
	var db_far := dread.current_db
	listener.global_position = feet_on(34, GROUND)
	dread.tick(0.01)
	check(dread.current_db > db_far, "the drone is louder when the player is closer (%.1f > %.1f dB)" % [dread.current_db, db_far])
	await teardown(w)


func test_breath_sound_is_registered() -> void:
	check(Sfx.SOUNDS.has(StalkerDread.SOUND) and Sfx.stream(StalkerDread.SOUND) != null,
		"the stalker's breath loop is a generated sound with a stream")
