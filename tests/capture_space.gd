extends SceneTree
## Windowed capture of the space map (#157). Needs a display: godot --path . -s tests/capture_space.gd
## Saves test-results/overworld-screenshot/screenshot.png.

const SPACE := preload("res://scenes/space_map.tscn")


func _initialize() -> void:
	await process_frame
	ShipState.snapshot = {}
	var m: SpaceMap = SPACE.instantiate()
	root.add_child(m)
	await process_frame
	m.ship.place(Sector.dock_by_id(&"hub").position + Vector2(30, 40), 0.6)
	m.ship.fuel = 62.0
	for i in 10:
		await process_frame
	var dir := ProjectSettings.globalize_path("res://test-results/overworld-screenshot")
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	print("saved: ", img.save_png(dir + "/screenshot.png") == OK)
	quit()
