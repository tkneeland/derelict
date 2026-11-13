extends SceneTree
## Headless melee tests (#136) against a real fixed Level, a real Player and real mobs.
## Run: godot --headless --path . -s tests/test_melee.gd. Exits 1 on any failed check.
## Aim-dependent checks turn the player's physics off so the test owns aim_angle (the mouse drives it otherwise);
## the cooldown checks drive the real input loop.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row (feet y = 1056)

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_hit_in_range_deals_35_to_an_aware_mob()
	await test_backstab_deals_70_to_an_unaware_mob()
	await test_misses_beyond_range_and_behind()
	await test_wall_blocks_the_strike()
	await test_holding_swings_once_and_mashing_respects_the_cooldown()
	await test_melee_cancels_a_reload_and_works_with_an_empty_magazine()
	await test_melee_works_with_no_gun()
	await test_melee_kill_is_quiet_but_a_gunshot_is_not()
	await test_slash_sound_is_quiet_and_feedback_shows()
	await test_melee_key_is_c()
	print("melee tests: %d checks, %d failed" % [_checks, _failures])
	Input.flush_buffered_events()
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


## Real fixed Level + a real Player standing at `player_at`.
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
	var strikes: Array = []
	player.melee_struck.connect(func(t: Node, dmg: float, back: bool) -> void:
		strikes.append({"target": t, "damage": dmg, "backstab": back, "frame": Engine.get_physics_frames()}))
	await frames(3)
	return {"root": root_node, "level": level, "player": player, "strikes": strikes}


## The player stops simulating (so the test owns its aim) and aims along `angle`.
func hold_aim(p: Player, angle: float) -> void:
	p.set_physics_process(false)
	p.velocity = Vector2.ZERO
	p.aim_angle = angle


## A stationary gunner. target null: it never notices the player, so it stays on PATROL (unaware).
func spawn_mob(w: Dictionary, feet: Vector2, target: Player = null) -> Mob:
	var m: Mob = MOB_SCENE.instantiate()
	w.root.add_child(m)
	m.global_position = feet
	m.patrol_speed = 0.0
	m.target = target
	return m


func spawn_scav(w: Dictionary, feet: Vector2, target: Player) -> Scavenger:
	var s: Scavenger = SCAV_SCENE.instantiate()
	s.gun_id = &"pistol"
	w.root.add_child(s)
	s.global_position = feet
	s.patrol_speed = 0.0
	s.target = target
	return s


func solid_tiles(w: Dictionary, x0: int, x1: int, y0: int, y1: int) -> void:
	var lv: Level = w.level
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			lv.set_cell(Vector2i(x, y), 0, Level.T_SOLID)


func teardown(w: Dictionary) -> void:
	Input.action_release("melee")
	Input.action_release("reload")
	Input.action_release("fire")
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	CombatFeedback.reset()
	await frames(1)


## Start a swing and let its wind-up resolve without running the player's physics.
func swing(p: Player) -> bool:
	var ok := p.melee()
	p._update_melee(Player.MELEE_WINDUP + 0.01)
	return ok


# --- damage, range, arc ---------------------------------------------------------

func test_hit_in_range_deals_35_to_an_aware_mob() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	var m := spawn_mob(w, w.player.global_position + Vector2(20, 0))
	await frames(2)
	hold_aim(p, 0.0)
	m.state = Mob.State.FIGHT
	check(swing(p), "the swing starts")
	check(is_equal_approx(m.hp, 60.0 - 35.0), "a hit on a fighting mob deals 35 (hp %.1f)" % m.hp)
	m.hp = 60.0
	p._melee_cd = 0.0
	m.state = Mob.State.ALERT
	swing(p)
	check(is_equal_approx(m.hp, 60.0 - 35.0), "a hit on an alert mob deals 35, no backstab (hp %.1f)" % m.hp)
	await teardown(w)


func test_backstab_deals_70_to_an_unaware_mob() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	var m := spawn_mob(w, w.player.global_position + Vector2(20, 0))
	m.max_hp = 200.0
	await frames(2)
	m.hp = 200.0
	hold_aim(p, 0.0)
	check(m.state == Mob.State.PATROL, "fixture: the mob has not noticed the player")
	swing(p)
	check(is_equal_approx(m.hp, 200.0 - 70.0), "a backstab on an unaware mob deals 70 (hp %.1f)" % m.hp)
	var s: Dictionary = w.strikes.back()
	check(s.backstab and s.target == m, "the strike reports a backstab on that mob")
	check(m.state == Mob.State.FIGHT, "the stabbed mob now fights")
	await teardown(w)


func test_misses_beyond_range_and_behind() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	var far := spawn_mob(w, w.player.global_position + Vector2(40, 0))
	await frames(2)
	hold_aim(p, 0.0)
	swing(p)
	check(is_equal_approx(far.hp, 60.0), "a mob beyond reach (40 px) is missed (hp %.1f)" % far.hp)
	check(w.strikes.back().target == null, "the strike reports a miss")
	far.global_position = p.global_position + Vector2(-20, 0)
	p._melee_cd = 0.0
	swing(p)
	check(is_equal_approx(far.hp, 60.0), "a mob behind you is missed (hp %.1f)" % far.hp)
	p._melee_cd = 0.0
	p.aim_angle = PI
	swing(p)
	check(far.hp < 60.0, "turning to face it lands the hit (hp %.1f)" % far.hp)
	await teardown(w)


func test_wall_blocks_the_strike() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	var m := spawn_mob(w, w.player.global_position + Vector2(24, 0))
	await frames(2)
	solid_tiles(w, 61, 61, 60, 65) # a wall at x 976..992, between the player (968) and the mob (992)
	await frames(1)
	hold_aim(p, 0.0)
	swing(p)
	check(is_equal_approx(m.hp, 60.0), "a solid tile between blocks the strike (hp %.1f)" % m.hp)
	await teardown(w)


