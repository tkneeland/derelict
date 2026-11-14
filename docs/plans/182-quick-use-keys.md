# Technical plan: #182 Quick-use keys: Heal, Throw and Use with tap, hold-wheel and HUD icons

Status: **draft, unapproved** (rev 2). Red team: required by `docs/agents/planning.md` (`conflict-risk`); cycle 1
PASS with warnings, all applied in rev 2 (see §9). **Implementation is gated on the owner answering H1 and H2.**

Work package: `tkneeland/derelict#182` (p2, `enhancement`, `conflict-risk`, `needs-plan`, `ready-for-agent`, assigned
to schans2). Source: owner playtest 2026-11-13 (#176), item 4. Siblings from #176 that share files: #180 armor equip
(player.gd, hud.gd; "a use key on the bag item") and #183 grenade lob (player.gd `_update_grenade` / `throw_grenade`,
hud.gd). Both are assigned to agage-JG and could start at any time; neither has a branch or PR yet. The ticket says
to land #182 first.

Planning base: `origin/main` @ e4b9b43. Branch `feat/182-quick-use-keys`. One repository, one deliverable chain, direct
checkout or one worker worktree; no integration worktree. `project.godot` is a HOT_FILE: one `conflict-risk` ticket in
flight at a time.

## 1. Intent and contract

The fixed contract is issue #182 (not restated). Criteria as referenced below:

- **AC1 Auto**: Auto picks via the unchanged `best_med()` for a "covered" and a "not covered" case; the HUD icon
  state matches. (Literal numbers: see H1.)
- **AC2 Selection**: selecting medkit on the wheel makes a tap use the medkit where Auto would pick the bandage;
  removing the last medkit falls back to Auto.
- **AC3 Hold/tap**: hold opens the wheel, release over an entry selects it, a tap does not open the wheel.
- **AC4 Devices**: the wheel works with mouse aim and with a controller stick (synthesized events for both).
- **AC5 Throw list**: the Throw category lists every throwable in the bag (only `frag` exists today).
- **AC6 Input map**: new input actions are in `project.godot`'s input map and the Controls screen lists them.
- **AC7 Docs/suite**: `docs/design.md` Meds and Frag grenades sections updated; tests in `TEST_CMD`; full suite passes.
- **DoD (repository policy)**:
  - D1 build, smoke and the full `TEST_CMD` pass, grep-clean of `SCRIPT ERROR|Parse Error|FAIL:`.
  - D2 `docs/design.md` updated in the same PR (planning.md confirmed team policy), including the Controller section.
  - D3 evidence committed under `test-results/` (root cleared first, per testing.md); screenshots of the HUD cells and
    an open wheel (visual state is material).
  - D4 simulation authority: consuming a med or a throwable stays in `Player.start_med` / `throw_grenade`, which
    re-check that the stack is in the bag. The key, the wheel and the selection are input/presentation only.
  - D5 no debug-only input added; the debug HUD text change stays behind `OS.is_debug_build()` + `DebugGate`.
  - D6 the ticket's "Not in scope" is respected: no stim items, no charge-to-throw, no controller glyphs, no other
    radial menus.

## 2. Decisions resolved in this plan

Values marked *default* are this plan's choice where the ticket is silent; the ticket says the design is a starting
point, so each is a named constant or one-line table entry that is easy to change.

