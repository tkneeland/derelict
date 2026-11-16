extends SceneTree
## Networked raid with three real Godot processes and the real launch flags (#154, design.md "Networking" N8, N9).
## Run: godot --headless --path . -s tests/test_net_processes.gd
## Starts a headless server (--server) and two headless clients (--connect; client A uses the `--` form). Client A's
## debug autopilot runs right for 40 ticks once it has seen B for 30 ticks; both clients write a per-snapshot report.
## Checks that B saw A move right, and that well after A stopped B's view of A matches A's own reconciled position.
## Every child gets a random port, a per-run token (so it never joins another test's server) and its own log file;
## the logs are printed here and grepped for script errors. Children are killed on every exit path.

const WATCHDOG_SEC := 40.0
const POLL_SEC := 25.0
const SEED := 4242
const AUTOPILOT_TICKS := 40

var _pids: Array[int] = []
var _files: Array[String] = []
var _checks := 0
var _failures := 0
var _done := false


func _initialize() -> void:
	create_timer(WATCHDOG_SEC, true, false, true).timeout.connect(func() -> void:
		if _done:
			return
		print("FAIL: watchdog (%.0f s)" % WATCHDOG_SEC)
		_kill_all()
		_delete_files()
		quit(1))
	await process_frame
	var ok := await _run()
	_done = true
	_kill_all()
	_delete_files()
	print("net process tests: %d checks, %d failed" % [_checks, _failures])
	quit(0 if ok and _failures == 0 else 1)


func check(ok: bool, what: String) -> void:
	_checks += 1
	if ok:
		print("PASS: %s" % what)
	else:
		_failures += 1
		print("FAIL: %s" % what)


func _run() -> bool:
	var dir := ProjectSettings.globalize_path("user://")
	var proj := ProjectSettings.globalize_path("res://")
	var exe := OS.get_executable_path()
	var token := "t%d" % randi()
	var stamp := "%d_%d" % [OS.get_process_id(), randi() % 100000]
	var slog := dir.path_join("net_server_%s.log" % stamp)
	var alog := dir.path_join("net_a_%s.log" % stamp)
	var blog := dir.path_join("net_b_%s.log" % stamp)
	var arep := dir.path_join("net_a_%s.txt" % stamp)
	var brep := dir.path_join("net_b_%s.txt" % stamp)
	_files.assign([slog, alog, blog, arep, brep])
	var port := 0
	var server_pid := -1
	for attempt in 2: # one retry on a bind failure
		port = randi_range(20000, 45000)
		server_pid = OS.create_process(exe, ["--headless", "--path", proj, "--log-file", slog, "--server", "--allow-dev-login",
			"--bind", "127.0.0.1", "--port", str(port), "--seed", str(SEED), "--net-token", token,
			"--net-quit-after", "40"])
		_pids.append(server_pid)
		if await _wait_for_text(slog, "NET: server listening", 10.0):
			break
		OS.kill(server_pid)
		server_pid = -1
	check(server_pid > 0, "server started (port %d)" % port)
	if server_pid <= 0:
		_print_logs([slog])
		return false
	# Client A: game flags after `--` (OS.get_cmdline_user_args); --log-file stays before it.
	_pids.append(OS.create_process(exe, ["--headless", "--path", proj, "--log-file", alog, "--",
		"--connect", "127.0.0.1", "--port", str(port), "--net-token", token, "--dev-login", "proc_a",
		"--net-autopilot", "right:%d" % AUTOPILOT_TICKS, "--net-report", arep, "--net-quit-after", "35"]))
	# Client B: game flags before `--` (OS.get_cmdline_args).
	_pids.append(OS.create_process(exe, ["--headless", "--path", proj, "--log-file", blog,
		"--connect", "127.0.0.1", "--port", str(port), "--net-token", token, "--dev-login", "proc_b",
		"--net-report", brep, "--net-quit-after", "35"]))

	var result := {}
	var until := Time.get_ticks_msec() + int(POLL_SEC * 1000.0)
	while Time.get_ticks_msec() < until:
		await create_timer(0.25, true, false, true).timeout
		result = _evaluate(arep, brep)
		if result.get("ready", false):
			break

	# Stop the server first so the clients see the disconnect, then fall back to killing them.
	OS.kill(server_pid)
	var stop_until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < stop_until and _any_running():
		await create_timer(0.25, true, false, true).timeout
	_kill_all()
	await create_timer(0.5, true, false, true).timeout
	check(not _any_running(), "all three children have exited")

	_print_logs([slog, alog, blog])
	check(result.get("ready", false), "both reports reached 60 ticks after A's autopilot finished (%s)" % result.get("why", ""))
	if result.get("ready", false):
		check(result.moved >= 32.0, "B saw A move %.1f px right of where B first saw it (>= 32)" % result.moved)
		check(result.gap <= 1.0, "60+ ticks after A stopped, B's view of A is within 1.0 px of A's reconciled position (%.3f px, tick %d)"
			% [result.gap, result.tick])
	return true


