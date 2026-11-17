extends SceneTree
## Long windowed raid soak (#175). Not in TEST_CMD (minutes long, needs a window). Same driver as perf_raid.gd, plus:
## every --cycle seconds the local run is ended as EXTRACTED and the raid is re-entered (result screen, scene rebuild),
## a node/object/memory timeline every 5 s, a per-minute max frame, and every frame over 250 ms with its HitchWatch
## phases (process/render/os/physics). Saves go to user:// temp files, never the real profile or hitches.log.
## Run: godot --path . -s tests/soak_raid.gd -- --seconds=1200 [--cycle=120] [--out=user://soak.txt]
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
var state := 0 # 0 raid, 1 result screen, 2 stash/space, 3 waiting for the new raid
var n := 0
var out_path := "user://soak.txt"
var frames := PackedFloat32Array()
var worst: Array = [] # [ms, t, notes]
var last_usec := 0
var t0 := 0
var main: Node
var lines: Array[String] = []
var next_sample := 5.0
var reloads := 0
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
		elif a.begins_with("--out="):
			out_path = a.get_slice("=", 1)
	Profile.save_path = "user://profile_soak.json" # never the player's real save
	DirAccess.remove_absolute(HITCH_LOG)
	await process_frame # autoloads join the tree after _initialize starts
	var watch := root.get_node_or_null("/root/HitchWatch") as HitchLogger
	if watch != null:
		watch.log_path = HITCH_LOG
	start_raid()
	t0 = Time.get_ticks_usec()
	last_usec = t0
	process_frame.connect(_frame)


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
	# last_usec is NOT reset: the build time lands in the next frame, so a level-build stall is measured (#175)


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
		big.append([ms, t, ", ".join(HitchLog.recent())])
		out("HITCH %.1fms at t=%.1fs events=[%s]" % [ms, t, ", ".join(HitchLog.recent())])
	flow(t)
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


## Plays the way a player does: extract, result screen for a few real frames, Continue (stash or space), a few
## frames there, then the stash's own scene change into a fresh raid. All of it runs inside the timed frames.
func flow(t: float) -> void:
	var main_ok := main != null and is_instance_valid(main) and main.is_inside_tree()
	match state:
		0:
			if main_ok and cycle > 0.0 and t >= next_cycle:
				next_cycle += cycle
				var rd := main.get_node_or_null("Raid") as Raid
				if rd != null and not rd.is_over():
					rd._end(Raid.Outcome.EXTRACTED) # pauses the tree and shows the result screen
					state = 1
					n = 0
					out("extract at t=%.0fs: result screen" % t)
		1:
			n += 1
			if n >= 20: # ~20 rendered frames of the result screen
				var rd := main.get_node_or_null("Raid") as Raid
				if rd != null and rd.summary != null:
					rd.summary.continue_now() # to_stash: the real scene change
				state = 2
				n = 0
		2:
			n += 1
			if n >= 30: # a few frames on the stash (or space) screen
				paused = false
				reloads += 1
				change_scene_to_file("res://scenes/main.tscn") # what the stash's deploy does
				state = 3
		3:
			var cs := current_scene
			if cs != null and cs.name == "Main" and cs.is_inside_tree():
				main = cs
				state = 0
				out("raid re-entered at t=%.0fs" % t)


func drive(t: float) -> void:
	if state != 0 or main == null or not is_instance_valid(main):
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
	out("frames over 100ms: %d; over 50ms: %d; over 250ms: %d" % [over100, worst.size(), big.size()])
	worst.sort_custom(func(a, b): return a[0] > b[0])
	for w in worst.slice(0, 15):
		out("  slow frame %.1fms at t=%.1fs events=[%s]" % [w[0], w[1], w[2]])
	out("--- %s ---" % HITCH_LOG)
	out(FileAccess.get_file_as_string(HITCH_LOG) if FileAccess.file_exists(HITCH_LOG) else "(none)")
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string("\n".join(lines))
	f.close()
	Input.action_release("move_left"); Input.action_release("move_right"); Input.action_release("fire"); Input.action_release("jump")
	quit(0)
