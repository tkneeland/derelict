extends SceneTree
## Headless vent moth tests (#190) against a real Level, a real Player and the real physics loop. Run:
## godot --headless --path . -s tests/test_vent_moth.gd
## The moth hangs on the ceiling of a big room, wakes on a sound or on noticing you (a lit flashlight in view from
## twice as far), swoops in a deterministic arc, bites once, climbs back and rests. Arena = a flat floor slab and a
## ceiling slab placed outside the fixed map so the geometry is exact. Simulated physics frames only, no wall-clock.
## Exits 1 on any failure.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOTH_SCENE := preload("res://scenes/vent_moth.tscn")
const SLAB_TOP := 2000.0 # the floor: the player's feet
const CEIL_Y := 1880.0 # the ceiling's underside (a 16 px slab above it)
const X0 := 3600.0 # the player's x
const PERCH_Y := CEIL_Y + 5.0 # a hanging moth's centre
var PISTOL: GunDef = GunRegistry.all()[0]

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_stats_and_scene()
	await test_perched_with_no_stimulus()
	await test_gunshot_wakes()
	await test_flashlight_attracts()
	await test_swoop_follows_arc()
	await test_swoop_is_deterministic()
	await test_wall_cancels_swoop()
	await test_climb_falls_back_to_nearest_ceiling()
	await test_bite_once_then_climb_and_rest()
	await test_dies_in_two_pistol_hits()
	await test_swooping_moth_is_hit_less_often()
	await test_telegraph_swoop_starts_at_perch_and_locks_aim()
	await test_sound_wake_aims_at_the_sound_when_player_unseen()
	await test_stuck_climb_settles_on_a_ceiling()
	await test_corpse_falls_to_the_floor()
	test_marker_rules()
	test_moths_only_in_big_rooms_and_by_seed()
	test_earlier_picks_unchanged()
	test_guided_raid_has_no_moths()
	await test_level_and_main_spawn_moths()
	print("vent moth tests: %d checks, %d failed" % [_checks, _failures])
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


func make_world(with_player := true) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var player: Player = null
	if with_player:
		player = PLAYER_SCENE.instantiate()
		player.name = "Player"
		player.level_path = NodePath("../Level")
		root_node.add_child(player)
	root.add_child(root_node)
	var w := {"root": root_node, "level": level, "player": player}
	add_solid(w, Rect2(3000, SLAB_TOP, 1200, 16)) # floor
	add_solid(w, Rect2(3000, CEIL_Y - 16, 1200, 16)) # ceiling
	if player != null:
		player.global_position = Vector2(X0, SLAB_TOP)
		player.flashlight_on = false
		player.set_physics_process(false) # the test owns aim_angle (the mouse drives it otherwise)
	return w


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


## A moth hanging on the ceiling `dx` px left of the player (negative = right).
func spawn_moth(w: Dictionary, dx: float) -> VentMoth:
	var m: VentMoth = MOTH_SCENE.instantiate()
	w.root.add_child(m)
	m.global_position = Vector2(X0 - dx, PERCH_Y)
	m.target = w.player
	return m


# --- stats ---------------------------------------------------------------------

func test_stats_and_scene() -> void:
	var w := make_world()
	var m := spawn_moth(w, 300.0)
	await frames(2)
	check(is_equal_approx(m.max_hp, 20.0) and is_equal_approx(m.hp, 20.0), "a moth has 20 HP")
	check(is_equal_approx(m.bite_damage, 10.0), "its bite is 10 damage")
	check(m.collision_mask == Layers.WORLD and m.collision_layer == Layers.ENEMY, "it collides with solid tiles only (not one-way platforms) and bullets hit it on the enemy layer")
	check(m is Mob and m.phase == VentMoth.Phase.PERCH and m.state == Mob.State.PATROL, "it is a Mob, perched, idle")
	check(m.is_in_group(&"damageable"), "it is damageable (grenades, bullets and melee find it)")
	await teardown(w)


# --- AC1: wake rules -------------------------------------------------------------

