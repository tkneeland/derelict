extends SceneTree
## By-hand server tick-time check (#266 D4, S4.4). Not a test_*.gd, so tests/run_all.sh never runs it (timing varies with
## machine load; tests/test_net_mobs.gd prints the same numbers, report only).
## Run: godot --headless --path . -s tests/perf_net_server.gd
## One server with the level's full mob roster (seed 4242) and 8 test avatars with no network, 600 server ticks; each
## tick's events, NetServer.step and (every 3rd tick) snapshot_for of all 8 viewers is timed in wall ms. Prints p50, p95
## and max, and exits 1 when p95 is not under the 16.6 ms of one 60 Hz tick.

const NetHarness := preload("res://tests/net_harness.gd")
const TICKS := 600
const AVATARS := 8
const P95_LIMIT_MS := 16.6


func _initialize() -> void:
	var H := NetHarness.new(self)
	H.arm_watchdog(120.0)
	await process_frame
	var ok: bool = await H.perf_start(AVATARS)
	var code := 1
	if ok:
		var r: Dictionary = await H.perf_run(TICKS)
		var p50 := NetHarness.percentile(r.ms, 0.5)
		var p95 := NetHarness.percentile(r.ms, 0.95)
		var worst := NetHarness.percentile(r.ms, 1.0)
		print("server tick p50 %.3f ms, p95 %.3f ms, max %.3f ms over %d ticks (%d avatars, %d mobs, mean %.1f mob and body entries per snapshot)" % [
			p50, p95, worst, r.ticks, H.S.server.peers.size(), H.S.server.mobs.count(), r.relevant])
		if r.ticks == TICKS and p95 < P95_LIMIT_MS:
			print("PASS: p95 %.3f ms < %.1f ms" % [p95, P95_LIMIT_MS])
			code = 0
		else:
			print("FAIL: p95 %.3f ms is not under %.1f ms" % [p95, P95_LIMIT_MS])
	H.cleanup()
	quit(code)
