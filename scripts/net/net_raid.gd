class_name NetRaid
extends Node2D
## The networked raid root (#154, design.md "Networking"): the same node name (NetRaid) on every peer, so RPC paths
## match. It holds every @rpc method (one script on both sides, so the RPC configs match), builds the Level from the
## server's seed, owns the avatars and drives the tick order. Server logic lives in NetServer, client logic in
## NetClient. Slice 1 is movement only: no mobs, loot, doors, shooting, fog or HUD. The profile is server-owned (#155):
## the server loads it per player id, pushes it on join and after every change; a client only holds a read-only mirror
## and sends validated intents (NetIntent), never a profile, credits, items or XP.
##
## Started by Boot from the launch flags (NetLaunch), or by a test that sets `config` and `standalone = false`.

## Bump when the wire format or the raid rules change; a client refuses a server with another version.
const PROTOCOL_VERSION := 3 # v3 (#155): the hello carries a player id; profile push and intent packets
## The client's first message is a reliable custom packet (SceneMultiplayer.send_bytes, not an RPC, so the input RPC
## stays the only any_peer method): HELLO_MAGIC, the protocol version (u32), the player id length (u8) and id (UTF-8),
## then the debug token as UTF-8. The server spawns nothing for a peer until a matching hello arrives, and disconnects
## one that sends a bad hello or none.
const HELLO_MAGIC := 0x48
const MAX_HELLO_BYTES := 128
## A connected peer that has not said hello within this is disconnected.
const HELLO_TIMEOUT_SEC := 5.0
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
## The version a client announces. Tests set a stale one to prove the server refuses it; production never changes it.
var hello_version := PROTOCOL_VERSION
## Server: connected peers that have not yet sent a valid hello (peer id -> seconds waiting). They have no avatar.
var _unaccepted := {}
## Server: peers refused (bad or mismatched hello, or no hello in time).
var refused := 0
## Server: every player's profile, keyed by player id (#155).
var profiles := ProfileStore.new()
## Client: the server's profile as last pushed (a read-only mirror: save() never writes). Null until the first push.
var profile: Profile
var profiles_received := 0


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
	_mp().peer_packet.connect(_on_peer_packet)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("NET: server listening on %s:%d seed %d" % [bind, port, level.layout_seed])
	return OK


func _on_peer_connected(id: int) -> void:
	if not is_server():
		return
	_unaccepted[id] = 0.0 # no avatar and no raid_info until the peer's hello checks out


## A custom packet from a peer: the hello (accept the peer, or refuse it before anything spawns), or, once accepted, a
## profile intent (#155).
func _on_peer_packet(id: int, bytes: PackedByteArray) -> void:
	if not is_server():
		return
	if server.peers.has(id):
		_on_intent_packet(id, bytes)
		return
	if not _unaccepted.has(id):
		return # a peer that is neither waiting nor accepted
	_unaccepted.erase(id)
	var hello := decode_hello(bytes)
	if hello.is_empty():
		_refuse_peer(id, "bad hello")
		return
	if int(hello[0]) != PROTOCOL_VERSION:
		_refuse_peer(id, "protocol mismatch (client %d, server %d)" % [int(hello[0]), PROTOCOL_VERSION])
		return
	var token: String = config.get("token", "") if OS.is_debug_build() else ""
	if not token.is_empty() and str(hello[2]) != token:
		_refuse_peer(id, "token mismatch")
		return
	# The player id (#155). DEBUG PLACEHOLDER: #156 replaces it with the SteamID from the auth ticket. A client-chosen id
	# is trusted only in a debug build; a release server ignores it and gives the peer a guest id with an in-memory
	# profile, so a release client can never name (and so open) another player's profile.
	var debug_id := OS.is_debug_build()
	var player_id: String = str(hello[1]) if debug_id else "guest_%d" % id
	if not ProfileStore.valid_id(player_id):
		_refuse_peer(id, "bad player id")
		return
	for other: NetServer.Peer in server.peers.values():
		if other.player_id == player_id:
			_refuse_peer(id, "player id in use")
			return
	var opened := profiles.open(player_id, debug_id)
	var avatar := _spawn_avatar(id, Player.NetRole.SERVER)
	server.add_peer(id, avatar)
	var p: NetServer.Peer = server.peers[id]
	p.player_id = player_id
	p.profile = opened
	p.raid_inventory = opened.loadout # the loadout carried in (NetServer.Peer.raid_inventory); server-placed loot lands here
	_net_raid_info.rpc_id(id, [PROTOCOL_VERSION, level.layout_seed, id, server.tick, level.room_ids, token])
	push_profile(id)


