# Technical plan: #84 First guided raid / onboarding (epic)

Status: rev 1, **draft, not approved**. Red-team skipped (p2, not conflict-risk, no networking or save-model change;
planning.md requires it only for those). Planned headless by schans2's session at the triagemaster's direction
(un-park, 2026-11-22).

Work package: `tkneeland/derelict#84` (p2, `epic`, `needs-plan`, claimed by schans2). Contract: "The first 10 minutes:
a guided first raid, then the game opens up." Owner design: `docs/design.md` "Onboarding" (under "Overworld
(planned)"), plus the #199 hub no-raid rule and the #203 first-undock hint.

Planning base: `origin/main` @ f1fa231.

## 1. Finding: every decided slice is built

| Decided in design.md | Ticket | State | Where |
|---|---|---|---|
| New profile's first raid is the guided one; old saves load as done | #103 | merged | `Profile.tutorial_done`, `Boot.route`, `GuidedRaid.wanted` |
| Fixed lit 3x2 map (seed 11, six rooms), 2 weak gunners, no swarms, boss or vault | #103, #118 | merged | `scripts/tutorial/guided_raid.gd` |
| Contextual prompts one at a time (move, ladder, crate, enemy, low HP, extract), 8 s or action, saved once | #103 | merged | `scripts/tutorial/tutorial_prompts.gd` |
| How-it-works follow-ups (goal/MIA, weight, loot risk, armor, durability) | #313 | merged | `TutorialPrompts.FOLLOW_UPS` |
| Extract or death ends the tutorial; Replay tutorial; debug F8 skip | #103, #299 | merged | `Main._on_raid_ended`, `StashScreen.replay_tutorial` |
| Guided first raid always gets a kit | #335, #419 | merged | `Profile.can_issue_scav_kit` |
| "Then the game opens up": hub has no raid start past the tutorial, Undock is the way out | #199 | merged | `StashScreen.raid_start_allowed` |
| First undock after the tutorial: hint naming the derelicts, arrows and M, saved once | #203 | merged | `SpaceMap._maybe_show_undock_hint` |

`docs/design.md` says "Everything not written here is undecided; ask the owner before filling gaps", so nothing else
can be filed as ready work from this epic. The rest of the first 10 minutes (what the hub, the trader, the workbench,
the flight and the first normal raid teach) is not decided: see the owner questions in §4.

## 2. Candidate evidence: the decided journey works end to end today

A throwaway probe (source in Appendix A, not committed as a test) drove the real scenes on a temp profile:

- Command: `godot --headless --path . -s tests/probe_84_journey.gd` (after `godot --headless --path . --import --quit`).
- Environment: Windows 11, Godot 4.6 headless, fresh worktree of `origin/main` f1fa231.
- Result: **13/13 PASS**: fresh save boots into the guided raid with prompts; extracting finishes the tutorial and shows
  the summary; Continue opens the hub stash (not space); with the debug gate off it has no raid start; Undock opens
  space with the first-undock hint up; docking at `derelict_a` starts a normal raid with `raid_from_space` set.
- Invalidated by: any change to `Boot`, `Main._enter_tree`/`_on_raid_ended`, `Raid.to_stash`, `StashScreen`
  raid gate or undock, `SpaceMap` dock or undock hint, `Profile` tutorial fields.

No bug found, so no bug ticket.

## 3. Slices

### S1 (#531, filed, ready-for-agent, p3, schans2): onboarding journey regression test

Why: each piece above is tested alone (`test_tutorial`, `test_flow`, `test_navmap`); nothing walks the seams between
them, so a regression at a seam passes every suite. This pins decided behaviour only (no design change).

- In scope: new `tests/test_onboarding_journey.gd`. Excluded: any script, scene, text or `docs/design.md` change.
- Steps: start from Appendix A; add the death variant, the free-kit check and `undock_hint_seen` still false; reset
  every static it touches (`Boot.save_path_override`, `Profile.current`, `ShipState.raid_from_space`, `raid_dock`,
  `snapshot`); unpause before each scene change.
- Verification map:

| Criterion | Command / action | Expected | Evidence | Earliest checkpoint |
|---|---|---|---|---|
| Journey checks | `godot --headless --path . -s tests/test_onboarding_journey.gd` | every check PASS, exit 0 | `test-results/onboarding-journey/run.txt` | first draft of the test |
| Detects a seam break | temporarily make `Raid.to_stash` always go to space; rerun; revert | step-3 check FAIL, exit 1 | stated in the PR (break not committed) | once the test passes |
| Not flaky | `bash tests/flake_hunt.sh onboarding_journey 10` | `0/10 failed` | `test-results/onboarding-journey/flake.txt` | before PR |
| No side effects on other suites | `bash tests/run_all.sh` | all PASS | `test-results/onboarding-journey/run_all.txt` | before PR |
| Build, smoke | `godot --headless --path . --import --quit`; `godot --headless --path . --quit-after 300` | no `SCRIPT ERROR`/`Parse Error` | same folder | before PR |

