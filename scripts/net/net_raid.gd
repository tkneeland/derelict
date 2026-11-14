class_name NetRaid
extends Node2D
## The networked raid root (#154, design.md "Networking"): the same node name (NetRaid) on every peer, so RPC paths
## match. It holds every @rpc method (one script on both sides, so the RPC configs match), builds the Level from the
## server's seed, owns the avatars and drives the tick order. Server logic lives in NetServer, client logic in
## NetClient. Slice 1 is movement only: no mobs, loot, doors, shooting, fog, HUD or profile on this path.
##
## Started by Boot from the launch flags (NetLaunch), or by a test that sets `config` and `standalone = false`.

## Bump when the wire format or the raid rules change; a client refuses a server with another version.
const PROTOCOL_VERSION := 1
const MAX_PEERS := 8
## A client that has not joined (connected and received raid_info) within this fails.
const CONNECT_TIMEOUT_SEC := 10.0
## SERVER and headless CLIENT processes cap their frame rate so a headless process does not spin a full core.
const HEADLESS_MAX_FPS := 120
## Debug autopilot: start once another avatar has been seen for this many consecutive ticks.
const AUTOPILOT_WAIT_TICKS := 30
const PLAYER_SCENE := preload("res://scenes/player.tscn")

signal level_ready

## NetLaunch.parse() result; read from the command line in _ready when empty.
var config := {}
## False in the in-process test harness: never quit the SceneTree, never touch Engine settings.
var standalone := true
var mode := NetLaunch.Mode.OFFLINE
var level: Level
var server: NetServer
var client: NetClient
var my_id := 0
var connected := false
var avatars_node: Node2D
var camera: GameCamera
var report: FileAccess
var autopilot_phase := "wait"
var _autopilot_left := 0
var _peer_seen_ticks := 0
var _connect_timer := 0.0


func _ready() -> void:
	name = "NetRaid"
	if config.is_empty():
		config = NetLaunch.current()
	mode = config.mode
	if standalone and OS.is_debug_build() and float(config.quit_after) > 0.0:
		get_tree().create_timer(float(config.quit_after), true, false, true).timeout.connect(_quit.bind(0))
	if standalone and (mode == NetLaunch.Mode.SERVER or DisplayServer.get_name() == "headless"):
		Engine.max_fps = HEADLESS_MAX_FPS
	var err := OK
	if mode == NetLaunch.Mode.SERVER:
		err = start_server(config.bind, config.port, config.seed)
	elif mode == NetLaunch.Mode.CLIENT:
		err = start_client(config.host, config.port)
	if err != OK:
		print("NET: could not start (%s)" % error_string(err))
		_quit(1)


func _mp() -> SceneMultiplayer:
	return multiplayer as SceneMultiplayer


# --- server -----------------------------------------------------------------

func start_server(bind: String, port: int, seed_value: int) -> Error:
	mode = NetLaunch.Mode.SERVER
	var peer := ENetMultiplayerPeer.new()
	peer.set_bind_ip(bind)
	var err := peer.create_server(port, MAX_PEERS)
	if err != OK:
		return err
	_mp().server_relay = false
	multiplayer.multiplayer_peer = peer
	server = NetServer.new(self)
	_build_level(seed_value if seed_value >= 0 else randi() & 0x7fffffff)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("NET: server listening on %s:%d seed %d" % [bind, port, level.layout_seed])
	return OK


func _on_peer_connected(id: int) -> void:
	if not is_server():
		return
	var avatar := _spawn_avatar(id, Player.NetRole.SERVER)
	server.add_peer(id, avatar)
	var token: String = config.get("token", "") if OS.is_debug_build() else ""
	_net_raid_info.rpc_id(id, [PROTOCOL_VERSION, level.layout_seed, id, server.tick, level.room_ids, token])


func _on_peer_disconnected(id: int) -> void:
	if not is_server():
		return
	var avatar := server.remove_peer(id)
	if avatar != null:
		avatar.queue_free()


func is_server() -> bool:
	return mode == NetLaunch.Mode.SERVER


# --- client -----------------------------------------------------------------

func start_client(host: String, port: int) -> Error:
	mode = NetLaunch.Mode.CLIENT
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(host, port)
	if err != OK:
		return err
	_mp().server_relay = false
	multiplayer.multiplayer_peer = peer
	multiplayer.connected_to_server.connect(func() -> void: connected = true)
	multiplayer.connection_failed.connect(_connection_failed)
	multiplayer.server_disconnected.connect(_server_disconnected)
	return OK


func _connection_failed() -> void:
	print("NET: connection failed")
	_quit(1)


func _server_disconnected() -> void:
	print("NET: disconnected")
	_quit(0)


func _process(delta: float) -> void:
	if mode != NetLaunch.Mode.CLIENT or client != null or multiplayer.multiplayer_peer == null:
		return
	_connect_timer += delta
	if _connect_timer >= CONNECT_TIMEOUT_SEC:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
		_connection_failed()


