extends SceneTree
## Headless Spitter tests (#187) against a real Level, a real Player and the real physics loop. Run:
## godot --headless --path . -s tests/test_spitter.gd
## The spitter is a slow ranged Mob that keeps its distance and lobs acid globs. Arena = a flat world-layer slab placed
## outside the fixed map so the geometry is exact. Simulated physics frames only, no wall-clock. Exits 1 on any failure.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const SPITTER_SCENE := preload("res://scenes/spitter.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const GUNNER_SCENE := preload("res://scenes/mob.tscn")
const TILE := 16
const SLAB_TOP := 2000.0
const X0 := 3600.0 # the player's x in the arena

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_spitter_stats()
	await test_backs_off_at_60_px()
	await test_closes_from_300_and_holds_in_band()
	await test_holds_when_cornered()
	await test_spit_lands_on_standing_player()
	await test_spit_arcs_over_one_tile_obstacle()
	await test_spit_blocked_by_wall()
	await test_low_ceiling_flat_shot_not_clipped()
	await test_low_ceiling_fight_no_wasted_spits()
	await test_sealed_arc_holds_fire()
	await test_no_friendly_fire()
	await test_spit_cooldown_and_sound()
	await test_death_drops_creature_body()
	test_same_seed_same_spitters()
	test_none_in_start_room_and_three_per_map()
	test_earlier_picks_unchanged()
	await test_main_spawns_spitters()
	print("spitter tests: %d checks, %d failed" % [_checks, _failures])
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


## Real Level + a flat slab arena + a real Player standing on it at X0.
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


## A spitter standing still (no patrol) `dist` px left of the player (negative = right), facing the player.
func spawn_spitter(w: Dictionary, dist: float) -> Spitter:
	var s: Spitter = SPITTER_SCENE.instantiate()
	w.root.add_child(s)
	s.global_position = Vector2(X0 - dist, SLAB_TOP)
	s.target = w.player
	s.patrol_speed = 0.0
	s.facing = 1.0 if dist > 0.0 else -1.0
	return s


## Puts it in FIGHT with the player (a hit is noticed at once).
func provoke(s: Spitter) -> void:
	s.take_damage(0.0, Vector2.LEFT if s.facing > 0.0 else Vector2.RIGHT)


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


func globs(w: Dictionary) -> Array:
	return w.root.get_children().filter(func(n: Node) -> bool: return n is AcidSpit)


## Frames until the glob is gone (hit or expired), at most `limit`.
func run_until_gone(g: AcidSpit, limit := 240) -> int:
	var n := 0
	while is_instance_valid(g) and not g.is_queued_for_deletion() and n < limit:
		await physics_frame
		n += 1
	return n


# --- stats ----------------------------------------------------------------------

func test_spitter_stats() -> void:
	var w := make_world(false)
	var s := spawn_spitter_untargeted(w)
	var gunner: Mob = GUNNER_SCENE.instantiate()
	check(s is Mob, "a spitter is a Mob")
	check(s.max_hp == 40.0 and s.hp == 40.0, "a spitter has 40 HP (got %.0f)" % s.hp)
	check(not s.can_open_doors, "a spitter does not open doors")
	check(s.patrol_speed < gunner.patrol_speed, "a spitter patrols slower than the gunner (%.1f vs %.1f)" % [s.patrol_speed, gunner.patrol_speed])
	check(s.retreat_hp_fraction == 0.0, "a spitter never retreats")
	check(s.xp_reward() == 15, "a spitter kill is worth 15 XP")
	gunner.free()
	await teardown(w)


func spawn_spitter_untargeted(w: Dictionary) -> Spitter:
	var s: Spitter = SPITTER_SCENE.instantiate()
	w.root.add_child(s)
	s.global_position = Vector2(X0 - 100.0, SLAB_TOP)
	return s


# --- kiting ---------------------------------------------------------------------

