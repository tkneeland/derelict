extends SceneTree
## Client fog presentation for the networked raid (#265 D2, #36 S3; design.md "Networking" N7, fog W5).
## Run: godot --headless --path . -s tests/test_net_fog.gd
## In process on tests/net_harness.gd (server S, clients A and B over real ENet; one World2D each):
##   each client branch has exactly one FogOfWar bound to its own predicted avatar; the server branch has none
##   A's fog hides an entity of A's world that is out of A's sight, and never touches B's world (W5 scoping)
##   a B puppet that the server's sight (the N13 rule) and A's fog both put in sight is drawn by A

const NetHarness := preload("res://tests/net_harness.gd")

var H: NetHarness


func _initialize() -> void:
	H = NetHarness.new(self)
	H.arm_watchdog()
	await process_frame
	if await H.start(NetHarness.SEED, false) and await H.settle():
		await scenario_fog()
	H.cleanup()
	print("net fog tests: %d checks, %d failed" % [H.checks, H.failures])
	quit(1 if H.failures > 0 else 0)


func _fogs(raid: NetRaid) -> Array:
	return raid.find_children("*", "FogOfWar", true, false)


func _marker(raid: NetRaid, at: Vector2) -> Node2D:
	var m := Node2D.new()
	FogOfWar.register(m)
	raid.avatars_node.add_child(m)
	m.global_position = at
	return m


func scenario_fog() -> void:
	print("-- fog")
	H.check(_fogs(H.A).size() == 1 and _fogs(H.B).size() == 1 and H.A.fog == _fogs(H.A)[0] and H.B.fog == _fogs(H.B)[0]
		and H.A.fog != H.B.fog, "each client branch has exactly one FogOfWar")
	H.check(_fogs(H.S).is_empty() and H.S.fog == null, "the server branch has no FogOfWar")
	# bound to the predicted avatar: its own position is in A's sight (in A's world), and A's world has hiding on
	var a_pos := H.A.client.local.global_position
	await H.ticks(3)
	H.check(FogOfWar.hiding_active(H.A) and FogOfWar.hiding_active(H.B) and not FogOfWar.hiding_active(H.S),
		"fog hiding is live in each client's world and not the server's")
	H.check(FogOfWar.point_in_sight(a_pos + Vector2(0, -20), H.A), "A's fog sees from A's predicted avatar")
	# scoping: a far marker in A's world is hidden; a marker in B's world at B's avatar is not hidden by A's fog
	var far := _marker(H.A, a_pos + Vector2(3000, 0))
	var near_b := _marker(H.B, H.B.client.local.global_position + Vector2(0, -20))
	await H.ticks(5)
	await process_frame
	H.check(not far.visible, "A's fog hides an entity of A's world that is out of A's sight")
	H.check(near_b.visible, "A's fog does not hide B's nodes; B's fog shows its own near entity (W5)")
	# a puppet both sides agree is in sight is drawn
	var puppet: Player = H.A.client.puppets.get(H.b_id)
	var sees: bool = puppet != null and FogOfWar.point_in_sight(puppet.global_position + puppet.shoulder_local(), H.A)
	await H.wait(func() -> bool: return puppet != null and puppet.visible, "A to draw the B puppet in sight")
	H.check(sees and puppet != null and puppet.visible, "a B puppet in A's sight is not hidden by A's fog")
