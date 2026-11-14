extends SceneTree
## Windowed capture of a brute (#189) in a room, winding up its charge next to a broken door. Needs a display:
##   godot --path . -s tests/capture_brute.gd
## Saves test-results/brute-screenshot/screenshot.png (and screenshot-idle.png, the brute on patrol).

const MAIN_SCENE := preload("res://scenes/main.tscn")
const BRUTE_SCENE := preload("res://scenes/brute.tscn")

var _failures := 0


func _initialize() -> void:
	await process_frame
	var main: Node = MAIN_SCENE.instantiate()
	root.add_child(main)
	for i in 10:
		await process_frame
	var player: Player = main.get_node("Player")
	for c in main.get_children(): # the raid is dark and fogged: light the room so the capture shows the brute
		if c is FogOfWar:
			c.enabled = false
		if c is CanvasModulate:
			c.color = Color.WHITE
	var b: Brute = BRUTE_SCENE.instantiate()
	main.add_child(b)
	var side := open_side(player)
	b.global_position = player.global_position + Vector2(96 * side, 0)
	b.target = player
	b.patrol_speed = 0.0
	b.facing = -side
	for i in 10:
		await physics_frame
	save("screenshot-idle.png")
	b.state = Mob.State.FIGHT
	b.start_charge()
	for i in 14: # mid wind-up: red, trembling, warning bars
		await physics_frame
	check(b.is_telegraphing(), "the brute is mid wind-up for the capture")
	await process_frame
	save("screenshot.png")
	print("capture_brute: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func save(file: String) -> void:
	var dir := ProjectSettings.globalize_path("res://test-results/brute-screenshot")
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	check(img.save_png(dir + "/" + file) == OK, "saved test-results/brute-screenshot/%s (%dx%d)" % [file, img.get_width(), img.get_height()])


## +1 or -1: the side of the player with open air and a floor 96 px out (the raid map is random per run).
func open_side(player: Player) -> float:
	var space := player.get_world_2d().direct_space_state
	for s in [1.0, -1.0]:
		var from := player.global_position + Vector2(0, -20)
		var to := from + Vector2(130.0 * s, 0)
		var wall := PhysicsRayQueryParameters2D.create(from, to, Layers.WORLD)
		var foot := player.global_position + Vector2(96.0 * s, -4)
		var floor_q := PhysicsRayQueryParameters2D.create(foot, foot + Vector2(0, 12), Layers.WORLD | Layers.PLATFORM)
		if space.intersect_ray(wall).is_empty() and not space.intersect_ray(floor_q).is_empty():
			return s
	return 1.0
