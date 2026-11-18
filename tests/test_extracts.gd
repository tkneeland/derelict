extends SceneTree
## Extract kinds (#98): paid smuggler, shared one-shot, hidden. Run: godot --headless --path . -s tests/test_extracts.gd
## Layout checks run on seeded RoomLayout/Level maps; rules run through Raid, ExtractZone and the Profile.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TMP := "user://test_extracts_profile.json"
const SEEDS := 20
const KINDS := ["open", "conditional", "smuggler", "oneshot"]

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	Profile.save_path = TMP
	test_every_map_mixes_kinds()
	test_levels_carry_kind_and_hidden()
	test_smuggler_closed_until_paid()
	test_too_poor_shows_price_and_balance()
	test_pay_once_then_extract()
	test_oneshot_seals_after_use()
	test_smuggler_instant_ignores_damage()
	test_regular_extract_still_timed_and_interrupted()
	await test_hidden_until_seen()
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(TMP)
	print("extracts tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func kinds_of(l: RoomLayout, kind: String) -> Array:
	return l.extracts.filter(func(e: Dictionary) -> bool: return e.kind == kind)


func test_every_map_mixes_kinds() -> void:
	var ok_smuggler := true
	var ok_visible := true
	var ok_kinds := true
	var oneshots := 0
	var hidden_open := 0
	var open_total := 0
	for seed in SEEDS:
		var l := RoomLayout.assemble(2000 + seed, RoomLibrary.all())
		var sm := kinds_of(l, "smuggler")
		ok_smuggler = ok_smuggler and sm.size() == 1 and sm[0].hidden == true
		var visible_open := l.extracts.filter(func(e: Dictionary) -> bool: return e.kind == "open" and not e.hidden)
		ok_visible = ok_visible and visible_open.size() >= 1
		for e in l.extracts:
			ok_kinds = ok_kinds and e.kind in KINDS and e.conditional == (e.kind == "conditional")
			if e.kind == "open":
				open_total += 1
				hidden_open += 1 if e.hidden else 0
		ok_kinds = ok_kinds and kinds_of(l, "conditional").size() == 1
		oneshots += kinds_of(l, "oneshot").size()
	check(ok_smuggler, "%d seeds: every map has exactly one smuggler extract and it is hidden" % SEEDS)
	check(ok_visible, "every map keeps a visible always-open extract")
	check(ok_kinds, "every extract has a known kind and one conditional per map")
	check(oneshots >= 3 and oneshots < SEEDS, "one-shot extracts mix in on some seeds (%d of %d maps)" % [oneshots, SEEDS])
	check(hidden_open >= 1 and hidden_open < open_total, "some always-open extracts are hidden, not all (%d of %d)" % [hidden_open, open_total])


func test_levels_carry_kind_and_hidden() -> void:
	var lv := Level.new()
	lv.layout_seed = 2003
	root.add_child(lv)
	var plan := RoomLayout.assemble(2003, RoomLibrary.all())
	var same := lv.extracts.size() == plan.extracts.size()
	for i in lv.extracts.size():
		same = same and lv.extracts[i].kind == plan.extracts[i].kind and lv.extracts[i].hidden == plan.extracts[i].hidden
	check(same, "Level.extracts mirror the layout's kind and hidden flags")
	lv.free()
	var fixed := Level.fixed()
	root.add_child(fixed)
	var fixed_ok := true
	for e in fixed.extracts:
		fixed_ok = fixed_ok and e.kind == ("conditional" if e.conditional else "open") and e.hidden == false
	check(fixed_ok, "the fixed layout's extracts are open or conditional, all visible")
	fixed.free()


## Assembled level + player + raid, optionally with fog. Credits are set on a throwaway profile.
func make_world(seed: int, credits: int, fog := false) -> Dictionary:
	Profile.current = Profile.new()
	Profile.current.credits = credits
	var root_node := Node2D.new()
	var level := Level.new()
	level.layout_seed = seed
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	root_node.add_child(level)
	root_node.add_child(player)
	var f: FogOfWar = null
	if fog:
		f = FogOfWar.new()
		f.setup(level, player, null)
		root_node.add_child(f)
		raid.fog = f
	root_node.add_child(raid)
	root.add_child(root_node)
	return {"root": root_node, "level": level, "player": player, "raid": raid, "fog": f}


func teardown(w: Dictionary) -> void:
	paused = false
	var r: Node = w.root
	r.get_parent().remove_child(r)
	r.free()


func zone_of_kind(raid: Raid, kind: String) -> ExtractZone:
	for z in raid.zones:
		if z.kind == kind:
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


func test_smuggler_closed_until_paid() -> void:
	var w := make_world(2001, 1000)
	var z := zone_of_kind(w.raid, "smuggler")
	check(z != null and not z.is_open, "the smuggler zone starts closed")
	enter(z, w.player)
	tick(w.raid, 9.0)
	check(w.raid.outcome == Raid.Outcome.NONE and w.raid.extract_progress == 0.0, "standing in an unpaid smuggler zone never extracts")
	check(Profile.current.credits == 1000, "nothing is charged for standing there")
	teardown(w)


func test_too_poor_shows_price_and_balance() -> void:
	var w := make_world(2001, 120)
	var z := zone_of_kind(w.raid, "smuggler")
	enter(z, w.player)
	check(not w.raid.try_interact(), "interacting with too few credits pays nothing")
	check(Profile.current.credits == 120 and not z.is_open, "credits unchanged and the zone stays closed")
	check(z.label() == "SMUGGLER — 250 cr (you have 120)", "the too-poor label is the price and the balance (got '%s')" % z.label())
	teardown(w)


func test_pay_once_then_extract() -> void:
	var w := make_world(2001, 600)
	var z := zone_of_kind(w.raid, "smuggler")
	check(not w.raid.try_interact(), "interacting away from the smuggler zone does nothing")
	enter(z, w.player)
	check(w.raid.try_interact(), "interacting in the zone with enough credits pays")
	check(Profile.current.credits == 350 and z.is_open, "250 credits are deducted from the profile and the zone opens")
	check(Profile.load_profile().credits == 350, "the payment is saved at once (quitting does not refund it)")
	check(not w.raid.try_interact() and Profile.current.credits == 350, "the fee is charged once per raid")
	tick(w.raid, 0.1, 0.1)
	check(w.raid.outcome == Raid.Outcome.EXTRACTED and w.raid.extracted_kind == "smuggler", "a paid smuggler extracts at once (one 0.1 s tick, #310)")
	check(Profile.current.credits == 350, "extracting charges nothing more")
	check(w.raid.stats.exit_line().contains("smuggler") and w.raid.stats.exit_line().contains(z.zone_name), "the summary says how you left (got '%s')" % w.raid.stats.exit_line())
	teardown(w)


func test_oneshot_seals_after_use() -> void:
	var seed := -1
	for s in 40:
		if not kinds_of(RoomLayout.assemble(2000 + s, RoomLibrary.all()), "oneshot").is_empty():
			seed = 2000 + s
			break
	check(seed >= 0, "a seed with a one-shot extract exists")
	var w := make_world(seed, 0)
	var z := zone_of_kind(w.raid, "oneshot")
	check(z.is_open and not z.sealed and z.label().contains("ONE-SHOT"), "a one-shot zone is open and labelled one-shot (got '%s')" % z.label())
	enter(z, w.player)
	tick(w.raid, 8.0)
	check(w.raid.outcome == Raid.Outcome.EXTRACTED and w.raid.extracted_kind == "oneshot", "the one-shot extracts once")
	check(z.sealed and not z.is_open and z.label() == "SEALED", "afterwards it is sealed, closed and says SEALED (got '%s')" % z.label())
	teardown(w)


func test_hidden_until_seen() -> void:
	var w := make_world(2001, 0, true)
	var z := zone_of_kind(w.raid, "smuggler")
	await physics_frame
	await process_frame
	await physics_frame
	w.raid._physics_process(0.0)
	check(z.concealed and not z.revealed and not z.visible, "a hidden zone is not revealed or drawn before it is seen")
	check(not w.raid.revealed_extracts().has(z.zone_name), "the extract list leaves it out")
	w.player.global_position = Vector2(z.position.x + z.size.x / 2.0, z.position.y + z.size.y)
	await physics_frame
	await process_frame
	await physics_frame
	w.raid._physics_process(0.0)
	check(z.revealed and z.visible, "line of sight to its tiles reveals it")
	check(w.raid.revealed_extracts().has(z.zone_name), "and the extract list shows it")
	w.player.global_position = w.level.player_spawn
	await physics_frame
	await process_frame
	await physics_frame
	w.raid._physics_process(0.0)
	check(z.revealed, "a revealed extract stays revealed")
	teardown(w)


func test_smuggler_instant_ignores_damage() -> void:
	var w := make_world(2001, 600)
	var z := zone_of_kind(w.raid, "smuggler")
	enter(z, w.player)
	w.raid.try_interact()
	w.player.damaged.emit(5.0) # damage in the same moment does not stop an instant exit
	tick(w.raid, 0.05, 0.05)
	check(w.raid.outcome == Raid.Outcome.EXTRACTED and w.raid.extracted_kind == "smuggler", "damage does not stop the instant smuggler exit")
	teardown(w)


func test_regular_extract_still_timed_and_interrupted() -> void:
	var w := make_world(2001, 0)
	var z := zone_of_kind(w.raid, "open")
	enter(z, w.player)
	tick(w.raid, 7.5)
	check(w.raid.outcome == Raid.Outcome.NONE and w.raid.extract_progress > 7.0, "a regular extract is not instant: 7.5 s in, still going")
	w.player.damaged.emit(5.0)
	check(w.raid.extract_progress == 0.0, "damage still resets a regular extract")
	tick(w.raid, 7.5)
	check(w.raid.outcome == Raid.Outcome.NONE, "the timer restarted after damage")
	tick(w.raid, 0.5)
	check(w.raid.outcome == Raid.Outcome.EXTRACTED and w.raid.extracted_kind == "open", "a regular extract completes after the full 8 s")
	teardown(w)