# --- cooldown (real input loop) -------------------------------------------------

func test_holding_swings_once_and_mashing_respects_the_cooldown() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var strikes: Array = w.strikes
	Input.action_press("melee")
	await frames(60) # 1 s held
	check(strikes.size() == 1, "holding C swings once (got %d)" % strikes.size())
	Input.action_release("melee")
	await frames(30)
	strikes.clear()
	for i in 30: # mash: a fresh press every other frame for 1 s
		Input.action_press("melee")
		await frames(1)
		Input.action_release("melee")
		await frames(1)
	await frames(10)
	check(strikes.size() >= 2 and strikes.size() <= 3, "mashing for 1 s swings 2-3 times (got %d)" % strikes.size())
	var min_gap := 1000
	for i in range(1, strikes.size()):
		min_gap = mini(min_gap, int(strikes[i].frame) - int(strikes[i - 1].frame))
	check(min_gap >= int(Player.MELEE_COOLDOWN * 60.0) - 1,
		"swings are at least 0.45 s apart (closest %d frames)" % min_gap)
	await teardown(w)


# --- reload, empty magazine, no gun ---------------------------------------------

func test_melee_cancels_a_reload_and_works_with_an_empty_magazine() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	var inv := Inventory.new()
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), 60))
	p.inventory = inv
	p.ammo = 0
	var m := spawn_mob(w, w.player.global_position + Vector2(20, 0))
	Input.action_press("reload")
	await frames(3)
	Input.action_release("reload")
	check(p.reloading, "fixture: a reload is under way")
	hold_aim(p, 0.0)
	swing(p)
	check(not p.reloading and p.reload_progress == 0.0, "the swing cancels the reload")
	check(p.ammo == 0 and p.reserve_ammo() == 60, "the cancelled reload took no ammo (mag %d, reserve %d)" % [p.ammo, p.reserve_ammo()])
	check(m.hp < 60.0, "with an empty magazine the slash still lands (hp %.1f)" % m.hp)
	await teardown(w)


func test_melee_works_with_no_gun() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	p.equip([])
	var m := spawn_mob(w, w.player.global_position + Vector2(20, 0))
	await frames(2)
	m.state = Mob.State.FIGHT
	hold_aim(p, 0.0)
	check(p.gun == null, "fixture: no gun in hand")
	swing(p)
	check(is_equal_approx(m.hp, 25.0), "the slash lands with no gun (hp %.1f)" % m.hp)
	await teardown(w)


# --- sound ----------------------------------------------------------------------

func test_melee_kill_is_quiet_but_a_gunshot_is_not() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	solid_tiles(w, 66, 66, 46, 65) # a full wall: the scavenger cannot see the player
	var victim := spawn_mob(w, p.global_position + Vector2(20, 0))
	var close := spawn_mob(w, p.global_position + Vector2(-40, 0))
	var scav := spawn_scav(w, p.global_position + Vector2(20 + 200, 0), p)
	await frames(3)
	hold_aim(p, 0.0)
	check(scav.state == Mob.State.PATROL, "fixture: the scavenger has not noticed the hidden player")
	check(close.state == Mob.State.PATROL, "fixture: the mob behind the player is on patrol")
	swing(p)
	check(victim.state == Mob.State.DEAD, "the backstab (70) kills the 60 HP gunner")
	await frames(3)
	check(scav.state == Mob.State.PATROL,
		"a melee kill does not alert a scavenger 200 px away (state %s)" % Mob.State.keys()[scav.state])
	check(close.state == Mob.State.ALERT, "a mob within 48 px hears the slash (state %s)" % Mob.State.keys()[close.state])
	p.shot_fired.emit(Vector2.RIGHT) # a gunshot from the same spot
	check(scav.state == Mob.State.ALERT,
		"a gunshot at the same spot alerts it (state %s)" % Mob.State.keys()[scav.state])
	await teardown(w)


func test_slash_sound_is_quiet_and_feedback_shows() -> void:
	var w := await make_world(feet_on(60, GROUND))
	var p: Player = w.player
	var m := spawn_mob(w, w.player.global_position + Vector2(20, 0))
	await frames(2)
	m.state = Mob.State.FIGHT
	hold_aim(p, 0.0)
	Sfx.sink = []
	CombatFeedback.reset()
	swing(p)
	var slash: Array = (Sfx.sink as Array).filter(func(e: Dictionary) -> bool: return e.name == &"melee_slash")
	check(slash.size() == 1, "the swing plays melee_slash once")
	check(slash.size() == 1 and not slash[0].positional and float(slash[0].volume_db) <= -10.0,
		"the slash plays at least 10 dB under 0 dB, like movement sounds")
	check(Sfx.stream(&"melee_slash") != null, "the melee_slash sound file exists")
	check(CombatFeedback.hit_marker_active(), "a melee hit shows the hit marker")
	check(p._slash_left > 0.0, "the slash arc is drawn after the strike")
	var shots: Array = (Sfx.sink as Array).filter(func(e: Dictionary) -> bool: return e.name == &"shot")
	check(shots.is_empty() and p.ammo == p.gun.magazine_size, "melee fires no shot and uses no ammo")
	await teardown(w)


func test_melee_key_is_c() -> void:
	var keys := []
	for e in InputMap.action_get_events(&"melee"):
		if e is InputEventKey:
			keys.append(e.physical_keycode)
	check(keys == [KEY_C], "the melee action is bound to C (got %s)" % [keys])
