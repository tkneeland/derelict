# Technical plan: #175 periodic ~5 s freezes (render stall on a dual-GPU Mac)

Status: **rev 2**, red team run, findings addressed in section 10 (which overrides earlier sections where they differ).
Implementation of phase A needs no human input. Phase B (the renderer mitigation itself) is **gated on owner
evidence (H1)** and on an owner decision for some outcomes (§6).

Work package: `tkneeland/derelict#175` (p1, `bug`, `ready-for-agent`, assigned to tommykneeland). Prior PRs: #208
(phase split, `run=` tag, script log), #286 (`tests/soak_raid.gd`). Planning base: `origin/main` @ f766027. Branch
`fix/175-render-stall`, worktree `.claude/worktrees/175/derelict`. One repository, one deliverable chain, direct
checkout; no integration worktree. Phase A does not touch `project.godot` (HOT_FILE), so the ticket is not
`conflict-risk` unless phase B picks a `project.godot` change.

## 1. Intent and contract

The fixed contract is issue #175 (not restated): (1) reproduce, (2) make HitchLog name the cause of a freeze, (3) fix
it, with a capture showing no frame over 250 ms across a full raid. Evidence so far (issue comments):

- **E1 (render stall).** The owner's machine (MacBook Pro 2019, i7-9750H, Intel UHD 630 + AMD Radeon Pro 5300M with
  automatic graphics switching, macOS 15.7.7, built-in Retina) logged 8 `scene=Main` frames of 5.07 to 5.95 s in the
  2026-11-13 playtest, none preceded by a fresh event. A 600 s soak reproduced one: `frame=5423.9ms
  phases=[process=0.9, render=5400.0, os=0.1, physics=22.8]`, draw_calls 62, nodes and objects flat, on `ANGLE Metal
  Renderer: AMD Radeon Pro 5300M` (the game runs on the dGPU). Not reproduced on an M1 (single GPU) or on
  Windows/NVIDIA in about 2 h of soaks.
- **E2 (no-draw stalls).** In the same soak, after the 4th re-raid (t >= 485 s): fps exactly **145**, hitch lines with
  `render=0.0, os=0.0` and growing `process` stalls (311, 573, 1167, 1928 ms). The owner was probably using the laptop.
- **E3 (driver history).** `rendering/gl_compatibility/driver.macos="opengl3_angle"` was chosen in #19 because native
  OpenGL froze the game when its window moved to a secondary display.

### Working hypotheses

- **H-render (E1):** the 5 s stall is inside the GL driver / present path of ANGLE-on-Metal on the AMD dGPU of an
  auto-switching MacBook, not game code (render phase, no events, flat counters, constant draw calls, a regular 5-6 s
  length that looks like a driver timeout). Candidates to separate: vsync / drawable acquisition in ANGLE's Metal
  present, GPU switching, ANGLE vs native GL.
- **H-nodraw (E2):** the window could not draw (occluded / hidden behind other apps), so Godot skipped
  `RenderingServer.draw()` (no `frame_pre_draw`, hence render=0) and slept the low-processor delay each frame instead:
  `application/run/low_processor_mode_sleep_usec` is 6900 here (probe below), and 1e6 / 6900 = **144.9 fps**, an exact
  match for the reported 145. While occluded, macOS App Nap coalesces that sleep into 0.3-2 s naps, which land in
  HitchLogger's `process` phase because no draw signal closes it. If true, these are not player-visible freezes.

### Acceptance criteria used by this plan (derived from the contract, not new scope)

- **AC1 Self-describing hitches.** Every hitch line also carries the window state at the stall (focused, can_draw,
  window mode, current screen, screen refresh rate, vsync mode) and the frames drawn since the previous frame; every
  log gains one session line per process with the rendering driver, method, adapter name/vendor/type, API version and
  screen count. A hitch is classified as `render`, `no-draw`, `process`, `physics` or `os` by a pure function.
