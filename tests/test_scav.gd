extends SceneTree
## Headless Scavenger tests (#106) against a real Level and a real Player. Run: godot --headless --path . -s tests/test_scav.gd
## The scavenger is an armed human Mob: it takes cover, peeks out to fire its gun, retreats to reload, flees when low
## and carries a flashlight in dark raids. Runs under the real physics loop (await physics_frame). Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row (feet y = 1056)
const SEEDS := 20

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_scavenger_carries_a_pistol_or_smg_with_a_magazine()
	await test_cover_is_a_reachable_spot_with_a_wall_between_it_and_the_player()
	await test_cover_skips_spots_it_cannot_walk_to()
	await test_takes_cover_then_peeks_out_to_fire()
	await test_retreats_to_reload_when_the_magazine_is_empty()
	await test_flees_below_25_percent_hp()
	await test_does_not_flee_when_cornered()
	await test_hears_gunfire()
	await test_carries_a_flashlight_only_in_the_dark()
	await test_body_drops_its_gun_ammo_and_one_roll()
	test_maps_place_2_scavengers_on_m_spots_on_20_seeds()
	await test_main_spawns_2_scavengers()
	print("scav tests: %d checks, %d failed" % [_checks, _failures])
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
func make_world(player_at: Variant, dark := true) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	level.dark = dark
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


func spawn_scav(w: Dictionary, feet: Vector2, target: Player, gun := &"pistol") -> Scavenger:
	var s: Scavenger = SCAV_SCENE.instantiate()
	s.gun_id = gun
	w.root.add_child(s)
	s.global_position = feet
	s.target = target
	return s


## Solid tiles in the level (cells x0..x1, rows y0..y1), like a room's `#`.
func solid_tiles(w: Dictionary, x0: int, x1: int, y0: int, y1: int) -> void:
	var lv: Level = w.level
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			lv.set_cell(Vector2i(x, y), 0, Level.T_SOLID)


func clear_tiles(w: Dictionary, x0: int, x1: int, y0: int, y1: int) -> void:
	var lv: Level = w.level
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			lv.erase_cell(Vector2i(x, y))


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


## The overhang fixture: the player on a 2-tile ledge up-left (feet 1224, 896), a 1-tile slab over the ground floor
## from tile 86 to 95 at row 63 (2 tiles of headroom under it). From under the slab at tile 87 and beyond the slab
## hides the player; at tile 86 and west of it the player is in plain sight.
func overhang_world() -> Dictionary:
	var w := make_world(feet_on(76, 56))
	solid_tiles(w, 75, 76, 56, 56) # the player's ledge
	solid_tiles(w, 86, 95, 63, 63) # the overhang
	await frames(3)
	return w


# --- the gun --------------------------------------------------------------------

func test_scavenger_carries_a_pistol_or_smg_with_a_magazine() -> void:
	var w := make_world(null)
	var seen := {}
	for i in 12:
		var s: Scavenger = SCAV_SCENE.instantiate()
		s.loot_seed = LootTable.seed_for(42, 400 + i)
		w.root.add_child(s)
		seen[s.gun.id] = true
		check(s.gun.id in [&"pistol", &"smg"], "a scavenger's gun is a pistol or an SMG (%s)" % s.gun.id)
		check(s.rounds == s.gun.magazine_size and s.reserve > 0, "it starts with a full magazine and spare rounds")
	var forced := spawn_scav(w, feet_on(90, GROUND), null, &"smg")
	check(forced.gun.id == &"smg" and forced.rounds == 30, "a given gun id is the gun it carries (SMG, 30 rounds)")
	check(forced.max_hp == 60.0, "a scavenger has 60 HP, like a gunner")
	await teardown(w)


# --- cover ----------------------------------------------------------------------

func test_cover_is_a_reachable_spot_with_a_wall_between_it_and_the_player() -> void:
	var w := await overhang_world()
	var p: Player = w.player
	var s := spawn_scav(w, feet_on(84, GROUND), p)
	await frames(3)
	check(not sight_blocked(w, s.eye_global(), p.global_position + p.shoulder_local()), "fixture: the scavenger starts in the player's sight")
	var spot := s.cover_spot()
	check(spot.distance_to(feet_on(87, GROUND)) < 0.5, "cover is the nearest hidden spot under the overhang, tile 87 (got %s)" % spot)
	check(sight_blocked(w, spot + s.eye_offset, p.global_position + p.shoulder_local()), "a solid tile is between the cover spot and the player")
	await teardown(w)


