extends RefCounted
## The in-process networked raid harness (#154 N9, extracted for #264): SubViewport branches (server S, clients A and
## B, and any extra client), each with its own World2D (separate physics) and its own SceneMultiplayer, joined over real
## ENet on 127.0.0.1 at a random port (20000-45000, one retry). Not a test itself (no test_ prefix, so run_all.sh never
## runs it alone); tests/test_net.gd and tests/test_net_combat.gd drive it:
##   var H := NetHarness.new(self)   # self: the test's SceneTree
##   H.arm_watchdog()                # FAIL: after WATCHDOG_SEC, every peer cleaned up, quit(1)
##   if await H.start(): ...         # server + A + B joined and settled
##   H.cleanup()                     # on every exit path
## Rules kept from slice 1: Engine.max_physics_steps_per_frame = 1 (the multiplayer poll runs between every two ticks),
## a timeout on every await (wait), the harness never reads the global Input (clients run on input_override).
## S2.7: before the server starts, Profile.current is set to a read-only sentinel profile; profile_untouched() says
## whether it is still that same, unchanged object. Shared static state: Level.W/H, RoomLibrary, Sfx, CombatFeedback,
## MouseCapture, the autoloads and Profile.current are shared by every branch; every branch uses the same seed.

const SEED := 4242
const WATCHDOG_SEC := 60.0
const NET_TIMEOUT_SEC := 10.0
const DT := 1.0 / 60.0
## The sentinel profile's credits: a value no real profile starts with.
const SENTINEL_CREDITS := 987654

var tree: SceneTree
var checks := 0
var failures := 0
var branches: Array[SubViewport] = []
var raids: Array[NetRaid] = []
var S: NetRaid
var A: NetRaid
var B: NetRaid
var port := 0
var a_id := 0
var b_id := 0
var sentinel: Profile
var _sentinel_text := ""


func _init(t: SceneTree) -> void:
	tree = t
	Engine.max_physics_steps_per_frame = 1


func check(ok: bool, what: String) -> void:
	checks += 1
	if ok:
		print("PASS: %s" % what)
	else:
		failures += 1
		print("FAIL: %s" % what)


## After WATCHDOG_SEC: print FAIL, clean every peer up and quit(1).
func arm_watchdog(sec := WATCHDOG_SEC) -> void:
	tree.create_timer(sec, true, false, true).timeout.connect(func() -> void:
		print("FAIL: watchdog (%.0f s)" % sec)
		cleanup()
		tree.quit(1))


## A branch: its own SubViewport, World2D and SceneMultiplayer, holding one NetRaid (not started) that accepts dev logins
## (as a server) or logs in as dev "t_<name>" (as a client), and gives its client a neutral input_override on join.
func branch(branch_name: String) -> NetRaid:
	var vp := SubViewport.new()
	vp.name = branch_name
	vp.world_2d = World2D.new()
	vp.size = Vector2i(640, 360)
	tree.root.add_child(vp)
	branches.append(vp)
	tree.set_multiplayer(SceneMultiplayer.new(), vp.get_path())
	var raid := NetRaid.new()
	raid.standalone = false
	raid.config = NetLaunch.parse(PackedStringArray(), false)
	raid.config["allow_dev_login"] = true # #156: the harness server accepts dev logins
	raid.config["dev_login"] = "t_" + branch_name.to_lower()
	vp.add_child(raid)
	raid.level_ready.connect(func() -> void: raid.client.input_override = NetInput.new())
	raids.append(raid)
	return raid


## Wait (one physics frame at a time) until `cond` holds; false, counted as a failure, after `timeout` seconds.
func wait(cond: Callable, what: String, timeout := NET_TIMEOUT_SEC) -> bool:
	var until := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not cond.call():
		if Time.get_ticks_msec() > until:
			print("FAIL: timed out waiting for %s" % what)
			failures += 1
			return false
		await tree.physics_frame
	return true


func ticks(n: int) -> void:
	for i in n:
		await tree.physics_frame


## Start the server (on a random port, one retry) and clients A and B, and wait for both to join. `capture` turns on the
## server's N7a outbox before anything is sent. Sets the sentinel profile first (S2.7).
func start(seed_value := SEED, capture := false) -> bool:
	sentinel = Profile.new()
	sentinel.credits = SENTINEL_CREDITS
	sentinel.read_only = true # a save() on it would write nothing
	_sentinel_text = var_to_str(sentinel.to_dict())
	Profile.current = sentinel
	S = branch("S")
	S.capture_outbox = capture
	var p := 0
	for attempt in 2:
		p = randi_range(20000, 45000)
		if S.start_server("127.0.0.1", p, seed_value) == OK:
			break
		p = 0
	port = p
	check(port != 0, "server binds 127.0.0.1 on a random port")
	if port == 0:
		return false
	check((S.multiplayer as SceneMultiplayer).server_relay == false, "server_relay is off on the server")
	A = branch("A")
	B = branch("B")
	check(A.start_client("127.0.0.1", port) == OK and B.start_client("127.0.0.1", port) == OK, "clients start")
	if not await wait(func() -> bool: return A.client != null and B.client != null, "both clients to join"):
		return false
	a_id = A.my_id
	b_id = B.my_id
	return true


## Wait until both avatars have had 30 server ticks with no repeated or dropped frame and each client draws the other.
func settle() -> bool:
	var settled := func() -> bool:
		if not S.server.peers.has(a_id) or not S.server.peers.has(b_id):
			return false
		for id: int in [a_id, b_id]:
			var p: NetServer.Peer = S.server.peers[id]
			var last_rep: int = p.repeated_at[-1] if not p.repeated_at.is_empty() else -1000
			var last_drop: int = p.dropped_at[-1] if not p.dropped_at.is_empty() else -1000
			if S.server.tick - maxi(last_rep, last_drop) < 30:
				return false
		return A.client.puppets.has(b_id) and B.client.puppets.has(a_id)
	return await wait(settled, "30 clean server ticks for both avatars")


## The server's avatar for peer `id`.
func avatar(id: int) -> Player:
	return (S.server.peers[id] as NetServer.Peer).avatar


## S2.7: Profile.current is still the sentinel, unchanged.
func profile_untouched() -> bool:
	return Profile.current == sentinel and sentinel != null and var_to_str(sentinel.to_dict()) == _sentinel_text


## Stop every raid ticking, close every peer and free every branch. Safe to call more than once.
func cleanup() -> void:
	for raid: NetRaid in raids:
		if raid != null and is_instance_valid(raid):
			raid.set_physics_process(false) # stop ticking (and sending) before the peers close
			raid.set_process(false)
			if raid.multiplayer.multiplayer_peer != null:
				raid.multiplayer.multiplayer_peer.close()
	raids.clear()
	for vp in branches:
		if is_instance_valid(vp):
			tree.set_multiplayer(null, vp.get_path())
			vp.queue_free()
	branches.clear()
