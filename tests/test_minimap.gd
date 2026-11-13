extends SceneTree
## Headless minimap tests (#23). Run: godot --headless --path . -s tests/test_minimap.gd
## Builds real Level/Player/FogOfWar worlds and drives real physics/process
## frames; observes the minimap through its public queries. Exits 1 on any
## failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAIN_SCENE := preload("res://scenes/main.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_unseen_tile_transparent_until_seen()
	await test_whole_level_without_live_fog()
	await test_only_changed_rows_rewritten()
	await test_markers_appear_once_seen()
	await test_extract_marker_open_only_when_powered()
	await test_player_dot_follows_player()
	await test_m_toggles_minimap()
	await test_main_scene_has_minimap_top_right()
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
func make_world(player_at: Vector2, with_fog := true, with_raid := false) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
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
	var raid: Raid = null
	if with_raid:
		raid = Raid.new()
		raid.level_path = NodePath("../Level")
		raid.player_path = NodePath("../Player")
		root_node.add_child(raid)
	var hud := CanvasLayer.new()
	root_node.add_child(hud)
	var mm := Minimap.new()
	mm.setup(level, player, fog, raid)
	hud.add_child(mm)
	await step()
	return {"root": root_node, "level": level, "player": player, "fog": fog, "raid": raid, "minimap": mm}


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


## Names of the minimap's markers of a kind ("extract" or "switch").
func marker_names(mm: Minimap, kind: String) -> Array[String]:
	var out: Array[String] = []
	for m in mm.markers():
		if m.kind == kind:
			out.append(m.name)
	return out


func marker(mm: Minimap, marker_name: String) -> Dictionary:
	for m in mm.markers():
		if m.name == marker_name:
			return m
	return {}


func test_markers_appear_once_seen() -> void:
	var w := await make_world(feet_on(6, 66))
	var mm: Minimap = w.minimap
	var ex := marker_names(mm, "extract")
	check(not ex.has("MID WEST"), "M4: MID WEST extract (middle storey) has no marker before it is seen (%s)" % [ex])
	check(not ex.has("ROOF EAST"), "M4: ROOF EAST extract has no marker before it is seen")
	check(marker_names(mm, "switch").is_empty(), "M4: power switch has no marker before it is seen")
	w.player.global_position = feet_on(10, 44)
	await step()
	ex = marker_names(mm, "extract")
	check(ex.has("MID WEST"), "M4: MID WEST marker appears once its tiles are seen (%s)" % [ex])
	check(not ex.has("ROOF EAST"), "M4: ROOF EAST still has no marker")
	w.player.global_position = feet_on(60, 22)
	await step()
	check(marker_names(mm, "switch").size() == 1, "M4: power switch marker appears once its tile is seen")
	check(marker_names(mm, "extract").has("MID WEST"), "M4: a seen extract keeps its marker after the player leaves")
	for m in mm.markers():
		check(m.kind in ["extract", "switch"], "M4: marker %s is an extract or the switch (enemies never shown)" % m.name)
	teardown(w)


func test_extract_marker_open_only_when_powered() -> void:
	var w := await make_world(feet_on(6, 66), false, true) # no fog: every marker shown
	var mm: Minimap = w.minimap
	check(marker(mm, "GROUND EAST").get("open") == true, "M5: a fixed extract's marker is open (glows)")
	check(marker(mm, "SERVICE LIFT").get("open") == false, "M5: the unpowered lift's marker is closed (no glow)")
	var raid: Raid = w.raid
	w.player.global_position = w.level.power_switch_pos
	await step()
	await step()
	check(raid.power_switch.try_flip(), "M5: the power switch flips")
	await step()
	check(marker(mm, "SERVICE LIFT").get("open") == true, "M5: once powered, the lift's marker is open")
	teardown(w)


func test_player_dot_follows_player() -> void:
	var w := await make_world(feet_on(6, 66))
	var mm: Minimap = w.minimap
	# Worked example: feet (104, 1056), dot one tile up -> tile (6.5, 65.5).
	# 128x64 window clamped to the 160x68 level: origin (0, 4); +1 px border.
	check(mm.player_dot() == Vector2(7, 62), "M6: dot at spawn is (7, 62) (got %s)" % mm.player_dot())
	w.player.global_position = feet_on(80, 44) # tile (80.5, 43.5), window origin (16, 4)
	await step()
	check(mm.player_dot() == Vector2(65, 40), "M6: dot follows the player to (65, 40) (got %s)" % mm.player_dot())
	check(Rect2(Vector2.ZERO, mm.size).has_point(mm.player_dot()), "M6: the dot is inside the panel (size %s)" % mm.size)
	teardown(w)


func press_toggle() -> void:
	var ev := InputEventAction.new()
	ev.action = "toggle_minimap"
	ev.pressed = true
	root.push_input(ev)
	var up := InputEventAction.new()
	up.action = "toggle_minimap"
	up.pressed = false
	root.push_input(up)


func test_m_toggles_minimap() -> void:
	check(InputMap.has_action("toggle_minimap"), "M7: toggle_minimap is a real input action")
	var bound_m := false
	if InputMap.has_action("toggle_minimap"):
		for e in InputMap.action_get_events("toggle_minimap"):
			if e is InputEventKey and (e as InputEventKey).physical_keycode == KEY_M:
				bound_m = true
	check(bound_m, "M7: toggle_minimap is bound to M")
	var w := await make_world(feet_on(6, 66))
	var mm: Minimap = w.minimap
	check(mm.visible, "M7: the minimap starts shown")
	press_toggle()
	await process_frame
	check(not mm.visible, "M7: M hides the minimap")
	press_toggle()
	await process_frame
	check(mm.visible, "M7: M shows it again")
	teardown(w)


func test_main_scene_has_minimap_top_right() -> void:
	var main: Node2D = MAIN_SCENE.instantiate()
	root.add_child(main)
	await process_frame
	var mm: Minimap = null
	for c in main.get_node("HUD").get_children():
		if c is Minimap:
			mm = c
	check(mm != null, "M8: main scene HUD has a Minimap")
	if mm != null:
		var r := mm.get_global_rect()
		var vp := root.get_visible_rect().size
		print("M8 minimap rect %s in viewport %s" % [r, vp])
		check(r.end.x <= vp.x - 4.0 and r.end.x >= vp.x - 16.0, "M8: minimap hugs the right edge")
		check(r.position.y >= 22.0 and r.position.y <= 40.0, "M8: minimap sits just below the raid timer")
		check(r.size.x <= 140.0 and r.size.y <= 70.0, "M8: minimap is about 128x64")
		var crosshair: Control = main.get_node("HUD/Crosshair")
		check(mm.get_index() < crosshair.get_index(), "M8: the crosshair draws over the minimap")
	main.free()