## A 2-tile hole in the floor west of the scavenger: the pillar's cover beyond it cannot be walked to.
func test_cover_skips_spots_it_cannot_walk_to() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	solid_tiles(w, 84, 84, 63, 65) # a 3-tile pillar: tile 85 is hidden from the player
	clear_tiles(w, 87, 88, 66, 67) # a hole between it and the scavenger
	await frames(3)
	var s := spawn_scav(w, feet_on(90, GROUND), p)
	await frames(3)
	check(s.cover_spot() == Vector2.INF, "no cover when the only hidden spot is past a hole it cannot cross (got %s)" % s.cover_spot())
	solid_tiles(w, 87, 88, 66, 67) # fill the hole: now it can walk there
	await frames(3)
	check(s.cover_spot().distance_to(feet_on(85, GROUND)) < 0.5, "with the floor whole, the pillar's lee (tile 85) is its cover (got %s)" % s.cover_spot())
	await teardown(w)


func test_takes_cover_then_peeks_out_to_fire() -> void:
	var w := await overhang_world()
	var p: Player = w.player
	var sink: Array = []
	Sfx.sink = sink
	var s := spawn_scav(w, feet_on(84, GROUND), p)
	await frames(3)
	s.take_damage(1.0, Vector2.RIGHT, s.global_position) # shot from the west: it fights at once
	check(s.state == Mob.State.FIGHT, "a hit makes the scavenger fight (state %s)" % Mob.State.keys()[s.state])
	var in_cover := false
	for i in 90:
		await frames(1)
		if absf(s.global_position.x - feet_on(87, GROUND).x) < 3.0 and sight_blocked(w, s.eye_global(), p.global_position + p.shoulder_local()):
			in_cover = true
			break
	check(in_cover, "it moves into cover first (x %.0f)" % s.global_position.x)
	check(shots(sink).is_empty(), "it does not fire from cover")
	var fired_seen := false
	for i in 240:
		await frames(1)
		if not shots(sink).is_empty():
			fired_seen = not sight_blocked(w, s.eye_global(), p.global_position + p.shoulder_local())
			break
	check(not shots(sink).is_empty(), "it peeks out and fires")
	check(fired_seen, "it fires from a spot where it sees the player")
	await frames(20)
	var back := false
	for i in 120:
		await frames(1)
		if sight_blocked(w, s.eye_global(), p.global_position + p.shoulder_local()):
			back = true
			break
	check(back, "after a burst it ducks back into cover")
	for i in 600: # spread can miss a burst; over several peeks it hits
		if p.hp < p.max_hp:
			break
		await frames(1)
	check(p.hp < p.max_hp, "its bullets hurt the player (%d shots fired)" % shots(sink).size())
	await teardown(w)


func test_retreats_to_reload_when_the_magazine_is_empty() -> void:
	var w := await overhang_world()
	var p: Player = w.player
	var sink: Array = []
	Sfx.sink = sink
	var s := spawn_scav(w, feet_on(80, GROUND), p) # in the open, west of the overhang
	s.rounds = 1
	await frames(3)
	s.take_damage(1.0, Vector2.RIGHT, s.global_position)
	var fired_at := Vector2.INF
	for i in 300:
		await frames(1)
		if not shots(sink).is_empty():
			fired_at = s.global_position
			break
	check(shots(sink).size() == 1, "it fires its last round (got %d shots)" % shots(sink).size())
	await frames(1)
	check(s.rounds == 0 and s.tactic == Scavenger.Tactic.RELOAD, "an empty magazine sends it to reload (tactic %s)" % Scavenger.Tactic.keys()[s.tactic])
	var reserve_before := s.reserve
	await frames(45)
	check(s.global_position.x > fired_at.x + 8.0, "it retreats away from the player to reload (%.0f -> %.0f)" % [fired_at.x, s.global_position.x])
	check(sight_blocked(w, s.eye_global(), p.global_position + p.shoulder_local()), "it reloads out of the player's sight")
	check(shots(sink).size() == 1, "it does not fire while reloading")
	var reloaded := false
	for i in 180:
		await frames(1)
		if s.rounds > 0:
			reloaded = true
			break
	check(reloaded and s.rounds == s.gun.magazine_size, "the reload fills the magazine (%d)" % s.rounds)
	check(s.reserve == reserve_before - s.gun.magazine_size, "the rounds come out of its spare ammo")
	await teardown(w)


