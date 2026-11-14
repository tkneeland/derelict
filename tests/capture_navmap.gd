extends SceneTree
## Windowed capture of the overworld navigation (#203). Needs a display: godot --path . -s tests/capture_navmap.gd
## Saves test-results/navmap-markers/screenshot.png (edge markers, the first-undock hint) and
## test-results/navmap-map/screenshot.png (the sector map).

const SPACE := preload("res://scenes/space_map.tscn")


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://capture_navmap_tmp.json"
	Profile.current = Profile.new()
	Profile.current.undock_hint_seen = false
	ShipState.snapshot = {}
	var m: SpaceMap = SPACE.instantiate()
	root.add_child(m)
	await process_frame
	m.ship.place(Sector.dock_by_id(&"hub").position + Vector2(900, 400), 0.9)
	m.ship.fuel = 62.0
	for i in 10:
		await process_frame
	_save("navmap-markers")
	_save("navmap-hint")
	m._undock_hint.visible = false
	m.ship.place(Vector2(2000, 1600), 1.2)
	m.open_sector_map()
	for i in 5:
		await process_frame
	_save("navmap-map")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://capture_navmap_tmp.json"))
	quit()


func _save(name: String) -> void:
	var dir := ProjectSettings.globalize_path("res://test-results/" + name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	print("saved ", name, ": ", img.save_png(dir + "/screenshot.png") == OK)
