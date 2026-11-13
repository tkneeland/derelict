class_name HitchLog
## Static side of the hitch logger (#121): a ring buffer of the last few tagged gameplay events. Game code calls
## HitchLog.note("spawn wave") at heavy points; HitchLogger (the autoload) attaches the buffer to any slow frame.
## Debug builds only (DebugGate); notes are a cheap no-op otherwise.

const MAX_EVENTS := 8

static var _events: Array[String] = []


## Tag a gameplay event (save, level build, spawn, scene change...).
static func note(tag: String) -> void:
	if not DebugGate.on():
		return
	_events.append("%s@%d" % [tag, Time.get_ticks_msec()])
	if _events.size() > MAX_EVENTS:
		_events.remove_at(0)


## The buffered events, oldest first.
static func recent() -> Array[String]:
	return _events.duplicate()


static func clear() -> void:
	_events.clear()
