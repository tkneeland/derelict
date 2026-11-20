extends SceneTree
## Headless planet card slice tests (#414). Run: godot --headless --path . -s tests/test_planet_card.gd
## Saves to a temp path, never the real user://profile.json. Exits 1 on any failed check.

const TMP := "user://test_planet_card_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP
	_cleanup()
	test_extract_increments_the_docked_derelict()
	test_no_dock_id_changes_nothing()
	test_death_and_mia_do_not_count()
	test_round_trip()
	test_old_save_has_no_field()
	test_map_entries_and_card_line()
	_cleanup()
	print("planet card tests: %d checks, %d failed" % [_checks, _failures])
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


func test_extract_increments_the_docked_derelict() -> void:
	_cleanup()
	var p := Profile.new()
	check(p.extract_count(&"derelict_a") == 0, "a new profile has 0 extracts")
	p.apply_extract(null, &"derelict_a")
	p.apply_extract(null, &"derelict_a")
	p.apply_extract(null, &"derelict_b")
	check(p.extract_count(&"derelict_a") == 2, "two extracts at derelict_a count 2")
	check(p.extract_count(&"derelict_b") == 1, "derelict_b counts separately")


func test_no_dock_id_changes_nothing() -> void:
	_cleanup()
	var p := Profile.new()
	p.apply_extract() # guided first raid or debug direct-start
	check(p.extracts.is_empty(), "an extract with no dock id changes no count")


func test_death_and_mia_do_not_count() -> void:
	_cleanup()
	var p := Profile.new()
	p.apply_extract(null, &"derelict_a")
	p.apply_death() # death and MIA both end through apply_death
	check(p.extract_count(&"derelict_a") == 1, "death does not add or remove a count")
	p.raid_in_progress = true
	p.resolve_abandoned_raid() # quit mid-raid resolves as a death
	check(p.extract_count(&"derelict_a") == 1, "an abandoned raid does not count")


func test_round_trip() -> void:
	_cleanup()
	var p := Profile.new()
	p.apply_extract(null, &"derelict_b")
	p.apply_extract(null, &"derelict_b")
	var q := Profile.load_profile()
	check(q.extract_count(&"derelict_b") == 2 and q.extract_count(&"derelict_a") == 0, "counts survive save and load")
	check(int(Profile.from_dict(p.to_dict()).extract_count(&"derelict_b")) == 2, "counts survive to_dict and from_dict")


func test_old_save_has_no_field() -> void:
	_cleanup()
	var d := Profile.new().to_dict()
	d.erase("extracts")
	var q := Profile.from_dict(d)
	check(q != null and q.extracts.is_empty() and q.extract_count(&"derelict_a") == 0, "a save with no field loads with 0")
	d["extracts"] = "junk"
	check(Profile.from_dict(d) != null, "a malformed field does not reject the save")


func test_map_entries_and_card_line() -> void:
	var saved := Profile.current
	Profile.current = Profile.new()
	Profile.current.apply_extract(null, &"derelict_a")
	var found := {}
	for e in NavInfo.entries(Vector2.ZERO):
		found[e.id] = e
	check(found[&"derelict_a"].extracts == 1 and found[&"derelict_b"].extracts == 0, "map entries carry each derelict's count")
	check(NavInfo.card_line(Sector.DERELICT, 3) == "Extracted 3 times  Raid: 8-15 min", "derelict card line")
	check(NavInfo.card_line(Sector.HUB, 3) == "", "the hub has no card line")
	Profile.current = saved
