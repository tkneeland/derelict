# Technical plan: #2 Line-of-sight fog of war

Status: APPROVED rev 5 (red-team cycle 4 PASS; owner delegated approval 2026-11-12). Fixtures re-placed for the #15 stairs during implementation.

- Red-team cycle 4 on rev 4: **PASS**.
- Its non-blocking findings are applied in rev 5; §12 maps them. Rev 5 edits were not re-reviewed.

- Rev 2 addressed red-team cycle 1 (B1, B2, W1–W4, M1–M4).
- Rev 3 addresses cycle 2 (B1, W1–W4, M1–M3).
- Decisions D1, D4 and D9 were answered by the owner, relayed by the coordinator on 2026-11-12.
- #2 is now assigned to tkneeland, holding it from the hive.

Work package: `tkneeland/derelict#2` (p1, `ready-for-agent`).

Planning base: `origin/main` @ ed10dd8. PR #10 (grid inventory, merged as 3c66446) and PR #9
(raid timer and extracts, merged as ed10dd8) are both on `main`, and so is the ticket's
prerequisite, the movement and shooting prototype (PR #7). No integration worktree is needed.

## 1. Intent and contract

The fixed contract is issue #2 (not restated here). This plan says how to build it:

- **AC1**: an enemy behind a wall or floor is invisible until it is in line of sight, and visible
  once it is in line of sight.
- **AC2**: it works at 640x360 with no frame drops on the test level.
- **Body requirements** (treated as AC): occlude enemies and projectiles from the player's eye.
  Remembered terrain stays dimly visible; entities do not.
- **DoD (repository policy)**:
  - Build, smoke and every unit suite pass.
  - `docs/design.md` records the decisions below in the same PR.
  - Evidence is committed under `test-results/`.
  - Debug-only inputs are gated by `OS.is_debug_build()` (none are planned).

## 2. Approach (chosen) and alternatives

**CPU raycast visibility polygon plus tile-granular terrain fog (chosen).**

Each physics tick:

1. Build the **view rect**:
   - Start from the camera's real on-screen rect, `Rect2(camera.get_screen_center_position() -
     vp/2, vp)`. This already includes camera limits, lag and look-ahead.
   - Grow it by 32 px to cover shake (≤ 4 px) and one frame of camera motion (≤ 9 px).
   - Merge in a 16 px box around the eye.
2. Cast rays from the eye with `PhysicsDirectSpaceState2D.intersect_ray` (mask 1, `T_SOLID`
   only). **Every ray is clipped to the view-rect border.** The targets are:
   - (a) every convex solid-tile corner inside the rect, at angle and ±0.0005 rad;
   - (b) the four rect corners;
   - (c) **every point where the rect border crosses a solid/air tile boundary**, at ±0.0005 rad.
     Walk the tile edges along each border side; a transition happens only at multiples of 16 px.
3. Sort the hits by angle. The result is a star-shaped **sight polygon**, exactly bounded by the
   view rect.
4. Derive the **terrain polygon** with `Geometry2D.offset_polygon` (+12 px, more than half a
   tile diagonal), so that a partly seen tile counts as lit. If `offset_polygon` returns more than
   one polygon (not observed for star-shaped input), take the largest and `push_warning`. Never
   assert at runtime (cycle 4 M5). U5 checks strictly for a single polygon.

   There is **no grown entity polygon**: entities are tested against the exact sight polygon
   (D4).
5. Classify each tile in the view rect as **lit**, **remembered** or **unseen**:
   - lit: the tile centre is inside the terrain polygon;
   - remembered: not lit, but lit at least once before;
   - unseen: never lit.

   Planned method: a scanline per tile row (intersect the row-centre line with the terrain
   polygon's edges, then fill the spans). The naive per-tile `is_point_in_polygon` is the fallback.

Drawing is **camera-independent**. In Godot 4.6, `_draw` sees the previous frame's camera
(cycle 3 B1), so the camera is not read at draw time.
- `_draw` emits REMEMBERED and UNSEEN row runs for the **whole level** (160×68 tiles), using the
  lit/seen arrays.
- Run lists are cached **per row** and rebuilt incrementally in `_physics_process` (cycle 4 W1).
  - Only rows overlapping the previous or current classified rect are touched; about 25 of 68.
  - Within such a row, only the columns of that rect union are re-scanned. The cached runs
    outside those columns are clipped and spliced back in. Those cached runs change only where
    tiles become seen, and that happens only inside the rect.
  - Cost scales with the rect (about 25 × 46 tiles), not with the level (10,880 tiles).
  - This cost is included in P1.
  - The red-team timed a naive full-level rebuild at about 1.9 ms, which would have broken P1.
- **Initial state (cycle 4 M1):** `setup` initialises the seen array, and the runs for every row,
  to all-UNSEEN (or all-REMEMBERED when `start_explored` is true). This happens before the first
  physics tick, so a first or reload frame without a physics step draws an opaque level, never an
  unfogged one. `is_point_visible` returns false until the first polygon exists.
- Tiles outside the last classified rect are never LIT, so they always draw from memory as
  REMEMBERED or UNSEEN. No camera motion, flick or teleport can expose unfogged terrain.
- Lit tiles get nothing.
- Remembered tiles get a dim overlay (`fog_color`, alpha 0.55; tuned from 0.72 at review because remembered terrain read too dark).
- Unseen tiles get an opaque overlay.
- All three are drawn as horizontal row runs.
- The terrain fog is therefore 16 px-blocky, which matches "occlude tiles" and the 16 px grid.
- The wall face you look at is lit (W2). No self-intersecting wedges are drawn (W1).

Entities in group `fog_hidden` are shown when **any** of their sample points is inside the
**exact** sight polygon.
- Fx sparks are the one exception: their sample point is the impact point nudged 3 px back along
  the wall normal, so a spark on a visible wall face is not culled (W3).
- Bursts and damage numbers use their position.

The physics engine does the occlusion, so a headless dedicated server can later reuse
`LineOfSight` for interest management.

Rejected:
- **PointLight2D + LightOccluder2D shadows.** GL Compatibility 2D shadow support is unverified.
  It can't be tested headless, and a server can't reuse a render result. Keeping terrain dim while
  hiding entities would need extra light-mask and SubViewport plumbing.
- **Per-pixel entity clipping (`clip_children`).** It means re-parenting entities and editing
  `main.tscn` and the spawn sites. Per-entity visibility with several sample points satisfies AC1.
- **Wedge (complement-polygon) drawing of the terrain fog.** The polygon stops exactly at wall
  faces, so the lit face would be dimmed (W2). It also needs every ray to end exactly on the rect
  border (W1). Tile classification avoids both problems.

### Candidate evidence (planning spikes; scripts in the planning scratchpad, not committed)

Environment: Godot 4.6.2.stable, macOS, `git archive origin/main` @ ed10dd8.

| # | What | Result | Invalidators |
|---|---|---|---|
| E1 | Correctness with fix (c): 78 eyes × 60 random open-air points, exact polygon vs direct raycast. Eye-centred rect with a 128 px margin (not the plan's camera rect). | Unseeded: 2,224 truly visible, **1 false-hidden, 0 false-shown**. Red-team rerun with `seed(2)`: **0 false-shown, 6/2,191 false-hidden (0.27%)**. Without (c): 505/2,147 false-hidden. | any change to targets, clipping, epsilon, level solids, physics mask |
| E2 | Impact points on visible wall faces vs the exact polygon | 920/933 inside. The 13 edge misses are why sparks use the 3 px nudge. | spark nudge distance |
| E3 | Full tick: exact polygon (reach fixed, exact tile-boundary crossings), +12 px grow, naive per-tile classification of the whole camera-clamped rect, 20 entity tests; 234 eyes every 2 tiles across 3 storeys. Measured by the red-team's `rt3/full_exact.gd`. | avg 1,474–1,641 µs, p99 2,511–2,953 µs. (The earlier `full_tick.gd` numbers came from a spike whose rays were too short and are superseded.) | any fog compute change; scanline classification expected faster |
| E4 | Polygon only, plan margins | avg 645 µs, max 1,220 µs | as E1 |

The level's solid geometry is identical on 87ad6c8 and ed10dd8 (PR #9 added extract data only).

## 3. Decisions

| # | Decision | Status |
|---|---|---|
| D1 | "Remembered terrain" means **explored memory**. A tile lit at least once stays dimly visible; a never-lit tile draws opaque (the clear colour). Default `start_explored := false`. | **Owner decided** (2026-11-12) |
| D2 | One-way platforms and ladders do **not** block sight. Only `T_SOLID` (physics layer 1) occludes, the same rule as projectiles, which pass through platforms. | Proposed. Recorded in design.md. |
| D3 | Eye = `player.global_position + player.shoulder_local()`: −20 px standing, −9 px crouching. Crouching behind cover lowers your view. | Proposed. Recorded in design.md. |
| D4 | **Exact edges.** An entity is shown when any of its sample points is inside the exact sight polygon, with no tolerance. Sample points: Dummy = feet, centre, head, and left and right edges at mid-height (all inset 1 px inside its collision box). Projectile = its position. Fx: sparks use the impact point nudged 3 px back along the hit normal; bursts and numbers use their position. | **Owner decided** (2026-11-12) |
| D5 | Hidden entities = group `fog_hidden`: Dummy, Projectile, Fx. Extract zones, their labels and the power switch are world features: they are dimmed and remembered with the terrain, not hidden. | Proposed. Recorded in design.md. |
| D6 | Fog is client-side presentation only. It decides no damage, loot or extraction outcome, and bullets still hit hidden enemies. Server-side interest management is a separate future ticket. | Atlas recommendation, recorded only |
| D8 | `fog_hidden` nodes start hidden (`visible = false` on joining the group) while a FogOfWar is active (`FogOfWar.active` static flag), and the fog reveals them. This closes the one-frame flash for nodes spawned outside physics, such as the timer-driven dummy respawn (cycle 2 W1). Without a fog in the scene (tests, dummy scene), the flag is false and nodes stay visible. | Proposed |
| D9 | AC2 "no frame drops" means **no more dropped frames than the no-fog baseline** on the same scripted run. Evidence records both absolute hitch counts. | **Owner decided** (2026-11-12) |
| D7 | Terrain fog is tile-granular (16 px blocks); entity occlusion is per entity. | Proposed. **Listed for owner confirmation at plan approval, before step 4** (cycle 4 W3), with the spike-based reasoning: the +12 px grow lights wall faces, and the classification is camera-independent. If the owner rejects it, the plan returns to planning before step 4, not after H1. |

## 4. Affected areas and interfaces

New `scripts/fog/` module:

- `LineOfSight` (`scripts/fog/line_of_sight.gd`, `RefCounted`).
  - `func _init(level: Level)`: precomputes convex corners. A tile vertex is kept when exactly 1
    or 3 of its 4 neighbour cells are `T_SOLID`.
  - `func polygon(space: PhysicsDirectSpaceState2D, eye: Vector2, view: Rect2) -> PackedVector2Array`
    - **Contract:** every vertex lies inside or on `view`.
    - **Contract:** the rays include target sets (a), (b) and (c) from §2.
    - **Contract:** the output is sorted by angle around `eye`.
  - `static func screen_rect(camera: Camera2D, viewport_size: Vector2) -> Rect2`.
- `FogOfWar` (`scripts/fog/fog_of_war.gd`, `Node2D`, `z_index = 100`: above tiles, entities and
  Fx at z 10; below the HUD and raid result CanvasLayers).
  - `const GROUP := "fog_hidden"`.
  - `static var _live: Array[FogOfWar]`: append in `_enter_tree`, erase in `_exit_tree`. A count
    of live instances, so a deferred teardown of another world can't clear it (cycle 3 W1).
  - `static func hiding_active() -> bool`: true when any live instance has `enabled`.
  - `static func register(node: CanvasItem)`: called by entities. Adds the node to the group and
    sets `visible = false` only if `hiding_active()` (D8; cycle 3 W2).
  - `setup(level: Level, player: Player, camera: Camera2D)`. With `camera == null` (unit tests),
    the view rect falls back to a 640x360 rect centred on the eye.
  - `@export var enabled := true`.
  - `@export var fog_color := Color(0.05, 0.05, 0.08, 0.55)`; unseen tiles use the same colour
    at alpha 1.
  - `@export var start_explored := false`.
  - `_physics_process`, with `process_physics_priority = 100` so it runs after the player and
    projectiles: computes the polygon and the +12 px grow, then classifies tiles (lit `PackedByteArray`
    and seen `PackedByteArray`, W×H).
  - `_process`, with `process_priority = 100`: sets `visible` on every `fog_hidden` node. Nodes
    spawned during this frame's physics are classified before the frame renders. Then
    `queue_redraw()`.
  - `_draw`: draws the cached whole-level run lists, remembered tiles dim and unseen tiles
    opaque. It reads no camera state.
  - Test API: `sight_polygon()`, `is_point_visible(p)` (exact polygon),
    `tile_state(cell) -> int` (LIT / REMEMBERED / UNSEEN), `view_rect()`, `last_tick_usec`.
  - When `enabled == false`: draws nothing, sets every `fog_hidden` node visible once, and
    `register` hides nothing new, so the V6 baseline is not skewed.

Edited:
- `scripts/main.gd`: at the end of `_ready`, after `_spawn_dummy()`, add:
  `var fog := FogOfWar.new(); fog.setup(level, player, camera); add_child(fog)`.
  - Built in code so that `scenes/main.tscn` is not touched.
  - The Raid node already builds extract zones under `Level` (z 0), so they end up under the fog.
- `scripts/dummy.gd`: `FogOfWar.register(self)` in `_ready`, plus
  `fog_sample_points() -> PackedVector2Array`.
- `scripts/projectile.gd`: `FogOfWar.register(self)` in `_ready`.
- `scripts/fx.gd`: `FogOfWar.register(f)` in `_add`, before `add_child`. `spark()` stores
  `fog_point = at + normal * 3.0`, and `fog_sample_points()` returns `[fog_point]` for sparks
  or `[global_position]` otherwise.
  - The spark normal points out of the hit wall (it is the ray hit normal), so `+normal` moves the
    point back toward the shooter's side.
- `docs/design.md`: one sub-bullet under "Line-of-sight fog" recording D1, D2, D3, D4, D5 and D7.
- `hive.conf`: append `&& godot --headless --path . -s tests/test_fog.gd` to `TEST_CMD`. #10 has
  landed, so this no longer conflicts. `tests/perf_fog.gd` stays out of `TEST_CMD` because timing
  is machine-dependent.

New tests and evidence:
- `tests/test_fog.gd`: headless correctness suite in the style of `tests/test_raid.gd`; exits 1
  on failure.
- `tests/perf_fog.gd`: headless compute-budget run.
- `tests/capture_fog.gd`: windowed screenshots and frame-time capture.
- Godot-generated `.uid` files for every new script.
- `test-results/…`: committed evidence.

## 5. Declared scope and exclusions

In scope:
- `scripts/fog/line_of_sight.gd` and `scripts/fog/fog_of_war.gd` (with their `.uid` files)
- `scripts/main.gd`, `scripts/dummy.gd`, `scripts/projectile.gd`, `scripts/fx.gd`
- `docs/design.md`, `hive.conf` (the `TEST_CMD` line only)
- `tests/test_fog.gd`, `tests/perf_fog.gd`, `tests/capture_fog.gd` (with their `.uid` files)
- `test-results/**`, cleared and replaced as the evidence policy requires

Excluded:
- `scripts/player.gd`, `scripts/level.gd`, `scenes/main.tscn`, `scripts/raid/*`: not needed.
- `project.godot`: hot file. No new input actions, so the ticket stays non-conflict-risk.
- `docs/agents/testing.md`: team-owned. Recommend adding `test_fog` and `test_raid` rows as a
  follow-up.
- Sound cues, ally shared vision, server interest management, real lighting or art.
- Per-particle Fx occlusion (M4): a burst is judged by its origin. Noted in the PR.

## 6. Ordered steps

0. Branch `feat/2-line-of-sight-fog` from `origin/main` @ ed10dd8 (or the latest `main`; a newer
   base invalidates E1–E4 only if level solids or physics change).
1. Write `LineOfSight` (corners, border crossings, clipped rays, sorting) and `screen_rect`.
   Tests: U1–U3 and U9 (randomised raycast-oracle check).
2. Add `FogOfWar` compute: the +12 px grow, tile classification (scanline), memory. Tests: U4,
   U5, U10.
3. Add `FogOfWar.register` and the `active` flag; entity registration in `dummy.gd`,
   `projectile.gd` and `fx.gd` (spark nudge); the `FogOfWar` entity pass. Tests: U6–U8, U11.
4. Add `FogOfWar._draw` (whole-level cached runs) and the `main.gd` wiring. Test
   U12. Run B1 and S1, and the R1/R2 regressions.
5. Add `tests/perf_fog.gd` (P1) and `tests/capture_fog.gd` (V5, V6).
6. Update `docs/design.md` and `hive.conf` `TEST_CMD`.
7. Clear `test-results/`, capture all evidence, commit, open the PR.

## 7. Verification map

- **Run surface:** local only.
- **Real dependencies:**
  - the Godot 4.6.2 engine and its 2D physics server, against the real `Level` TileMapLayer;
  - the real `Player`, `Dummy`, `Projectile`, `Fx` and `GameCamera`;
  - the real `main.tscn` for S1, V5 and V6.
- **Fixtures:** none external; no accounts and no seed data. Test worlds are built under a fresh
  root and freed **synchronously** in teardown (`remove_child` then `free()`, not `queue_free`),
so no stale fog instance survives into the next test. U9 uses a seeded
  `RandomNumberGenerator` (seed 2) for reproducibility.

Named level fixtures:
- **Cover block**: tiles x 86–89, rows 16–21, on the top-storey floor (row 22). Since #15
  (`origin/main` @ 8c79fa5) it is stair-fronted on both sides: 82–83 rows 20–21 and 84–85 rows
  18–21 to the west, 90–91 rows 20–21 and 92–93 rows 18–21 to the east. Player at tile x≈80,
  dummy at x≈94: hidden. Player at x≈96 (x 93 is now inside the east stair): visible.
  - The **lit west face** the eye at x≈80 looks at is the west face of the first stair
    (x = 1312 px, tiles (82, 20) and (82, 21)). The cover block's own west face is mostly behind
    the stairs.
  - The **far (east) face** is the cover block's exposed east face above the east stair
    (x = 1440 px, rows 16–19; the spark fixture uses y = 280).
- **Floor B**: rows 44–45 at tile x ≈ 20, away from the shaft (tiles 118–123) and the ladder hole
  (x 96). Player on the ground storey under a dummy on the middle storey: hidden.
- **One-way platform**: `_platform(50,16,11)`. An eye below it sees a point above it.
- **Spawn edge**: `level.player_spawn` (x = 104, eye ≈ (104, 1036)), where the camera is clamped
  to x 0..640. The area an eye-centred rect would miss is on the **right** (x ≈ 424–640) and the
  **top** (y ≈ 728–856). The fixture uses a dummy in open air on the ground storey at x ≈ 600
  (not inside the 0–31 px shell wall), and a tile near the top screen edge.

Columns: **ID**, **Criterion**, **Check (command / action)**, **Expected**, **Evidence**,
**Earliest checkpoint**, **Invalidated by**.

Unit checks (`godot --headless --path . -s tests/test_fog.gd`; evidence in
`test-results/fog-unit/output.txt`):

| ID | Criterion | Check | Expected | Earliest | Invalidated by |
|---|---|---|---|---|---|
| U1 | AC1 walls (geometry) | Polygon from an eye west of the cover block excludes the dummy centre east of it. It includes an open-air point on the same storey. | PASS | step 1 | `line_of_sight.gd`, level solids, physics mask |
| U2 | AC1 floors | A ground-storey eye does not see a point above floor B. | PASS | step 1 | same |
| U3 | D2 | An eye below the one-way platform sees above it. A ladder column does not occlude. | PASS | step 1 | same, tileset collision layers |
| U9 | AC1 both directions (oracle) | the 69 eyes left from rows 20/42/64 every 6 tiles **after excluding eyes inside a `T_SOLID` cell** (§9 accepted risk), × 60 random open-air points per eye from `RandomNumberGenerator` seed 2, inside each camera-derived view rect. Compare `is_point_visible` (exact polygon) with a direct `intersect_ray` from the eye. | false-shown = **0**; false-hidden ≤ 0.2% of truly visible (red-team cycle 4 on the pre-#15 level, 73 eyes, seeds 2–8: 0 false-shown; false-hidden 1/2,429 for seed 2 and 0 for seeds 3–8. On 8c79fa5 the #15 stairs put 4 more sampled eyes inside `T_SOLID`, leaving 69: seed 2 gives 0 false-shown, 1/2,782 false-hidden) | step 1 | `line_of_sight.gd`, ray targets/epsilon, view rect |
| U10 | View rect covers the screen | Real `GameCamera` at the spawn edge: `view_rect()` contains the camera screen rect (x 0..640) and the eye. A dummy in open air at x ≈ 600 on the ground storey, in LOS, is visible. A tile in LOS near the top screen edge is LIT. | PASS | step 2 | `screen_rect`, `main.gd`, camera limits |
| U12 | Moving camera never exposes unfogged terrain (cycle 2 W2, cycle 3 B1) | Real frames: `main.tscn`-like world with `GameCamera` and fog, 120 frames of scripted falls, 200 px look-ahead jumps and one teleport. At each next `process_frame`, read the end-of-frame canvas rect; every tile intersecting it is either LIT by the last classification or inside a drawn REMEMBERED/UNSEEN run. | 0 violations | step 4 | `_draw` runs, classification, camera script |
| U4 | Remembered terrain (D1) | A tile in view is LIT. After moving away it is REMEMBERED. A far tile never in view is UNSEEN. With `start_explored = true`, no tile is UNSEEN. | PASS | step 2 | memory code |
| U5 | Lit face and visible area never fogged (W2) | The west-face tiles of the stair in front of the cover block, (82, 20) and (82, 21), and the floor tile under the player are LIT. Every tile with any corner inside the exact polygon is LIT. | PASS | step 2 | terrain grow, classification |
| U6 | **AC1** | Real `FogOfWar`, `Player` and `Dummy`. Player west of the cover block: after 1 physics and 1 process frame, `dummy.visible == false`. Move to clear LOS: `true`. Move back: `false`. Same for floor B. | PASS | step 3 | `fog_of_war.gd`, `dummy.gd` sample points |
| U7 | Projectiles occluded | A `Projectile` behind cover is hidden; one in LOS is visible. | PASS | step 3 | `projectile.gd`, entity pass |
| U8 | Entities not remembered; Fx occluded; wall sparks kept (W3) | A dummy on a REMEMBERED tile is hidden. An `Fx.spark` on the exposed far (east) face of the cover block (1440, 280) is hidden in the same frame. A spark on the lit west face of the front stair (1312, 336), normal pointing west, is visible. | PASS | step 3 | fog, `fx.gd` spark nudge |
| U11 | No first-frame flash; disabled fog hides nothing (D8, cycle 2 W1, cycle 3 W1/W2) | Own world. (a) With an enabled fog live, spawn a Dummy behind the cover block from a `SceneTree` timer callback: `dummy.visible == false` before any further fog `_process`, and still false after one frame. (b) With no FogOfWar in the tree, a new Dummy is visible. (c) With `enabled = false`, a new Projectile, spark and Dummy are visible. (d) Leftover world: queue-free world 1 with a fog, build world 2 with a fog, wait 2 frames: `hiding_active()` is still true. | PASS | step 3 | `register`, `_live`, `hiding_active` |

Other checks:

| ID | Criterion | Check (command / action) | Expected | Evidence | Earliest | Invalidated by |
|---|---|---|---|---|---|---|
| P1 | AC2 compute budget | `godot --headless --path . -s tests/perf_fog.gd`: full `FogOfWar` tick, **including the incremental run rebuild**, at 234 eyes (all three storeys, every 2 tiles) with the real `GameCamera` following. Prints avg, p99 and max µs, and rows rebuilt per tick. | avg ≤ 2,500 µs and p99 ≤ 4,000 µs. E3 (without the run rebuild): avg 1,474–1,641 µs, p99 2,511–2,953 µs. The incremental rebuild is estimated at a few hundred µs; not yet measured. | `test-results/fog-perf/output.txt` | step 5 | any fog compute or run-rebuild change, level geometry, Godot version |
| B1 | DoD build | `godot --headless --path . --import --quit` | exit 0, no `SCRIPT ERROR` / `Parse Error` | `test-results/fog-build/output.txt` | every step; final | any script change |
| S1 | DoD smoke (fog wired into main) | `godot --headless --path . --quit-after 300` | exit 0, no errors | `test-results/fog-smoke/output.txt` | step 4 | `main.gd`, any fog script |
| R1 | Regression: raid rules unaffected by entity registration | `godot --headless --path . -s tests/test_raid.gd` (it builds its own world from `PLAYER_SCENE`, without `main.tscn` or a fog) | all PASS | `test-results/raid-regression/output.txt` | step 4 | `dummy.gd`, `player` scene, raid scripts. Fog wiring in `main.gd` is covered by S1, V5 and V6, not R1 (cycle 4 M4). |
| R2 | Regression: inventory and `TEST_CMD` | the new `hive.conf` `TEST_CMD`, run verbatim | exit 0 | `test-results/test-cmd/output.txt` | step 6 | `hive.conf`, any test |
| V5 | AC1 and remembered terrain (visual) | windowed: `godot --path . -s tests/capture_fog.gd`. Instantiates `main.tscn`, places the player and dummy at the fixtures, and saves the viewport image. | `behind-cover`: no dummy, terrain past the block dimmed or opaque, lit wall face bright. `in-los`: dummy drawn. `memory`: remembered dim versus unseen opaque. `spawn-edge`: right and top screen edges fogged correctly; the open-air dummy at x ≈ 600 is drawn when in LOS. | `test-results/fog-behind-cover/screenshot.png`, `fog-in-los/`, `fog-memory/`, `fog-spawn-edge/` | step 5 | `_draw`, colours, `main.gd` |
| V6 | **AC2** with the real renderer (D9) | same capture script, phase 2: 30 s at 640x360 (1280x720 window, integer scale), teleporting the player along a scripted path through all storeys every 0.25 s **while holding fire with the dummy present**; records `delta` per frame after a 60-frame warm-up. **Six alternating runs: baseline, fog, baseline, fog, baseline, fog** (`enabled = false` is the baseline), inside one process after one discarded warm-up run (cycle 4 W2). | Total hitches (`delta > 1.5/60 s`) over the 3 fog runs ≤ the total over the 3 baseline runs, and median-run mean frame time with fog ≤ baseline + 1.0 ms. Output records every run's **absolute hitch count** and mean. | `test-results/fog-frametime/output.txt` | step 5 | any fog change, `main.gd`, renderer settings |
| H1 | AC2 and look (human gate) | Prerequisite: PR open with V5/V6 evidence. Human action: the owner runs `godot --path .`, walks all three storeys, hides the dummy behind the cover block and floor B, fires at walls, and checks the 16 px fog look (D7). | Enemy appears only in LOS. Memory reads clearly. No visible stutter. | owner's PR review comment | human review | any visual change after review |
| H1-post | Post-check | If anything changes after H1, the agent reruns V5, V6 and P1 on the new commit before re-requesting review. | as V5/V6/P1 | as above | after H1 | — |

Notes:
- If a windowed run can't open a display from the agent shell, V5 and V6 are **BLOCKED**, not
  PASS (record the command and raw output). AC2 then rests on P1 + H1, and the PR says so.
- The evidence policy says to clear the whole `test-results/` root first. This deletes the
  `test-results/raid` and `test-results/inventory` evidence already on `main`, which the policy
  intends.
- Do not write the ticket number or an integrated SHA into evidence files (anti-churn rule).
  Record the verified SHA in `[CLOSEOUT]`.

## 8. Repository-specific considerations (planning.md)

- **Gameplay decisions go into design.md in the same PR:** D1, D2, D3, D4, D5, D7.
- **p1 needs /atlas-plan and /atlas-red-team:** red-team rev 1 returned BLOCKING (B1, B2). Rev 2
  addresses every finding: B1 → target set (c) + U9; B2 → `screen_rect` + U10; W1 → clipped-ray
  contract; W2 → tile classification + U5; W3 → spark nudge (rev 3) + U8; W4 → rebased onto ed10dd8;
  M1 → E3 re-measured with plan parameters; M2 → one directory per test; M3 → baseline-relative
  V6; M4 → noted exclusion.
- **project.godot hot file:** not touched, so the ticket is not conflict-risk.
- **Server authority:** fog decides no outcome (D6).
- **Debug gating:** no debug inputs are added.
- **Pixel grid:** fog is drawn on 16 px tile rects, aligned to the grid.

## 9. Risks

- The eye can sit inside a solid for a frame (a ladder exit, or a jump into a ceiling).
  `hit_from_inside` is false, so the polygon is momentarily wide. Accepted for the prototype and
  noted in the PR.
- P1 is machine-dependent. E3 (avg ≤ 1.64 ms) plus an estimated incremental rebuild leaves
  modest headroom under 2.5 ms. If the
  scanline classification misses the budget, fall back to classifying every 2nd tick: memory lag
  ≤ 33 ms, while entity visibility still updates every tick.

## 10. Red-team cycle 2 → rev 3 mapping

- B1 → D4 (exact polygon, owner-decided) + U9 asserts false-shown = 0 against the exact polygon.
- W1 → D8 + U11.
- W2 → (superseded in rev 4 by camera-independent whole-level runs) + U12.
- W3 → spawn-edge fixture moved to the right/top edges, open air + U10.
- W4 → D9 (owner-decided); both absolute counts recorded in V6.
- M1 → E1 restated with the seeded result.
- M2 → Floor B fixture at x ≈ 20.
- M3 → assert a single `offset_polygon` result.

## 11. Red-team cycle 3 → rev 4 mapping

- B1 → camera-independent whole-level fog runs (§2 Drawing, §4 `_draw`) + U12 rewritten to use
  real frames.
- W1 → `_live` instance list + synchronous teardown + U11(d).
- W2 → `hiding_active()` requires an enabled fog + U11(c).
- W3 → U9 drops eyes inside solids, threshold 0.2%, false-shown stays at 0.
- M1 → E3 corrected.
- M2 → for the owner's information (D4 fixed): the 3 px nudge culls 7/5,964 visible-face sparks
  and shows 6/1,864 hidden-face sparks. `offset_polygon(+12)` always returned one polygon. U5 rule:
  0 violations.
- M3 → V6 holds fire with the dummy present.

## 12. Red-team cycle 4 (PASS) → rev 5 edits

- W1 → incremental per-row run rebuild over the rect union; included in the P1 timing.
- W2 → V6 uses 3+3 alternating runs and compares totals and medians.
- W3 → D7 listed for owner confirmation at plan approval, before step 4.
- M1 → initial all-UNSEEN state set in `setup`; `is_point_visible` is false before the first
  polygon.
- M2 → stale numbers corrected (P1, §9, §10).
- M3 → U9 says 73 eyes and uses the cycle-4 counts.
- M4 → R1's coverage and invalidators corrected.
- M5 → no runtime assert; take the largest polygon, warn, and check strictly in U5.