# --- fleeing --------------------------------------------------------------------

func test_flees_below_25_percent_hp() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	var sink: Array = []
	Sfx.sink = sink
	var s := spawn_scav(w, feet_on(88, GROUND), p)
	await frames(3)
	s.take_damage(40.0, Vector2.RIGHT, s.global_position) # 60 -> 20 HP: still above 25%
	check(s.state == Mob.State.FIGHT, "at 33%% HP it fights on (state %s)" % Mob.State.keys()[s.state])
	s.take_damage(6.0, Vector2.RIGHT, s.global_position) # 14 HP, under 15
	check(s.state == Mob.State.RETREAT, "below 25%% HP it flees (state %s)" % Mob.State.keys()[s.state])
	var start_x := s.global_position.x
	var shots_before := shots(sink).size()
	await frames(60)
	check(s.global_position.x > start_x + 60.0, "it runs away from the player (%.0f -> %.0f)" % [start_x, s.global_position.x])
	check(shots(sink).size() == shots_before, "it does not fire while fleeing")
	await teardown(w)


func test_does_not_flee_when_cornered() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	solid_tiles(w, 89, 89, 62, 65) # a wall right behind it
	await frames(3)
	var s := spawn_scav(w, feet_on(88, GROUND), p)
	await frames(3)
	s.take_damage(50.0, Vector2.RIGHT, s.global_position)
	check(s.state == Mob.State.FIGHT, "with a wall at its back it fights instead of fleeing (state %s)" % Mob.State.keys()[s.state])
	await teardown(w)


# --- senses ---------------------------------------------------------------------

func test_hears_gunfire() -> void:
	var w := make_world(feet_on(60, GROUND))
	var p: Player = w.player
	solid_tiles(w, 75, 75, 46, 65) # a full wall: no sight
	await frames(3)
	var s := spawn_scav(w, feet_on(84, GROUND), p)
	s.patrol_speed = 0.0
	s.facing = 1.0
	await frames(3)
	check(s.state == Mob.State.PATROL, "fixture: it has not noticed the hidden player")
	p.shot_fired.emit(Vector2.RIGHT)
	check(s.state == Mob.State.ALERT, "a gunshot it hears alerts it (state %s)" % Mob.State.keys()[s.state])
	check(s.facing < 0.0, "it turns toward the gunshot")
	var far := spawn_scav(w, feet_on(150, GROUND), p)
	far.patrol_speed = 0.0
	await frames(3)
	p.shot_fired.emit(Vector2.RIGHT)
	check(far.state == Mob.State.PATROL, "a scavenger out of earshot (1440 px) is not alerted")
	await teardown(w)


func test_carries_a_flashlight_only_in_the_dark() -> void:
	var w := make_world(feet_on(60, GROUND), true)
	var s := spawn_scav(w, feet_on(84, GROUND), w.player)
	s.facing = 1.0
	await frames(3)
	var light := s.flashlight()
	check(light != null and light.enabled, "in a dark raid it carries a lit flashlight")
	if light != null:
		check(light.get_parent() != s, "the light is not hidden with the fogged body: you spot it by its light")
		check(light.global_position.distance_to(s.global_position + Mob.SHOULDER) < 2.0, "the light shines from its shoulder")
		check(absf(angle_difference(light.global_rotation, 0.0)) < 0.01, "it points the way it faces")
	s.take_damage(100.0)
	await frames(2)
	check(light == null or not light.enabled, "a dead scavenger's light is off")
	await teardown(w)
	var lit := make_world(feet_on(60, GROUND), false)
	var s2 := spawn_scav(lit, feet_on(84, GROUND), lit.player)
	await frames(3)
	check(s2.flashlight() == null, "in a lit raid it carries no flashlight")
	await teardown(lit)