## Read both reports. A's lines: "tick=T id=I phase=P self=x,y peerJ=x,y ...". Ready once A has a `done` line and both
## reports have a line 60+ ticks past A's first `done` tick.
func _evaluate(arep: String, brep: String) -> Dictionary:
	var a := _read_report(arep)
	var b := _read_report(brep)
	if a.is_empty() or b.is_empty():
		return {"ready": false, "why": "no report lines yet"}
	var a_id: int = a[0].id
	var done_tick := -1
	for l: Dictionary in a:
		if l.phase == "done":
			done_tick = l.tick
			break
	if done_tick < 0:
		return {"ready": false, "why": "A not done (last phase %s)" % a[-1].phase}
	var a_late: Dictionary = {}
	for l: Dictionary in a:
		if l.tick >= done_tick + 60:
			a_late = l
	var first_seen := INF
	var max_seen := -INF
	var b_late: Dictionary = {}
	for l: Dictionary in b:
		if not l.peers.has(a_id):
			continue
		var x: float = (l.peers[a_id] as Vector2).x
		if first_seen == INF:
			first_seen = x
		max_seen = maxf(max_seen, x)
		if l.tick >= done_tick + 60:
			b_late = l
	if a_late.is_empty() or b_late.is_empty() or first_seen == INF:
		return {"ready": false, "why": "waiting for ticks past %d" % (done_tick + 60)}
	return {"ready": true, "why": "A done at tick %d" % done_tick, "moved": max_seen - first_seen,
		"gap": (b_late.peers[a_id] as Vector2).distance_to(a_late.own), "tick": b_late.tick}


func _read_report(path: String) -> Array:
	var out := []
	if not FileAccess.file_exists(path):
		return out
	var text := FileAccess.get_file_as_string(path)
	for line in text.split("\n", false):
		var l := {"peers": {}}
		for part in line.strip_edges().split(" ", false):
			var kv := part.split("=")
			if kv.size() != 2:
				continue
			match kv[0]:
				"tick":
					l.tick = int(kv[1])
				"id":
					l.id = int(kv[1])
				"phase":
					l.phase = kv[1]
				"self":
					l.own = _vec(kv[1])
				_:
					if kv[0].begins_with("peer"):
						l.peers[int(kv[0].substr(4))] = _vec(kv[1])
		if l.has("tick") and l.has("id") and l.has("phase") and l.has("own"):
			out.append(l)
	return out


func _vec(s: String) -> Vector2:
	var p := s.split(",")
	return Vector2(float(p[0]), float(p[1])) if p.size() == 2 else Vector2.ZERO


func _wait_for_text(path: String, text: String, timeout: float) -> bool:
	var until := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < until:
		if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path).contains(text):
			return true
		await create_timer(0.1, true, false, true).timeout
	return false


func _print_logs(paths: Array) -> void:
	for path: String in paths:
		var label := path.get_file()
		if not FileAccess.file_exists(path):
			check(false, "log %s exists" % label)
			continue
		var text := FileAccess.get_file_as_string(path)
		print("---- %s ----" % label)
		print(text.strip_edges())
		print("---- end %s ----" % label)
		check(not text.contains("SCRIPT ERROR") and not text.contains("Parse Error"), "%s has no script or parse errors" % label)


func _any_running() -> bool:
	for pid in _pids:
		if pid > 0 and OS.is_process_running(pid):
			return true
	return false


func _kill_all() -> void:
	for pid in _pids:
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)


func _delete_files() -> void:
	for path in _files:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
