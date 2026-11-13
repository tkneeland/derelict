extends SceneTree
## Headless mouse-capture tests. Run: godot --headless --path . -s tests/test_mouse_capture.gd
## Events go through Input.parse_input_event so they reach Player._input like real ones; we check the
## MouseCapture state and Player behaviour, not the OS mouse mode.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_esc_releases()
	await test_no_shot_while_released()
	await test_recapture_click_does_not_fire()
	await test_later_click_fires()
	await test_focus_out_releases()
	test_trigger_live()
	await test_released_after_raid_end()
	await test_released_on_stash_screen()
	print("mouse capture tests: %d checks, %d failed" % [_checks, _failures])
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


func make_world() -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	player.name = "Player"
	root_node.add_child(level)
	root_node.add_child(player)
	root_node.add_child(raid)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	MouseCapture.reset()
	return {"root": root_node, "player": player, "raid": raid}


func teardown(w: Dictionary) -> void:
	Input.action_release("fire")
	w.root.queue_free()
	MouseCapture.reset()


func press_esc() -> void:
	var e := InputEventAction.new()
	e.action = "ui_cancel"
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func click(pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func test_esc_releases() -> void:
	var w := make_world()
	await frames(2)
	check(MouseCapture.captured, "cursor starts captured")
	press_esc()
	await frames(1)
	check(not MouseCapture.captured, "Esc releases the cursor")
	teardown(w)
	await frames(1)


func test_no_shot_while_released() -> void:
	var w := make_world()
	var p: Player = w.player
	await frames(2)
	var before := p.ammo
	press_esc()
	await frames(1)
	Input.action_press("fire")
	await frames(10)
	check(p.ammo == before, "no shot while the cursor is released")
	teardown(w)
	await frames(1)


func test_recapture_click_does_not_fire() -> void:
	var w := make_world()
	var p: Player = w.player
	await frames(2)
	var before := p.ammo
	press_esc()
	await frames(1)
	click(true)
	await frames(10) # click still held
	check(MouseCapture.captured, "left click recaptures the cursor")
	check(p.ammo == before, "the recapture click does not fire, even held")
	click(false)
	await frames(2)
	teardown(w)
	await frames(1)


func test_later_click_fires() -> void:
	var w := make_world()
	var p: Player = w.player
	await frames(2)
	var before := p.ammo
	press_esc()
	await frames(1)
	click(true)
	await frames(3)
	click(false)
	await frames(3)
	click(true)
	await frames(3)
	check(p.ammo < before, "a later click fires")
	click(false)
	teardown(w)
	await frames(1)


func test_focus_out_releases() -> void:
	var w := make_world()
	var p: Player = w.player
	await frames(2)
	p.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not MouseCapture.captured, "focus-out releases the cursor")
	teardown(w)
	await frames(1)


func test_trigger_live() -> void:
	MouseCapture.reset()
	check(MouseCapture.trigger_live(), "trigger is live while captured")
	MouseCapture.release()
	check(not MouseCapture.trigger_live(), "trigger is dead while released (no empty click)")
	MouseCapture.recapture()
	check(not MouseCapture.trigger_live(), "the recapture click is not a trigger pull (no empty click)")
	MouseCapture.reset()


func visible_cursor() -> bool:
	return not MouseCapture.captured and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE


func test_released_after_raid_end() -> void:
	for case in [["extract", Raid.Outcome.EXTRACTED], ["death", Raid.Outcome.KIA], ["MIA", Raid.Outcome.MIA]]:
		var w := make_world()
		await frames(2)
		check(MouseCapture.captured, "%s: cursor captured during the raid" % case[0])
		w.raid._end(case[1])
		check(visible_cursor(), "%s: OS cursor visible on the result screen" % case[0])
		teardown(w)
		paused = false
		await frames(1)


func test_released_on_stash_screen() -> void:
	MouseCapture.reset()
	var screen: Control = load("res://scenes/stash_screen.tscn").instantiate()
	root.add_child(screen)
	await frames(1)
	check(visible_cursor(), "OS cursor visible on the stash screen")
	screen.queue_free()
	await frames(1)
	MouseCapture.reset()