func test_backs_off_at_60_px() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 60.0)
	await frames(2)
	provoke(s)
	var start := absf(w.player.global_position.x - s.global_position.x)
	var vx := 0.0
	for i in 60: # 1 s
		await frames(1)
		vx = s.velocity.x
	var now := absf(w.player.global_position.x - s.global_position.x)
	check(now > start + 20.0, "a spitter with the player at 60 px moves away (%.0f -> %.0f)" % [start, now])
	check(vx < 0.0, "its velocity points away from the player (%.1f)" % vx)
	await teardown(w)


func test_closes_from_300_and_holds_in_band() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 300.0)
	await frames(2)
	provoke(s)
	var max_vx_tail := 0.0
	for i in 480: # 8 s
		await frames(1)
		if i >= 450:
			max_vx_tail = maxf(max_vx_tail, absf(s.velocity.x))
	var d := absf(w.player.global_position.x - s.global_position.x)
	check(d >= 160.0 and d <= 220.0, "a spitter 300 px away closes in and ends within 160-220 px (%.0f)" % d)
	check(max_vx_tail < 1.0, "it has stopped for the last 0.5 s (max |vx| %.2f)" % max_vx_tail)
	await teardown(w)


func test_holds_when_cornered() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 60.0) # at X0 - 60 = 3540
	add_solid(w, Rect2(3516, SLAB_TOP - 200.0, 16, 200)) # right edge 3532, just behind it
	await frames(2)
	provoke(s)
	var hp0: float = w.player.hp
	await frames(240)
	check(s.global_position.x >= 3533.0, "cornered against a wall it stops at the wall (x %.1f)" % s.global_position.x)
	check(s.state == Mob.State.FIGHT, "it keeps fighting")
	check(w.player.hp < hp0, "and still spits (player HP %.0f -> %.0f)" % [hp0, w.player.hp])
	await teardown(w)


# --- spit -----------------------------------------------------------------------

func test_spit_lands_on_standing_player() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 190.0)
	await frames(2)
	var hp0: float = w.player.hp
	var g := s.spit()
	check(g != null, "spit() returns a glob")
	await run_until_gone(g)
	check(is_equal_approx(hp0 - w.player.hp, 10.0), "a spit lands on a standing player for exactly 10 (%.1f -> %.1f)" % [hp0, w.player.hp])
	await teardown(w)


func test_spit_arcs_over_one_tile_obstacle() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 190.0)
	add_solid(w, Rect2(X0 - 95.0 - 8.0, SLAB_TOP - 16.0, 16, 16)) # one tile, midway
	await frames(2)
	var hp0: float = w.player.hp
	var g := s.spit()
	await run_until_gone(g)
	check(is_equal_approx(hp0 - w.player.hp, 10.0), "a spit arcs over a 1-tile obstacle and hits (%.1f -> %.1f)" % [hp0, w.player.hp])
	await teardown(w)


func test_spit_blocked_by_wall() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 190.0)
	add_solid(w, Rect2(X0 - 95.0 - 4.0, SLAB_TOP - 400.0, 8, 400)) # full height, midway
	await frames(2)
	var hp0: float = w.player.hp
	var g := s.spit()
	check(g == null, "no clear arc past a wall: it does not spit (#187)")
	await frames(30)
	check(w.player.hp == hp0, "a wall blocks the spit (HP %.1f -> %.1f)" % [hp0, w.player.hp])
	check(globs(w).is_empty(), "no glob was spawned behind the wall")
	await teardown(w)


## A low ceiling over the whole arena (bottom 44 px above the floor): the normal lob would hit it.
func test_low_ceiling_flat_shot_not_clipped() -> void:
	var w := make_world()
	add_solid(w, Rect2(X0 - 400.0, SLAB_TOP - 44.0 - 16.0, 800, 16))
	var s := spawn_spitter(w, 190.0)
	await frames(2)
	var hp0: float = w.player.hp
	var g := s.spit()
	check(g != null, "under a low ceiling it falls back to a flatter shot")
	if g != null:
		var min_y := 0.0
		var n := 0
		while is_instance_valid(g) and not g.is_queued_for_deletion() and n < 240:
			min_y = minf(min_y, g.global_position.y - SLAB_TOP)
			await physics_frame
			n += 1
		check(min_y > -44.0, "the flat glob stays under the ceiling (highest %.1f)" % min_y)
	check(is_equal_approx(hp0 - w.player.hp, 10.0), "the flat shot lands on the player (%.1f -> %.1f)" % [hp0, w.player.hp])
	await teardown(w)


