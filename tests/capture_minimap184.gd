extends SceneTree
## Windowed minimap bounds capture (#184). Needs a display:
##   godot --path . -s tests/capture_minimap184.gd
## Saves test-results/minimap184-bottom/screenshot.png (player at the bottom of a real stage, whole map shown)
## and test-results/minimap184-small/screenshot.png (a 3x2-room map smaller than the window). Exits 1 on a failed check.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const PLAYER_SCENE := preload("res://scenes/player.tscn")
var _failures := 0


func _initialize() -> void:
	await process_frame
	var main: Node2D = MAIN_SCENE.instantiate()
	root.add_child(main)
	await process_frame
	var level: Level = main.get_node("Level")
	var player: Player = main.get_node("Player")
	for c in main.get_children():
		if c is FogOfWar:
			c.enabled = false # whole map, so any filler would be visible
	var mm: Minimap
	for c in main.get_node("HUD").get_children():
		if c is Minimap:
			mm = c
	var box := mm.map_bounds()
	player.global_position = level.global_position + Vector2(box.end.x - 8, box.end.y - 1) * 16.0
	for i in 20:
		await physics_frame
		await process_frame
	var o := mm.view_origin()
	check(Rect2i(box).encloses(Rect2i(o, mm.view_size())) and o.y + mm.view_size().y == box.end.y, "bottom: window ends exactly at the map's bottom row %d" % box.end.y)
	await shot("minimap184-bottom")
	root.remove_child(main)
	main.free()
	# Small map
	var l := Level.new()
	l.layout_seed = 3
	l.cells = Vector2i(3, 2)
	l.name = "Level"
	var p: Player = PLAYER_SCENE.instantiate()
	p.name = "Player"
	p.level_path = NodePath("../Level")
	var w := Node2D.new()
	w.add_child(l)
	w.add_child(p)
	var hud := CanvasLayer.new()
	w.add_child(hud)
	var m2 := Minimap.new()
	m2.setup(l, p, null, null)
	hud.add_child(m2)
	root.add_child(w)
	for i in 10:
		await physics_frame
		await process_frame
	var v := m2.view_size()
	check(v.x < Minimap.VIEW.x and m2.size == Vector2(v) + Vector2(2, 2), "small: panel %s follows the %s map" % [m2.size, v])
	await shot("minimap184-small")
	print("capture_minimap184: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(c: bool, msg: String) -> void:
	if c:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var dir := ProjectSettings.globalize_path("res://test-results/%s" % name)
	DirAccess.make_dir_recursive_absolute(dir)
	check(img.save_png(dir + "/screenshot.png") == OK, "saved test-results/%s/screenshot.png (%dx%d)" % [name, img.get_width(), img.get_height()])