func test_perched_with_no_stimulus() -> void:
	var w := make_world()
	var m := spawn_moth(w, 300.0)
	var start := m.global_position
	await frames(120)
	check(m.phase == VentMoth.Phase.PERCH, "with no stimulus it stays perched for 2 s")
	check(m.global_position.distance_to(start) < 2.0, "and hangs nearly still (moved %.2f px)" % m.global_position.distance_to(start))
	await teardown(w)


func test_gunshot_wakes() -> void:
	var w := make_world()
	var m := spawn_moth(w, 300.0) # inside GUNFIRE_RANGE (400)
	await frames(10)
	w.player.shot_fired.emit(Vector2.RIGHT)
	check(m.phase == VentMoth.Phase.TELEGRAPH, "a gunshot 300 px away wakes it (phase %d)" % m.phase)
	await teardown(w)
	w = make_world()
	m = spawn_moth(w, VentMoth.GUNFIRE_RANGE + 60.0)
	await frames(10)
	w.player.shot_fired.emit(Vector2.RIGHT)
	check(m.phase == VentMoth.Phase.PERCH, "a gunshot beyond its hearing range does not")
	m.hear(Vector2(X0, SLAB_TOP)) # a grenade or a door within their own radius
	check(m.phase == VentMoth.Phase.TELEGRAPH, "Mob.hear (grenade, door, melee) wakes it")
	await teardown(w)


func test_flashlight_attracts() -> void:
	# The moth hangs up and to the left; ~206 px from the player's shoulder: beyond its 140 px notice range and the
	# 0.6x dark range (84), inside the 2x beam range (280).
	var w := make_world()
	var m := spawn_moth(w, 190.0)
	var p: Player = w.player
	var from := p.global_position + p.shoulder_local()
	var d := m.eye_global().distance_to(from)
	check(d > m.notice_range and d < m.notice_range * Mob.BEAM_NOTICE_MULT, "setup: the moth is %.0f px away, between its base and beam notice ranges" % d)
	p.aim_angle = (m.eye_global() - from).angle()
	p.flashlight_on = true
	await frames(10)
	check(m.phase != VentMoth.Phase.PERCH, "a lit flashlight pointed at it wakes it at %.0f px" % d)
	await teardown(w)

	w = make_world()
	m = spawn_moth(w, 190.0)
	p = w.player
	from = p.global_position + p.shoulder_local()
	p.aim_angle = (m.eye_global() - from).angle()
	p.flashlight_on = false
	await frames(60)
	check(m.phase == VentMoth.Phase.PERCH, "the same distance with the light off does not wake it")
	await teardown(w)

	w = make_world()
	m = spawn_moth(w, 190.0)
	p = w.player
	from = p.global_position + p.shoulder_local()
	p.aim_angle = (m.eye_global() - from).angle() + PI # the beam points away from it
	p.flashlight_on = true
	await frames(60)
	check(m.phase == VentMoth.Phase.PERCH, "a lit flashlight pointed away from it does not wake it either")
	await teardown(w)


# --- AC2: the swoop arc ------------------------------------------------------------

## Runs the moth until the phase leaves SWOOP; returns the positions seen each frame (starting at the swoop's start).
func trace_swoop(m: VentMoth, max_frames := 300) -> Array[Vector2]:
	var out: Array[Vector2] = [m.global_position]
	for i in max_frames:
		await physics_frame
		out.append(m.global_position)
		if m.phase != VentMoth.Phase.SWOOP:
			break
	return out


func test_swoop_follows_arc() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	m.target = null # nothing to bite: the arc alone
	await frames(2)
	var perch := m.perch
	var aim := Vector2(X0, SLAB_TOP - 14.0) # the player's former position
	m.begin_swoop(aim)
	var path := await trace_swoop(m)
	check(path[0].distance_to(perch) < 2.0, "the swoop starts at the perch (%.1f px off)" % path[0].distance_to(perch))
	var closest := INF
	for p in path:
		closest = minf(closest, p.distance_to(aim))
	check(closest <= 4.0, "it reaches the player's former position (closest %.1f px)" % closest)
	var mid := path[path.size() / 2]
	var straight := perch.lerp(aim, 0.5)
	check(mid.y > straight.y + 5.0, "the arc dips below the straight line (mid %.0f vs line %.0f)" % [mid.y, straight.y])
	check(not m.swoop_cancelled, "nothing cancelled it")
	await frames(240) # climb back and rest
	check(m.phase == VentMoth.Phase.REST or m.phase == VentMoth.Phase.PERCH, "after the swoop it has climbed back and rests (phase %d)" % m.phase)
	check(m.global_position.distance_to(perch) < 2.0, "it hangs on its ceiling spot again (%.1f px off)" % m.global_position.distance_to(perch))
	check(not _ray_up_clear(m, 12.0), "and that spot is under a ceiling tile")
	await teardown(w)


