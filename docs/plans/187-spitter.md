# Technical plan: #187 New mob: spitter (ranged acid, keeps its distance)

Status: **draft, unapproved** (rev 1). Red team: not required by `docs/agents/planning.md` (p3, not
`conflict-risk`, no networking/server-authority or save/stash data-model change) and not requested by the owner
(hive.md rule 14).

Work package: `tkneeland/derelict#187` (p3, `ready-for-agent`, assigned to and claimed by tommykneeland).
Source: owner playtest 2026-11-13 (#176), item 9. Siblings from the same item: #188 swarm, #189 brute,
#190 vent moth (other accounts, no branches yet). All four append to the same files (see §7).

Planning base: `origin/main` @ 03eef63. Branch `feat/187-spitter`. No integration worktree needed: one
repository, one deliverable chain, no hot file edited (`project.godot` untouched).

## 1. Intent and contract

The fixed contract is issue #187 (not restated). Criteria as referenced below:

- **AC1 Kiting**: a spitter with the player in sight at 60 px moves away; at 300 px it closes in and ends within
  160-220 px.
- **AC2 Spit**: a spit lands on a standing player for its damage, arcs over a 1-tile obstacle, is blocked by a wall,
  and hits world + player only (no friendly fire).
- **AC3 Spawns**: the same seed gives the same spitter spawns; none in the start room.
- **AC4 Loot**: a kill drops creature-tier loot from a documented loot table row.
- **AC5 Docs/suite**: `docs/design.md` AI mobs section gains the spitter (stats, behavior, marker letter);
  `tests/test_spitter.gd` is in `TEST_CMD`; the full suite passes.
- **DoD (repository policy)**:
  - D1 build, smoke and the full `TEST_CMD` pass, grep-clean of `SCRIPT ERROR|Parse Error|FAIL:`.
  - D2 `docs/design.md` updated in the same PR (planning.md confirmed team policy).
  - D3 evidence committed under `test-results/` (root cleared first, per testing.md).
  - D4 simulation only: every spitter decision (movement, spit, damage, spawns, loot) lives in the simulation;
    presentation is `_draw` and `Sfx.play_at` only. No client-side outcome.
  - D5 no debug-only input or hint added (none needed).

## 2. Decisions resolved in this plan (within the ticket's "about" values)

| Item | Value | Why |
|---|---|---|
| Marker letter | `a` (acid) | Unused (`PmcC?XSLlDBVKT` taken); avoids `s`/`S` confusion with the power switch. Siblings pick their own letters. |
| Spitters per map | `RoomLayout.SPITTERS := 3`, spread over **all** floors (`_spread(..., 0)`) | "a few per level"; it is a ranged mob, the top floor is fine. |
| HP | 40 | ticket |
| Body | 14x22 collision (feet at origin), drawn inside a 16x24 placeholder box; eye at (0, -18) | 16 px grid placeholder; eye high enough to see over a 1-tile step. |
| Speeds | patrol 28 px/s (0.8x gunner), kite 40 px/s | "slow on foot" |
| Notice | Mob defaults (220 px, flashlight rule), reaction 0.5 s | shared notice |
| `fight_range` | 320 px | must keep a seen player at 300 px (AC1) |
| Distance band | `back_off_range` 120, `hold_min` 160, `hold_max` 220, `approach_stop` 200 | ticket; hysteresis below |
| Spit | `AcidSpit`, damage 10, cooldown 2.0 s, speed 140 px/s, gravity 400, first spit after `draw_time` 0.5 s | ticket ("about 10, 2 s"); captain's glob unchanged |
| Retreat | `retreat_hp_fraction = 0.0` (no Mob RETREAT) | kiting is its retreat; avoids two competing flee rules |
| Doors | `can_open_doors = false` | ticket |
| Ledges | never walks off a ledge or drops (uses `Mob._blocked`) | same as gunner |
| XP | 15 | between crawler (10) and gunner (25) |
| Loot | `LootTable.SPITTER`: scrap 60, alien_alloy 40, 1-2 rolls; `LootContainer.spitter_body(seed)` (Kind.CREATURE_BODY) | creature tier, like the crawler; no new item ids |
| Loot seed index | `600 + i` | free (crates 0+, vault 200+, gunners 100+, crawlers 200+, captain 300, scavs 400+, supply 400, surge 500-502) |
| Sound | reuse `&"boss_spit"` through `Sfx.play_at` (positional, fog-muffled, **not** map-wide) | no new asset; follows crawler convention |
| Guided raid | `GuidedRaid.trim` clears `spitter_spawns` | the first guided raid keeps its trimmed roster |
| Fixed debug layout | `spitter_spawns` stays empty | keeps every fixed-coordinate test unchanged |

Kiting rule (`_fight`, seen target, `dx = abs(target.x - x)`): `dx < back_off_range` latches **backing** (move away
at kite speed until `dx >= hold_min` or blocked); `dx > hold_max` latches **approaching** (move toward until
`dx <= approach_stop` or blocked); otherwise hold still. Blocked (wall or ledge) = stand and keep spitting. It always
faces the target. Not seen: stand, count `_unseen`, back to PATROL after `lose_sight_time` (Mob rule). It spits
whenever the target is seen within `fight_range` and the cooldown is done, moving or not.

## 3. Affected areas and interfaces

- **New** `scripts/mob/spitter.gd`: `class_name Spitter extends Mob`. Overrides `_init` (stats above),
  `fog_sample_points`, `_fight`, `xp_reward`, `_make_body`, `_draw`. Public `spit() -> AcidSpit` (spawns one glob at
  the current target from the mouth `global_position + Vector2(facing * 6, -16)`, `hit_mask = BULLET_MASK`,
  exclude own RID, `AcidSpit.launch_velocity(origin, target + (0,-14), spit_speed, spit_gravity)`, adds it to the
  parent, plays `boss_spit` positional; returns the glob, null with no live target). `_fight` calls it.
- **New** `scenes/spitter.tscn`: copy of `scenes/crawler.tscn` with the spitter script and a 14x22
  `RectangleShape2D` at (0, -11).
- `scripts/mob/acid_spit.gd`: **no change expected** (gravity/speed/damage are set per spawn). Only parameters if
  the arc test proves it necessary.
- `scripts/rooms/room_chunk.gd`: append `a` to `MARKERS` and `STANDING_MARKERS`; legend comment gains
  "`a` spitter spawn (#187)".
- `scripts/rooms/room_layout.gd`: `const SPITTERS := 3`; `var spitters: Array[Vector2i]`; `_paint` case
  `"a": if role != "start": spitters.append(t)` (consumes no RNG); `_pick_mobs` calls `_pick_spitters()` **after**
  `_pick_scavs` (`spitters = _spread(spitters, SPITTERS, 0)`) so every earlier seeded pick is unchanged;
  `signature()` appends `spitters` at the end of its marker list.
- `scripts/level.gd`: `var spitter_spawns: Array[Vector2] = []` (doc comment); `_build_assembled` sets
  `spitter_spawns = _all_feet(l.spitters)`; fixed layout leaves it empty.
- `scripts/main.gd`: `SPITTER_SCENE` preload; `_spawn_mobs` loop (seed `600 + i`, add_child, position, target);
  HitchLog count includes spitters.
- `scripts/tutorial/guided_raid.gd`: `trim` clears `level.spitter_spawns`.
- `scripts/loot/loot_table.gd`: `SPITTER` row + `SPITTER_ROLLS_MIN/MAX` + `fill_spitter`.
- `scripts/loot/loot_container.gd`: `spitter_body(seed)`.
- `data/rooms/*.txt`: add one `a` marker to about 18-22 rooms tagged `normal`/`set_piece`/`power`/`extract`
  (not `boss`, not `vault`), preferring long open floors (it needs room to back off), standing on a floor, off
  columns 7-8 and rows that break socket rules, never on another marker. Enough rooms that a full 8x4 map always
  finds 3. Markers only; no tile changes.
- `tests/test_spitter.gd` (new), `hive.conf` (`TEST_CMD` append), `docs/design.md`.

Domain terms: "spitter" is new; `GLOSSARY.md` does not exist yet, so per `domain.md` proceed silently.

## 4. Ordered steps

1. **Loot** (no deps): `LootTable.SPITTER`, `fill_spitter`, `LootContainer.spitter_body`.
2. **Spitter mob** (needs 1): `scripts/mob/spitter.gd`, `scenes/spitter.tscn`. Run the build check so the class
   registers and the `.uid` files are generated; commit them.
3. **Tests for AC1, AC2, AC4** in `tests/test_spitter.gd` (write first, red then green with step 2):
   - Fixture: real `Level.fixed()` plus a flat world-layer slab outside the fixed map (e.g. a 1200x16
     `StaticBody2D` at y = 2000, x 3000-4200) as the arena, so geometry is exact; player from `scenes/player.tscn`.
   - `test_spitter_stats`: is a Mob, 40 HP, no doors, patrol speed below the gunner's, retreat fraction 0.
   - `test_backs_off_at_60_px` (AC1a): player 60 px away, spitter put into FIGHT (`take_damage(0.0)` from the player
     side, or let it notice), ~1 s of physics frames: distance grew, velocity pointed away.
   - `test_closes_from_300_and_holds_in_band` (AC1b): player at 300 px, FIGHT, run ~8 s: final distance in
     [160, 220] and the spitter has stopped (|vx| < 1) for the last 0.5 s.
   - `test_holds_when_cornered`: wall behind, player at 60 px: it stops at the wall and still spits.
   - `test_spit_lands_on_standing_player` (AC2a): player standing 190 px away, call `spit()`, run until the glob is
     gone: player HP dropped by exactly 10.
   - `test_spit_arcs_over_one_tile_obstacle` (AC2b): a 16x16 solid box on the slab midway; `spit()`: the player is
     hit for 10 (the glob's peak is above the box top).
   - `test_spit_blocked_by_wall` (AC2c): a full-height solid wall midway; `spit()`: player HP unchanged, glob freed.
   - `test_no_friendly_fire` (AC2d): a crawler (or gunner) standing in the glob's path between them, and one at the
     landing spot: mob HP unchanged; `glob.hit_mask == Layers.WORLD | Layers.PLAYER`.
   - `test_spit_cooldown_and_sound`: in FIGHT with sight, two globs no closer than 2.0 s; `boss_spit` heard via the
     `Sfx.sink` capture used in `test_boss.gd`.
   - `test_death_drops_creature_body` (AC4): kill it; a `LootContainer` child of kind CREATURE_BODY with 1-2 stacks,
     all ids in `LootTable.SPITTER`, no gun; same seed gives the same contents; XP 15 registered.
4. **Spawns** (needs 2): `room_chunk.gd`, `room_layout.gd`, `level.gd`, `main.gd`, `guided_raid.gd`, room
   markers. Tests for AC3 in `tests/test_spitter.gd`:
   - `test_same_seed_same_spitters`: for 20 seeds `RoomLayout.assemble(seed, RoomLibrary.all())` twice: equal
     `spitters`; a few seeds differ from each other.
   - `test_none_in_start_room_and_three_per_map`: over the same 20 seeds, every spitter cell != `l.start`, and
     `spitters.size() == RoomLayout.SPITTERS`.
   - `test_earlier_picks_unchanged`: for a few seeds, `mobs`, `crawlers`, `scavs`, `crates`, `doors` equal the
     values from the same seed with spitter markers ignored. Implementation: compare against a pool where `a`
     markers are stripped from each chunk's rows (build the stripped `RoomChunk`s in the test). Proves the append-only
     RNG rule.
   - `test_main_spawns_spitters`: instance `scenes/main.tscn`, 30 frames: 3 `Spitter` children, standing on floors,
     targeting the player (mirrors `test_crawler.test_main_spawns_3_crawlers...`).
   - Run `tests/test_chunks.gd`: every room file still validates and the 20-seed reachability holds.
5. **Docs and suite**: `docs/design.md` (append only):
   - AI mobs: a **Spitter** bullet after Scavenger/Crawler (stats table values above, kiting rule, spit, no doors,
     no retreat, sound, loot row and seed index 600+, `Level.spitter_spawns`, marker `a`, 3 per map, picked after the
     scavengers so earlier picks are unchanged).
   - "How to add a room" legend: "`a` spitter".
   - Variation line: "..., 3 crawlers, 3 spitters and 8 crates ...".
   - `hive.conf` `TEST_CMD`: append `&& godot --headless --path . -s tests/test_spitter.gd` before the closing `; }`.
6. **Verify and capture evidence** (§6), then hand off to the atlas-implement review/PR flow.

## 5. Scope

In: the files in §3. Out: captain changes, AcidSpit behavior changes beyond parameters, new item ids, new sound
assets, sprite polish beyond a 16 px grid placeholder, scavengers/drones (later derelict types), any networking code,
`project.godot`.

## 6. Verification map

All commands from the repo root, Godot headless with `</dev/null`, output to a file, then
`grep -E "SCRIPT ERROR|Parse Error|FAIL:"` (Godot exits 0 on a parse error). Evidence root `test-results/`
is cleared first; each capture goes to `test-results/<name>/output.txt` and is committed.

| Check | Criteria | Command | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| build | D1 | `godot --headless --path . --import --quit` | no script errors; `Spitter` registered | `test-results/spitter-build/output.txt` | after step 2 | any .gd/.tscn change |
| unit spitter | AC1, AC2, AC3, AC4 | `godot --headless --path . -s tests/test_spitter.gd` | `spitter tests: N checks, 0 failed`, exit 0, grep clean | `test-results/spitter-test/output.txt` | step 3 (AC1/2/4), step 4 (AC3) | spitter.gd, acid_spit.gd, loot, room/level/main changes |
| chunks | AC3, room validity | `godot --headless --path . -s tests/test_chunks.gd` | 0 failed | `test-results/spitter-chunks/output.txt` | step 4 | any `data/rooms` or room_layout change |
| crawler/scav/boss/tutorial regressions | earlier picks, guided raid | the four `-s tests/test_{crawler,scav,boss,tutorial}.gd` | 0 failed each | covered by the full suite capture | step 4 | main.gd, room_layout.gd |
| smoke | D1, D4 | `godot --headless --path . --quit-after 300` | no script errors | `test-results/spitter-smoke/output.txt` | step 4 | main.gd, any spawn change |
| full suite | AC5, D1 | `TEST_CMD` from `hive.conf` (`bash -c "$TEST_CMD"` after sourcing the conf) | exit 0, grep clean | `test-results/spitter-test-cmd/output.txt` | step 6, again after merging `origin/main` | any change; any main merge |
| docs | AC5, D2 | review `docs/design.md` diff | spitter bullet, marker legend, variation count present | PR diff | step 5 | doc edits |

Real dependencies: the real Godot physics loop, real `Level`, `Player`, `RoomLibrary` room files and `main.tscn`
(no mocks). No external services. Fixtures are created per test under a fresh root and freed at the end
(`queue_free` + 2 frames), as in `test_crawler.gd`.

Candidate evidence from planning: none executed (planning was read-only).

Human-gated (non-blocking, at human review): **playtest feel**. Prerequisite: PR branch checked out. Action:
`godot --path .`, start a raid, find a spitter (green-yellow hunched placeholder). Expected: it keeps about 10-14
tiles away, backs off when rushed, lobs a visible slow glob every 2 s that can be dodged by moving. Post-check: owner
comment on the PR or issue; tuning changes are a follow-up, not a blocker for the automated gate.

## 7. Risks and repository considerations

- **Sibling tickets #188-#190** append to `room_chunk.gd` (MARKERS), `room_layout.gd`, `level.gd`, `main.gd`,
  `docs/design.md`, `data/rooms/*.txt` and `TEST_CMD`. Keep every edit an append (new lines, new cases, new
  constants at the end of their group); never reorder. Expect trivial merge conflicts on the `MARKERS` strings and
  `TEST_CMD` line; resolve by keeping both letters/tests. Merge `origin/main` and re-run the full suite before the PR.
- **Determinism**: `a` in `_paint` consumes no RNG, and `_pick_spitters` runs last, so existing maps, picks and
  tests stay byte-identical except `signature()` (which only compares two assemblies). `test_earlier_picks_unchanged`
  guards it.
- **Server authority** (planning.md recommendation): all spitter logic is in the Mob simulation that the dedicated
  server runs; damage is applied by the `Projectile` ray in the simulation; spawns and loot come from seeds.
- **Sight vs. arc**: the glob arcs but sight is a straight ray from the eye; with the eye 18 px up and the player's
  shoulder 20 px up, a 1-tile floor obstacle does not block sight, so it will spit over low cover. A wall blocks both.
- **Room markers**: a misplaced `a` fails `test_chunks.gd` (standing/shaft rules); place by hand and run it.

## 8. Tracker

No tracker mutation is made by this plan. The issue is already `ready-for-agent` (later than `atlas:planning` /
`atlas:plan-review` in the configured lifecycle), so no state regression. Storage is the repository (this file).
`/atlas-implement #187` may post an `[EXECUTION PLAN]` comment linking this file when it starts.
