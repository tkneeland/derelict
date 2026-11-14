class_name HitchLogger
extends Node
## Frame watchdog for debug builds (#121), on even with the debug gate off so normal playtests from the editor binary
## still record freezes. Autoloaded as HitchWatch. Any frame longer than THRESHOLD_MS is appended to user://hitches.log
## (SCRIPT_LOG for `godot -s` runs):
##   <timestamp> frame=<ms>ms scene=<name> run=<pid>:<mode> phases=[process=.. render=.. os=.. physics=..]
##   mon=[nodes=.. objects=.. draw_calls=.. vmem=..MB] events=[...]
## phases (#175) splits the frame's wall time by where the main thread was, from SceneTree and RenderingServer signals:
##   process = scripts' _process, timers, tweens, deferred calls and frees (SceneTree.process_frame to
##             frame_pre_draw);
##   render  = drawing every viewport, the GPU driver and the buffer swap / vsync wait (frame_pre_draw to
##             frame_post_draw);
##   os      = after drawing until the next frame: OS window and input events (and _input handlers), joypad polling,
##             the audio server update, the debugger and frame pacing (frame_post_draw to the next physics or process
##             step), plus the first physics step's area/body callbacks, flushed before physics_frame;
##   physics = _physics_process and the physics step (SceneTree.physics_frame to process_frame), plus multiplayer
##             polling (RPC handlers), which runs just before process_frame.
## So a long os or physics phase can still be our code: check the events and the input or network in play.
## Headless runs draw nothing (no draw signals), so render and os stay 0 and their share lands in process.
## Code resumed from an await that connected before this autoload (only a `godot -s` script's _initialize) counts
## toward the phase before it. Assumes the default single-threaded render model (with a separate render thread,
## frame_post_draw arrives deferred and os would swallow physics time).
## GL Compatibility does not count pipeline (shader) compiles in Performance, so a first-use shader compile shows up
## as a long render phase.
## run tells the game apart from headless servers and `godot -s` scripts (which default to SCRIPT_LOG).
## The events are the last HitchLog notes.

const THRESHOLD_MS := 100.0
enum Phase { PROCESS, RENDER, OS, PHYSICS }
const PHASE_NAMES: Array[String] = ["process", "render", "os", "physics"]
## Where `godot -s` runs (tests, perf harnesses) log by default (#175): they share user:// with the game, and their
## multi-second headless frames (a level built in one frame on a busy machine) read like game freezes in hitches.log.
const SCRIPT_LOG := "user://hitches_scripts.log"

var log_path := "user://hitches.log"
var _last_usec := 0
var _phase := Phase.OS
var _phase_usec := 0
var _spent := PackedInt64Array([0, 0, 0, 0]) # usec per Phase in the frame so far
var _run := ""
var _to_render := _enter.bind(Phase.RENDER)
var _to_os := _enter.bind(Phase.OS)


func _ready() -> void:
	if not OS.is_debug_build():
		set_process(false)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS # paused result screens still count
	_run = run_label()
	if log_path == "user://hitches.log" and _run.contains(":script "):
		log_path = SCRIPT_LOG
	var tree := get_tree()
	tree.physics_frame.connect(_enter.bind(Phase.PHYSICS))
	tree.process_frame.connect(_on_process_frame)
	RenderingServer.frame_pre_draw.connect(_to_render)
	RenderingServer.frame_post_draw.connect(_to_os)
	_last_usec = Time.get_ticks_usec()
	_phase_usec = _last_usec


func _exit_tree() -> void:
	if RenderingServer.frame_pre_draw.is_connected(_to_render):
		RenderingServer.frame_pre_draw.disconnect(_to_render)
		RenderingServer.frame_post_draw.disconnect(_to_os)


## A frame runs process, render, os, then the next step's physics; process_frame closes one frame and opens the next.
func _on_process_frame() -> void:
	var now := Time.get_ticks_usec()
	_close_phase(now)
	var ms := (now - _last_usec) / 1000.0 # wall time between frames, not the clamped delta
	_last_usec = now
	if ms > THRESHOLD_MS:
		record_frame(ms, phase_ms())
	_spent.fill(0)
	_phase = Phase.PROCESS


func _enter(phase: Phase) -> void:
	_close_phase(Time.get_ticks_usec())
	_phase = phase


func _close_phase(now: int) -> void:
	_spent[_phase] += now - _phase_usec
	_phase_usec = now


## Milliseconds spent in each phase of the frame being closed, by name.
func phase_ms() -> Dictionary:
	var d := {}
	for i in PHASE_NAMES.size():
		d[PHASE_NAMES[i]] = _spent[i] / 1000.0
	return d


## Logs the frame when it is over the threshold; returns whether it did. Tests call this with a fake time.
## phases maps a phase name to its ms (phase_ms()); empty when unknown.
func record_frame(ms: float, phases := {}) -> bool:
	if ms <= THRESHOLD_MS:
		return false
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	var parts: Array[String] = []
	for p in PHASE_NAMES:
		if phases.has(p):
			parts.append("%s=%.1f" % [p, phases[p]])
	var line := "%s frame=%.1fms scene=%s run=%s phases=[%s] mon=[%s] events=[%s]" % [
		Time.get_datetime_string_from_system(), ms, scene.name if scene != null else "none",
		_run if _run != "" else run_label(), ", ".join(parts), monitors(), ", ".join(HitchLog.recent())]
	var f := FileAccess.open(log_path, FileAccess.READ_WRITE if FileAccess.file_exists(log_path) else FileAccess.WRITE)
	if f == null:
		return false
	f.seek_end()
	f.store_line(line)
	f.close()
	return true


## "<pid>:game", "<pid>:headless", or "<pid>:script <path>" for a `godot -s` run (tests, perf harnesses).
static func run_label() -> String:
	var args := OS.get_cmdline_args()
	for i in args.size():
		if (args[i] == "-s" or args[i] == "--script") and i + 1 < args.size():
			return "%d:script %s" % [OS.get_process_id(), args[i + 1]]
	return "%d:%s" % [OS.get_process_id(), "headless" if DisplayServer.get_name() == "headless" else "game"]


## Engine counters worth seeing next to a slow frame: scene size, object churn, draw calls and video memory.
static func monitors() -> String:
	return "nodes=%d objects=%d draw_calls=%d vmem=%.0fMB" % [
		Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_COUNT),
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0]
