# Technical plan: #59 Weapon bar HUD and mouse-wheel switching

Status: rev 2 (red-team cycle 1 PASS with W1–W4, M1–M3; all applied in rev 2, see §10). Approved for
implementation under the owner's delegated autonomy for this account.

Work package: `tkneeland/derelict#59` (p1, `ready-for-agent`, claimed by tommykneeland).
Source: owner playtest 2026-11-12, "idk how to equip different guns that i possess."

Planning base: `origin/main` @ dae08d2 (after #60 keys, #42 grenades, #47 mid-raid equip). Branch
`feat/59-weapon-bar`. Open PRs touching nearby files: #63 (one line in `StashScreen._ready`, a
`docs/design.md` paragraph) and #62 (loot panel, `main.gd`, `project.godot`, `docs/design.md`). Neither
touches `player.gd` or `hud.gd`. Expect a trivial rebase on `docs/design.md` / `stash_screen.gd`;
rebase onto `origin/main` before opening the PR. No integration worktree is needed.

## 1. Intent and contract

The fixed contract is issue #59 (not restated here). This plan says how to build it. Criteria:

- **AC1 Weapon bar**: bottom-centre HUD bar, one cell per slot (`Player.MAX_SLOTS` = 3), each with
  its key number, the gun's short name and its magazine; the current gun highlighted; empty slots
  dimmed.
- **AC2 Switching**: the mouse wheel cycles through held guns; keys 1, 2, 3 keep working.
- **AC3 Stash hint**: the stash screen shows "Guns in your loadout are the guns you raid with."
- **AC4 Tests**: the wheel cycles and wraps, skipping empty slots, and the bar text matches
  `Player.guns`.
- **DoD (repository policy)**:
  - D1 build, smoke and every headless suite pass (grep clean of `SCRIPT ERROR|Parse Error|FAIL:`).
  - D2 `docs/design.md` records the decisions below in the same PR.
  - D3 evidence committed under `test-results/` (root cleared first).
  - D4 no debug-only input or hint added outside `OS.is_debug_build()` (the wheel and bar are real
    features, not debug).
  - D5 the HUD stays presentation-only; switching stays in the `Player` simulation.

## 2. Approach

### 2.1 Slot model (unchanged, used as is)

`Player.guns` is compact: held guns occupy indices `0 .. guns.size()-1` in registry order
(pistol, smg, rifle), and `slot` indexes into it. "Empty slots" are therefore exactly the indices
`guns.size() .. MAX_SLOTS-1`. Key `N` selects index `N-1` (existing `select_slot`, which is a no-op
for an index ≥ `guns.size()`). The bar's cell `i` shows `guns[i]` under key number `i+1`, so the key
number on a cell is always the key that selects it.

### 2.2 Wheel switching (Player, simulation side)

New public method:

```gdscript
## Mouse wheel (#59): step to the next (dir = 1) or previous (dir = -1) held gun, wrapping and skipping
## empty slots. Same rules as select_slot (switch time, cancels a reload). No-op with fewer than two guns.
func cycle_slot(dir: int) -> void:
	if guns.size() < 2 or dir == 0:
		return
	select_slot(posmod(slot + signi(dir), guns.size()))
```

Because the array is compact, `posmod(.., guns.size())` never lands on an empty slot: from the last
held gun it wraps to slot 0, from slot 0 backwards it wraps to the last held gun.

Input: `Player._unhandled_input` gains, before the `weapon_N` loop:

```gdscript
var mb := event as InputEventMouseButton
if mb != null and mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_DOWN or mb.button_index == MOUSE_BUTTON_WHEEL_UP):
	var now := Time.get_ticks_msec()
	if now - _last_wheel_msec >= WHEEL_REPEAT_MSEC:
		_last_wheel_msec = now
		cycle_slot(1 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
	get_viewport().set_input_as_handled()
	return
```

- Wheel **down = next** slot, wheel **up = previous** (shooter convention).
- `WHEEL_REPEAT_MSEC := 80` (const): a free-spinning wheel can emit a burst of events; steps closer
  than 80 ms are dropped so one flick does not spin past the wanted gun. `_last_wheel_msec` starts at
  `-WHEEL_REPEAT_MSEC` so the first event always counts.
- **Trackpad (red-team W3):** Godot's macOS backend may deliver two-finger scrolling as
  `InputEventPanGesture` rather than wheel buttons. The same branch also accepts a pan gesture:
  `_pan_accum += pg.delta.y`; when `absf(_pan_accum) >= PAN_STEP` (const `1.0`, tunable at the human
  gate) it steps once (`+1` for positive y = scrolling down, `-1` otherwise), resets `_pan_accum` to 0,
  and the 80 ms filter applies to it too. Both paths go through one private `_wheel_step(dir)`.
