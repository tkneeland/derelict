# Technical plan: #36 Multiplayer epic (dedicated headless server with 2+ clients in one raid)

Status: **APPROVED rev 3** (schans2, 2026-11-15). Red-team findings addressed; owner answers in §9.

Work package: `tkneeland/derelict#36` (epic; p1, `ready-for-agent`, `needs-plan`, assigned to schans2).
Planning base: `main` @ 70dde77. Related: #154 (slice 1, closed), #197 (slice 1 hardening, closed), #155 server-owned
profile and #156 Steam login (agage-JG, `Part of #36`), #81 live raid instances (depends on #36), open PR #164 for
issue #139 (raid summary; touches `player.gd`, `projectile.gd`, all mob scripts, `raid.gd`, `grenade.gd`, `hud.gd`,
`profile.gd`, `boot.gd`, `dummy.gd`, `tests/test_events.gd`, `tests/test_extracts.gd`, `tests/test_result_screen.gd`;
adds `scripts/raid/raid_stats.gd` and `raid_summary.gd`).

## 1. Intent and relationship to the contract

The fixed contract is issue #36; it is not restated. Its body asks for planning of five questions before any tickets.
**All five are already decided and recorded** in `docs/design.md` "Networking (#154)", and three are built:

| #36 question | Decision | Built? |
|---|---|---|
| Q1 networking approach | N1 (SceneMultiplayer over ENet, server peer 1, own per-peer snapshots, no MultiplayerSynchronizer), N2 rates | Yes, #154 |
| Q2 client prediction | N4 prediction and reconciliation, N5 puppet interpolation | Yes, #154/#197 |
| Q3 server-side bullet replication | N6 (bullets only on the server; spawn events; cosmetic client copies; no lag-comp rewind) | **No** (S2) |
| Q4 interest management for fog | N7 (`NetServer.relevant()` filter; server-side sight by the fog's rule; "gone" notices; no grace) | Seam only; filter returns `true` |
| Q5 2-client headless harness | N9 in-process (`tests/test_net.gd`) and process-level (`tests/test_net_processes.gd`) | Yes |

So this plan does not reopen N1-N10. It turns the epic's remaining outcome, "2+ clients in one raid" meaning a real
raid and not only movement, into an ordered set of child work packages with interfaces, decisions and a verification
map. It creates no tickets; the children in §5 are filed after publication (§10).

Owner decisions this plan builds on (#1 grill rounds 11-14; not all are in design.md yet, see D2):
online-only, server is the source of truth for saves (#155), Steam login (#156); **Q14** raids are PvPvE, friendly fire
off only inside a party or alliance; **Q17** anti-cheat is server authority plus fog culling; **Q18** a dead player's
everything-but-the-pouch stays on the body, lootable by anyone; **Q20** up to 8 players per raid; **Q23** a
disconnected player's body stays and can be killed, reconnect within 2 min, else dead at raid end.

## 2. Epic exit criteria (approved, H8)

- **E1** A headless dedicated server runs one full raid (the same assembled derelict as single-player: mobs, crates,
  doors, extracts, raid timer, events) for 2-8 clients.
- **E2** Clients shoot mobs and each other (PvPvE); every hit, damage, death, loot move, door, extraction and raid
  result is decided on the server. No client message can set a position, HP, inventory, outcome or result.
- **E3** Interest management: no leak (defined in §4 N7a) of an entity out of a peer's server-side sight ever reaches
  that peer, through any outgoing channel.
- **E4** Each client sees a playable raid: own prediction, puppets, mobs, bullets, fog, darkness, HUD, loot panel,
  result screen.
- **E5** A raid result per player is handed to a server-side seam that #155 persists (this epic does not build the
  profile store).
- **E6** Single-player (no flags) is unchanged; full suite passes; `docs/design.md` records every decision.
- Out of the epic (each has or gets its own ticket): Steam login and reconnect identity (#156), server-side profile
  persistence (#155), live instances / join-in-progress (#81), parties, truce and alliance (Q15, design.md "Social"),
  proximity chat (Q24), matchmaking and the server fleet (Q16), lag compensation (H2), more than one raid per process.

## 3. Current state (planning read, `main` @ 70dde77)

- Slice 1 is merged: `scripts/net/{net_raid,net_server,net_client,net_input,net_launch}.gd`, `scenes/net_raid.tscn`,
  `Player.NetRole {OFFLINE, SERVER, PREDICTED, PUPPET}`, `step_movement`, `get/set_move_state`, `puppet_entry`,
  `apply_puppet`. `PROTOCOL_VERSION := 2`. `MAX_PEERS := 8`. `NetServer.relevant()` returns `true`.
- **The server's `sent` record is not a leak detector.** `NetServer.Peer.sent` (`net_server.gd:36-37`, filled at
  `:172`) keeps only `[tick, ack, own state]` per snapshot: no puppet entries and no events. E3 needs a new capture
  (N7a).
- **Combat reads globals.** `Player._update_gun` reads `Input.is_action_pressed("fire")`/`"reload"` directly; the med
  cancel (`player.gd:1022`) and the armor-equip cancel (`:1085`, `:1105`, `:1108`) read `fire`, `jump` and `move_up`
  from `Input` too. `_fire()` rolls spread with `randf_range`, spawns `Projectile` into `get_parent()`, and calls
  `CombatFeedback` and `Sfx`. `_unhandled_input` returns early for any network role (slice 1: no weapon keys,
  flashlight, battery). `Player._ready` equips a default SMG when `guns` is empty (`player.gd:188-189`).
- **Projectiles cannot hit players.** `Projectile.HIT_MASK = WORLD | ENEMY`; players are on `Layers.PLAYER`. PvP needs a
  server-side mask that includes `PLAYER` (shooter excluded by RID, as today).
- **Mobs have one target.** `Mob.target: Player` (75 `target` references across `scripts/mob/*.gd`); `Main._spawn_mobs`
  sets `target = player` for every kind, the swarm, the captain and the stalker.
- **Raid rules are single-player.** `Raid` holds one `_player`, one `extract_progress`, one `outcome`, XP and the body
  drop; `Main._on_raid_ended` writes `Profile.current`. `Looting` binds one player and uses `Profile.current.pouch`.
  `Raid.NORMAL_DURATION = 1200.0`, `BOSS_DURATION = 1800.0` (`raid.gd:12-14`). `ExtractZone.SMUGGLER_FEE = 250`.
  PR #164 adds `RaidStats` (per-raid kills by type, killer, damage taken, items, XP), filled by `Raid`.
- **Fog has a static registry.** `FogOfWar._live`, `register`, `hiding_active` and `point_in_sight` are static and global
  across worlds. Static callers outside `scripts/fog/`: `stalker.gd:195-196`, `sfx.gd:111`, `combat_feedback.gd:47`,
  `tutorial/tutorial_prompts.gd:204` (queries) and the `register` calls in `dummy.gd`, `fx.gd`, `fx/world_label.gd`,
  `fx/combat_feedback.gd`, `loot/loot_container.gd`, `mob/mob.gd`, `projectile.gd`, `weapons/grenade.gd`.
  `LineOfSight.polygon(space, eye, view, ...)` is reusable on the server. `GameCamera.max_look_ahead = 80.0`.
- Godot's `ENetMultiplayerPeer` already sends reliable and unreliable traffic on separate system channels, so
  ordering between a reliable event and an unreliable snapshot is not guaranteed; a rule is needed (N11).
- Static state shared by harness branches (documented in `tests/test_net.gd` header): `Level.W/H`, `RoomLibrary`,
  `Sfx`, `CombatFeedback` statics, `Profile.current`, autoloads.
- Profile saves are versioned JSON, `Profile.VERSION = 3`; versions 1 and 2 still load and migrate.
- Baseline (candidate evidence, §7 CE1): `tests/test_net.gd` passes on 70dde77.

## 4. Decisions (approved; written to design.md "Networking" by the slice that builds each)

- **N3a Intents (amends N3).** Discrete actions that are not per-tick controls (open/close a container, move a stack,
  drop, equip, quick-use an item, toggle a door, interact, swap battery) go in one second `any_peer` RPC,
  `_net_intent(Variant)`, reliable, rate-limited per peer (20/s; excess counted and dropped). An intent names an
  action and item/entity ids only; never a position, count result, HP or outcome. Received intents are **queued, not
  applied in the RPC handler**: at the start of each server physics tick, before any avatar steps, the server applies
  the queue in a fixed order (ascending peer id, then arrival order within a peer). Each is validated for sender
  (only `get_remote_sender_id()`), reach (the avatar's server position at that tick), ownership (the item is in a
  container that avatar may touch) and state, then applied or rejected (counted). N3's "only `any_peer` method" becomes
  "the only two". Per-tick combat controls (fire held/pressed, reload, melee, weapon slot, flashlight) go in the input
  frame, not intents.
- **N3b Input frame v3.** `[seq, move_x, move_y, buttons, aim, slot]`: buttons add fire held, fire pressed, reload
  pressed, melee pressed, flashlight pressed; `slot` is the selected weapon slot (0-2, clamped). Protocol 3.
- **N7a Leak capture and leak definition (E3).** Every server-to-client payload leaves through one function,
  `NetRaid._send(peer, kind, payload)`, for every kind: snapshot RPC, N11 events, `raid_info`, and intent replies and
  container contents (S5). In debug builds only (`OS.is_debug_build()` and a test flag), `_send` appends
  `[server tick, kind, deep copy of payload]` to a bounded per-peer `outbox` ring (about 10 s). Leak checks read the
  outbox and the server's ground truth for the same tick. For viewer V and an entity X that the server's sight rule
  says V cannot see at tick T (and that V has not opened, for containers), a **leak** is any of, in any payload to V
  at T:
  - X's entity id used as an entity key (a snapshot entry, an event's subject or target, a container or door id);
  - X's position or hitbox: any `Vector2` within 2 px of X's server position or inside X's hitbox, except a positional
    sound cue (N7: cues carry a position and no id);
  - a damage, hit or death event naming X as attacker or source (the victim learns only damage amount and direction);
  - the contents of a container (crate, mob body, player body, pile) V has not opened while in reach;
  - the state (open/closed, broken, contents count, loot marker) of a body, pile or door out of V's sight.
  A bullet that enters V's view is not a leak of its shooter, provided it carries no shooter id (N6).
- **N11 Events.** One-shot server-to-client messages (bullet spawn, hit, despawn; "gone"; sound cues; damage taken;
  death; container contents; result) go in one `authority` reliable RPC, `_net_event(Variant)`. Each event carries the
  server tick it happened on. **Ordering rule:** the client keeps, per entity, the tick of the last "gone" it received
  for it; a snapshot whose server tick is lower than that entity's gone tick has its entry for that entity ignored (it
  was sent before the entity left sight), while a snapshot with a higher tick re-adds it (it came back into sight).
  Events for one entity are applied in tick order. A client fast-forwards a cosmetic bullet by the ticks it arrived
  late. Rejected: resend-until-acked inside snapshots (adds an ack to the input frame; revisit only if loss tests show
  late bullets).
- **N12 Spread (owner change 2026-11-15).** In network roles the server's spread angle comes from a hash of (raid seed,
  a per-raid server-secret salt, peer id, input `seq`). The salt is drawn from a crypto RNG when the server starts, is
  never sent to any client and never logged, so a client cannot predict the spread and pre-cancel it with a forged aim.
  The shooter's client draws its own predicted shot at once with plain random spread and, when the server's spawn event
  (N11) for that (shooter, `seq`) arrives, snaps its cosmetic bullet to the server's origin and direction. OFFLINE keeps
  `randf` exactly as today.
