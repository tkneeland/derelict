extends SceneTree
## Headless Brute tests (#189) against a real Level, a real Player and the real physics loop. Run:
## godot --headless --path . -s tests/test_brute.gd
## The brute is a slow, armored Mob that charges and breaks doors. Arena = a flat world-layer slab placed outside the
## fixed map so the geometry is exact. Simulated physics frames only, no wall-clock. Exits 1 on any failure.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const BRUTE_SCENE := preload("res://scenes/brute.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const GUNNER_SCENE := preload("res://scenes/mob.tscn")
const SLAB_TOP := 2000.0
const X0 := 3600.0 # the player's x in the arena

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_stats_and_slow_speed()
	await test_bullet_and_melee_soak()
	await test_grenade_soak_is_lower()
	await test_dies_at_zero()
	await test_charge_telegraph_run_and_stun()
	await test_charge_hits_player_once()
	await test_stunned_after_wall()
	await test_hit_mid_windup_keeps_direction()
	await test_knockback_displaces_player()
	await test_cooldown_starts_after_stun()
	await test_charge_breaks_door()
	await test_patrol_breaks_door()
	await test_vault_door_unbreakable()
	await test_death_drops_creature_body()
	test_same_seed_same_brutes()
	test_none_near_start_and_at_most_two()
	test_earlier_picks_unchanged()
	test_guided_raid_has_no_brutes()
	await test_main_spawns_brutes()
	print("brute tests: %d checks, %d failed" % [_checks, _failures])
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


## Real Level + a flat slab arena + (optionally) a real Player standing on it at X0.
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


## A brute standing still (no patrol) `dist` px left of the player (negative = right), facing the player.
func spawn_brute(w: Dictionary, dist: float) -> Brute:
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0 - dist, SLAB_TOP)
	b.target = w.player
	b.patrol_speed = 0.0
	b.facing = 1.0 if dist > 0.0 else -1.0
	return b


## Puts it in FIGHT (a hit is noticed at once; 0 damage).
func provoke(b: Brute) -> void:
	b.take_damage(0.0, Vector2.LEFT if b.facing > 0.0 else Vector2.RIGHT)


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


# --- stats and speed -------------------------------------------------------------

func test_stats_and_slow_speed() -> void:
	var w := make_world()
	var b := spawn_brute(w, 300.0)
	var gunner: Mob = GUNNER_SCENE.instantiate()
	var crawler: Crawler = CRAWLER_SCENE.instantiate()
	check(b is Mob, "a brute is a Mob (shares patrol, notice, hearing, death and loot)")
	check(b.max_hp == 250.0 and b.hp == 250.0, "a brute has 250 HP (got %.0f)" % b.hp)
	check(b.soak == 0.5 and b.blast_soak == 0.25, "its armor soaks 50% of bullets and melee, 25% of blasts")
	check(gunner.soak == 0.0 and gunner.blast_soak == 0.0, "other mobs are unarmored")
	check(b.xp_reward() == 60, "a brute kill is worth 60 XP")
	var fresh := Brute.new() # patrol_speed is scaled in _init, before the spawner zeroes it
	check(fresh.patrol_speed < gunner.patrol_speed, "a brute patrols slower than the gunner (%.1f vs %.1f)" % [fresh.patrol_speed, gunner.patrol_speed])
	fresh.free()
	check(b.walk_speed < crawler.rush_speed and b.walk_speed < w.player.max_run_speed(), "it walks slower than a crawler rushes and a player runs (%.0f)" % b.walk_speed)
	check(b.charge_speed > b.walk_speed * 4.0, "the charge is far faster than the walk (%.0f vs %.0f)" % [b.charge_speed, b.walk_speed])
	gunner.free()
	crawler.free()
	# measured: a seen player beyond the charge trigger is approached at walk_speed
	b.charge_trigger = 0.0
	await frames(2)
	provoke(b)
	await frames(2)
	var x0 := b.global_position.x
	await frames(60)
	var v := b.global_position.x - x0
	check(v > 30.0 and v < 50.0, "a brute walks about walk_speed px in 1 s (%.1f px)" % v)
	await teardown(w)


