# Technical plan: #161 Overworld slice 3: roaming pirates, turret ship combat and the boarding fight

Status: rev 3 DRAFT, awaiting owner approval (decisions D1-D7 in §3). Red-team cycle 1 FAIL (applied in rev 2),
cycle 2 FAIL (applied in rev 3, not yet re-reviewed), see §7.

Work package: `tkneeland/derelict#161` (p1, `ready-for-agent`, `needs-plan`, assigned agage-JG). Parents: epics #69, #70.
Vision: #1 (Q32 one seamless top-down screen, Q33 hold at risk never the stash, Q39 boarding) and `docs/design.md`
"Overworld (planned)" / "Overworld slice 1 (#157)".

Planning base: `origin/main` @ b2d7dac (#157 merged as c56d013, so `ShipState`, `Sector`, `SpaceMap` exist).
Branch: `feat/161-pirates` cut from `origin/main`. Direct checkout, no integration worktree.
Parallel work touching the same files (no `blocked by` edges, but rebase before the PR):
- #160 overworld slice 2 (schans2, no PR yet): `ship_state.gd`, `space_map.gd`, `profile.gd` save/load, hub refuel price.
- PR #164 raid summary: `raid.gd`, `hud.gd`, `profile.gd`, `boot.gd`, `scavenger.gd`, `mob.gd`.
- PR #137 raid events: `raid.gd`, `main.gd`, `hud.gd`, `extract_zone.gd`, `project.godot`.
- PR #171 stalker: `main.gd` (`_spawn_mobs`). PR #177: `profile.gd`, `stash_screen.gd`.
Keep edits to those shared files small and additive (new functions, guarded branches), put the bulk in new files.
Not conflict-risk: `project.godot` is not edited (`fire`, `aim_*`, `move_*`, `interact` already exist). If
implementation finds it needs a new input action or autoload, stop and record a `[SCOPE CHANGE]`.

## 1. Intent and contract

The fixed contract is issue #161 (not restated). Criteria as numbered here:

- **AC1** Pirates spawn, chase within their radius, and fire. Shield 0 stalls your engines.
- **AC2** A docked pirate starts the boarding scene. Winning returns you to space with the hold intact; losing
  applies the hold loss.
- **AC3** Headless tests cover the chase radius, the shield and stall rule, the boarding win and loss outcomes, and
  the hold-loss fraction.
- **AC4** `docs/design.md` is updated; tests are in `TEST_CMD`; the full suite passes; there is a screenshot.
- Build items without their own AC, still in scope: 1-3 visible roaming pirates; mouse-aimed turret; shield and hull
  on both sides; boarding interior 1-2 rooms with 2-4 pirates using the raid player and combat code; win = keep
  hold and loot their bodies; loss = lose 50% of hold items at random, respawn at the hub; hull 0 destroys the ship
  (stub allowed, say so in the PR); outcomes decided in nodes a server can own.
- **DoD (repository policy, docs/agents/testing.md, CLAUDE.md, planning.md)**:
  - D-1 build, smoke and every TEST_CMD suite pass (grep clean of `SCRIPT ERROR|Parse Error|FAIL:`).
  - D-2 `docs/design.md` records the decisions below in the same PR.
  - D-3 evidence committed under `test-results/` (root cleared first, one dir per test).
  - D-4 no debug-only input or hint outside `OS.is_debug_build()` (and the debug gate).
  - D-5 server-authority shape: no outcome (hit, damage, stall, boarding, hold loss) decided in drawing or input code.
  - D-6 save compatibility: a profile saved before this change loads with an empty hold; hold round-trips.
  - D-7 PR states the hull-0 stub (no ship types yet) per the ticket.

## 2. Shape

Simulation is split from presentation, as #157 did with `ShipState`:

- `ShipHull` (new, `scripts/overworld/ship_hull.gd`, RefCounted): shield, hull, maxima, regen delay, stall timer.
  `take_hit(damage)` drains shield first and spills the rest into hull; the shield reaching 0 (edge) starts a
  `STALL_TIME` stall. `step(delta)` counts down the stall and regenerates the shield after `REGEN_DELAY` without hits.
  `is_stalled()`, `is_destroyed()`, `restore()`, `to_dict()/from_dict()`. Used by the player ship and every pirate.
- `ShipState` (edit): owns a `hull: ShipHull`; `step()` ignores thrust while `hull.is_stalled()` (turning still works,
  coasting still drags); `hull.step(delta)` runs inside `step`; the static snapshot also stores the hull dict.
- `PirateShip` (new, `scripts/overworld/pirate_ship.gd`, RefCounted): position, heading, velocity, anchor, `hull`,
  fire cooldown and a state `ROAM | CHASE | CLOSE_IN`. `think(delta, player_pos, player_stalled, rng)` returns whether it
  fires this tick. ROAM wanders to random points within `ROAM_RADIUS` of its anchor. CHASE when the player is within
  `CHASE_RADIUS` and outside the hub safe zone; give up beyond `LEASH_RADIUS` or once the player enters the safe zone.
  While the player is stalled it stops firing ("pirates aim to disable") and flies to the player (CLOSE_IN). A stalled
  pirate drifts. Never enters the hub safe zone.
- `SpaceCombat` (new, `scripts/overworld/space_combat.gd`, Node, no input, no drawing): owns the pirates and every
  shot (plain data: position, velocity, damage, ttl, from_player). `spawn_pirates(rng, player_pos)` places 1-3 at
  `Sector.pirate_anchors()` at least `MIN_SPAWN_DIST` from the player. `step(delta, fire: bool, aim: Vector2)` fires
  the player's turret (cooldown), runs pirate AI and pirate fire, moves shots, resolves hits by distance (ship radius),
  removes pirates at hull 0, and emits `boarded(boarders: int, seed: int)` when a pirate is within `BOARD_RANGE` of the
  stalled player, or `ship_lost` when the player's hull reaches 0. These are the outcome decisions a server owns later.
- `Boarding` (new, `scripts/overworld/boarding.gd`, RefCounted, statics like `GuidedRaid`): `static var pending := {}`
  (`{"boarders": int, "seed": int}`; empty = no boarding), `begin(boarders, seed)`, `active()`, `finish()`,
  `configure(level)` (BOARDING layout, lit, no smuggler), `boarders_for(seed)` (2-4), and the pure rule
  `static func hold_loss(hold: Inventory, fraction: float, rng) -> Array[ItemStack]` that removes and returns the lost
  stacks. Constants: `BOARDERS_MIN 2`, `BOARDERS_MAX 4`, `TIME 300.0`, `HOLD_LOSS_FRACTION 0.5`.
- Boarding scene = the raid scene (`scenes/main.tscn`) in boarding mode, so the player, HUD, looting, loot panel,
  fog, pause menu and result screen are the raid's own code:
  - `Level` gets `Layout.BOARDING`: paints one chunk, `data/ship/shuttle_interior.txt` (a `size: 2x1` big room,
    32x9 tiles, one `P`, four `m` spots, an `X` run named COCKPIT, `L` lights, no crates, no doors), parsed with
    `RoomChunk.parse`. It lives outside `data/rooms/` so `RoomLibrary` never puts it in a raid. The BOARDING painter
    sets the static `Level.W/H` to 32x9 (fog and minimap read them), puts the `m` spots into `scav_spawns`, and leaves
    `mob_spawns`, `crawler_spawns`, crates, doors, lair and vault empty.
  - `Main`: in `_enter_tree` checks `Boarding.active()` **before** `GuidedRaid.wanted()` (a replayed tutorial must
    never turn a boarding into the guided map) and calls `Boarding.configure(level)`; skips
    `RoomHistory.remember`; `_spawn_mobs` spawns `boarders` `Scavenger`s (pirate tint, `LootTable.SCAV` bodies) at the
    first N `scav_spawns` and nothing else (no gunners, crawlers, captain); `_on_raid_ended` branches to the boarding
    outcome (below).
  - `Raid`: in boarding mode `raid_duration = Boarding.TIME`; no power switch is created, and `try_interact()` gets a
    null guard on `power_switch` (today it calls `power_switch.try_flip()` unguarded, raid.gd:86, so E would be a
    SCRIPT ERROR); the COCKPIT zone is conditional and opens when every boarder is dead (counted from `register_kill`
    against `boarders`); extracting at the cockpit = **won**; KIA = **lost**; timer expiry = **won** (D3: the boarders
    give up, Q39). No extract XP in boarding (kill XP still counts). On the result screen R still continues; only the
    debug Shift+R restart is disabled in boarding. Result text: "BOARDERS REPELLED - R to continue (space)" /
    "BOARDED: PIRATES TOOK HALF YOUR HOLD - R to continue (hub)". `to_stash()` routes: won -> space at the snapshot
    spot; lost -> stash screen (docked at the hub).
  - **Outcome application** (`Main._on_raid_ended`, boarding branch; battery charge saved and kill XP awarded on both):
    - **won**: `Profile.apply_boarding_win(player.inventory)` = the D1 rule: the bag (with anything looted from the
      bodies) moves into the hold, leftovers stay in the bag; the pouch is untouched; `raid_in_progress` and
      `boarding_in_progress` cleared; saved. The snapshot is the boarding spot with shield full, stall cleared.
    - **lost**: `Profile.apply_boarding_loss(player.inventory, rng)` = the D2 kit rule, then `Boarding.hold_loss`, then
      (the ship is now at the hub) `unload_hold()` of what is left; flags cleared; saved. The ship snapshot is
      rewritten to the hub undock point (`Sector.dock_by_id(&"hub").position + UNDOCK_OFFSET`, heading 0) with a
      restored hull and the current fuel, so undocking from the stash screen puts you at the hub, not where you were
      boarded.
    - **Mode caching:** `Main._enter_tree` caches `boarding := Boarding.active()` (like `guided`) and `Raid._ready`
      caches its own `boarding` flag, both while `pending` is still set. `to_stash()`, the Shift+R gate, the result
      text and the timeout mapping read the cached flag plus `outcome`, never `Boarding.pending`.
    - **Route seam:** pure `Raid.next_scene() -> String` (boarding won -> `SpaceMap.SPACE_SCENE`, boarding lost ->
      stash scene, otherwise today's `raid_from_space` rule) plus a `scene_changer` Callable like SpaceMap's;
      `to_stash()` uses both. T17-T19 assert the route.
    - `Boarding.finish()` (clears `pending`) runs in `_on_raid_ended`, after the outcome is applied, so the next
      derelict dock builds a normal raid.
    - **Unload call site:** `apply_boarding_loss(raid_inventory, rng)` does kit rule -> `hold_loss` -> `unload_hold()`
      -> clear flags -> one `save()`. `resolve_abandoned_raid()` calls the same function, so a live and an abandoned
      loss end in the same state.
    - **Timeout:** the boarding branch maps the timer's MIA to won (resolved one tick late, as today), with the
      "BOARDERS REPELLED" title and the extract sound, not the sting.
    - **COCKPIT label:** `extract_zone.gd` gets a `closed_label` (default "NO POWER"; boarding sets "BOARDERS ABOARD").
  - HUD objective hint in boarding: "Repel the boarders (n left)" until they are dead, then the cockpit hint.
- `Profile` (edit): `hold := Inventory.new(HOLD_SIZE...)` (`HOLD_SIZE = LOADOUT_SIZE`, 10x6), saved as `"hold"`;
  missing key = empty (no version bump, the same pattern as `battery`). Load reads `data.get("hold", [])`, never
  `data.get("hold")`: `_read_grid` rejects a non-array and `load_profile` would then discard the whole profile.
  **Duplication safety (single owner per item):** every transfer is a move through `Inventory` (`_move_all` /
  `remove` then `auto_place`), never a copy; an item is in exactly one of bag, pouch, hold, stash or a body. Each
  outcome is applied and saved in one `save()` together with clearing its in-progress flag, so a crash before the
  save replays the whole outcome once and a crash after it replays nothing. The quit-mid-boarding path runs the
  loss rule once from `resolve_abandoned_raid()` and clears both flags in the same save. New functions:
  `apply_extract_to_hold(raid_inventory)` (D1), `unload_hold()` (hold -> stash, leftovers stay),
  `apply_boarding_win()`, `apply_boarding_loss(rng)` (uses `Boarding.hold_loss`), `lose_ship()` (hold cleared), and a
  saved `boarding_in_progress` flag that `resolve_abandoned_raid()` also resolves as a boarding loss.
- `SpaceMap` (edit): creates `SpaceCombat`; feeds it `fire` (action) and the aim point (mouse in world space, or the
  right stick 80 px out when the pad is the active device, as the raid does); draws pirates, shots, the shield and
  hull bars, `ENGINES STALLED n.ns`, `HOLD n` and the dock hint; refuses `dock()` while stalled; on `boarded` saves the
  snapshot (ship in place, shield full and stall cleared for the return), calls `Boarding.begin(boarders, seed)`,
  `Profile.begin_raid()` (free kit when the bag holds no gun) and `_go(RAID_SCENE)`; `Main._ready` sets and saves
  `boarding_in_progress` alongside `mark_raid_started()`; on `ship_lost` calls `Profile.lose_ship()`, places the ship at the hub with a fresh hull and
  `_go(STASH_SCENE)` (`lose_ship()` empties the hold, so nothing is left to unload). Hub dock also `unload_hold()`s
  and restores the hull (free for now, D6).
- Pirates are respawned on every `SpaceMap._ready` (after every raid, boarding and undock): killed pirates come
  back. Stated in design.md; persistent pirates come with ship state in the save (#160) or later.

### Tuning (first pass, all `const`, recorded in design.md)

| Thing | Value |
|---|---|
| Player shield / hull | 60 / 100 |
| Pirate shield / hull | 30 / 40 |
| Shield regen | 8/s after 3 s without a hit |
| Stall at shield 0 | 6 s, edge-triggered (re-arms once the shield is above 0 again) |
| Pirate close-in speed | 160 px/s, only while the player is stalled (a stalled player drifts ~300 px in 6 s; a pirate at its 260 px fire range reaches the 20 px board range within one stall) |
| Player turret | 10 dmg, 0.25 s cooldown, shot 320 px/s, 1.2 s ttl |
| Pirate gun | 8 dmg, 0.8 s cooldown, 4 deg spread, shot 260 px/s, range 260 px |
| Pirate speed | 110 px/s (player 130: good flying escapes) |
| Pirates per sector visit | 1-3; anchors (2000, 400), (3400, 1300), (1900, 2600) (each >= 900 px from the hub and both derelicts); a pirate spawns at a random point on a 300 px ring around its anchor, picking the ring point farthest from the player; anchors closer than 900 px to the player are skipped unless that would leave 0, in which case the farthest anchor is used (always >= 1 pirate) |
| Roam / chase / leash radius | 400 (from the anchor) / 500 / 750 (pirate-to-player distance) |
| Pirate accel | 200 px/s^2 (reaches close-in speed in < 1 s) |
| Hub safe zone | 300 px around the hub |
| Board range | 20 px from a stalled player |
| Boarders | 2-4; boarding timer 5:00 |
| Hold | 10x6; loss per D7 |

## 3. Decisions (owner confirms at plan review; defaults are what gets built)

- **D1 What fills the hold** (the ticket's hold loss needs one; no ticket builds it). Default: an extract from a raid
  started at a derelict moves the raid bag into the ship's hold instead of the stash (leftovers stay in the bag); the
  pouch is untouched (secure, it stays in the pouch); docking at the hub unloads the hold into the stash (leftovers
  stay in the hold); stash-launched raids keep today's extract-to-stash rule. Follows Q33 and "the ship's hold is at
  risk until you dock". Consequences: your own guns and meds ride in the hold too, so they are exposed to the 50%
  loss; the next derelict or boarding after an unbanked raid is fought with the free pistol kit unless you dock first.
  A won boarding applies the same rule to the bag (looted bodies' items go to the hold).
- **D2 Boarding death and the on-foot kit.** Default: a lost boarding is a death like any other for what you carry
  on foot (bag and worn armor drop as a body, pouch kept; Q42 precedent, no special case), plus the hold loss.
  Alternative: hold loss only, kit kept (the ticket's literal wording; needs a special case in `Main`).
- **D3 Boarding timer.** Default 5:00; time out = the boarders give up and you win (Q39).
- **D4 Hull 0 stub.** Default: the hold is emptied, the loadout is kept, you respawn at the hub (stash screen) in the
  same starter shuttle with full hull, shield and fuel. No ship types exist yet, so "the bad free shuttle" is the
  starter shuttle; the PR says so.
- **D5 Hub safe zone.** Default: pirates never chase into 300 px of the hub (design: the hub is a safe zone).
- **D6 Repairs.** Default: docking at the hub restores shield and hull free for now (Q33 paid repairs come later;
  #160 makes fuel paid and must not be undone on rebase).
- **D7 How "50% of hold items" counts.** Default: a stack is one item; lose `ceil(stacks x 0.5)` stacks chosen at
  random, so a one-stack hold loses it all and a 60-round ammo stack counts like one bandage. Alternative: count units
  (split stacks) or round down (a one-stack hold keeps it). T10 tests whichever is approved.
- **Deferred:** Q39's "the defender controls its doors": the shuttle interior has no doors in this slice; recorded in
  design.md.
- **Quit mid-boarding** resolves on next launch as a lost boarding (D2 rule + hold loss), so quitting is never a
  dodge. Same mechanism as `raid_in_progress`.

## 4. Ordered steps and deliverables

W1 and W2 are independent; W3 needs W2; W4 needs W1-W3; W5 last.

1. **W1 Space combat sim** (new `ship_hull.gd`, `pirate_ship.gd`, `space_combat.gd`; edit `ship_state.gd`,
   `sector.gd` for `pirate_anchors()` and `HUB_SAFE_RADIUS`). Tests T1-T9 in `tests/test_pirates.gd`.
2. **W2 Hold and outcomes in Profile** (edit `profile.gd`; new `Boarding.hold_loss`). Tests T10-T15.
3. **W3 Boarding scene** (new `boarding.gd`, `data/ship/shuttle_interior.txt`; edit `level.gd`, `main.gd`,
   `raid.gd`, `hud.gd` hint, `scavenger.gd` pirate tint flag). Tests T16-T20.
4. **W4 SpaceMap wiring** (edit `space_map.gd`; extract-to-hold branch in `Main._on_raid_ended` when
   `ShipState.raid_from_space`). Tests T21-T24; `tests/capture_pirates.gd`.
5. **W5 Docs and evidence**: `docs/design.md` section "Overworld slice 3 (#161)" with §2 tuning and §3 decisions, and
   update the Persistence bullet for the hold; add `&& godot --headless --path . -s tests/test_pirates.gd` inside the
   `{ ...; }` block of `TEST_CMD` in `hive.conf` (before the closing `; }`, so it is captured and grepped); clear `test-results/`, run build, smoke, TEST_CMD, capture; commit evidence; rebase on
   `origin/main` (and #160 if merged) and rerun.

### Declared scope

In: `scripts/overworld/{ship_hull,pirate_ship,space_combat,boarding}.gd` (+ .uid), `scripts/overworld/{ship_state,
sector,space_map}.gd`, `scripts/meta/profile.gd`, `scripts/main.gd`, `scripts/raid/raid.gd`, `scripts/level.gd`,
`scripts/hud.gd` (hint only), `scripts/mob/scavenger.gd` (tint flag only), `scripts/raid/extract_zone.gd`
(`closed_label` only), `data/ship/shuttle_interior.txt`,
`tests/test_pirates.gd`, `tests/capture_pirates.gd`, `hive.conf` (TEST_CMD append), `docs/design.md`, `test-results/`.
`scripts/meta/boot.gd` only if the abandoned-boarding path cannot live in `Profile.resolve_abandoned_raid`.

Out: heavy weapon on a cooldown; debris-field ambushes; loot from pirates destroyed in space; paid repairs; ship
types and a distinct bad shuttle; a hold grid on the stash screen; ship/combat state surviving a relaunch (#160);
the distress-beacon pirate (#160 stub); networking; `project.godot`; raid balance.

## 5. Verification map

Run surface: **local only**. All headless commands from the repo root. Evidence root `test-results/` (cleared at W5
start). Earliest checkpoint = the deliverable that unlocks it; any edit to the listed files invalidates.

| # | Criterion | Check (in `tests/test_pirates.gd` unless noted) | Expected | Earliest | Invalidated by |
|---|---|---|---|---|---|
| T1 | AC1 spawn | `spawn_pirates` with seeds 1..20 from each return position: hub undock, both derelict undock points, and a spot 100 px from each anchor | always 1-3 pirates; none in the safe zone; >= 900 px from the player whenever any anchor allows it | W1 | space_combat, sector |
| T2 | AC1/AC3 chase radius | pirate-to-player distance 499 / 501 px; then 760 px while chasing | CHASE at 499, ROAM at 501, back to ROAM past the 750 px leash | W1 | pirate_ship |
| T3 | AC1 safe zone | player inside 300 px of hub, pirate 200 px away | pirate does not chase; never enters the zone over 10 s of steps | W1 | pirate_ship, sector |
| T4 | AC1 fire | chasing pirate in range, step 1 s | >= 1 pirate shot exists; none out of range; cooldown respected | W1 | pirate_ship, space_combat |
| T5 | AC3 shield/hull | `take_hit` 25 on shield 20 | shield 0, hull -5 (spill) | W1 | ship_hull |
| T6 | AC1/AC3 stall | shield to 0; `ShipState.step(1, thrust 1, 0)` | `is_stalled`, velocity not increased, fuel not burned; turning works; stall ends after `ShipHull.STALL_TIME` (stepped in small deltas); second hit at shield 0 does not re-stall until the shield regenerated | W1 | ship_hull, ship_state |
| T7 | AC1 turret | `step(fire=true, aim)` hits a pirate placed on the aim line | pirate shield then hull drop; at hull 0 the pirate is removed | W1 | space_combat |
| T8 | disable rule | player coasting at max speed is stalled with a pirate 260 px away; step in 1/60 s ticks | pirates fire no new shots; the pirate reaches board range before the stall ends | W1 | pirate_ship |
| T9 | AC2 trigger | stalled player, pirate within 20 px | `boarded` emitted once with boarders in 2..4 | W1 | space_combat |
| T10 | AC3 hold-loss fraction | `hold_loss` on 10, 5, 1, 0 stacks, seeds 1..20 | (D7 default) 5, 3, 1, 0 lost; lost stacks distinct; the rest untouched; same seed = same result | W2 | boarding, inventory, D7 |
| T11 | AC2 loss applies | `apply_boarding_loss` on a hold of 6 distinct stacks with an empty stash | exactly 3 of the 6 reach the stash, the hold is empty, the other 3 exist nowhere; saved file reflects it | W2 | profile |
| T12 | AC2 win keeps hold | `apply_boarding_win` | hold unchanged | W2 | profile |
| T13 | D-6 save compat | load a v3 file without `"hold"`; round-trip a filled hold | empty hold; identical stacks after reload | W2 | profile |
| T14 | D1 | `apply_extract_to_hold`, then `unload_hold` with a nearly full stash | bag -> hold; pouch untouched; hold -> stash, leftovers stay | W2 | profile |
| T15 | D4 hull 0 | hull to 0 in `SpaceCombat` | `ship_lost`; `lose_ship` empties the hold | W1+W2 | space_combat, profile |
| T16 | AC2 boarding scene | `Boarding.begin(3, seed)`, instantiate `main.tscn` headless | BOARDING layout; exactly 3 `Scavenger`s; no Mob/Crawler/Captain; no PowerSwitch; COCKPIT closed; timer 300 | W3 | main, raid, level, boarding |
| T17 | AC2/AC3 win | kill every boarder via `take_damage`; move a body's gun into the bag with `Looting.transfer`; place player in COCKPIT; step past extract time | zone opens after the last kill; outcome won; prior hold stacks all present; the looted gun is in the hold (not the stash, not the bag); pouch unchanged; both flags cleared; `Boarding.active()` false; `next_scene()` = space and the seam receives it on R; Shift+R does not restart | W3 | raid, main, profile |
| T18 | AC2/AC3 loss | player `take_damage` to death; then instantiate SpaceMap | outcome lost; D7 count lost from the hold, the rest unloaded to the stash; D2 kit rule applied; `next_scene()` = stash and the seam receives it; both flags cleared; `Boarding.active()` false; the new SpaceMap's ship is at the hub undock point with a full hull | W3+W4 | raid, main, profile, space_map |
| T25 | W1 guard | in a boarding scene, call `Raid.try_interact()` | returns false, no SCRIPT ERROR in output | W3 | raid |
| T26 | mode order | profile with `tutorial_done = false` and `Boarding.begin(2, seed)`; instantiate `main.tscn` | BOARDING layout, not the guided map | W3 | main |
| T19 | D3 timeout | set `time_left` to 0.01 and step twice (timeout resolves one tick late) | outcome won, title "BOARDERS REPELLED", `next_scene()` = space | W3 | raid |
| T20 | quit mid-boarding | profile with `boarding_in_progress` saved, `resolve_abandoned_raid` | same end state as T11/T18 (kit rule, hold loss, rest unloaded), applied once; a second call changes nothing | W3 | profile |
| T21 | AC2 space -> boarding | SpaceMap with `scene_changer` seam: stall the player, put a pirate in range, step | `_went == RAID_SCENE`, `Boarding.active()`, snapshot saved | W4 | space_map |
| T22 | AC2 win -> space | after a won boarding, instantiate SpaceMap | ship at the snapshot spot, shield full, hull kept, no pirate within 900 px | W4 | space_map, space_combat |
| T23 | D1 wiring | raid from a derelict ends EXTRACTED via `Main._on_raid_ended` | items in the hold, not the stash | W4 | main |
| T24 | dock while stalled | stalled ship at the hub | `dock()` false | W4 | space_map |
| AC4a | screenshot | `godot --path . -s tests/capture_pirates.gd` (needs a display) | `test-results/pirates-space/screenshot.png` (pirates, shots, shield/hull bars, stall text) and `test-results/pirates-boarding/screenshot.png` | W4 | space_map, level, data/ship |
| D-1 | build | `godot --headless --path . --import --quit` | exit 0, no `SCRIPT ERROR`/`Parse Error` | each W | any script |
| D-1 | suite | `TEST_CMD` from `hive.conf` (incl. `test_pirates.gd`, `test_overworld.gd`, `test_profile.gd`, `test_raid.gd`, `test_flow.gd`) | exit 0, grep clean; output saved to `test-results/pirates-test-cmd/output.txt` | W5 | anything |
| D-1 | smoke | `godot --headless --path . --quit-after 300` | no script errors; output to `test-results/pirates-smoke/output.txt` | W5 | anything |
| D-4 | debug gating | `git diff origin/main -- scripts \| grep -n "is_debug_build\|Debug"` review | every debug key/hint gated | W5 | any script |
| D-2/D-7 | docs | diff of `docs/design.md`; PR body | slice 3 section with tuning and D1-D7, doors deferred, pirates respawn per map load; hull-0 stub stated | W5 | docs |

No real external dependency (local only). Fixtures: tests write `user://test_pirates_tmp.json` and delete it at the
end, and reset `ShipState.snapshot`, `ShipState.raid_from_space` and `Boarding.pending` before and after each test.
Seeds are fixed in tests.

**Human gate (not a PASS criterion):** owner playtest at human review. Prerequisite: PR open, branch checked out.
Action: `godot --path .`, fly from the hub toward a derelict, fight a pirate, let your shield drop, get boarded,
win once and lose once. Expected: chase/turret feel, a stall you notice, boarding fight in the shuttle interior,
hold count halves on loss. Post-check: owner comment on the PR; tuning changes become a follow-up commit.

**Candidate evidence from planning:** none (no check was exercised while planning).

## 6. Risks

- Merge conflicts with #160, #164, #137, #171, #177 in `raid.gd`, `main.gd`, `hud.gd`, `profile.gd`,
  `docs/design.md`: rebase right before starting and before the PR; rerun the full suite after each rebase.
- `Raid` assumes a power switch and extracts from an assembled map; boarding mode must not spawn the switch at (0, 0).
- `Main` assumes the profile loadout is the raid bag; boarding with an empty bag must issue the free kit
  (`Profile.begin_raid()` before the scene change), or the player is unarmed.
- Static state (`ShipState.snapshot`, `raid_from_space`, `Boarding.pending`) leaks between tests; reset it.

## 7. Red-team record

Cycle 1 (fresh `atlas-red-team-reviewer`, contract + rev 1 + repo): **FAIL**. Applied in rev 2:
- B1 lost boarding reappeared at the boarding spot: the snapshot is rewritten to the hub undock point; T18 checks it.
- B2 bag and pouch after a win undefined: win = D1 rule (bag -> hold, pouch untouched, flags cleared); T17 checks the
  looted gun lands in the hold.
- W1 unguarded `power_switch.try_flip()`: null guard + T25. W2 R stays the continue key; only Shift+R is disabled.
- W3 item counting raised to decision D7. W4 `Boarding.finish()` placed in `_on_raid_ended`; boarding checked before
  the guided raid; T26.
- Minor: BOARDING painter markers and `Level.W/H`; `data.get("hold", [])`; hold unloaded after a lost boarding;
  duplication-safety argument; pirates respawn per map load stated; stall 6 s and close-in 160 px/s so boarding
  happens within one stall; doors deferred; D1 side effects spelled out.

Cycle 2 (fresh reviewer, rev 2): **FAIL**. Confirmed the cycle-1 fixes hold. Applied in rev 3 (not re-reviewed):
- B1 route and Shift+R read `Boarding.pending` after `finish()` cleared it, and `to_stash()` had no seam: mode cached
  in `Main._enter_tree` / `Raid._ready`; pure `Raid.next_scene()` + `scene_changer`; T17-T19 assert the route.
- W1 T6 now uses `ShipHull.STALL_TIME`. W2 anchors defined, always >= 1 pirate, T1 from every return position.
  W3 `unload_hold()` pinned inside `apply_boarding_loss`, shared by the abandoned path; T11/T20 aligned.
- Minor: T19 steps twice and maps MIA to won with its own title and sound; COCKPIT `closed_label` (adds
  `extract_zone.gd` to scope); D7 in the docs check; radii defined (anchor vs pirate-to-player); TEST_CMD goes inside
  the braces; pirate accel 200 px/s^2 and T8 checks board range within one stall.
