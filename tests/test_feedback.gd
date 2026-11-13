extends SceneTree
## Headless combat-feedback tests (#31). Run: godot --headless --path . -s tests/test_feedback.gd
## Drives the real Player / Dummy / Projectile / FogOfWar. Feedback is presentation only. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const DUMMY_SCENE := preload("res://scenes/dummy.tscn")
const TILE := 16
const TEST_SETTINGS := "user://test_feedback_settings.cfg"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	CombatFeedback.settings_path = TEST_SETTINGS # never touch the player's real settings
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	await test_player_bullet_hit_shows_marker_and_number()
	await test_kill_shows_kill_marker_and_yellow_number()
	await test_hit_out_of_sight_shows_no_number()
	await test_non_player_bullet_shows_nothing()
	await test_numbers_escape_the_darkness_tint()
	await test_lit_level_numbers_stay_in_the_world()
	await test_markers_expire()
	await test_player_damage_raises_vignette_and_shake()
	await test_casing_cap()
	test_shake_toggle_persists()
	print("feedback tests: %d checks, %d failed" % [_checks, _failures])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


func frames(n: int) -> void:
	for i in n:
		await physics_frame
	await process_frame


## Level + real Player + FogOfWar under a fresh root. Player at (80, 22): same fixtures as test_sfx / test_fog.
func make_world() -> Dictionary:
	CombatFeedback.reset()
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = feet_on(80, 22)
	var fog := FogOfWar.new()
	fog.setup(level, player, null)
	root_node.add_child(fog)
	await frames(2)
	return {"root": root_node, "player": player}


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	r.get_parent().remove_child(r)
	r.free()


func shoot(w: Dictionary, shooter: Node, dmg: float) -> void:
	var b := Projectile.new()
	b.setup(Vector2(1150, 337), Vector2(1150, 337), Vector2.RIGHT * 950.0, dmg, [])
	b.shooter = shooter
	w.root.add_child(b)
	await frames(6)


func spawn_dummy(w: Dictionary, feet: Vector2) -> Dummy:
	var d: Dummy = DUMMY_SCENE.instantiate()
	w.root.add_child(d)
	d.global_position = feet
	return d


func numbers(w: Dictionary) -> Array:
	return w.root.get_children().filter(func(n: Node) -> bool: return n is Fx and (n as Fx).kind == Fx.Kind.NUMBER)


func test_player_bullet_hit_shows_marker_and_number() -> void:
	var w := await make_world()
	var d := spawn_dummy(w, feet_on(74, 22))
	await frames(3)
	await shoot(w, w.player, 10.0)
	check(d.hp < d.max_hp, "fixture: the bullet hit the dummy")
	check(CombatFeedback.hit_marker_active() and not CombatFeedback.kill_marker_active(), "a player bullet hit shows the hit marker")
	var n := numbers(w)
	check(n.size() == 1, "a player bullet hit spawns exactly one damage number (got %d)" % n.size())
	if n.size() == 1:
		check((n[0] as Fx).text == "10" and (n[0] as Fx).color == Color.WHITE, "the number reads the damage, in white")
	teardown(w)


func test_kill_shows_kill_marker_and_yellow_number() -> void:
	var w := await make_world()
	var d := spawn_dummy(w, feet_on(74, 22))
	await frames(3)
	await shoot(w, w.player, 1000.0)
	check(CombatFeedback.kill_marker_active(), "a killing player bullet shows the kill marker")
	var n := numbers(w)
	check(n.size() == 1 and (n[0] as Fx).color == Color.YELLOW, "the kill number is yellow")
	check(not is_instance_valid(d) or d.is_queued_for_deletion(), "fixture: the dummy died")
	teardown(w)


func test_hit_out_of_sight_shows_no_number() -> void:
	var w := await make_world()
	var d := spawn_dummy(w, feet_on(94, 22)) # behind the cover block
	await frames(3)
	var at := Vector2(1470, 280)
	check(not FogOfWar.point_in_sight(at), "fixture: the hit point is out of sight")
	CombatFeedback.on_hit(d, at, 10.0, false, w.player)
	check(numbers(w).is_empty(), "a hit out of line of sight shows no number")
	check(CombatFeedback.hit_marker_active(), "the crosshair marker still shows for an unseen hit")
	teardown(w)


func all_numbers(w: Dictionary) -> Array:
	return w.root.find_children("*", "Fx", true, false).filter(func(n: Node) -> bool: return (n as Fx).kind == Fx.Kind.NUMBER)


func test_numbers_escape_the_darkness_tint() -> void:
	var w := await make_world()
	var tint := Darkness.apply(w.root, w.root.get_node("Level") as Level)
	var d := spawn_dummy(w, feet_on(74, 22))
	await frames(3)
	await shoot(w, w.player, 10.0)
	check(d.hp < d.max_hp, "fixture: the bullet hit the dummy")
	var n := all_numbers(w)
	check(n.size() == 1, "the damage number still spawns in a dark raid (got %d)" % n.size())
	if n.size() == 1:
		var f := n[0] as Fx
		check(f.get_canvas() != tint.get_canvas(), "the number is drawn outside the CanvasModulate's canvas")
		check(f.is_in_group(FogOfWar.GROUP), "the number is still registered with the fog (hidden out of sight)")
		check(f.text == "10" and f.color == Color.WHITE, "it still reads the damage in white")
		check(f.global_position.distance_to(d.global_position + Vector2(0, -8)) < 40.0, "it stays in world space over the target (%s)" % f.global_position)
	var d2 := spawn_dummy(w, feet_on(94, 22)) # behind the cover block
	await frames(3)
	var at := Vector2(1470, 280)
	var before := all_numbers(w).size()
	CombatFeedback.on_hit(d2, at, 10.0, false, w.player)
	check(all_numbers(w).size() == before, "a hit out of sight still shows no number in the dark")
	teardown(w)