# --- armor -----------------------------------------------------------------------

func test_bullet_and_melee_soak() -> void:
	var w := make_world(false)
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0, SLAB_TOP)
	await frames(2)
	b.take_damage(20.0, Vector2.RIGHT)
	check(is_equal_approx(b.hp, 240.0), "a 20 damage bullet does 10 to a brute (HP %.1f)" % b.hp)
	b.take_damage(35.0, Vector2.RIGHT) # a melee strike goes through the same call
	check(is_equal_approx(b.hp, 222.5), "a 35 damage melee strike does 17.5 (HP %.1f)" % b.hp)
	var g: Mob = GUNNER_SCENE.instantiate()
	w.root.add_child(g)
	g.global_position = Vector2(X0 + 100.0, SLAB_TOP)
	g.take_damage(20.0, Vector2.RIGHT)
	check(is_equal_approx(g.hp, g.max_hp - 20.0), "a gunner takes the full 20")
	await teardown(w)


func test_grenade_soak_is_lower() -> void:
	var w := make_world(false)
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0, SLAB_TOP)
	await frames(2)
	b.take_blast_damage(40.0, Vector2.RIGHT)
	check(is_equal_approx(b.hp, 220.0), "a 40 damage blast does 30 (25%% soaked), HP %.1f" % b.hp)
	b.take_damage(40.0, Vector2.RIGHT)
	check(is_equal_approx(b.hp, 200.0), "the next bullet hit is soaked 50%% again (HP %.1f)" % b.hp)
	# the real grenade: a blast centred on its body does DAMAGE_CENTRE x 0.75
	var hp0 := b.hp
	Grenade.explode(w.root, b.damage_center())
	check(is_equal_approx(hp0 - b.hp, Grenade.DAMAGE_CENTRE * 0.75), "a grenade at its centre does %.0f (HP %.1f -> %.1f)" % [Grenade.DAMAGE_CENTRE * 0.75, hp0, b.hp])
	await teardown(w)


func test_dies_at_zero() -> void:
	var w := make_world(false)
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0, SLAB_TOP)
	await frames(2)
	var died := [0]
	b.died.connect(func(_at: Vector2) -> void: died[0] += 1)
	for i in 24: # 24 x 20 x 0.5 = 240
		b.take_damage(20.0, Vector2.RIGHT)
	check(b.state != Mob.State.DEAD and b.hp > 0.0, "a brute survives 240 soaked damage (HP %.1f)" % b.hp)
	b.take_damage(20.0, Vector2.RIGHT)
	check(b.hp == 0.0 and b.state == Mob.State.DEAD and died[0] == 1, "and dies at 0 HP, once (state %d)" % b.state)
	await teardown(w)


# --- the charge ------------------------------------------------------------------

func test_charge_telegraph_run_and_stun() -> void:
	var w := make_world()
	var b := spawn_brute(w, 300.0)
	b.charge_trigger = 400.0 # so a player 300 px away is in range and the run (200 px) falls short: a miss
	await frames(2)
	provoke(b)
	var windup := 0
	var guard := 0
	while not b.is_telegraphing() and guard < 120:
		await frames(1)
		guard += 1
	check(b.is_telegraphing(), "a seen player in range starts the wind-up")
	var vx_windup := 0.0
	while b.is_telegraphing() and windup < 120:
		vx_windup = maxf(vx_windup, absf(b.velocity.x))
		await frames(1)
		windup += 1
	check(windup >= 29 and windup <= 32, "the wind-up telegraphs for 0.5 s (%d frames)" % windup)
	check(vx_windup < 1.0, "it stands still during the wind-up")
	check(b.is_charging(), "then it charges")
	var start_x := b.global_position.x
	var top_vx := 0.0
	var frames_run := 0
	while b.is_charging() and frames_run < 120:
		top_vx = maxf(top_vx, b.velocity.x)
		await frames(1)
		frames_run += 1
	var run := b.global_position.x - start_x
	check(run >= 195.0 and run <= 215.0, "the charge covers about 200 px (%.1f)" % run)
	check(top_vx > 250.0, "at charge speed (%.0f px/s)" % top_vx)
	check(b.is_stunned() and w.player.hp == w.player.max_hp, "a missed charge leaves it stunned and the player untouched")
	var stun := 0
	while b.is_stunned() and stun < 200:
		await frames(1)
		stun += 1
	check(stun >= 58 and stun <= 62, "the stun lasts about 1 s (%d frames)" % stun)
	await teardown(w)


