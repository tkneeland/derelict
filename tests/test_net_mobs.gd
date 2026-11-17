extends SceneTree
## Server mobs (#266, #36 S4 D1: AC S4.1-S4.3 for the regular kinds; design.md "Networking", "Server mobs").
## Run: godot --headless --path . -s tests/test_net_mobs.gd
## In process on tests/net_harness.gd (server S, clients A and B over real ENet on 127.0.0.1), seed 4242, the server's
## N7a outbox on and its mob roster spawned. A stays at the spawn (x 184) on the spawn room's floor, whose bottom three
## tile rows are open to x 1056 (tests/test_net_interest.gd); B walks along it. Every roster mob is parked (processing
## off) once the clients join, and each scenario wakes one gunner it places deliberately.
##   units: the protocol-7 event shapes (mob shot, namespaced GONE, acid entry, ACID cue), the packed mob entry, the body
##     entry, the 7-field snapshot, the client's N11 ordering rule per namespace, and the leak checker's mob and body
##     namespaces
##   roster: the server's regular-kind roster (kinds, count, positions) equals what single player's Main spawns for seed
##     4242, and its mob ids are 1..N in spawn order
##   noticing (S4.1): the W1 frame's flashlight bit turns a server avatar's flashlight off and on, and a gunner notices
##     only the lit avatar
##   S4.3: A kills that gunner: it is a body on the server, A's run gets the kill XP and B's does not; A saw its mob
##     entry end in a namespaced GONE and its body entry begin
##   S4.1: a gunner between A and B, both lit toward it, engages and damages the nearer one, not the first registered
##   S4.2: a gunner outside A's sight shoots B; its bullets reach A only as BULLET_ENTERs and its shots as SOUND cues, and
##     after B kills it its body stays out of A's sight: no N7a leak of the mob or the body in A's outbox or received
##     record (tests/net_harness.gd leaks() in the mob and body namespaces)
## D3 (the captain, the stalker and the surge; the stalker is forced, as Debug.force_stalker does, offline and on the
## server alike):
##   specials: the server's captain (seed 4242 has a lair) and stalker spawn as single player's do, and the server rolls
##     the same raid event
##   captain in sight: moved into A's sight it reaches A as a CAPTAIN entry and puppet, and leaves with a GONE
##   captain vents: out of A's sight, phase 2 puts out vent crawlers with mob ids and both avatars as candidates; its roar
##     reaches A and B as a map-wide cue (no position, no id), and nothing leaks the captain to A (S4.2)
##   stalker: player_sees reads every live avatar; while it is in the vents, even inside A's sight, it is in no payload
##     to A (S4.2); out of the vents and in sight A gets its STALKER entry, and slipping into the vents gets A a GONE
##   surge: a forced surge spawns, on the server, single player's crawler positions and loot seeds for the same origin,
##     as server mobs with both avatars as candidates

const NetHarness := preload("res://tests/net_harness.gd")
const SEED := NetHarness.SEED
const WATCHDOG_SEC := 220.0
const PERF_TICKS := 600
const PERF_AVATARS := 8
## R4: one snapshot's var_to_bytes payload, at most.
const SNAPSHOT_BUDGET := 1200
## A gunner's kill XP (design.md "Risk and progression": 25).
const GUNNER_XP := 25
## B's spot on the spawn room's floor, right of A (x 184).
const B_X := 500.0
## The noticing gunner, this far right of A: outside the dark notice range (220 x 0.6 = 132 px) and inside the plain one
## (220 px).
const NOTICE_GAP := 180.0
## A gunner's notice range toward a dark flashlight (220 x 0.6, design.md "Flashlight").
const DARK_RANGE := 132.0
## S4.1: the gunner this far from the nearer avatar (the other is about 206 px away; both lit toward it: 440 px).
const NEAR_GAP := 110.0
## S4.2: the hidden gunner's x: past A's N13 rect (its right edge is A's eye x + 432 = 616), 200 px right of B.
const HIDDEN_X := 700.0
## A movement state and a combat state for unit snapshots.
const MOVE := [Vector2.ZERO, Vector2.ZERO, false, false, 0.0, false, 0.0, 0.0, 0.0, false, 0.0, false, 0.0]
const COMBAT := [100.0, 12, false, 0.0, 0]
## D3: a parked captain or stalker moved this far right of A, on its floor, is in A's sight.
const IN_SIGHT_GAP := 150.0
## D3: where the stalker starts its trip into the vents: on the spawn room's floor, past A's N13 rect and over 400 px
## (Stalker.PLAYER_SIGHT) from both avatars' eyes.
const STALKER_OUT_X := 1000.0

var H: NetHarness
var S: NetRaid
var A: NetRaid
var B: NetRaid
var a_id := 0
var b_id := 0
var floor_y := 0.0
## The gunners the scenarios use, in order (roster gunners first).
var _gunners: Array[Mob] = []
## Set when a scenario cannot continue; the rest are skipped.
var _abort := false
var _sizes := PackedInt32Array()
var _g1: Mob


func _initialize() -> void:
	H = NetHarness.new(self)
	H.arm_watchdog(WATCHDOG_SEC)
	await process_frame
	test_event_units()
	test_entry_units()
	test_client_namespace_units()
	test_leak_checker_units()
	var offline: Dictionary = await _offline_roster()
	if await _start():
		check_roster(offline.regular)
		check_specials(offline)
		await scenario_noticing()
		await scenario_kill_credit()
		await scenario_nearer_of_two()
		await scenario_hidden_shooter()
		await scenario_captain_in_sight()
		await scenario_captain_vents()
		await scenario_stalker()
		await scenario_surge()
		_collect_snapshot_sizes()
		check(_connected(A) and _connected(B), "both clients accepted every mob entry and event and are still connected")
		check_no_client_mob_logic()
		check(H.profile_untouched(), "S2.7: the server never touched Profile.current")
	H.cleanup()
	await scenario_perf_report()
	report_snapshot_budget()
	print("net mobs tests: %d checks, %d failed" % [H.checks, H.failures])
	quit(1 if H.failures > 0 else 0)


func check(ok: bool, what: String) -> bool:
	H.check(ok, what)
	return ok


# --- units ----------------------------------------------------------------------

func test_event_units() -> void:
	check(NetRaid.PROTOCOL_VERSION == 7, "protocol 7 (server mobs)")
	var shot := NetEvent.mob_shot(40, 9, 3, Vector2(10, 20), Vector2(-520, 0), NetEvent.PROJ_ACID)
	check(shot == [NetEvent.BULLET_SPAWN, 40, 9, 3, 0, Vector2(10, 20), Vector2(-520, 0), NetEvent.NS_MOB, NetEvent.PROJ_ACID]
		and NetEvent.valid(shot) and NetEvent.shooter_ns(shot) == NetEvent.NS_MOB and NetEvent.projectile_kind(shot) == NetEvent.PROJ_ACID,
		"a mob's shot is [kind, tick, bullet id, mob id, 0, origin, velocity, NS_MOB, projectile kind] and valid")
	var own := NetEvent.bullet_spawn(40, 9, 3, 5, Vector2.ZERO, Vector2.RIGHT)
	check(own.size() == 7 and NetEvent.valid(own) and NetEvent.shooter_ns(own) == NetEvent.NS_AVATAR
		and NetEvent.projectile_kind(own) == NetEvent.PROJ_BULLET, "an avatar's spawn keeps its 7-field form (NS_AVATAR, a bullet)")
	check(NetEvent.gone(41, 3, NetEvent.NS_MOB) == [NetEvent.GONE, 41, 3, NetEvent.NS_MOB] and NetEvent.valid([NetEvent.GONE, 41, 3, NetEvent.NS_MOB])
		and NetEvent.gone(41, 2, NetEvent.NS_BODY) == [NetEvent.GONE, 41, 2, NetEvent.NS_BODY] and NetEvent.gone(41, 3) == [NetEvent.GONE, 41, 3]
		and NetEvent.gone_ns([NetEvent.GONE, 41, 2, NetEvent.NS_BODY]) == NetEvent.NS_BODY and NetEvent.gone_ns([NetEvent.GONE, 41, 3]) == NetEvent.NS_AVATAR,
		"a mob's or body's GONE carries its namespace; an avatar's keeps the 3-field form")
	var acid := NetEvent.bullet_enter(42, 9, Vector2(600, 396), Vector2(-300, 50), NetEvent.PROJ_ACID)
	var plain := NetEvent.bullet_enter(42, 9, Vector2(600, 396), Vector2(-520, 0), NetEvent.PROJ_BULLET)
	check(acid == [NetEvent.BULLET_ENTER, 42, 9, Vector2(600, 396), Vector2(-300, 50), NetEvent.PROJ_ACID] and NetEvent.valid(acid)
		and plain == [NetEvent.BULLET_ENTER, 42, 9, Vector2(600, 396), Vector2(-520, 0)] and NetEvent.projectile_kind(acid) == NetEvent.PROJ_ACID,
		"acid enters view with its kind; a plain bullet enters in the 5-field form, whoever fired it")
	check(NetEvent.valid(NetEvent.sound(43, NetEvent.ACID, Vector2(700, 380))) and NetEvent.cue_for(NetEvent.PROJ_ACID) == NetEvent.ACID
		and NetEvent.cue_for(NetEvent.PROJ_BULLET) == NetEvent.GUNSHOT, "an unseen lob is heard as an ACID cue, a bullet as GUNSHOT")
	var roar := NetEvent.map_wide_sound(44, NetEvent.BOSS_ROAR)
	check(roar == [NetEvent.SOUND, 44, 3] and NetEvent.valid(roar),
		"D3: the captain's roar is a map-wide cue [SOUND, tick, BOSS_ROAR (3)]: no position, no entity id, and valid")
	var v := Vector2.ZERO
	var bad := [
		[NetEvent.GONE, 1, 3, NetEvent.NS_AVATAR], [NetEvent.GONE, 1, 3, 9], [NetEvent.GONE, 1, 3, "1"], [NetEvent.GONE, 1, 3.0, NetEvent.NS_MOB],
		[NetEvent.BULLET_SPAWN, 1, 9, 3, 0, v, v, NetEvent.NS_AVATAR, NetEvent.PROJ_BULLET],
		[NetEvent.BULLET_SPAWN, 1, 9, 3, 0, v, v, NetEvent.NS_MOB, 7], [NetEvent.BULLET_SPAWN, 1, 9, 0, 0, v, v, NetEvent.NS_MOB, 0],
		[NetEvent.BULLET_SPAWN, 1, 9, 3, 0, v, v, NetEvent.NS_MOB], [NetEvent.BULLET_SPAWN, 1, 9, 3, 0, v, v, NetEvent.NS_MOB, 0.0],
		[NetEvent.BULLET_ENTER, 1, 9, v, v, 9], [NetEvent.BULLET_ENTER, 1, 9, v, v, "acid"], [NetEvent.SOUND, 1, 9, v],
		[NetEvent.SOUND, 1, NetEvent.BOSS_ROAR, v], [NetEvent.SOUND, 1, NetEvent.GUNSHOT], [NetEvent.SOUND, 1, 9],
		[NetEvent.SOUND, 1, float(NetEvent.BOSS_ROAR)],
	]
	var all_bad := true
	for e: Variant in bad:
		if NetEvent.valid(e):
			all_bad = false
			print("  accepted a malformed event: %s" % [e])
	check(all_bad, "%d malformed protocol-7 events are all refused" % bad.size())