# --- loot -----------------------------------------------------------------------

func test_body_drops_its_gun_ammo_and_one_roll() -> void:
	var w := make_world(null)
	for gun in [&"pistol", &"smg"]:
		var s := spawn_scav(w, feet_on(90, GROUND), null, gun)
		s.loot_seed = 7
		await frames(2)
		s.take_damage(100.0)
		var bodies := s.get_children().filter(func(n: Node) -> bool: return n is LootContainer)
		check(bodies.size() == 1, "a dead scavenger leaves a lootable body")
		if bodies.size() != 1:
			continue
		var body: LootContainer = bodies[0]
		var items := body.inventory.items()
		var guns := items.filter(func(st: ItemStack) -> bool: return st.def.id == gun)
		check(guns.size() == 1, "the body holds the %s it used (%s)" % [gun, items.map(func(st: ItemStack) -> StringName: return st.def.id)])
		check(items.any(func(st: ItemStack) -> bool: return st.def.id == &"ammo" and st.count >= 10), "the body holds some ammo")
		check(items.size() == 3, "gun, ammo and one roll from the scavenger table (%d stacks)" % items.size())
		if guns.size() == 1 and guns[0].max_durability > 0.0:
			check(absf(guns[0].durability - guns[0].max_durability * 0.4) < 0.01, "the dropped gun is worn (40%)")
	var a := LootContainer.scav_body(11, &"smg")
	var b := LootContainer.scav_body(11, &"smg")
	var names := func(lc: LootContainer) -> Array: return lc.inventory.items().map(func(st: ItemStack) -> String: return "%s x%d" % [st.def.id, st.count])
	check(names.call(a) == names.call(b), "the same seed rolls the same scavenger body")
	a.free()
	b.free()
	await teardown(w)


# --- spawning -------------------------------------------------------------------

func test_maps_place_2_scavengers_on_m_spots_on_20_seeds() -> void:
	var ok_count := true
	var ok_marker := true
	var ok_start := true
	var ok_apart := true
	var ok_gunners := true
	for seed in SEEDS:
		var l := RoomLayout.assemble(seed, RoomLibrary.all())
		ok_count = ok_count and l.scavs.size() == 2
		ok_gunners = ok_gunners and l.mobs.size() == RoomLayout.GUNNERS
		for t in l.scavs:
			var cell := Vector2i(t.x / RoomChunk.W, t.y / RoomChunk.H)
			var room: RoomChunk = l.room_at_tile(t) # big rooms (#118): local coords from the room's origin
			var local := l.local_of_tile(t)
			ok_marker = ok_marker and room.at(local.x, local.y) == "m"
			ok_start = ok_start and cell != l.start
			ok_apart = ok_apart and not l.mobs.has(t)
		ok_apart = ok_apart and (l.scavs.size() < 2 or l.scavs[0] != l.scavs[1])
	check(ok_count, "every one of %d seeds places exactly 2 scavengers" % SEEDS)
	check(ok_marker, "scavengers stand on `m` markers")
	check(ok_start, "no scavenger is in the start room")
	check(ok_apart, "scavengers take spots no gunner uses, and not the same spot")
	check(ok_gunners, "the map still places %d gunners" % RoomLayout.GUNNERS)
	var a := RoomLayout.assemble(5, RoomLibrary.all())
	var b := RoomLayout.assemble(5, RoomLibrary.all())
	check(a.scavs == b.scavs, "the same seed places the same scavengers")


func test_main_spawns_2_scavengers() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(30)
	var scavs: Array[Scavenger] = []
	for n in main.get_children():
		if n is Scavenger:
			scavs.append(n)
	check(scavs.size() == 2, "main spawns 2 scavengers (got %d)" % scavs.size())
	for s in scavs:
		check(s.is_on_floor() and s.state != Mob.State.DEAD, "scavenger at %s stands on a floor" % s.global_position)
		check(s.target == main.get_node("Player"), "spawned scavenger hunts the player")
	main.queue_free()
	await frames(2)