- **AC2 Soak reports them.** `tests/soak_raid.gd` prints the session line at start, tags every >250 ms frame with
  its class and window state, and splits the summary counts by class, so "over 250 ms while visible" is one number.
- **AC3 A/B switches.** The soak can run a mitigation candidate from the command line without editing
  `project.godot`: `--vsync=on|off` (off also caps `Engine.max_fps` to the screen refresh rate); the native driver
  uses the engine's own `--rendering-driver opengl3`.
- **AC4 Mitigation decided by evidence** (§6): the owner-machine matrix runs, and the decision table picks the
  mitigation; the fix ships with a full-raid capture with no visible frame over 250 ms on the owner's machine (the
  contract's item 3).
- **DoD:** D1 build, smoke and full `TEST_CMD` pass with no `SCRIPT ERROR|Parse Error|FAIL:`; D2 `docs/design.md`
  Hitch logger entry updated in the same PR (and the renderer line at §17-18 if phase B changes it); D3 evidence
  committed under `test-results/` (root cleared first); D4 all new logging stays behind the existing
  `OS.is_debug_build()` gate in `HitchLogger._ready`; D5 no gameplay, networking or authority change.

## 2. Decisions resolved in this plan

1. **No renderer change ships on today's evidence.** One reproduced stall cannot tell vsync, GPU switching and ANGLE
   apart, and E3 shows the obvious switch (native GL) has a known regression. Phase B picks the change from the matrix.
