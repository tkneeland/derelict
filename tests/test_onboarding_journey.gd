extends SceneTree
## Onboarding journey regression test (#531, #84): walks the first session through the real scenes. Fresh save ->
## Boot -> guided raid (free kit, prompts) -> extract -> summary Continue -> hub stash (no raid start, Undock) ->
## Undock -> space map (first-undock hint) -> dock at a derelict -> a normal raid; then the death variant.
## Run: godot --headless --path . -s tests/test_onboarding_journey.gd. Exits 1 on any failed check.

const TMP := "user://test_onboarding_journey_tmp.json"

var _failures := 0
var _checks := 0


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func _scene_name() -> String:
	return current_scene.scene_file_path if current_scene else "null"


func _cleanup() -> void:
	for suffix in ["", ".tmp", ".bak"]:
		if FileAccess.file_exists(TMP + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP + suffix))


func _reset_statics() -> void:
	Boot.save_path_override = ""
	Profile.current = null
	ShipState.raid_from_space = false
	ShipState.raid_dock = &""
	ShipState.snapshot = {}


func _has_prompts(n: Node) -> bool:
	for c in n.get_children():
		if c is TutorialPrompts:
			return true
	return false


func _boot_fresh() -> void:
	_cleanup()
	_reset_statics()
	Boot.save_path_override = TMP
	change_scene_to_file("res://scenes/boot.tscn")
	await frames(10)


func _initialize() -> void:
	await process_frame
	await _journey()
	await _death_variant()
	_finish()


func _journey() -> void:
	await _boot_fresh()
	var main := current_scene as Main
	check(main != null, "1: a fresh save boots straight into a raid (got %s)" % _scene_name())
	if main == null:
		return
	check(main.guided, "1: and it is the guided raid")
	var p := Profile.get_current()
	check(not p.tutorial_done, "1: the tutorial is pending during the guided raid")
	check(_has_prompts(main), "1: the tutorial prompts are up")
	check(p.loadout_has_gun(), "1: the loadout holds the free kit's gun")
	var raid := main.get_node("Raid") as Raid
	raid.run.end(Raid.Outcome.EXTRACTED)
	await frames(3)
	check(Profile.get_current().tutorial_done, "2: extracting finishes the tutorial")
	var saved := Profile.load_profile(TMP)
	check(saved.tutorial_done, "2: and the finished tutorial is saved to disk")
	check(raid.summary != null, "2: the raid summary is shown")
	if raid.summary == null:
		return
	paused = false
	raid.summary.continued.emit()
	await frames(10)
	var stash := current_scene as StashScreen
	check(stash != null, "3: summary Continue after the guided raid opens the hub stash (got %s)" % _scene_name())
	if stash == null:
		return
	stash.debug_gate_override = 0
	check(not stash.can_start_raid(), "3: past the tutorial the hub has no raid start (gate off)")
	check(stash._undock_btn.is_visible_in_tree(), "3: the Undock button is visible")
	stash.undock_to_space()
	await frames(10)
	var space := current_scene as SpaceMap
	check(space != null, "4: Undock opens the space map (got %s)" % _scene_name())
	if space == null:
		return
	check(space._undock_hint.visible, "4: the first-undock hint is showing")
	check(not Profile.get_current().undock_hint_seen, "4: the hint is not yet marked seen (it saves after 12 s)")
	var d := Sector.dock_by_id(&"derelict_a")
	space.ship.place(d.position, 0.0)
	check(space.dock(), "5: docking beside a derelict works")
	await frames(10)
	var raid2 := current_scene as Main
	check(raid2 != null and not raid2.guided, "5: the derelict dock starts a normal raid (got %s)" % _scene_name())
	check(ShipState.raid_from_space, "5: and it remembers it came from space")


func _death_variant() -> void:
	paused = false
	await _boot_fresh()
	var main := current_scene as Main
	check(main != null and main.guided, "6: a second fresh save boots into the guided raid (got %s)" % _scene_name())
	if main == null:
		return
	main.player.take_damage(10000.0, Vector2.RIGHT, main.player.global_position, null)
	await frames(10)
	var raid := main.get_node("Raid") as Raid
	check(raid.summary != null, "6: dying in the guided raid shows the raid summary")
	if raid.summary == null:
		return
	check(Profile.get_current().tutorial_done, "6: dying in the guided raid finishes the tutorial")
	paused = false
	raid.summary.continued.emit()
	await frames(10)
	check(current_scene is StashScreen, "6: summary Continue after dying opens the hub stash (got %s)" % _scene_name())


func _finish() -> void:
	paused = false
	_cleanup()
	_reset_statics()
	print("onboarding journey: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)