- Raw `InputEventMouseButton` instead of new input actions, so `project.godot` (a hive HOT_FILE) is
  not edited and the ticket stays non-conflict-risk. Rebinding the wheel is out of scope.
- Not gated on mouse capture, matching keys 1-3 today. **While the loot panel (or the #62 bag view)
  is open the wheel does not switch** (red-team W2): `LootPanel` is full-rect and
  `MOUSE_FILTER_STOP` while visible, so it consumes every wheel event in the GUI pass. This is accepted
  as the rule (the wheel is free for the panel), recorded in `docs/design.md`, and checked by V3d. Keys
  1-3 still switch while it is open. All other full-screen HUD controls are
  `MOUSE_FILTER_IGNORE` (Crosshair, Minimap, and the new bar), so wheel events reach the player in a
  raid — proved by V3 through the real input pipeline.

### 2.3 Weapon bar (HUD, presentation only)

New `scripts/hud/weapon_bar.gd`, `class_name WeaponBar extends Control`, created in `hud.gd` `_ready`
(when `_player` is non-null) and moved just below the Crosshair (`move_child(bar, _crosshair.get_index())`),
like the vignette and raid panel. Full-rect anchors, `MOUSE_FILTER_IGNORE`; `queue_redraw()` each
`_process`. It reads only `Player.guns`, `Player.slot`, `Player.MAX_SLOTS` and the new read-only
`Player.mag(i)`; it changes nothing.

Player accessor (new):

```gdscript
## Rounds in slot i's magazine (0 for an empty slot). Read-only view for the HUD weapon bar (#59).
func mag(i: int) -> int:
	return _mags[i] if i >= 0 and i < _mags.size() else 0
```

Pure, testable text/state functions (the draw uses exactly these):

```gdscript
const CELL := Vector2(60, 14)
const GAP := 4.0
const BOTTOM := 6.0 # px from the screen's bottom edge
static func slot_text(p: Player, i: int) -> String
	# held:  "%d %s %d/%d" % [i + 1, short_name(gun), p.mag(i), gun.magazine_size]   e.g. "1 PST 12/12"
	# empty: "%d -" % (i + 1)                                                        e.g. "3 -"
static func short_name(g: GunDef) -> String
	# LootPanel.SHORT.get(g.id, g.name.left(3).to_upper())  -> PST / SMG / RFL (same names as the loot grid)
static func cell_rect(i: int, vp: Vector2) -> Rect2
	# MAX_SLOTS cells centred horizontally, bottom edge BOTTOM px above the viewport bottom
```

Drawing per cell `i` (fallback font, size 8, 1 px outline like the rest of the HUD):

| State | Background | Border | Text colour |
|---|---|---|---|
| current (`i == p.slot` and held) | `Color(0.1, 0.12, 0.16, 0.85)` | 1 px `Color(1, 0.85, 0.35)` (amber highlight) | white |
| held, not current | `Color(0.05, 0.06, 0.08, 0.6)` | 1 px `Color(0.55, 0.6, 0.7, 0.8)` | `Color(0.85, 0.9, 1)` |
| empty | `Color(0.05, 0.06, 0.08, 0.3)` | 1 px `Color(0.4, 0.42, 0.48, 0.35)` | `Color(0.6, 0.62, 0.68, 0.45)` (dimmed) |

A static `slot_state(p, i) -> int` returns `CURRENT`, `HELD` or `EMPTY` (enum) so tests can check the
highlight/dim rule without pixels. With no guns every cell is EMPTY. Mid-reload the current cell keeps
showing the number in the magazine (the crosshair ring and top-left label already say RELOADING).

Layout at 640x360: 3 cells of 60x14 + 2 gaps of 4 = 188 px wide, x 226–414, y 340–354. It does not
overlap the extract progress bar (y 300–306 plus its label above), the minimap (top right), the raid
timer (top right) or the top-left HUD label. The loot panel is moved below the Crosshair after the
bar exists, so an open loot panel draws over the bar.

The existing top-left gun text (`PISTOL 12/12  [ammo 60]`, `NO GUN`) stays: it carries the reserve
count, and `test_equip` checks it.

### 2.4 Stash screen hint

`StashScreen` gains `const LOADOUT_HINT := "Guns in your loadout are the guns you raid with."` and a
label created by the existing `_label()` helper at `Vector2(124, 326)`, right of the Start Raid button
(button 16–116 x, 320–344 y). Colour `Color(0.6, 0.65, 0.7)` like the help line. It is stored in a
member `_hint: Label` so tests can find it. Stash grid ends at y 200, loadout at y 160, pouch at
y 230, notice at y 250, so nothing overlaps.

### 2.5 Alternatives considered

- **Input actions `weapon_next` / `weapon_prev` in `project.godot`**: rebindable, but edits a HOT_FILE
  (conflict-risk, and #62 is editing it now). Rejected for this ticket; can be a later rebinding ticket.
- **Bar as a node in `main.tscn`**: rejected; HUD additions are built in code (minimap, raid panel,
  vignette) so `main.tscn` stays untouched.
- **Fixed slot positions with gaps (a slot per gun type)**: would change `Player.guns` semantics and
  every #47 test. Rejected; the compact array already gives "skip empty slots" for free.
- **No wheel debounce**: simpler, but a free-spinning wheel emits bursts. Kept the 80 ms filter.

## 3. Decisions (recorded in docs/design.md)

1. Wheel down = next held gun, wheel up = previous (a trackpad two-finger scroll does the same); wraps;
   at most one step per 80 ms; same switch rules as keys (0.3 s, blocks firing, cancels a reload);
   no-op with fewer than two guns; the wheel does not switch while the loot/bag panel is open (keys do).
2. Weapon bar: bottom centre, one cell per slot `N SHORT mag/size`, amber border on the gun in hand,
   empty slots dimmed and shown as `N -`. Short names match the loot grid (PST, SMG, RFL).
3. Stash hint text as in AC3, beside Start Raid.

## 4. Affected areas and interfaces

| File | Change |
|---|---|
| `scripts/player.gd` | `cycle_slot(dir)`, `mag(i)`, `WHEEL_REPEAT_MSEC`, `PAN_STEP`, `_last_wheel_msec`, `_pan_accum`, `_wheel_step(dir)`, wheel and pan-gesture branch in `_unhandled_input`; doc comment on `guns` mentions the wheel |
| `scripts/hud/weapon_bar.gd` (+ `.uid` generated by import) | new `WeaponBar` control |
| `scripts/hud.gd` | create the bar in `_ready`; debug hint string gains `wheel/1-3 gun` (already inside the `Player.debug_enabled` branch) |
| `scripts/meta/stash_screen.gd` | `LOADOUT_HINT`, `_hint` label |
| `tests/test_weapon_bar.gd` (+ `.uid`) | new headless suite (§7) |
| `tests/capture_weapon_bar.gd` (+ `.uid`) | new windowed capture script for the two screenshots |
| `docs/design.md` | guns paragraph (§3 decisions), persistence paragraph (stash hint) |
| `test-results/` | cleared, then this ticket's evidence only |

Domain terms used as in `docs/design.md`: slot, loadout, stash, HUD. No new glossary term (no
`GLOSSARY.md` exists; none needed).

## 5. Declared scope and exclusions

In scope: the files in §4. Out of scope: `project.godot` (no new actions), `main.tscn`, `main.gd`,
loot panel, rebinding, gun icons/sprites, controller support, networking changes, changing the slot
model or the top-left HUD label.

## 6. Ordered steps

1. Clear `test-results/` (delete all of it; it holds the previous ticket's evidence).
2. `player.gd`: `mag(i)`, `cycle_slot(dir)`, wheel input with debounce.
3. `scripts/hud/weapon_bar.gd` with `slot_text`, `short_name`, `slot_state`, `cell_rect`, `_draw`.
4. `hud.gd`: instantiate the bar; extend the debug hint.
5. `stash_screen.gd`: hint label.
6. `tests/test_weapon_bar.gd` (V1–V6) and `tests/capture_weapon_bar.gd` (V7, V8).
7. `docs/design.md` edits.
8. Run build, then the new suite, then all suites, then smoke, then the capture; save evidence (§7).
9. Rebase onto `origin/main`. **Then clear `test-results/` again** (red-team W4: #62/#63 commit their
   own `bag-*` / `cursor-*` evidence, which a rebase brings back) and recapture all of this ticket's
   evidence (build, suites, smoke, capture) on the rebased tree. Commit evidence once, open the PR.

Single deliverable, single area (HUD + player input); one worker is enough.

## 7. Verification map

Run surface: **local only** (headless Godot 4.6.2; the capture needs a display, available on the
dev Mac). No external dependencies, accounts or fixtures. Tests that touch the stash screen set
`Profile.save_path` to `user://test_weapon_bar_profile.json` and `Profile.current = Profile.new()`
first. Cleanup after V6 (red-team M1): `Profile.current = null`, restore the original
`Profile.save_path`, delete the temp file. V6 runs **last** in the suite so a leaked free-kit loadout
can never reach V3/V5 (which expect `main.tscn`'s debug three-gun loadout).

All headless runs use `</dev/null`, redirect output to the evidence file, and are judged by exit
code **and** `grep -E "SCRIPT ERROR|Parse Error|FAIL:"` being empty (Godot exits 0 on parse errors).

Tests in `tests/test_weapon_bar.gd` (`godot --headless --path . -s tests/test_weapon_bar.gd`), built
like `test_equip.gd` (`make_player` with a real `Level` + `player.tscn`):

| Id | Criterion | Check | Expected |
|---|---|---|---|
| V1 | AC2, AC4 wrap | 3 guns, slot 0: `cycle_slot(1)` ×3 | slots 1, 2, 0 |
| V1b | AC2, AC4 reverse wrap | 3 guns, slot 0: `cycle_slot(-1)` | slot 2 |
| V2 | AC4 skips empty | pistol + rifle (slot 2 empty): from slot 1 `cycle_slot(1)`; from slot 0 `cycle_slot(-1)` | slot 0; slot 1 (never 2) |
| V2b | AC2 edge | one gun: `cycle_slot(±1)`; no guns: `cycle_slot(1)` | slot unchanged, `switching` false, no error |
| V2c | AC2 switch rules | mid-reload, `cycle_slot(1)` | `reloading` false, `switching` true |
| V3 | AC2 real input | instantiate `main.tscn` (debug build: all three guns); `Input.parse_input_event` a pressed `MOUSE_BUTTON_WHEEL_DOWN` at the screen centre, then `Input.flush_buffered_events()` (as `test_loot.gd` does; fallback `root.push_input`); await 2 frames | `player.slot` 0 → 1; then (after > 80 ms, via `await create_timer(0.1).timeout`) `WHEEL_UP` → 0 |
| V3b | AC2 debounce | call `_unhandled_input` with two wheel-down events back to back | one step only |
| V3c | AC2 keys | `Input.parse_input_event` an `InputEventAction` `weapon_3` pressed, then `Input.flush_buffered_events()` | slot 2 |
| V3d | AC2 panel rule | `main.tscn` with the loot panel shown (`LootPanel` visible): wheel-down via the same pipeline | slot unchanged; then `weapon_2` action still switches |
| V3e | AC2 trackpad | `_unhandled_input` with `InputEventPanGesture` `delta.y = 0.4` ×2 then ×1 more (after > 80 ms) | no step after 0.8, one step at ≥ 1.0 |
| V4 | AC1, AC4 text | for loadouts [], [smg], [pistol, rifle], [pistol, smg, rifle] and after firing a few rounds (`p.ammo = 7`): for each i < MAX_SLOTS | `slot_text(p, i)` == `"%d %s %d/%d" % [i+1, SHORT[guns[i].id], p.mag(i), guns[i].magazine_size]` for held i, `"%d -" % (i+1)` otherwise |
| V4c | AC1, AC4 mid-raid pickup (M3) | `equip([smg])`, then `sync_guns([pistol, smg])`, then `sync_guns([pistol, smg, rifle])` | after each, V4 text rule holds and `slot_state` CURRENT stays on the smg |
| V4b | AC1 highlight/dim | same loadouts, after `select_slot` | `slot_state` is CURRENT only at `p.slot`, HELD for other held, EMPTY for the rest |
| V5 | AC1 placement | `main.tscn` HUD has exactly one `WeaponBar`, `mouse_filter` IGNORE, index below Crosshair; `cell_rect` union is horizontally centred (±1 px) with bottom ≥ vp.y − 12 and inside the viewport, and does not intersect the extract bar rect `Rect2((vp.x-160)/2, vp.y-72, 160, 18)` | true |
| V6 | AC3 | `stash_screen.tscn` instantiated with a temp profile: `_hint.text == LOADOUT_HINT == "Guns in your loadout are the guns you raid with."`, visible, rect inside 640x360, not intersecting the Start Raid button or any grid rect | true |

| Check | Command | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|
| D1 build | `godot --headless --path . --import --quit` | `test-results/weapon-bar-build/output.txt` | step 3 | any `scripts/`/`tests/` change |
| AC2, AC4, AC1, AC3 (V1–V6) | `godot --headless --path . -s tests/test_weapon_bar.gd` | `test-results/weapon-bar-test-cmd/output.txt` (with `TEST_CMD exit=` line) | step 6 | `player.gd`, `weapon_bar.gd`, `hud.gd`, `stash_screen.gd`, `main.gd`, the test |
| D1 regression | `for t in tests/test_*.gd; do echo "== $t"; godot --headless --path . -s "$t" </dev/null; echo "$t exit=$?"; done` | same file, appended | step 8 | any `scripts/` change, rebase |
| D1 smoke | `godot --headless --path . --quit-after 300` | `test-results/weapon-bar-smoke/output.txt` | step 8 | any `scripts/` change, rebase |
| V7 AC1 visual | `godot --path . -s tests/capture_weapon_bar.gd` (windowed): `main.tscn`, `player.equip([pistol, rifle])`, `select_slot(1)`, 30 frames; asserts a border pixel of cell 2 (`cell_rect(1).position + (1, 0)`) is amber and the matching border pixel of cell 3 is dimmer (M2) | `test-results/weapon-bar-screenshot/screenshot.png` | step 8 | `weapon_bar.gd`, `hud.gd` |
| V8 AC3 visual | same script, then `stash_screen.tscn` with a temp profile | `test-results/weapon-bar-stash-hint-screenshot/screenshot.png` | step 8 | `stash_screen.gd` |
| D2 | `git diff origin/main -- docs/design.md` shows §3 decisions | PR diff | step 7 | — |
| D4 | `git diff origin/main -- scripts | grep -n "is_debug_build\|debug_enabled"` reviewed: only the existing debug hint line changes | PR diff | step 8 | — |
| D5 | review: `weapon_bar.gd` only reads the player (no assignments to player fields, no `select_slot`/`cycle_slot` calls) | PR diff | step 3 | — |

Evidence file contents must not contain the ticket key string scanned by reviewers; output paths
are project-relative. One evidence commit per delivery.

**Human gate (non-blocking for PASS of the ACs; at human review):** prerequisite: PR open.
Action: owner runs `godot --path .`, enters a raid holding two guns, scrolls the mouse wheel (and the
trackpad, if used) both ways and presses 1/2/3. Expected: the bar highlight follows, the gun in hand
changes once per notch, a trackpad two-finger scroll steps without spinning wildly. Post-check: owner comments on the PR; feel tweaks (debounce,
cell size) become follow-up tickets.

Candidate evidence from planning: none executed (planning ran no Godot commands).

## 8. Repository-specific considerations (planning.md)

- Design decision changes → `docs/design.md` in the same PR (§3).
- p1 → this plan + red-team (done before implementation).
- `project.godot` not edited → not conflict-risk.
- Server authority: switching remains a `Player` simulation call driven by input; when networking
  lands the wheel becomes an input message exactly like keys 1-3. The HUD bar only reads state.
  No loot, damage or extraction logic changes.
- No inventory/stash data model change (the hint is UI text only), so no save-compat concern.
- Pixel art: the bar is code-drawn at 1 px lines on integer coordinates in the 640x360 viewport.

## 9. Risks

- `Input.parse_input_event` with a mouse button in headless mode: if it does not reach
  `_unhandled_input` (e.g. needs a mouse position inside the window), V3 sets `ev.position` /
  `ev.global_position` to the viewport centre; fallback is `root.push_input(ev)`, which uses the same
  GUI-then-unhandled pipeline. Either way the event must traverse the viewport, not a direct call.
- Rebase on #62/#63 touching `docs/design.md` and `stash_screen.gd`: textual only.
- 80 ms debounce may feel sticky on a fast mouse wheel; covered by the human gate.
- `PAN_STEP = 1.0` is a guess at Godot's pan-gesture units on macOS; tune at the human gate.
- `WeaponBar` reads `LootPanel.SHORT`; PR #62 keeps that table. If it moves, follow it.

## 10. Red-team cycle 1 (PASS) → rev 2

| Finding | Change |
|---|---|
| W1 buffered input | V3, V3c flush with `Input.flush_buffered_events()`; `root.push_input` fallback |
| W2 loot panel eats all wheel events | Recorded as a rule (§2.2, decision 1, design.md); V3d |
| W3 macOS trackpad sends pan gestures | `InputEventPanGesture` handled with `PAN_STEP`; V3e; human gate wording |
| W4 rebase restores other evidence | Step 9 clears `test-results/` again after rebase and recaptures |
| M1 Profile leak | V6 last, reset `Profile.current`/`save_path`, delete temp file |
| M2 fragile pixel | V7 samples a border pixel |
| M3 mid-raid pickup | V4c via `sync_guns` |
