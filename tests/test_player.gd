extends SceneTree
## Headless Player tests against a real Level. Run: godot --headless --path . -s tests/test_player.gd
## Players run under the real physics loop (await physics_frame); inputs go through the Input singleton.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAIN_SCENE := preload("res://scenes/main.tscn")
const T := Level.TILE
const LADDER_COL := 96 # ground-storey ladder, rows 44..65; floor top at row 66

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_debug_weight_keys_gated()
	await test_debug_raid_keys_gated()
	await test_hud_hides_debug_readouts()
	await test_collider_is_per_instance()
	await test_ladder_grab_needs_headroom()
	await test_ladder_snap_respects_collision()
	await test_auto_reload_after_last_round()
	print("player tests: %d checks, %d failed" % [_checks, _failures])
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


func action_event(action: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


## Real Level + one Player standing at (x, feet y). Returns {root, level, player}.
func make_world(x: float, y: float) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.new()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(x, y)
	return {"root": root_node, "level": level, "player": player}


func teardown(w: Dictionary) -> void:
	Input.action_release("move_up")
	Input.action_release("move_down")
	Input.action_release("fire")
	Player.debug_enabled = OS.is_debug_build()
	w.root.queue_free()


func test_debug_weight_keys_gated() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var p: Player = w.player
	Player.debug_enabled = false
	p._unhandled_input(action_event("weight_up"))
	check(p.weight == 0.0, "weight_up is inert when the debug gate is off")
	Player.debug_enabled = true
	p._unhandled_input(action_event("weight_up"))
	check(p.weight > 0.0, "weight_up works when the debug gate is on")
	Player.debug_enabled = false
	var before := p.weight
	p._unhandled_input(action_event("weight_down"))
	check(p.weight == before, "weight_down is inert when the debug gate is off")
	teardown(w)
	await frames(1)


func test_debug_raid_keys_gated() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var raid := Raid.new()
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	w.root.add_child(raid)
	var p: Player = w.player
	Player.debug_enabled = false
	raid._unhandled_input(action_event("debug_damage"))
	raid._unhandled_input(action_event("debug_short_timer"))
	check(p.hp == p.max_hp, "debug hurt key is inert when the gate is off")
	check(raid.time_left > raid.debug_short_time, "debug short-timer key is inert when the gate is off")
	Player.debug_enabled = true
	raid._unhandled_input(action_event("debug_damage"))
	check(p.hp < p.max_hp, "debug hurt key works when the gate is on")
	teardown(w)
	await frames(1)


func test_hud_hides_debug_readouts() -> void:
	var main: Node = MAIN_SCENE.instantiate()
	root.add_child(main)
	await frames(2)
	var hud: CanvasLayer = main.get_node("HUD")
	var label: Label = main.get_node("HUD/Label")
	Player.debug_enabled = false
	hud._process(0.0)
	check(label.text.contains("HP") and label.text.contains("[ammo"), "HUD keeps HP and ammo with the gate off")
	check(not label.text.contains("A/D run"), "HUD hides the controls hint with the gate off")
	check(label.text.contains("WEIGHT"), "HUD keeps the plain WEIGHT readout with the gate off")
	check(not label.text.contains("jump x") and not label.text.contains("climb x"), "HUD hides the jump/climb multipliers with the gate off")
	check(not label.text.contains("debug:"), "HUD hides the debug key hint with the gate off")
	Player.debug_enabled = true
	hud._process(0.0)
	check(label.text.contains("A/D run") and label.text.contains("jump x"), "HUD shows hints and weight readout with the gate on")
	Player.debug_enabled = OS.is_debug_build()
	main.queue_free()
	await frames(1)


func test_collider_is_per_instance() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var a: Player = w.player
	var b: Player = PLAYER_SCENE.instantiate()
	b.level_path = NodePath("../Level")
	w.root.add_child(b)
	b.global_position = Vector2(30 * T, 3 * T) # mid-air for the whole test, so it cannot crouch
	var shape_a: RectangleShape2D = a.get_node("CollisionShape2D").shape
	var shape_b: RectangleShape2D = b.get_node("CollisionShape2D").shape
	shape_a.size = Vector2(4, 4)
	check(shape_b.size == Player.STAND_SIZE, "resizing one player's shape leaves another's untouched")
	shape_a.size = Player.STAND_SIZE
	await frames(5) # a settles on the floor
	Input.action_press("move_down")
	await frames(3)
	check(a.crouching, "grounded player crouches")
	check(not b.crouching, "airborne player does not crouch")
	check(shape_a.size == Player.CROUCH_SIZE and shape_b.size == Player.STAND_SIZE, "crouching one player does not shrink another's collider")
	teardown(w)
	await frames(1)


## Crouches on the foot of the ground-storey ladder, then holds W. Returns the player (world in meta "w").
func crouch_then_climb(ceiling: bool) -> Dictionary:
	var w := make_world(LADDER_COL * T + 8, 66 * T)
	var p: Player = w.player
	if ceiling:
		# Replace the ladder cell two rows up with solid: a crouched player fits under it, a standing one does not.
		w.level.set_cell(Vector2i(LADDER_COL, 64), 0, Level.T_SOLID)
	await frames(3)
	Input.action_press("move_down")
	await frames(3)
	Input.action_release("move_down")
	Input.action_press("move_up")
	await frames(3)
	return w


func test_ladder_grab_needs_headroom() -> void:
	var w := await crouch_then_climb(false)
	check(w.player.on_ladder, "control: crouched player with headroom grabs the ladder")
	teardown(w)
	await frames(1)
	w = await crouch_then_climb(true)
	var p: Player = w.player
	check(p.crouching, "crouched player under a ceiling stays crouched")
	check(not p.on_ladder, "no ladder grab into a ceiling")
	var embedded := p.test_move(p.global_transform, Vector2.ZERO)
	check(not embedded, "player is not embedded in the ceiling")
	teardown(w)
	await frames(1)


func test_ladder_snap_respects_collision() -> void:
	var cx := LADDER_COL * T + 8.0
	var w := make_world(cx - 6.0, 66 * T) # inside the ladder column, off its centre line
	# A thin wall just right of the player (1px gap) that the snap to the ladder centre would cross.
	var wall := StaticBody2D.new()
	wall.collision_layer = Player.MASK_WORLD
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(4, 300)
	shape.shape = rect
	wall.add_child(shape)
	w.root.add_child(wall)
	wall.global_position = Vector2(cx + 3.0, 66 * T - 100.0)
	var p: Player = w.player
	await frames(3)
	Input.action_press("move_up")
	await frames(8)
	check(p.on_ladder, "player grabbed the ladder")
	check(p.global_position.x < cx - 0.5, "ladder snap stops at the wall instead of crossing it")
	check(not p.test_move(p.global_transform, Vector2.ZERO), "ladder snap does not embed the player in the wall")
	teardown(w)
	await frames(1)


func test_auto_reload_after_last_round() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var p: Player = w.player
	await frames(2)
	p.ammo = 1
	Input.action_press("fire")
	await frames(1)
	Input.action_release("fire")
	check(p.ammo == 0, "last round was fired")
	check(p.reloading, "magazine starts reloading as soon as it empties, without another trigger pull")
	await frames(int(p.gun.reload_time * 60.0) + 6)
	check(not p.reloading and p.ammo == p.gun.magazine_size, "reload completes and refills the magazine")
	teardown(w)
	await frames(1)