## In a real fight under the low ceiling every glob spawned lands: none is wasted on the ceiling or clipped.
func test_low_ceiling_fight_no_wasted_spits() -> void:
	var w := make_world()
	add_solid(w, Rect2(X0 - 400.0, SLAB_TOP - 44.0 - 16.0, 800, 16))
	var sink: Array = []
	Sfx.sink = sink
	var s := spawn_spitter(w, 190.0)
	await frames(2)
	var hp0: float = w.player.hp
	provoke(s)
	for i in 420: # 7 s
		await frames(1)
	await frames(60) # let the last glob land
	var spat := sink.filter(func(e: Dictionary) -> bool: return e.name == &"boss_spit").size()
	check(spat >= 2, "it keeps spitting under the low ceiling (%d spits)" % spat)
	check(is_equal_approx(hp0 - w.player.hp, 10.0 * spat), "every spit hit the player: %d spits, %.1f damage" % [spat, hp0 - w.player.hp])
	await teardown(w)


## No arc at all (a post under a low ceiling): it holds fire, wastes nothing, and does not spend its cooldown.
func test_sealed_arc_holds_fire() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 190.0)
	add_solid(w, Rect2(X0 - 400.0, SLAB_TOP - 44.0 - 16.0, 800, 16)) # low ceiling...
	add_solid(w, Rect2(X0 - 95.0 - 3.0, SLAB_TOP - 44.0, 6, 44)) # ...over a floor-to-ceiling post: no flat or lob arc
	await frames(2)
	check(s.spit() == null, "a post under a low ceiling blocks every arc: no spit")
	check(globs(w).is_empty(), "and no glob was spawned")
	await teardown(w)


func test_no_friendly_fire() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 190.0)
	var mid: Crawler = CRAWLER_SCENE.instantiate()
	w.root.add_child(mid)
	mid.global_position = Vector2(X0 - 95.0, SLAB_TOP)
	mid.patrol_speed = 0.0
	var near: Crawler = CRAWLER_SCENE.instantiate()
	w.root.add_child(near)
	near.global_position = Vector2(X0 - 14.0, SLAB_TOP)
	near.patrol_speed = 0.0
	await frames(2)
	var g := s.spit()
	check(g.hit_mask == (Layers.WORLD | Layers.PLAYER), "the glob hits world and player only")
	await run_until_gone(g)
	check(mid.hp == mid.max_hp and near.hp == near.max_hp, "mobs in its path and at the landing spot are unhurt (%.0f, %.0f)" % [mid.hp, near.hp])
	await teardown(w)


func test_spit_cooldown_and_sound() -> void:
	var w := make_world()
	var sink: Array = []
	Sfx.sink = sink
	var s := spawn_spitter(w, 190.0)
	await frames(2)
	provoke(s)
	var at: Array[int] = []
	var seen := 0
	for i in 420: # 7 s
		await frames(1)
		var n := sink.filter(func(e: Dictionary) -> bool: return e.name == &"boss_spit").size()
		if n > seen:
			at.append(i)
			seen = n
	check(at.size() >= 3, "a seen target is spat at repeatedly (%d spits in 7 s)" % at.size())
	var min_gap := 9999
	for k in range(1, at.size()):
		min_gap = mini(min_gap, at[k] - at[k - 1])
	check(at.size() < 2 or min_gap >= 119, "spits are at least 2.0 s apart (closest %d frames)" % min_gap)
	var heard := sink.filter(func(e: Dictionary) -> bool: return e.name == &"boss_spit")
	check(not heard.is_empty() and heard[0].positional, "the spit is a positional world sound")
	await teardown(w)


