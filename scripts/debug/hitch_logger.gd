class_name HitchLogger
extends Node
## Frame watchdog for debug builds (#121), on even with the debug gate off so normal playtests from the editor binary
## still record freezes. Any frame longer than THRESHOLD_MS is appended to user://hitches.log as
## "<timestamp> frame=<ms>ms scene=<name> events=[...]" with the last HitchLog notes. Autoloaded as HitchWatch.

const THRESHOLD_MS := 100.0

var log_path := "user://hitches.log"
var _last_usec := 0


func _ready() -> void:
	if not OS.is_debug_build():
		set_process(false)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS # paused result screens still count
	_last_usec = Time.get_ticks_usec()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - _last_usec) / 1000.0 # wall time between frames, not the clamped delta
	_last_usec = now
	record_frame(ms)


## Logs the frame when it is over the threshold; returns whether it did. Tests call this with a fake time.
func record_frame(ms: float) -> bool:
	if ms <= THRESHOLD_MS:
		return false
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	var line := "%s frame=%.1fms scene=%s events=[%s]" % [
		Time.get_datetime_string_from_system(), ms,
		scene.name if scene != null else "none", ", ".join(HitchLog.recent())]
	var f := FileAccess.open(log_path, FileAccess.READ_WRITE if FileAccess.file_exists(log_path) else FileAccess.WRITE)
	if f == null:
		return false
	f.seek_end()
	f.store_line(line)
	f.close()
	return true