| Item | Value | Why |
|---|---|---|
| Action names | keep `use_med` (Heal, F / pad d-pad down) and `throw_grenade` (Throw, Q / pad LB); add `use_item` (Use) | renaming breaks `test_meds`, `test_grenades`, `test_pad`, `tutorial_prompts.gd`; labels change, names do not |
| `use_item` bindings | **X** (physical 88) and **pad LT** (`JoypadMotion` axis 4, +1.0) *default* (H3) | free keys are X, Z, G, H, 4, 5…; **not G/H**: the owner called them "not very ergonomic" (#60, commit 91b90b2; `test_meds.gd:253` still says "(G unbound)"). X sits under the left hand next to C (melee). Every pad button is taken (A B X Y LB RB, d-pad, L3 sector map, R3 flashlight, Back, Start), LT is unbound. `test_meds.test_key_bindings` only forbids Q/F on other actions |
| Category on `ItemDef` | `@export var quick_category: StringName = &""` with `ItemDef.QUICK_HEAL := &"heal"`, `QUICK_THROW := &"throw"`, `QUICK_USE := &"use"` | ticket: the wheel reads a category, not item ids. `make_med` sets HEAL; `item_registry.gd` sets THROW on `frag` (one line). No item sets USE yet |
| Hold threshold | `QuickSlots.HOLD_TIME := 0.25` s (15 ticks at 60 Hz) *default* | long enough that a quick tap never opens the wheel; existing tests press for 2 ticks |
| Tap timing | the tap acts on **release** (before HOLD_TIME), not on press | a press cannot know yet whether it is a hold; starting a med or throwing on press could not be undone. Adds the press duration (~0.1 s) of latency; playtest check H-gate |
| Release detection | per category `_down` flag from `Input.is_action_pressed` each tick: release = was down and is not now; plus "pressed and released inside one tick" = `is_action_just_pressed` while not pressed | robust to the frame on which `Input.action_release` is recorded; a release of an unpressed action (test teardowns) is not a tap |
| Wheel release | selects only; it does **not** use the item | ticket: "aim and release to select" |
| Release with no highlight | keeps the previous selection (cancel) | holding to peek must be safe |
| Wheel availability | opens only while alive, not looting, no other wheel open, and the category has at least one entry (Heal always has Auto) | the bag panel owns the mouse and the pad d-pad while looting |
| Long press when the wheel cannot open | acts as a **tap** on release (whatever its length): looting, no entries. This keeps today's behaviour (F starts a med while looting, `start_med` has no looting check); a throw while looting is still refused by `throw_grenade` | no silent behaviour change |
| Other quick keys while a wheel is open | ignored (no tap, no second wheel); their release is consumed | one gesture at a time |
| Entries | Heal: `Auto` first, then one entry per **item id** present in the bag. Throw/Use: one per item id. Order: `ItemRegistry.all()` order; ids not in the registry last, sorted by id | stable sectors that do not jump when the bag is rearranged |
| Selection storage | per category item id; `&""` = Auto (Heal) / first available (Throw, Use). Lives on the Player, in memory; resets each raid *default* | no save-data change (keeps out of the stash/save data model) |
| Fallback | each tick `QuickSlots.prune(inventory)` clears a selection whose id is no longer in the bag (Heal -> Auto, Throw/Use -> first). Lookups (`effective`) apply the same fallback without mutating, so the HUD is right even before the next tick | ticket: "falls back to Auto (or the first available item)"; a med picked up later does not silently re-select |
| Tap Heal | `start_med(quick_stack(HEAL))`; Auto = `best_med()` unchanged | AC1 |
| Tap Throw | `throw_grenade(-1.0, quick_stack(THROW))`; the projectile stays `Grenade` (only `frag` exists) | AC5; a per-item projectile is future work (not in scope) |
| Tap Use | `use_quick(QUICK_USE)`: resolves the stack; with none it does nothing (silent, like F with no meds). A `match` stub is the hook for stims | ticket: Use may be empty for now |
| Pointer (mouse) | `InputEventMouseMotion.relative` summed since the wheel opened (Player `_input`), clamped to `WHEEL_RADIUS` 40 px; highlight when length >= `MOUSE_DEADZONE` 10 px, none inside it | the mouse is HIDDEN, not captured, but relative motion works in headless tests where the pointer cannot be warped (`test_move_trace.gd` note) |
| Pointer (pad) | right stick `Input.get_vector(aim_left, aim_right, aim_up, aim_down)`; length >= `STICK_DEADZONE` 0.5 sets the highlight; a stick released to centre **keeps** it | flick-then-release on a pad |
| Sector mapping | `QuickSlots.index_for(dir, n)`: sector 0 at the top, clockwise (screen y down): `posmod(roundi((dir.angle() + PI / 2) / (TAU / n)), n)` | pure, unit-tested |
| While a wheel is open | aim is frozen (`_update_aim` returns early), the gun does not fire (same guard style as `med_using` in `_update_gun`), movement continues, the raid is not paused, the crosshair is hidden | the stick and mouse drive the wheel, not the gun |
| Death / loot panel opens with a wheel open | the wheel closes without committing | |
| HUD cells | `QuickKeyBar`: three cells right of the weapon bar (`WeaponBar.cell_rect(MAX_SLOTS - 1).end.x + GAP`), bottom-aligned with it, each `CELL := Vector2(28, 18)`: key text (first `InputEventKey` of the action via `PauseMenu.short_binding`, e.g. `F`) + a 16x16 `ItemIcons` icon of the effective item + count; Heal on Auto marks a small `A`; no item = dimmed `-` | the battery gauge already sits left of the bar; 16 px icons stay on the grid |
| HUD wheel | `QuickWheel`: centred on the viewport, dark translucent disc radius 40, entry icons 16x16 at radius 26 (integer-snapped), highlighted entry amber-ringed, centre label (font 8): highlighted entry name, `AUTO: <med name>` for Auto | presentation only |
| Networking | unchanged: quick keys run in `_physics_process`, which runs only for `NetRole.OFFLINE`; `_unhandled_input` already skips non-OFFLINE | slice 1 is movement-only. When meds/throws go online the client sends the selected item id as intent and the server re-validates (recorded in design.md) |

## 3. Affected areas and interfaces

- **New** `scripts/inventory/quick_slots.gd` — `class_name QuickSlots extends RefCounted`. Kept out of `player.gd` so
  the hot file gets small, appended edits (#180 and #183 also edit it). API:
  - consts `ACTIONS := {QUICK_HEAL: &"use_med", QUICK_THROW: &"throw_grenade", QUICK_USE: &"use_item"}`,
    `CATEGORIES` (ordered), `HOLD_TIME`, `MOUSE_DEADZONE`, `STICK_DEADZONE`, `WHEEL_RADIUS`, `AUTO := &""`;
    `HOLD_OPENS_WHEEL := {heal: true, throw: true, use: true}` (the switch for H2).
  - `static func entries(cat, inv) -> Array[StringName]` (Heal prepends `AUTO`), `static func index_for(dir, n) -> int`.
  - `var selected := {}` (cat -> id), `func selection(cat)`, `func select(cat, id)`, `func prune(inv)`.
  - wheel state: `open_category` (`&""` = closed), `highlight` (-1 none), `open(cat, inv)`, `close()`,
    `point_mouse(relative)`, `point_stick(v)`, `commit() -> bool`, `is_open()`.
  - `func tick(delta, p: Player) -> Array` — the per-tick key state machine: returns the categories that were
    **tapped** this tick; opens/commits/closes the wheel itself. Reads `Input` for the three actions and the stick.
- `scripts/player.gd` (appended near the med/grenade blocks):
  - `var quick := QuickSlots.new()`;
  - `func quick_stack(cat) -> ItemStack` (Heal: selected id's first stack, else `best_med()`; Throw/Use: selected
    id's first stack, else the first entry's first stack, else null);
  - `start_med(stack: ItemStack = null)` (null = `best_med()`, existing callers unchanged; refuses a stack not in the
    bag or with `def.heal <= 0` / `def.use_time <= 0`, so `_update_med` never divides by zero);
  - `throw_grenade(speed := -1.0, stack: ItemStack = null)` (null = `quick_stack(QUICK_THROW)`; refuses a stack not in
    the bag or whose `def.quick_category != QUICK_THROW`); `frag_stack()` kept;
  - `func use_quick(cat) -> bool` (dispatch for taps);
  - `_update_quick_keys(delta)` called where `_update_grenade()` is today; `_update_med` keeps only the in-use branch
    (its start-on-press moves to the tap); `_update_grenade` is removed or reduced to a call (#183 must rebase on it);
  - `_input`: feed `InputEventMouseMotion.relative` to `quick.point_mouse` while a wheel is open;
  - `_update_aim`: return early while `quick.is_open()`; `_update_gun`: no fire while `quick.is_open()`.
- `scripts/inventory/item_def.gd`: `quick_category` + the three consts; `make_med` sets HEAL.
- `scripts/inventory/item_registry.gd`: `frag` gets `quick_category = ItemDef.QUICK_THROW`.
- **New** `scripts/hud/quick_key_bar.gd` (`class_name QuickKeyBar extends Control`): static `cell_rect(i, vp)`,
  `key_text(cat)`, `item_def(p, cat) -> ItemDef` (the effective item: Auto shows `best_med()`), `is_auto(p, cat)`;
  `_draw`. Presentation only.
- **New** `scripts/hud/quick_wheel.gd` (`class_name QuickWheel extends Control`): static `entry_label(p, cat, id)`,
  `entry_pos(i, n, centre)`; visible only while `player.quick.is_open()`; `_draw`. Presentation only.
- `scripts/hud.gd`: add both under `if _player != null` beside `WeaponBar`; crosshair hidden while a wheel is open;
  debug label: replace "Q throwable  F consumable" with "F heal  Q throw  X item (hold: pick)" (E stays "E use" for
  interact, so the new key is not also called "use").
- `scripts/pause_menu.gd`: `CONTROL_ACTIONS` rows `["Heal (hold: pick)", &"use_med"]`,
  `["Throw (hold: pick)", &"throw_grenade"]`, `["Use item (hold: pick)", &"use_item"]` after Throw. The Controls panel
  is 319 px tall today (`test_font.gd:322-335` requires it to fit 360; suite.txt:1652); one row adds ~15 px.
- `project.godot`: one new `use_item` action block (key X, pad axis 4 +1.0), same format as `use_med`.
- `tests/test_meds.gd`: `press_h()` gains `await frames(1)` after the release (tap now acts on release). No assertion
  changes. `tests/test_grenades.gd` `press_g()` already waits a frame after release.
- **New** `tests/test_quick_keys.gd`, **new** `tests/capture_quick_keys.gd` (windowed capture, not in `TEST_CMD`).
- `docs/design.md`: Meds, Frag grenades, a new "Quick-use keys (#182)" bullet next to them, Controller (#102) line,
  Pause menu Controls line.

Explicit exclusions: `scripts/weapons/grenade.gd`, `scripts/net/*`, the bag/loot UI, armor code, `Profile` / save
data, stim items, controller glyphs (#152), charge-to-throw (#183).

## 4. Ordered implementation steps

0. **Preconditions (orchestrator, before any code).** H1 and H2 answered by the owner (§8); the H1 outcome is
   recorded as a `[SCOPE CHANGE]` comment on #182 (issue-tracker.md: approved scope changes are recorded, the contract
   is not rewritten); the H2 note is on #183 (see §10). Post the hive hot-file comment on #182:
   `Touching project.godot: add use_item action (X, LT)` (docs/agents/hive.md, Hot shared files).
1. **Data + pure logic.** `ItemDef.quick_category` and consts; `make_med` sets HEAL; registry sets THROW on frag.
   `QuickSlots` with `entries`, `index_for`, selection/prune/fallback and wheel state (no Input reads yet). First
   tests in `test_quick_keys.gd`: categories, entries order, `index_for` for n = 1..4, prune/fallback.
2. **Player integration (spike the timing first).** `quick_stack`, `start_med(stack)`, `throw_grenade(speed, stack)`,
   `use_quick`, `QuickSlots.tick` with HOLD_TIME and the release-edge rule, `_update_quick_keys`, `_input` mouse feed,
   aim/fire guards, close-on-death/looting. Fix `press_h` in `test_meds.gd`. **Checkpoint:** run `test_meds`,
   `test_grenades`, `test_pad`, `test_player`, `test_move_trace` (golden trace must not change) before any HUD work;
   if a tap is missed on release, fix the release rule here (see §7).
3. **Input map + Controls.** `use_item` in `project.godot`; `CONTROL_ACTIONS` labels; debug text. Run the import
   check and `test_settings`, `test_meds` (key-binding checks), `test_pad`, `test_font` (Controls panel fits 640x360).
4. **HUD.** `QuickKeyBar`, `QuickWheel`, `hud.gd` wiring, crosshair hide. Run `test_hud`, `test_weapon_bar`.
5. **Tests.** Complete `test_quick_keys.gd` (§6 map) and `capture_quick_keys.gd`.
6. **Docs.** `docs/design.md` edits (§3).
7. **Verify.** Clear `test-results/`, merge `origin/main`, run the full map in §6, capture evidence, commit.

## 5. Acceptance coverage

| Criterion | Covered by |
|---|---|
| AC1 | `test_auto_follows_best_med`: bag bandage + medkit; missing 20 -> `quick_stack(HEAL)` is bandage and `QuickKeyBar.item_def` is bandage with `is_auto`; missing 70 -> medkit both; missing 30 -> medkit (documents the unchanged rule, see H1) |
| AC2 | `test_selected_med_overrides_auto`: missing 20, select medkit through the wheel (real hold + mouse), tap -> `med_using`, after 5.2 s the medkit count is 0 and hp 100 (the bandage is untouched); the medkit was the last one, so after one tick `selection(HEAL) == AUTO` and `item_def` is bandage. Also `remove()` of a selected item mid-raid falls back |
| AC3 | `test_hold_and_tap`: a 2-tick press does not open the wheel and starts a med; a 20-tick hold opens it (`open_category == heal`) with no med started; release over an entry selects it and closes the wheel without using; release inside the deadzone keeps the selection |
| AC4 | `test_wheel_mouse` (`Input.parse_input_event` of `InputEventMouseMotion` with `relative` toward each sector) and `test_wheel_stick` (`InputEventJoypadButton` d-pad down held, `InputEventJoypadMotion` right stick to a sector, stick back to 0, button released -> latched selection); the same for Throw on LB |
| AC5 | `test_throw_lists_throwables`: bag frag + a test-only `ItemDef` with `quick_category = QUICK_THROW` -> entries `[frag, <test id>]`; no throwables -> holding Q does not open the wheel and a tap throws nothing; tap throws the selected throwable's stack |
| AC6 | `test_input_map_and_controls`: `use_item` has KEY_X and LT (axis 4, +); no other action uses X; `PauseMenu.controls()` rows include Heal/F, Throw/Q, Use item/X; existing `test_settings` controls test and `test_font` Controls-fits check still pass |
| AC7 | `docs/design.md` diff; `bash tests/run_all.sh` picks up `test_quick_keys.gd` automatically (`TEST_CMD`) |
| D1 | build, smoke, full suite |
| D3 | `test-results/quick-keys-*` captures and screenshots |
| D4 | `test_quick_keys`: `start_med(stack)` refuses a stack not in the bag and a non-med stack; `throw_grenade(.., stack)` refuses a stack not in the bag and a non-throwable stack (e.g. scrap); review: no consumption outside these two |
| N4 rules | `test_hold_and_tap`: a long F press while looting starts a med on release (as today); with a Heal wheel open, a Q press/release throws nothing |
| D5, D6 | review of the diff |

## 6. Verification map

Run surface: **local only**. Real dependencies: the real Godot physics loop, the real `Player` scene, `Level.fixed()`,
`Inventory`, `ItemRegistry`, `InputMap` from `project.godot` and `Input.parse_input_event` / `Input.action_press`
(no mocks). No external services. Fixtures are created per test under a fresh root and freed at the end
(`queue_free` + 2 frames, actions released), as in `test_meds.gd`. Test hygiene for `test_quick_keys.gd`: send
events with `Input.parse_input_event` + `Input.flush_buffered_events()` (as `test_pad.gd:56-58`); mouse `relative`
of at least 40 px (the root content transform scales it, 1280x720 window -> 640x360); teardown zeroes both
right-stick axes, releases pad buttons and resets `InputDevice` to KBM (as `test_pad.gd:149-155`). Clear `test-results/` before capturing; every
capture goes to `test-results/<name>/output.txt` (or `screenshot.png`) and is committed.

| Check | Criteria | Command | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| build | D1 | `godot --headless --path . --import --quit` | no script errors; `QuickSlots`, `QuickKeyBar`, `QuickWheel` registered | `test-results/quick-keys-build/output.txt` | step 1 | any .gd / project.godot change |
| quick keys | AC1-AC6, D4 | `godot --headless --path . -s tests/test_quick_keys.gd` | `quick keys tests: N checks, 0 failed`, exit 0, grep clean | `test-results/quick-keys-test/output.txt` | step 2 (AC1-AC4), step 3 (AC6), step 5 (all) | quick_slots.gd, player.gd, item_def/registry, hud scripts, project.godot |
| meds / grenades regression | AC1 (best_med unchanged), AC3 | `godot --headless --path . -s tests/test_meds.gd` and `.../test_grenades.gd` | 0 failed each (meds 163+ checks incl. "missing 30 ... medkit") | covered by the full suite capture | step 2 | player.gd, test helpers |
| pad / settings / font / hud / player / weapon bar / move trace | AC4, AC6, no regressions | the seven `-s tests/test_{pad,settings,font,hud,player,weapon_bar,move_trace}.gd` | 0 failed each; golden trace unchanged; Controls panel fits | covered by the full suite capture | steps 2-4 | player.gd `_update_aim` / `_input`, hud.gd (debug label: `test_player.gd:188`), pause_menu.gd, project.godot |
| smoke | D1 | `godot --headless --path . --quit-after 300` | no script errors | `test-results/quick-keys-smoke/output.txt` | step 4 | hud.gd, player.gd |
| screenshots | D3, AC1 (icon), AC3 (wheel) | `godot --path . -s tests/capture_quick_keys.gd` (needs a display) | `test-results/quick-keys-hud-screenshot/screenshot.png` (three cells, Auto showing a bandage) and `test-results/quick-keys-wheel-screenshot/screenshot.png` (Heal wheel open, medkit highlighted) | those files | step 5 | hud scripts, item icons |
| full suite | AC7, D1 | `bash tests/run_all.sh` (= `TEST_CMD` in `hive.conf`) | `ALL PASSED`, exit 0 | `test-results/quick-keys-test-cmd/output.txt` | step 7, again after merging `origin/main` | any change; any main merge |
| docs | AC7, D2 | review `docs/design.md` diff | Meds, Frag, Quick-use keys, Controller, Controls lines present | PR diff | step 6 | doc edits |

Candidate evidence from planning (reusable, not re-run):

- **Auto at 30 missing is the medkit today.** `origin/main` @ e4b9b43, committed full-suite capture
  `test-results/wheel-flake/suite.txt` line 2102: `PASS: missing 30: bandage is too small, medkit` (from
  `tests/test_meds.gd:121`), suite `ALL PASSED (57 test files)`. Environment: the #195 evidence run (Windows, Godot
  4.6). Invalidated by any change to `best_med()` or the bandage/medkit defs. This is the basis for H1.
- No command was run during planning (a local run needs an import that writes `.godot/` in a shared checkout).

Human-gated (non-blocking, at human review): **playtest feel**. Prerequisite: PR branch checked out, a bag with a
bandage, a medkit and a frag (debug start or a crate). Action: `godot --path .`, start a raid; tap F at partial HP,
hold F and pick Medkit with the mouse, then with a pad (d-pad down + right stick), tap Q, hold Q, press X. Expected:
taps feel immediate enough, a hold opens the wheel after about a quarter second, the HUD cells show what each key
will use, the wheel never fires the gun, and after a mouse pick the aim does not jump in a distracting way (the real
cursor moves during the flick; see §7). Post-check: owner comment on the PR or issue; tuning (HOLD_TIME, layout,
keys) is a follow-up, not a blocker for the automated gate.

## 7. Risks and repository considerations

- **Tap-on-release timing in tests.** Existing helpers poll `Input` the tick after a test resumes. The release-edge
  rule (was down, now up) is checked in step 2 against `test_meds` / `test_grenades` before HUD work; `press_h` gets
  one extra frame, which only shifts timing checks that have wide margins (e.g. progress 0.3-0.7 after 60 frames).
- **#183 gesture conflict** (H2): #183 makes holding Q charge the throw; this ticket makes holding Q open the Throw
  wheel. `QuickSlots.HOLD_OPENS_WHEEL` is the single switch the reconciliation will flip. #183 also edits
  `_update_grenade` / `throw_grenade`; after this lands it must build on `throw_grenade(speed, stack)` and the
  quick-key tick.
- **#180 armor equip** appends an equip state next to the med code and a ring in hud.gd; keep this ticket's
  player.gd edits appended in the med/grenade blocks plus the two one-line guards, so the merge is mechanical.
- **Hot file.** `project.godot`: add one action block, no reordering, no other changes (Godot may rewrite the file
  on save from the editor; edit it as text and check `git diff` shows only the new block).
- **Server authority** (planning.md recommendation): selection is client intent only; consumption and validation
  stay in the simulation (`start_med` / `throw_grenade` refuse a stack not in the bag). Online quick-use is out of
  slice 1.
- **Inventory model** (planning.md recommendation): no item data, ownership or save format changes; the selection
  holds an id, never a stack reference, so it cannot duplicate or keep a removed item alive.
- **Pad LT is an axis.** The action uses the default 0.5 deadzone; `QuickSlots.tick` reads `is_action_pressed`, so
  a half-pulled trigger is not a press. Pad UI (bag focus) ignores LT.
- **Mouse in headless.** The pointer cannot be warped headless, so the wheel uses relative motion; the windowed
  capture and the human playtest cover the real cursor.
- **Mouse in real play.** The cursor is hidden, not captured (`mouse_capture.gd`), so it really moves during the
  flick and the aim would jump by that distance when the wheel closes; relative motion also stops at a screen edge.
  Implementation: remember the viewport mouse position when the wheel opens and `Input.warp_mouse` back to it on
  close (a no-op headless). Playtest-checked.
- **#183 and #180 coordination.** This plan restructures `_update_grenade` / `throw_grenade` (new `stack` parameter,
  tap on release) and moves the med start out of `_update_med`, which #183's "append, don't restructure" assumes it
  will not. #180's "a use key on the bag item" must not reuse `use_item` or X. Both are covered by the §10 note.

## 8. Human decisions (defaults applied; the owner may override)

- **H1 — AC1 numbers contradict "best_med() is unchanged".** AC1 says 30 HP missing with a bandage + medkit picks the
  bandage, but `best_med()` picks the medkit at 30 (the bandage heals 20; candidate evidence above), and the ticket
  says Auto keeps `best_med()` unchanged. AC2's "medkit even at 30 HP missing" is then not observable (Auto already
  picks the medkit). **Blocking: the owner must answer before implementation.** Recommended: keep `best_med()`
  unchanged; AC1 tests 20 missing -> bandage and 70 -> medkit (and asserts 30 -> medkit); AC2 tests at 20 missing.
  The answer is recorded as a `[SCOPE CHANGE]` comment on #182 (step 0). Alternative: change `best_med()` (e.g. prefer
  the smallest med that heals at least half the missing HP), which changes a settled design.md rule and
  `test_meds.gd:121`.
