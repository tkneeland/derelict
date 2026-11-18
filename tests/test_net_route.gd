extends SceneTree
## The seed-4242 autopilot route (#269, #36 S7; design.md "Full networked raid test"). Not a process test: in process on
## tests/net_harness.gd (server S, clients A and B over real ENet on 127.0.0.1), seed 4242, the server's mobs on but
## ignoring peers (the --net-mob-ignore-peers hook), the server's doors CLOSED (open_doors off: the route opens the one
## door it needs through the DOOR raid intent, as a player's E does). Client A runs tests/data/net_route_4242.json (the
## fixture the process test walks) by its input frames alone; B stands at the spawn. Passes when the SERVER's avatar for
## A stands in the fixture's extract zone within the fixture's tick budget and then extracts by the server's 8 s rule.
## When the route does not get there, it prints FAIL: route stale: seed 4242 layout changed (the level or the movement
## changed under the fixture: regenerate tests/data/net_route_4242.json).
## Run: godot --headless --path . -s tests/test_net_route.gd

const NetHarness := preload("res://tests/net_harness.gd")
const ROUTE := "res://tests/data/net_route_4242.json"
const WATCHDOG_SEC := 150.0
## Ticks allowed for the 8 s extract once in the zone (8 s = 480 ticks, plus the settle).
const EXTRACT_TICKS := 900

var H: NetHarness


func _initialize() -> void:
	H = NetHarness.new(self)
	H.arm_watchdog(WATCHDOG_SEC)
	await process_frame
	var route := NetAutopilot.load_route(ROUTE)
	H.check(not route.is_empty() and int(route.get("seed", 0)) == NetHarness.SEED and str(route.get("zone", "")) != "",
		"the route fixture loads: seed 4242, a zone name, waypoints")
	if not route.is_empty():
		H.open_doors = false
		H.mob_ignore_peers = true
		if await H.start(int(route.seed), false, true):
			await _walk(route)
	H.cleanup()
	print("net route tests: %d checks, %d failed" % [H.checks, H.failures])
	quit(1 if H.failures > 0 else 0)


func _zone_rect(zone: String) -> Rect2:
	for e: Dictionary in H.S.level.extracts:
		if e.name == zone:
			return e.rect
	return Rect2()


func _walk(route: Dictionary) -> void:
	var zone := str(route.zone)
	var rect := _zone_rect(zone)
	H.check(rect.size != Vector2.ZERO, "the server's level has the extract %s" % zone)
	if rect.size == Vector2.ZERO:
		return
	var peer: NetServer.Peer = H.S.server.peers[H.a_id]
	var av: Player = peer.avatar
	var closed := 0
	for d: Door in H.S.doors:
		closed += 0 if d.is_open else 1
	H.check(closed == H.S.doors.size() and closed > 0, "the server's doors start closed (%d)" % closed)
	var started: bool = H.A.start_autopilot(ROUTE, false)
	H.check(started, "A starts the route autopilot")
	if not started:
		return
	var budget := int(route.tick_budget)
	var arrived := -1
	for t in budget:
		await H.tree.physics_frame
		if rect.has_point(av.global_position - Vector2(0, 8)):
			arrived = t
			break
	if arrived < 0:
		H.check(false, "route stale: seed 4242 layout changed (the server's avatar is at %s after %d ticks, waypoint %d of %d, zone %s %s)"
			% [av.global_position, budget, H.A.pilot.wp, H.A.pilot.waypoints.size(), zone, rect])
		return
	H.check(true, "the server's avatar for A stands in %s after %d ticks (budget %d)"
		% [zone, arrived, budget])
	print("  route ticks to the zone: %d (%.1f s at 60 ticks/s)" % [arrived, arrived / 60.0])
	for t in EXTRACT_TICKS:
		await H.tree.physics_frame
		if peer.extracted:
			H.check(true, "A extracted by the server's rule, %d ticks after arriving (%.1f s)" % [t, t / 60.0])
			return
	H.check(false, "A extracted within %d ticks of arriving" % EXTRACT_TICKS)