func test_lit_level_numbers_stay_in_the_world() -> void:
	var w := await make_world()
	var d := spawn_dummy(w, feet_on(74, 22))
	await frames(3)
	await shoot(w, w.player, 10.0)
	var n := all_numbers(w)
	check(n.size() == 1 and n[0].get_parent() == w.root, "without darkness the number is a plain child of the world")
	teardown(w)


func test_non_player_bullet_shows_nothing() -> void:
	var w := await make_world()
	var d := spawn_dummy(w, feet_on(74, 22))
	await frames(3)
	var mob := Node2D.new()
	w.root.add_child(mob)
	await shoot(w, mob, 10.0)
	check(d.hp < d.max_hp, "fixture: the mob bullet hit the dummy")
	check(not CombatFeedback.hit_marker_active() and not CombatFeedback.kill_marker_active(), "a non-player bullet shows no marker")
	check(numbers(w).is_empty(), "a non-player bullet shows no number")
	teardown(w)


func test_markers_expire() -> void:
	CombatFeedback.reset()
	CombatFeedback.on_hit(null, Vector2.ZERO, 5.0, false, null) # no shooter: nothing
	check(not CombatFeedback.hit_marker_active(), "a hit with no shooter shows nothing")
	CombatFeedback.show_hit(false)
	CombatFeedback.tick(0.16)
	check(not CombatFeedback.hit_marker_active(), "the hit marker is gone after 0.15 s")
	CombatFeedback.show_hit(true)
	CombatFeedback.tick(0.2)
	check(CombatFeedback.kill_marker_active(), "the kill marker is still up at 0.2 s")
	CombatFeedback.tick(0.11)
	check(not CombatFeedback.kill_marker_active(), "the kill marker is gone after 0.3 s")


func test_player_damage_raises_vignette_and_shake() -> void:
	var w := await make_world()
	var cam := GameCamera.new()
	w.root.add_child(cam)
	CombatFeedback.shake_enabled = true
	CombatFeedback.watch_player(w.player, cam)
	check(CombatFeedback.vignette_alpha() == 0.0 and cam.current_shake() == 0.0, "fixture: calm to start")
	w.player.take_damage(10.0)
	check(is_equal_approx(CombatFeedback.vignette_alpha(), 0.2), "10 damage gives a 0.2 vignette (got %.3f)" % CombatFeedback.vignette_alpha())
	check(cam.current_shake() == 4.0, "taking damage shakes the camera by 4.0 (got %.2f)" % cam.current_shake())
	CombatFeedback.tick(0.175)
	check(is_equal_approx(CombatFeedback.vignette_alpha(), 0.1), "the vignette fades linearly over 0.35 s (got %.3f)" % CombatFeedback.vignette_alpha())
	CombatFeedback.tick(0.2)
	check(CombatFeedback.vignette_alpha() == 0.0, "the vignette is gone after 0.35 s")
	w.player.take_damage(90.0)
	check(is_equal_approx(CombatFeedback.vignette_alpha(), 0.4), "the vignette alpha caps at 0.4")
	# With shake off: vignette still shows, camera stays still.
	var cam2 := GameCamera.new()
	w.root.add_child(cam2)
	CombatFeedback.shake_enabled = false
	CombatFeedback.shake(cam2, 4.0)
	check(cam2.current_shake() == 0.0, "with shake off nothing shakes the camera")
	CombatFeedback.shake_enabled = true
	teardown(w)


func test_casing_cap() -> void:
	var w := await make_world()
	for i in 45:
		CombatFeedback.eject_casing(w.root, Vector2(1000, 300), 1)
	check(CombatFeedback.casing_count() == 30, "casings are capped at 30 alive (got %d)" % CombatFeedback.casing_count())
	var c: Node = w.root.get_children().filter(func(n: Node) -> bool: return n is Casing and not n.is_queued_for_deletion())[0]
	check(c.is_in_group(FogOfWar.GROUP), "casings register with the fog")
	await create_timer(0.9).timeout
	check(CombatFeedback.casing_count() == 0, "casings are gone after 0.8 s (got %d)" % CombatFeedback.casing_count())
	# The player ejects one per shot.
	w.player.equip([GunRegistry.get_def(&"smg")])
	w.player.ammo = 5
	Input.action_press(&"fire")
	await frames(4)
	Input.action_release(&"fire")
	check(CombatFeedback.casing_count() >= 1, "firing ejects a casing")
	teardown(w)


func test_shake_toggle_persists() -> void:
	CombatFeedback.shake_enabled = true
	check(InputMap.has_action(&"toggle_shake"), "toggle_shake is in the input map")
	var now := CombatFeedback.toggle_shake()
	check(not now and not CombatFeedback.shake_enabled, "toggling turns shake off")
	var cfg := ConfigFile.new()
	check(cfg.load(TEST_SETTINGS) == OK and cfg.get_value("video", "screen_shake", true) == false, "[video] screen_shake is saved as false")
	CombatFeedback.shake_enabled = true
	CombatFeedback.load_settings()
	check(not CombatFeedback.shake_enabled, "load_settings restores shake off")
	CombatFeedback.toggle_shake()
	CombatFeedback.shake_enabled = false
	CombatFeedback.load_settings()
	check(CombatFeedback.shake_enabled, "toggling back on persists too")