- **H2 — Q hold conflicts with #183 (hold Q to charge).** **Blocking: the owner must answer before implementation.**
  Recommended: implement #182 as written (hold Q opens the Throw wheel) with the per-category `HOLD_OPENS_WHEEL`
  switch, and #183 builds on #182 (a `blocked by #182` edge) and picks another way to charge or to choose a
  throwable. This plan does not decide #183's gesture.
- **H3 — open values (defaults, non-blocking).** Use key **X** and pad LT (G/H rejected per #60; alternatives Z or
  4); HOLD_TIME 0.25 s; selection resets each raid; release only selects; wheel centred on screen; cursor warped back
  on close. All constants.

## 9. Red-team review

Cycle 1 (rev 1, fresh `atlas-red-team-reviewer`): **PASS**, no blocking findings. Confirmed: physics-frame ordering
in `-s` tests and the need for the extra frame in `press_h`; the release-edge rule; headless delivery of mouse-motion
and joypad events via `parse_input_event`; non-OFFLINE players never run the quick keys; LT unbound; H1 evidence;
move trace unaffected; no save-data change. Findings applied in rev 2:

- W1 H1 recorded as a `[SCOPE CHANGE]` and made blocking (§4 step 0, §8).
- W2 Use key moved from G to X (#60 owner feedback); debug text avoids a second "use" (§2, §3, §8).
- W3 #180/#183 are assigned and may start; H2 blocking, note and `blocked by` edge recommended (§7, §8, §10).
- N1 hot-file comment added (§4 step 0). N2 `test_font` added to step 3 and §6. N3 category checks in `start_med` /
  `throw_grenade` (§3, §5). N4 long-press and second-key rules (§2, §5). N5 cursor warp-back on close (§7, H3,
  playtest). N6 test hygiene (§6). N7 (planning.md red-team wording conflict) is a team-doc issue, out of scope.

## 10. Tracker

No tracker mutation is made by this plan. The issue is already `ready-for-agent` (later than `atlas:planning` /
`atlas:plan-review` in the configured lifecycle), so no state regression. Storage is the repository (this file).
Readiness for implementation (`issue-tracker.md`): a `conflict-risk` ticket needs an approved plan, so the owner
approves this file (and H1-H3) before `/atlas-implement #182`, which may then post an `[EXECUTION PLAN]` comment
linking it. Proposed tracker writes, **not performed** by this plan (each needs the owner's go-ahead):

1. #182 comment `[SCOPE CHANGE]` with the H1 answer.
2. #182 comment `Touching project.godot: add use_item action (X, LT)` (at implementation start).
3. #183 comment: "Heads-up from the #182 plan (docs/plans/182-quick-use-keys.md): #182 makes holding Q open the Throw
   wheel and changes `throw_grenade(speed, stack)` / moves the tap to key release. Hold-Q-to-charge conflicts; owner
   decision pending (H2). Please build on #182." Same note for #180 about `use_item` / X.
4. #183 `blocked_by` #182 (native dependency, `gh api --method POST repos/tkneeland/derelict/issues/183/dependencies/blocked_by -F issue_id=<#182 database id>`).
