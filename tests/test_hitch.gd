extends SceneTree
## Hitch logger tests (#121, #175). Run: godot --headless --path . -s tests/test_hitch.gd
## Windowed (godot --path . -s tests/test_hitch.gd) also checks the render and os phases, which need a drawing window.

const PATH := "user://hitches_test.log"
const STALL_MS := 150
const SCRIPT_LOG := "user://hitches_scripts.log" # docs/design.md names this path
var _failures := 0


class Staller extends Node:
	var where := ""

	func _process(_delta: float) -> void:
		if where == "process":
			where = ""
			OS.delay_msec(STALL_MS)

	func _physics_process(_delta: float) -> void:
		if where == "physics":
			where = ""
			OS.delay_msec(STALL_MS)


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
	var all_lines := text.strip_edges().split("\n")
	check(all_lines.size() == 3, "session line plus one line per hitch (appended) (got %d)" % all_lines.size())
	check(all_lines[0].contains(" session ") and not all_lines[1].contains(" session ") and not all_lines[2].contains(" session "),
		"the session line is written once per log path per process, before the first hitch")
	var lines := all_lines.slice(1)
	check(lines[0].contains("frame=450.0ms"), "line carries frame ms")
	check(lines[0].contains("scene=") and lines[0].contains("events=[ev2@"), "line carries scene and events")
	check(lines[0].contains("ev9@"), "line carries the newest event")
	check(lines[0].contains("run=%d:script tests/test_hitch.gd" % OS.get_process_id()),
		"line names the process and the test script, so test runs are not mistaken for the game (got %s)" % lines[0])
	check(lines[0].contains("mon=[nodes=") and lines[0].contains("draw_calls="), "line carries engine monitors")
	check(lines[0].contains("win=[") and lines[0].contains("class="), "line carries win=[...] and class=")
	check(lines[0].find("win=[") < lines[0].find("class=") and lines[0].find("class=") < lines[0].find("mon=["),
		"win and class come before mon (phases=[ and events=[ parsers keep working)")
	lg.queue_free()
	DirAccess.remove_absolute(PATH)
	HitchLog.clear()
	test_session_and_classes()
	await test_last_frame_fake_time()
	await test_phase_attribution()
	await test_listener_sees_render_phase()
	root.get_node("/root/Debug").enabled = OS.is_debug_build() and "--dev" in OS.get_cmdline_user_args()
	print("hitch tests: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


## #175: session line, window state, classify() and the two-argument back-compat of record_frame.
func test_session_and_classes() -> void:
	var sl := HitchLogger.session_line()
	for key in ["driver=", "method=", "adapter=", "screens="]:
		check(sl.contains(key), "session line has %s (got %s)" % [key, sl])
	var headless := DisplayServer.get_name() == "headless"
	var win_ok := {"draw": 1, "drawn": 1}
	var no_draw := {"draw": 0, "drawn": 0}
	check(HitchLogger.classify({"process": 1.0, "render": 5000.0, "os": 0.1, "physics": 20.0}, win_ok) == "render",
		"render-dominant with draw=1 is render")
	check(HitchLogger.classify({"process": 900.0, "render": 0.0, "os": 0.0, "physics": 5.0}, win_ok) == "process",
		"process-dominant with draw=1 is process")
	check(HitchLogger.classify({"process": 1.0, "render": 0.0, "os": 0.0, "physics": 400.0}, win_ok) == "physics",
		"physics-dominant is physics")
	check(HitchLogger.classify({"process": 1.0, "render": 0.0, "os": 400.0, "physics": 3.0}, win_ok) == "os",
		"os-dominant is os")
	check(HitchLogger.classify({}, win_ok) == "unknown", "empty phases are unknown")
	var idle := {"process": 900.0, "render": 0.0, "os": 0.0, "physics": 1.0}
	if headless:
		check(HitchLogger.classify(idle, no_draw) == "process", "headless never classifies no-draw (uses the dominant phase)")
	else:
		check(HitchLogger.classify(idle, no_draw) == "no-draw", "render 0 and draw=0 is no-draw")
		check(HitchLogger.classify({"process": 1.0, "render": 0.0, "os": 400.0, "physics": 0.0}, {"draw": 1, "drawn": 0}) == "no-draw",
			"render 0, drawn=0 and os-dominant is no-draw")
		check(HitchLogger.classify({"process": 1.0, "render": 0.0, "os": 16.0, "physics": 291.0}, {"draw": 1, "drawn": 0}) == "physics",
			"a physics stall with drawn=0 and draw=1 is a real stall, not no-draw")
	var lg := HitchLogger.new()
	lg.log_path = PATH
	root.add_child(lg)
	DirAccess.remove_absolute(PATH)
	check(lg.record_frame(300.0, {"process": 300.0}), "record_frame with two arguments still works")
	check(lg.record_frame(300.0, idle, {"focus": 1, "draw": 1, "drawn": 1}), "record_frame accepts a window state")
	var lines := FileAccess.get_file_as_string(PATH).strip_edges().split("\n")
	check(lines.size() >= 2 and lines[-1].contains("win=[focus=1 draw=1"), "given window state is written (got %s)" % lines[-1])
	var ws := HitchLogger.window_state()
	for key in ["focus", "draw", "mode", "screen", "hz", "vsync"]:
		check(ws.has(key), "window_state has %s" % key)
	if not headless:
		check(ws.get("draw") == 1 and int(ws.get("hz", 0)) > 0, "windowed: draw=1 and hz>0 (got %s)" % ws)
	lg.queue_free()
	DirAccess.remove_absolute(PATH)


## last_frame() holds the frame just closed (phases included) for every frame, filled before the phase reset.
func test_last_frame_fake_time() -> void:
	var lg := HitchLogger.new()
	lg.log_path = PATH
	root.add_child(lg)
	await process_frame
	if not OS.is_debug_build():
		return
	lg.frame_at(Time.get_ticks_usec() + 500000) # a 500 ms frame, in fake time, all spent in the open phase
	var lf := lg.last_frame()
	check(lf.has("ms") and lf.has("phases") and lf.has("win") and lf.has("class"), "last_frame has ms, phases, win, class")
	check(float(lf.get("ms", 0.0)) >= 500.0, "last_frame ms is the frame just closed (got %s)" % lf.get("ms"))
	var total := 0.0
	for v in lf.get("phases", {}).values():
		total += v
	check(total >= 500.0, "last_frame phases are populated before the reset (got %s)" % lf.get("phases"))
	check(lg.phase_ms().values().all(func(v): return v == 0.0), "phase_ms() is reset after the frame")
	lg.queue_free()
	DirAccess.remove_absolute(PATH)


## A process_frame listener connected after HitchWatch reads the closed frame's phases from last_frame(); phase_ms()
## is already reset by then. Needs a drawing window for a render phase.
func test_listener_sees_render_phase() -> void:
	if DisplayServer.get_name() == "headless" or not OS.is_debug_build():
		return
	var hw := root.get_node("/root/HitchWatch") as HitchLogger
	var seen := [0.0]
	var listener := func() -> void:
		seen[0] = maxf(seen[0], float(hw.last_frame().get("phases", {}).get("render", 0.0)))
	process_frame.connect(listener)
	await frames(30)
	process_frame.disconnect(listener)
	check(seen[0] > 0.0, "a later process_frame listener sees a non-zero render phase in last_frame() (got %s)" % seen[0])


## #175: the live HitchWatch splits a slow frame by where the main thread was. A STALL_MS stall injected into one
## phase must land in that phase. render and os exist only when a window draws (no draw signals headless).
func test_phase_attribution() -> void:
	var hw := root.get_node("/root/HitchWatch") as HitchLogger
	check(hw.log_path == SCRIPT_LOG,
		"a `godot -s` run logs to %s, not the player's hitches.log (got %s)" % [SCRIPT_LOG, hw.log_path])
	var old_path := hw.log_path
	hw.log_path = PATH
	var staller := Staller.new()
	root.add_child(staller)
	var phases: Array[String] = ["process", "physics"]
	if DisplayServer.get_name() != "headless":
		phases.append_array(["render", "os"])
	for phase in phases:
		await frames(3)
		DirAccess.remove_absolute(PATH) # after settling, so only frames from here on are read
		var stall := OS.delay_msec.bind(STALL_MS)
		var sig: Signal = RenderingServer.frame_post_draw # render and os stall from a one-shot connection here
		if phase == "render":
			sig = RenderingServer.frame_pre_draw
		if phase in ["render", "os"]:
			sig.connect(stall, CONNECT_ONE_SHOT)
		else:
			staller.where = phase
		for i in 60: # until the stall has run (a physics step may not come every frame on a fast display)
			if staller.where == "" and not sig.is_connected(stall):
				break
			await process_frame
		await frames(2)
		var got := stalled_phases(phase)
		check(got.size() > 0, "a %d ms stall in %s is logged with phases" % [STALL_MS, phase])
		if got.is_empty():
			continue
		var top := ""
		for p: String in got:
			if top == "" or got[p] > got[top]:
				top = p
		check(top == phase and got[phase] >= STALL_MS * 0.9,
			"a stall in %s is attributed to %s (got %s)" % [phase, phase, got])
	staller.queue_free()
	hw.log_path = old_path
	DirAccess.remove_absolute(PATH)
	print("phase checks ran for: %s (%s)" % [", ".join(phases), DisplayServer.get_name()])


## Phase ms from the logged line where `phase` took longest (other slow frames on a busy machine are skipped),
## or {} when nothing was logged.
func stalled_phases(phase: String) -> Dictionary:
	if not FileAccess.file_exists(PATH):
		return {}
	var best := {}
	for line in FileAccess.get_file_as_string(PATH).strip_edges().split("\n"):
		var i := line.find("phases=[")
		if i == -1:
			continue
		var d := {}
		for part in line.substr(i + 8, line.find("]", i) - i - 8).split(", ", false):
			d[part.get_slice("=", 0)] = float(part.get_slice("=", 1))
		if best.is_empty() or float(d.get(phase, 0.0)) > float(best.get(phase, 0.0)):
			best = d
	return best


func frames(n: int) -> void:
	for i in n:
		await process_frame