# --- death ----------------------------------------------------------------------

func test_death_drops_creature_body() -> void:
	var w := make_world()
	var s := spawn_spitter(w, 190.0)
	s.loot_seed = LootTable.seed_for(7, 600)
	await frames(3)
	var deaths: Array = []
	s.died.connect(func(at: Vector2) -> void: deaths.append(at))
	s.take_damage(40.0, Vector2.RIGHT)
	check(s.state == Mob.State.DEAD and deaths.size() == 1, "a spitter at 0 HP dies once")
	var bodies := s.get_children().filter(func(n: Node) -> bool: return n is LootContainer)
	check(bodies.size() == 1, "its body becomes a loot container")
	if bodies.size() == 1:
		var body: LootContainer = bodies[0]
		var stacks := body.inventory.items()
		var total := 0
		for st: ItemStack in stacks:
			total += st.count
		var ids := stacks.map(func(st: ItemStack) -> StringName: return st.def.id)
		check(body.kind == LootContainer.Kind.CREATURE_BODY, "it is a creature body")
		check(total >= 1 and total <= 2, "the body holds 1-2 rolls (%d)" % total)
		check(ids.all(func(id: StringName) -> bool: return id in [&"scrap", &"alien_alloy"]), "scrap or alien alloy only, no gun (%s)" % [ids])
		var again := LootContainer.spitter_body(LootTable.seed_for(7, 600))
		var names := func(lc: LootContainer) -> Array: return lc.inventory.items().map(func(st: ItemStack) -> String: return "%s x%d" % [st.def.id, st.count])
		check(names.call(again) == names.call(body), "the same seed rolls the same spitter body")
		again.free()
	await teardown(w)


# --- spawns ---------------------------------------------------------------------

func test_same_seed_same_spitters() -> void:
	var all_equal := true
	var distinct := {}
	for seed in range(1, 21):
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, RoomLibrary.all())
		all_equal = all_equal and a.spitters == b.spitters
		distinct[str(a.spitters)] = true
	check(all_equal, "the same seed gives the same spitter spawns (20 seeds)")
	check(distinct.size() >= 5, "different seeds give different spitter spawns (%d distinct of 20)" % distinct.size())


func test_none_in_start_room_and_three_per_map() -> void:
	var none_in_start := true
	var three := true
	for seed in range(1, 21):
		var l := RoomLayout.assemble(seed, RoomLibrary.all())
		three = three and l.spitters.size() == RoomLayout.SPITTERS
		var start_cell: Vector2i = l.start
		for t in l.spitters:
			if Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H) == start_cell:
				none_in_start = false
	check(three, "every map has %d spitters (20 seeds)" % RoomLayout.SPITTERS)
	check(none_in_start, "no spitter spawns in the start room (20 seeds)")


## Pool with every `a` marker blanked, to prove spitters are picked after (and without disturbing) every other pick.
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
			c.rows.append(row.replace("a", "."))
		out.append(c)
	return out


func test_earlier_picks_unchanged() -> void:
	var pool := stripped_pool()
	var same := true
	for seed in [3, 11, 42, 77, 1234]:
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, pool)
		same = same and a.mobs == b.mobs and a.crawlers == b.crawlers and a.scavs == b.scavs and a.crates == b.crates and a.doors == b.doors
		same = same and b.spitters.is_empty()
	check(same, "gunner, crawler, scavenger, crate and door picks are the same with or without spitter markers")


func test_main_spawns_spitters() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(30)
	var found: Array[Spitter] = []
	for n in main.get_children():
		if n is Spitter:
			found.append(n)
	check(found.size() == 3, "main spawns 3 spitters (got %d)" % found.size())
	for s in found:
		check(s.is_on_floor() and s.state != Mob.State.DEAD, "spitter at %s stands on a walkable floor" % s.global_position)
		check(s.target == main.get_node("Player"), "spawned spitter hunts the player")
	main.queue_free()
	await frames(2)
