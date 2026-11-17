extends SceneTree
## By-hand server tick-time check (#266 D4, S4.4; N7). Not a test_*.gd, so tests/run_all.sh never runs it (timing
## varies with machine load; tests/test_net_mobs.gd prints the same numbers, report only).
## Run: godot --headless --path . -s tests/perf_net_server.gd
## One server with the level's full mob roster (seed 4242) and 8 test avatars with no network, 600 server ticks, each
## a real engine physics frame, in two scenarios (tests/net_harness.gd perf_start, perf_run):
##   spread     each avatar beside a roster mob picked evenly through the spawn order, over the whole map
##   clustered  the 8 side by side in the spawn room, all in each other's sight, holding fire (so every shot's spawn or
##              entry decision and _check_bullets run for every viewer), next to a full swarm and 12 roster mobs, 4 of
##              them killed so their bodies lie there too (R4's worst case for the snapshot size)
## The whole tick is timed from the start of the frame to the end of the last node's _physics_process (the mobs' AI and
## physics, the avatars and the net work all included); the net server logic alone (events, NetServer.step and, every
## 3rd tick, snapshot_for of all 8 viewers) is also printed, labelled as such, with the snapshot sizes (S4.5) and the
## entries the R4 cut dropped. Exits 1 when either scenario's whole-frame p95 is not under the 16.6 ms of one 60 Hz tick.

const NetHarness := preload("res://tests/net_harness.gd")
const TICKS := 600
const AVATARS := 8
const P95_LIMIT_MS := 16.6
const WATCHDOG_SEC := 240.0


func _initialize() -> void:
	var code := 0
	for clustered: bool in [false, true]:
		if not await _scenario(clustered):
			code = 1
	quit(code)


## One scenario: returns true when it ran in full and its whole-frame p95 is under P95_LIMIT_MS.
func _scenario(clustered: bool) -> bool:
	var label := "clustered, holding fire" if clustered else "spread"
	var H := NetHarness.new(self)
	H.arm_watchdog(WATCHDOG_SEC)
	await process_frame
	var ok := false
	if H.perf_start(AVATARS, NetHarness.SEED, clustered):
		var r: Dictionary = await H.perf_run(TICKS, clustered)
		var sv := H.S.server
		var w95 := NetHarness.percentile(r.whole, 0.95)
		print("INFO: S4.4 [%s] server tick (whole physics frame) p50 %.3f ms, p95 %.3f ms, max %.3f ms over %d ticks (%d avatars, %d mobs, %d bullets fired)" % [
			label, NetHarness.percentile(r.whole, 0.5), w95, NetHarness.percentile(r.whole, 1.0), r.whole.size(),
			sv.peers.size(), sv.mobs.count(), sv.bullets])
		print("INFO: S4.4 [%s] engine TIME_PHYSICS_PROCESS (worst frame of each second, physics step included) max %.3f ms over %d samples" % [
			label, NetHarness.percentile(r.monitor, 1.0), r.monitor.size()])
		print("INFO: S4.4 [%s] net server logic only (events, step, snapshots) p50 %.3f ms, p95 %.3f ms, max %.3f ms (mean %.1f mob and body entries per snapshot)" % [
			label, NetHarness.percentile(r.ms, 0.5), NetHarness.percentile(r.ms, 0.95), NetHarness.percentile(r.ms, 1.0), r.relevant])
		print("INFO: S4.5 [%s] snapshot bytes max %d, p95 %d over %d snapshots (largest before the R4 cut %d; %d snapshots cut, %d entries dropped)" % [
			label, sv.snapshot_max, NetServer.size_percentile(sv.snapshot_hist, sv.snapshot_count, 0.95), sv.snapshot_count,
			sv.snapshot_uncut_max, sv.snapshots_cut, sv.snapshot_drops])
		if r.ticks == TICKS and r.whole.size() == TICKS and w95 < P95_LIMIT_MS:
			print("PASS: [%s] whole physics tick p95 %.3f ms < %.1f ms" % [label, w95, P95_LIMIT_MS])
			ok = true
		else:
			print("FAIL: [%s] whole physics tick p95 %.3f ms is not under %.1f ms" % [label, w95, P95_LIMIT_MS])
	H.cleanup()
	await process_frame
	return ok