- **N13 Server sight rect.** The server computes each peer's sight with `LineOfSight` from the avatar's shoulder eye in
  a fixed rect centred on the avatar: 640x360, plus the fog's `VIEW_GROW` (32 px) and the camera's `max_look_ahead`
  (80 px) on each side. The client's fog never shows terrain or entities outside it.
- **N14 Mob targets.** A mob considers every live avatar it can notice (sight or hearing by today's rules) and fights
  the nearest noticed one; it re-picks only when its target dies, leaves or is lost for its existing memory time.
  Single-player passes one avatar, so behaviour is unchanged.
- **N15 Server loadout until #155 (H9, owner addition 2026-11-15).** Each avatar spawns with a fixed kit built on the
  server: a pistol, an `ammo` item stack of 3 pistol magazines, one bandage, an empty pouch, and a credit balance of
  `ExtractZone.SMUGGLER_FEE` (250, enough for one smuggler exit). Perks and level use the defaults on the server (level
  1, no perks) until #155. The kit's inventory and guns are set and `equip()`ped **before** the avatar is added to the
  tree, so `Player._ready`'s default SMG (`player.gd:188-189`) never applies. The server never reads `Profile.current`;
  nothing from the client's local profile is sent or trusted.
- Records with no new decision, written to design.md by the slice that builds them: Q14 PvPvE and friendly fire,
  Q18 body loot, Q20 8 players (already `MAX_PEERS`), Q23 disconnect body.

## 5. Child work packages, order and dependencies

Seams (W*) are offline refactors with single-player behaviour pinned by tests; they touch no `net_raid/server/client`.
Network slices (S*) all edit `net_raid.gd`, `net_server.gd`, `net_client.gd` and bump `PROTOCOL_VERSION`, so they run
**strictly one at a time** in order.

**"Pass unchanged"** in any AC below means both: the named test files are byte-identical to the base
(`git diff --exit-code main -- <test files>` exits 0), and they pass.

**File ownership and order.** Pairs that share a file never run at the same time:

| Seam | Files it edits | Shares a file with |
|---|---|---|
| W1 | `player.gd`, `projectile.gd`, `net/net_input.gd`, `inventory/quick_slots.gd`, `weapons/gun_def.gd`, `weapons/grenade.gd` | W4 (`quick_slots.gd`); #164 (`player.gd`, `projectile.gd`, `grenade.gd`) |
| W2 | `mob/*.gd`, `main.gd` | W3 (`main.gd`), W5 (`stalker.gd`); #164 (mob scripts) |
| W3 | `raid/*.gd` (builds on #164's `raid_stats.gd`), `main.gd`, `tutorial/tutorial_prompts.gd` (setup signature only) | W2 (`main.gd`), W5 (`tutorial_prompts.gd`); #164 (`raid.gd`, tests) |
| W4 | `loot/{looting,loot_panel,loot_container}.gd`, `inventory/{quick_slots,inventory,item_stack}.gd`, `door.gd`, `vault_door.gd`, `tests/data/` | W1 (`quick_slots.gd`) |
| W5 | `fog/*.gd`, `mob/stalker.gd`, `sfx.gd`, `fx/combat_feedback.gd`, `tutorial/tutorial_prompts.gd`, and the `register` call sites listed in §3 | W2 (`stalker.gd`), W3 (`tutorial_prompts.gd`); #164 (`stalker.gd`, `grenade.gd`, `projectile.gd`) |

Derived order:

```
Wave 0 (now):                W4
Wave 1 (after #164 merges):  W5  ∥  W1 (after W4)  ∥  W3
Wave 2:                      W2 (after W3 and W5)
Network chain:  W1 → S2 → S3 (also W5) → S4 (also W2) → S5 (also W4) → S6 (also W3) → S7
```

W1, W3 and W5 rebase on `main` after #164 merges and are not started before it (R2). W3 builds its per-avatar result
on #164's `RaidStats` (one `RaidStats` per avatar run) instead of a new type. Every child is `p1`, `Part of #36`. Each
child's PR updates `docs/design.md` in the same PR.

### W1 Combat input seam (offline)
- **Scope:** `scripts/player.gd` combat and cancel logic reads a frame instead of `Input` (fire held/pressed, reload,
  melee, slot, flashlight, plus the jump/up edges the cancels use) the way slice 1 did for movement: `_update_gun`,
  the med cancel (`:1022`), and the armor-equip cancel (`:1085`, `:1105`, `:1108`). OFFLINE builds that frame from
  `Input` exactly as today. Gun timers stepped by the frame; `_fire` takes the spread angle from a provider (OFFLINE:
  `randf`; network: N12). Projectile `hit_mask` settable per shot (default unchanged). `scripts/net/net_input.gd` gains
  the v3 fields and bits (encode/decode only; not sent yet). `scripts/inventory/quick_slots.gd` for its 3 `Input`
  reads. `grenade.gd` and `gun_def.gd` only if the throw or fire path needs the frame.
- **AC:** W1.1 a golden combat trace recorded on `main` before the change is identical after it. The trace's script
  covers: firing (semi and auto), reload, weapon switch, a med started then cancelled by fire and by jump, an armor
  equip started then cancelled by a new fire press and by up; it records per tick ammo, shots, projectile origins and
  directions (spread forced to 0), reload, med and equip state and aim. W1.2 `test_guns`, `test_melee`, `test_player`,
  `test_meds`, `test_equip`, `test_quick_keys`, `test_move_trace` pass unchanged. W1.3 `NetInput` v3 round-trips and
  rejects malformed v3 frames.
- **Exclusions:** no `net_raid/server/client` change; no protocol bump.

### W2 Mob multi-target seam (offline)
- **Scope:** `scripts/mob/*.gd` (`mob`, `crawler`, `scavenger`, `spitter`, `brute`, `captain`, `stalker`,
  `stalker_dread`, `acid_spit`) and `scripts/main.gd`: replace `target: Player` with a target set (N14). Hearing of
  footsteps and shots from every avatar.
- **AC:** W2.1 `test_mob`, `test_crawler`, `test_scav`, `test_spitter`, `test_brute`, `test_boss`, `test_stalker`,
  `test_swarm` pass unchanged. W2.2 new `tests/test_mob_targets.gd`: two offline Players, a mob engages the one it
  notices, switches when that one dies, ignores one behind a wall.

### W3 Per-avatar raid runs (offline)
- **Scope:** split `scripts/raid/raid.gd` into the shared raid (clock, zones, power switch, events, smuggler) and a
  per-avatar run (extract progress, outcome, kills, XP, body drop). Each run owns one `RaidStats` (from #164), which
  becomes the result value: outcome, extract id, inventory, XP, kills, killer. `Main` keeps exactly one run and reads
  the result from its `RaidStats`.
- **AC:** W3.1 `test_raid`, `test_extracts`, `test_flow`, `test_xp`, `test_events`, `test_vault`,
  `test_raid_summary`, `test_result_screen`, `test_tutorial` pass unchanged (as of #164 merged). W3.2 new
  `tests/test_raid_runs.gd`: two runs in one raid extract independently, a timeout makes every unfinished run MIA, one
  run's death does not end the other's, and each run's `RaidStats` counts only its own kills.

### W4 Raid intent seam (offline)
- **Scope:** `scripts/loot/{looting,loot_panel,loot_container}.gd`, `scripts/inventory/{quick_slots,inventory,
  item_stack}.gd`, `scripts/door.gd`, `scripts/vault_door.gd`: every in-raid inventory or door change goes through
  `RaidIntents.apply(actor, intent) -> bool` with the validation of N3a (reach, ownership, state). OFFLINE applies
  locally through the same validator. Per-raid item instance ids (not saved) give each stack one owner; the `Profile`
  save format is unchanged (planning.md: duplication safety and save compatibility).
- **AC:** W4.1 `test_loot`, `test_inventory`, `test_bag`, `test_stack_split`, `test_quick_keys`, `test_doors`,
  `test_vault`, `test_meds`, `test_grenades`, `test_profile` pass unchanged. W4.2 new `tests/test_raid_intents.gd`:
  out-of-reach, not-owned, duplicate-id and double-apply intents are rejected and leave every inventory unchanged.
  W4.3 a version-2 save (`Profile.VERSION` 2, before the #100 XP migration) committed as
  `tests/data/profile_v2.json`, written by hand from the v2 field set the current `Profile.load` accepts, loads
  offline with its stash, loadout and pouch intact and is re-saved as version 3.

### W5 Fog per-world scoping (offline)
- **Scope:** `scripts/fog/fog_of_war.gd`: `_live`, `register`, `hiding_active`, `point_in_sight` scoped to a
  `World2D` (the static API takes the caller's world, or a node to read it from), so two client branches in one
  process never hide each other's entities. Update every caller: `stalker.gd:195-196`, `sfx.gd:111`,
  `combat_feedback.gd:47`, `tutorial_prompts.gd:204` and the `register` call sites (§3). Expose the sight computation
  as a pure function the server can call (eye, view rect, space state) without a camera or texture.
- **AC:** W5.1 `test_fog`, `test_dark`, `test_labels`, `test_minimap`, `test_sfx`, `test_stalker`, `test_feedback`,
  `test_tutorial` pass unchanged. W5.2 a unit with two worlds: an entity in world B is not hidden by world A's fog, and
  a sound in world B is not muffled by world A's fog.

### S2 Networked shooting and PvP (needs W1)
- **Scope:** protocol 3, N3b, N7a's `_send` and outbox, N11 events, N12, N15 kit. Server avatars run the gun from the
  frame; server `Projectile` mask includes `PLAYER` (shooter excluded); `Player.take_damage` with armor on the server;
  HP, ammo, reload, slot in the own-state part of the snapshot; death → avatar KIA, removed from play, a body container
  holding its kit minus pouch (Q18; looting it arrives in S5); damage and death events to the victim. Client: local
  predicted shot with random spread, snapped to the server's spawn event; remote shots from spawn events; HUD HP/ammo
  from own state. Extract the harness into `tests/net_harness.gd` (not `test_`-prefixed, so `run_all.sh` does not run
  it alone). S2 does not need W5: it runs no client fog.
- **AC:** S2.1 A shoots B: B's server HP falls by the gun's damage per hit and both clients drew the bullet. S2.2 B
  dies at 0 HP and a body exists on the server. S2.3 forged traffic changes nothing: a damage/HP/kill message, an
  `rpc_id` event from a client, a fire flood (fire pressed every tick never exceeds `fire_rate`; ammo never below 0;
  reload time honoured), an out-of-range slot. S2.4 when the server's spawn event arrives, A's cosmetic bullet for that
  (shooter, `seq`) moves to the server's origin and direction (within 0.01 px and 0.001 rad); the salt never appears
  in any outbox payload or log; and a client that sends the aim the unsalted hash would need to cancel spread still
  gets a spread shot (the server's direction differs from the forged aim by the salted roll). S2.5 the slice-1 checks
  (`test_net.gd`) still pass at protocol 3. S2.6 `tests/test_net_capacity.gd`: 8 real ENet client peers join one
  server and all receive snapshots; a 9th connection is refused and the 8 are unaffected. S2.7 the server never reads
  `Profile.current` (the harness sets it to a sentinel profile and asserts it unchanged and unread).
- **Exclusions:** mobs, loot UI, doors, fog on the client, extracts.

### S3 Interest management (needs S2, W5)
- **Scope:** `NetServer.relevant()` implemented with N13 and the fog rule (shoulder eye; solid tiles and closed doors
  block); "gone" notices and N11's ordering rule; bullets entering view without shooter id (N6); gunshot sound cues as
  positional events; the client runs `FogOfWar` on its predicted avatar for terrain and presentation (W5).
- **AC:** S3.1 with a wall between A and B, no payload in A's outbox (N7a) for the hidden interval contains a leak of B
  (every N7a clause checked, every payload kind); the check is also run on A's received record. S3.2 when B steps into
  sight A gets B within one snapshot, and a "gone" when B leaves, after which A has no B puppet. S3.3 a snapshot built
  before the "gone" but delivered after it (injected by the harness) does not re-create B's puppet; one built after B
  re-enters sight does. S3.4 a bullet fired by an unseen B reaches A with no shooter id, only from where it enters A's
  view. S3.5 A hears B's unseen shot as a positional cue with no entity id, and a hit on A by an unseen B tells A the
  damage and direction only.

### S4 Mobs on the server (needs S3, W2)
- **Scope:** the server spawns mobs exactly as `Main._spawn_mobs` (same seeds), all kinds incl. swarm, captain,
  stalker; mob entries (kind, id, position, facing, anim state, HP fraction) through `relevant()`; client mob puppets
  (presentation only, no collision or AI); mob bullets and acid via N6/N11; mob noticing uses the server-side
  flashlight state from W1's flashlight bit. Raid events (surge spawns) server-side. Kills credit the avatar that dealt
  the killing hit.
- **AC:** S4.1 a mob notices and damages the nearer of two avatars. S4.2 no leak (N7a) of an out-of-sight mob or mob
  body in any payload. S4.3 a mob killed by A becomes a body on the server and A's run gets the kill XP. S4.4 server
  tick time with 8 avatars (test avatars, `remote = false`) and the full seed-4242 mob roster: `test_net_mobs.gd`
  **prints** p50/p95 over 600 ticks and never fails on it (report-only in the suite, where machine load varies); the
  separate non-suite check `tests/perf_net_server.gd` (named like `perf_raid.gd`, so `run_all.sh` skips it) asserts
  p95 < 16.6 ms and is run by hand before the S4 PR, its output committed as evidence. S4.5 snapshot size: the
  largest snapshot sent to any peer over the run, measured as `var_to_bytes(payload).size()` at `_send`, is within the
  R4 budget, and the test prints the max and p95.
- May split into S4a (regular mobs) and S4b (captain, stalker, events) if the S4 packet exceeds one PR.

### S5 Loot, inventory and doors (needs S4, W4)
- **Scope:** N3a `_net_intent` with its tick-boundary queue; server-owned per-avatar inventory, pouch and armor (N15
  kit); containers, bodies (mob and player, Q18) and doors as relevant entities; a container's contents go only to the
  peer that opened it while in reach; the client loot panel and bag are views of server state and send intents;
  quick-use meds and grenades as intents (grenade a server projectile through N6). A client predicts its own collision
  against the last door state it saw; for a door it cannot see, the server's movement result corrects it through the
  normal N4 reconciliation.
- **AC:** S5.1 A takes an item from a crate: it is in A's server inventory and gone from the crate; A's client shows
  it. S5.2 the harness injects A's and B's "take" intents for the same stack into the same server tick (both queued
  before that tick runs): exactly one (the lower peer id, by N3a's order) gets it, the other is rejected, nothing
  duplicates. S5.3 forged intents are rejected and counted: out of reach, another avatar's bag, unknown id, a count, a
  malformed payload, a flood over the rate limit. S5.4 B loots A's body (everything but A's pouch). S5.5 a door
  toggled by A blocks B's server movement and both clients' sight; B, out of sight of the door, is corrected by
  reconciliation when it walks into it. S5.6 no leak (N7a): B never receives A's container contents (a crate or bag A
  has open), nor the state of a body, pile or door out of B's sight.

### S6 Raid rules and results (needs S5, W3)
- **Scope:** one raid clock per server; per-avatar extraction (8 s in an open zone), power switch, smuggler payment
  (from the N15 credits), vault and captain ID, MIA at timeout; per-peer result event and result screen; a server-side
  `RaidResultSink` interface receiving each avatar's `RaidStats` (default: logs it; #155 implements persistence); Q23
  minus reconnect: a disconnected avatar stays in the raid, killable, and counts as dead at raid end (reconnect needs
  identity from #156, H11). The server process exits after the last run ends (one raid per process). Debug-only hooks
  for S7 (read only when `OS.is_debug_build()`): `--net-raid-duration <s>` overrides the raid duration (the real clock
  still runs and still ends the raid).
- **AC:** S6.1 A extracts with a looted item: A's result is EXTRACTED with the item, B is still in the raid. S6.2 the
  clock reaching 0 makes every unfinished avatar MIA. S6.3 B disconnects: B's body stays, A can kill and loot it, B's
  result is KIA at raid end. S6.4 no client message can produce or alter a result (forged extract or result intents
  rejected). S6.5 A pays the smuggler with the N15 credits and extracts there; a second payment attempt is rejected.

### S7 Full networked raid (needs S6)
- **Scope:** client presentation left over (darkness and lights, other players' flashlights, ambience, minimap,
  combat feedback, pause menu without restart); the dev launch path from the stash/space map to `--connect`;
  process-level full-raid test; epic exit evidence. Debug-only hooks (all read only when `OS.is_debug_build()`):
  - `--net-autopilot-route <file>`: the client steers its own avatar along a waypoint list (tile coordinates, with
    move/jump/up per segment) by sending ordinary input frames. `tests/data/net_route_4242.json` names an always-open
    extract on seed 4242 and the route to it from the spawn. `tests/test_net_route.gd` (in-process) first proves the
    route still reaches that zone within its tick budget and fails with "route stale: seed 4242 layout changed" when
    it does not.
  - `--net-autopilot-hunt`: the client aims at the nearest visible puppet and holds fire through ordinary input
    frames; it stops when no puppet is visible.
  - `--net-mob-ignore-peers` (server): mobs do not notice avatars, so the scripted run is deterministic. Mob combat is
    proven in-process by S4, not here.
- **AC:** S7.1 `tests/test_net_full_raid_processes.gd` starts `--server --headless --seed 4242 --net-raid-duration 90
  --net-mob-ignore-peers` and two headless `--connect` clients. Client 1 runs `--net-autopilot-hunt` then the route;
  client 2 stays at the spawn. Client 1 kills client 2 with real server bullets (KIA by the server's damage rules), then
  walks the route and extracts by standing 8 s in the open zone (EXTRACTED by the server's extraction rule). No hook
  sets an outcome, HP or position. The server logs both results, exits 0, and no child output has `SCRIPT ERROR`; the
  test's watchdog is 180 s and it kills all children on every exit path. S7.2 human playtest HG2 passes. S7.3
  single-player suite unchanged.

## 6. Declared scope and exclusions (epic level)

In scope across the children: `scripts/net/*`, `scenes/net_raid.tscn`, `scripts/player.gd`, `scripts/projectile.gd`,
`scripts/door.gd`, `scripts/vault_door.gd`, `scripts/main.gd` (seams only), `scripts/pause_menu.gd`, `scripts/hud.gd`,
`scripts/hud/*` (health bar, weapon bar, quick wheel, minimap), `scripts/sfx.gd`, `scripts/fx.gd`, `scripts/fx/*`,
`scripts/light/*`, `scripts/mob/*`, `scripts/raid/*`, `scripts/loot/*`, `scripts/inventory/{quick_slots,inventory,
item_stack}.gd`, `scripts/weapons/{grenade,gun_def}.gd`, `scripts/fog/*`, `scripts/tutorial/tutorial_prompts.gd`,
`scripts/dummy.gd` (fog `register` call only), `scripts/meta/{profile,boot,stash_screen}.gd` (the S7 launch path and
the W4.3 load check only; no save-format change), `scripts/overworld/*` (the S7 launch hook only), new
`tests/test_net_*.gd`, `tests/net_harness.gd`, `tests/perf_net_server.gd`, the seam tests, `tests/data/`,
`docs/design.md`, `test-results/`.

Out of scope: `project.godot` (hive HOT_FILE; no new input actions are needed: fire, reload, melee, flashlight exist);
everything listed out of the epic in §2; the profile save format; the overworld and space map beyond the S7 launch
hook.

## 7. Verification map

Run surface: local only. Real dependencies: Godot 4.6.2 and real ENet on 127.0.0.1; no external services or
accounts. Fixtures: `Level.layout_seed = 4242` (the slice-1 fixture), the N15 kit, `tests/data/profile_v2.json` (W4),
`tests/data/net_route_4242.json` (S7). Memory: one Godot process at a time, except the process-level tests, which
start their own children and run alone. Every network test keeps slice 1's rules: random port 20000-45000 with one
retry, `max_physics_steps_per_frame = 1`, a watchdog printing `FAIL:` (60 s in process; 180 s for S7.1), a timeout on
every await, and cleanup of every peer and child PID on every exit path. Leak checks (E3) always read the N7a outbox,
never `Peer.sent`. Evidence per child: clear `test-results/` first, then `test-results/<test-name>/output.txt`
committed on the feature branch.

Commands (from `docs/agents/testing.md`): build `godot --headless --path . --import --quit`; smoke
`godot --headless --path . --quit-after 300`; one file `godot --headless --path . -s tests/<file>.gd`; suite
`bash tests/run_all.sh` (picks up new `tests/test_*.gd`; pass = exit 0 and no `SCRIPT ERROR|Parse Error|FAIL:`).
"Unchanged" checks: `git diff --exit-code main -- <test files>`.

| ID | Criterion | Command / action | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| V-W1 | W1.1-W1.3 | record golden on `main` first, then `-s tests/test_combat_trace.gd` and the W1.2 tests; unchanged diff | golden identical; all pass; diff empty | `test-results/combat-trace/` | W1 step 0 (golden before any edit) | `player.gd` combat/med/equip, `projectile.gd`, `gun_def.gd`, `quick_slots.gd` |
| V-W2 | W2.1-W2.2 | `-s tests/test_mob_targets.gd` + the 8 mob tests; unchanged diff | pass; diff empty | `test-results/mob-targets/` | W2 done | `scripts/mob/*`, `main.gd` |
| V-W3 | W3.1-W3.2 | `-s tests/test_raid_runs.gd` + W3.1 tests; unchanged diff | pass; diff empty | `test-results/raid-runs/` | W3 done | `scripts/raid/*`, `main.gd`, `raid_stats.gd` |
| V-W4 | W4.1-W4.3 | `-s tests/test_raid_intents.gd` + W4.1 tests; v2 fixture load | pass; fixture loads and re-saves as v3; diff empty | `test-results/raid-intents/` | W4 done | `scripts/loot/*`, inventory, `door.gd`, `vault_door.gd`, `profile.gd` |
| V-W5 | W5.1-W5.2 | `-s tests/test_fog.gd` (+ two-world unit) and W5.1 tests; unchanged diff | pass; diff empty | `test-results/fog-scope/` | W5 done | `scripts/fog/*`, any static fog caller |
| V-S2 | S2.1-S2.7, E2 | `-s tests/test_net_combat.gd`, `-s tests/test_net_capacity.gd`, `-s tests/test_net.gd` | as S2 AC; forged counters > 0 and state unchanged; 9th peer refused | `test-results/net-combat/`, `test-results/net-capacity/` | S2 after server gun runs | `net_*.gd`, `player.gd` combat, `projectile.gd`, N2/N11/N12/N15 |
| V-S3 | S3.1-S3.5, E3 | `-s tests/test_net_interest.gd` | zero N7a leaks in A's outbox and received record for the hidden interval; ordering rule holds | `test-results/net-interest/` | S3 once `relevant()` is real | `net_server.gd` relevant/N13, `_send`, `line_of_sight.gd`, fog rule, doors |
| V-S4 | S4.1-S4.5, E3 | `-s tests/test_net_mobs.gd` (suite, perf report-only); by hand `-s tests/perf_net_server.gd` | as S4 AC; p95 < 16.6 ms in the perf check; max snapshot within R4 | `test-results/net-mobs/`, `test-results/perf-net-server/` | S4 after first mob kind | `scripts/mob/*`, `net_*.gd`, mob spawn seeds, snapshot format |
| V-S5 | S5.1-S5.6, E2, E3 | `-s tests/test_net_loot.gd` | as S5 AC; no duplicate item ids anywhere; zero container/body/door leaks | `test-results/net-loot/` | S5 after `_net_intent` | intents, inventory, loot, `door.gd`, `net_*.gd` |
| V-S6 | S6.1-S6.5, E5 | `-s tests/test_net_raid_rules.gd` | as S6 AC; sink receives one result per avatar | `test-results/net-raid-rules/` | S6 done | `scripts/raid/*`, `net_*.gd`, sink interface |
| V-S7 | S7.1, E1, E4 | `-s tests/test_net_route.gd`, then `-s tests/test_net_full_raid_processes.gd` (alone) | route reaches zone; one KIA and one EXTRACTED via server rules; exit 0; children killed | `test-results/net-full-raid/` | S7 done | any `net_*.gd`, launch flags, seed-4242 layout, room files |
| V-ALL | E6, D1 | build, smoke, `bash tests/run_all.sh` | exit 0, clean output | `test-results/suite/output.txt` | every child, before PR | any change |

**Human gates.**
- **HG1 Plan approval.** Done for rev 2 decisions (§9). Post-check: the Status line records final approval of rev 3
  before any child is filed.
- **HG2 Two-window playtest (S2, S5, S7).** Prerequisite: the child's PR branch builds. Human action: run
  `godot --headless --path . -- --server --bind 127.0.0.1 --seed 4242` and two `godot --path . -- --connect 127.0.0.1`
  windows; move, shoot each other (S2), loot a crate and a body (S5), play a raid to extraction (S7). Expected: no
  visible desync beyond the documented corrections; outcomes match on both screens. Post-check: owner comment on the
  PR naming what was tried.
- **HG3 LAN/remote playtest (epic exit).** Prerequisite: S7 merged; two machines on one LAN (or one remote over the
  internet), server on a third process or one of them with UDP 24600 reachable. Human action: two players play two
  full raids (one PvP fight, one extraction each); the owner adjusts H2 (lag comp), H3 (interp delay) and H6 (buffer
  trim) if they feel wrong. Expected: both raids end with results on both screens matching the server log; no
  disconnect; corrections visible at most as brief nudges. Post-check: a comment on #36 with the network conditions,
  what was felt and any tuning, and any changed default recorded in design.md "Networking" in a follow-up PR.

**Candidate evidence (planning).**
- **CE1** `godot --headless --path . -s tests/test_net.gd` on `main` @ 70dde77, Windows 11, Godot 4.6.2: exit 0,
  `net tests: 121 checks, 0 failed`, 12 s wall. Proves the slice-1 harness baseline the children extend. Invalidated
  by any change to `net_*.gd`, `player.gd` movement or `tests/test_net.gd`.

### Definition of Done (every child)

- **D1** Build, smoke and `bash tests/run_all.sh` pass (exit 0, output clean of `SCRIPT ERROR|Parse Error|FAIL:`), with
  the child's new tests picked up by `run_all.sh`.
- **D2** `docs/design.md` records the child's decisions (from §4) and the owner records it builds on (Q14, Q18, Q20,
  Q23 as they become real) in the same PR.
- **D3** Evidence committed under `test-results/` (root cleared first) and linked from the PR.
- **D4** Debug-only flags, hooks, the N7a outbox and test inputs are read only when `OS.is_debug_build()`.
- **D5** Server authority: no client RPC or intent can set a position, HP, inventory, outcome or result; every
  server-to-client method is `authority`; the server never reads `Profile.current`.
- **D6** `project.godot` untouched (hive HOT_FILE).
- **D7** "Pass unchanged" tests are byte-identical to `main` and pass.
- **D8** The child's AC rows in §7 are PASS with evidence; nothing BLOCKED or SKIPPED is reported as PASS.

## 8. Risks and repository considerations

- **R1 Network slices serialise** on `net_raid.gd`/`net_server.gd`/`net_client.gd`; dispatch one S* at a time. Seams
  follow the §5 file-ownership table and waves.
- **R2 #164 overlap:** #164 touches `player.gd`, `projectile.gd`, all mob scripts, `raid.gd`, `grenade.gd`, `hud.gd`,
  `profile.gd`, `boot.gd`, `tests/test_events.gd` and `tests/test_extracts.gd`, and adds `RaidStats`/`RaidSummary`. W1,
  W2, W3 and W5 start only after #164 merges and rebase on it; W3 builds on `RaidStats`. W4 can start now.
- **R3 Shared statics in the in-process harness** (`Sfx`, `CombatFeedback`, `Profile.current`, `FogOfWar._live`):
  W5 scopes the fog; S2.7 asserts the server never reads `Profile.current`.
- **R4 Bandwidth budget:** one snapshot must fit one UDP datagram without fragmentation: at most **1200 bytes** of
  `var_to_bytes` payload (under a 1400-byte path MTU less ENet and UDP/IP headers). At 20 Hz that is at most 24 KB/s
  (192 kbit/s) of snapshots per peer, plus events; upstream is 60 Hz input packets of at most 4 frames. S4.5 measures
  the worst case with the full roster and 8 avatars. Over budget, the snapshot slice must cut entries (nearest
  relevant first) or propose delta compression as a new decision; it may not just raise the budget.
- **R5 Server authority (planning.md):** each S* has a forged-traffic AC (S2.3, S3.1, S5.3, S6.4) and D5.
- **R6 Duplication and saves (planning.md):** W4 instance ids are per raid and not saved; S5.2 covers same-tick races
  by N3a's fixed order; W4.3 covers old saves.
- **R7 #155 coupling:** #155's first AC ("a client extracts with loot, and the server's stored profile has the loot")
  cannot pass before S5 and S6; #155 gets a `blocked by` S6 edge at publication (§10).
- **R8 Route fixture drift:** room-file or `Level` changes can break `net_route_4242.json`; `test_net_route.gd` fails
  first with a clear message, and re-recording the route is part of that PR.

## 9. Owner answers and open items

**Answered by schans2 (assignee), 2026-11-15 (rev 2):** H8 approved as drafted (E1-E6, 2-8 clients). H9: fixed server
kit (N15). H10, H11, H12: N3a, the reconnect rule, N11 and N12 all approved. H13: run `/atlas-red-team` before
publication.

**New owner answers, 2026-11-15 (rev 3):**
- **N12 changed:** the spread hash includes a per-raid server-secret salt never sent to clients; the client draws its
  own predicted shot with plain random spread and snaps to the server's authoritative spawn event (N11). Applied in §4
  N12 and S2.4.
- **N15 extended:** the kit carries a fixed credit balance (enough for one smuggler exit: 250); perks and level use
  defaults on the server until #155; the server never reads `Profile.current`. Applied in §4 N15, S2.7, S6.5, D5.

**Red-team cycle 1** (`/atlas-red-team`, on rev 2) returned blocking findings B1-B2 and warnings; rev 3 addresses them
(§11). No item remains open for the owner; HG1's post-check is the final approval of rev 3.

## 10. Publication (performed 2026-11-15)

This file is a draft in the working tree (repository storage, drafts permitted); it is not committed. After final
approval, these writes happen, in this order. **No label transition on #36**: it is already `ready-for-agent`, a later
state than `atlas:plan-review`.

1. **Commit** this file on branch `plan/36-multiplayer-epic` with the approval in the Status line; open a PR
   (`gh pr create --base main --head plan/36-multiplayer-epic`) titled "Plan #36: multiplayer epic (rev 3)".
2. **Comment on #36:**

   ```
   [EXECUTION PLAN] Technical plan for the multiplayer epic: docs/plans/36-multiplayer-epic.md (rev 3, PR <url>).
   The five questions in this issue are answered by design.md "Networking" N1-N10 (#154). The rest of the epic is
   split into 5 offline seams (W1-W5) and 6 network slices (S2-S7), filed as sub-issues below with blocked-by edges.
   Order: W4 now; W1, W3, W5 after #164 merges; W2 after W3 and W5; then S2 → S3 → S4 → S5 → S6 → S7, one at a time.
   Approved decisions: N3a intents, N3b input v3, N7a leak capture, N11 events, N12 salted spread, N13 sight rect,
   N14 mob targets, N15 server kit (with 250 credits). Done line: E1-E6 in §2. #155 is now blocked by S6.
   ```

3. **Create 11 child issues** (`gh issue create --parent 36`, falling back to `Part of #36` as the body's first
   line), each with labels `ready-for-agent`, `p1`, no assignee (the triagemaster assigns by headroom), and a body
   holding the child's Scope, AC and Exclusions from §5 plus "Plan: docs/plans/36-multiplayer-epic.md §5":

   | Child | Title | Blocked by |
   |---|---|---|
   | W1 | Combat input seam: player combat and cancels read an input frame, not Input (#36 W1) | #139, W4 |
   | W2 | Mobs target any noticed player, not one (#36 W2) | #139, W3, W5 |
   | W3 | Per-player raid runs built on RaidStats (#36 W3) | #139 |
   | W4 | In-raid inventory and door changes go through validated intents (#36 W4) | none |
   | W5 | Fog of war scoped per World2D (#36 W5) | #139 |
   | S2 | Networked shooting and PvP: server bullets, damage, death, salted spread (#36 S2) | W1 |
   | S3 | Interest management: server-side sight filter and leak capture (#36 S3) | S2, W5 |
   | S4 | Mobs on the dedicated server (#36 S4) | S3, W2 |
   | S5 | Networked loot, inventory and doors via intents (#36 S5) | S4, W4 |
   | S6 | Raid rules and results on the server, RaidResultSink (#36 S6) | S5, W3 |
   | S7 | Full networked raid: client presentation, launch path, process test (#36 S7) | S6 |

4. **Blocked-by edges** for each row above
   (`gh api --method POST repos/tkneeland/derelict/issues/<child>/dependencies/blocked_by -F issue_id=<blocker db id>`),
   and one more: **#155 blocked by S6**.

No other tracker writes: no label changes on #36, #155 or #156; no reassignment.

## 11. Red-team cycle 1 → rev 3

| Finding | Change |
|---|---|
| B1 S3.1 checked `Peer.sent` (own state only, no events): false green | §3 fact; N7a single send point `_send` with a debug-only per-peer outbox for every payload kind; leak defined (ids, positions/hitbox, unseen attacker, container contents, body/pile/door state); S3.1, S4.2, S5.6, V-S3/S4/S5 read the outbox |
| B2 S7.1 could not finish a 1200/1800 s raid in a 60 s watchdog | Debug-only `--net-raid-duration`, `--net-autopilot-route` with `tests/data/net_route_4242.json` and `test_net_route.gd`, `--net-autopilot-hunt` for the PvP death, `--net-mob-ignore-peers`; both outcomes through real server rules; 180 s watchdog |
| W1 #164 overlap | Header and R2 list #164's files; W1/W2/W3/W5 after #164; W3 builds on `RaidStats` |
| W2 parallel seams share files; W5 breaks static callers | §5 file-ownership table and waves; W5 scope adds `stalker.gd`, `sfx.gd`, `combat_feedback.gd`, `tutorial_prompts.gd` and `register` sites; W5.1 adds `test_stalker`, `test_feedback`, `test_tutorial` |
| W3 incomplete §6 scope | §6 completed |
| W4 W1 missed med and equip cancels | W1 scope and W1.1 golden script cover `:1022`, `:1085`, `:1105`, `:1108`; W1.2 adds `test_meds`, `test_equip`, `test_quick_keys` |
| W6 no 8-peer, 9th-refused or MTU tests | S2.6 `test_net_capacity.gd`; S4.5 snapshot size; R4 budget (1200 B, 24 KB/s) |
| W7 E3 for loot and doors | N7a clauses; S5.6 |
| W8 S4.4 perf in the suite | Report-only in `test_net_mobs.gd`; asserting `perf_net_server.gd` outside the suite |
| W9 no DoD; dangling D1/D2 | §7 "Definition of Done" D1-D8 |
| W10 §10 empty | §10 previews the commit, comment text, 11 children with titles, labels, parent and blocked-by edges, and #155 blocked by S6 |
| W12 a late snapshot could undo "gone"; wrong ENet-channel rationale | N11 ordering rule by server tick; channel claim dropped (§3 fact); S3.3 |
| W13 intents applied in RPC handlers | N3a tick-boundary queue in peer-id order; S5.2 injects both intents into one tick |
| Minor: stale proposal text | Removed; decisions marked approved |
| Minor: S2 → W5 dependency | Dropped (S2 runs no client fog); S3 needs W5 |
| Minor: "pass unchanged" undefined | Defined in §5 and D7 |
| Minor: N15 ammo and default SMG | N15 uses the `ammo` stack; kit applied before `_ready` |
| Minor: S5.5 unseen door prediction | Corrected by N4 reconciliation (S5 scope, S5.5) |
| Minor: W4.3 fixture source | `tests/data/profile_v2.json`, `Profile.VERSION` 2 |
| Minor: HG3 expected result and post-check | Added |
| Owner: N12 salted spread; N15 credits | §4, S2.4, S2.7, S6.5, §9 |
