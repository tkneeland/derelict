extends SceneTree
## Windowed capture of the EXTRACTED result screen with the longest zone name and an event line (#185). Needs a display:
##   godot --path . -s tests/capture_result_screen.gd
## Saves test-results/result-screen-185/raid-result-extracted.png.

const PLAYER_SCENE := preload("res://scenes/player.tscn")


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://capture_result_tmp.json"
	Profile.current = Profile.new()
	var holder := Node2D.new()
	var level := Level.new()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	holder.add_child(level)
	holder.add_child(player)
	holder.add_child(raid)
	root.add_child(holder)
	await process_frame
	raid.events.kind = RaidEvents.Kind.SURGE
	raid.extracted_at = "SOUTHWEST MAINTENANCE HANGAR BAY"
	raid.extracted_kind = "smuggler"
	raid.time_left = 754.0
	raid.kill_xp = 120
	raid._end(Raid.Outcome.EXTRACTED)
	for i in 10:
		await process_frame
	var dir := ProjectSettings.globalize_path("res://test-results/result-screen-185")
	DirAccess.make_dir_recursive_absolute(dir)
	var ok := root.get_texture().get_image().save_png(dir + "/raid-result-extracted.png") == OK
	print("capture_result_screen: saved=%s" % ok)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Profile.save_path))
	quit(0 if ok else 1)
