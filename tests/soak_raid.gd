extends SceneTree
## Long windowed raid soak (#175). Not in TEST_CMD (minutes long, needs a window). Same driver as perf_raid.gd, plus:
## every --cycle seconds the local run is ended as EXTRACTED and the raid is re-entered (result screen, scene rebuild),
## a node/object/memory timeline every 5 s, a per-minute max frame, and every frame over 250 ms with its HitchWatch
## phases (process/render/os/physics). Saves go to user:// temp files, never the real profile or hitches.log.
## Run: godot --path . -s tests/soak_raid.gd -- --seconds=1200 [--cycle=120] [--out=user://soak.txt]
##   [--vsync=on|off] [--maxfps=N]   (--vsync=off with --maxfps=0, the default, runs uncapped; restored at finish)
## Matrix (#175, 1800 s each, one at a time; add </dev/null >~/mN.txt 2>&1):
##   V0 godot --path . -s tests/soak_raid.gd -- --seconds=1800 --out=user://m0.txt
##   V1 godot --path . -s tests/soak_raid.gd -- --seconds=1800 --vsync=off --out=user://m1.txt
##   V2 godot --path . --rendering-driver opengl3 -s tests/soak_raid.gd -- --seconds=1800 --out=user://m2.txt
##   V3 as V0 with automatic graphics switching turned off in System Settings > Battery.
## It prints the HitchLogger session line first, tags each frame over 250 ms with its class and window state, and
## splits the summary into all frames over 250 ms and the visible ones (no-draw excluded; unknown counts as visible).
## Original perf_raid doc follows.
## Scripted raid hitch profile (#121).
## Loads the raid scene, drives the player with synthetic input (run, jump, fire, flashlight) and records wall
## time per frame, Performance monitors and the HitchLogger output. The player is kept alive; on a raid end the
## scene is reloaded. Prints a summary and writes the same text to --out.

## HitchWatch writes here during the run, never to the player's user://hitches.log (#175: this harness used to delete it).
const HITCH_LOG := "user://hitches_soak.log"

var seconds := 1200.0
var cycle := 120.0
var next_cycle := 120.0
var minute_max := 0.0
var next_minute := 60.0
var big: Array = []
var out_path := "user://soak.txt"
var frames := PackedFloat32Array()
var worst: Array = [] # [ms, t, notes]
var last_usec := 0
var t0 := 0
var main: Node
var lines: Array[String] = []
var next_sample := 5.0
var reloads := 0
var vsync := "" # --vsync=on|off; empty leaves the project setting alone
var max_fps := 0 # --maxfps=N, applied with --vsync
var old_vsync := 0
var old_max_fps := 0
var watch: HitchLogger
var classes := {} # class -> count of frames over 250 ms
var variant := "" # --variant=noshadow|nolights: isolates what the render cost is


func out(s: String) -> void:
	print(s)
	lines.append(s)


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seconds="):
			seconds = float(a.get_slice("=", 1))
		elif a.begins_with("--cycle="):
			cycle = float(a.get_slice("=", 1))
			next_cycle = cycle
		elif a.begins_with("--variant="):
			variant = a.get_slice("=", 1)
		elif a.begins_with("--vsync="):
			vsync = a.get_slice("=", 1)
		elif a.begins_with("--maxfps="):
			max_fps = int(a.get_slice("=", 1))
		elif a.begins_with("--out="):
			out_path = a.get_slice("=", 1)
	Profile.save_path = "user://profile_soak.json" # never the player's real save
	DirAccess.remove_absolute(HITCH_LOG)
	await process_frame # autoloads join the tree after _initialize starts
	watch = root.get_node_or_null("/root/HitchWatch") as HitchLogger
	if watch != null:
		watch.log_path = HITCH_LOG
	out(HitchLogger.session_line())
	apply_vsync()
	start_raid()
	t0 = Time.get_ticks_usec()
	last_usec = t0
	process_frame.connect(_frame)


## --vsync=on|off: set the mode and print what the display server reports back (it may refuse). Off also sets
## Engine.max_fps (--maxfps, default 0 = uncapped). Both are restored in finish().
func apply_vsync() -> void:
	old_vsync = DisplayServer.window_get_vsync_mode()
	old_max_fps = Engine.max_fps
	if vsync != "":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync == "on" else DisplayServer.VSYNC_DISABLED)
		if vsync == "off":
			Engine.max_fps = max_fps
	out("vsync requested=%s read back mode=%d max_fps=%d" % [vsync if vsync != "" else "(project)",
		DisplayServer.window_get_vsync_mode(), Engine.max_fps])
	out("window: %s" % HitchLogger.format_win(HitchLogger.window_state()))


