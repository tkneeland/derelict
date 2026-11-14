extends SceneTree
## Windowed capture for the quick-use keys (#182): the HUD cells and an open Heal wheel. Needs a display:
##   godot --path . -s tests/capture_quick_keys.gd
## Saves test-results/quick-keys-hud/screenshot.png and test-results/quick-keys-wheel/screenshot.png.

const MAIN_SCENE := preload("res://scenes/main.tscn")

var _failures := 0


func _initialize() -> void:
	await process_frame
	var main: Node = MAIN_SCENE.instantiate()
	root.add_child(main)
	for i in 5:
		await process_frame
	var player: Player = main.get_node("Player")
	for id in [&"bandage", &"medkit", &"frag"]:
		player.inventory.auto_place(ItemStack.new(ItemRegistry.get_def(id)))
	player.hp = 40.0
	for i in 30:
		await process_frame
	save("quick-keys-hud")
	Input.action_press("use_med")
	for i in 40:
		await physics_frame
	var e := InputEventMouseMotion.new()
	e.position = Vector2(100, 100)
	e.relative = Vector2.from_angle(-PI / 2.0 + TAU / 3.0) * 60.0
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	for i in 10:
		await process_frame
	check(player.quick.is_open() and player.quick.highlight == 1, "the Heal wheel is open with the bandage lit")
	save("quick-keys-wheel")
	Input.action_release("use_med")
	print("capture_quick_keys: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func save(dir_name: String) -> void:
	var dir := ProjectSettings.globalize_path("res://test-results/" + dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	check(img.save_png(dir + "/screenshot.png") == OK, "saved test-results/%s/screenshot.png" % dir_name)
