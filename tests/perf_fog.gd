extends SceneTree
## Headless fog compute budget (P1, AC2). Run: godot --headless --path . -s tests/perf_fog.gd
## Times the full FogOfWar physics tick (sight polygon, +12 px grow, tile
## classification, the fade step and the fog texture upload) with the real GameCamera
## following, at 234 eyes: every 2 tiles across all three storeys. The HUD
## minimap (#23) is live and its per-tick refresh is counted in each sample.
## Timing is machine-dependent, so this is not part of TEST_CMD. Exits 1 over budget.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16
const AVG_BUDGET_USEC := 2500
const P99_BUDGET_USEC := 4000
const TICKS_PER_EYE := 3
const WARMUP_EYES := 20


## Records the fog's tick cost after it runs (higher physics priority).
class TickProbe extends Node:
	var fog: FogOfWar
	var minimap: Minimap
	var recording := false
	var usec := PackedInt32Array()
	var mm_usec := PackedInt32Array()
	var faded := PackedInt32Array()
	var fade_usec := PackedInt32Array()

	func _init() -> void:
		process_physics_priority = 200

	func _physics_process(_delta: float) -> void:
		if recording:
			usec.append(fog.last_tick_usec + minimap.last_update_usec)
			mm_usec.append(minimap.last_update_usec)
			faded.append(fog.last_tiles_faded)
			fade_usec.append(fog.last_fade_usec)


func _initialize() -> void:
	await process_frame
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.set_physics_process(false) # teleported eye positions hold still
	var cam := GameCamera.new()
	var r := level.world_rect()
	cam.limit_left = int(r.position.x)
	cam.limit_top = int(r.position.y)
	cam.limit_right = int(r.end.x)
	cam.limit_bottom = int(r.end.y)
	cam.target_path = NodePath("../Player")
	root_node.add_child(cam)
	var fog := FogOfWar.new()
	fog.setup(level, player, cam)
	root_node.add_child(fog)
	var hud := CanvasLayer.new()
	root_node.add_child(hud)
	var mm := Minimap.new()
	mm.setup(level, player, fog)
	hud.add_child(mm)
	var probe := TickProbe.new()
	probe.fog = fog
	probe.minimap = mm
	root_node.add_child(probe)

	var eyes: Array[Vector2] = []
	for floor_row in [22, 44, 66]:
		for x in range(2, Level.W - 2, 2):
			eyes.append(Vector2(x * TILE + 8, floor_row * TILE))

	for i in WARMUP_EYES:
		player.global_position = eyes[i]
		for t in TICKS_PER_EYE:
			await physics_frame
	await physics_frame
	probe.recording = true
	for e in eyes:
		player.global_position = e
		for t in TICKS_PER_EYE:
			await physics_frame
	await physics_frame
	probe.recording = false

	var samples := Array(probe.usec)
	samples.sort()
	var n := samples.size()
	var total := 0
	for s in samples:
		total += s
	var avg := float(total) / n
	var p99: int = samples[mini(int(ceil(n * 0.99)) - 1, n - 1)]
	var mx: int = samples[n - 1]
	var faded_total := 0
	var faded_max := 0
	for v in probe.faded:
		faded_total += v
		faded_max = maxi(faded_max, v)
	var mms: Array[int] = []
	mms.assign(Array(probe.mm_usec))
	mms.sort()
	var mm_total := 0
	for v in mms:
		mm_total += v
	print("P1 minimap share: avg_usec=%.0f p99_usec=%d max_usec=%d" % [float(mm_total) / mms.size(), mms[mini(int(ceil(mms.size() * 0.99)) - 1, mms.size() - 1)], mms[mms.size() - 1]])
	print("P1 fog tick: eyes=%d ticks=%d avg_usec=%.0f p99_usec=%d max_usec=%d" % [eyes.size(), n, avg, p99, mx])
	print("P1 tiles faded per tick: avg=%.1f max=%d (of %d)" % [float(faded_total) / probe.faded.size(), faded_max, Level.W * Level.H])
	var fades: Array[int] = []
	fades.assign(Array(probe.fade_usec))
	fades.sort()
	var fade_total := 0
	for v in fades:
		fade_total += v
	print("P1 fade + upload share: avg_usec=%.0f p99_usec=%d max_usec=%d" % [float(fade_total) / fades.size(), fades[mini(int(ceil(fades.size() * 0.99)) - 1, fades.size() - 1)], fades[fades.size() - 1]])
	var failed := 0
	if avg <= AVG_BUDGET_USEC:
		print("PASS: P1 avg %.0f us <= %d us" % [avg, AVG_BUDGET_USEC])
	else:
		failed += 1
		printerr("FAIL: P1 avg %.0f us > %d us" % [avg, AVG_BUDGET_USEC])
	if p99 <= P99_BUDGET_USEC:
		print("PASS: P1 p99 %d us <= %d us" % [p99, P99_BUDGET_USEC])
	else:
		failed += 1
		printerr("FAIL: P1 p99 %d us > %d us" % [p99, P99_BUDGET_USEC])
	if eyes.size() != 234:
		failed += 1
		printerr("FAIL: P1 expected 234 eyes, got %d" % eyes.size())
	root_node.free()
	quit(1 if failed > 0 else 0)