- Fixtures: temp profile `user://test_onboarding_journey_tmp.json`, removed at start and end. No real dependency
  beyond the engine; no human gate.

### Not filed (owner decisions, §4)

Each becomes its own ticket only after the owner answers.

## 4. Owner questions (posted on #84)

Default in brackets is what happens if nobody answers: nothing is built.

- **H1 Close-out.** Is #84 done once S1 merges, with later onboarding coming from playtest feedback as normal tickets?
  [yes: close #84 after #531 merges]
- **H2 First hub visit.** After the guided raid the player lands on the stash screen with only the help line. Add a
  one-time hint there (sell loot at the Trader, the loadout is what you raid with, Undock to find raids)? [no]
- **H3 Guided raid ending.** Should the guided raid's result screen say the tutorial is over and what comes next? [no]
- **H4 Gentle first normal raids.** Should the first few real raids be easier (lit, fewer mobs) before the full dark
  raids? [no; design.md makes raids dark and scary, so this needs the owner]
- **H5 Gated systems.** Does "the game opens up" mean holding back systems (workbench, salvage, attachments) until
  later? Today trader stock unlocks by level and everything else is open from the start. [no change]
- **H6 Flight teaching.** Space shows the flight controls and the dock prompt in the HUD at all times. Add one-time
  flight prompts on the first undock, like the raid's? [no]

## 5. Repository considerations

- design.md: S1 changes no decision, so no design.md edit. Any yes to H2-H6 is a design change: that ticket updates
  design.md "Onboarding" in its PR.
- Debug gating: S1 pins `debug_gate_override = 0`, so it holds in debug builds; no debug input is added.
- Server authority, inventory, save data: untouched (S1 reads the profile only through existing calls).
- 640x360 / pixel font: no new UI in S1. Any new hint from H2-H6 is measured like `tests/test_navmap.gd` does.
- Conflict risk: S1 touches one new test file; no `project.godot`. Checked 2026-11-22: the open PRs (#367, #295,
  #497, this one) are docs/plans-only, and no open issue other than #84/#531 names the tutorial, hub stash or undock
  hint. A yes to H2/H3/H6 would touch `StashScreen`, `RaidSummary` or `SpaceMap`; re-check against #161/#295
  (agage-JG, overworld) before filing H6, since that work changes `SpaceMap`.

## Appendix A: planning probe (13/13 PASS on f1fa231)

```gdscript
extends SceneTree
## Planning probe for #84 (not a test_ file, so run_all.sh skips it): walks the real first-session journey through
## the real scenes. Fresh save -> Boot -> guided raid -> extract -> summary Continue -> hub stash (no Start Raid, Undock)
## -> Undock -> space map (first-undock hint) -> dock at a derelict -> a normal raid.

const TMP := "user://probe_84_tmp.json"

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


func _cleanup() -> void:
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))


func _initialize() -> void:
	await process_frame
	_cleanup()
	Profile.current = null
	Boot.save_path_override = TMP
	change_scene_to_file("res://scenes/boot.tscn")
	await frames(10)
	var main := current_scene as Main
	check(main != null, "a fresh save boots straight into a raid (got %s)" % [current_scene.scene_file_path if current_scene else "null"])
	if main == null:
		return _finish()
	check(main.guided, "and it is the guided raid")
	var p := Profile.get_current()
	check(not p.tutorial_done, "tutorial pending during the guided raid")
	check(main.get_node_or_null("TutorialPrompts") != null or _has_prompts(main), "tutorial prompts are up")
	var raid := main.get_node("Raid") as Raid
	raid.run.end(Raid.Outcome.EXTRACTED)
	await frames(3)
	check(Profile.get_current().tutorial_done, "extracting finishes the tutorial")
	check(raid.summary != null, "the raid summary is shown")
	paused = false
	raid.summary.continued.emit()
	await frames(10)
	var stash := current_scene as StashScreen
	check(stash != null, "summary Continue after the guided raid opens the hub stash (got %s)" % [current_scene.scene_file_path if current_scene else "null"])
	if stash == null:
		return _finish()
	stash.debug_gate_override = 0
	check(not stash.can_start_raid(), "past the tutorial the hub has no raid start (gate off)")
	stash.undock_to_space()
	await frames(10)
	var space := current_scene as SpaceMap
	check(space != null, "Undock opens the space map")
	if space == null:
		return _finish()
	check(space._undock_hint.visible, "the first-undock hint is showing")
	var d := Sector.dock_by_id(&"derelict_a")
	space.ship.place(d.position, 0.0)
	check(space.dock(), "docking beside a derelict works")
	await frames(10)
	var raid2 := current_scene as Main
	check(raid2 != null and not raid2.guided, "the derelict dock starts a normal raid")
	check(ShipState.raid_from_space, "and it remembers it came from space")
	_finish()


func _has_prompts(n: Node) -> bool:
	for c in n.get_children():
		if c is TutorialPrompts:
			return true
	return false


func _finish() -> void:
	paused = false
	_cleanup()
	print("probe 84: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)
```