func _ray_up_clear(m: VentMoth, reach: float) -> bool:
	var q := PhysicsRayQueryParameters2D.create(m.global_position, m.global_position + Vector2(0, -reach), Layers.WORLD, [m.get_rid()])
	return m.get_world_2d().direct_space_state.intersect_ray(q).is_empty()


func test_swoop_is_deterministic() -> void:
	var traces: Array = []
	for run in 2:
		var w := make_world()
		var m := spawn_moth(w, 250.0)
		m.target = null
		await frames(2)
		m.begin_swoop(Vector2(X0 + 40.0, SLAB_TOP - 14.0))
		traces.append(await trace_swoop(m))
		await teardown(w)
	var same: bool = traces[0].size() == traces[1].size()
	if same:
		for i in traces[0].size():
			same = same and traces[0][i].is_equal_approx(traces[1][i])
	check(same, "the same swoop twice gives the same path frame for frame (%d frames)" % traces[0].size())


func test_wall_cancels_swoop() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	m.target = null
	add_solid(w, Rect2(X0 - 120.0, CEIL_Y + 8.0, 16, 100)) # a wall hanging from the ceiling across the arc
	await frames(2)
	var aim := Vector2(X0, SLAB_TOP - 14.0)
	m.begin_swoop(aim)
	var path := await trace_swoop(m)
	var closest := INF
	for p in path:
		closest = minf(closest, p.distance_to(aim))
	check(m.swoop_cancelled, "a solid wall cancels the swoop")
	check(closest > 40.0, "so it never reaches the aim point (closest %.0f px)" % closest)
	check(m.phase == VentMoth.Phase.CLIMB, "and it climbs back (phase %d)" % m.phase)
	await frames(300)
	check(m.phase == VentMoth.Phase.REST or m.phase == VentMoth.Phase.PERCH, "it ends hanging again")
	check(not _ray_up_clear(m, 12.0), "under a ceiling")
	await teardown(w)


func test_climb_falls_back_to_nearest_ceiling() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	m.target = null
	add_solid(w, Rect2(X0 - 150.0, CEIL_Y, 16, 160)) # a full-height wall between where it is and its home
	await frames(2)
	m.global_position = Vector2(X0 - 60.0, SLAB_TOP - 60.0)
	m.begin_swoop(Vector2(X0 + 200.0, SLAB_TOP - 14.0)) # now mid-air, home behind the wall
	await frames(2)
	m._start_climb()
	check(m._climb_to.x > X0 - 140.0, "with a wall between it and home it picks a ceiling spot on its own side (x %.0f)" % m._climb_to.x)
	await frames(400)
	check(m.phase == VentMoth.Phase.REST or m.phase == VentMoth.Phase.PERCH, "and gets there")
	check(not _ray_up_clear(m, 12.0) and m.global_position.y < CEIL_Y + 12.0, "hanging under the ceiling (y %.0f)" % m.global_position.y)
	await teardown(w)


