extends SceneTree
## The server owns the flashlight battery (#326, #36 follow-up to #264; design.md "Networking", N3a, N7a).
## Run: godot --headless --path . -s tests/test_net_battery.gd
## In process on tests/net_harness.gd (server S and clients A and B over real ENet on 127.0.0.1), seed 4242, mobs off:
##   units: protocol 14, the BATTERY intent (no fields), the combat own-state's battery charge and swap progress
##   AC1: the light on for N server ticks drains the server charge by exactly what an offline FlashlightBattery drains
##   AC4: a BATTERY intent with an extra field is malformed and changes nothing
##   AC3: BATTERY above the low threshold is STATE, with no spare NOT_USABLE (even in a debug build): both counted, nothing changes
##   AC2: at 0 the server light is off, the other client's puppet shows it off, and a V press is refused until a swap
##   AC3: the BATTERY intent with a spare restores the charge and consumes one spare
##   AC5: the client's local battery (and the HUD gauge over it) shows the server's charge and swap progress
##   save: the charge a raider leaves with is in its server profile once its result is applied

const NetHarness := preload("res://tests/net_harness.gd")
const SEED := NetHarness.SEED
const DT := NetHarness.DT
const DRAIN_TICKS := 120

var H: NetHarness
var S: NetRaid
var A: NetRaid
var B: NetRaid
var a_id := 0
var b_id := 0


func _initialize() -> void:
	H = NetHarness.new(self)
	H.arm_watchdog(120.0)
	await process_frame
	test_units()
	if await H.start(SEED, false, false):
		S = H.S
		A = H.A
		B = H.B
		a_id = H.a_id
		b_id = H.b_id
		await H.settle()
		await scenario_drain()
		await scenario_forged_and_refused()
		await scenario_empty_and_swap()
		await scenario_save_on_leave()
	H.cleanup()
	print("net battery tests: %d checks, %d failed" % [H.checks, H.failures])
	quit(1 if H.failures > 0 else 0)


func check(ok: bool, what: String) -> bool:
	H.check(ok, what)
	return ok


func test_units() -> void:
	print("-- units")
	check(NetRaid.PROTOCOL_VERSION >= 14, "protocol 14 or later (own state: battery charge and swap progress; %d)" % NetRaid.PROTOCOL_VERSION)
	check(Player.COMBAT_STATE_FIELDS == 8, "the combat own-state has 8 fields")
	check(RaidIntents.FIELDS.has(RaidIntents.BATTERY) and (RaidIntents.FIELDS[RaidIntents.BATTERY] as Dictionary).is_empty(),
		"BATTERY is a raid intent with no fields")
	var p := (preload("res://scenes/player.tscn").instantiate() as Player)
	p.battery.charge = 0.25
	var c := p.combat_state()
	check(c.size() == 8 and is_equal_approx(float(c[6]), 0.25) and float(c[7]) == 0.0, "own state [6] is the charge, [7] the swap progress (0 idle)")
	p.free()


# --- helpers -----------------------------------------------------------------------------------------------------------

func _peer(id: int) -> NetServer.Peer:
	return S.server.peers[id]


func _spares(inv: Inventory) -> int:
	var n := 0
	for s in inv.items():
		if s.def.id == FlashlightBattery.ITEM:
			n += s.count
	return n


func _rejected(id: int, why: StringName) -> int:
	return int(_peer(id).raid_rejected.get(why, 0))


## Send `intent` to the server's packet handler as peer `id` (the forged-traffic style of the S2.3 and S5.3 checks) and
## expect it rejected for `why`, counted, with the charge and the bag unchanged.
func _forge(id: int, intent: Dictionary, why: StringName, what: String) -> void:
	var av := H.avatar(id)
	var n0 := _rejected(id, why)
	var charge0 := av.battery.charge
	var spares0 := _spares(av.inventory)
	S._on_peer_packet(id, NetIntent.encode_raid(intent))
	await H.ticks(3)
	check(_rejected(id, why) == n0 + 1 and av.battery.charge == charge0 and _spares(av.inventory) == spares0 and not av.battery.swapping,
		"forged: %s is rejected (%s), counted, and changes nothing" % [what, why])


func _press_flashlight(r: NetRaid) -> void:
	r.client.input_override.buttons |= NetInput.FLASHLIGHT_PRESSED
	await H.ticks(1)
	r.client.input_override.buttons &= ~NetInput.FLASHLIGHT_PRESSED
	await H.ticks(6)


# --- scenarios ---------------------------------------------------------------------------------------------------------

func scenario_drain() -> void:
	print("-- AC1 drain")
	var av := H.avatar(a_id)
	check(av.battery.fitted and not av.battery.debug_free and av.flashlight_on, "the server avatar's battery is fitted (dark raid), without the debug spare, light on")
	var tick0: int = S.server.tick
	var charge0 := av.battery.charge
	await H.ticks(DRAIN_TICKS)
	var n: int = S.server.tick - tick0
	var spent := charge0 - av.battery.charge
	var offline := FlashlightBattery.new()
	offline.fitted = true
	offline.charge = charge0
	for i in n:
		offline.tick(DT, true, null)
	check(n >= DRAIN_TICKS - 2 and spent > 0.0, "the server drained over %d ticks (%.6f)" % [n, spent])
	check(absf(av.battery.charge - offline.charge) < 1e-6, "the server charge equals an offline FlashlightBattery run for the same ticks (%.7f vs %.7f)" % [av.battery.charge, offline.charge])
	check(absf(spent - n * DT / LightTuning.BATTERY_LIFE_SEC) < 1e-6, "and falls by N * dt / BATTERY_LIFE_SEC")


