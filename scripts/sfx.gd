class_name Sfx
extends Node
## Sound effects (#20). Presentation only: decides nothing, so a headless server
## can ignore it. Static API; the first call adds one Sfx node to the tree root
## (kept across scene reloads, and it processes while paused so end-of-raid
## stings play). Each sound has a small round-robin voice pool.
## World sounds: play_at() (AudioStreamPlayer2D). Out of the player's line of
## sight while an enabled fog is live they still play, quieter and low-passed
## (the muffled bus). Player, UI and raid sounds: play().

const BUS := &"SFX"
const MUFFLED_BUS := &"SFX Muffled"
const MUFFLED_DB := -9.0
const MUFFLED_CUTOFF_HZ := 900.0
const MAX_DISTANCE := 900.0
const DIR := "res://assets/sfx/"

## name -> [voices, pitch jitter (+/- fraction)]
const SOUNDS := {
	&"shot": [6, 0.07],
	&"empty_click": [2, 0.0],
	&"reload_start": [1, 0.0],
	&"reload_finish": [1, 0.0],
	&"impact_wall": [6, 0.08],
	&"hit_dummy": [4, 0.06],
	&"dummy_death": [2, 0.0],
	&"player_hurt": [2, 0.05],
	&"player_death": [1, 0.0],
	&"jump": [2, 0.05],
	&"land": [2, 0.05],
	&"step": [3, 0.08],
	&"ladder": [2, 0.08],
	&"inv_pickup": [2, 0.0],
	&"inv_place": [2, 0.0],
	&"timer_warning": [1, 0.0],
	&"timer_tick": [2, 0.0],
	&"extract_tick": [2, 0.0],
	&"extract_success": [1, 0.0],
	&"sting": [1, 0.0],
	&"power_switch": [1, 0.0],
}

## Test sink: when an Array, every call appends
## {name, positional, pos, muffled, bus, volume_db}. Playback still happens.
static var sink: Variant = null
## Headless runs (tests, a dedicated server) record but play nothing, so no
## playback is alive when they quit. test_sfx.gd turns this on to exercise the
## real playback path on the Dummy audio driver.
static var play_headless := false

static var _node: Sfx
static var _rng := RandomNumberGenerator.new()
static var _started := 0

var _pools := {} # "name:2d" / "name" -> {players: Array, next: int}


## The imported stream for a sound, or null. Not cached here: a static cache would
## outlive the tree (ResourceCache already shares loaded streams).
static func stream(sound: StringName) -> AudioStream:
	var path := DIR + String(sound) + ".wav"
	return load(path) if SOUNDS.has(sound) and ResourceLoader.exists(path) else null


## Non-positional sound (player, UI, raid).
static func play(sound: StringName, volume_db := 0.0) -> void:
	_emit(sound, false, Vector2.ZERO, false, volume_db)


## Positional world sound at pos; muffled when out of the player's sight.
static func play_at(sound: StringName, pos: Vector2, volume_db := 0.0) -> void:
	var muffled := not FogOfWar.point_in_sight(pos)
	_emit(sound, true, pos, muffled, volume_db + (MUFFLED_DB if muffled else 0.0))


## SFX bus volume (the player-facing setting).
static func set_volume_db(db: float) -> void:
	_ensure_buses()
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS), db)


static func volume_db() -> float:
	_ensure_buses()
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(BUS))


## Voices started since load (a playback-path probe for tests).
static func voices_started() -> int:
	return _started


## Stops every voice (e.g. before quitting, so no playback outlives the tree).
static func stop_all() -> void:
	if is_instance_valid(_node):
		for p in _node.get_children():
			p.call("stop")


## Pick-up / place sounds for an inventory's grid moves.
static func watch_inventory(inv: Inventory) -> void:
	if not inv.placed.is_connected(_on_placed):
		inv.placed.connect(_on_placed)
		inv.removed.connect(_on_removed)


static func _on_placed(_stack: ItemStack) -> void:
	play(&"inv_place")


static func _on_removed(_stack: ItemStack) -> void:
	play(&"inv_pickup")


static func _emit(sound: StringName, positional: bool, pos: Vector2, muffled: bool, volume_db: float) -> void:
	var bus := MUFFLED_BUS if muffled else BUS
	if sink is Array:
		(sink as Array).append({"name": sound, "positional": positional, "pos": pos, "muffled": muffled,
			"bus": bus, "volume_db": volume_db})
	if not SOUNDS.has(sound):
		push_warning("Sfx: unknown sound %s" % sound)
		return
	if DisplayServer.get_name() == "headless" and not play_headless:
		return
	var n := _instance()
	if n == null:
		return
	if n.is_inside_tree():
		n._play(sound, positional, pos, bus, volume_db)
	else:
		n._play.call_deferred(sound, positional, pos, bus, volume_db)


static func _instance() -> Sfx:
	if is_instance_valid(_node):
		return _node
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	_ensure_buses()
	_node = Sfx.new()
	_node.name = "Sfx"
	_node.process_mode = Node.PROCESS_MODE_ALWAYS
	tree.root.add_child.call_deferred(_node) # the root may be busy building the main scene
	return _node


static func _ensure_buses() -> void:
	if AudioServer.get_bus_index(BUS) == -1:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, BUS)
		AudioServer.set_bus_send(i, &"Master")
	if AudioServer.get_bus_index(MUFFLED_BUS) == -1:
		AudioServer.add_bus()
		var j := AudioServer.bus_count - 1
		AudioServer.set_bus_name(j, MUFFLED_BUS)
		AudioServer.set_bus_send(j, BUS)
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = MUFFLED_CUTOFF_HZ
		AudioServer.add_bus_effect(j, lp)


func _play(sound: StringName, positional: bool, pos: Vector2, bus: StringName, volume_db: float) -> void:
	var s := stream(sound)
	if s == null:
		return
	var p: Node = _voice(sound, positional)
	var jitter: float = SOUNDS[sound][1]
	p.set("stream", s)
	p.set("bus", bus)
	p.set("volume_db", volume_db)
	p.set("pitch_scale", _rng.randf_range(1.0 - jitter, 1.0 + jitter) if jitter > 0.0 else 1.0)
	if positional:
		(p as AudioStreamPlayer2D).global_position = pos
	p.call("play")
	_started += 1


func _voice(sound: StringName, positional: bool) -> Node:
	var key := String(sound) + (":2d" if positional else "")
	if not _pools.has(key):
		var players: Array[Node] = []
		for i in int(SOUNDS[sound][0]):
			var p: Node
			if positional:
				var p2 := AudioStreamPlayer2D.new()
				p2.max_distance = MAX_DISTANCE
				p = p2
			else:
				p = AudioStreamPlayer.new()
			add_child(p)
			players.append(p)
		_pools[key] = {"players": players, "next": 0}
	var pool: Dictionary = _pools[key]
	var player: Node = pool.players[pool.next]
	pool.next = (pool.next + 1) % pool.players.size()
	return player
