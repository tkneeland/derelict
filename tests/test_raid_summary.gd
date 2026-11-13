extends SceneTree
## Raid summary tests (#139). Run: godot --headless --path . -s tests/test_raid_summary.gd
## Seams: Raid.stats (RaidStats) for the numbers, RaidSummary for Continue. Saves to its own temp profile.

const TMP := "user://test_raid_summary_tmp.json"
const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const CAPTAIN_SCENE := preload("res://scenes/captain.tscn")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP
	_cleanup()
	await process_frame
	test_outcome_mirror()
	test_mob_labels()
	test_kill_counting_by_type()
	test_extract_values()
	test_level_up_line()
	test_death_by_scavenger_projectile()
	await test_projectile_carries_shooter()
	await test_death_by_crawler_lunge()
	test_death_by_captain_and_grenade_and_debug()
	test_kia_lost_value()
	test_mia()
	test_damage_taken()
	test_quit_mid_raid()
	await test_continue_button_reaches_stash()
	await test_continue_keys()
	_cleanup()
	print("raid summary tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _cleanup() -> void:
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


func stack(id: StringName, n := 1) -> ItemStack:
	return ItemStack.new(ItemRegistry.get_def(id), n)


func make_world() -> Dictionary:
	Profile.current = Profile.new() # fresh, saves to TMP
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.inventory = Inventory.new()
	player.armor = ArmorSet.new()
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	root_node.add_child(level)
	root_node.add_child(player)
	root_node.add_child(raid)
	root.add_child(root_node)
	return {"root": root_node, "level": level, "player": player, "raid": raid}


func teardown(w: Dictionary) -> void:
	paused = false
	w.root.queue_free()


func spawn(w: Dictionary, scene: PackedScene) -> Mob:
	var m: Mob = scene.instantiate()
	w.root.add_child(m)
	m.global_position = Vector2(400, 100)
	return m


func kill(w: Dictionary, scene: PackedScene) -> void:
	spawn(w, scene).take_damage(1000.0)


func extract(w: Dictionary) -> void:
	var zone: ExtractZone = null
	for z in w.raid.zones:
		if z.zone_name == "GROUND EAST":
			zone = z
	zone.body_entered.emit(w.player)
	for i in 20:
		w.raid._physics_process(0.5)


func test_outcome_mirror() -> void:
	check(RaidStats.EXTRACTED == Raid.Outcome.EXTRACTED and RaidStats.MIA == Raid.Outcome.MIA and RaidStats.KIA == Raid.Outcome.KIA and RaidStats.NONE == Raid.Outcome.NONE, "RaidStats mirrors Raid.Outcome")


func test_mob_labels() -> void:
	var w := make_world()
	check(RaidStats.mob_label(spawn(w, MOB_SCENE)) == "Gunner", "a plain mob is a Gunner")
	check(RaidStats.mob_label(spawn(w, CRAWLER_SCENE)) == "Crawler", "a crawler is a Crawler")
	check(RaidStats.mob_label(spawn(w, SCAV_SCENE)) == "Scavenger", "a scavenger is a Scavenger")
	check(RaidStats.mob_label(spawn(w, CAPTAIN_SCENE)) == "Captain (boss)", "the captain is the boss")
	var g := Grenade.new()
	check(RaidStats.mob_label(g) == "Grenade", "a grenade is a Grenade")
	g.free()
	check(RaidStats.mob_label(null) == "Unknown", "no source is Unknown")
	var n := Node.new()
	check(RaidStats.mob_label(n) == "Unknown", "any other node is Unknown")
	n.free()
	teardown(w)


func test_kill_counting_by_type() -> void:
	var w := make_world()
	kill(w, MOB_SCENE)
	kill(w, CRAWLER_SCENE)
	kill(w, SCAV_SCENE)
	kill(w, MOB_SCENE)
	var s: RaidStats = w.raid.stats
	check(s.kills_by_type == {"Gunner": 2, "Crawler": 1, "Scavenger": 1}, "kills are counted per type (got %s)" % str(s.kills_by_type))
	check(s.total_kills() == 4, "the total is 4")
	teardown(w)


func test_extract_values() -> void:
	var w := make_world()
	var inv: Inventory = w.player.inventory
	inv.auto_place(stack(&"pistol"))
	inv.auto_place(stack(&"ammo", 24))
	var expect := 0
	for it in inv.items():
		expect += Profile.sell_price(it)
	kill(w, CRAWLER_SCENE)
	extract(w)
	var s: RaidStats = w.raid.stats
	check(s.outcome == Raid.Outcome.EXTRACTED, "outcome is EXTRACTED")
	check(s.title() == "EXTRACTED", "title is EXTRACTED")
	check(s.elapsed >= 8.0, "raid time covers the 8 s extract (got %f)" % s.elapsed)
	check(s.item_value == expect and expect > 0, "items brought out total the trader value (got %d, want %d)" % [s.item_value, expect])
	check(s.item_lines.size() == 2, "one line per item stack")
	check(s.xp_gained == w.raid.xp_earned and s.xp_gained > 0, "xp gained is recorded (got %d)" % s.xp_gained)
	check(s.killer == "", "an extract has no killer")
	var text := "\n".join(s.lines())
	check(text.contains("Crawler") and text.contains("%d cr" % expect) and text.contains("+%d XP" % s.xp_gained), "the text shows kills, value and XP")
	teardown(w)


func test_level_up_line() -> void:
	var w := make_world()
	Profile.current.xp = 80
	extract(w)
	var s: RaidStats = w.raid.stats
	check(s.levels_gained == 1 and s.level_after == 2, "level-up recorded")
	check("\n".join(s.lines()).contains("Level up! → Lvl 2"), "the text shows the level up")
	teardown(w)
	var w2 := make_world()
	extract(w2)
	check(not "\n".join(w2.raid.stats.lines()).contains("Level up"), "no level-up line without one")
	teardown(w2)


func test_death_by_scavenger_projectile() -> void:
	var w := make_world()
	var scav := spawn(w, SCAV_SCENE)
	w.player.take_damage(1000.0, Vector2.RIGHT, Vector2.ZERO, scav) # what a projectile passes: its shooter
	var s: RaidStats = w.raid.stats
	check(w.raid.outcome == Raid.Outcome.KIA and s.killer == "Scavenger", "killed by a Scavenger (got '%s')" % s.killer)
	check(s.title() == "KILLED IN ACTION" and s.cause_line() == "Killed by: Scavenger", "KIA title and cause")
	teardown(w)


func test_projectile_carries_shooter() -> void:
	var w := make_world()
	var scav := spawn(w, SCAV_SCENE)
	w.player.global_position = Vector2(300, 100)
	var b := Projectile.new()
	b.hit_mask = Layers.PLAYER
	b.shooter = scav
	b.setup(Vector2(250, 90), Vector2(260, 90), Vector2.RIGHT * 600.0, 1000.0, [])
	w.root.add_child(b)
	b.global_position = Vector2(260, 90)
	for i in 6:
		await physics_frame
	check(w.raid.outcome == Raid.Outcome.KIA and w.raid.stats.killer == "Scavenger", "a real Projectile reports its shooter (got '%s')" % w.raid.stats.killer)
	teardown(w)


func test_death_by_crawler_lunge() -> void:
	var w := make_world()
	w.player.global_position = w.level.player_spawn
	var c := spawn(w, CRAWLER_SCENE) as Crawler
	c.global_position = w.level.player_spawn + Vector2(24, 0)
	c.target = w.player
	c.lunge_damage = 1000.0
	for i in 300:
		if w.raid.is_over():
			break
		await physics_frame
	check(w.raid.outcome == Raid.Outcome.KIA and w.raid.stats.killer == "Crawler", "a crawler lunge kills as Crawler (got '%s')" % w.raid.stats.killer)
	teardown(w)


func test_death_by_captain_and_grenade_and_debug() -> void:
	var w := make_world()
	w.player.take_damage(1000.0, Vector2.ZERO, Vector2.ZERO, spawn(w, CAPTAIN_SCENE))
	check(w.raid.stats.killer == "Captain (boss)", "the boss is credited")
	teardown(w)
	var w2 := make_world()
	var g := Grenade.new()
	w2.root.add_child(g)
	w2.player.take_damage(1000.0, Vector2.ZERO, Vector2.ZERO, g)
	check(w2.raid.stats.killer == "Grenade", "a grenade is credited")
	teardown(w2)
	var w3 := make_world()
	w3.player.take_damage(1000.0)
	check(w3.raid.stats.killer == "Unknown", "no source reads Unknown")
	teardown(w3)


func test_kia_lost_value() -> void:
	var w := make_world()
	w.player.inventory.auto_place(stack(&"rifle"))
	var armor := stack(&"ammo", 10)
	w.player.inventory.auto_place(armor)
	var expect := 0
	for it in w.player.inventory.items():
		expect += Profile.sell_price(it)
	for d: ItemDef in ItemRegistry.all():
		if d.armor_slot != &"" and w.player.armor.pieces().is_empty():
			w.player.armor.wear(ItemStack.new(d))
	var worn: Array[ItemStack] = w.player.armor.pieces()
	check(worn.size() == 1, "an armor piece is worn")
	w.player.take_damage(1000.0) # the armor soaks some of it and wears, so it is valued as it ended up
	for p in worn:
		expect += Profile.sell_price(p)
	var s: RaidStats = w.raid.stats
	check(s.item_value == expect and expect > 0, "lost value is bag plus worn armor, read before the body strips it (got %d, want %d)" % [s.item_value, expect])
	check("\n".join(s.lines()).contains("lost"), "the text says items were lost")
	teardown(w)


func test_mia() -> void:
	var w := make_world()
	w.raid.time_left = 0.0
	w.raid._physics_process(0.1)
	var s: RaidStats = w.raid.stats
	check(s.outcome == Raid.Outcome.MIA and s.title() == "MISSING IN ACTION", "MIA title")
	check(s.cause_line() == "Cause: the raid timer", "MIA cause is the raid timer (got '%s')" % s.cause_line())
	teardown(w)


func test_damage_taken() -> void:
	var w := make_world()
	w.player.take_damage(10.0)
	w.player.take_damage(5.0)
	check(is_equal_approx(w.raid.stats.damage_taken, 15.0), "damage taken sums hits (got %f)" % w.raid.stats.damage_taken)
	teardown(w)


func test_quit_mid_raid() -> void:
	var p := Profile.new()
	p.loadout.auto_place(stack(&"pistol"))
	p.loadout.auto_place(stack(&"ammo", 24))
	var expect := 0
	for it in p.loadout.items():
		expect += Profile.sell_price(it)
	p.mark_raid_started()
	check(p.resolve_abandoned_raid(), "an abandoned raid resolves")
	check(p.loadout.items().is_empty(), "the loadout is wiped")
	var s := RaidStats.for_abandoned(p.abandoned_loss)
	check( s.title() == "KILLED IN ACTION", "shown as KIA")
	check(s.item_value == expect and expect > 0, "the lost value was read before the wipe (got %d)" % s.item_value)
	check(s.cause_line() == "You quit mid-raid (counts as death, #40)", "cause reads as a quit")
	var text := "\n".join(s.lines())
	check(text.contains("Raid time: unknown") and text.contains("Kills: unknown"), "time and kills are unknown")
	var p2 := Profile.new()
	check(not p2.resolve_abandoned_raid() and p2.abandoned_loss.is_empty(), "no raid in progress gives no summary")


func test_continue_button_reaches_stash() -> void:
	var s := RaidStats.new()
	var ui := RaidSummary.new()
	root.add_child(ui)
	ui.setup(s)
	var got := [0]
	ui.continued.connect(func() -> void: got[0] += 1)
	check(ui.process_mode == Node.PROCESS_MODE_ALWAYS, "the summary works while paused")
	ui.continue_button.pressed.emit()
	check(got[0] == 1, "the Continue button continues")
	ui.queue_free()
	# Through the Raid: Continue changes to the stash screen.
	var w := make_world()
	extract(w)
	check(paused, "the tree is paused on the summary")
	w.raid.summary.continue_button.pressed.emit()
	for i in 3:
		await process_frame
	check(current_scene != null and current_scene.scene_file_path == "res://scenes/stash_screen.tscn", "Continue reaches the stash screen")
	check(not paused, "and unpauses")
	current_scene.queue_free()
	current_scene = null
	teardown(w)


func key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return e


func test_continue_keys() -> void:
	for code: Key in [KEY_ENTER, KEY_SPACE, KEY_ESCAPE]:
		var ui := RaidSummary.new()
		root.add_child(ui)
		ui.setup(RaidStats.new())
		var got := [0]
		ui.continued.connect(func() -> void: got[0] += 1)
		ui._unhandled_input(key(code))
		check(got[0] == 1, "key %s continues" % OS.get_keycode_string(code))
		ui._unhandled_input(key(code))
		check(got[0] == 1, "continues only once")
		ui.queue_free()
	var ui2 := RaidSummary.new()
	root.add_child(ui2)
	ui2.setup(RaidStats.new())
	var other := [0]
	ui2.continued.connect(func() -> void: other[0] += 1)
	ui2._unhandled_input(key(KEY_A))
	check(other[0] == 0, "other keys do nothing")
	ui2.queue_free()
	# The R (restart) action still continues through the Raid.
	var w := make_world()
	extract(w)
	var r := InputEventKey.new()
	r.keycode = KEY_R
	r.physical_keycode = KEY_R
	r.pressed = true
	w.raid._unhandled_input(r)
	for i in 3:
		await process_frame
	check(current_scene != null and current_scene.scene_file_path == "res://scenes/stash_screen.tscn", "R still reaches the stash")
	current_scene.queue_free()
	current_scene = null
	teardown(w)