func scenario_forged_and_refused() -> void:
	print("-- forged and refused swaps (debug build: %s)" % str(DebugGate.on()))
	var av := H.avatar(a_id)
	av.flashlight_on = false # the charge holds still while these are checked
	av.battery.charge = 0.9
	av.inventory.auto_place(ItemStack.new(ItemRegistry.get_def(&"battery"), 2))
	await H.ticks(2)
	await _forge(a_id, {"action": RaidIntents.BATTERY}, RaidIntents.STATE, "a BATTERY above the low threshold (with a spare)")
	await _forge(a_id, {"action": RaidIntents.BATTERY, "charge": 1.0}, RaidIntents.MALFORMED, "a BATTERY with an extra \"charge\" field")
	await _forge(a_id, {"action": RaidIntents.BATTERY, "charge": 1.0, "swapping": true}, RaidIntents.MALFORMED, "a BATTERY with two extra fields")
	for s in av.inventory.items():
		if s.def.id == FlashlightBattery.ITEM:
			av.inventory.remove(s)
	av.battery.charge = 0.002
	await H.ticks(2)
	await _forge(a_id, {"action": RaidIntents.BATTERY}, RaidIntents.NOT_USABLE, "a BATTERY with no spare in the bag")
	var dbg: Node = root.get_node("/root/Debug")
	var was: bool = dbg.enabled
	dbg.enabled = true # a debug build offline gives a free spare; a server avatar must not get it
	await _forge(a_id, {"action": RaidIntents.BATTERY}, RaidIntents.NOT_USABLE, "a BATTERY with no spare in the bag, debug on (DebugGate.on() = %s)" % str(DebugGate.on()))
	dbg.enabled = was


func scenario_empty_and_swap() -> void:
	print("-- AC2 empty light, AC3 swap, AC5 HUD")
	var av := H.avatar(a_id)
	check(av.battery.charge == 0.002 and not av.flashlight_on, "setup: a nearly empty battery, light off")
	await _press_flashlight(A) # a little charge: the press turns it on
	check(av.flashlight_on, "a press with a little charge turns the light on")
	await H.wait(func() -> bool: return av.battery.is_empty() and not av.flashlight_on, "the battery to run dry and the server light to go off")
	check(av.battery.is_empty() and not av.flashlight_on, "at 0 charge the server's light is off")
	var b_sees: Player = B.client.puppets.get(a_id)
	await H.wait(func() -> bool: return b_sees != null and not b_sees.flashlight_on, "B's puppet of A to show the light off")
	check(b_sees != null and not b_sees.flashlight_on, "the next snapshot's puppet entry for A has flashlight false")
	await _press_flashlight(A)
	check(not av.flashlight_on and av.battery.is_empty(), "a flashlight press on an empty battery is refused")
	# HUD: the net HUD has the gauge and it reads the local avatar's battery (the server's value)
	A.build_hud()
	var gauge: BatteryGauge = null
	for c in A.hud.get_children():
		if c is BatteryGauge:
			gauge = c
	check(gauge != null and gauge.player == A.client.local, "the net HUD has a battery gauge over the local avatar")
	await H.wait(func() -> bool: return A.client.own_combat.size() == 8 and float(A.client.own_combat[6]) == 0.0, "an own state with the empty charge")
	check(A.client.local.battery.charge == av.battery.charge and BatteryGauge.fill(A.client.local) == 0.0, "AC5: the client's local charge (and the gauge) equals the server's after a snapshot")
	# swap from a spare
	av.inventory.auto_place(ItemStack.new(ItemRegistry.get_def(&"battery"), 2))
	await H.ticks(3)
	var applied0 := _peer(a_id).raid_applied
	A.send_raid_intent({"action": RaidIntents.BATTERY})
	await H.wait(func() -> bool: return av.battery.swapping, "the server to start the swap")
	check(_peer(a_id).raid_applied == applied0 + 1, "the BATTERY intent was applied")
	await H.ticks(int(LightTuning.BATTERY_SWAP_TIME * 60.0 * 0.5))
	await H.wait(func() -> bool: return A.client.local.battery.swapping and A.client.local.battery.swap_progress > 0.0, "the client to show the swap")
	var lp := A.client.local.battery.swap_progress
	check(lp > 0.0 and lp <= 1.0 and absf(lp - av.battery.swap_progress) < 0.2 and BatteryGauge.fill(A.client.local) == lp,
		"AC5: mid-swap the client's swap progress (%.2f) follows the server's (%.2f) and the gauge shows it" % [lp, av.battery.swap_progress])
	await H.wait(func() -> bool: return not av.battery.swapping, "the swap to finish", 10.0)
	check(av.battery.charge == 1.0 and _spares(av.inventory) == 1, "after BATTERY_SWAP_TIME the charge is 1.0 and one spare is used")
	await H.wait(func() -> bool: return A.client.local.battery.charge == 1.0 and not A.client.local.battery.swapping, "the client to show the full charge")
	check(A.client.local.battery.charge == av.battery.charge, "AC5: the client's charge is the server's after the swap")
	await _press_flashlight(A)
	check(av.flashlight_on, "with charge back, the light turns on again")


func scenario_save_on_leave() -> void:
	print("-- save on leave")
	var pb := _peer(b_id)
	await H.ticks(90)
	var charge: float = pb.avatar.battery.charge
	check(charge < 1.0, "B's server charge drained (%.5f)" % charge)
	check(S.resolve_raid(b_id, &"extract"), "the server applies B's extract")
	check(pb.profile.battery_charge == charge, "the drained charge is in B's server profile (%.5f)" % pb.profile.battery_charge)
