extends SceneTree
## Headless crawler swarm tests (#188) against a real Level, a real Player and the real physics loop. Run:
## godot --headless --path . -s tests/test_swarm.gd
## A swarm is 5-8 small, fast, low-HP Crawlers spawned from one `w` marker that move as a pack. Arena = a flat
## world-layer slab placed outside the fixed map so the geometry is exact. Simulated physics frames only, no
## wall-clock. Exits 1 on any failure.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const SLAB_TOP := 2000.0
const X0 := 3600.0 # the player's x in the arena

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_swarm_stats_vs_crawler()
	await test_spawn_swarm_group_from_one_marker()
	await test_one_hit_kills()
	await test_pack_alert_within_160_only()
	await test_hit_member_alerts_pack()
	await test_swarm_bite_damage_is_4()
	await test_killing_blow_alerts_pack()
	await test_swarm_xp_and_single_loot_body()
	await test_grenade_kills_clustered_pack()
	await test_closed_door_stops_swarm()
	test_marker_picks_by_seed()
	test_earlier_picks_unchanged()
	await test_level_and_main_spawn_swarms()
	print("swarm tests: %d checks, %d failed" % [_checks, _failures])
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
	add_solid(w, Rect2(3000, SLAB_TOP, 1200, 16))
	if player != null:
		player.global_position = Vector2(X0, SLAB_TOP)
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


## A swarm of `n` standing still (no patrol) at feet `x`, via the real spawner.
func spawn_swarm(w: Dictionary, x: float, n: int) -> Array[Crawler]:
	var members := Crawler.spawn_swarm(CRAWLER_SCENE, w.root, Vector2(x, SLAB_TOP), n, w.player, 1234, 800)
	for m in members:
		m.patrol_speed = 0.0
		m.facing = 1.0 if x < X0 else -1.0
	return members


## One swarm member at `x` sharing `pack`, standing still (so a test can place packmates at exact distances).
func add_member(w: Dictionary, x: float, pack: Array) -> Crawler:
	var c: Crawler = CRAWLER_SCENE.instantiate()
	c.make_swarm_member(pack)
	w.root.add_child(c)
	c.global_position = Vector2(x, SLAB_TOP)
	c.target = w.player
	c.patrol_speed = 0.0
	c.facing = 1.0
	pack.append(c)
	return c


# --- stats -----------------------------------------------------------------------

func test_swarm_stats_vs_crawler() -> void:
	var w := make_world()
	var big: Crawler = CRAWLER_SCENE.instantiate()
	var small := Crawler.spawn_swarm(CRAWLER_SCENE, w.root, Vector2(X0 - 300, SLAB_TOP), 1, w.player, 1, 800)[0]
	w.root.add_child(big)
	check(small is Crawler and small.is_swarm and not big.is_swarm, "a swarm member is a Crawler with the swarm flag (no new class)")
	check(small.max_hp == 8.0 and small.hp == 8.0, "a swarm crawler has 8 HP (got %.0f)" % small.hp)
	check(is_equal_approx(small.patrol_speed, big.patrol_speed * 1.5), "it patrols at 1.5x a crawler (%.1f vs %.1f)" % [small.patrol_speed, big.patrol_speed])
	check(is_equal_approx(small.rush_speed, big.rush_speed * 1.5), "it rushes at 1.5x a crawler (%.0f vs %.0f)" % [small.rush_speed, big.rush_speed])
	check(small.lunge_damage == 4.0 and big.lunge_damage == 15.0, "a bite deals 4 damage (crawler 15)")
	var sz: Vector2 = ((small.get_node("CollisionShape2D") as CollisionShape2D).shape as RectangleShape2D).size
	var bz: Vector2 = ((big.get_node("CollisionShape2D") as CollisionShape2D).shape as RectangleShape2D).size
	check(sz.x < bz.x and sz.y < bz.y and bz == Vector2(16, 14), "its body is smaller, and a normal crawler's shape is untouched (%s vs %s)" % [sz, bz])
	check(small.retreat_hp_fraction == 0.0 and not small.can_open_doors, "like a crawler it never retreats and can't open doors")
	await teardown(w)