func test_charge_hits_player_once() -> void:
	var w := make_world()
	var b := spawn_brute(w, 150.0)
	await frames(2)
	var hp0: float = w.player.hp
	provoke(b)
	var n := 0
	while w.player.hp == hp0 and n < 240:
		await frames(1)
		n += 1
	check(is_equal_approx(hp0 - w.player.hp, 35.0), "the charge hits a player in its path for 35 (%.1f -> %.1f)" % [hp0, w.player.hp])
	check(w.player.global_position.x > b.global_position.x, "and it is still in front of the brute (knockback is measured in its own test)")
	check(b.is_stunned(), "the brute recovers (stunned) after the hit")
	var hp1: float = w.player.hp
	await frames(60)
	check(w.player.hp == hp1, "it damages them once per charge (HP stayed %.1f)" % w.player.hp)
	await teardown(w)


func test_stunned_after_wall() -> void:
	var w := make_world()
	var b := spawn_brute(w, 250.0)
	b.charge_trigger = 300.0
	add_solid(w, Rect2(X0 - 150.0, SLAB_TOP - 16.0, 16, 16)) # one tile of wall, 100 px ahead of it; the player sees over it
	await frames(2)
	provoke(b)
	var n := 0
	while not b.is_stunned() and n < 240:
		await frames(1)
		n += 1
	check(b.is_stunned() and b.global_position.x < X0 - 150.0, "a charge into a wall stops at it and stuns (x %.1f)" % b.global_position.x)
	check(w.player.hp == w.player.max_hp, "without hurting the player behind it")
	await teardown(w)


func test_hit_mid_windup_keeps_direction() -> void:
	var w := make_world()
	var b := spawn_brute(w, 150.0) # left of the player, facing right
	await frames(2)
	var hp0: float = w.player.hp
	provoke(b)
	var n := 0
	while not b.is_telegraphing() and n < 120:
		await frames(1)
		n += 1
	await frames(10)
	b.take_damage(5.0, Vector2.RIGHT) # a shot from behind: it would turn a walking mob
	check(b.facing > 0.0 and b.is_telegraphing(), "a hit from behind mid-wind-up does not turn it (facing %.0f)" % b.facing)
	n = 0
	while w.player.hp == hp0 and n < 240:
		await frames(1)
		n += 1
		if b.is_charging() and n == 40:
			b.take_damage(5.0, Vector2.RIGHT) # and not mid-charge either
	check(w.player.hp < hp0 and b.global_position.x > X0 - 150.0, "it still charges the original way and hits the player (x %.1f)" % b.global_position.x)
	await teardown(w)


func test_knockback_displaces_player() -> void:
	var w := make_world()
	var b := spawn_brute(w, 150.0)
	await frames(2)
	var hp0: float = w.player.hp
	provoke(b)
	var n := 0
	while w.player.hp == hp0 and n < 240:
		await frames(1)
		n += 1
	var gap0: float = w.player.global_position.x - b.global_position.x
	await frames(20) # no input held
	var gap1: float = w.player.global_position.x - b.global_position.x
	check(gap1 - gap0 >= 24.0, "the player ends up pushed %.0f px away from the brute with no input held (gap %.0f -> %.0f)" % [gap1 - gap0, gap0, gap1])
	await teardown(w)


func test_cooldown_starts_after_stun() -> void:
	var b := Brute.new()
	b.charge_cooldown = 5.0
	b._end_charge(1.0)
	check(b.is_stunned() and b._cd == 0.0, "ending a charge starts the stun, not the cooldown")
	b.free()


