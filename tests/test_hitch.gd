extends SceneTree
## Hitch logger tests (#121). Run: godot --headless --path . -s tests/test_hitch.gd

const PATH := "user://hitches_test.log"
var _failures := 0


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _initialize() -> void:
	await process_frame
	root.get_node("/root/Debug").enabled = true # HitchLog notes only with the debug gate on, and #119 made it opt-in
	DirAccess.remove_absolute(PATH)
	HitchLog.clear()
	var lg := HitchLogger.new()
	lg.log_path = PATH
	root.add_child(lg)
	for i in 10:
		HitchLog.note("ev%d" % i)
	check(HitchLog.recent().size() == HitchLog.MAX_EVENTS, "ring buffer keeps the last 8 events")
	check(HitchLog.recent()[0].begins_with("ev2@"), "oldest events drop first")
	check(not lg.record_frame(16.6), "normal frame ignored")
	check(not lg.record_frame(100.0), "frame at threshold ignored")
	check(not FileAccess.file_exists(PATH), "no log file for normal frames")
	check(lg.record_frame(450.0), "long frame recorded")
	check(lg.record_frame(250.0), "second long frame recorded")
	var text := FileAccess.get_file_as_string(PATH)
	var lines := text.strip_edges().split("\n")
	check(lines.size() == 2, "one line per hitch (appended)")
	check(lines[0].contains("frame=450.0ms"), "line carries frame ms")
	check(lines[0].contains("scene=") and lines[0].contains("events=[ev2@"), "line carries scene and events")
	check(lines[0].contains("ev9@"), "line carries the newest event")
	DirAccess.remove_absolute(PATH)
	HitchLog.clear()
	root.get_node("/root/Debug").enabled = OS.is_debug_build() and "--dev" in OS.get_cmdline_user_args()
	print("hitch tests: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)