func test_spawn_swarm_group_from_one_marker() -> void:
	var w := make_world()
	var origin := Vector2(X0 - 400, SLAB_TOP)
	for n in [RoomLayout.SWARM_MIN, 6, RoomLayout.SWARM_MAX]:
		var m := Crawler.spawn_swarm(CRAWLER_SCENE, w.root, origin, n, w.player, 99, 800)
		var small_all := m.all(func(c: Crawler) -> bool: return c.is_swarm and c.max_hp == 8.0 and c.pack == m[0].pack)
		check(m.size() == n and small_all, "a marker spawns %d small-variant crawlers in one shared pack" % n)
		check(m[0].pack.size() == n, "the shared pack lists all %d members" % n)
		check(m.all(func(c: Crawler) -> bool: return absf(c.global_position.x - origin.x) <= 8.0 and c.global_position.y == origin.y), "all %d stand on the one marker tile" % n)
		for c in m:
			c.free()
	var a := Crawler.spawn_swarm(CRAWLER_SCENE, w.root, origin, 6, w.player, 99, 800)
	check(a[0].loot_seed != a[1].loot_seed, "each member has its own loot seed")
	await teardown(w)


func test_one_hit_kills() -> void:
	var w := make_world()
	var pistol := GunRegistry.get_def(&"pistol")
	var members := spawn_swarm(w, X0 - 300, 2)
	members[0].take_damage(pistol.damage, Vector2.RIGHT)
	members[1].take_damage(Player.MELEE_DAMAGE, Vector2.RIGHT)
	check(members[0].state == Mob.State.DEAD, "one pistol hit (%.0f) kills a swarm crawler" % pistol.damage)
	check(members[1].state == Mob.State.DEAD, "one melee hit (%.0f) kills a swarm crawler" % Player.MELEE_DAMAGE)
	await teardown(w)


# --- pack alert ------------------------------------------------------------------

func test_pack_alert_within_160_only() -> void:
	var w := make_world()
	var pack: Array = []
	var noticer := add_member(w, X0 - 200, pack)
	var near := add_member(w, X0 - 200 - 150, pack) # 150 px from the noticer: inside 160
	var edge := add_member(w, X0 - 200 - 160, pack) # exactly 160: inside
	var far := add_member(w, X0 - 200 - 170, pack) # 170 px: outside
	var other_pack: Array = []
	var stranger := add_member(w, X0 - 200 - 100, other_pack) # close, but another swarm
	for m in [near, edge, far, stranger]:
		m.notice_range = 1.0 # only the noticer sees the player; the rest can only be alerted by the pack
	await frames(1)
	noticer.state = Mob.State.ALERT
	noticer._alert = noticer.reaction_time # next tick it finishes noticing: ALERT -> FIGHT
	await frames(2)
	check(noticer.state == Mob.State.FIGHT, "the noticing member goes to FIGHT")
	check(near.state == Mob.State.FIGHT, "a packmate 150 px away is alerted into FIGHT")
	check(edge.state == Mob.State.FIGHT, "a packmate exactly 160 px away is alerted into FIGHT")
	check(far.state == Mob.State.PATROL, "a packmate 170 px away keeps patrolling (state %d)" % far.state)
	check(stranger.state == Mob.State.PATROL, "a member of another swarm is not alerted")
	check(near.facing > 0.0 and edge.facing > 0.0, "alerted members turn toward the player")
	await teardown(w)


func test_hit_member_alerts_pack() -> void:
	var w := make_world()
	var m := spawn_swarm(w, X0 - 100, 3)
	m[0].max_hp = 100.0 # survives the poke
	m[0].hp = 100.0
	m[0].take_damage(1.0, Vector2.RIGHT)
	check(m[0].state == Mob.State.FIGHT and m[1].state == Mob.State.FIGHT and m[2].state == Mob.State.FIGHT, "shooting one member puts the whole nearby pack in FIGHT")
	await teardown(w)