# --- doors -----------------------------------------------------------------------

func test_charge_breaks_door() -> void:
	var w := make_world(false)
	var door := Door.new()
	w.root.add_child(door)
	door.global_position = Vector2(X0, SLAB_TOP)
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0 - 100.0, SLAB_TOP)
	b.patrol_speed = 0.0
	b.facing = 1.0
	await frames(2)
	check(not door.broken and door.collision_layer == Layers.WORLD, "the door starts closed")
	b.state = Mob.State.FIGHT
	b.start_charge()
	var n := 0
	while not door.broken and n < 120:
		await frames(1)
		n += 1
	check(door.broken and door.is_open and door.target_open, "a charge into a closed door breaks it (open for good)")
	check(door.collision_layer == 0, "the doorway no longer collides")
	await frames(30)
	check(b.global_position.x > X0 + 5.0, "the brute runs on through (x %.1f)" % b.global_position.x)
	door.toggle()
	await frames(30)
	check(door.is_open and door.collision_layer == 0, "a broken door cannot be closed again")
	await teardown(w)


func test_patrol_breaks_door() -> void:
	var w := make_world(false)
	var door := Door.new()
	w.root.add_child(door)
	door.global_position = Vector2(X0, SLAB_TOP)
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0 - 40.0, SLAB_TOP)
	b.facing = 1.0
	await frames(2)
	var n := 0
	while not door.broken and n < 300:
		await frames(1)
		n += 1
	check(door.broken, "a patrolling brute blocked by a door breaks it (%d frames)" % n)
	await frames(120)
	check(b.global_position.x > X0 + 8.0, "and walks on through (x %.1f)" % b.global_position.x)
	await teardown(w)


func test_vault_door_unbreakable() -> void:
	var w := make_world(false)
	var vault := VaultDoor.new()
	w.root.add_child(vault)
	vault.global_position = Vector2(X0, SLAB_TOP)
	var b: Brute = BRUTE_SCENE.instantiate()
	w.root.add_child(b)
	b.global_position = Vector2(X0 - 100.0, SLAB_TOP)
	b.patrol_speed = 0.0
	b.facing = 1.0
	await frames(2)
	check(vault.break_open() == false, "VaultDoor.break_open refuses")
	b.state = Mob.State.FIGHT
	b.start_charge()
	var n := 0
	while not b.is_stunned() and n < 240:
		await frames(1)
		n += 1
	check(b.is_stunned(), "a charge into the vault door is a wall: it stuns")
	check(not vault.broken and not vault.is_open and vault.collision_layer == Layers.WORLD, "the vault door is untouched and locked")
	check(b.global_position.x < X0, "and the brute never got through (x %.1f)" % b.global_position.x)
	await teardown(w)
	# patrol: the vault door is a wall, so it turns back
	var w2 := make_world(false)
	var vault2 := VaultDoor.new()
	w2.root.add_child(vault2)
	vault2.global_position = Vector2(X0, SLAB_TOP)
	var p: Brute = BRUTE_SCENE.instantiate()
	w2.root.add_child(p)
	p.global_position = Vector2(X0 - 40.0, SLAB_TOP)
	p.facing = 1.0
	await frames(240)
	check(not vault2.broken and vault2.collision_layer == Layers.WORLD and p.global_position.x < X0, "a patrolling brute does not break the vault door either (x %.1f)" % p.global_position.x)
	await teardown(w2)


# --- loot ------------------------------------------------------------------------