func test_entry_units() -> void:
	# Worked example: a spitter (5) fighting (2) facing left (128) at half HP (ceil(127.5) = 128 -> 128 << 8 = 32768).
	var bits := NetMobs.pack(NetMobs.Kind.SPITTER, Mob.State.FIGHT, true, 0.5)
	var u := NetMobs.unpack(bits)
	check(bits == 32933 and int(u.kind) == NetMobs.Kind.SPITTER and int(u.anim) == Mob.State.FIGHT and float(u.facing) == -1.0
		and is_equal_approx(float(u.hp), 128.0 / 255.0), "a mob entry packs kind, anim, facing and HP in one int (32933 = %d)" % bits)
	check((NetMobs.pack(NetMobs.Kind.GUNNER, 0, false, 0.001) >> NetMobs.HP_SHIFT) == 1, "a live mob's HP byte never reads 0")
	var p := Vector2(320, 400)
	check(NetMobs.valid_entry([3, bits, p]) and NetMobs.valid_body_entry([2, NetMobs.Kind.GUNNER, p]),
		"a mob entry [id, bits, position] and a body entry [id, kind, position] are valid")
	var dead_bits := NetMobs.Kind.GUNNER | (Mob.State.DEAD << NetMobs.ANIM_SHIFT) | (200 << NetMobs.HP_SHIFT)
	var bad_mobs := [[0, bits, p], [3, bits, Vector2(NAN, 0)], [3, 0, p], [3, dead_bits, p], [3, bits, p, 1], [3.0, bits, p],
		[3, 1 << 16, p], [3, NetMobs.Kind.GUNNER, p], [3, -1, p], [3, bits, "here"]]
	var bad_bodies := [[0, NetMobs.Kind.GUNNER, p], [2, 0, p], [2, NetMobs.KIND_MAX + 1, p], [2, NetMobs.Kind.GUNNER, Vector2(0, INF)],
		[2, NetMobs.Kind.GUNNER], ["2", NetMobs.Kind.GUNNER, p]]
	var refused := true
	for e: Variant in bad_mobs:
		refused = refused and not NetMobs.valid_entry(e)
	for e: Variant in bad_bodies:
		refused = refused and not NetMobs.valid_body_entry(e)
	check(refused, "%d malformed mob and body entries are all refused" % (bad_mobs.size() + bad_bodies.size()))
	var good := [10, 0, MOVE, [], COMBAT, [[3, bits, p]], [[2, NetMobs.Kind.GUNNER, p]]]
	check(NetClient.valid_snapshot(good) and NetClient.valid_snapshot([10, 0, MOVE, [], COMBAT]),
		"a protocol-7 snapshot [.., mob entries, body entries] is valid (and the 5-field form, with no mob payload)")
	var bad_snaps := [[10, 0, MOVE, [], COMBAT, [[0, bits, p]], []], [10, 0, MOVE, [], COMBAT, [], [[2, 0, p]]],
		[10, 0, MOVE, [], COMBAT, []], [10, 0, MOVE, [], COMBAT, {}, []], [10, 0, MOVE, [], COMBAT, [], [], []]]
	var snaps_refused := true
	for s: Variant in bad_snaps:
		snaps_refused = snaps_refused and not NetClient.valid_snapshot(s)
	check(snaps_refused, "%d snapshots with a malformed mob payload are refused" % bad_snaps.size())


## N11's ordering rule per namespace on the client: a mob GONE hides that mob, an older snapshot does not bring it back,
## a newer one does, and ids in different namespaces never touch each other.
func test_client_namespace_units() -> void:
	var c := NetClient.new(null, null)
	var p := Vector2(320, 400)
	var bits := NetMobs.pack(NetMobs.Kind.GUNNER, 0, false, 1.0)
	var snap := func(t: int, mob_list: Array, body_list: Array) -> bool:
		return c.store_snapshot([t, 0, MOVE, [], COMBAT, mob_list, body_list])
	snap.call(10, [[3, bits, p]], [[3, NetMobs.Kind.GUNNER, p]])
	var listed := c.mobs.has(3) and c.bodies.has(3)
	var ok := c.store_event(NetEvent.gone(14, 3, NetEvent.NS_MOB))
	var gone_hides := not c.mobs.has(3) and c.bodies.has(3)
	snap.call(12, [[3, bits, p]], [[3, NetMobs.Kind.GUNNER, p]])
	var late_ignored := not c.mobs.has(3) and c.bodies.has(3)
	ok = ok and c.store_event(NetEvent.gone(15, 3)) # an avatar's GONE with the same number
	snap.call(16, [[3, bits, p]], [[3, NetMobs.Kind.GUNNER, p]])
	var back := c.mobs.has(3) and c.bodies.has(3)
	ok = ok and c.store_event(NetEvent.gone(17, 3, NetEvent.NS_BODY))
	var body_gone := c.mobs.has(3) and not c.bodies.has(3)
	check(ok and listed and gone_hides and late_ignored and back and body_gone and int(c.ns_gone_tick[NetEvent.NS_MOB][3]) == 14
		and int(c.ns_gone_tick[NetEvent.NS_BODY][3]) == 17 and int(c.gone_tick.get(3, -1)) == 15,
		"N11 per namespace: a mob GONE hides mob 3 (body 3 stays), a snapshot built before it does not bring it back, a later one does; an avatar GONE and a body GONE with the same number never touch mob 3")