2. **H-nodraw gets a classification, not a fix.** A frame with `can_draw=0` (or no draw signal and 0 frames drawn) is
   `no-draw`: the player could not see it. It is still logged, but the soak summary and the 250 ms bar count only
   visible frames. Opting the game out of App Nap needs native code (`NSProcessInfo beginActivity`), which GDScript
   cannot do; a raid that keeps running while the window is hidden is a separate question (raids are live, #108) and
   becomes a follow-up ticket only if E2 is confirmed and the owner wants it.
3. **Window-state transitions are tracked inside HitchLogger**, not via `HitchLog.note()`, because the events ring is
   only filled with the debug gate on (`docs/design.md` Hitch logger). HitchLogger samples `window_can_draw()` and
   `window_is_focused()` each frame (two cheap calls, debug builds only) and remembers the last change and its age,
   so a hitch shows `win_change=hidden@1200ms` etc.
4. **Matrix runs are 1800 s each.** The soak saw 1 stall in 600 s (about 0.1/min); a clean 600 s run would still
   happen by chance about 37% of the time. At 1800 s that drops to about 5%. The baseline goes first, on the same
   day, to re-measure the rate.
5. **Phase A lands as its own PR** (Refs #175, not Closes) so the owner can run the matrix on main; phase B is a second
   PR on a fresh branch that Closes #175.

## 3. Affected areas and interfaces

- `scripts/debug/hitch_logger.gd` (HitchLogger, autoload `HitchWatch`): new static `session_line()`,
  `window_state()` -> Dictionary, `classify(phases: Dictionary, win: Dictionary) -> String`; `record_frame(ms, phases
  := {}, win := {})` gains an optional third argument (existing callers and tests keep working); one session line
  written lazily before the first hitch line of each process. Line format becomes
  `... phases=[...] win=[focus=1 draw=1 mode=windowed screen=0 hz=60 vsync=1 drawn=1 change=<kind>@<ms>ago]
  class=<class> mon=[...] events=[...]` (new fields inserted before `mon=` so existing parsers that read `phases=[`
  and `events=[` still work).
- `tests/soak_raid.gd`: prints the session line, uses `classify()` for each big frame, prints the window state, and
  splits the summary (`over 250ms: N (visible N: render N, process N, ...; no-draw N)`); new `--vsync=` flag.
- `tests/test_hitch.gd`: new headless checks (below).
- `docs/design.md`: Hitch logger entry (format, session line, classes, soak flags).
- Phase B only, depending on §6: `project.godot` (HOT_FILE), `scripts/settings.gd`, `docs/design.md` line 17-18.
- No domain-term change; no networking, loot, damage or extraction code.

## 4. Ordered steps

Phase A (no human input):

1. **Red test first** in `tests/test_hitch.gd` (headless): `session_line()` contains `driver=`, `method=`,
   `adapter=`, `screens=`; `record_frame(450.0, phases, win)` writes `win=[` and `class=` before `mon=[`;
   `classify()` table: render-dominant + draw=1 -> `render`; render 0 + draw=0 -> `no-draw`; render 0 + drawn=0 ->
   `no-draw`; process-dominant + draw=1 -> `process`; physics and os likewise; empty phases -> `unknown`; the
   session line is written once per log file per process (two hitches, one session line); `record_frame` with two
   arguments still works (back-compat). Windowed run additionally: `window_state()` reports `draw=1` and `hz>0`.
2. Implement the HitchLogger changes (§3) until step 1 is green headless and windowed.
3. `tests/soak_raid.gd`: session line, classes, split summary, `--vsync=on|off` (`DisplayServer.window_set_vsync_mode`
   plus `Engine.max_fps = round(screen_get_refresh_rate())` for off, restored at finish). Update its header comment
   with the matrix commands.
4. `docs/design.md` Hitch logger entry; evidence (§5); PR "Refs #175" with the owner's matrix commands in the body.

Phase B (gated on H1, then on the owner decision where §6 says so): implement the chosen row of §6, re-run the
owner-machine full-raid capture, PR "Closes #175".

## 5. Verification map

Run surface: **local only**. Proof root `test-results/` (clear it first, per `testing.md`); evidence dir
`test-results/render-stall/`.

| Criterion | Command / action | Real dependency | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| D1 build | `godot --headless --path . --import --quit` | Godot 4.6.2 | rc 0, no parse errors | `render-stall/build.txt` | after step 2 | any script change |
| AC1 headless | `godot --headless --path . -s tests/test_hitch.gd` | Godot headless | red at step 1, then `hitch tests: 0 failed` | `render-stall/test_hitch_headless.txt` | step 1 (red), step 2 (green) | hitch_logger.gd or test change |
| AC1 windowed | `godot --path . -s tests/test_hitch.gd` | macOS window, ANGLE Metal | 0 failed; render/os phase checks run; `draw=1` | `render-stall/test_hitch_windowed.txt` | step 2 | same |
| AC2/AC3 soak smoke | `godot --path . -s tests/soak_raid.gd -- --seconds=90 --cycle=30` and again with `--vsync=off` | macOS window | session line printed; summary has the class split; `--vsync=off` run prints `vsync=0` and fps capped near the refresh rate | `render-stall/soak_smoke_{on,off}.txt` | step 3 | soak_raid.gd or hitch_logger.gd change |
| AC2 no-draw class (best effort on M1) | soak smoke with the window covered by another full-screen app for 30 s | macOS window | if `can_draw` goes 0, those frames are `no-draw` and excluded from the visible count; if the M1 never reports 0 (see candidate evidence), record that and rely on the step-1 unit table | `render-stall/soak_occluded.txt` | step 3 | same |
| D1 smoke | `godot --headless --path . --quit-after 300` | Godot headless | no script errors | `render-stall/smoke.txt` | before PR | any change |
| D1 suite | `bash tests/run_all.sh` | Godot headless | rc 0, grep-clean | `render-stall/suite.txt` | before PR | any change |
| D4 gate | `grep -n "is_debug_build" scripts/debug/hitch_logger.gd` + review | n/a | new per-frame sampling only runs when `_ready` did not disable processing | PR description | step 2 | hitch_logger.gd change |
| AC4 / H1 | owner matrix (§6) | owner's MacBook Pro | see §6 | owner-attached outputs, copied to `test-results/render-stall/owner/` | after phase A merges | any renderer, driver or vsync change |
| AC4 full raid | owner: `godot --path . -s tests/soak_raid.gd -- --seconds=1800 [chosen flags]` on the fix | owner's MacBook Pro | 0 visible frames over 250 ms (no-draw frames reported, not counted) | `test-results/render-stall/owner/fix.txt` | phase B | any phase B change |

### Candidate evidence gathered during planning (reusable)

- **API probe** (M1, macOS 26.6.2, Godot 4.6.2.stable.official.71f334935, worktree at f766027): `ClassDB` has
  `DisplayServer.window_can_draw / window_is_focused / window_get_mode / window_get_current_screen /
  window_get_vsync_mode / screen_get_refresh_rate / get_screen_count`, `RenderingServer.get_video_adapter_name /
  _vendor / _type / _api_version / get_current_rendering_driver_name / get_current_rendering_method`,
  `Engine.get_frames_drawn`. Windowed: `driver=opengl3_angle adapter=ANGLE (Apple, ANGLE Metal Renderer: Apple M1,
  ...) vsync=1 can_draw=true`; `OS.low_processor_usage_mode_sleep_usec=6900`, `Engine.max_fps=0`. Note:
  `get_current_rendering_driver_name` is on RenderingServer, not OS. Invalidated by: a Godot version change.
- **Minimize probe** (same env): minimizing the window with `window_set_mode(MINIMIZED)` left `window_can_draw()`
  true and drawing continued at 120 fps for 6 s. So on macOS `can_draw` is not tied to the minimized mode; occlusion is
  the remaining path (E2), and it cannot be forced from a script. Implementation must not assume minimize reproduces
  E2. Invalidated by: Godot or macOS version change.
- **Baseline**: `godot --headless --path . -s tests/test_hitch.gd` -> `hitch tests: 0 failed` before any change.

## 6. Human gate H1: owner-machine matrix, then the decision table

Prerequisite: phase A merged to main; the owner's MacBook Pro on AC power, built-in display only, no test suite
running, nothing else in front of the game window (the logger will show it if not). Owner action (zero-token shell;
about 2 h unattended, one run at a time):

```
godot --path . -s tests/soak_raid.gd -- --seconds=1800 --out=user://m0.txt </dev/null >~/m0.txt 2>&1   # V0 baseline
godot --path . -s tests/soak_raid.gd -- --seconds=1800 --vsync=off </dev/null >~/m1.txt 2>&1             # V1 vsync off
godot --path . --rendering-driver opengl3 -s tests/soak_raid.gd -- --seconds=1800 </dev/null >~/m2.txt 2>&1  # V2 native GL
# V3: System Settings > Battery > Options: turn off automatic graphics switching, then re-run V0 as ~/m3.txt
```

Post-action check: each output starts with a session line naming the adapter and ends with the class split. Attach
the four files to #175. A run whose window state shows `focus=0` or `draw=0` for long stretches is re-run.

Decision table (visible `render`-class frames over 1 s):

| V0 | V1 vsync off | V2 native GL | V3 no switching | Phase B mitigation |
|---|---|---|---|---|
| stalls | clean | any | any | macOS + ANGLE only: vsync off with `max_fps` = screen refresh at startup, behind a Settings toggle defaulting on for macOS; design.md updated. Agent can implement; owner playtests tearing. |
| stalls | stalls | clean | any | Native GL avoids it, but #19 says native GL froze on a secondary display. **Owner decision**: switch `driver.macos` (HOT_FILE, conflict-risk), or add a renderer choice written to `override.cfg`. |
| stalls | stalls | stalls | clean | GPU switching. No in-engine fix (ANGLE picks the high-power GPU itself). Document in design.md as a known platform issue; **owner decides** whether to close #175 or raise it upstream (Godot/ANGLE) with the logs. |
| stalls | stalls | stalls | stalls | No mitigation found; file upstream with the session lines and phases; #175 stays open. |
| clean | n/a | n/a | n/a | Rate too low to judge; re-run V0 for 3600 s before deciding. |

E2 confirmation: if V0-V3 show `no-draw` frames only while `focus=0` or `draw=0`, H-nodraw is confirmed and no fix is
needed for it; otherwise the stalls with `draw=1, render=0` become a new hypothesis and are reported on #175.

## 7. Scope

In: `scripts/debug/hitch_logger.gd`, `tests/test_hitch.gd`, `tests/soak_raid.gd`, `docs/design.md` (Hitch logger
entry), `docs/plans/175-render-stall.md`, `test-results/render-stall/`. Phase B adds only what its §6 row names.

Out: `project.godot` in phase A; `tests/perf_raid.gd`; HitchLog event notes; any gameplay, mob, level, networking or
save code; an App Nap opt-out (native code); vsync settings UI unless §6 row 1 is chosen.

## 8. Risks

- Per-frame sampling cost: two DisplayServer calls per frame in debug builds only; measured in the soak smoke (avg
  frame must not move by more than noise, about 0.1 ms).
- The owner may use the laptop during the matrix: the per-hitch window state makes that visible, and the decision
  table counts visible frames only.
- `--vsync=off` changes frame pacing; the cap to the refresh rate keeps the soak's load comparable to V0.
- `classify()` is a heuristic over wall-clock phases; the raw phases stay in the line so a human can overrule it.

## 9. Red-team record

Run (2 blocking, 5 warnings, 5 minors). All addressed in section 10.

## 10. Rev 2 amendments (red-team response; overrides earlier sections)

- **B1 phases source.** HitchLogger exposes `last_frame() -> Dictionary {ms, phases, win, class}`, set in
  `_on_process_frame` before `_spent.fill(0)` (for every frame, not only hitches). `tests/soak_raid.gd` reads it from
  its own `process_frame` listener (connected after HitchWatch) and never calls `phase_ms()`. Step-1 test: a listener
  connected after HitchWatch's reads a non-zero render phase on a windowed run (headless: a fake-time injection test
  that `last_frame()` is populated before the reset).
- **B2 vsync diagnostic.** `--vsync=off` takes an optional `--maxfps=N` (default 0 = uncapped; the matrix uses
  uncapped). Smoke: `--vsync=on` vs `--vsync=off --maxfps=0` runs; the summary prints the average fps of each and the
  off run must be clearly above the refresh rate (evidence kept). The soak prints the vsync mode it read back after
  setting it.
- **W1** V0 must show at least 3 visible `render`-class frames over 1 s before any variant counts as clean; fewer: re-run
  V0 at 3600 s. **W2** V2's session-line `adapter=` must match V0's, else the result is recorded as confounded.
  **W3** On `DisplayServer.get_name() == "headless"`, `classify()` never returns `no-draw`; it uses the dominant phase
  (process on headless), tested. **W4** `no-draw` frames are reported separately but excluded from the 250 ms bar only
  after the owner approves on #175 that E2 is confirmed; until then the soak prints both totals ("all over 250 ms" and
  "visible over 250 ms") and the PR states E2 is unconfirmed. **W5** `unknown` counts as visible.
- **Minors.** All matrix commands use the same `--out=user://mN.txt` form. The covered-window check is BLOCKED (needs a
  human), recorded as such. Phase B re-captures its own evidence. Phase B row 1 (vsync off) is flagged for the owner to
  decide whether to gate by adapter (single-GPU Macs never stalled). The session line is written once per log path per
  process; deleting the log mid-process does not write another (documented in design.md).
- **Evidence dir** (lead instruction, overrides section 5): `test-results/freeze175-render/`; the proof root is not
  cleared (other work packages own other folders); `test-results/.gdignore` stays.
