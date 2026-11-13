# Technical plan: #13 Movement/shooting polish from the PR #7 review

Status: APPROVED rev 1 (by /atlas-implement invocation); implemented. After merging #11, D4 lives in `scripts/dummy.gd` (`Layers.WORLD | Layers.PLATFORM`) since the scene no longer sets masks. Review follow-up: an S grab of a ladder top clears the ladder jump buffer. Red-team: not required (p3; no `project.godot` edit, so not conflict-risk;
no networking, authority or save-data change).

Work package: `tkneeland/derelict#13` (p3, `ready-for-agent`, five deliverables, so `/atlas-plan` per hive rule 14).

Planning base: `origin/main` @ 429004d, branch `feat/13-movement-polish`. Single repository, one PR.

## 1. Intent and contract

The fixed contract is issue #13 (not restated). Its five items are treated as AC1–AC5, plus the issue's
"build and smoke pass". DoD from repository policy:

- Build, smoke and every `tests/test_*.gd` suite pass (Godot exits 0 on parse errors, so outputs are grepped).
- `docs/design.md` records the gameplay rules changed here, in the same PR.
- Evidence committed under `test-results/`.
- No debug-only inputs are added.

Line numbers in the issue refer to PR #7. Today they are: buffered jump `scripts/player.gd:308-324`, ladder jump
`scripts/player.gd:362`, projectile ray `scripts/projectile.gd:46`.

## 2. Decisions (made here, within the issue's stated options)

- **D1 (AC1). A buffered jump is a full jump.** At take-off set `_jumping = _jump_held()` instead of `true`, so the
  release cut applies only to a key still held at take-off and released later. A key already released when the
  buffered jump fires gives the full jump. The held-jump path is unchanged, so the `#58` measured jump heights
  (`tests/test_level.gd`) must not move.
- **D2 (AC2). Ladder jump-off is buffered, by the Space key only.** A second timer `_ladder_jump_buffer` is set by
  `Input.is_action_just_pressed("jump")` (not `move_up`, which climbs) in `_tick_timers`, decays like
  `_jump_buffer`, and is checked in `_ladder_physics` in place of the `just_pressed` test. Rule: **one press feeds one
  jump.** Every jump (ground/coyote jump, ladder jump) and the S+Space drop-through clear both buffers. Effect: Space
  pressed up to `jump_buffer_time` (0.12 s) before grabbing a ladder, or on the grab frame itself (today lost, since
  the grab returns before input is read), jumps off on the first ladder frame. The ladder jump also uses D1:
  `_jumping = _jump_held()`.
- **D3 (AC3). Shots from inside a body hit it.** `q.hit_from_inside = true` on the projectile ray. An inside hit
  reports a zero normal, so the projectile substitutes `-velocity.normalized()` for a zero normal before calling
  `Fx.spark` and `Sfx.play_at` (otherwise the spark particles have zero velocity). `fx.gd` is not changed.
  Safe by construction: the shooter is excluded by RID, dead mobs set `collision_layer = 0`, and every later ray step
  starts where the previous one ended in open space.
- **D4 (AC4). Dummy masks world + platforms.** `scenes/dummy.tscn` `collision_mask = 3`, matching `mob.tscn` and
  `crawler.tscn`.
- **D5 (AC5). Camera follow moves to physics; physics interpolation is not enabled.** The issue allows either.
  Enabling `physics/common/physics_interpolation` edits `project.godot`, a hive `HOT_FILE`, which would make this
  ticket conflict-risk, and would touch every moving node (teleport resets for bullets, fog sampling). Instead
  `GameCamera` follows in `_physics_process` and sets `process_callback = CAMERA2D_PROCESS_PHYSICS`, so camera,
  player and bullets all step on the same tick and nothing judders relative to the view. Residual: on a high-refresh
  display the whole view steps at the physics rate. Physics interpolation stays a possible follow-up ticket (would be
  conflict-risk); file it only if the human playtest (H1) still reports judder.

## 3. Affected areas and interfaces

- `scripts/player.gd`: `_tick_timers`, `_normal_physics` (jump block, drop-through), `_ladder_physics`; one new
  private var `_ladder_jump_buffer`. No public API change.
