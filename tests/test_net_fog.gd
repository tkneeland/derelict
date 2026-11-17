extends SceneTree
## Client fog presentation for the networked raid (#265 D2, #36 S3; design.md "Networking" N7, fog W5).
## Run: godot --headless --path . -s tests/test_net_fog.gd
## In process on tests/net_harness.gd (server S, clients A and B over real ENet; one World2D each):
##   each client branch has exactly one FogOfWar bound to its own predicted avatar; the server branch has none
##   A's fog hides an entity of A's world that is out of A's sight, and never touches B's world (W5 scoping)
##   a B puppet that the server's sight (the N13 rule) and A's fog both put in sight is drawn by A
##   N13 clamp (F3): with a display camera at A's spawn near the left map edge, the camera screen reaches past A's N13
##     rect on the right; A's fog reveals no terrain or entity there

const NetHarness := preload("res://tests/net_harness.gd")
## A marker this far from A is far outside A's sight.
const FAR_OFFSET := Vector2(3000, 0)
## The N13 probe: this far right of A's N13 rect, on A's eye line (inside the camera screen at the spawn).
const PAST_N13 := 14.0

var H: NetHarness


func _initialize() -> void:
	H = NetHarness.new(self)
	H.arm_watchdog()
	await process_frame
	if await H.start(NetHarness.SEED, false) and await H.settle():
		H.A.build_fog() # a display client builds its fog on join; a headless harness client asks for it
		H.B.build_fog()
		await H.ticks(2)
		await scenario_fog()
		await scenario_fog_n13_clamp()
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
	H.check(FogOfWar.point_in_sight(a_pos + H.A.client.local.shoulder_local(), H.A), "A's fog sees from A's predicted avatar")
	# scoping: a far marker in A's world is hidden; a marker in B's world at B's avatar is not hidden by A's fog
	var far := _marker(H.A, a_pos + FAR_OFFSET)
	var near_b := _marker(H.B, H.B.client.local.global_position + H.B.client.local.shoulder_local())
	await H.ticks(5)
	await process_frame
	H.check(not far.visible, "A's fog hides an entity of A's world that is out of A's sight")
	H.check(near_b.visible, "A's fog does not hide B's nodes; B's fog shows its own near entity (W5)")
	# a puppet both sides agree is in sight is drawn
	var puppet: Player = H.A.client.puppets.get(H.b_id)
	var sees: bool = puppet != null and FogOfWar.point_in_sight(puppet.global_position + puppet.shoulder_local(), H.A)
	await H.wait(func() -> bool: return puppet != null and puppet.visible, "A to draw the B puppet in sight")
	H.check(sees and puppet != null and puppet.visible, "a B puppet in A's sight is not hidden by A's fog")


## N13 (F3): the client fog never shows terrain or entities outside the server's sight rect. A display client's fog view
## is its camera screen, which the level's limits clamp: at A's spawn near the left map edge the screen reaches past A's
## N13 rect on the right. A's fog is given a display camera (as NetRaid builds one) and must not reveal that strip.
func scenario_fog_n13_clamp() -> void:
	print("-- fog_n13_clamp")
	var av: Player = H.A.client.local
	var cam := GameCamera.new()
	cam.target_path = av.get_path()
	H.A.add_child(cam)
	cam.apply_limits(H.A.level.world_rect())
	cam.make_current()
	H.A.fog.setup(H.A.level, av, cam)
	var eye := av.global_position + av.shoulder_local()
	var n13 := NetServer.sight_rect(av)
	var probe := Vector2(n13.end.x + PAST_N13, eye.y)
	var m := _marker(H.A, probe)
	await H.ticks(10)
	await process_frame
	var screen := LineOfSight.screen_rect(cam, H.A.get_viewport_rect().size)
	var unclamped := FogOfWar.compute_sight(LineOfSight.new(H.A.level), av.get_world_2d().direct_space_state, eye,
		screen.grow(FogOfWar.VIEW_GROW))
	H.check(n13.position.x < H.A.level.world_rect().position.x and screen.has_point(probe) and not n13.has_point(probe)
		and Geometry2D.is_point_in_polygon(probe, unclamped),
		"fixture: at A's spawn (x %.0f) the camera screen %s holds %s, outside A's N13 rect %s, and the unclamped fog rule would see it"
		% [av.global_position.x, screen, probe, n13])
	var cell := Vector2i(((probe - H.A.level.global_position) / float(Level.TILE)).floor())
	H.check(not H.A.fog.is_point_visible(probe) and H.A.fog.tile_state(cell) != FogOfWar.LIT and not m.visible
		and n13.encloses(H.A.fog.view_rect()),
		"N13: A's fog view %s stays inside the N13 rect; it lights no tile and shows no entity at %s" % [H.A.fog.view_rect(), probe])
