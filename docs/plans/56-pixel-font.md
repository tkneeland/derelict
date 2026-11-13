# Technical plan: #56 Crisp pixel font that stays sharp in fullscreen

Status: rev 3 (red-team findings folded in; see section 7). Red-team: required (p1; edits
the hot file `project.godot`).

Work package: `tkneeland/derelict#56` (p1, `ready-for-agent`, assigned tommykneeland, CLAIM posted). The fixed
contract is the issue body (4 AC bullets: Font, Crisp at every scale, Every label switches, Tests).

Base: `feat/56-pixel-font` rebased on `main` 38b84ab (includes #99 durability: Repair section Labels/Buttons in
`stash_screen.gd`, all size 8, no new font code).

## 1. Root cause and approach

Every text site uses Godot's built-in font (`ThemeDB.fallback_font`, or the default theme through Labels and
Buttons). It is a vector font rendered antialiased at 6 to 16 px into the 640x360 viewport; the grey edge pixels are
scaled up 2x to 4x by the (already integer) viewport stretch, which reads as blur. The stretch settings
(`window/stretch/mode="viewport"`, `scale_mode="integer"`, `default_texture_filter=0`) are correct and stay.

Fix: bundle a pixel TTF, imported with antialiasing, hinting and subpixel positioning off, and set it as
`gui/theme/custom_font`. Godot then uses it as both `ThemeDB.fallback_font` and the default theme font, so every
`draw_string(ThemeDB.fallback_font, ...)` call and every Label/Button switches with no per-site font code.

## 2. Decisions

- **D1 Bundled Silkscreen (SIL OFL 1.1), not generated.** Rev 1 proposed a generated BMFont (stdlib generator, baked
  outline variant, a `PixelFont` helper, per-site outline rewrites). Rejected: a hand-drawn glyph table is a
  readability risk on the exact complaint ("hard to read"), and BMFont cannot draw `outline_size` outlines, which
  forces edits at every outlined site. Silkscreen is an established 8 px pixel face. Source:
  `Silkscreen-Regular.ttf` and `OFL.txt` from `ofl/silkscreen/` on the main branch of (the
  google/fonts repository). Bundled as `assets/fonts/silkscreen.ttf` with `assets/fonts/silkscreen-OFL.txt`.
  sha256 recorded in the PR body. Candidates compared in a scratch
  render: Press Start 2P (8 px advance, too wide for the existing HUD/loot layouts), Micro5 (needs size 10, outline
  fills its counters, hard to read), Jersey10 (no clean 8 px size). Silkscreen is crisp at 8 and 16.
- **D2 Import settings** (`assets/fonts/silkscreen.ttf.import`): `antialiasing=0`, `hinting=0`,
  `subpixel_positioning=0`, `allow_system_fallback=false` (a fallback glyph would come from a smooth system font),
  no MSDF, no mipmaps. Coverage: printable ASCII and U+2014 (vault label) are present.
- **D3 Outlines.** TTF outlines (`outline_size`, `draw_string_outline`) are rasterized with the same antialiasing
  setting, so they stay hard-edged: proven by C2 (red outline on black, only pure colours). No site rewrite needed.