func test_killing_blow_alerts_pack() -> void:
	var w := make_world()
	var pack: Array = []
	var victim := add_member(w, X0 - 200, pack)
	var near := add_member(w, X0 - 200 - 150, pack)
	var far := add_member(w, X0 - 200 - 170, pack)
	var dead_near := add_member(w, X0 - 200 + 100, pack)
	dead_near.take_damage(100.0, Vector2.RIGHT) # already dead: stays dead, is not revived
	for m in [near, far]:
		m.notice_range = 1.0
	await frames(1)
	victim.take_damage(100.0, Vector2.RIGHT) # first hit kills outright
	check(victim.state == Mob.State.DEAD, "the first hit kills the member outright")
	check(near.state == Mob.State.FIGHT, "a packmate within 160 px is alerted by the death")
	check(far.state == Mob.State.PATROL, "a packmate beyond 160 px keeps patrolling")
	check(dead_near.state == Mob.State.DEAD, "an already-dead packmate is left alone")
	await teardown(w)


func test_swarm_xp_and_single_loot_body() -> void:
	var w := make_world()
	var big: Crawler = CRAWLER_SCENE.instantiate()
	var m := spawn_swarm(w, X0 - 300, 6)
	check(m[0].xp_reward() == Crawler.SWARM_XP and Crawler.SWARM_XP == 3 and big.xp_reward() == 10, "a swarm member is worth SWARM_XP (3), a crawler still 10")
	var pack_xp := 0
	for c in m:
		pack_xp += c.xp_reward()
	check(pack_xp >= 15 and pack_xp <= 24, "a pack of 6 is worth about two crawlers (%d XP)" % pack_xp)
	for c in m:
		c.take_damage(100.0, Vector2.RIGHT)
	var bodies := 0
	for c in m:
		for ch in c.get_children():
			if ch is LootContainer:
				bodies += 1
	check(bodies == Crawler.SWARM_LOOT_BODIES and Crawler.SWARM_LOOT_BODIES == 1, "a dead pack of 6 leaves exactly SWARM_LOOT_BODIES (1) loot body, got %d" % bodies)
	check(m.all(func(c: Crawler) -> bool: return c.state == Mob.State.DEAD), "every member still dies normally")
	big.free()
	await teardown(w)


func test_swarm_bite_damage_is_4() -> void:
	var w := make_world()
	var p: Player = w.player
	var m := spawn_swarm(w, X0 - 60, 1)
	m[0].take_damage(0.0, Vector2.RIGHT) # noticed at once, HP unchanged
	var dealt := 0.0
	for i in 120:
		await frames(1)
		if p.hp < p.max_hp:
			dealt = p.max_hp - p.hp
			break
	check(dealt == 4.0, "a swarm bite deals 4 damage (got %.0f)" % dealt)
	await teardown(w)


# --- crowd control ---------------------------------------------------------------

func test_grenade_kills_clustered_pack() -> void:
	var w := make_world()
	var m := spawn_swarm(w, X0 - 300, 8)
	var edge_dmg := lerpf(Grenade.DAMAGE_CENTRE, Grenade.DAMAGE_EDGE, 1.0)
	check(edge_dmg >= 8.0, "a frag does at least %.0f even at its very edge, more than the 8 HP" % edge_dmg)
	Grenade.explode(w.root, Vector2(X0 - 300, SLAB_TOP - 8.0))
	check(m.all(func(c: Crawler) -> bool: return c.state == Mob.State.DEAD), "one frag kills a pack of 8 clustered crawlers")
	await teardown(w)


