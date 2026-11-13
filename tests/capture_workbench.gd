extends SceneTree
## Windowed capture of the stash screen with the Workbench panel open (#126). Needs a display:
##   godot --path . -s tests/capture_workbench.gd
## Saves test-results/workbench-panel/screenshot.png.

const STASH_SCENE := preload("res://scenes/stash_screen.tscn")
const TMP_PROFILE := "user://capture_workbench_profile.json"


func _initialize() -> void:
	await process_frame
	var old_path := Profile.save_path
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	var p := Profile.current
	p.xp = Profile.xp_for_level(2) # frag unlocked, medkit still locked: shows both row states
	for id in [&"scrap", &"scrap", &"scrap", &"bandage", &"bandage", &"alien_alloy", &"pistol"]:
		p.stash.auto_place(ItemStack.new(ItemRegistry.get_def(id)))
	var s: StashScreen = STASH_SCENE.instantiate()
	root.add_child(s)
	for b in s.find_children("*", "Button", true, false):
		if b.text == "Workbench":
			b.button_pressed = true
	for i in 10:
		await process_frame
	var dir := ProjectSettings.globalize_path("res://test-results/workbench-panel")
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	var failed := img.save_png(dir + "/screenshot.png") != OK
	print("saved %s (%dx%d)" % [dir, img.get_width(), img.get_height()])
	s.queue_free()
	Profile.current = null
	Profile.save_path = old_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))
	quit(1 if failed else 0)
