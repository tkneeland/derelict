extends SceneTree
## Raid capacity (#264 D3, #36 S2 criterion S2.6; design.md "Networking": the server caps a raid at 8 peers).
## Run: godot --headless --path . -s tests/test_net_capacity.gd
## In process on tests/net_harness.gd: one server and 8 real ENet clients over 127.0.0.1, each through the real hello and
## dev login, each receiving snapshots. Then a 9th connection is refused (ENet's max_clients) and the 8 are unaffected.

const NetHarness := preload("res://tests/net_harness.gd")
const CLIENTS := 8
## The 9th client must report failure within the client's connect timeout plus this slack.
const REFUSAL_SLACK_SEC := 3.0

var H: NetHarness


func _initialize() -> void:
	H = NetHarness.new(self)
	H.arm_watchdog(NetHarness.WATCHDOG_SEC + 30.0) # the 9th client's connect timeout is waited out
	await process_frame
	await _run()
	H.check(H.profile_untouched(), "the sentinel Profile.current is unchanged after the server ran")
	H.cleanup()
	print("net capacity tests: %d checks, %d failed" % [H.checks, H.failures])
	quit(1 if H.failures > 0 else 0)


func _run() -> void:
	if not await H.start(NetHarness.SEED): # server + A + B
		return
	var clients: Array[NetRaid] = [H.A, H.B]
	for i in range(2, CLIENTS):
		var c := H.branch("C%d" % i)
		H.check(c.start_client("127.0.0.1", H.port) == OK, "client %d starts" % (i + 1))
		clients.append(c)
	if not await H.wait(func() -> bool: return clients.all(func(c: NetRaid) -> bool: return c.client != null),
			"all 8 clients to join"):
		return
	H.check(true, "8 clients joined through the real hello and dev login")
	var ids: Array[int] = []
	for c in clients:
		ids.append(c.my_id)
	var seen_before := _seen(clients)
	if not await H.wait(func() -> bool: return _all_advanced(clients, seen_before), "a snapshot at every client"):
		return
	H.check(true, "each of the 8 clients receives snapshots")
	H.check(H.S.server.peers.size() == CLIENTS, "the server lists 8 peers")
	H.check(H.S.avatars_node.get_child_count() == CLIENTS, "the server has 8 avatars")

	var refused_before := H.S.refused
	var ninth := H.branch("Ninth")
	H.check(ninth.start_client("127.0.0.1", H.port) == OK, "the 9th client starts connecting")
	var failed := [false]
	ninth.multiplayer.connection_failed.connect(func() -> void: failed[0] = true)
	# Failure: the engine's connection_failed, or NetRaid's own connect timeout (it closes the peer and runs
	# _connection_failed): the 9th client's connection is no longer connecting or connected.
	var gave_up := func() -> bool:
		var mp := ninth.multiplayer.multiplayer_peer
		return failed[0] or ninth.client != null or not (mp is ENetMultiplayerPeer) 				or mp.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED
	var reported: bool = await H.wait(gave_up, "the 9th client to report failure", NetRaid.CONNECT_TIMEOUT_SEC + REFUSAL_SLACK_SEC)
	H.check(reported and ninth.client == null and not ninth.connected, "the 9th connection is refused: it reported failure and never joined")
	H.check(H.S.server.peers.size() == CLIENTS and H.S.avatars_node.get_child_count() == CLIENTS,
			"the server still lists 8 peers and 8 avatars")
	print("INFO: server refused counter %d -> %d (ENet refuses at connect, before any hello)"
			% [refused_before, H.S.refused])

	var seen_after := _seen(clients)
	if await H.wait(func() -> bool: return _all_advanced(clients, seen_after), "new snapshots at all 8 after the 9th"):
		H.check(true, "the 8 are still receiving new snapshots")
	var still := true
	for c in clients:
		still = still and c.multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED \
				and c.client != null and H.S.server.peers.has(c.my_id)
	H.check(still, "the 8 are still connected")
	H.check(H.S.server.peers.size() == CLIENTS and H.S.avatars_node.get_child_count() == CLIENTS,
			"the server still lists 8 avatars")


func _seen(clients: Array[NetRaid]) -> Array[int]:
	var out: Array[int] = []
	for c in clients:
		out.append(c.client.newest_tick)
	return out


func _all_advanced(clients: Array[NetRaid], before: Array[int]) -> bool:
	for i in clients.size():
		if clients[i].client == null or clients[i].client.newest_tick <= before[i]:
			return false
	return true