func test_closed_door_stops_swarm() -> void:
	var w := make_world()
	var door := Door.new()
	w.root.add_child(door)
	var door_x := X0 - 100.0
	door.global_position = Vector2(door_x, SLAB_TOP)
	var m := Crawler.spawn_swarm(CRAWLER_SCENE, w.root, Vector2(X0 - 200, SLAB_TOP), 6, w.player, 1, 800)
	for c in m:
		c.patrol_speed = 0.0
		c.facing = 1.0
	m[0].take_damage(0.0, Vector2.LEFT) # alerts the pack; the door sits between them and the player
	var max_x := -1e9
	for i in 180:
		await frames(1)
		for c in m:
			max_x = maxf(max_x, c.global_position.x)
	var fighting := m.any(func(c: Crawler) -> bool: return c.state == Mob.State.FIGHT)
	check(fighting or max_x > X0 - 200.0 - 20.0, "the pack was rushing (a member moved or still fights)")
	check(not door.target_open, "nobody opened the door")
	check(max_x < door_x - 8.0 + 1.0, "no swarm member got past the closed door (max x %.1f, door at %.0f)" % [max_x, door_x])
	await teardown(w)


# --- level data ------------------------------------------------------------------

func cell_of(t: Vector2i) -> Vector2i:
	return Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H)


func test_marker_picks_by_seed() -> void:
	var all_equal := true
	var distinct := {}
	var some := 0
	var sizes_ok := true
	var sizes_seen := {}
	var far_enough := true
	var at_most := true
	for seed in range(1, 41):
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, RoomLibrary.all())
		all_equal = all_equal and a.swarms == b.swarms and a.swarm_sizes == b.swarm_sizes
		distinct[str([a.swarms, a.swarm_sizes])] = true
		at_most = at_most and a.swarms.size() <= RoomLayout.SWARMS and a.swarm_sizes.size() == a.swarms.size()
		if not a.swarms.is_empty():
			some += 1
		var from_start := a._distances(a.start)
		for i in a.swarms.size():
			sizes_seen[a.swarm_sizes[i]] = true
			sizes_ok = sizes_ok and a.swarm_sizes[i] >= 5 and a.swarm_sizes[i] <= 8
			far_enough = far_enough and from_start[cell_of(a.swarms[i])] >= RoomLayout.SWARM_MIN_ROOMS
	check(all_equal, "the same seed gives the same swarm spawns and counts (40 seeds)")
	check(distinct.size() >= 5, "different seeds give different swarms (%d distinct of 40)" % distinct.size())
	check(sizes_ok and at_most, "each swarm is 5-8 crawlers and a map has at most %d swarms" % RoomLayout.SWARMS)
	check(sizes_seen.size() >= 3, "the count varies with the seed (%d distinct sizes)" % sizes_seen.size())
	check(far_enough, "no swarm starts within %d rooms of the start" % (RoomLayout.SWARM_MIN_ROOMS - 1))
	check(some >= 10, "swarms are common enough: %d of 40 maps have one" % some)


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
			c.rows.append(row.replace("w", "."))
		out.append(c)
	return out


func test_earlier_picks_unchanged() -> void:
	var pool := stripped_pool()
	var same := true
	for seed in [3, 11, 42, 77, 1234]:
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, pool)
		same = same and a.mobs == b.mobs and a.crawlers == b.crawlers and a.scavs == b.scavs and a.crates == b.crates and a.doors == b.doors and a.spitters == b.spitters and a.brutes == b.brutes
		same = same and b.swarms.is_empty()
	check(same, "every other pick is the same with or without swarm markers")


func test_level_and_main_spawn_swarms() -> void:
	var seed_with := 0
	for s in range(1, 60):
		if RoomLayout.assemble(s, RoomLibrary.all()).swarms.size() >= 1:
			seed_with = s
			break
	check(seed_with > 0, "found a seed whose map has a swarm")
	var lv := Level.new()
	lv.layout_seed = seed_with
	root.add_child(lv)
	await frames(2)
	check(not lv.swarm_spawns.is_empty() and lv.swarm_spawns.size() == lv.swarm_sizes.size(), "Level carries a feet position and a count per swarm")
	lv.queue_free()
	await frames(2)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(30)
	var level: Level = main.get("level")
	var total := 0
	for n in level.swarm_sizes:
		total += n
	var found := 0
	for n in main.get_children():
		if n is Crawler and (n as Crawler).is_swarm:
			found += 1
	check(level != null and found == total, "main spawns every swarm crawler (%d of %d)" % [found, total])
	main.queue_free()
	await frames(2)