- **D4 Sizes are multiples of 8.** Silkscreen is drawn on an 8 px em. Sites use 8 (labels, toasts) and 16 (raid
  timer, raid result). The only off-grid size was 6 (loot panel item counts, now `ItemIcons.draw_stack` after
  #115): it becomes 8 and `LootPanel.CELL` goes 14 -> 18, a 16 px item rect, so icons draw 1:1 and an `x60` count
  fits (tests use `LootPanel.CELL` symbolically).
- **D5 Layout fallout.** Silkscreen is about 40 % wider than the built-in font at 8 px. Loot panel: grid titles are
  short (`BAG`/`POUCH`, `CRATE`/`YOU`) and the controls hint moves to a line under the grids; the box widens to fit
  it (the long bag hint overlapped the `POUCH` title). HUD readout label (`scenes/main.tscn`): `offset_right` 634 ->
  496 and `autowrap_mode = 3`, so the debug-build controls hint wraps left of the minimap (x 504) instead of running
  off screen. Stash help line ends at x ~424 < credits x 470.
- **D6 project.godot (hot file, additive).** One new `[gui]` section with one line:
  `theme/custom_font="res://assets/fonts/silkscreen.ttf"`. No existing line changes.
- **D7 Out of scope.** Stash grid short names with a count (e.g. `AMOx60`) already ran past a 20 px cell with the
  old font and still do; no UI scale option or fullscreen key is added.

## 3. Affected areas

| File | Change |
|---|---|
| `assets/fonts/silkscreen.ttf`, `silkscreen-OFL.txt`, `silkscreen.ttf.import` (new) | font, license, D2 import |
| `project.godot` (hot) | D6 |
| `scripts/loot/loot_panel.gd` | D4 cell size / label size, D5 titles + hint line |
| `scenes/main.tscn` | D5 HUD label width + wrap |
| `tests/test_font.gd` (new, headless) | T1-T6 |
| `tests/capture_font.gd` (new, windowed) | C1-C3 |
| `hive.conf` | append `&& godot --headless --path . -s tests/test_font.gd` to `TEST_CMD` |
| `docs/design.md` | "Text (#56)" bullet under World |
| `test-results/font-*` | evidence, own prefixed folders only |

Unchanged (they switch through the theme): `hud.gd`, `fx.gd` damage numbers, `raid.gd` result label,
`vault_door.gd`, `power_switch.gd`, `extract_zone.gd`, `stash_screen.gd` (labels, buttons, grid and armor views).
Presentation only: no loot, damage, extraction or networking logic changes.

## 4. Tests

`tests/test_font.gd` (headless, PASS:/FAIL:, exit 1 on failure):

- **T1 theme font:** `gui/theme/custom_font` is the Silkscreen path; `ThemeDB.fallback_font` is it.
- **T2 import:** the loaded `FontFile` has antialiasing NONE, hinting NONE, subpixel DISABLED, no MSDF, no mipmaps,
  no system fallback; every printable ASCII glyph and U+2014 present; every character in string literals under
  `scripts/` is in the font.
- **T3 rasterization:** glyph atlases for ASCII at sizes 8 and 16 have zero partial-alpha pixels; control: the same
  font with grey antialiasing does have partial pixels.
- **T4 sites:** a Label and a Button resolve to the font; `draw_string` sites use `ThemeDB.fallback_font`.
- **T5 sizes:** every literal font size in `scripts/` and `scenes/main.tscn` (`font_size` overrides and the size
  argument of `draw_string`/`draw_string_outline`) is a multiple of 8.
- **T6 integer scaling:** viewport 640x360, stretch `viewport`, scale `integer`, window override exactly 2x,
  nearest canvas filter, and the live root window has those content-scale settings.

`tests/capture_font.gd` (windowed, needs a display):

- **C1 2x:** window 1280x720, viewport 640x360, scale exactly (2, 2).
- **C2 no antialiasing:** white text at 8 and 16, with and without a red outline, plus `draw_string` and
  `draw_string_outline` at a fractional origin, on black: every captured pixel is pure black, white or red.
- **C3 screenshots at 2x (nearest upscale of the 640x360 frame, what the window shows):** crisp strip, stash
  screen, HUD with the Tab bag panel and a toast, raid result. Saved to `test-results/font-smoke/*.png`.

Control runs (done once in implementation, not committed): with `antialiasing=1` in the import, T2/T3 and C2 fail.

## 5. Verification map

| Criterion | Command | Expected | Evidence |
|---|---|---|---|
| AC Font | `godot --headless --path . -s tests/test_font.gd </dev/null` (T1-T3) | all PASS | `test-results/font-test-cmd/output.txt` |
| AC Crisp 1x-4x + fullscreen | T6 + `godot --path . -s tests/capture_font.gd </dev/null` (C1, C2) | PASS | `test-results/font-smoke/output.txt`, `crisp.png` |
| AC Every label | T4, T5, C3 screenshots | PASS; no overlapping text | `test-results/font-smoke/*.png` |
| AC Tests | T1, T2, C1, C2 | PASS | as above |
| DoD full suite | `hive.conf` `TEST_CMD` on a tree merged with latest `origin/main` | exit 0, no `SCRIPT ERROR`/`Parse Error`/`FAIL:` | `test-results/font-test-cmd/output.txt` |
| DoD smoke | `godot --headless --path . --quit-after 300 </dev/null` | no script errors | `test-results/font-smoke/output.txt` |
| Human gate | owner runs `godot --path .`, raids, opens loot/stash, goes fullscreen | text sharp | PR review |

Evidence rule: never delete or rename other PRs' folders under `test-results/`; keep `test-results/.gdignore`;
check `git diff origin/main --stat -- test-results/` before pushing.

## 6. Risks

- Wider glyphs may collide in strings not covered by the screenshots (trader/repair rows); the stash screenshot
  covers the default tab; a follow-up can tune if the owner sees a collision.
- `project.godot` is hot: the edit is one added section; rebase right before the PR.

## 7. Red-team (rev 2) disposition

- B1 (two sessions, stale decision): resolved. The planner subagent had finished; one session owns the worktree.
  Silkscreen (D1) is the orchestrator's technical call between the two routes the AC allows, recorded in
  `docs/design.md` and the PR.
- B2 (shared evidence file): the windowed capture writes `test-results/font-capture/` (output.txt + PNGs); the
  headless smoke writes `test-results/font-smoke/output.txt`; the suite writes `test-results/font-test-cmd/`.
- W1 (clear test-results): departs from testing.md on purpose: the owner's evidence convention keeps other PRs'
  folders and `.gdignore`.
- W2/W3 (fullscreen, real scale): `capture_font.gd` sets 640x360, 1920x1080, 1280x720 and fullscreen and checks
  the root final transform is a whole number on both axes (a size the OS does not apply in time is SKIPPED);
  screenshots are upscaled by the measured scale. One run measured fullscreen 2880x1800 at exactly 4x.
- W4 (collisions): `test_font.gd` checks the HUD readout wraps and ends left of the minimap and raid timer, and the
  stash help line ends before the credits.
- W5 (hot file): the `[gui]` section is appended at the end of `project.godot`; no existing line changes.
- W6 (weak site checks): every `draw_string`/`draw_string_outline` must pass `ThemeDB.fallback_font` (directly or
  via `var font := ThemeDB.fallback_font`); `FontFile`, `SystemFont`, `FontVariation`, font overrides and font
  paths are banned in scripts and scenes; `draw_stack` sizes are scanned too.
- M1: the HUD capture spawns two damage numbers. M3: the clean-clone import runs as `BOOT_CHECK_CMD` at ship.