## An accepted peer's intent: validate, apply to its server-side profile, and push the profile back (also on a
## rejection, so the client's mirror snaps back to the server's truth).
func _on_intent_packet(id: int, bytes: PackedByteArray) -> void:
	var throttled0 := server.intents_throttled
	server.receive_intent(id, bytes)
	if server.intents_throttled == throttled0: # a throttled packet gets no push-back
		push_profile(id)


## Send `id` its profile as the server holds it (reliable, authority-only RPC).
func push_profile(id: int) -> void:
	var p: NetServer.Peer = server.peers.get(id)
	if p == null or p.profile == null or not p.remote:
		return
	_net_profile.rpc_id(id, p.profile.to_dict())


## Server-side raid result for peer `id` (#155): `kind` is &"extract", &"death" or &"mia" (MIA is the death rule). Applies
## Profile.apply_extract / apply_death with the avatar's raid inventory, awards XP from a SERVER-side amount (an extract
## is worth Profile.extract_xp of the bag unless `xp` >= 0 overrides it; a death or MIA awards nothing unless `xp` > 0),
## saves, ends the raid (the peer is no longer in_raid, so trading intents are accepted) and pushes the profile. No
## network message reaches this: the slice-2 raid calls it when the server decides the outcome.
func resolve_raid(id: int, kind: StringName, xp := -1) -> bool:
	var p: NetServer.Peer = server.peers.get(id) if server != null else null
	if p == null or p.profile == null or kind not in [&"extract", &"death", &"mia"]:
		return false
	_apply_result(p, kind, xp)
	p.in_raid = false
	push_profile(id)
	return true


## Apply a raid result to `p`'s profile (shared by resolve_raid and the mid-raid disconnect MIA).
func _apply_result(p: NetServer.Peer, kind: StringName, xp: int) -> void:
	if kind == &"extract":
		var earned := Profile.extract_xp(p.raid_inventory) if xp < 0 else xp
		p.profile.apply_extract(p.raid_inventory)
		p.profile.award_xp(earned)
	else:
		p.profile.apply_death(p.raid_inventory)
		if xp > 0:
			p.profile.award_xp(xp)
	p.raid_inventory = p.profile.loadout # a death clears it in place; an extract leaves the emptied loadout


static func encode_hello(version: int, token: String, player_id := "") -> PackedByteArray:
	var id_bytes := player_id.to_utf8_buffer()
	var b := PackedByteArray([HELLO_MAGIC, 0, 0, 0, 0, id_bytes.size()])
	b.encode_u32(1, version)
	b.append_array(id_bytes)
	b.append_array(token.to_utf8_buffer())
	return b


## [version, player id, token] from a hello packet, or [] when it is malformed (wrong magic, size or id length).
static func decode_hello(b: PackedByteArray) -> Array:
	if b.size() < 6 or b.size() > MAX_HELLO_BYTES or b[0] != HELLO_MAGIC:
		return []
	var id_len := int(b[5])
	if 6 + id_len > b.size():
		return []
	return [int(b.decode_u32(1)), b.slice(6, 6 + id_len).get_string_from_utf8(), b.slice(6 + id_len).get_string_from_utf8()]


func _refuse_peer(id: int, why: String) -> void:
	refused += 1
	print("NET: refused peer %d (%s)" % [id, why])
	_unaccepted.erase(id)
	_mp().disconnect_peer(id)