## The leak checker in the mob and body namespaces must find each id clause (and pass ids of other namespaces), or a
## clean S4.2 would prove nothing.
func test_leak_checker_units() -> void:
	var x := 3
	var at := Vector2(500, 400)
	var truth := func(_t: int) -> Dictionary: return {"pos": at, "hitbox": Rect2(494, 370, 12, 30)}
	var bits := NetMobs.pack(NetMobs.Kind.GUNNER, 0, false, 1.0)
	var far := Vector2(100, 100)
	var snap := func(t: int, mob_list: Array, body_list: Array) -> Array:
		return [t, &"snapshot", [t, 0, [Vector2(184, 416), Vector2.ZERO], [], [], mob_list, body_list]]
	var spawn := [11, &"event", NetEvent.mob_shot(11, 9, x, Vector2(100, 380), Vector2(520, 0), NetEvent.PROJ_BULLET)]
	var mob_cases := [
		["a snapshot listing X as a mob", [snap.call(10, [[x, bits, far]], [])], true],
		["a snapshot listing another mob", [snap.call(10, [[4, bits, far]], [])], false],
		["a snapshot listing body 3 (the body namespace)", [snap.call(10, [], [[x, 1, far]])], false],
		["a mob GONE naming X", [[12, &"event", NetEvent.gone(12, x, NetEvent.NS_MOB)]], true],
		["a body GONE with X's number", [[12, &"event", NetEvent.gone(12, x, NetEvent.NS_BODY)]], false],
		["an avatar GONE with X's number", [[12, &"event", NetEvent.gone(12, x)]], false],
		["a mob spawn naming X as shooter", [spawn], true],
		["an avatar spawn with X's number as shooter", [[11, &"event", NetEvent.bullet_spawn(11, 9, x, 0, far, Vector2(520, 0))]], false],
		["the hit of X's bullet", [spawn.duplicate(true), [13, &"event", [NetEvent.BULLET_HIT, 13, 9]]], true],
		["a tick and a bullet id equal to X's number", [[3, &"event", [NetEvent.BULLET_HIT, 3, x]]], false],
		["a Vector2 inside X's hitbox", [[17, &"event", NetEvent.bullet_enter(17, 10, Vector2(497, 380), Vector2(-520, 0))]], true],
		["a Vector2 within 2 px of X", [snap.call(16, [[4, bits, at + Vector2(1.5, 0)]], [])], true],
		["a SOUND cue at X (allowed: N7)", [[18, &"event", NetEvent.sound(18, NetEvent.GUNSHOT, at)]], false],
	]
	var body_cases := [
		["a snapshot listing X as a body", [snap.call(10, [], [[x, 1, far]])], true],
		["a snapshot listing mob 3 (the mob namespace)", [snap.call(10, [[x, bits, far]], [])], false],
		["a body GONE naming X", [[12, &"event", NetEvent.gone(12, x, NetEvent.NS_BODY)]], true],
		["a mob GONE with X's number", [[12, &"event", NetEvent.gone(12, x, NetEvent.NS_MOB)]], false],
		["a body entry at X's position", [snap.call(10, [], [[5, 1, at]])], true],
	]
	var ok := true
	for group: Array in [[NetEvent.NS_MOB, mob_cases], [NetEvent.NS_BODY, body_cases]]:
		for c: Array in group[1]:
			var found := NetHarness.leaks(c[1], x, truth, 10, 20, int(group[0]))
			if (not found.is_empty()) != bool(c[2]):
				ok = false
				print("  leak checker (namespace %d) on %s: %s" % [int(group[0]), c[0], found])
	check(ok, "the N7a leak checker reports a mob's or a body's id in its own namespace (snapshot entry, GONE, mob spawn), its position, hitbox and bullets, and passes the same number in another namespace, a tick, a bullet id and a SOUND cue")


# --- roster -----------------------------------------------------------------------

## A roster's kind: the mob's class name, and "swarm" for a swarm crawler.
func _kind_name(m: Mob) -> String:
	var n: String = (m.get_script() as Script).get_global_name()
	return n + (" (swarm)" if m is Crawler and (m as Crawler).is_swarm else "")


## Debug.force_stalker on (a debug build's forced stalker, as offline's `--stalker`) or back to its default.
func _force_stalker(on: bool) -> void:
	var dbg := root.get_node("/root/Debug")
	dbg.enabled = true if on else OS.is_debug_build()
	dbg.force_stalker = on


## What single player spawns for seed 4242: main.tscn with its level's seed set to 4242 (and no rooms avoided, the
## smuggler on, as the server builds it) before the level builds, with the stalker forced, read before any frame runs.
## No profile, so not the guided raid. {regular: [[kind, position]] in spawn order, captain: {pos, loot_seed, home,
## vents}, stalker: {pos, seed, spots}, event: [kind, trigger time]}.
func _offline_roster() -> Dictionary:
	var saved := Profile.current
	Profile.current = null
	_force_stalker(true)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.tree_entered.connect(_set_seed.bind(main), CONNECT_ONE_SHOT)
	root.add_child(main)
	_force_stalker(false)
	var out := {"regular": [], "captain": {}, "stalker": {}, "event": []}
	for n in main.get_children():
		if n is Captain:
			var c := n as Captain
			out.captain = {"pos": c.global_position, "loot_seed": c.loot_seed, "home": c.home_rect, "vents": c.vents.duplicate(),
				"loot_root": (main.get_node("Level") as Level).loot_seed}
		elif n is Stalker:
			var s := n as Stalker
			out.stalker = {"pos": s.global_position, "seed": s.seed_value, "spots": s.spots.duplicate()}
		elif n is Mob:
			(out.regular as Array).append([_kind_name(n), (n as Mob).global_position])
	var ev: RaidEvents = (main.get_node("Raid") as Raid).events
	if ev != null:
		out.event = [ev.kind, ev.trigger_at]
	var built: int = (main.get_node("Level") as Level).layout_seed
	main.queue_free()
	await process_frame
	await process_frame
	Profile.current = saved
	check(built == SEED, "fixture: single player's Main built seed %d (got %d)" % [SEED, built])
	return out


## Single player's surge for seed 4242 with its player standing at `origin`: main.tscn built as in _offline_roster but
## never processed, its RaidEvents forced to a surge and ticked by hand past the warning. Main rolls its level's loot
## seed per raid; it is set to `loot_root` (the server's) first, so the crawlers' loot seeds compare. [position, loot
## seed] of each crawler Main spawned for it, in order.
func _offline_surge(origin: Vector2, loot_root: int) -> Array:
	var saved := Profile.current
	Profile.current = null
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.process_mode = Node.PROCESS_MODE_DISABLED
	main.tree_entered.connect(_set_seed.bind(main), CONNECT_ONE_SHOT)
	root.add_child(main)
	var raid := main.get_node("Raid") as Raid
	raid.process_mode = Node.PROCESS_MODE_DISABLED # the Raid sets itself ALWAYS; it is ticked by hand here
	(main.get_node("Player") as Player).global_position = origin
	(main.get_node("Level") as Level).loot_seed = loot_root
	var before := main.get_children()
	var out := []
	if raid.events != null:
		raid.events.force(RaidEvents.Kind.SURGE)
		raid.events.tick(0.0)
		raid.events.tick(RaidEvents.SURGE_WARNING + 0.01)
		for n in main.get_children():
			if n is Crawler and not before.has(n):
				out.append([(n as Crawler).global_position, (n as Crawler).loot_seed])
	main.queue_free()
	await process_frame
	Profile.current = saved
	return out


## Runs after Main._enter_tree (which picks a random seed) and before its Level builds.
func _set_seed(main: Node) -> void:
	var lv := main.get_node("Level") as Level
	lv.layout_seed = SEED
	lv.avoid_rooms = PackedStringArray()
	lv.smuggler = true


func check_roster(offline: Array) -> void:
	var server := []
	var ids_ok := true
	for i in H.mob_spawns.size():
		var m: Mob = H.mob_spawns[i][0]
		ids_ok = ids_ok and S.server.mobs.id_of(m) == i + 1
		if not (m is Captain or m is Stalker): # D3's kinds: check_specials
			server.append([_kind_name(m), H.mob_spawns[i][1]])
	var counts := {}
	for e: Array in offline:
		counts[e[0]] = int(counts.get(e[0], 0)) + 1
	print("INFO: seed %d regular roster offline: %d mobs %s" % [SEED, offline.size(), counts])
	var same := server.size() == offline.size()
	for i in mini(server.size(), offline.size()):
		if server[i][0] != offline[i][0] or (server[i][1] as Vector2) != (offline[i][1] as Vector2):
			same = false
			print("  roster differs at %d: server %s, offline %s" % [i, server[i], offline[i]])
	check(same and not offline.is_empty() and counts.size() >= 3,
		"roster: the server spawned single player's regular-kind roster for seed %d: %d mobs, kinds, order and positions equal" % [SEED, server.size()])
	check(ids_ok and S.server.mobs.count() == H.mob_spawns.size(),
		"every server mob (the captain and the stalker too) has an id 1..%d in its own namespace, in spawn order" % H.mob_spawns.size())


