extends SceneTree
## Headless Player tests against a real Level. Run: godot --headless --path . -s tests/test_player.gd
## Players run under the real physics loop (await physics_frame); inputs go through the Input singleton.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MAIN_SCENE := preload("res://scenes/main.tscn")
const T := Level.TILE
const LADDER_COL := 96 # ground-storey ladder, rows 44..65; floor top at row 66

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_debug_weight_keys_gated()
	await test_debug_raid_keys_gated()
	await test_hud_hides_debug_readouts()
	await test_collider_is_per_instance()
	await test_embed_helper_detects_overlap()
	await test_layers_from_constants()
	await test_ladder_grab_needs_headroom()
	await test_crouched_ladder_top_climbs_down()
	await test_ladder_snap_respects_collision()
	await test_auto_reload_after_last_round()
	await test_stashed_gun_keeps_magazine()
	print("player tests: %d checks, %d failed" % [_checks, _failures])
	Input.flush_buffered_events()
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func action_event(action: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


## Real Level + one Player standing at (x, feet y). Returns {root, level, player}.
func make_world(x: float, y: float) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(x, y)
	return {"root": root_node, "level": level, "player": player}


func teardown(w: Dictionary) -> void:
	Input.action_release("move_up")
	Input.action_release("move_down")
	Input.action_release("fire")
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	w.root.queue_free()


## True when the player's live collider overlaps any solid world tile or body. The query shape is
## shrunk 1px so the physics safe-margin skin (a resting player sits ~0.1px into the floor) is not an overlap.
func embedded(p: Player) -> bool:
	var collider: CollisionShape2D = p.get_node("CollisionShape2D")
	var q := PhysicsShapeQueryParameters2D.new()
	var probe := (collider.shape as RectangleShape2D).duplicate() as RectangleShape2D
	probe.size -= Vector2(1, 1)
	q.shape = probe
	q.transform = p.global_transform * Transform2D(0.0, collider.position)
	q.collision_mask = Layers.WORLD
	q.exclude = [p.get_rid()]
	return not p.get_world_2d().direct_space_state.intersect_shape(q, 1).is_empty()


func test_embed_helper_detects_overlap() -> void:
	var w := make_world(6 * T + 8, 66 * T + 8) # feet inside the floor row
	var p: Player = w.player
	p.set_physics_process(false) # keep it from depenetrating before the query
	await frames(1)
	check(embedded(p), "embed helper reports a player with its feet inside a solid tile")
	teardown(w)
	await frames(1)


func test_layers_from_constants() -> void:
	var p: Player = PLAYER_SCENE.instantiate()
	root.add_child(p)
	check(p.collision_layer == Layers.PLAYER, "player layer comes from Layers.PLAYER")
	check(p.collision_mask == (Layers.WORLD | Layers.PLATFORM), "player mask is world + platforms")
	p.queue_free()
	await frames(1)


func test_crouched_ladder_top_climbs_down() -> void:
	var w := make_world(96 * T + 8, 44 * T - 1)
	var p: Player = w.player
	w.level.set_cell(Vector2i(96, 42), 0, Level.T_SOLID)
	await frames(3)
	p.global_position = Vector2(96 * T + 8, 44 * T - 1)
	p.velocity = Vector2.ZERO
	p._set_crouch(true)
	await frames(4)
	check(p.crouching and not p.on_ladder, "control: crouched at the ladder top under a ceiling, not yet on the ladder")
	Input.action_press("move_down")
	await frames(20)
	check(p.on_ladder, "S at a crouched ladder top under a low ceiling grabs the ladder")
	check(p.global_position.y > 44 * T, "player climbed down past the ladder top")
	check(not p.crouching, "player stands up on the ladder")
	check(not embedded(p), "player is not embedded after climbing down")
	Input.action_release("move_down")
	teardown(w)
	await frames(1)


func test_debug_weight_keys_gated() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var p: Player = w.player
	root.get_node("/root/Debug").enabled = false
	p._unhandled_input(action_event("weight_up"))
	check(p.weight == 0.0, "weight_up is inert when the debug gate is off")
	root.get_node("/root/Debug").enabled = true
	p._unhandled_input(action_event("weight_up"))
	check(p.weight > 0.0, "weight_up works when the debug gate is on")
	root.get_node("/root/Debug").enabled = false
	var before := p.weight
	p._unhandled_input(action_event("weight_down"))
	check(p.weight == before, "weight_down is inert when the debug gate is off")
	teardown(w)
	await frames(1)


func test_debug_raid_keys_gated() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var raid := Raid.new()
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	w.root.add_child(raid)
	var p: Player = w.player
	root.get_node("/root/Debug").enabled = false
	raid._unhandled_input(action_event("debug_damage"))
	raid._unhandled_input(action_event("debug_short_timer"))
	check(p.hp == p.max_hp, "debug hurt key is inert when the gate is off")
	check(raid.time_left > raid.debug_short_time, "debug short-timer key is inert when the gate is off")
	root.get_node("/root/Debug").enabled = true
	raid._unhandled_input(action_event("debug_damage"))
	check(p.hp < p.max_hp, "debug hurt key works when the gate is on")
	raid._unhandled_input(action_event("debug_short_timer"))
	check(raid.time_left <= raid.debug_short_time, "debug short-timer key works when the gate is on")
	teardown(w)
	await frames(1)


func test_hud_hides_debug_readouts() -> void:
	var main: Node = MAIN_SCENE.instantiate()
	root.add_child(main)
	await frames(2)
	var hud: CanvasLayer = main.get_node("HUD")
	var label: Label = main.get_node("HUD/Label")
	root.get_node("/root/Debug").enabled = false
	hud._process(0.0)
	check(label.text.contains("HP") and label.text.contains("[ammo"), "HUD keeps HP and ammo with the gate off")
	check(not label.text.contains("A/D run"), "HUD hides the controls hint with the gate off")
	check(label.text.contains("WEIGHT"), "HUD keeps the plain WEIGHT readout with the gate off")
	check(not label.text.contains("jump x") and not label.text.contains("climb x"), "HUD hides the jump/climb multipliers with the gate off")
	check(not label.text.contains("debug:"), "HUD hides the debug key hint with the gate off")
	root.get_node("/root/Debug").enabled = true
	hud._process(0.0)
	check(label.text.contains("A/D run") and label.text.contains("jump x"), "HUD shows hints and weight readout with the gate on")
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	main.queue_free()
	await frames(1)


func test_collider_is_per_instance() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var a: Player = w.player
	var b: Player = PLAYER_SCENE.instantiate()
	b.level_path = NodePath("../Level")
	w.root.add_child(b)
	b.global_position = Vector2(30 * T, 3 * T) # mid-air for the whole test, so it cannot crouch
	var shape_a: RectangleShape2D = a.get_node("CollisionShape2D").shape
	var shape_b: RectangleShape2D = b.get_node("CollisionShape2D").shape
	shape_a.size = Vector2(4, 4)
	check(shape_b.size == Player.STAND_SIZE, "resizing one player's shape leaves another's untouched")
	shape_a.size = Player.STAND_SIZE
	await frames(5) # a settles on the floor
	Input.action_press("move_down")
	await frames(3)
	check(a.crouching, "grounded player crouches")
	check(not b.crouching, "airborne player does not crouch")
	check(shape_a.size == Player.CROUCH_SIZE and shape_b.size == Player.STAND_SIZE, "crouching one player does not shrink another's collider")
	teardown(w)
	await frames(1)


## Crouches on the foot of the ground-storey ladder, then holds W. Returns the player (world in meta "w").
func crouch_then_climb(ceiling: bool) -> Dictionary:
	var w := make_world(LADDER_COL * T + 8, 66 * T)
	var p: Player = w.player
	if ceiling:
		# Replace the ladder cell two rows up with solid: a crouched player fits under it, a standing one does not.
		w.level.set_cell(Vector2i(LADDER_COL, 64), 0, Level.T_SOLID)
	await frames(3)
	Input.action_press("move_down")
	await frames(3)
	Input.action_release("move_down")
	Input.action_press("move_up")
	await frames(3)
	return w


func test_ladder_grab_needs_headroom() -> void:
	var w := await crouch_then_climb(false)
	check(w.player.on_ladder, "control: crouched player with headroom grabs the ladder")
	teardown(w)
	await frames(1)
	w = await crouch_then_climb(true)
	var p: Player = w.player
	check(p.crouching, "crouched player under a ceiling stays crouched")
	check(not p.on_ladder, "no ladder grab into a ceiling")
	check(not embedded(p), "player is not embedded in the ceiling")
	teardown(w)
	await frames(1)


func test_ladder_snap_respects_collision() -> void:
	var cx := LADDER_COL * T + 8.0
	var w := make_world(cx - 6.0, 66 * T) # inside the ladder column, off its centre line
	# A thin wall just right of the player (1px gap) that the snap to the ladder centre would cross.
	var wall := StaticBody2D.new()
	wall.collision_layer = Layers.WORLD
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(4, 300)
	shape.shape = rect
	wall.add_child(shape)
	w.root.add_child(wall)
	wall.global_position = Vector2(cx + 3.0, 66 * T - 100.0)
	var p: Player = w.player
	await frames(3)
	Input.action_press("move_up")
	await frames(8)
	check(p.on_ladder, "player grabbed the ladder")
	check(p.global_position.x < cx - 0.5, "ladder snap stops at the wall instead of crossing it")
	check(not embedded(p), "ladder snap does not embed the player in the wall")
	teardown(w)
	await frames(1)


func test_auto_reload_after_last_round() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var p: Player = w.player
	await frames(2)
	p.ammo = 1
	Input.action_press("fire")
	await frames(1)
	Input.action_release("fire")
	check(p.ammo == 0, "last round was fired")
	check(p.reloading, "magazine starts reloading as soon as it empties, without another trigger pull")
	await frames(int(p.gun.reload_time * 60.0) + 6)
	check(not p.reloading and p.ammo == p.gun.magazine_size, "reload completes and refills the magazine")
	teardown(w)
	await frames(1)


## Owner request on #11: a gun item keeps its magazine count. Stash a half-empty pistol in a crate and take it
## back: the magazine must not refill.
func test_stashed_gun_keeps_magazine() -> void:
	var w := make_world(6 * T + 8, 66 * T)
	var p: Player = w.player
	var bag := Inventory.new()
	var crate := Inventory.new(4, 4)
	var pistol := ItemStack.new(ItemRegistry.get_def(&"pistol"))
	bag.auto_place(pistol)
	p.inventory = bag
	bag.changed.connect(func() -> void: p.sync_guns(Main.carried_guns(bag))) # what Main wires up in a raid
	p.equip(Main.carried_guns(bag))
	await frames(1)
	check(p.gun != null and p.gun.id == &"pistol", "pistol equipped from the bag")
	var full := p.gun.magazine_size
	check(p.ammo == full, "a never-fired gun item starts with a full magazine")
	p.ammo = 3
	crate.auto_place(pistol) # stash it in the crate
	check(p.gun == null, "stashed pistol is no longer equipped")
	check(pistol.mag == 3, "the gun item remembers its magazine (3)")
	bag.auto_place(pistol) # pick it back up
	check(p.gun != null and p.gun.id == &"pistol", "picked-up pistol is equipped again")
	check(p.ammo == 3, "picking the gun back up does not refill the magazine (got %d of %d)" % [p.ammo, full])
	teardown(w)
	await frames(1)
