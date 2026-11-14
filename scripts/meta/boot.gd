class_name Boot
extends Node
## Main scene. Loads the profile, resolves a raid that was quit mid-way as a death, then routes:
## space map (#157) when a saved profile existed and its guided raid is done, the stash screen before that, straight into a raid on a first launch.

const STASH_SCENE := "res://scenes/stash_screen.tscn"
const RAID_SCENE := "res://scenes/main.tscn"
const SPACE_SCENE := "res://scenes/space_map.tscn"
const HEADLESS_PROFILE := "user://profile_headless.json"
const NET_SCENE := "res://scenes/net_raid.tscn"


static func route(profile_existed: bool, tutorial_done := true) -> String:
	if not profile_existed:
		return RAID_SCENE
	return SPACE_SCENE if tutorial_done else STASH_SCENE


## Headless runs (CI smoke, agents) save to their own profile so they never clobber the player's real one.
static func profile_path_for(display_server: String) -> String:
	return HEADLESS_PROFILE if display_server == "headless" else Profile.save_path


func _ready() -> void:
	# Networked raid (#154): --server / --connect skip the profile entirely; no flag keeps the single-player path.
	var net := NetLaunch.current()
	if net.error != "":
		print("NET: bad launch flags: %s" % net.error)
		get_tree().quit(1)
		return
	if net.mode != NetLaunch.Mode.OFFLINE:
		get_tree().change_scene_to_file.call_deferred(NET_SCENE)
		return
	MouseCapture.release() # non-raid screen: show the OS cursor; the raid HUD recaptures (#55)
	Profile.save_path = profile_path_for(DisplayServer.get_name())
	var existed := FileAccess.file_exists(Profile.save_path)
	var profile := Profile.get_current()
	profile.resolve_abandoned_raid()
	if not existed:
		profile.begin_raid() # first raid: free kit, since the stash screen is skipped
	get_tree().change_scene_to_file.call_deferred(route(existed, profile.tutorial_done))