## D3: the captain and the (forced) stalker spawn on the server exactly as single player's, and the server rolls the
## raid's event from the same seed and table.
func check_specials(offline: Dictionary) -> void:
	var caps := H.mob_spawns.filter(func(e: Array) -> bool: return e[0] is Captain)
	var stalkers := H.mob_spawns.filter(func(e: Array) -> bool: return e[0] is Stalker)
	var oc: Dictionary = offline.captain
	var cap_ok := S.level.has_lair() and caps.size() == 1 and not oc.is_empty()
	if cap_ok:
		# Main rolls its level's loot seed per raid (the server's waits for S5): the captain's body seed is the same index
		# (#34: 300) into each side's own roll.
		var c: Captain = caps[0][0]
		var same := [(caps[0][1] as Vector2) == (oc.pos as Vector2), c.loot_seed == LootTable.seed_for(S.level.loot_seed, 300)
			and int(oc.loot_seed) == LootTable.seed_for(int(oc.loot_root), 300), c.home_rect == (oc.home as Rect2),
			c.vents == oc.vents and not c.vents.is_empty()]
		cap_ok = not same.has(false)
		if not cap_ok:
			print("  captain [position, loot index, lair, vents] equal: %s; server %s %d %s %s" % [same, caps[0][1], c.loot_seed, c.home_rect, c.vents])
	check(cap_ok, "D3: seed %d has a lair, and the server spawned its one captain as single player does: position %s, loot seed index, lair %s and %d vents equal"
		% [SEED, oc.get("pos"), oc.get("home"), (oc.get("vents", []) as Array).size()])
	var os: Dictionary = offline.stalker
	var st_ok := stalkers.size() == 1 and not os.is_empty()
	if st_ok:
		var s: Stalker = stalkers[0][0]
		st_ok = (stalkers[0][1] as Vector2) == (os.pos as Vector2) and s.seed_value == int(os.seed) and s.spots == os.spots and not s.spots.is_empty()
	check(st_ok, "D3: with the stalker forced (seed %d does not roll one: %s), the server spawned one stalker as single player does: position %s, seed and %d roam spots equal"
		% [SEED, Stalker.rolls(SEED), os.get("pos"), (os.get("spots", []) as Array).size()])
	var ev: Array = offline.event
	check(S.events != null and ev.size() == 2 and S.events.kind == int(ev[0]) and S.events.trigger_at == float(ev[1])
		and S.events.kind == RaidEvents.roll(SEED),
		"D3: the server rolled seed %d's raid event as single player does: %s at %.1f s" % [SEED, RaidEvents.kind_name(S.events.kind) if S.events != null else "-", S.events.trigger_at if S.events != null else -1.0])


# --- live -------------------------------------------------------------------------

func _start() -> bool:
	_force_stalker(true) # the server spawns its roster inside start_server
	var started: bool = await H.start(SEED, true, true)
	_force_stalker(false)
	S = H.S
	A = H.A
	B = H.B
	if not started:
		return false
	for e: Array in H.mob_spawns: # parked: each scenario wakes the one mob it places
		(e[0] as Mob).process_mode = Node.PROCESS_MODE_DISABLED
	a_id = H.a_id
	b_id = H.b_id
	if not await H.settle():
		return false
	floor_y = H.avatar(a_id).global_position.y
	for e: Array in H.mob_spawns:
		if _kind_name(e[0]) == "Mob":
			_gunners.append(e[0])
	print("INFO: %d roster gunners; A at %s" % [_gunners.size(), H.avatar(a_id).global_position])
	return true


## The i-th gunner for a scenario: a roster gunner, or (when the roster has too few) a new one under the server's Mobs
## node, which the server registers like any spawned mob.
func _gunner(i: int) -> Mob:
	while _gunners.size() <= i:
		var m: Mob = MobSpawner.MOB_SCENE.instantiate()
		m.process_mode = Node.PROCESS_MODE_DISABLED
		S.mobs_node.add_child(m)
		_gunners.append(m)
	return _gunners[i]


## Wake `m` on the spawn room's floor at x, facing `face`.
func _use(m: Mob, x: float, face: float) -> void:
	m.global_position = Vector2(x, floor_y - 1.0)
	m.velocity = Vector2.ZERO
	m.facing = face
	m.process_mode = Node.PROCESS_MODE_INHERIT


func _connected(r: NetRaid) -> bool:
	var mp := r.multiplayer.multiplayer_peer
	return mp != null and mp.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and r.client != null


## One tick of `bit` pressed on client `r`'s input.
func _press(r: NetRaid, bit: int) -> void:
	r.client.input_override.buttons |= bit
	await physics_frame
	r.client.input_override.buttons &= ~bit


## A fires one shot at `at`, then waits out the pistol's cooldown (6 rounds/s).
func _a_fires_at(at: Vector2) -> void:
	var av := H.avatar(a_id)
	if av.ammo <= 0 and not av.reloading:
		await _press(A, NetInput.RELOAD_PRESSED)
		await H.wait(func() -> bool: return not av.reloading and av.ammo > 0, "A's reload", 3.0)
	A.client.input_override.aim = (at - (av.global_position + av.shoulder_local())).angle()
	A.client.input_override.buttons = NetInput.FIRE_HELD | NetInput.FIRE_PRESSED
	await physics_frame
	A.client.input_override.buttons = 0
	await H.ticks(12)


## Walk B (its client's input) until its server avatar passes `x`, then stop and let it come to rest.
func _walk_b_to(x: float) -> bool:
	var av := H.avatar(b_id)
	var dir := signf(x - av.global_position.x)
	B.client.input_override.move_x = dir
	var ok: bool = await H.wait(func() -> bool: return (av.global_position.x - x) * dir >= 0.0, "B to walk to x %.0f" % x)
	if not ok:
		print("  B: hp %.0f kia %s at %s velocity %s buttons %d" % [av.hp, (S.server.peers[b_id] as NetServer.Peer).kia, av.global_position, av.velocity, B.client.input_override.buttons])
	B.client.input_override.move_x = 0.0
	await H.ticks(20)
	return ok


func _outbox(id: int) -> Array:
	return (S.server.peers[id] as NetServer.Peer).outbox


func _events(c: NetClient, kind: int) -> Array:
	return c.events.filter(func(e: Array) -> bool: return int(e[0]) == kind)


## Client `c`'s namespaced GONEs for `id` in `ns`.
func _gones(c: NetClient, id: int, ns: int) -> Array:
	return _events(c, NetEvent.GONE).filter(func(e: Array) -> bool: return NetEvent.gone_ns(e) == ns and int(e[2]) == id)


## Client `c`'s mob spawn events naming mob `id`.
func _mob_spawns(c: NetClient, id: int) -> Array:
	return _events(c, NetEvent.BULLET_SPAWN).filter(func(e: Array) -> bool:
		return NetEvent.shooter_ns(e) == NetEvent.NS_MOB and int(e[3]) == id)


## The received snapshots of `c` whose list at `index` (5: mobs, 6: bodies) has an entry with `id`.
func _snaps_listing(c: NetClient, index: int, id: int) -> Array:
	return c.snapshot_log.filter(func(s: Array) -> bool:
		if s.size() <= index:
			return false
		for e: Array in s[index]:
			if int(e[0]) == id:
				return true
		return false)


## The server's ENet packet throttle toward peer `id` (0..PACKET_THROTTLE_SCALE: the share of unreliable packets ENet
## lets through), or -1 without an ENet peer for it.
func _packet_throttle(id: int) -> int:
	var enp := S.multiplayer.multiplayer_peer as ENetMultiplayerPeer
	var pp := enp.get_peer(id) if enp != null else null
	return int(pp.get_statistic(ENetPacketPeer.PEER_PACKET_THROTTLE)) if pp != null else -1


func _no_mob_bullets() -> bool:
	for n in S.mobs_node.get_children():
		if n is Projectile:
			return false
	return true


## S4.1 (noticing): mobs notice a server avatar by the flashlight state the W1 frame's FLASHLIGHT_PRESSED bit toggles.
func scenario_noticing() -> void:
	print("-- noticing")
	var av_a := H.avatar(a_id)
	var av_b := H.avatar(b_id)
	_g1 = _gunner(0)
	# B out of A's line of fire first: A's shots from inside B's hitbox would hit B (friendly fire, Q14).
	if not check(await _walk_b_to(B_X), "fixture: B walked right to x %.0f" % av_b.global_position.x):
		_abort = true
		return
	check(av_a.flashlight_on and av_b.flashlight_on, "fixture: both server avatars start with the flashlight on")
	A.client.input_override.aim = 0.0 # toward the gunner
	B.client.input_override.aim = PI
	_press(A, NetInput.FLASHLIGHT_PRESSED)
	await _press(B, NetInput.FLASHLIGHT_PRESSED)
	var off: bool = await H.wait(func() -> bool: return not av_a.flashlight_on and not av_b.flashlight_on, "both flashlights off")
	if not check(off, "noticing: the frame's FLASHLIGHT_PRESSED bit turned both server avatars' flashlights off"):
		_abort = true
		return
	_use(_g1, av_a.global_position.x + NOTICE_GAP, -1.0) # patrolling toward A
	await H.ticks(20)
	var d := _g1.global_position.distance_to(av_a.global_position)
	var d_b := _g1.global_position.distance_to(av_b.global_position)
	check(_g1.state == Mob.State.PATROL and d > DARK_RANGE + 10.0 and d_b > DARK_RANGE + 10.0,
		"noticing: with both flashlights off, a gunner %.0f px from A and %.0f px from B (dark notice range %.0f px) notices neither" % [d, d_b, DARK_RANGE])
	await _press(A, NetInput.FLASHLIGHT_PRESSED)
	var noticed: bool = await H.wait(func() -> bool: return _g1.state != Mob.State.PATROL, "the gunner to notice A's light", 3.0)
	check(noticed and av_a.flashlight_on and not av_b.flashlight_on and _g1.target == av_a,
		"noticing: A's flashlight turned on by the bit, pointed at it, makes the gunner notice A (state %d), not the dark B" % _g1.state)
	await _press(B, NetInput.FLASHLIGHT_PRESSED)
	await H.wait(func() -> bool: return av_b.flashlight_on, "B's flashlight back on")


