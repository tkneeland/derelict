extends SceneTree
## Windowed capture for readable world labels (#181). Needs a display (lights only render in a real window):
##   godot --path . -s tests/capture_labels.gd -- before   (or: after, or lit for a lit level)
## Builds the fixed level dark, with a vault door the player cannot open (no card) and a power switch beside it, the
## flashlight aimed away so both sit in the ambient dark, then presses E at the door and saves
## test-results/labels-<mode>/screenshot.png. Prints the brightest luma over the "LOCKED" label rect; run with
## `after` it fails unless that text is bright (a full-brightness label, not one dimmed by the CanvasModulate).

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16
const GROUND := 66
const DOOR_COL := 56

var _failures := 0


func _initialize() -> void:
	await process_frame
	var mode := "after"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	var host := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	host.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	player.inventory = Inventory.new(10, 6)
	host.add_child(player)
	root.add_child(host)
	player.global_position = Vector2((DOOR_COL - 2) * TILE + 8, GROUND * TILE)
	player.set_physics_process(false)
	player.set_process(false)
	player.aim_angle = PI # west, away from the door
	var door := VaultDoor.new()
	host.add_child(door)
	door.global_position = Vector2(DOOR_COL * TILE + 8, GROUND * TILE)
	var sw := PowerSwitch.new()
	host.add_child(sw)
	sw.global_position = Vector2((DOOR_COL - 5) * TILE + 8, GROUND * TILE)
	var cam := Camera2D.new()
	host.add_child(cam)
	cam.global_position = Vector2((DOOR_COL - 2) * TILE, GROUND * TILE - 40)
	cam.make_current()
	level.dark = mode != "lit"
	var tint := Darkness.apply(host, level)
	player.add_child(Flashlight.new())
	await _settle(5)
	sw._on_body(player, true) # the player is next to the switch: "[E] POWER" shows
	door.interact(player, [])
	await _settle(20)
	var dir := ProjectSettings.globalize_path("res://test-results/labels-" + mode)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	check(img.save_png(dir + "/screenshot.png") == OK, "saved test-results/labels-%s/screenshot.png (%dx%d)" % [mode, img.get_width(), img.get_height()])
	var xf := Transform2D().scaled(Vector2.ONE * img.get_width() / root.get_visible_rect().size.x) * root.canvas_transform
	var rect := Rect2(door.global_position + Vector2(-60, -VaultDoor.SIZE.y - 16), Vector2(120, 12))
	var peak := _peak_luma(img, xf, rect)
	var prompt_peak := _peak_luma(img, xf, Rect2(sw.global_position + Vector2(-26, -40), Vector2(60, 12)))
	print("labels-%s: locked label peak luma %.3f, [E] POWER peak luma %.3f, tint %s" % [mode, peak, prompt_peak, tint.color if tint != null else "lit"])
	if mode == "after":
		check(peak > 0.35, "the LOCKED label is drawn at full brightness in the dark (peak %.3f)" % peak)
		check(prompt_peak > 0.6, "the [E] POWER prompt is drawn at full brightness in the dark (peak %.3f)" % prompt_peak)
	host.queue_free()
	await _settle(3)
	print("capture_labels: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _settle(n: int) -> void:
	for i in n:
		await process_frame


func _peak_luma(img: Image, xf: Transform2D, world_rect: Rect2) -> float:
	var peak := 0.0
	var a := xf * world_rect.position
	var b := xf * world_rect.end
	for y in range(maxi(int(a.y), 0), mini(int(b.y), img.get_height())):
		for x in range(maxi(int(a.x), 0), mini(int(b.x), img.get_width())):
			peak = maxf(peak, img.get_pixel(x, y).get_luminance())
	return peak
