extends SceneTree
## Windowed capture of the raid summary (#139). Needs a display:
##   godot --path . -s tests/capture_raid_summary.gd
## Saves test-results/raid-summary-extract/screenshot.png and test-results/raid-summary-kia/screenshot.png.

const TMP_PROFILE := "user://capture_raid_summary_profile.json"

var _failures := 0


func _initialize() -> void:
	await process_frame
	var old_path := Profile.save_path
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	await show_summary("raid-summary-extract", _extract_stats())
	await show_summary("raid-summary-kia", _kia_stats())
	print("capture_raid_summary: %d failed" % _failures)
	Profile.current = null
	Profile.save_path = old_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))
	quit(1 if _failures > 0 else 0)


func _stacks() -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	for id: StringName in [&"rifle", &"ammo", &"bandage"]:
		var d := ItemRegistry.get_def(id)
		out.append(ItemStack.new(d, d.max_stack if d.stackable else 1))
	return out


func _extract_stats() -> RaidStats:
	var s := RaidStats.new()
	s.elapsed = 14.0 * 60.0 + 32.0
	s.kills_by_type = {"Gunner": 2, "Crawler": 3, "Scavenger": 1}
	s.record_items(_stacks())
	s.finish(RaidStats.EXTRACTED, 120, 1, 3)
	return s


func _kia_stats() -> RaidStats:
	var s := RaidStats.new()
	s.elapsed = 9.0 * 60.0 + 5.0
	s.kills_by_type = {"Crawler": 1}
	s.killer = "Captain (boss)"
	s.record_items(_stacks())
	s.finish(RaidStats.KIA, 25, 0, 1)
	return s


func show_summary(dir_name: String, stats: RaidStats) -> void:
	var ui := RaidSummary.new()
	root.add_child(ui)
	ui.setup(stats)
	for i in 10:
		await process_frame
	var dir := ProjectSettings.globalize_path("res://test-results/" + dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	if img.save_png(dir + "/screenshot.png") != OK:
		_failures += 1
	print("saved %s (%dx%d)" % [dir, img.get_width(), img.get_height()])
	ui.queue_free()