func _on_raid_info(info: Variant) -> void:
	if typeof(info) != TYPE_ARRAY or (info as Array).is_empty() or typeof(info[0]) != TYPE_INT \
			or int(info[0]) != PROTOCOL_VERSION or (info as Array).size() != 6:
		_refuse("NET: protocol mismatch")
		return
	var token: String = config.get("token", "") if OS.is_debug_build() else ""
	if not token.is_empty() and str(info[5]) != token:
		_refuse("NET: token mismatch")
		return
	_build_level(int(info[1]))
	if PackedStringArray(info[4]) != level.room_ids:
		_refuse("NET: map mismatch")
		return
	my_id = int(info[2])
	var avatar := _spawn_avatar(my_id, Player.NetRole.PREDICTED)
	client = NetClient.new(self, avatar)
	if standalone and DisplayServer.get_name() != "headless":
		camera = GameCamera.new()
		camera.target_path = avatar.get_path()
		add_child(camera)
		camera.apply_limits(level.world_rect())
		camera.make_current()
	if OS.is_debug_build() and not str(config.get("report", "")).is_empty():
		report = FileAccess.open(config.report, FileAccess.WRITE)
	if OS.is_debug_build() and int(config.get("autopilot_ticks", 0)) > 0:
		_autopilot_left = config.autopilot_ticks
		client.input_override = NetInput.new()
	print("NET: joined as peer %d seed %d" % [my_id, level.layout_seed])
	level_ready.emit()


func _refuse(msg: String) -> void:
	print(msg)
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	_quit(1)


func send_input(packet: Array) -> void:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_net_input.rpc_id(1, packet)


func _on_snapshot(s: Variant) -> void:
	if client == null or typeof(s) != TYPE_ARRAY or (s as Array).size() != 4 or typeof(s[0]) != TYPE_INT \
			or typeof(s[1]) != TYPE_INT or typeof(s[2]) != TYPE_ARRAY or typeof(s[3]) != TYPE_ARRAY:
		return
	client.store_snapshot(s)


func spawn_puppet(id: int) -> Player:
	return _spawn_avatar(id, Player.NetRole.PUPPET)


func remove_puppet(p: Player) -> void:
	p.queue_free()


# --- RPCs (the only @rpc methods; only _net_input is any_peer) -----------------

## Client -> server: one input packet. Untyped so every malformed payload reaches validation and is counted.
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _net_input(packet: Variant) -> void:
	if not multiplayer.is_server() or server == null:
		return
	server.receive(multiplayer.get_remote_sender_id(), packet)


@rpc("authority", "call_remote", "reliable")
func _net_raid_info(info: Variant) -> void:
	if multiplayer.is_server():
		return
	_on_raid_info(info)


@rpc("authority", "call_remote", "unreliable_ordered")
func _net_snapshot(s: Variant) -> void:
	if multiplayer.is_server():
		return
	_on_snapshot(s)


# --- tick ---------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if server != null:
		if server.step(delta):
			for id: int in server.peers:
				if server.peers[id].remote:
					_net_snapshot.rpc_id(id, server.snapshot_for(id))
	elif client != null:
		_autopilot()
		if client.input_override == null:
			client.local.update_local_aim()
		client.tick(delta)
		_report_tick()


func _autopilot() -> void:
	if not OS.is_debug_build() or int(config.get("autopilot_ticks", 0)) <= 0:
		return
	match autopilot_phase:
		"wait":
			_peer_seen_ticks = _peer_seen_ticks + 1 if client.puppets.size() >= 1 else 0
			if _peer_seen_ticks >= AUTOPILOT_WAIT_TICKS:
				autopilot_phase = "run"
				client.input_override.move_x = 1.0
				_autopilot_left -= 1 # this tick is the first of the run
		"run":
			if _autopilot_left <= 0:
				autopilot_phase = "done"
				client.input_override.move_x = 0.0
			else:
				_autopilot_left -= 1


var _reported_tick := -1


## Debug hook: one line per snapshot reconciled: its tick, the autopilot phase, this peer's own reconciled position
## and every puppet's drawn position.
func _report_tick() -> void:
	if report == null or client.reconciled_tick == _reported_tick:
		return
	_reported_tick = client.reconciled_tick
	var line := "tick=%d id=%d phase=%s self=%.3f,%.3f" % [_reported_tick, my_id, autopilot_phase,
		client.local.global_position.x, client.local.global_position.y]
	for id: int in client.puppets:
		var p: Player = client.puppets[id]
		line += " peer%d=%.3f,%.3f" % [id, p.global_position.x, p.global_position.y]
	report.store_line(line)
	report.flush()


# --- shared -------------------------------------------------------------------

func _build_level(seed_value: int) -> void:
	level = Level.new()
	level.name = "Level"
	level.layout_seed = seed_value
	level.avoid_rooms = PackedStringArray()
	level.smuggler = true
	add_child(level)
	avatars_node = Node2D.new()
	avatars_node.name = "Avatars"
	add_child(avatars_node)


func _spawn_avatar(id: int, role: Player.NetRole) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = "P%d_%d" % [id, role]
	p.net_role = role
	avatars_node.add_child(p)
	p.set_level(level)
	p.global_position = level.player_spawn
	return p


func _quit(code: int) -> void:
	if report != null:
		report.flush()
	if standalone:
		get_tree().quit(code)


func _exit_tree() -> void:
	if report != null:
		report.close()
		report = null