- `scripts/projectile.gd`: `_physics_process` ray query and hit normal. No API change.
- `scenes/dummy.tscn`: one property.
- `scripts/game_camera.gd`: `_process` becomes `_physics_process`; `_ready` sets `process_callback`. Public API
  (`add_shake`, `current_shake`) unchanged.
- `tests/test_player.gd`: new tests (section 5).
- `docs/design.md`: Movement and combat section, two lines (section 4, step 6).
- Server authority: unchanged; all of this is the local simulation already in place.

Explicit exclusions: `project.godot`, `scripts/fx.gd`, `scripts/fog/*`, mob/crawler AI, jump tunables.

## 4. Ordered steps

1. **D1 + D2** in `player.gd`. Add `_ladder_jump_buffer`; set and decay it in `_tick_timers`; clear both buffers in
   the ground jump, drop-through and ladder jump; ladder jump fires on `_ladder_jump_buffer > 0.0`; both jumps set
   `_jumping = _jump_held()`.
2. **D3** in `projectile.gd`.
3. **D4** in `dummy.tscn`.
4. **D5** in `game_camera.gd`.
5. Tests T1–T8 in `tests/test_player.gd`, registered in `_initialize`, using its `make_world`, `frames`, `teardown`
   helpers (extend `teardown` to release `jump`).