func _on_peer_disconnected(id: int) -> void:
	if not is_server():
		return
	_unaccepted.erase(id)
	var gone: NetServer.Peer = server.peers.get(id)
	if gone != null and gone.profile != null:
		if gone.in_raid:
			_apply_result(gone, &"mia", -1) # a mid-raid disconnect is a death (saved before the profile closes)
			gone.in_raid = false
		profiles.close(gone.player_id)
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
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_connection_failed)
	multiplayer.server_disconnected.connect(_server_disconnected)
	return OK


func _on_connected_to_server() -> void:
	connected = true
	_send_hello()


func _connection_failed() -> void:
	print("NET: connection failed")
	_quit(1)


func _server_disconnected() -> void:
	print("NET: disconnected")
	_quit(0)


func _process(delta: float) -> void:
	if is_server():
		for id: int in _unaccepted.keys():
			_unaccepted[id] += delta
			if _unaccepted[id] >= HELLO_TIMEOUT_SEC:
				_refuse_peer(id, "no hello")
		return
	if mode != NetLaunch.Mode.CLIENT or client != null or multiplayer.multiplayer_peer == null:
		return
	_connect_timer += delta
	if _connect_timer >= CONNECT_TIMEOUT_SEC:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
		_connection_failed()


func _send_hello() -> void:
	var token: String = config.get("token", "") if OS.is_debug_build() else ""
	# DEBUG PLACEHOLDER id (#156 replaces it with the SteamID); a release client sends an empty id (a release server
	# ignores the id and assigns a guest id; a debug server refuses an empty one as a bad player id).
	var pid := ""
	if OS.is_debug_build():
		pid = str(config.get("player_id", ""))
		if pid.is_empty():
			pid = "dbg_%d" % (randi() & 0xffffff)
	_mp().send_bytes(encode_hello(hello_version, token, pid), 1, MultiplayerPeer.TRANSFER_MODE_RELIABLE, 0)


## Client: send a profile intent (NetIntent.sell / move / buy) to the server. Never a profile, credits, items or XP.
func send_intent(bytes: PackedByteArray) -> void:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_mp().send_bytes(bytes, 1, MultiplayerPeer.TRANSFER_MODE_RELIABLE, 0)


## Client: keep the server's profile as a read-only mirror. A malformed one disconnects, like a malformed snapshot.
func _on_profile(data: Variant) -> void:
	var p: Profile = null
	if typeof(data) == TYPE_DICTIONARY:
		p = Profile.from_dict(data)
	if p == null:
		_refuse("NET: malformed profile")
		return
	p.read_only = true
	profile = p
	profiles_received += 1


## True when `info` is a well-formed raid_info: [version: int, seed: int, peer id: int, tick: int, room ids, token: String].
static func _valid_raid_info(info: Variant) -> bool:
	if typeof(info) != TYPE_ARRAY or (info as Array).size() != 6:
		return false
	for i in 4:
		if typeof(info[i]) != TYPE_INT:
			return false
	if typeof(info[5]) != TYPE_STRING:
		return false
	if typeof(info[4]) == TYPE_PACKED_STRING_ARRAY:
		return true
	if typeof(info[4]) != TYPE_ARRAY:
		return false
	for room: Variant in info[4]:
		if typeof(room) != TYPE_STRING:
			return false
	return true


func _on_raid_info(info: Variant) -> void:
	if client != null:
		return # already joined: a duplicate raid_info is a no-op
	if not _valid_raid_info(info):
		_refuse("NET: malformed raid_info")
		return
	if int(info[0]) != PROTOCOL_VERSION:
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
	if client == null:
		return # before raid_info: nothing to apply it to
	if not client.store_snapshot(s):
		_refuse("NET: malformed snapshot")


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


## Server -> client: the player's profile (join, and after every intent or raid result). authority, so a client cannot call it.
@rpc("authority", "call_remote", "reliable")
func _net_profile(data: Variant) -> void:
	if multiplayer.is_server():
		return
	_on_profile(data)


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
