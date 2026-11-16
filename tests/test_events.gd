extends SceneTree
## Headless raid event tests (#107). Run: godot --headless --path . -s tests/test_events.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const K := RaidEvents.Kind

var _failures := 0
var _checks := 0
var _announced := PackedStringArray()


func _initialize() -> void:
	await process_frame
	test_roll_rate_and_spread()
	test_roll_is_deterministic()
	test_trigger_times()
	test_breach_always_leaves_an_open_extract()
	test_blackout()
	test_power_switch_restores_early()
	test_surge()
	test_breach_in_a_raid()
	test_supply_drop()
	test_forced_event_and_debug_key()
	test_result_line()
	test_ambience_drops_in_blackout()
	print("events tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func make_world() -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	root_node.add_child(level)
	root_node.add_child(player)
	root_node.add_child(raid)
	root.add_child(root_node)
	player.global_position = level.player_spawn
	var lights: Array = []
	for i in 3:
		var l := PointLight2D.new()
		root_node.add_child(l)
		lights.append(l)
	raid.events.lights = lights
	return {"root": root_node, "level": level, "player": player, "raid": raid, "events": raid.events, "lights": lights}


func teardown(w: Dictionary) -> void:
	paused = false
	w.root.queue_free()


func tick(raid: Raid, seconds: float, step := 0.5) -> void:
	var left := seconds
	while left > 0.0 and not raid.is_over():
		var d := minf(step, left)
		raid._physics_process(d)
		left -= d


func lights_on(w: Dictionary) -> bool:
	for l in w.lights:
		if not l.visible:
			return false
	return true


func test_roll_rate_and_spread() -> void:
	var n := 4000
	var hits := 0
	var seen := {}
	for s in n:
		var k := RaidEvents.roll(s * 7919 + 13)
		if k != K.NONE:
			hits += 1
			seen[k] = seen.get(k, 0) + 1
	var rate := float(hits) / n
	check(rate > 0.36 and rate < 0.44, "about 40%% of raids roll an event (got %.3f)" % rate)
	check(seen.size() == 4, "all four events come up (got %s)" % [seen])
	var even := true
	for k in seen:
		even = even and seen[k] > hits / 4 * 0.8
	check(even, "the four events are about evenly likely")


func test_roll_is_deterministic() -> void:
	check(RaidEvents.roll(12345) == RaidEvents.roll(12345), "the same seed rolls the same event")
	check(RaidEvents.trigger_time(99, K.BLACKOUT, 1200.0) == RaidEvents.trigger_time(99, K.BLACKOUT, 1200.0), "trigger times are seeded")


func test_trigger_times() -> void:
	var ok := true
	for s in 200:
		var t := RaidEvents.trigger_time(s, K.BLACKOUT, 1200.0)
		ok = ok and t >= 180.0 and t <= 480.0
	check(ok, "blackout lands 3-8 min in")
	check(RaidEvents.trigger_time(5, K.SUPPLY, 1200.0) == 600.0, "the supply drop comes halfway")
	check(RaidEvents.trigger_time(5, K.BREACH, 1200.0) == 0.0, "a breach is in effect from the start")


func test_breach_always_leaves_an_open_extract() -> void:
	var shapes := [[false, false, false, true], [false, true], [false, false], [false], [true, false, false]]
	var ok := true
	for flags in shapes:
		for s in 300:
			var i := RaidEvents.breach_index(s, flags)
			var rest := 0
			for j in flags.size():
				if j != i and not flags[j]:
					rest += 1
			ok = ok and rest >= 1
	check(ok, "a breach always leaves at least one non-conditional extract open")
	check(RaidEvents.breach_index(1, [false]) == -1, "a lone extract is never breached")


func test_blackout() -> void:
	var w := make_world()
	var ev: RaidEvents = w.events
	ev.force(K.BLACKOUT)
	tick(w.raid, 1.0)
	check(not lights_on(w) and ev.blackout_left > 50.0, "blackout kills every emergency light")
	check(ev.announcement.begins_with("BLACKOUT"), "the blackout is announced when it triggers")
	tick(w.raid, 30.0)
	check(not lights_on(w), "lights stay out mid-blackout")
	tick(w.raid, 31.0)
	check(lights_on(w) and ev.blackout_left == 0.0, "lights return after 60 s")
	teardown(w)


func test_power_switch_restores_early() -> void:
	var w := make_world()
	w.events.force(K.BLACKOUT)
	tick(w.raid, 5.0)
	check(not lights_on(w), "lights out before the switch")
	w.raid.power_switch.body_entered.emit(w.player)
	w.raid.power_switch.try_flip()
	check(lights_on(w), "the power switch restores the lights early")
	teardown(w)


func test_surge() -> void:
	var w := make_world()
	var got := []
	w.events.surge_spawned.connect(func(p: Array) -> void: got.append_array(p))
	w.events.force(K.SURGE)
	tick(w.raid, 1.0)
	check(got.is_empty(), "the warning comes before the crawlers")
	tick(w.raid, 4.0)
	check(got.size() == 3, "a surge spawns 3 crawlers (got %d)" % got.size())
	var ok := true
	for p in got:
		var d: float = p.distance_to(w.player.global_position)
		ok = ok and d >= RaidEvents.SURGE_MIN_DIST and d <= RaidEvents.SURGE_MAX_DIST
	check(ok, "surge crawlers spawn near the player")
	var hidden := true
	for p in got:
		hidden = hidden and RaidEvents.sight_blocked(w.level, w.player.global_position, p)
	check(hidden, "surge crawlers spawn out of the player's sight")
	teardown(w)


func test_breach_in_a_raid() -> void:
	var w := make_world()
	w.events.force(K.BREACH)
	tick(w.raid, 1.0)
	var breached: Array = w.raid.zones.filter(func(z: ExtractZone) -> bool: return z.breached)
	var open_plain: Array = w.raid.zones.filter(func(z: ExtractZone) -> bool: return z.is_open and not z.conditional)
	check(breached.size() == 1 and not breached[0].is_open, "exactly one extract is breached and closed")
	check(open_plain.size() >= 1, "an open extract remains")
	w.raid.power_switch.body_entered.emit(w.player)
	w.raid.power_switch.try_flip()
	check(not breached[0].is_open, "the power switch cannot reopen a breached extract")
	teardown(w)


func test_supply_drop() -> void:
	var w := make_world()
	var before := get_nodes_in_group(LootContainer.GROUP).size()
	w.events.force(K.SUPPLY)
	tick(w.raid, 1.0)
	var ev: RaidEvents = w.events
	check(ev.supply_crate != null and get_nodes_in_group(LootContainer.GROUP).size() == before + 1, "a supply crate appears")
	check(ev.supply_crate.global_position.distance_to(w.player.global_position) >= RaidEvents.SUPPLY_MIN_DIST, "the crate is far from the player")
	check(ev.supply_crate.inventory.items().size() >= 3, "the crate holds a vault-tier haul")
	check(ev.beacon != null and ev.beacon.global_position.distance_to(ev.supply_crate.global_position) < 20.0, "a beacon light marks the crate")
	teardown(w)


func test_forced_event_and_debug_key() -> void:
	var w := make_world()
	var ev: RaidEvents = w.events
	var seen := PackedStringArray()
	ev.announced.connect(func(t: String) -> void: seen.append(t))
	ev.force(K.SUPPLY)
	check(ev.kind == K.SUPPLY and seen.size() == 1 and seen[0] == "EVENT: Supply drop", "forcing an event announces it")
	var press := InputEventAction.new()
	press.action = "debug_event"
	press.pressed = true
	ev.force(K.NONE)
	var dbg: Node = root.get_node("/root/Debug")
	var gate_before: bool = dbg.enabled
	dbg.enabled = true # off by default since #119
	w.raid._unhandled_input(press)
	check(ev.kind == K.BLACKOUT, "the debug key forces the next event")
	w.raid._unhandled_input(press)
	check(ev.kind == K.SURGE, "the debug key cycles on")
	dbg.enabled = gate_before
	teardown(w)


func test_result_line() -> void:
	var w := make_world()
	w.events.force(K.BREACH)
	check(w.events.result_text() == "Event: Hull breach", "result text names the event")
	w.events.force(K.NONE)
	check(w.events.result_text() == "", "no event, no result line")
	w.events.force(K.BLACKOUT)
	w.raid.time_left = 0.0
	tick(w.raid, 1.0)
	var text := ""
	check(w.raid.summary != null, "the raid ended on the summary")
	var stack: Array[Node] = []
	if w.raid.summary != null:
		stack.append(w.raid.summary)
	while not stack.is_empty(): # the raid summary (#139) puts each line in its own Label
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is Label:
			text += (n as Label).text + "\n"
	check(text.contains("Event: Blackout"), "the raid summary shows 'Event: Blackout'")
	teardown(w)


func test_ambience_drops_in_blackout() -> void:
	var a := Ambience.new()
	var base := a.drone_db()
	a.blackout = true
	check(a.drone_db() < base - 6.0, "the drone drops in a blackout")
	a.free()