## S4.3: A kills the gunner that noticed it.
func scenario_kill_credit() -> void:
	print("-- kill_credit")
	if _abort:
		return
	var av_a := H.avatar(a_id)
	var g_id := S.server.mobs.id_of(_g1)
	var shots := 0
	while _g1.state != Mob.State.DEAD and shots < 20:
		await _a_fires_at(_g1.damage_center())
		shots += 1
	if not check(_g1.state == Mob.State.DEAD, "fixture: A killed gunner %d on the server (%d shots)" % [g_id, shots]):
		return
	await H.ticks(12)
	var body_id := S.server.mobs.body_of(g_id)
	var body := S.server.mobs.body_node(body_id)
	check(body_id >= 1 and body is LootContainer and body.get_parent() == _g1 and (body as LootContainer).inventory != null
		and not (body as LootContainer).inventory.items().is_empty(),
		"S4.3: the dead gunner is a lootable body on the server (body id %d, holding %d stacks)"
			% [body_id, (body as LootContainer).inventory.items().size() if body is LootContainer and (body as LootContainer).inventory != null else -1])
	var run_a: RaidRun = (S.server.peers[a_id] as NetServer.Peer).run
	var run_b: RaidRun = (S.server.peers[b_id] as NetServer.Peer).run
	check(_g1.killer() == av_a and run_a.kill_xp == GUNNER_XP and run_a.stats.total_kills() == 1,
		"S4.3: the killing hit was A's, and A's run got the kill and its %d XP (kill XP %d, kills %d)" % [GUNNER_XP, run_a.kill_xp, run_a.stats.total_kills()])
	check(run_b.kill_xp == 0 and run_b.stats.total_kills() == 0, "S4.3: B's run got nothing (kill XP %d, kills %d)" % [run_b.kill_xp, run_b.stats.total_kills()])
	var gones := _gones(A.client, g_id, NetEvent.NS_MOB)
	var gone_t := int(gones[0][1]) if gones.size() == 1 else -1
	var listed := _snaps_listing(A.client, 5, g_id)
	var after := listed.filter(func(s: Array) -> bool: return int(s[0]) >= gone_t)
	var bodies := _snaps_listing(A.client, 6, body_id)
	var body_ok := not bodies.is_empty()
	var truth := H.mob_truth(g_id) # a body lies where its mob is (it may still slide or fall just after death)
	for s: Array in bodies:
		for e: Array in s[6]:
			if int(e[0]) == body_id:
				var tr: Dictionary = truth.call(int(s[0]))
				body_ok = body_ok and int(e[1]) == NetMobs.Kind.GUNNER and not tr.is_empty() and (e[2] as Vector2).distance_to(tr.pos) < 0.01
	var first_body := int(bodies[0][0]) if not bodies.is_empty() else -1
	var throttle := _packet_throttle(a_id)
	check(throttle == ENetPacketPeer.PACKET_THROTTLE_SCALE,
		"N1: the server's ENet packet throttle toward A held at %d/%d through A's fire: no unreliable snapshot was dropped by the sender"
			% [throttle, ENetPacketPeer.PACKET_THROTTLE_SCALE])
	check(not listed.is_empty() and gones.size() == 1 and after.is_empty() and body_ok and first_body == gone_t
		and A.client.bodies.has(body_id) and not A.client.mobs.has(g_id),
		"S4.3: A saw the gunner's mob entry (%d snapshots), one GONE in the mob namespace at its death (tick %d), and its body entry [id, GUNNER, position] from that snapshot on (first at %d; %d snapshots, %s)"
			% [listed.size(), gone_t, first_body, bodies.size(), "positions right" if body_ok else "a wrong field"])
	await H.ticks(NetClient.INTERP_DELAY_TICKS as int + 8)
	var bp: MobPuppet = A.client.body_puppets.get(body_id)
	check(not A.client.mob_puppets.has(g_id) and bp != null and bp.dead and bp.kind == NetMobs.Kind.GUNNER
		and bp.global_position.distance_to(_g1.global_position) < 2.0 and not bp.is_in_group(&"damageable"),
		"D2: after the GONE A draws no puppet for mob %d and a static dead-look body puppet for body %d at the body's position" % [g_id, body_id])


## D2: a client branch holds mob puppets, but no Mob and nothing that simulates: no CollisionObject2D, no physics
## processing, nothing in the damageable group.
func check_no_client_mob_logic() -> void:
	for c: NetRaid in [A, B]:
		var label := "A" if c == A else "B"
		var root := c.get_parent()
		var puppets := 0
		var bad := 0
		var stack: Array[Node] = [root]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			stack.append_array(n.get_children())
			if n is MobPuppet:
				puppets += 1
				if n.is_physics_processing() or n.is_in_group(&"damageable"):
					bad += 1
			if n is Mob or (n.get_parent() is MobPuppet) or (n is MobPuppet and n is CollisionObject2D):
				bad += 1
		var mine := c.client.mob_puppets.size() + c.client.body_puppets.size()
		check(bad == 0 and puppets == mine and mine > 0,
			"D2: %s's branch has %d mob and body puppets, and no Mob node, collision or physics processing under them (%d violations)"
				% [label, puppets, bad])


## S4.1: a gunner between A and B, both lit toward it, engages and damages the nearer avatar.
func scenario_nearer_of_two() -> void:
	print("-- nearer_of_two")
	if _abort:
		return
	var av_a := H.avatar(a_id)
	var av_b := H.avatar(b_id)
	if not check(await _walk_b_to(B_X), "fixture: B walked right to x %.0f" % av_b.global_position.x):
		_abort = true
		return
	av_a.hp = av_a.max_hp
	av_b.hp = av_b.max_hp
	A.client.input_override.aim = 0.0 # both lights point at the gunner between them
	B.client.input_override.aim = PI
	await H.ticks(6)
	var g := _gunner(1)
	var g_id := S.server.mobs.id_of(g)
	var first: Player = g.targets[0] if not g.targets.is_empty() else null
	var near := av_b if first == av_a else av_a
	var far := av_a if near == av_b else av_b
	var near_name := "A" if near == av_a else "B"
	var x := near.global_position.x + (NEAR_GAP if near == av_a else -NEAR_GAP)
	var hp_near := near.hp
	var hp_far := far.hp
	var near_c := A.client if near == av_a else B.client
	var t0 := S.server.tick
	_use(g, x, signf(near.global_position.x - x))
	await physics_frame
	var lit := true
	for p: Player in [av_a, av_b]:
		var light_at := p.global_position + p.shoulder_local()
		var reach := Mob.notice_range_for(g.notice_range, p.flashlight_on, Vector2.from_angle(p.aim_angle), g.eye_global() - light_at)
		lit = lit and reach > g.eye_global().distance_to(light_at) + 20.0
	check(first != null and g.targets.size() == 2 and lit,
		"fixture: the gunner's candidates are both avatars (first registered: %s), and both are well inside its lit notice range"
			% ("A" if first == av_a else "B"))
	var hit: bool = await H.wait(func() -> bool: return near.hp < hp_near, "the gunner to damage the nearer avatar", 8.0)
	var engaged := g.target
	g.process_mode = Node.PROCESS_MODE_DISABLED
	await H.wait(_no_mob_bullets, "the gunner's bullets to end")
	await H.ticks(6)
	var dmg := _events(near_c, NetEvent.DAMAGE).filter(func(e: Array) -> bool: return int(e[1]) >= t0)
	check(hit and engaged == near and far.hp == hp_far and is_equal_approx(near.hp, hp_near - floorf((hp_near - near.hp) / g.bullet_damage) * g.bullet_damage),
		"S4.1: the gunner engaged and damaged the nearer avatar %s (%.0f px; HP %.0f -> %.0f, %.0f per bullet), not the first registered, and the farther one kept %.0f HP"
			% [near_name, NEAR_GAP, hp_near, near.hp, g.bullet_damage, hp_far])
	check(not dmg.is_empty() and dmg.all(func(e: Array) -> bool: return e.size() == 4) and not _mob_spawns(near_c, g_id).is_empty(),
		"S4.1: %s's client got %d DAMAGE events (amount and direction only) and the gunner's shots as spawns naming mob %d"
			% [near_name, dmg.size(), g_id])
	# D2: the engaged client draws it: a puppet of the right kind at the server position (parked, so interpolation has
	# caught up), and each shot as a cosmetic bullet naming the mob, never its own.
	var pup: MobPuppet = near_c.mob_puppets.get(g_id)
	check(pup != null and pup.kind == NetMobs.Kind.GUNNER and not pup.dead and pup.global_position.distance_to(g.global_position) < 2.0,
		"D2: %s's client draws mob %d as a GUNNER puppet at its server position (off by %.2f px)"
			% [near_name, g_id, pup.global_position.distance_to(g.global_position) if pup != null else -1.0])
	var shots_drawn := near_c.cosmetic_log.filter(func(r: Dictionary) -> bool:
		return int(r.shooter_ns) == NetEvent.NS_MOB and int(r.shooter) == g_id and int(r.kind) == NetEvent.PROJ_BULLET and not bool(r.predicted))
	check(not shots_drawn.is_empty() and shots_drawn.all(func(r: Dictionary) -> bool: return bool(r.snapped) and int(r.id) > 0),
		"D2: %s's client drew %d cosmetic bullets for the gunner's shots (a mob's spawn is never the own shot)" % [near_name, shots_drawn.size()])