func test_death_drops_creature_body() -> void:
	var w := make_world(false)
	var contents: Array = []
	for i in 2:
		var b: Brute = BRUTE_SCENE.instantiate()
		b.loot_seed = 12345
		w.root.add_child(b)
		b.global_position = Vector2(X0, SLAB_TOP)
		await frames(2)
		b.take_damage(10000.0, Vector2.RIGHT)
		var body: LootContainer = null
		for c in b.get_children():
			if c is LootContainer:
				body = c
		check(body != null and body.kind == LootContainer.Kind.CREATURE_BODY, "a dead brute leaves a creature body")
		var ids := PackedStringArray()
		var ok := true
		var table_ids := LootTable.BRUTE.map(func(r: Dictionary) -> StringName: return r.id)
		for s: ItemStack in body.inventory.items():
			ids.append("%s x%d" % [s.def.id, s.count])
			ok = ok and table_ids.has(s.def.id)
		check(ok and not ids.is_empty(), "its loot comes from the LootTable.BRUTE row, never a gun (%s)" % ", ".join(ids))
		contents.append(ids)
		b.queue_free()
		await frames(2)
	check(contents[0] == contents[1], "the same loot seed gives the same body")
	await teardown(w)


# --- spawns ----------------------------------------------------------------------

func cell_of(t: Vector2i) -> Vector2i:
	return Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H)


func test_same_seed_same_brutes() -> void:
	var all_equal := true
	var distinct := {}
	for seed in range(1, 41):
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, RoomLibrary.all())
		all_equal = all_equal and a.brutes == b.brutes
		distinct[str(a.brutes)] = true
	check(all_equal, "the same seed gives the same brute spawns (40 seeds)")
	check(distinct.size() >= 5, "different seeds give different brute spawns (%d distinct of 40)" % distinct.size())


func test_none_near_start_and_at_most_two() -> void:
	var none_near := true
	var at_most := true
	var some := 0
	var none := 0
	for seed in range(1, 41):
		var l := RoomLayout.assemble(seed, RoomLibrary.all())
		at_most = at_most and l.brutes.size() <= RoomLayout.BRUTES
		if l.brutes.is_empty():
			none += 1
		else:
			some += 1
		var from_start := l._distances(l.start)
		for t in l.brutes:
			var c := cell_of(t)
			if c == l.start or from_start[c] < RoomLayout.BRUTE_MIN_ROOMS:
				none_near = false
	check(at_most, "at most %d brutes per map (40 seeds)" % RoomLayout.BRUTES)
	check(none_near, "no brute in the start room or within %d rooms of it (40 seeds)" % (RoomLayout.BRUTE_MIN_ROOMS - 1))
	check(some >= 10 and none >= 3, "brutes are rare but real: %d of 40 maps have some, %d have none" % [some, none])


## Pool with every `b` marker blanked, to prove brutes are picked after (and without disturbing) every other pick.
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
			c.rows.append(row.replace("b", "."))
		out.append(c)
	return out


func test_earlier_picks_unchanged() -> void:
	var pool := stripped_pool()
	var same := true
	for seed in [3, 11, 42, 77, 1234]:
		var a := RoomLayout.assemble(seed, RoomLibrary.all())
		var b := RoomLayout.assemble(seed, pool)
		same = same and a.mobs == b.mobs and a.crawlers == b.crawlers and a.scavs == b.scavs and a.crates == b.crates and a.doors == b.doors and a.spitters == b.spitters
		same = same and b.brutes.is_empty()
	check(same, "gunner, crawler, scavenger, spitter, crate and door picks are the same with or without brute markers")


func test_guided_raid_has_no_brutes() -> void:
	var l := Level.fixed()
	l.brute_spawns = [Vector2(100, 100)]
	GuidedRaid.trim(l)
	check(l.brute_spawns.is_empty(), "the guided first raid clears every brute spawn")
	l.free()


func test_main_spawns_brutes() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(30)
	var level: Level = main.get("level")
	var found: Array[Brute] = []
	for n in main.get_children():
		if n is Brute:
			found.append(n)
	check(level != null and found.size() == level.brute_spawns.size(), "main spawns one brute per Level.brute_spawns (%d)" % found.size())
	for b in found:
		check(b.is_on_floor() and b.state != Mob.State.DEAD, "brute at %s stands on a walkable floor" % b.global_position)
		check(b.target == main.get_node("Player"), "spawned brute hunts the player")
	main.queue_free()
	await frames(2)