func start_raid() -> void:
	var a := Time.get_ticks_usec()
	var scn: PackedScene = load("res://scenes/main.tscn")
	var b := Time.get_ticks_usec()
	main = scn.instantiate()
	var c := Time.get_ticks_usec()
	root.add_child(main) # runs every _ready: level assembly, mobs, crates, fog, lights
	current_scene = main
	if variant != "":
		for n in main.find_children("*", "PointLight2D", true, false):
			if variant == "noshadow":
				n.shadow_enabled = false
			elif variant == "coneonly": # shadows only on the flashlight cone
				n.shadow_enabled = n.get_parent() is Flashlight and n.get_index() == 0
			elif variant == "flashonly": # shadows on all three flashlight lights, none elsewhere
				n.shadow_enabled = n.get_parent() is Flashlight
			elif variant == "noflash": # shadows everywhere except the flashlight
				n.shadow_enabled = not (n.get_parent() is Flashlight)
			elif variant == "nolights":
				n.enabled = false
	var d := Time.get_ticks_usec()
	out("raid load: load=%.1fms instantiate=%.1fms add_child(_ready chain)=%.1fms" % [(b - a) / 1000.0, (c - b) / 1000.0, (d - c) / 1000.0])
	last_usec = Time.get_ticks_usec()


func _frame() -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - last_usec) / 1000.0
	last_usec = now
	var t := (now - t0) / 1e6
	frames.append(ms)
	minute_max = maxf(minute_max, ms)
	if t >= next_minute:
		next_minute += 60.0
		out("minute max frame %.1fms (t=%.0fs)" % [minute_max, t])
		minute_max = 0.0
	if ms > 250.0:
		var lf := watch.last_frame() if watch != null else {} # HitchWatch's closed-frame record (phase_ms() is reset by now)
		var cls: String = lf.get("class", "unknown")
		classes[cls] = int(classes.get(cls, 0)) + 1
		big.append([ms, t, ", ".join(HitchLog.recent())])
		out("HITCH %.1fms at t=%.1fs class=%s phases=%s win=[%s] events=[%s]" % [ms, t, cls, lf.get("phases", {}),
			HitchLogger.format_win(lf.get("win", {})), ", ".join(HitchLog.recent())])
	if cycle > 0.0 and t >= next_cycle and main != null:
		next_cycle += cycle
		var rd := main.get_node_or_null("Raid") as Raid
		if rd != null and not rd.is_over():
			rd._end(Raid.Outcome.EXTRACTED) # result screen; the is_over() branch below reloads the raid
	if ms > 50.0:
		worst.append([ms, t, ", ".join(HitchLog.recent())])
	drive(t)
	if t >= next_sample:
		next_sample += 15.0
		out("t=%.0fs fps=%d nodes=%d objects=%d draw_calls=%d proc=%.1fms phys=%.1fms mem=%.0fMB" % [t, Performance.get_monitor(Performance.TIME_FPS),
			Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_COUNT),
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])
	if t >= seconds:
		finish()
		return
	if main == null:
		return # mid-reload
	var raid := main.get_node_or_null("Raid") as Raid
	if raid != null and raid.is_over():
		reloads += 1
		out("raid ended at t=%.0fs, reloading" % t)
		paused = false
		main.queue_free()
		main = null
		await process_frame
		start_raid()


func drive(t: float) -> void:
	if main == null:
		return
	var p := main.get_node_or_null("Player") as Player
	if p != null:
		p.hp = p.max_hp # keep alive for the full run
	var phase := int(t / 4.0) % 2
	Input.action_release("move_left")
	Input.action_release("move_right")
	Input.action_press("move_right" if phase == 0 else "move_left")
	if int(t * 2.0) % 3 == 0:
		Input.action_press("jump")
	else:
		Input.action_release("jump")
	if int(t) % 6 < 3:
		Input.action_press("fire")
	else:
		Input.action_release("fire")
	MouseCapture.captured = true


func finish() -> void:
	var s := frames.duplicate()
	s.sort()
	var n := s.size()
	var sum := 0.0
	for f in frames:
		sum += f
	out("frames=%d avg=%.2fms p50=%.2f p99=%.2f p99.9=%.2f max=%.2fms reloads=%d" % [n, sum / n, s[n / 2], s[int(n * 0.99)], s[int(n * 0.999)], s[n - 1], reloads])
	var over100 := 0
	for f in frames:
		if f > 100.0:
			over100 += 1
	out("avg fps=%.1f" % (1000.0 * n / sum))
	out("frames over 100ms: %d; over 50ms: %d; all over 250ms: %d" % [over100, worst.size(), big.size()])
	var nodraw := int(classes.get("no-draw", 0))
	var split: Array[String] = []
	for c in ["render", "process", "physics", "os", "unknown"]:
		split.append("%s %d" % [c, int(classes.get(c, 0))])
	out("visible over 250ms: %d (%s); no-draw: %d (reported separately; E2 unconfirmed, so both totals stand)" % [
		big.size() - nodraw, ", ".join(split), nodraw])
	worst.sort_custom(func(a, b): return a[0] > b[0])
	for w in worst.slice(0, 15):
		out("  slow frame %.1fms at t=%.1fs events=[%s]" % [w[0], w[1], w[2]])
	out("--- %s ---" % HITCH_LOG)
	out(FileAccess.get_file_as_string(HITCH_LOG) if FileAccess.file_exists(HITCH_LOG) else "(none)")
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string("\n".join(lines))
	f.close()
	Input.action_release("move_left"); Input.action_release("move_right"); Input.action_release("fire"); Input.action_release("jump")
	DisplayServer.window_set_vsync_mode(old_vsync)
	Engine.max_fps = old_max_fps
	quit(0)
