extends SceneTree
## Server raid events (#327, #36 follow-up to #268 and #267): the hull breach and the supply drop act on the server.
## Run: godot --headless --path . -s tests/test_net_events.gd
## In process on tests/net_harness.gd (server S, clients A and B over real ENet on 127.0.0.1), one server per scenario,
## no mobs (the harness's mobless server still runs the raid's seeded event). Real seeds, not forcing: the seed rolls the
## event (RaidEvents.roll), so the server takes exactly the path a real raid takes.
##   AC1: on a breach seed the zone RaidEvents.breach_index picks is breached from the start; an avatar standing in it
##     for longer than the extract time is not extracted, an avatar in an open zone is
##   AC2: the client builds the same level, derives the same index and shows that zone BREACHED (seeds BREACH_SEEDS); a
##     seed with no event (4242) has no breach on either side
##   AC3: on a supply seed there is no supply crate before the trigger time; after it exactly one more crate exists, a
##     vault crate at a crate spawn far from the origin; an avatar in reach takes an item by intent; a take out of reach
##     and a take of an unknown id are rejected and counted
##   AC4: a client with no sight of the supply crate gets no entry and no contents for it (N7a)

const NetHarness := preload("res://tests/net_harness.gd")
const WATCHDOG_SEC := 900.0
## Seeds whose event rolls (RaidEvents.roll): hull breach (index into the zones: 2, 1, 2) and supply drop.
const BREACH_SEEDS := [4, 9, 12]
const SUPPLY_SEED := 10
const NO_EVENT_SEED := 4242
const RAID_SEC := 120.0
const SUPPLY_RAID_SEC := 50.0

var H: NetHarness
var S: NetRaid
var A: NetRaid
var B: NetRaid
var a_id := 0
var b_id := 0
var _checks := 0
var _failures := 0


