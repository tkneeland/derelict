extends SceneTree
## Headless sound tests. Run: godot --headless --path . -s tests/test_sfx.gd
## Sfx.sink records every Sfx call, so the checks never depend on audio output.
## Drives the real Player / Dummy / Projectile / Raid / Inventory. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const DUMMY_SCENE := preload("res://scenes/dummy.tscn")
const TILE := 16

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame # let the root enter the tree before building nodes
	test_every_sound_has_a_stream()
	await test_out_of_sight_positional_sound_is_muffled()
	await test_no_fog_means_no_muffling()
	print("sfx tests: %d checks, %d failed" % [_checks, _failures])
	Sfx.sink = null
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


## Starts a fresh recording and returns the sink.
func record() -> Array:
	Sfx.sink = []
	return Sfx.sink


func names(sink: Array) -> Array:
	return sink.map(func(c: Dictionary) -> StringName: return c.name)


func last_named(sink: Array, sound: StringName) -> Dictionary:
	for i in range(sink.size() - 1, -1, -1):
		if sink[i].name == sound:
			return sink[i]
	return {}


func step() -> void:
	await physics_frame
	await process_frame
	await physics_frame


## Level + real Player (+ optional FogOfWar) under a fresh root.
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
	await step()
	return {"root": root_node, "level": level, "player": player, "fog": fog}


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()


# --- Sfx core -----------------------------------------------------------------

func test_every_sound_has_a_stream() -> void:
	var missing := []
	for s: StringName in Sfx.SOUNDS:
		if Sfx.stream(s) == null:
			missing.append(s)
	check(Sfx.SOUNDS.size() == 21 and missing.is_empty(), "all 21 sounds load a stream (missing %s)" % [missing])


## Fog rule: sound from something you can't see still plays, quieter and muffled.
func test_out_of_sight_positional_sound_is_muffled() -> void:
	var w := await make_world(feet_on(80, 22))
	var sink := record()
	Sfx.play_at(&"hit_dummy", feet_on(94, 22) + Vector2(0, -15)) # behind the cover block
	Sfx.play_at(&"hit_dummy", feet_on(74, 22) + Vector2(0, -15)) # open air, in sight
	check(sink.size() == 2, "two positional calls recorded")
	var hidden: Dictionary = sink[0]
	var seen: Dictionary = sink[1]
	check(hidden.positional and hidden.muffled, "out-of-sight sound is muffled while an enabled fog is live")
	check(hidden.bus == Sfx.MUFFLED_BUS, "muffled sound goes to the low-pass bus")
	check(hidden.volume_db < seen.volume_db, "muffled sound is quieter (%.1f < %.1f dB)" % [hidden.volume_db, seen.volume_db])
	check(not seen.muffled and seen.bus == Sfx.BUS, "in-sight sound plays clear on the SFX bus")
	w.fog.enabled = false
	Sfx.play_at(&"hit_dummy", feet_on(94, 22) + Vector2(0, -15))
	check(not sink[2].muffled, "a disabled fog muffles nothing")
	teardown(w)


func test_no_fog_means_no_muffling() -> void:
	var w := await make_world(feet_on(80, 22), false)
	var sink := record()
	Sfx.play_at(&"hit_dummy", feet_on(94, 22) + Vector2(0, -15))
	check(sink.size() == 1 and not sink[0].muffled and sink[0].bus == Sfx.BUS, "with no fog live, positional sound is clear")
	Sfx.play(&"timer_tick")
	check(not sink[1].positional and sink[1].bus == Sfx.BUS, "UI/raid sounds are non-positional on the SFX bus")
	check(AudioServer.get_bus_index(Sfx.BUS) != -1 and AudioServer.get_bus_index(Sfx.MUFFLED_BUS) != -1, "SFX and muffled buses exist")
	Sfx.set_volume_db(-6.0)
	check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(Sfx.BUS)), -6.0), "SFX bus volume setting applies")
	Sfx.set_volume_db(0.0)
	teardown(w)
