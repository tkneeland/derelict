extends SceneTree
## Headless raid tests. Run: godot --headless --path . -s tests/test_raid.gd
## Drives Raid by calling _physics_process with deltas. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame # let the root enter the tree before building nodes
	test_extract_after_8s()
	test_leaving_zone_resets_progress()
	test_damage_resets_progress()
	test_zero_damage_keeps_progress()
	test_timer_zero_is_mia()
	await test_raid_duration_follows_the_boss()
	test_died_signal_is_kia()
	test_same_frame_death_and_timeout_is_kia()
	test_lethal_hit_after_raid_tick_in_expiry_frame_is_kia()
	test_conditional_extract_locked_until_switch()
	test_raid_before_level_still_builds_zones()
	await test_zone_progress_setter_redraws()
	print("raid tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


## Builds Level/Player/Raid under a fresh root. raid_first puts Raid before Level.
func make_world(raid_first := false) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	if raid_first:
		root_node.add_child(raid)
	root_node.add_child(level)
	root_node.add_child(player)
	if not raid_first:
		root_node.add_child(raid)
	root.add_child(root_node)
	return {"root": root_node, "level": level, "player": player, "raid": raid}


func teardown(w: Dictionary) -> void:
	paused = false
	w.root.queue_free()


func zone_named(raid: Raid, zone_name: String) -> ExtractZone:
	for z in raid.zones:
		if z.zone_name == zone_name:
			return z
	return null


func enter(zone: ExtractZone, player: Player) -> void:
	zone.body_entered.emit(player)


func tick(raid: Raid, seconds: float, step := 0.5) -> void:
	var left := seconds
	while left > 0.0 and not raid.is_over():
		var d := minf(step, left)
		raid._physics_process(d)
		left -= d


func test_extract_after_8s() -> void:
	var w := make_world()
	var zone := zone_named(w.raid, "GROUND EAST")
	enter(zone, w.player)
	tick(w.raid, 7.5)
	check(w.raid.outcome == Raid.Outcome.NONE, "not extracted at 7.5s")
	tick(w.raid, 0.5)
	check(w.raid.outcome == Raid.Outcome.EXTRACTED, "extracted after 8s in zone")
	check(w.raid.extracted_at == "GROUND EAST", "extraction records the zone name")
	teardown(w)


func test_leaving_zone_resets_progress() -> void:
	var w := make_world()
	var zone := zone_named(w.raid, "GROUND EAST")
	enter(zone, w.player)
	tick(w.raid, 4.0)
	zone.body_exited.emit(w.player)
	tick(w.raid, 0.5)
	check(w.raid.extract_progress == 0.0, "leaving the zone resets progress")
	teardown(w)


func test_damage_resets_progress() -> void:
	var w := make_world()
	enter(zone_named(w.raid, "GROUND EAST"), w.player)
	tick(w.raid, 4.0)
	check(w.raid.extract_progress >= 4.0, "progress accrues in zone")
	w.player.take_damage(5.0)
	check(w.raid.extract_progress == 0.0, "damage > 0 resets extract progress")
	teardown(w)


func test_zero_damage_keeps_progress() -> void:
	var w := make_world()
	enter(zone_named(w.raid, "GROUND EAST"), w.player)
	tick(w.raid, 4.0)
	w.player.take_damage(0.0)
	w.player.take_damage(-3.0)
	check(w.raid.extract_progress >= 4.0, "damage <= 0 does not reset extract progress")
	check(w.player.hp == w.player.max_hp, "damage <= 0 does not change hp")
	teardown(w)


func test_timer_zero_is_mia() -> void:
	var w := make_world()
	w.raid.time_left = 1.0
	tick(w.raid, 2.0)
	check(w.raid.outcome == Raid.Outcome.MIA, "timer reaching 0 is MIA")
	teardown(w)


func test_raid_duration_follows_the_boss() -> void:
	check(Raid.NORMAL_DURATION == 1200.0 and Raid.BOSS_DURATION == 1800.0, "the caps are 20 and 30 minutes")
	var plain := make_world() # the fixed layout has no lair
	check(not plain.level.has_lair(), "the fixed level has no boss lair")
	check(plain.raid.raid_duration == 1200.0 and plain.raid.time_left == 1200.0, "a raid with no boss starts with 1200 s")
	teardown(plain)
	var root_node := Node2D.new()
	var level := Level.new() # assembled: always has the captain's lair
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
	check(level.has_lair(), "the assembled level has the captain's lair")
	check(raid.raid_duration == 1800.0 and raid.time_left == 1800.0, "a raid on a boss derelict starts with 1800 s")
	check(raid.events != null and RaidEvents.trigger_time(5, RaidEvents.Kind.SUPPLY, raid.raid_duration) == 900.0,
		"events scale from the boss duration")
	root_node.queue_free()
	await process_frame


func test_died_signal_is_kia() -> void:
	var w := make_world()
	var fired := [0]
	w.player.died.connect(func() -> void: fired[0] += 1)
	w.player.take_damage(w.player.max_hp + 50.0)
	w.player.take_damage(10.0)
	check(fired[0] == 1, "died emits once on the first hp <= 0")
	check(w.raid.outcome == Raid.Outcome.KIA, "died signal ends raid as KIA")
	teardown(w)


func test_same_frame_death_and_timeout_is_kia() -> void:
	var w := make_world()
	w.raid.time_left = 0.2
	w.player.take_damage(w.player.max_hp)
	tick(w.raid, 1.0)
	check(w.raid.outcome == Raid.Outcome.KIA, "death in the frame the timer expires is KIA")
	teardown(w)


func test_lethal_hit_after_raid_tick_in_expiry_frame_is_kia() -> void:
	var w := make_world()
	w.raid.time_left = 0.2
	w.raid._physics_process(0.5) # raid ticks first and the timer hits 0
	w.player.take_damage(w.player.max_hp) # lethal hit later in the same physics frame
	tick(w.raid, 1.0)
	check(w.raid.outcome == Raid.Outcome.KIA, "lethal hit after the raid's expiry tick is still KIA")
	teardown(w)


func test_conditional_extract_locked_until_switch() -> void:
	var w := make_world()
	var lift := zone_named(w.raid, "SERVICE LIFT")
	enter(lift, w.player)
	tick(w.raid, 9.0)
	check(w.raid.outcome == Raid.Outcome.NONE, "conditional lift does not extract while locked")
	check(not lift.is_open, "conditional lift starts closed")
	w.raid.power_switch.body_entered.emit(w.player)
	check(w.raid.power_switch.try_flip(), "player next to switch can flip it")
	check(lift.is_open, "flipping the switch opens the lift")
	tick(w.raid, 8.0)
	check(w.raid.outcome == Raid.Outcome.EXTRACTED, "lift extracts once powered")
	check(w.raid.extracted_at == "SERVICE LIFT", "extraction via the lift")
	teardown(w)


func test_raid_before_level_still_builds_zones() -> void:
	var w := make_world(true)
	check(w.raid.zones.size() == 4, "raid ordered before level still gets all 4 zones")
	check(w.raid.power_switch != null, "raid ordered before level still gets the switch")
	teardown(w)


func test_zone_progress_setter_redraws() -> void:
	var zone := ExtractZone.new()
	zone.setup("TEST", Rect2(0, 0, 32, 32), true) # closed: no pulse redraws
	root.add_child(zone)
	var draws := [0]
	zone.draw.connect(func() -> void: draws[0] += 1)
	await process_frame
	await process_frame
	draws[0] = 0
	await process_frame
	await process_frame
	check(draws[0] == 0, "closed zone with unchanged progress does not redraw")
	zone.progress = 0.5
	await process_frame
	check(draws[0] >= 1, "changing progress redraws the zone")
	draws[0] = 0
	zone.progress = 0.5
	await process_frame
	check(draws[0] == 0, "setting the same progress does not redraw")
	zone.queue_free()
