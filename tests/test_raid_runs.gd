extends SceneTree
## Headless per-avatar raid run tests (#260). Run: godot --headless --path . -s tests/test_raid_runs.gd
## One shared Raid (clock, zones, power switch, events, smuggler) holds one RaidRun per avatar; each run decides its own
## extract, outcome, kills and XP, and its RaidStats is the result value. Drives the Raid with _physics_process deltas.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const TMP := "user://test_raid_runs_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame # let the root enter the tree before building nodes
	Profile.save_path = TMP
	test_two_runs_extract_independently()
	test_damage_resets_only_its_own_runs_progress()
	test_timeout_makes_every_unfinished_run_mia()
	test_freed_avatar_and_late_damage()
	test_another_runs_death_does_not_end_mine()
	test_my_death_does_not_end_another_run()
	test_each_run_counts_only_its_own_kills()
	test_unattributed_kill_with_several_runs_credits_no_run()
	test_single_run_raid_reads_its_result_from_the_run()
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	print("raid run tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


## Level, the local Player "A" (the Raid's own run) and a second avatar "B" with its own run.
func make_world() -> Dictionary:
	Profile.current = Profile.new() # fresh, saves to TMP
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var a: Player = PLAYER_SCENE.instantiate()
	a.name = "Player"
	a.inventory = Inventory.new()
	var b: Player = PLAYER_SCENE.instantiate()
	b.name = "PlayerB"
	b.inventory = Inventory.new()
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	root_node.add_child(level)
	root_node.add_child(a)
	root_node.add_child(b)
	root_node.add_child(raid)
	root.add_child(root_node)
	var run_b := raid.add_run(b)
	return {"root": root_node, "level": level, "a": a, "b": b, "raid": raid, "run_a": raid.run, "run_b": run_b}


func teardown(w: Dictionary) -> void:
	paused = false
	w.root.queue_free()


func zone_named(raid: Raid, zone_name: String) -> ExtractZone:
	for z in raid.zones:
		if z.zone_name == zone_name:
			return z
	return null


## Ticks the raid until every run has ended or `seconds` pass (the local run ending does not stop the clock).
func tick(raid: Raid, seconds: float, step := 0.5) -> void:
	var left := seconds
	while left > 0.0 and not raid.is_finished():
		var d := minf(step, left)
		raid._physics_process(d)
		left -= d


func body_count(level: Level) -> int:
	return level.get_children().filter(func(n: Node) -> bool:
		return n is LootContainer and (n as LootContainer).kind == LootContainer.Kind.PLAYER_BODY).size()


func test_two_runs_extract_independently() -> void:
	var w := make_world()
	var zone := zone_named(w.raid, "GROUND EAST")
	var b_item := ItemStack.new(ItemRegistry.get_def(&"rifle"), 1) # worth 700
	w.b.inventory.auto_place(b_item)
	zone.body_entered.emit(w.a)
	tick(w.raid, 4.0)
	zone.body_entered.emit(w.b)
	tick(w.raid, 4.0)
	var ra: RaidRun = w.run_a
	var rb: RaidRun = w.run_b
	check(ra.stats.outcome == Raid.Outcome.EXTRACTED and ra.stats.exit_name == "GROUND EAST", "A extracts after its own 8 s in the zone")
	check(not rb.is_over() and is_equal_approx(rb.extract_progress, 4.0), "B, 4 s in the same zone, is still extracting (progress %.1f)" % rb.extract_progress)
	check(not w.raid.is_finished(), "the raid goes on while B is still in it")
	tick(w.raid, 4.0)
	check(rb.stats.outcome == Raid.Outcome.EXTRACTED and rb.stats.exit_name == "GROUND EAST", "B extracts after its own 8 s")
	check(rb.stats.inventory == w.b.inventory and rb.stats.inventory.items().has(b_item), "B's result carries B's inventory with its item")
	check(ra.stats.inventory == w.a.inventory and ra.stats.inventory.items().is_empty(), "A's result carries A's own (empty) inventory")
	check(rb.stats.xp_gained == 120, "B's XP is its own extract XP: 50 + 10%% of 700 (got %d)" % rb.stats.xp_gained)
	check(ra.stats.xp_gained == 50, "A's XP is its own: 50 for an empty bag (got %d)" % ra.stats.xp_gained)
	check(w.raid.is_finished(), "the raid is finished once every run has ended")
	teardown(w)


func test_damage_resets_only_its_own_runs_progress() -> void:
	var w := make_world()
	var zone := zone_named(w.raid, "GROUND EAST")
	zone.body_entered.emit(w.a)
	zone.body_entered.emit(w.b)
	tick(w.raid, 4.0)
	w.b.take_damage(5.0)
	check(w.run_b.extract_progress == 0.0, "damage to B resets B's extract progress")
	check(is_equal_approx(w.run_a.extract_progress, 4.0), "A's progress is untouched by B's damage")
	check(is_equal_approx(w.run_b.stats.damage_taken, 5.0) and w.run_a.stats.damage_taken == 0.0, "the damage is B's alone")
	teardown(w)


func test_timeout_makes_every_unfinished_run_mia() -> void:
	var w := make_world()
	var c: Player = PLAYER_SCENE.instantiate()
	c.name = "PlayerC"
	c.inventory = Inventory.new()
	w.root.add_child(c)
	var run_c: RaidRun = w.raid.add_run(c)
	w.raid.time_left = 10.0
	zone_named(w.raid, "GROUND EAST").body_entered.emit(c)
	tick(w.raid, 8.5)
	check(run_c.stats.outcome == Raid.Outcome.EXTRACTED, "C extracts before the clock runs out")
	tick(w.raid, 3.0)
	check(w.run_a.stats.outcome == Raid.Outcome.MIA, "A, still in the raid at 0, is MIA")
	check(w.run_b.stats.outcome == Raid.Outcome.MIA, "B, still in the raid at 0, is MIA")
	check(run_c.stats.outcome == Raid.Outcome.EXTRACTED, "C's extract stands after the timeout")
	check(w.raid.is_finished(), "the timeout finishes the raid")
	teardown(w)


## Review fixes: an avatar freed mid-raid (a server peer gone) neither crashes the timeout nor blocks the other runs, and
## damage after a run ended leaves its frozen result alone.
func test_freed_avatar_and_late_damage() -> void:
	var w := make_world()
	var zone := zone_named(w.raid, "GROUND EAST")
	zone.body_entered.emit(w.a)
	tick(w.raid, 8.5)
	check(w.run_a.stats.outcome == Raid.Outcome.EXTRACTED, "A extracts")
	w.a.take_damage(5.0)
	check(w.run_a.stats.damage_taken == 0.0, "damage to A after its run ended is not added to its frozen result")
	w.b.free()
	w.raid.time_left = 1.0
	tick(w.raid, 2.0)
	check(w.run_b.stats.outcome == Raid.Outcome.MIA and w.run_b.stats.inventory == null, "B, freed mid-raid, ends MIA at the timeout")
	check(w.raid.is_finished(), "the raid finishes with a freed avatar's run in it")
	teardown(w)


func test_another_runs_death_does_not_end_mine() -> void:
	var w := make_world()
	var bodies_before := body_count(w.level)
	w.b.take_damage(w.b.max_hp)
	check(w.run_b.stats.outcome == Raid.Outcome.KIA, "B's death is B's KIA")
	check(body_count(w.level) == bodies_before + 1, "B's body drops in the level")
	check(not w.run_a.is_over() and not w.raid.is_over() and w.raid.summary == null, "A is still in the raid: no summary, not over")
	zone_named(w.raid, "GROUND EAST").body_entered.emit(w.a)
	tick(w.raid, 8.0)
	check(w.run_a.stats.outcome == Raid.Outcome.EXTRACTED, "A still extracts after B died")
	check(w.run_b.stats.outcome == Raid.Outcome.KIA, "B stays KIA")
	teardown(w)


func test_my_death_does_not_end_another_run() -> void:
	var w := make_world()
	w.a.take_damage(w.a.max_hp)
	check(w.run_a.stats.outcome == Raid.Outcome.KIA and w.raid.outcome == Raid.Outcome.KIA, "A (the local run) is KIA")
	check(not w.run_b.is_over() and not w.raid.is_finished(), "B is still in the raid")
	zone_named(w.raid, "GROUND EAST").body_entered.emit(w.b)
	tick(w.raid, 8.0)
	check(w.run_b.stats.outcome == Raid.Outcome.EXTRACTED, "B extracts after A died")
	teardown(w)


func test_each_run_counts_only_its_own_kills() -> void:
	var w := make_world()
	var m1: Mob = MOB_SCENE.instantiate()
	var m2: Mob = MOB_SCENE.instantiate()
	var m3: Mob = MOB_SCENE.instantiate()
	w.raid.register_kill(25, m1, w.b)
	w.raid.register_kill(25, m2, w.b)
	w.raid.register_kill(25, m3, w.a)
	check(w.run_b.stats.total_kills() == 2 and w.run_b.kill_xp == 50, "B's stats count B's 2 kills (50 XP)")
	check(w.run_a.stats.total_kills() == 1 and w.run_a.kill_xp == 25, "A's stats count A's 1 kill (25 XP)")
	check(w.run_b.stats.kills_text() == "2 (Gunner x2)", "B's summary names its own kills (got '%s')" % w.run_b.stats.kills_text())
	w.b.take_damage(w.b.max_hp)
	var m4: Mob = MOB_SCENE.instantiate()
	w.raid.register_kill(25, m4, w.b)
	check(w.run_b.stats.total_kills() == 2, "a run that has ended counts no more kills")
	for m in [m1, m2, m3, m4]:
		m.free()
	teardown(w)


func test_unattributed_kill_with_several_runs_credits_no_run() -> void:
	var w := make_world()
	var m: Mob = MOB_SCENE.instantiate()
	w.raid.register_kill(25, m)
	check(w.run_a.stats.total_kills() == 0 and w.run_b.stats.total_kills() == 0, "a kill naming no avatar is nobody's when several runs share the raid")
	m.free()
	teardown(w)


## Single player: the Raid's one run is Main's run, and the Raid reads through to its RaidStats.
func test_single_run_raid_reads_its_result_from_the_run() -> void:
	Profile.current = Profile.new()
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var p: Player = PLAYER_SCENE.instantiate()
	p.name = "Player"
	p.inventory = Inventory.new()
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	root_node.add_child(level)
	root_node.add_child(p)
	root_node.add_child(raid)
	root.add_child(root_node)
	var m: Mob = MOB_SCENE.instantiate()
	raid.register_kill(25, m)
	check(raid.runs.size() == 1 and raid.run.stats.total_kills() == 1, "with one run, a kill naming no avatar is that run's")
	var ended_with: Array = []
	raid.ended.connect(func(o: Raid.Outcome) -> void: ended_with.append(o))
	zone_named(raid, "GROUND EAST").body_entered.emit(p)
	tick(raid, 8.0)
	check(raid.stats == raid.run.stats and raid.outcome == raid.run.stats.outcome, "the Raid's stats and outcome are its run's")
	check(ended_with == [Raid.Outcome.EXTRACTED], "ended fires once with the run's outcome")
	check(raid.summary != null, "the local run's end shows the summary")
	check(raid.run.stats.xp_gained == 25 + 50, "the run's result carries the XP (kill 25 + extract 50, got %d)" % raid.run.stats.xp_gained)
	m.free()
	paused = false
	root_node.queue_free()