func test_bite_once_then_climb_and_rest() -> void:
	var w := make_world()
	var m := spawn_moth(w, 150.0)
	var p: Player = w.player
	m.wake()
	var hp0 := p.hp
	await frames(int(m.telegraph_time * 60.0) + 2)
	check(m.phase == VentMoth.Phase.SWOOP or m.phase == VentMoth.Phase.CLIMB, "after the telegraph it swoops (phase %d)" % m.phase)
	for i in 120:
		await physics_frame
		if m.phase == VentMoth.Phase.CLIMB:
			break
	check(is_equal_approx(hp0 - p.hp, 10.0), "it bites once for 10 (player lost %.1f)" % (hp0 - p.hp))
	check(m.phase == VentMoth.Phase.CLIMB, "and goes back up after the bite")
	for i in 300:
		await physics_frame
		if m.phase == VentMoth.Phase.REST:
			break
	check(m.phase == VentMoth.Phase.REST, "it rests before it can swoop again (phase %d)" % m.phase)
	check(is_equal_approx(hp0 - p.hp, 10.0), "no second bite while climbing")
	await frames(30)
	m.hear(p.global_position)
	check(m.phase == VentMoth.Phase.REST, "a sound does not wake a resting moth")
	await frames(int(m.rest_time * 60.0))
	check(m.phase != VentMoth.Phase.REST, "once the rest is over it can swoop again (phase %d)" % m.phase)
	await teardown(w)


# --- AC3: HP and the hit window --------------------------------------------------------

func fire_pistol_at(w: Dictionary, at: Vector2) -> void:
	var p: Player = w.player
	var origin := p.global_position + p.shoulder_local()
	var dir := (at - origin).normalized()
	var b := Projectile.new()
	b.setup(origin, origin + dir * 12.0, dir * PISTOL.bullet_speed, PISTOL.damage, [p.get_rid()])
	b.shooter = p
	w.root.add_child(b)


func test_dies_in_two_pistol_hits() -> void:
	var w := make_world()
	var m := spawn_moth(w, 150.0)
	await frames(2)
	m.target = null
	var pistol := PISTOL
	check(is_equal_approx(pistol.damage, 18.0), "setup: the pistol does 18")
	m.take_damage(pistol.damage, Vector2.RIGHT)
	check(m.state != Mob.State.DEAD and m.hp > 0.0, "one pistol hit does not kill it (HP %.0f)" % m.hp)
	m.take_damage(pistol.damage, Vector2.RIGHT)
	check(m.state == Mob.State.DEAD, "two pistol hits do")
	await teardown(w)
	# and through real bullets, a perched moth
	w = make_world()
	m = spawn_moth(w, 150.0)
	await frames(2)
	m.target = null
	m.targets.clear() # #263: a hit from a registered avatar engages it; with no candidates the moth has no one to swoop at
	fire_pistol_at(w, m.global_position)
	await frames(30)
	fire_pistol_at(w, m.global_position)
	await frames(30)
	check(m.state == Mob.State.DEAD, "two real bullets kill a moth that dozes between them")
	await teardown(w)


func burst_hits(swooping: bool) -> int:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	m.target = null
	m.max_hp = 10000.0
	await frames(2)
	m.hp = m.max_hp
	if swooping:
		m.begin_swoop(Vector2(X0 + 300.0, SLAB_TOP - 60.0)) # sweeps across the player's head, a crossing target
		for i in 200:
			await physics_frame
			if m.global_position.x >= X0 - 90.0:
				break
	else:
		m.wake() # perched and telegraphing: trembling in place, no swoop within the burst
	for i in 8: # a fixed aimed burst, no lead
		fire_pistol_at(w, m.global_position)
		await frames(2)
	await frames(30)
	var hits := int(round((m.max_hp - m.hp) / PISTOL.damage))
	await teardown(w)
	return hits


func test_swooping_moth_is_hit_less_often() -> void:
	var perched := await burst_hits(false)
	var swooping := await burst_hits(true)
	check(perched == 8, "a fixed aimed burst of 8 hits a perched moth every time (%d of 8)" % perched)
	check(swooping <= 1, "the same burst hits a swooping moth far less (%d of 8)" % swooping)


# --- AC4: the marker and the spawns --------------------------------------------------------