6. `docs/design.md`, Movement and combat, after the **Jump** bullet:
   "**Jump input** (#13): a jump buffered before landing (0.12 s) is always a full jump, even if the key was released
   before landing; Space pressed up to 0.12 s before grabbing a ladder jumps off it at once; one press feeds one
   jump." And under the **Guns** bullet or combat prose: "A shot fired from inside a body (the shooter standing in an
   enemy) hits that body (#13)."
7. Full verification (section 6) and evidence.

Steps 1–4 are independent; one worker can do all of it in order. Suggested delegation: one cheap worker for steps
1–7; the orchestrator reviews D2's buffer clearing and the test fixtures.

## 5. Tests (all in `tests/test_player.gd`, real Level + Player under the physics loop)

Fixtures: ground-storey ladder at `LADDER_COL` 96 (rows 44..65, floor top row 66); free-standing one-way platform
`_platform(10, 19, 9)` (row 19, columns 10–18) with air beneath it. No new fixtures in `level.gd`.

- **T1 (AC1)** buffered jump released before landing: drop the player from 3 tiles above the floor in open ground,
  press and release `jump` 2 frames before landing (within 0.12 s), record the apex. Control A: a jump held from
  the ground. Control B: a jump released on frame 2 after take-off. Expect apex(T1) within 2 px of apex(A) and
  clearly above apex(B). Fails today (T1 ~ B).
- **T2 (AC1 regression)** held jump apex unchanged: covered by control A matching `test_level.gd` empty-bag 76.9 px
  within its margin, plus `tests/test_level.gd` passing.
- **T3 (AC2)** buffered ladder jump: player falling in the ladder column from row 48 with no input for 8 frames
  (coyote expired), press `jump`, 2 frames later hold `move_up` to grab. Expect within 3 frames: `on_ladder` false
  and `velocity.y < 0`. Fails today (stays on the ladder).
- **T4 (AC2 control)** stale press: same, but 10 frames (> 0.12 s) between `jump` and `move_up`. Expect it stays on
  the ladder.
- **T5 (AC2, one press one jump)** at the ladder foot, press `jump` then hold `move_up` 2 frames later. The ground
  jump fires; when the rising player grabs the ladder it must stay on it (no second jump from the same press).
- **T6 (AC3)** shot from inside: spawn a Dummy (`scenes/dummy.tscn`) at the player's feet so the shoulder is inside
  its 12x30 box; `Projectile.setup(shoulder, muzzle, Vector2.RIGHT * 900, 10, [player RID])` (as `player.gd` does);
  after 2 physics frames expect the dummy's `hp` lowered by 10. Fails today. Control: a dummy 64 px away in the line
  of fire is also hit (outside hits unchanged).
- **T7 (AC4)** dummy on a one-way platform: spawn a Dummy with feet on the platform top (row 19, column 14) and wait
  30 frames. Expect `is_on_floor()` and feet y within 1 px of `19 * T`. Fails today (falls through).
- **T8 (AC5)** camera follows on the physics tick: a `GameCamera` with `target_path` to the player. Expect
  `process_callback == Camera2D.CAMERA2D_PROCESS_PHYSICS`; with `set_physics_process(false)` the camera does not move
  over 5 process frames after the player is moved 100 px; after re-enabling, it moves toward the player within 2
  physics frames.

## 6. Verification map

All local, headless, run from the repo root with `</dev/null`, output to a file, then
`grep -E 'SCRIPT ERROR|Parse Error|FAIL:'` must find nothing and the exit code must be 0. Evidence root
`test-results/` is cleared first; each run's output goes to `test-results/<name>/output.txt` and is committed.

| Check | Covers | Command | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| build | DoD | `godot --headless --path . --import --quit` | no errors | `test-results/build/output.txt` | after step 1 | any script edit |
| player suite | AC1–AC5 (T1–T8) | `godot --headless --path . -s tests/test_player.gd` | `0 failed`, all T checks present | `test-results/test_player/output.txt` | after step 5 | edits to player.gd, projectile.gd, dummy.tscn, game_camera.gd, the test |
| level suite | AC1 regression (jump heights) | `godot --headless --path . -s tests/test_level.gd` | `0 failed` | `test-results/test_level/output.txt` | after step 1 | player.gd jump edits |
| fog suite | AC5 regression (U12 moving camera, view rect margin) | `godot --headless --path . -s tests/test_fog.gd` | `0 failed` | `test-results/test_fog/output.txt` | after step 4 | game_camera.gd, dummy.tscn |
| all other suites | DoD regression (feedback, grenades, sfx, mob, crawler, dark, etc.) | `for t in tests/test_*.gd; do godot --headless --path . -s $t ...; done` | each `0 failed`, exit 0 | `test-results/<suite>/output.txt` | before PR | any change |
| smoke | DoD | `godot --headless --path . --quit-after 300` | no script errors | `test-results/smoke/output.txt` | before PR | any change |

Candidate evidence from planning (base 429004d, Godot 4.6.2.stable, macOS, headless): build clean;
`test_player.gd` 26 checks 0 failed; `test_fog.gd` 79 checks 0 failed; `test_feedback.gd` 33 checks 0 failed.
This is the pre-change baseline only; every row above must be re-run after the change.

Real dependencies: the real Godot physics server and the real `Level` tile map; no external services, accounts or
seed data. Fixtures are created per test under a fresh root and freed in `teardown`.

## 7. Human-gated criterion

- **H1 (AC5 feel).** Prerequisite: PR branch checked out, a display above 60 Hz (or Godot run with
  `--max-fps 144` and vsync off). Action: `godot --path .`, run and jump while firing the SMG across the screen.
  Expected: no bullet or camera judder relative to the player. Post-check: the owner notes the result on the PR; if
  judder remains, file the physics-interpolation follow-up (conflict-risk). Not a merge blocker for the automated
  gate; it is the owner's playtest at human review.

## 8. Risks

- D5 moves when the canvas transform updates. Fog U12 checks that the rendered canvas never leaves the classified
  view rect; its 32 px margin was sized for one frame of camera motion and still covers one physics tick. If U12
  fails, do not widen the margin silently; record a `[SCOPE CHANGE]`.
- T6 relies on `hit_from_inside` with Godot 4.6 rectangle shapes reporting the hit at the ray origin; if the
  reported normal is not zero, the fallback in D3 is simply unused.
- Any existing test that spawns a Dummy over a one-way platform and relied on it falling through will change; the
  full suite run catches it.

## 9. Touches

`scripts/player.gd`, `scripts/projectile.gd`, `scripts/game_camera.gd`, `scenes/dummy.tscn`, `tests/test_player.gd`,
`docs/design.md`, `docs/plans/13-movement-polish.md`, `test-results/`.
