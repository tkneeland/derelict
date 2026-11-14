extends SceneTree
## Windowed capture of the stash screen with the Quit button and "Esc: menu" hint (#186). Needs a display:
##   godot --path . -s tests/capture_quit_hint.gd
## Saves test-results/quit-hint-stash/screenshot.png.


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://capture_quit_hint_tmp.json"
	Profile.current = Profile.new()
	var screen: Control = load("res://scenes/stash_screen.tscn").instantiate()
	root.add_child(screen)
	for i in 10:
		await process_frame
	var dir := ProjectSettings.globalize_path("res://test-results/quit-hint-stash")
	DirAccess.make_dir_recursive_absolute(dir)
	var ok := root.get_texture().get_image().save_png(dir + "/screenshot.png") == OK
	print("capture_quit_hint: saved=%s" % ok)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Profile.save_path))
	quit(0 if ok else 1)
