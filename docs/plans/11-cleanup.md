# Technical plan: #11 Cleanup: inventory and raid review advisories from PR #9/#10

Status: APPROVED rev 2 (dispatcher resolved D1 = in scope, D2 = real autoload appended to the end of
`project.godot`). Red-team: not required (p3, no networking/save changes; an append to a hot file is not
conflict-risk under hive.md rule 6).

Work package: `tkneeland/derelict#11` (p3, `ready-for-agent`, assigned tommykneeland). This plan is
needed because the ticket has more than one deliverable (hive.md rule 14).

Planning base: `feat/11-cleanup` @ 178c7cc (same as `main`; #12 is merged). Baseline: build passes,
and all five suites pass (inventory 98, raid 21, player 26, level 8, fog 79 checks, 0 failed).

## 1. Contract and scope

The fixed contract is the issue body plus the owner's comment of 2026-11-13 ("Deferred from the
#12 review"). This plan does not restate them. It treats both as in scope (D1).

Acceptance:
- **AC-A**: behaviour is unchanged except for the max_carry fix and the ladder-top fix (the second
  exception comes from the owner comment, D1).
- **AC-B**: tests are updated.
- **AC-C**: build, unit and smoke pass.

Items, with their IDs:

| ID | Item | Behaviour change? |
|---|---|---|
| I1 | `auto_place` emits `changed` exactly once on a self-merge to zero | no (signal count only) |
| I2 | `place()` emits the old owner's `changed` after the move completes, not mid-move | no (signal timing only) |
| I3 | `max_carry_kg <= 0`: weight is 1.0 when carrying anything, and 0.0 when empty | **yes (allowed)** |
| I4 | `find_fit` and `remove` guard a null def; `ItemDef.size` must be at least 1x1 | no (invalid input only) |
| I5 | rename `test_f1..f6` to describe behaviour | no |
| I6 | move `LAYER_WORLD`, `LAYER_PLATFORM` and the player's `MASK_WORLD` into `Layers`; stop hardcoding layer 4 in `player.tscn` | no |
| I7 | `ExtractZone.progress` setter redraws; drop `_drawn_progress` | no |
| I8 | T-key (debug short timer) gate-on test | no (test only) |
| I9 | a crouched player at a ladder top under a low ceiling can climb down with S | **yes (allowed, D1)** |
| I10 | move `Player.debug_enabled` to a `Debug` global (D2) | no |
| I11 | strengthen the embed checks in `test_player.gd` | no (test only) |

**Out of scope:**
- `dummy.tscn` layers. #13 owns its mask, and #6 replaces the dummy.
- Renaming `test_ac4_main_scene_player_inventory`.
- Replacing the `set_collision_mask_value(2, ...)` index literals in `player.gd`.
- Anything in #13 (jump buffer, ladder-jump buffer, projectile, interpolation).

## 2. Decisions

- **D1 (scope, default: in scope).** The owner's comment adds I8 to I11 to this ticket. I9 is a
  behaviour change that the body's AC-A does not allow. The default reading is that the owner
  extended AC-A, and the implementer records this as a `[SCOPE CHANGE]` comment on #11. If the
  owner says otherwise, drop I9 and file it as its own ticket.
- **D2 RESOLVED: real autoload.** The ticket comment asks for a Debug autoload, so register
  `Debug="*res://scripts/debug.gd"` in a new `[autoload]` section appended at the very end of
  `project.godot` (an append, not an edit: no existing line moves, so not conflict-risk). `debug.gd`
  `extends Node` with NO `class_name` (a class_name equal to the autoload name is an error), and
  holds `var enabled := OS.is_debug_build()`. Callers and tests use `Debug.enabled`. Post
  `Touching project.godot: add Debug autoload` on #11. Verify every `-s` suite still resolves
  `Debug`. The text below is the original analysis, kept for the record.
- **D2 (original options).**
  - **Default:** a new `scripts/debug.gd` holding `class_name Debug` with
    `static var enabled := OS.is_debug_build()`. Callers use `Debug.enabled`, which reads exactly
    like an autoload.
    - It needs no `project.godot` change. That file is the only `HOT_FILES` entry, and
      `project.godot` has no `[autoload]` section yet. Godot writes sections in sorted order, so
      adding one is an edit, not an append, and an edit makes the ticket conflict-risk (rule 6):
      the triagemaster has to order it, and red-team becomes required.
    - It works unchanged in `-s` test scripts.
    - `Debug` does not clash with an engine class (`ClassDB.class_exists(&"Debug")` is false,
      probed during planning).
  - **Alternative (literal "autoload"):** a `Debug` Node autoload registered in `project.godot`.
    Choosing it means:
    - adding the `conflict-risk` label (triagemaster),
    - running `/atlas-red-team` before implementation,
    - posting a `Touching project.godot: add [autoload] Debug` comment,
    - and checking that the suites still parse `Debug` under `-s`.
- **D3 (minor, decided).** In I3, "carrying anything" means `not inventory.items().is_empty()`.
- **D4 (decided).** For I9, the S grab from a ladder top stays allowed while crouched with no
  headroom. In that case the player is moved down by `STAND_SIZE.y - CROUCH_SIZE.y` (14 px) into
  the ladder shaft and then stood up, but only if the standing box fits there (world mask). This
  is the only change: the W grab into a ceiling stays refused, and the existing
  `test_ladder_grab_needs_headroom` must keep passing.

Atlas recommendation (inventory data model): I2 and I4 keep the single-owner invariant, because
`place()` still detaches from the previous owner before it attaches. There is no save format yet,
so there is no save-compatibility impact.

## 3. Implementation steps

Use one worker in the direct checkout `feat/11-cleanup`, with two sequential deliverables and one
commit each. The overlap is small (only `player.gd` is shared), so parallel work would cost more
than it saves.

### Deliverable 1: inventory (I1 to I5)

Files: `scripts/inventory/inventory.gd`, `item_def.gd`, `item_stack.gd`, `scripts/player.gd`
(`_sync_weight` only), `tests/test_inventory.gd`.

1. **`inventory.gd`.**
   - Add a private `_detach(stack)` that clears cells, erases from `_items` and resets
     owner/pos/rotated without emitting.
   - Clear cells by scanning `_cells` for the stack. This does not depend on `def`, so it is
     safe with a null def.
   - Build `remove()` from `_detach` followed by `changed.emit()`, guarding `stack == null`.
2. **`place()`.**
   - Use `prev._detach(stack)` for a stack owned by another inventory.
   - After filling, emit `prev.changed` (if there was a previous owner) and then `changed`. Each
     fires once, after the move is complete.
3. **`auto_place()`.**
   - When a merge empties the stack, `source._detach(stack)` silently.
   - Then, if anything merged, emit `source.changed` (only if the source is not `self`) and
     `self.changed` once each.
   - Cross-inventory and partial-merge emission counts stay as they are today.
4. **`find_fit()`.** Return `{}` when `stack == null or not stack.is_valid()`.
5. **`item_def.gd` and `item_stack.gd`.**
   - Add `ItemDef.is_valid()`, true when `size.x >= 1 and size.y >= 1`.
   - `ItemStack.is_valid()` also requires `def.is_valid()`.
   - `ItemDef.make` keeps its signature. All registry items are valid.
6. **`player.gd` `_sync_weight`.**
   - When `max_carry_kg > 0`, the weight is unchanged.
   - Otherwise the weight is `0.0 if inventory.items().is_empty() else 1.0`.
7. **`test_inventory.gd`.** Rename the tests:

   | Old name | New name |
   |---|---|
   | `test_f1_single_owner` | `test_move_between_inventories_keeps_one_owner` |
   | `test_f2_partial_merge_signals_source` | `test_partial_merge_signals_source` |
   | `test_f3_self_merge_to_zero_removes` | `test_self_merge_to_zero_removes_emptied_stack` |
   | `test_f4_validation` | `test_invalid_stacks_rejected` |
   | `test_f5_max_carry_resync` | `test_max_carry_change_resyncs_weight` |
   | `test_f6_stackable_derived` | `test_stackable_derived_from_max_stack` |

   Add these tests:
   - **U1** `test_self_merge_to_zero_emits_once`: a counter on `changed` is exactly 1.
   - **U2** `test_move_signals_old_owner_after_move`:
     - Inside the source's `changed` handler, `owner_inventory == dst`, `dst.items()` has the
       stack and `src.items()` does not.
     - Each inventory emits exactly once.
     - A cross-inventory `auto_place` that fully merges keeps one emit per inventory.
   - **U3** `test_zero_max_carry`:
     - Empty means weight 0.0.
     - After `auto_place(pistol)` the weight is 1.0.
     - After removing it the weight is back to 0.0.
     - A negative `max_carry_kg` behaves the same.
   - **U4** `test_null_and_degenerate_defs`:
     - `find_fit(ItemStack.new(null))` and `find_fit(null)` return `{}` without an error.
     - A placed stack whose `def` is then set to null is removed cleanly (cells cleared, no
       error).
     - Defs sized `(0,0)`, `(1,0)`, `(0,2)` and `(-1,1)` are rejected by `place`, `auto_place`
       and `find_fit`, and the inventory is unchanged.
     - Every `ItemRegistry.all()` def `is_valid()`.

### Deliverable 2: layers, zone, debug gate and ladder (I6 to I11)

Files: `scripts/layers.gd`, `scripts/level.gd`, `scripts/fog/line_of_sight.gd`, `scripts/player.gd`,
`scenes/player.tscn`, `scripts/raid/extract_zone.gd`, `scripts/raid/raid.gd`, `scripts/hud.gd`,
new `scripts/debug.gd` (and the `.uid` file Godot generates), `tests/test_player.gd`,
`tests/test_raid.gd`.

1. **I6, layer constants.**
   - Add `WORLD := 1` and `PLATFORM := 2` to `Layers`. Keep `PLAYER := 4`.
   - Remove `Level.LAYER_WORLD` and `Level.LAYER_PLATFORM`; `level.gd` lines 193 and 196 use
     `Layers.*`.
   - In `line_of_sight.gd`, set `MASK := Layers.WORLD`.
   - Remove `Player.MASK_WORLD` (and the unused `MASK_PLATFORMS`); `_can_stand` uses
     `Layers.WORLD`.
   - In `test_player.gd` line 186, use `Layers.WORLD`.
   - Run `grep -rn "LAYER_WORLD\|LAYER_PLATFORM\|MASK_WORLD\|MASK_PLATFORMS" scripts tests scenes`.
     It must return nothing.
2. **I6, player scene.**
   - In `player.tscn`, delete the `collision_layer = 4` and `collision_mask = 3` lines.
   - `Player._ready()` sets `collision_layer = Layers.PLAYER` and
     `collision_mask = Layers.WORLD | Layers.PLATFORM`.
   - Do not reorder or reformat any other lines in the scene.
3. **I7, extract zone.**
   - Change `var progress := 0.0` to a property with a setter: if the value is unchanged,
     return; otherwise assign it and call `queue_redraw()`.
   - Delete `_drawn_progress`. `_process` only does `if is_open: queue_redraw()` (the pulse).
4. **I10, Debug global.**
   - Create `scripts/debug.gd` as an autoload script (`extends Node`, no `class_name`) with a doc
     comment and `var enabled := OS.is_debug_build()`; append the `[autoload]` entry to `project.godot` (see D2).
   - Remove `Player.debug_enabled` and replace every use (`player.gd`, `raid.gd`, `hud.gd`,
     `test_player.gd`) with `Debug.enabled`.
   - `grep -rn "debug_enabled" scripts tests` must return nothing.
   - The comment on `player.gd` line 15 moves to `debug.gd`.
5. **I9, ladder-top down-climb.**
   - Change `_can_stand()` to `_can_stand(offset := Vector2.ZERO)`, which moves the query by
     the offset.
   - Change `_can_grab_ladder()` to `_can_grab_ladder(down := false)`. It returns
     `not crouching or _can_stand()`, or, when `down` is true, `_can_stand(drop)` with
     `drop = Vector2(0, STAND_SIZE.y - CROUCH_SIZE.y)`.
   - The S branch at line 220 passes `true`.
   - When `_grab_ladder` is reached by S while crouched and `not _can_stand()`, it first moves
     the player down by `drop` (`position += drop`; mask 2 is cleared in the same call, so the
     ladder-top platform does not block), then stands up.
   - Compute `_ladder_x` the same way as before.
6. **I8 and I11 tests in `test_player.gd`.**
   - **U5**: in `test_debug_raid_keys_gated`, after the gate is on, send `debug_short_timer`
     and check `raid.time_left <= raid.debug_short_time` ("debug short-timer key works when
     the gate is on").
   - **U6** `embedded(p)` helper:
     - It builds a `PhysicsShapeQueryParameters2D` from the player's live collider shape at
       `p.global_transform * collider.position`, with mask `Layers.WORLD` and the player's RID
       excluded.
     - It returns true if `intersect_shape` hits anything.
     - It replaces all three `test_move(..., Vector2.ZERO)` checks, keeping `test_move` as an
       extra AND only if it adds signal.
     - A new `test_embed_helper_detects_overlap` places a player with its feet inside a solid
       tile (for example the level floor at row 67) and checks that `embedded(p)` is true, so
       the helper is proven able to fail.
   - **U7** `test_layers_from_constants`: a scene-instantiated player has
     `collision_layer == Layers.PLAYER` and `collision_mask == Layers.WORLD | Layers.PLATFORM`.
   - **U8** `test_crouched_ladder_top_climbs_down`. The fixture was validated during planning
     (§5):
     - Use ladder column 96, whose top (`T_LADDER_TOP`) is at row 44.
     - Set cell (96, 42) to `T_SOLID` and wait 3 physics frames so the collision rebuilds.
     - Teleport the player to `(96*T+8, 44*T-1)` with zero velocity and call `_set_crouch(true)`.
     - Wait 4 frames and check the control: the player is still crouched and not on the ladder.
     - Hold `move_down` for 20 frames, then check:
       - `on_ladder` is true;
       - `global_position.y > 44*T`;
       - the player is not crouching;
       - `not embedded(p)`.
     - Release, then teardown.
     - The existing `test_ladder_grab_needs_headroom` (the W case) stays unchanged and must pass.
7. **U9 in `test_raid.gd`** (`test_zone_progress_setter_redraws`). The headless draw signal was
   probed during planning (§5):
   - Use a closed `ExtractZone` (`setup(..., true)`) added to the tree and count its `draw`
     signal.
   - After 2 settle frames, 2 idle frames give 0 draws.
   - Setting `progress = 0.5` gives at least 1 draw after one frame.
   - Setting the same value again gives 0 draws.
   - Use `await`; the suite's `_initialize` may need to `await` this test.

## 4. Verification map

Run surface: **local only**. Evidence root: `test-results/`. Clear it entirely before capture (it
currently holds #19 and #12 evidence). Commit the evidence on `feat/11-cleanup`.

The full suite command is `TEST_CMD` from `hive.conf`: import, then all five suites, failing on
any `SCRIPT ERROR`, `Parse Error` or `FAIL:` line.

| Criterion | Command or action | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|
| AC-C build | `godot --headless --path . --import --quit` | exits 0; no `SCRIPT ERROR` or `Parse Error` | `test-results/build/output.txt` | after each deliverable | any script or scene change |
| AC-B and I1 to I5 | `godot --headless --path . -s tests/test_inventory.gd` | `inventory tests: N checks, 0 failed`, with N > 98 and U1 to U4 present | `test-results/inventory-unit/output.txt` | end of D1 | changes to `scripts/inventory/*` or `player.gd` `_sync_weight` |
| AC-B and I6, I8 to I11 | `godot --headless --path . -s tests/test_player.gd` | `player tests: N checks, 0 failed`, with N > 26; U5 to U8 present, and the U6 positive control passes | `test-results/player-unit/output.txt` | end of D2 | changes to `player.gd`, `player.tscn`, `layers.gd`, `debug.gd`, `raid.gd` or `hud.gd` |
| AC-B and I7 | `godot --headless --path . -s tests/test_raid.gd` | `raid tests: N checks, 0 failed`, with N > 21; U9 present | `test-results/raid-unit/output.txt` | end of D2 | changes to `extract_zone.gd` or `raid.gd` |
| AC-A (no regression), I6 | `TEST_CMD` (all five suites, including fog and level, which use the moved layer constants) | exit 0; fog 79/0, level 8/0, the rest as above | `test-results/test-cmd/output.txt` | end of D2, and again at final verification | any change |
| AC-C smoke | `godot --headless --path . --quit-after 300` | exit 0; no `SCRIPT ERROR` | `test-results/smoke/output.txt` | end of D2 | any change |
| I6 and I10 complete | `grep -rn "LAYER_WORLD\|LAYER_PLATFORM\|MASK_WORLD\|MASK_PLATFORMS\|debug_enabled" scripts tests scenes` | no output | recorded in the PR body and `test-results/test-cmd/` | end of D2 | renames |
| Release gate preserved (CLAUDE.md) | static: `Debug.enabled` defaults to `OS.is_debug_build()`, and every former gate site reads it | reviewer confirms | PR diff | review | `debug.gd` |

**Human-gated (optional, not blocking):**
- Prerequisite: the PR branch is checked out.
- Action: run `godot --path .`, crouch on a ladder top under a low ceiling and hold S. Also check
  that the extract bar still fills while you stand in a closed zone.
- Expected: the player climbs down, and the bar redraws.
- Post-check: none. U8 and U9 already prove both headlessly.

No external fixtures. The test fixtures are built in code and freed in teardown.

## 5. Candidate evidence from planning (reusable)

Environment: macOS, Godot 4.6.2.stable, worktree on `feat/11-cleanup` @ 178c7cc (unmodified). The
scratch scripts were not committed.

- **Baseline:** build and all five suites pass (counts in the header).
- **Reproductions** (scratch `repro11.gd`). Each one should flip once the fix lands. They are
  invalidated by any change to the code they exercise.

  | Repro | Observed on the baseline | What it shows |
  |---|---|---|
  | R1 | `changed` emits 2 on a self-merge to zero | I1 confirmed |
  | R2 | inside `src.changed` during `dst.place`, `owner_inventory` is null | mid-move emission; I2 confirmed |
  | R3 | `max_carry_kg = 0` with a pistol gives weight 0.0 | I3 confirmed |
  | R4 | a 0x0 def `place` returns true and is added to the items | I4 confirmed |
  | R5 | at ladder column 96, top row 44, with a ceiling at (96, 42), the player stays crouched and not on the ladder after 20 frames of S | I9 confirmed; validates the U8 fixture |

  R5 needs the ceiling to settle for 3 frames, and the player teleported 1 px above the platform
  with zero velocity. Otherwise the player stands before the collision rebuilds and falls
  through the one-way top.
- **Probe** (scratch `drawprobe.gd`). It is invalidated by a Godot version change.
  - **P1:** an idle closed `ExtractZone` emits `draw` 0 times over 2 frames.
  - **P2:** a progress change gives 1 draw. `draw` fires headless, so U9 is viable.
  - **P3:** `ClassDB.class_exists(&"Debug")` is false.

## 6. Coordination and hive notes

- **Touches** (post as a comment on #11, since the body has no Touches section):
  - `scripts/inventory/{inventory,item_def,item_stack}.gd`
  - `scripts/{player,layers,level,hud,debug}.gd`
  - `scripts/fog/line_of_sight.gd`
  - `scripts/raid/{extract_zone,raid}.gd`
  - `scenes/player.tscn`
  - `tests/test_{inventory,player,raid}.gd`
  - `test-results/`
- **In-flight overlap:** none of these tickets lists Touches, so this is not formally
  conflict-risk.
  - #5 (loot, claimed) will use `Inventory.auto_place` and `place`. Signatures do not change;
    only the emission order and count do.
  - #6 (mob, claimed) will likely use `Layers` and the debug gate. `Level.LAYER_*` and
    `Player.debug_enabled` are removed here, so whichever of #6 and #11 merges second rebases
    onto `Layers.*` and `Debug.enabled`.
  - #13 (queued) edits `player.gd` jump and ladder code near the lines I9 touches.
  - Mention all three in the PR body.
- **Hot file:** `project.godot` is not touched under the default D2.
- `docs/design.md`: no design decision changes (bug fixes and refactors only), so no update is
  needed.
- The PR is opened by `/atlas-implement` with `gh pr create --base main --head feat/11-cleanup`,
  with no self-merge (rule 12 reviewer gate).

## 7. Closeout (execution record)

- D1 inventory: 08655dc (worker: sonnet). D2 layers/zone/Debug/ladder: a2ee618 (worker: sonnet). Orchestrator fixes + evidence: see the commit after a2ee618.
- **Approved deviation (D2):** the bare `Debug` autoload identifier does not compile under `godot -s` (scripts are compiled
  via preload before autoloads register: "Identifier not found: Debug"), so game scripts and tests read the gate with
  `get_node("/root/Debug").enabled`. The autoload itself is registered as planned.
- Orchestrator fix: `_can_grab_ladder(down)` keeps the old result when the player can stand in place; the drop-room check
  is only a fallback, so a standing S-grab at a ladder top is never newly refused.
- Verification (local, macOS, Godot 4.6.2): build 0, smoke 0, TEST_CMD exit 0 — inventory 136, raid 24, fog 79, level 8,
  player 35 checks, 0 failed; rename grep empty. After merging main (19 suites): all 0 failed. Evidence in `test-results/cleanup-*`. Main-merge migrated new `Level.LAYER_*` / `Player.debug_enabled` uses (grenade, mob, main, tests); `Main.raid_guns` is static, so it reads the gate via `Engine.get_main_loop()`.
- **Review round 1 (PR #67):** owner addition "a gun item keeps its magazine count". `ItemStack.mag` (-1 = full) is
  written whenever the equipped gun's ammo changes and is read when a gun is (re)equipped, so stashing a gun in a crate and
  picking it back up no longer refills it (`test_stashed_gun_keeps_magazine`, which fails on the pre-fix code; see
  `test-results/cleanup-mag-red`). Not persisted in the profile save (a save-model change; follow-up if wanted).
  Advisories also fixed: a single `DebugGate.on()` reads the gate; `Layers.ENEMY` replaces the raw 8 in projectile and the
  mob/crawler/dummy scenes; `_collide_platforms()` replaces `set_collision_mask_value(2, ...)`; the evidence root was cleared.