## S4.2: a gunner outside A's sight shoots B, then B kills it; neither the mob nor its body leaks to A.
func scenario_hidden_shooter() -> void:
	print("-- hidden_shooter")
	if _abort:
		return
	var av_a := H.avatar(a_id)
	var av_b := H.avatar(b_id)
	av_b.hp = av_b.max_hp
	B.client.input_override.aim = 0.0 # toward the gunner
	await H.ticks(6)
	var g := _gunner(2)
	var g_id := S.server.mobs.id_of(g)
	var bullets0 := S.server.bullets
	var sounds0 := A.client.sound_log.size()
	var run_b: RaidRun = (S.server.peers[b_id] as NetServer.Peer).run
	var xp_b := run_b.kill_xp
	_use(g, HIDDEN_X, -1.0)
	# A parked roster mob may have been in A's sight where it spawned: moved out of it, it gets A one GONE at the next
	# snapshot, the notice itself, before the interval opens (it cannot fire for 0.55 s: reaction and draw time).
	await H.ticks(NetServer.SNAPSHOT_EVERY + 1)
	var t0 := S.server.tick
	var opening := _gones(A.client, g_id, NetEvent.NS_MOB)
	check(opening.size() <= 1 and (opening.is_empty() or int(opening[0][1]) < t0) and S.server.bullets == bullets0,
		"fixture: the gunner, moved out of A's sight, has not fired and is known to A no more (%d GONE before tick %d)" % [opening.size(), t0])
	var seen := {"hidden": true, "ticks": 0} # a lambda captures locals by value: share a Dictionary
	var watch := func() -> void:
		var rect := NetServer.sight_rect(av_a)
		var pts := g.fog_sample_points()
		pts.append_array(NetMobs.body_points(g.global_position))
		for pt in pts:
			if rect.has_point(pt):
				seen.hidden = false
		if S.server.mob_relevant(a_id, g_id):
			seen.hidden = false
		seen.ticks = int(seen.ticks) + 1
	physics_frame.connect(watch)
	var entered := func() -> bool:
		if S.server.bullets - bullets0 < 3:
			return false
		for e: Array in _events(A.client, NetEvent.BULLET_ENTER):
			if int(e[2]) > bullets0:
				return true
		return false
	var shot: bool = await H.wait(entered, "the hidden gunner's shots (3) and a BULLET_ENTER at A", 10.0)
	g.take_damage(10000.0, Vector2.LEFT, g.damage_center(), av_b)
	await H.wait(_no_mob_bullets, "the hidden gunner's bullets to end")
	await H.ticks(12)
	physics_frame.disconnect(watch)
	var t1 := S.server.tick
	var body_id := S.server.mobs.body_of(g_id)
	var shots := S.server.bullets - bullets0
	check(shot and bool(seen.hidden) and g.state == Mob.State.DEAD and body_id >= 1,
		"fixture: the gunner (x %.0f, outside A's N13 rect at every one of %d ticks) fired %d shots at B, then died as body %d"
			% [g.global_position.x, int(seen.ticks), shots, body_id])
	check(run_b.kill_xp - xp_b == GUNNER_XP, "S4.3: B's killing hit credited B's run with %d XP" % GUNNER_XP)
	# B sees the gunner: its entries, its shots named, its GONE at death, its body.
	var b_spawns := _mob_spawns(B.client, g_id)
	check(not _snaps_listing(B.client, 5, g_id).is_empty() and b_spawns.size() == shots
		and b_spawns.all(func(e: Array) -> bool: return NetEvent.projectile_kind(e) == NetEvent.PROJ_BULLET)
		and _gones(B.client, g_id, NetEvent.NS_MOB).size() == 1 and not _snaps_listing(B.client, 6, body_id).is_empty(),
		"B, who sees the gunner, got its mob entries, a BULLET_SPAWN naming mob %d for each of its %d shots, one mob GONE at its death and its body entry"
			% [g_id, shots])
	# A does not: its bullets enter A's view with no shooter, and its shots are heard as cues.
	var enters := _events(A.client, NetEvent.BULLET_ENTER).filter(func(e: Array) -> bool: return int(e[2]) > bullets0)
	var spawns_at_a := _events(A.client, NetEvent.BULLET_SPAWN).filter(func(e: Array) -> bool: return int(e[2]) > bullets0)
	var cues := _events(A.client, NetEvent.SOUND).filter(func(e: Array) -> bool:
		return int(e[1]) >= t0 and int(e[1]) <= t1 and int(e[2]) == NetEvent.GUNSHOT and e.size() == 4)
	check(not enters.is_empty() and enters.all(func(e: Array) -> bool: return e.size() == 5) and spawns_at_a.is_empty(),
		"S4.2: the hidden gunner's bullets reached A only as %d BULLET_ENTERs [kind, tick, bullet id, position, velocity], never a spawn" % enters.size())
	check(cues.size() == shots and A.client.sound_log.size() - sounds0 >= shots,
		"S4.2: A heard each of the %d hidden shots as a GUNSHOT cue with no entity id (%d cues)" % [shots, cues.size()])
	var truth := H.mob_truth(g_id)
	for which: Array in [["the mob", NetEvent.NS_MOB, g_id], ["its body", NetEvent.NS_BODY, body_id]]:
		_check_no_leaks("S4.2 (%s)" % which[0], int(which[1]), int(which[2]), truth, t0, t1)
	print("INFO: N7a container contents: N/A in D1 (a body entry carries no contents; looting is S5)")


## The server's captain, or null.
func _captain() -> Captain:
	for e: Array in H.mob_spawns:
		if e[0] is Captain:
			return e[0]
	return null


## The server's stalker, or null.
func _stalker() -> Stalker:
	for e: Array in H.mob_spawns:
		if e[0] is Stalker:
			return e[0]
	return null


## The newest mob entry for `id` that client `c` received in a snapshot after server tick `after`, or [].
func _last_entry(c: NetClient, id: int, after: int) -> Array:
	var found := []
	for s: Array in c.snapshot_log:
		if int(s[0]) > after and s.size() > 5:
			for e: Array in s[5]:
				if int(e[0]) == id:
					found = e
	return found


## Client `c`'s map-wide BOSS_ROAR cues.
func _roars(c: NetClient) -> Array:
	return _events(c, NetEvent.SOUND).filter(func(e: Array) -> bool: return e.size() == 3 and int(e[2]) == NetEvent.BOSS_ROAR)


## The kind and position of client `c`'s newest entry for mob `id` after `after`, and of its puppet, against where the
## server mob `m` stands: true when the entry and puppet are of `kind`, live, and there.
func _drawn_as(c: NetClient, id: int, after: int, m: Mob, kind: int) -> bool:
	var e := _last_entry(c, id, after)
	var pup: MobPuppet = c.mob_puppets.get(id)
	return not e.is_empty() and int(NetMobs.unpack(int(e[1])).kind) == kind and (e[2] as Vector2).distance_to(m.global_position) < 0.01 \
		and pup != null and pup.kind == kind and not pup.dead and pup.global_position.distance_to(m.global_position) < 2.0


