extends SceneTree
## Windowed capture of the slice 2 beacon and tow UI (#160). Needs a display: godot --path . -s tests/capture_space2.gd
## Saves test-results/overworld2-beacon/dry.png (dry hint, red gauge) and tow.png (the tow screen).

const SPACE := preload("res://scenes/space_map.tscn")


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://capture_space2_tmp.json"
	Profile.current = Profile.new()
	ShipState.snapshot = {}
	var m: SpaceMap = SPACE.instantiate()
	m.scene_changer = func(_path: String) -> void: pass
	root.add_child(m)
	await process_frame
	m.ship.place(Sector.dock_by_id(&"derelict_a").position + Vector2(-300, 150), 0.6)
	m.ship.fuel = 0.0
	for i in 10:
		await process_frame
	var dir := ProjectSettings.globalize_path("res://test-results/overworld2-beacon")
	DirAccess.make_dir_recursive_absolute(dir)
	print("saved dry: ", root.get_texture().get_image().save_png(dir + "/dry.png") == OK)
	m.beacon(1.0)
	for i in 10:
		await process_frame
	print("saved tow: ", root.get_texture().get_image().save_png(dir + "/tow.png") == OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Profile.save_path))
	quit()