func test_marker_rules() -> void:
	var big: RoomChunk = null
	var small: RoomChunk = null
	for r in RoomLibrary.all():
		if r.is_big() and big == null:
			big = r
		if not r.is_big() and small == null and r.has_tag("normal"):
			small = r
	var all_ok := true
	for r in RoomLibrary.all():
		all_ok = all_ok and r.errors().is_empty()
	check(big != null and all_ok, "every shipped room (and so every v marker) validates")
	var count := 0
	for r in RoomLibrary.all():
		if not r.cells_of("v").is_empty():
			count += 1
			check(r.is_big(), "%s: a room with a v marker is a big room" % r.id)
	check(count >= 6, "most big rooms carry a moth perch (%d)" % count)
	var bad := _copy_with_row(small, 1, "v")
	check(not bad.errors().is_empty(), "a v in a normal 1x1 room is rejected (%s)" % [bad.errors()])
	var floating := _copy_with_row(big, 3, "v") # row 3 col 1: empty cell, no solid directly above it
	check(not floating.errors().is_empty(), "a v with no ceiling tile above it is rejected (%s)" % [floating.errors()])
	check(RoomChunk.MARKERS.contains("v") and not RoomChunk.STANDING_MARKERS.contains("v"), "v is a marker that needs no floor under it")


## A copy of `r` with its row `y` column 2 replaced by ch.
func _copy_with_row(r: RoomChunk, y: int, ch: String) -> RoomChunk:
	var c := RoomChunk.new()
	c.id = r.id
	c.name = r.name
	c.tags = r.tags
	c.theme = r.theme
	c.size = r.size
	for row in r.rows:
		c.rows.append(row.replace("v", "."))
	c.rows[y] = c.rows[y].substr(0, 2) + ch + c.rows[y].substr(3)
	return c


func cell_of(t: Vector2i) -> Vector2i:
	return Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H)


func test_moths_only_in_big_rooms_and_by_seed() -> void:
	var all_equal := true
	var distinct := {}
	var some := 0
	var none := 0
	var at_most := true
	var big_only := true
	var under_ceiling := true
	for seed in range(1, 41):
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, RoomLibrary.all())
		all_equal = all_equal and a.moths == b.moths
		distinct[str(a.moths)] = true
		at_most = at_most and a.moths.size() <= RoomLayout.MOTHS
		if a.moths.is_empty():
			none += 1
		else:
			some += 1
		for t in a.moths:
			var room: RoomChunk = a.rooms[cell_of(t)]
			big_only = big_only and room.is_big()
			under_ceiling = under_ceiling and a.tile(t.x, t.y) == "." and a.tile(t.x, t.y - 1) == "#"
	check(all_equal, "the same seed gives the same moth spawns (40 seeds)")
	check(distinct.size() >= 5, "different seeds give different moth spawns (%d distinct of 40)" % distinct.size())
	check(big_only, "every moth spawn is in a big room (40 seeds)")
	check(under_ceiling, "every moth spawn is an empty cell under a solid tile")
	check(at_most, "at most %d moths per map" % RoomLayout.MOTHS)
	check(some >= 10 and none >= 2, "moths are common but not certain: %d of 40 maps have some, %d have none" % [some, none])


func stripped_pool() -> Array[RoomChunk]:
	var out: Array[RoomChunk] = []
	for r in RoomLibrary.all():
		var c := RoomChunk.new()
		c.id = r.id
		c.name = r.name
		c.tags = r.tags
		c.theme = r.theme
		c.size = r.size
		for row in r.rows:
			c.rows.append(row.replace("v", "."))
		out.append(c)
	return out


func test_earlier_picks_unchanged() -> void:
	var pool := stripped_pool()
	var same := true
	for seed in [3, 11, 42, 77, 1234]:
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, pool)
		same = same and a.mobs == b.mobs and a.crawlers == b.crawlers and a.scavs == b.scavs and a.crates == b.crates and a.doors == b.doors
		same = same and a.spitters == b.spitters and a.brutes == b.brutes and a.swarms == b.swarms and a.swarm_sizes == b.swarm_sizes
		same = same and b.moths.is_empty()
	check(same, "every other pick is the same with or without moth markers")


func test_guided_raid_has_no_moths() -> void:
	var l := Level.fixed()
	l.moth_spawns = [Vector2(100, 100)]
	GuidedRaid.trim(l)
	check(l.moth_spawns.is_empty(), "the guided first raid clears every moth spawn")
	l.free()


