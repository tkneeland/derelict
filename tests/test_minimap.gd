extends SceneTree
## Headless minimap tests (#23). Run: godot --headless --path . -s tests/test_minimap.gd
## Builds real Level/Player/FogOfWar worlds and drives real physics/process
## frames; observes the minimap through its public queries. Exits 1 on any
## failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_unseen_tile_transparent_until_seen()
	await test_whole_level_without_live_fog()
	await test_only_changed_rows_rewritten()
	print("minimap tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


# --- fixtures ---------------------------------------------------------------

func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


## Level + real Player + optional FogOfWar + Minimap under a fresh root.
func make_world(player_at: Vector2, with_fog := true) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.new()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = player_at
	var fog: FogOfWar = null
	if with_fog:
		fog = FogOfWar.new()
		fog.setup(level, player, null)
		root_node.add_child(fog)
	var hud := CanvasLayer.new()
	root_node.add_child(hud)
	var mm := Minimap.new()
	mm.setup(level, player, fog)
	hud.add_child(mm)
	await step()
	return {"root": root_node, "level": level, "player": player, "fog": fog, "minimap": mm}


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()


## At least one full physics tick and one process frame since the call.
func step() -> void:
	await physics_frame
	await process_frame
	await physics_frame


# --- tests -------------------------------------------------------------------

func test_unseen_tile_transparent_until_seen() -> void:
	# Spawn is on the ground storey; the top storey's west shell wall is behind two floors.
	var w := await make_world(feet_on(6, 66))
	var mm: Minimap = w.minimap
	var wall := Vector2i(1, 10) # solid shell, top storey
	var air := Vector2i(10, 10) # open air, top storey
	check(mm.pixel(wall).a == 0.0, "M1: unseen solid tile is transparent on the minimap")
	check(mm.pixel(air).a == 0.0, "M1: unseen open air is transparent on the minimap")
	var seen_ground := Vector2i(6, 66) # floor under the player's feet
	check(mm.pixel(seen_ground).a > 0.0, "M1: the floor the player stands on is drawn")
	w.player.global_position = feet_on(6, 22)
	await step()
	var cw := mm.pixel(wall)
	var ca := mm.pixel(air)
	check(cw.a > 0.0, "M1: after the player sees it, the solid tile is drawn")
	check(ca.a > 0.0, "M1: after the player sees it, open air is drawn")
	check(cw.get_luminance() > 0.5, "M1: solid tiles are light (lum %.2f)" % cw.get_luminance())
	check(ca.get_luminance() < 0.35, "M1: open explored air is dark-tinted (lum %.2f)" % ca.get_luminance())
	teardown(w)


func test_whole_level_without_live_fog() -> void:
	var far := Vector2i(1, 10) # behind two floors from spawn
	var w := await make_world(feet_on(6, 66), false)
	check(w.minimap.pixel(far).a > 0.0, "M2: with no fog the whole level is shown")
	teardown(w)
	var w2 := await make_world(feet_on(6, 66))
	check(w2.minimap.pixel(far).a == 0.0, "M2: with live fog the far tile is hidden")
	w2.fog.enabled = false
	await step()
	check(w2.minimap.pixel(far).a > 0.0, "M2: disabling the fog shows the whole level")
	w2.fog.enabled = true
	await step()
	check(w2.minimap.pixel(far).a == 0.0, "M2: re-enabling the fog hides unseen tiles again")
	check(w2.minimap.pixel(Vector2i(6, 66)).a > 0.0, "M2: and seen tiles stay drawn")
	teardown(w2)


## Records the minimap's rows rewritten after every physics tick.
class RowProbe extends Node:
	var mm: Minimap
	var rows := PackedInt32Array()

	func _init() -> void:
		process_physics_priority = 200

	func _physics_process(_delta: float) -> void:
		rows.append(mm.last_rows_rewritten)


func test_only_changed_rows_rewritten() -> void:
	var w := await make_world(feet_on(6, 66))
	var probe := RowProbe.new()
	probe.mm = w.minimap
	w.root.add_child(probe)
	await step()
	await step()
	var still := probe.rows.slice(probe.rows.size() - 2)
	check(still == PackedInt32Array([0, 0]), "M3: standing still rewrites no rows (got %s)" % still)
	# Step onto the top storey: only rows near the new view change.
	probe.rows.clear()
	w.player.global_position = feet_on(30, 22)
	await step()
	await step()
	var max_n := 0
	for n in probe.rows:
		max_n = maxi(max_n, n)
	check(max_n > 0 and max_n < Level.H, "M3: a move rewrites some rows, not all (max %d of %d)" % [max_n, Level.H])
	teardown(w)