## D3: the captain (parked in its lair) moved into A's sight reaches A as a CAPTAIN entry and puppet; moved back, A gets
## its GONE.
func scenario_captain_in_sight() -> void:
	print("-- captain_in_sight")
	if _abort:
		return
	var c := _captain()
	if not check(c != null, "fixture: the server has a captain"):
		return
	var cid := S.server.mobs.id_of(c)
	var lair_at := c.global_position
	var t0 := S.server.tick
	c.global_position = Vector2(H.avatar(a_id).global_position.x + IN_SIGHT_GAP, floor_y - 1.0)
	var listed: bool = await H.wait(func() -> bool: return not _last_entry(A.client, cid, t0).is_empty(), "A to get the captain's entry", 3.0)
	await H.ticks(NetClient.INTERP_DELAY_TICKS as int + 8)
	check(listed and _drawn_as(A.client, cid, t0, c, NetMobs.Kind.CAPTAIN),
		"D3: the captain in A's sight reaches A as a CAPTAIN entry [id %d, bits, position] and A draws a CAPTAIN puppet there" % cid)
	var g0 := _gones(A.client, cid, NetEvent.NS_MOB).size()
	c.global_position = lair_at
	var gone: bool = await H.wait(func() -> bool: return _gones(A.client, cid, NetEvent.NS_MOB).size() > g0, "the captain's GONE at A", 3.0)
	check(gone and not A.client.mob_puppets.has(cid), "D3: back in its lair, out of A's sight, the captain gets A a GONE in the mob namespace and its puppet goes")


## D3: out of A's sight, the captain enters phase 2: its vent crawlers are server mobs with every avatar as a candidate,
## its roar reaches A and B as a map-wide cue, and nothing in A's payloads gives the captain away (S4.2).
func scenario_captain_vents() -> void:
	print("-- captain_vents")
	if _abort:
		return
	var c := _captain()
	if c == null:
		return
	var cid := S.server.mobs.id_of(c)
	var av_a := H.avatar(a_id)
	var av_b := H.avatar(b_id)
	await H.ticks(NetServer.SNAPSHOT_EVERY + 1)
	var t0 := S.server.tick
	var n0 := S.server.mobs.count()
	var roars_a := _roars(A.client).size()
	var roars_b := _roars(B.client).size()
	var seen := {"hidden": true, "ticks": 0}
	var watch := func() -> void:
		var rect := NetServer.sight_rect(av_a)
		for pt in c.fog_sample_points():
			if rect.has_point(pt):
				seen.hidden = false
		if S.server.mob_relevant(a_id, cid):
			seen.hidden = false
		seen.ticks = int(seen.ticks) + 1
	physics_frame.connect(watch)
	c.take_damage((c.hp - c.max_hp * 0.5) / (1.0 - c.soak), Vector2.LEFT, c.damage_center(), null) # to half HP: phase 2
	var phase := c.phase
	c.process_mode = Node.PROCESS_MODE_INHERIT
	var vented: bool = await H.wait(func() -> bool: return c.vent_crawlers().size() >= Captain.VENT_WAVE, "the captain's first vent wave", 3.0)
	c.process_mode = Node.PROCESS_MODE_DISABLED
	var crawlers: Array[Crawler] = c.vent_crawlers().duplicate()
	for v in crawlers:
		v.process_mode = Node.PROCESS_MODE_DISABLED
	await H.ticks(60) # a second of S4.2 interval after the roar
	physics_frame.disconnect(watch)
	var t1 := S.server.tick
	var ids_ok := vented and crawlers.size() == Captain.VENT_WAVE and S.server.mobs.count() == n0 + Captain.VENT_WAVE
	for i in crawlers.size():
		var v := crawlers[i]
		var vid := S.server.mobs.id_of(v)
		ids_ok = ids_ok and vid == n0 + 1 + i and S.server.mobs.mob(vid) == v and NetMobs.kind_of(v) == NetMobs.Kind.CRAWLER \
			and v.targets.size() == 2 and v.targets.has(av_a) and v.targets.has(av_b)
	check(phase == 2 and ids_ok,
		"D3: in phase %d the captain's vents put out %d crawlers, each a server mob with the next ids (%d..%d, mob namespace), drawn as a CRAWLER, with both avatars as candidates"
			% [phase, crawlers.size(), n0 + 1, n0 + crawlers.size()])
	var new_a := _roars(A.client).slice(roars_a)
	var new_b := _roars(B.client).slice(roars_b)
	var logged := A.client.sound_log.filter(func(r: Array) -> bool: return int(r[1]) == NetEvent.BOSS_ROAR and r[2] == null)
	check(bool(seen.hidden) and new_a.size() == 1 and new_b.size() == 1 and NetEvent.valid(new_a[0]) and not logged.is_empty(),
		"D3: the captain (out of A's sight at all %d ticks) roared at phase 2, and A and B each got one map-wide cue [SOUND, tick, BOSS_ROAR], no position or id (A played it flat)"
			% int(seen.ticks))
	_check_no_leaks("S4.2 (the captain)", NetEvent.NS_MOB, cid, H.mob_truth(cid), t0, t1)


## D3: the stalker. Its server-side player_sees reads every live avatar; in the vents it is in no payload to A even
## inside A's sight (S4.2); out of the vents and in A's sight A gets its entry; slipping into the vents gets A a GONE.
func scenario_stalker() -> void:
	print("-- stalker")
	if _abort:
		return
	var s := _stalker()
	if not check(s != null, "fixture: the server has the forced stalker"):
		return
	var sid := S.server.mobs.id_of(s)
	var av_a := H.avatar(a_id)
	var av_b := H.avatar(b_id)
	var eye_a := av_a.global_position + av_a.shoulder_local()
	var eye_b := av_b.global_position + av_b.shoulder_local()
	var reach := Stalker.PLAYER_SIGHT
	# player_sees (the no-fog branch): a point only A sees, one only B sees, one neither does.
	var only_a := Vector2.INF
	for dx in range(0, 240, 8):
		var p := eye_a - Vector2(dx, 0)
		if p.distance_to(eye_b) > reach + 8.0 and S.server.point_in_sight(a_id, p):
			only_a = p
			break
	var only_b := eye_b + Vector2(250, 0)
	var neither := eye_b + Vector2(0, -2.0 * reach)
	check(only_a != Vector2.INF and only_b.distance_to(eye_a) > reach + 8.0 and s.targets.has(av_a) and s.targets.has(av_b)
		and s.player_sees(only_a) and s.player_sees(only_b) and not s.player_sees(neither),
		"D3: the server stalker's player_sees reads every live avatar's eye (a clear ray within %.0f px): it sees %s only A sees and %s only B sees, and not %s"
			% [reach, only_a, only_b, neither])
	# Into the vents: from the far end of the spawn floor, toward a noise on another storey out of everyone's sight.
	var p_out := Vector2(STALKER_OUT_X, floor_y - 1.0)
	var p_in := Vector2(av_a.global_position.x + IN_SIGHT_GAP, floor_y - 1.0)
	var rect_a := NetServer.sight_rect(av_a)
	var emerge := Vector2.INF
	for sp: Vector2 in s.spots:
		if sp.distance_to(eye_a) > reach + 32.0 and sp.distance_to(eye_b) > reach + 32.0 and absf(sp.y - floor_y) > Stalker.STOREY_DY + 8.0 \
				and not rect_a.has_point(sp) and (emerge == Vector2.INF or sp.distance_to(p_out) < emerge.distance_to(p_out)):
			emerge = sp
	if not check(emerge != Vector2.INF and p_out.distance_to(eye_a) > reach + 32.0 and p_out.distance_to(eye_b) > reach + 32.0
			and not rect_a.has_point(p_out), "fixture: the stalker starts at %s, out of A's sight and out of both avatars' reach, toward roam spot %s on another storey" % [p_out, emerge]):
		return
	s.global_position = p_out
	s.velocity = Vector2.ZERO
	s.process_mode = Node.PROCESS_MODE_INHERIT
	s.hear(emerge)
	var vented: bool = await H.wait(s.is_venting, "the stalker to slip into the vents", 3.0)
	s.global_position = p_in # in the vents, but standing in A's sight: only the venting rule keeps it from A
	var t0 := S.server.tick + 1
	var rec := {"venting": {}, "relevant": false, "in_sight": true}
	var watch := func() -> void:
		rec.venting[S.server.tick + 1] = s.is_venting() # the state the coming tick's snapshot reads
		if s.is_venting():
			if S.server.mob_relevant(a_id, sid):
				rec.relevant = true
			var any := false
			for pt in s.fog_sample_points():
				any = any or S.server.point_in_sight(a_id, pt)
			rec.in_sight = bool(rec.in_sight) and any
	physics_frame.connect(watch)
	var out: bool = await H.wait(func() -> bool: return not s.is_venting(), "the stalker to come out of the vents", 6.0)
	s.process_mode = Node.PROCESS_MODE_DISABLED
	physics_frame.disconnect(watch)
	var t1 := t0
	for t: int in rec.venting:
		if rec.venting[t]:
			t1 = maxi(t1, t)
	t1 -= 1
	check(vented and out and not bool(rec.relevant) and bool(rec.in_sight) and t1 > t0 + NetServer.SNAPSHOT_EVERY * 4,
		"D3: the stalker was in the vents at ticks %d-%d, its sight points in A's sight at every one, and mob_relevant kept it from A" % [t0, t1])
	_check_no_leaks("S4.2 (the venting stalker)", NetEvent.NS_MOB, sid, H.mob_truth(sid), t0, t1, false)
	check(s.global_position.distance_to(emerge) < 1.0 and not S.server.mob_relevant(a_id, sid),
		"D3: it came out of the vents at %s, out of A's sight" % s.global_position)
	# Out of the vents and in sight: A gets its entry.
	var t2 := S.server.tick
	s.global_position = p_in
	var listed: bool = await H.wait(func() -> bool: return not _last_entry(A.client, sid, t2).is_empty(), "A to get the stalker's entry", 3.0)
	await H.ticks(NetClient.INTERP_DELAY_TICKS as int + 8)
	check(listed and _drawn_as(A.client, sid, t2, s, NetMobs.Kind.STALKER),
		"D3: out of the vents and in A's sight, the stalker reaches A as a STALKER entry [id %d, bits, position] and A draws a STALKER puppet there" % sid)
	# Slipping into the vents in A's sight: a GONE.
	var g0 := _gones(A.client, sid, NetEvent.NS_MOB).size()
	s.mode = Stalker.Mode.VENT
	var gone: bool = await H.wait(func() -> bool: return _gones(A.client, sid, NetEvent.NS_MOB).size() > g0, "the stalker's GONE at A", 3.0)
	check(gone and not A.client.mob_puppets.has(sid), "D3: slipping into the vents in A's sight, the stalker gets A a GONE in the mob namespace and its puppet goes")
	s.mode = Stalker.Mode.PROWL
	s.global_position = emerge