func test_level_and_main_spawn_moths() -> void:
	var seed_with := 0
	for s in range(1, 60):
		if not RoomLayout.assemble(s, RoomLibrary.all()).moths.is_empty():
			seed_with = s
			break
	check(seed_with > 0, "found a seed whose map has a moth")
	var lv := Level.new()
	lv.layout_seed = seed_with
	root.add_child(lv)
	await frames(2)
	check(not lv.moth_spawns.is_empty() and lv.moth_spawns.size() == lv.room_layout.moths.size(), "Level carries a perch position per moth")
	check(not lv.all_mob_spawns().has(lv.moth_spawns[0]), "a moth perch is not a floor spot (not in all_mob_spawns)")
	lv.queue_free()
	await frames(2)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(30)
	var level: Level = main.get("level")
	var found: Array[VentMoth] = []
	for n in main.get_children():
		if n is VentMoth:
			found.append(n)
	check(level != null and found.size() == level.moth_spawns.size(), "main spawns one moth per Level.moth_spawns (%d)" % found.size())
	for m in found:
		check(m.target == main.get_node("Player"), "a spawned moth hunts the player")
		check(not _ray_up_clear(m, 12.0), "a spawned moth at %s hangs under a ceiling tile" % m.global_position)
	main.queue_free()
	await frames(2)


# --- review fixes: telegraph, aim, stuck climb, corpse ----------------------------------------

func test_telegraph_swoop_starts_at_perch_and_locks_aim() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	var p: Player = w.player
	await frames(2)
	var perch := m.perch
	var seen := p.global_position + Vector2(0, -14)
	m.wake()
	for i in 200:
		await physics_frame
		if m.phase == VentMoth.Phase.SWOOP:
			break
	check(m.phase == VentMoth.Phase.SWOOP, "a woken moth swoops after its telegraph")
	check(m._swoop_from == perch, "the swoop starts exactly at the perch, the telegraph's tremble is draw-only")
	check(m.aim_point.distance_to(seen) < 1.0, "it locks the player's position at the end of the telegraph")
	p.global_position += Vector2(200.0, 0.0) # the player moves away mid-swoop
	var closest := INF
	for i in 120:
		await physics_frame
		closest = minf(closest, m.global_position.distance_to(seen))
		if m.phase != VentMoth.Phase.SWOOP:
			break
	check(closest <= 4.0, "it still reaches the player's former position (closest %.1f px)" % closest)
	await teardown(w)


func test_sound_wake_aims_at_the_sound_when_player_unseen() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	add_solid(w, Rect2(X0 - 100.0, CEIL_Y, 16, 200)) # a wall between the moth and the player
	await frames(2)
	var sound := Vector2(X0 - 200.0, SLAB_TOP - 10.0) # a door on the moth's side
	m.hear(sound)
	for i in 200:
		await physics_frame
		if m.phase == VentMoth.Phase.SWOOP:
			break
	check(m.phase == VentMoth.Phase.SWOOP and m.aim_point.distance_to(sound) < 1.0, "with the player out of sight it swoops at the sound, not through the wall at the player")
	await teardown(w)


func test_stuck_climb_settles_on_a_ceiling() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	m.target = null
	await frames(2)
	m.global_position = Vector2(X0 - 100.0, SLAB_TOP - 80.0)
	m._start_climb()
	m._climb_to = Vector2(X0 - 100.0, SLAB_TOP + 400.0) # an unreachable target below the floor: the climb can never arrive
	await frames(int(VentMoth.CLIMB_TIMEOUT * 60.0) + 10)
	check(m.phase == VentMoth.Phase.REST, "a climb that cannot arrive times out into REST (phase %d)" % m.phase)
	check(not _ray_up_clear(m, 12.0), "hanging under a ceiling, not stuck mid-air (y %.0f)" % m.global_position.y)
	await teardown(w)


func test_corpse_falls_to_the_floor() -> void:
	var w := make_world()
	var m := spawn_moth(w, 250.0)
	m.target = null
	await frames(2)
	m.take_damage(100.0, Vector2.RIGHT)
	await frames(90)
	check(m.state == Mob.State.DEAD and m.global_position.y > SLAB_TOP - 12.0, "a dead moth drops to the floor (y %.0f, floor %.0f)" % [m.global_position.y, SLAB_TOP])
	await teardown(w)