func _initialize() -> void:
	await process_frame
	var dog := create_timer(WATCHDOG_SEC, true, false, true)
	dog.timeout.connect(func() -> void:
		print("FAIL: watchdog (%.0f s)" % WATCHDOG_SEC)
		if H != null:
			H.cleanup()
		quit(1))
	await scenario_breach(BREACH_SEEDS[0], true)
	for s: int in BREACH_SEEDS.slice(1):
		await scenario_breach(s, false)
	await scenario_no_event()
	await scenario_supply()
	print("net events tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


## A fresh harness and server on `seed_value` (the raid lasts `duration`), with its clients joined.
func _start(seed_value: int, duration: float, capture := false) -> bool:
	H = NetHarness.new(self)
	H.raid_duration = duration
	var ok: bool = await H.start(seed_value, capture)
	S = H.S
	A = H.A
	B = H.B
	a_id = H.a_id
	b_id = H.b_id
	return ok


func _end() -> void:
	H.cleanup()
	_checks += H.checks
	_failures += H.failures


func check(ok: bool, what: String) -> void:
	H.check(ok, what)


func _peer(id: int) -> NetServer.Peer:
	return S.server.peers[id]


func _place(id: int, at: Vector2) -> void:
	var av := H.avatar(id)
	av.global_position = at
	av.velocity = Vector2.ZERO
	await H.ticks(12)


func _feet_in(z: ExtractZone) -> Vector2:
	return z.global_position + Vector2(z.size.x / 2.0, z.size.y - 1.0)


func _rejections(id: int) -> int:
	var n := 0
	for k in _peer(id).raid_rejected:
		n += int(_peer(id).raid_rejected[k])
	return n


# --- AC1, AC2 --------------------------------------------------------------------------------------------------------

func scenario_breach(seed_value: int, extract: bool) -> void:
	print("-- hull breach, seed %d" % seed_value)
	if not await _start(seed_value, RAID_SEC):
		_end()
		return
	var zones: Array[ExtractZone] = S.rules.zones
	check(RaidEvents.roll(seed_value) == RaidEvents.Kind.BREACH and S.events != null and S.events.kind == RaidEvents.Kind.BREACH,
		"the seed rolls a hull breach and the mobless server runs the event")
	var idx := zones.find(S.events.breached_zone)
	check(idx >= 0 and zones[idx].breached and not zones[idx].is_open,
		"AC1: the server's breached zone (%d) is breached and shut at the start (raid clock %.2f s)" % [idx, RAID_SEC - S.rules.time_left])
	var open_breached := 0
	for z in zones:
		open_breached += 1 if z.breached else 0
	check(open_breached == 1, "AC1: exactly one zone is breached")
	# AC2: the client's zone at that index, derived from the seed alone
	var cz: Array[ExtractZone] = A.client_zones
	check(cz.size() == zones.size() and idx >= 0 and cz[idx].breached and cz[idx].label().contains("BREACHED")
		and cz[idx].zone_name == zones[idx].zone_name, "AC2: A's client zone %d reports BREACHED and is the server's zone (%s)" % [idx, zones[idx].zone_name])
	var client_idx := -1
	for i in cz.size():
		if cz[i].breached:
			client_idx = i
	var other_idx := -1
	for i in B.client_zones.size():
		if B.client_zones[i].breached:
			other_idx = i
	check(client_idx == idx and other_idx == idx, "AC2: the client's breached index (%d) equals the server's (%d), on both clients" % [client_idx, idx])
	if extract and idx >= 0:
		var open_i := -1
		for i in zones.size():
			if zones[i].kind == "open" and not zones[i].breached:
				open_i = i
				break
		check(open_i >= 0, "fixture: an open, unbreached zone exists")
		if open_i >= 0:
			var pa := _peer(a_id)
			var pb := _peer(b_id)
			await _place(a_id, _feet_in(zones[idx]))
			await _place(b_id, _feet_in(zones[open_i]))
			await H.wait(func() -> bool: return zones[idx].has_player(pa.avatar) and zones[open_i].has_player(pb.avatar),
				"A in the breached zone, B in the open one")
			await H.wait(func() -> bool: return pb.run.is_over(), "B's extract", 30.0)
			await H.ticks(int(S.rules.extract_time * float(Engine.physics_ticks_per_second)) + 30)
			check(pb.run.outcome == Raid.Outcome.EXTRACTED, "AC1: B, in another open zone, extracted")
			check(not pa.run.is_over() and pa.run.extract_progress == 0.0 and zones[idx].has_player(pa.avatar),
				"AC1: A stood in the breached zone for more than the %.0f s extract time and was not extracted" % S.rules.extract_time)
	_end()


func scenario_no_event() -> void:
	print("-- no event, seed %d" % NO_EVENT_SEED)
	if not await _start(NO_EVENT_SEED, RAID_SEC):
		_end()
		return
	var breached := 0
	for z in S.rules.zones:
		breached += 1 if z.breached else 0
	for z in A.client_zones:
		breached += 1 if z.breached else 0
	check(S.events.kind == RaidEvents.Kind.NONE and breached == 0 and A.client_zones.size() == S.rules.zones.size(),
		"AC2: a seed with no event breaches no zone, on the server or the client")
	_end()


# --- AC3, AC4 --------------------------------------------------------------------------------------------------------

func _crates() -> Array:
	var out := []
	for c in S.level.get_children():
		if c is LootContainer and (c as LootContainer).kind == LootContainer.Kind.CRATE:
			out.append(c)
	return out


func scenario_supply() -> void:
	print("-- supply drop, seed %d" % SUPPLY_SEED)
	if not await _start(SUPPLY_SEED, SUPPLY_RAID_SEC, true):
		_end()
		return
	check(S.events != null and S.events.kind == RaidEvents.Kind.SUPPLY and is_equal_approx(S.events.trigger_at, SUPPLY_RAID_SEC * 0.5),
		"the seed rolls a supply drop at half the raid (%.0f s)" % S.events.trigger_at)
	var before := _crates()
	var origin := S.surge_origin()
	check(S.events.supply_crate == null and before.size() == S.level.crate_spawns.size() + S.level.vault_crate_spawns.size(),
		"AC3: no supply crate before the trigger time (%d crates, the level's own)" % before.size())
	# B waits at the crate spawn farthest from where the supply crate will land, so it never sees the drop (AC4).
	await H.wait(func() -> bool: return S.events.supply_crate != null, "the supply drop", SUPPLY_RAID_SEC)
	var crate := S.events.supply_crate
	if crate == null:
		_end()
		return
	var t0 := S.server.tick
	var after := _crates()
	var fresh := after.filter(func(c: LootContainer) -> bool: return not before.has(c))
	check(after.size() == before.size() + 1 and fresh.size() == 1 and fresh[0] == crate and crate.is_inside_tree(),
		"AC3: exactly one more crate exists after the trigger time (%d -> %d)" % [before.size(), after.size()])
	var far_exists := S.level.crate_spawns.any(func(c: Vector2) -> bool: return c.distance_to(origin) >= RaidEvents.SUPPLY_MIN_DIST)
	check(S.level.crate_spawns.has(crate.global_position)
		and (not far_exists or crate.global_position.distance_to(origin) >= RaidEvents.SUPPLY_MIN_DIST),
		"AC3: the crate stands at a crate spawn %.0f px from the origin (%s)" % [crate.global_position.distance_to(origin), crate.global_position])
	var expect := Inventory.new()
	LootTable.fill_vault(expect, LootTable.seed_for(S.level.loot_seed, 400))
	check(crate.kind == LootContainer.Kind.CRATE and not crate.inventory.items().is_empty()
		and _stack_defs(crate.inventory) == _stack_defs(expect), "AC3: the crate holds the vault table's contents for its seed")
	# B far from the crate
	var spot := Vector2.INF
	for c: Vector2 in S.level.crate_spawns:
		if spot == Vector2.INF or c.distance_to(crate.global_position) > spot.distance_to(crate.global_position):
			spot = c
	await _place(b_id, spot)
	var t_far := S.server.tick
	check(not S.server.container_relevant(b_id, crate), "fixture: B, %.0f px away, cannot see the supply crate" % spot.distance_to(crate.global_position))
	# AC3: forged takes first (A stands away from the crate)
	var pa := _peer(a_id)
	await _place(a_id, spot + Vector2(24, 0))
	var rej0 := _rejections(a_id)
	var reach0 := int(pa.raid_rejected.get(RaidIntents.REACH, 0))
	S._on_peer_packet(a_id, NetIntent.encode_raid({"action": RaidIntents.OPEN, "container": crate.uid}))
	await H.ticks(4)
	check(int(pa.raid_rejected.get(RaidIntents.REACH, 0)) == reach0 + 1 and pa.looting.current == null,
		"AC3: an OPEN of the supply crate out of reach is rejected and counted")
	var unk0 := int(pa.raid_rejected.get(RaidIntents.UNKNOWN, 0))
	S._on_peer_packet(a_id, NetIntent.encode_raid({"action": RaidIntents.OPEN, "container": crate.uid + 987654}))
	await H.ticks(4)
	check(int(pa.raid_rejected.get(RaidIntents.UNKNOWN, 0)) == unk0 + 1 and _rejections(a_id) == rej0 + 2,
		"AC3: an OPEN of a wrong container id is rejected and counted")
	# AC3: in reach, a real take by intent
	await _place(a_id, crate.global_position)
	await H.wait(func() -> bool: return A.client.containers.has(crate.uid), "the supply crate's entity to reach A")
	A.send_raid_intent({"action": RaidIntents.OPEN, "container": crate.uid})
	await H.wait(func() -> bool: return A.client.contents_id == crate.uid, "A's supply crate contents")
	var s: ItemStack = null
	for st in crate.inventory.items():
		if H.avatar(a_id).inventory.count_of(st.def.id) == 0:
			s = st
			break
	if s == null:
		check(false, "fixture: the supply crate holds a stack A can take")
	else:
		var u := s.uid
		A.send_raid_intent({"action": RaidIntents.TRANSFER, "item": u, "from": RaidIntents.GRID_CONTAINER})
		await H.wait(func() -> bool: return H.avatar(a_id).inventory.with_uid(u).size() == 1, "the stack in A's server bag")
		check(H.avatar(a_id).inventory.with_uid(u).size() == 1 and crate.inventory.with_uid(u).is_empty(),
			"AC3: A, in reach, took the %s from the supply crate by intent" % s.def.id)
	check(_rejections(a_id) == rej0 + 2, "AC3: the legitimate open and take were not rejected")
	# AC4
	var t1 := S.server.tick
	check(not S.server.container_relevant(b_id, crate) and not B.client.containers.has(crate.uid) and B.client.contents_id != crate.uid,
		"AC4: truth: B never saw the supply crate (no entry, no open contents)")
	var truth := NetHarness.container_truth(crate)
	var b_out := _peer(b_id).outbox
	var b_rec := NetHarness.received_record(B.client)
	var out_leaks := NetHarness.leaks(b_out, crate.uid, truth, t_far, t1, NetEvent.NS_CONTAINER)
	var rec_leaks := NetHarness.leaks(b_rec, crate.uid, truth, t_far, t1, NetEvent.NS_CONTAINER)
	check(t1 > t_far and out_leaks.is_empty(), "AC4: no entry for the supply crate in B's outbox (%s)" % out_leaks)
	check(rec_leaks.is_empty(), "AC4: no entry for the supply crate in B's received record (%s)" % rec_leaks)
	var crate_stacks := []
	for st in expect.items():
		crate_stacks.append(st.uid)
	for st in crate.inventory.items():
		crate_stacks.append(st.uid)
	if s != null:
		crate_stacks.append(s.uid)
	for p: Array in [[b_out, "outbox"], [b_rec, "received record"]]:
		var seen := NetHarness.loot_uids(p[0], t0, t1)
		var hit := false
		for u in crate_stacks:
			hit = hit or seen.has(u)
		check(not hit, "AC4: no stack of the supply crate in B's %s" % p[1])
	var a_out := pa.outbox.filter(func(e: Array) -> bool: return e[1] == &"contents" and int(e[0]) >= t0)
	check(not a_out.is_empty(), "sanity: A's outbox holds the contents it was sent (%d)" % a_out.size())
	_end()


## The multiset of item defs a container holds, as a sorted string (uids and cells differ between two fills).
func _stack_defs(inv: Inventory) -> String:
	var out := []
	for st in inv.items():
		out.append("%s:%d" % [st.def.id, st.count])
	out.sort()
	return ",".join(out)
