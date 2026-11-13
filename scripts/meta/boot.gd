class_name Boot
extends Node
## Main scene. Loads the profile, resolves a raid that was quit mid-way as a death, then routes:
## stash screen when a saved profile existed, straight into a raid on a first launch.

const STASH_SCENE := "res://scenes/stash_screen.tscn"
const RAID_SCENE := "res://scenes/main.tscn"


static func route(profile_existed: bool) -> String:
	return STASH_SCENE if profile_existed else RAID_SCENE


func _ready() -> void:
	var existed := FileAccess.file_exists(Profile.save_path)
	var profile := Profile.get_current()
	profile.resolve_abandoned_raid()
	if not existed:
		profile.begin_raid() # first raid: free kit, since the stash screen is skipped
	get_tree().change_scene_to_file.call_deferred(route(existed))