## D3: a forced surge on the server spawns single player's crawlers (positions and loot seeds) for the same origin, as
## server mobs with both avatars as candidates.
func scenario_surge() -> void:
	print("-- surge")
	if _abort:
		return
	if not check(S.events != null, "fixture: the server runs the raid's events"):
		return
	var av_a := H.avatar(a_id)
	var av_b := H.avatar(b_id)
	var n0 := S.server.mobs.count()
	var got := {"at": [], "origin": Vector2.INF}
	var on_surge := func(at: Array) -> void:
		got.at = at.duplicate()
		got.origin = S.surge_origin()
		for id in range(n0 + 1, S.server.mobs.count() + 1): # parked as they appear
			S.server.mobs.mob(id).process_mode = Node.PROCESS_MODE_DISABLED
	S.events.surge_spawned.connect(on_surge, CONNECT_ONE_SHOT)
	S.events.force(RaidEvents.Kind.SURGE)
	var spawned: bool = await H.wait(func() -> bool: return not (got.at as Array).is_empty(), "the server's surge", RaidEvents.SURGE_WARNING + 3.0)
	var server_side := []
	var mobs_ok := spawned
	for id in range(n0 + 1, S.server.mobs.count() + 1):
		var m := S.server.mobs.mob(id)
		mobs_ok = mobs_ok and m is Crawler and not (m as Crawler).is_swarm and m.targets.size() == 2 and m.targets.has(av_a) and m.targets.has(av_b)
		server_side.append([m.global_position, (m as Crawler).loot_seed if m is Crawler else -1])
	var offline: Array = await _offline_surge(got.origin, S.level.loot_seed)
	var positions := []
	for e: Array in offline:
		positions.append(e[0])
	print("INFO: surge around %s: server %s, offline %s" % [got.origin, server_side, offline])
	check(spawned and offline.size() == RaidEvents.SURGE_COUNT and server_side == offline and got.at == positions,
		"D3: a forced surge spawned %d crawlers on the server at single player's positions with its loot seeds, for the same origin %s"
			% [server_side.size(), got.origin])
	check(mobs_ok and S.server.mobs.count() == n0 + RaidEvents.SURGE_COUNT,
		"D3: the surge's crawlers are server mobs (ids %d..%d, mob namespace) with both avatars as candidates" % [n0 + 1, S.server.mobs.count()])


func _check_no_leaks(label: String, ns: int, x_id: int, truth: Callable, t0: int, t1: int, need_events := true) -> void:
	var sent_all := _outbox(a_id)
	var got_all := NetHarness.received_record(A.client)
	var sent := 0
	var sent_events := 0
	for e: Array in sent_all:
		if int(e[0]) >= t0 and int(e[0]) <= t1:
			sent += 1
			sent_events += 1 if e[1] == &"event" else 0
	var found := NetHarness.leaks(sent_all, x_id, truth, t0, t1, ns)
	for line: String in found.slice(0, 10):
		print("  leak: %s" % line)
	check(sent >= (t1 - t0) / NetServer.SNAPSHOT_EVERY and (sent_events > 0 or not need_events) and found.is_empty(),
		"%s: no N7a leak in A's outbox, ticks %d-%d (%d payloads, %d events checked; %d leaks)" % [label, t0, t1, sent, sent_events, found.size()])
	var got_in := 0
	for e: Array in got_all:
		if int(e[0]) >= t0 and int(e[0]) <= t1:
			got_in += 1
	var found_got := NetHarness.leaks(got_all, x_id, truth, t0, t1, ns)
	for line: String in found_got.slice(0, 10):
		print("  leak received: %s" % line)
	check(got_in >= (t1 - t0) / NetServer.SNAPSHOT_EVERY / 2 and found_got.is_empty(),
		"%s: no N7a leak in what A's client received, ticks %d-%d (%d snapshots and events; %d leaks)" % [label, t0, t1, got_in, found_got.size()])


## S4.5: every snapshot the networked scenarios sent A and B (the N7a outbox records each at NetRaid._send), by size.
func _collect_snapshot_sizes() -> void:
	for id: int in [a_id, b_id]:
		var biggest := 0
		var mobs_max := 0
		for e: Array in _outbox(id):
			if e[1] == &"snapshot":
				var size := var_to_bytes(e[2]).size()
				_sizes.append(size)
				biggest = maxi(biggest, size)
				mobs_max = maxi(mobs_max, (e[2][5] as Array).size() + (e[2][6] as Array).size())
		print("INFO: peer %d: largest snapshot in the outbox %d bytes, up to %d mob and body entries" % [id, biggest, mobs_max])


## S4.4 (report only): the full roster and 8 test avatars with no network, 600 server ticks; the p50 and p95 of wall time
## per tick (events, NetServer.step, snapshot_for for the 8 viewers on a snapshot tick). Never fails on the numbers: only
## that it ran. The by-hand check with a threshold is tests/perf_net_server.gd. Its snapshots feed S4.5 too.
func scenario_perf_report() -> void:
	var P := NetHarness.new(self)
	if await P.perf_start(PERF_AVATARS):
		var r: Dictionary = await P.perf_run(PERF_TICKS)
		var mobs: int = P.S.server.mobs.count()
		print("INFO: S4.4 server tick (whole physics frame) p50 %.3f ms, p95 %.3f ms, max %.3f ms over %d ticks (%d avatars, %d mobs)" % [
			NetHarness.percentile(r.whole, 0.5), NetHarness.percentile(r.whole, 0.95), NetHarness.percentile(r.whole, 1.0),
			r.whole.size(), P.S.server.peers.size(), mobs])
		print("INFO: S4.4 net server logic only (events, step, snapshots) p50 %.3f ms, p95 %.3f ms" % [
			NetHarness.percentile(r.ms, 0.5), NetHarness.percentile(r.ms, 0.95)])
		print("INFO: S4.4 mean %.1f mob and body entries per snapshot (%d snapshots)" % [r.relevant, (r.bytes as PackedInt32Array).size()])
		_sizes.append_array(r.bytes)
		check(r.ticks == PERF_TICKS and P.S.server.peers.size() == PERF_AVATARS and mobs > 0 and mobs == P.mob_spawns.size()
			and not (r.bytes as PackedInt32Array).is_empty(),
			"S4.4: %d ticks ran with %d avatars (no network) and the full %d-mob roster" % [r.ticks, P.S.server.peers.size(), mobs])
	P.cleanup()
	H.failures += P.failures
	H.checks += P.checks


## S4.5: the largest and p95 snapshot over the networked scenarios and the S4.4 run, against the R4 budget.
func report_snapshot_budget() -> void:
	var biggest := 0
	for size: int in _sizes:
		biggest = maxi(biggest, size)
	print("INFO: S4.5 snapshot bytes max %d, p95 %d (budget %d)" % [biggest, int(NetHarness.percentile(_sizes, 0.95)), SNAPSHOT_BUDGET])
	check(not _sizes.is_empty() and biggest <= SNAPSHOT_BUDGET,
		"S4.5: every snapshot (%d measured) is within the %d-byte R4 budget (max %d)" % [_sizes.size(), SNAPSHOT_BUDGET, biggest])
