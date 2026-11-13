# Technical plan: #154 Server slice 1 (networking plan, headless server, 2 clients in one raid, movement)

Status: DRAFT rev 3, **unreviewed**. Red-team cycle 1 (rev 1) and cycle 2 (rev 2) both returned FAIL. Rev 3 applies
every cycle-2 finding (see §12) but has not been re-reviewed: the planning skill stops after two unsuccessful cycles
and asks a human for direction. Not approved for implementation.

Work package: `tkneeland/derelict#154` (p1, `ready-for-agent`, `needs-plan`, assigned to schans2). Parent epic #36.
Owner decisions behind it: #1 grill rounds 11 and 12 (online-only at launch; server track in parallel with the
overworld; the server is the source of truth for saves; Steam login plus a debug login).

Planning base: `origin/main` @ ad0e246; `origin/main` has since moved to b1d8cd8 (it now includes #172, which adds
`battery.tick` to `Player._physics_process` and `test_battery` to `TEST_CMD`, and #167 workbench). Record the step 0
golden trace on the `origin/main` current when implementation starts. Branch `feat/154-server-slice-1`. Red-team review is required
(`docs/agents/planning.md`: p1, and the plan changes networking/server authority).

## 1. Intent and contract

The fixed contract is issue #154; it is not restated here. This plan settles the five open questions of #36
(transport, prediction, bullet replication, interest management, 2-client harness), records them in
`docs/design.md`, and builds slice 1: a headless dedicated server runs one raid and 2 clients move in it.

Criteria, as the plan reads them:

- **AC1 Design doc**: `docs/design.md` has a Networking section with decisions N1-N10 (§3).
- **AC2 Two clients see each other**: a headless test starts a server and 2 headless clients, moves client A, and
  checks that client B sees A's position within a tolerance after N frames.
- **AC3 No client-set position**: a forged position packet is ignored, and a test covers it.
- **AC4 Single-player unchanged**: with no `--server`/`--connect` flag the game runs exactly as today (dev and offline
  tests).
- **AC5 Suite**: the new test(s) are in `TEST_CMD`; the full suite passes.
- **Build bullets** (contract scope, verified with the ACs): the server is authoritative for player positions and
  clients send inputs only (B1); both clients see each other move, with prediction for their own movement (B2); mobs,
  loot and shooting stay out (B3); a `--server` launch flag and a `--connect <host>` client flag (B4).
- **DoD (repository policy)**:
  - D1 build, smoke and every headless suite pass (`TEST_CMD` exit 0, output clean of
    `SCRIPT ERROR|Parse Error|FAIL:`).
  - D2 `docs/design.md` records the decisions in the same PR.
  - D3 evidence committed under `test-results/` (root cleared first).
  - D4 debug-only flags and hooks gated behind `OS.is_debug_build()`.
  - D5 server authority: no client RPC can set any position, and every server-to-client method is authority-only.
  - D6 `project.godot` untouched (it is the hive HOT_FILE; touching it would make this ticket conflict-risk).

## 2. Current state (evidence from the planning read)

- `Player` (`scripts/player.gd`, 1063 lines) reads the global `Input` singleton directly in `_tick_timers`,
  `_normal_physics`, `_ladder_physics`, `_jump_held`, and aims from `get_global_mouse_position()`. A server
  cannot drive it from a peer's input, and in an in-process harness every `Player` would read the same keys. A
  movement input seam is the core refactor.
- `_normal_physics` starts with `var grounded := is_on_floor()`, the result of the previous `move_and_slide`. After a
  reconciliation restores position, that value is stale, so the floor flag must become explicit state.
- `CharacterBody2D.move_and_slide()` uses `get_physics_process_delta_time()` only while
  `Engine.is_in_physics_frame()`; otherwise it uses the idle delta. `SceneMultiplayer` is polled in the idle frame, so
  RPC handlers run outside physics. Any re-simulation must therefore run inside a physics tick (drives N4).
- `Player` collides with world and platforms only (mask `WORLD | PLATFORM`), so players never collide with each
  other: re-simulating one avatar only touches static tiles.
- `Level` is a pure function of `layout_seed`, `avoid_rooms`, `smuggler`, `cells`, `room_pool` and the room files
  (design.md "Determinism"), so the server can send the seed and clients build the same map. Doors, crates, mobs,
  vault door and extracts are spawned by `Main`, not `Level`; a bare `Level` has open doorways and no dynamic solids.
- Physics ticks are Godot's default 60 Hz (`project.godot` has no `[physics]` section).
- `test_level` checks jump thresholds, not exact trajectories, so it cannot catch a one-tick drift in the movement
  refactor (drives T11).
- Open PRs that touch the same files: #148 (controller support: `player.gd` aim via `InputDevice`/`aim_target()`,
  `project.godot`), #164 (raid summary: `player.gd`, `boot.gd`), #137 (raid events: `main.gd`). This plan does not
  edit `main.gd`. Expect rebases on `player.gd` and `boot.gd`; see §9 R1.

### Candidate evidence gathered during planning

Scratch spikes (not committed; in the planning session's scratchpad), Godot 4.6.2.stable.official, Windows 11:

| ID | Proof | Command / setup | Result | Invalidated by |
|---|---|---|---|---|
| CE1 | 3 `SceneMultiplayer` branches in one process over real ENet on 127.0.0.1 | 3 `SubViewport`s, `SceneTree.set_multiplayer(SceneMultiplayer.new(), vp.get_path())`, `ENetMultiplayerPeer.set_bind_ip("127.0.0.1")` + `create_server`, 2 `create_client` | Both clients connected in 5 frames; `get_remote_sender_id()` identified client A; server-to-all RPC reached both clients; branch-relative paths (`/root/S/Net` vs `/root/A/Net`) matched | Godot version change |
| CE2 | A client calling an `@rpc("authority")` method on the server is rejected by the engine | client B `snapshot.rpc_id(1, [666])` | Server handler never ran (0 calls); engine printed `ERROR: RPC 'snapshot' is not allowed on node /root/S/Net from: <id>. Mode is "authority", authority is 1.` That line does not match `TEST_CMD`'s failure grep | Godot version change; a change to the grep |
| CE3 | Isolated physics per branch with the real `Level` and `Player` | 2 `SubViewport`s with `world_2d = World2D.new()`, `Level.layout_seed = 4242`, `player.tscn`, `godot --headless --path . -s <spike>` | Distinct physics spaces; both players settled on the floor at (1384, 128) and ended at identical positions after 30 ticks of `move_right` (dx = 0.0). Driving both by global `Input` confirms the need for the input seam | Changes to `Level` build or `Player` movement |
| CE4 | Launch flags reach the project before or after `--` | `godot --headless -s args.gd --server --connect 127.0.0.1` and `... -- --connect 127.0.0.1 --port 4` | First form lands in `OS.get_cmdline_args()`, second in `OS.get_cmdline_user_args()`; no engine error for the unknown flags; `OS.is_debug_build()` is true for the official editor binary | Godot version change |

CE1-CE4 make the in-process harness and the authority-mode rejection safe to plan on; the implementation still has to
pass the real tests in §7. CE2 covers a client-to-server call only; relayed client-to-client calls are closed by N1's
`server_relay = false` and tested in T2.

## 3. Decisions (recorded in `docs/design.md` → new `## Networking` section)

Items marked **(proposal)** are recorded as the current default and flagged for the owner in §10; slice 1 does not
depend on them.

- **N1 Transport.** Godot high-level multiplayer: `SceneMultiplayer` over `ENetMultiplayerPeer` (UDP). The dedicated
  server is peer 1 and the authority of every gameplay node. `server_relay = false` on every peer: clients never
  talk to each other, so the server never forwards a client's RPC to another client. Gameplay state does **not** use
  `MultiplayerSynchronizer`/`MultiplayerSpawner`: the server sends each peer its own snapshot by RPC, so one function
  decides what each peer may know (N7) and each snapshot carries that peer's input ack (N4). Default port 24600.
  Rejected: WebSocket/WebRTC (TCP head-of-line blocking, browsers are not a target); a Steam sockets peer is a later
  transport swap behind the same `MultiplayerPeer` interface, decided with Steam login (not here).
- **N2 Rates.** Server and clients simulate at the physics rate, 60 Hz. A client sends one packet per tick holding
  its last 4 unacked input frames (`unreliable_ordered`), so a lost packet costs nothing. The server sends snapshots
  at 20 Hz (every 3rd tick), `unreliable_ordered`, per peer.
- **N3 Input frames, the only client-to-server gameplay message.** A frame is `[seq: int, move_x: float,
  move_y: float, buttons: int, aim: float]`; `move_y` is the analog up/down axis the ladder uses; buttons are jump
  held, up held, down held, jump pressed this tick, up pressed this tick. `aim` (the shoulder-relative aim angle) is
  used only by network roles; OFFLINE aim and facing stay exactly as today (mouse or `aim_target()`).
  - The input RPC is the only `any_peer` method. Its parameter is untyped (`Variant`) so that every malformed
    payload reaches script validation and is counted, and the handler returns at once unless
    `multiplayer.is_server()`.
  - The server rejects (and counts) a packet that is not an Array of 1-8 frames before reading any frame, then any
    frame that is not a 4-element Array of the right types with finite numbers. It clamps `move_x` to -1..1, masks
    unknown button bits and wraps `aim`. A frame with `seq <= highest_received` for that peer is ignored.
  - The handler picks the avatar only by `multiplayer.get_remote_sender_id()`; input from a peer with no avatar, or
    that arrives before the handshake, is ignored. A packet with any bad frame is rejected whole and counted once.
  - Per avatar the server applies at most one frame per physics tick. **(proposal: tunable cap)** When the buffer has
    stayed above 6 frames for 10 consecutive ticks, it drops the oldest down to 2 and ORs their "pressed" edges into
    the next frame applied, so a jump press is never lost and latency does not build up permanently. Each dropped
    frame is counted per peer (`dropped_frames`). Sending more frames never moves an avatar faster.
  - With no new frame the server repeats the last held state with the "pressed" edges cleared, does not advance the
    ack, and counts a repeated tick for that peer (`repeated_ticks`, plus the server tick of each repeat).
  - A client never sends a position, velocity or outcome. Every server-to-client RPC is `@rpc("authority")`, so the
    engine drops it if a client calls it (CE2).
- **N4 Prediction for your own avatar.** The client runs the same `Player` movement step on its own input frame at
  once and keeps the frames the server has not acked, with the predicted state after each.
  - The snapshot RPC handler only stores the newest snapshot (older ones are dropped). `NetRaid._physics_process`
    runs each client tick in this order: reconcile, sample input, step the local avatar, send. All `Player` roles
    other than OFFLINE have their own `_physics_process` off, so tree order never decides it. All movement
    stepping, prediction and replay alike, runs inside the physics frame; `step_movement` asserts
    `Engine.is_in_physics_frame()` in debug builds.
  - Reconcile: compare the server's movement state at the acked `seq` with the client's recorded prediction for that
    `seq`. Within 0.01 px (and equal discrete flags), do nothing. Otherwise restore the server's state (calling
    `apply_floor_snap()` when the restored floor flag is true), replay the unacked frames silently (no sounds), and
    overwrite the recorded predictions for those `seq`s with the replayed results.
  - A visible correction (the rendered position moving more than 0.5 px because of a replay) is shown as a visual
    offset that decays over 0.1 s; one over 64 px snaps (a teleport).
  - Movement state = position, velocity, floor flag, ladder flag and column, crouch (restored through `_set_crouch`
    so the collider resizes), coyote, jump buffers, jump-cut flag, drop-through timer and the platform-collision bit.
    The engine's internal floor contact cannot be set directly; the explicit floor flag replaces it in the movement
    step and `apply_floor_snap()` re-establishes contact, so a grounded acked state replays as grounded.
  - Movement timers are ticked separately from gun and visual timers (`_fire_cd`, `_switch_timer`, `_recoil`,
    `_flash`), so a replay never speeds up the gun in slice 2.
- **N5 Other players.** Snapshot interpolation: remote avatars are drawn 100 ms (two snapshot intervals) in the past
  **(proposal: a tunable default, set by playtest)**, interpolated linearly between the two snapshots around that
  time, and hold the last pose when starved (no extrapolation). A puppet entry is `[peer_id, position, crouching,
  on_ladder, facing, aim, grounded, moving]`; a puppet's drawing reads these fields, never its own physics. Puppets
  are presentation only: no collision, not damageable, no input.
- **N6 Bullets (slice 2, decided now).** Projectiles exist only on the server (the existing `Projectile`). The server
  tells each peer allowed to see a bullet (N7) about it: a peer that can see the shooter gets a spawn event (id,
  shooter, origin, velocity, server tick); a peer that cannot see the shooter gets the bullet only from where it
  enters that peer's view, with no shooter id. Clients fly a cosmetic copy along the same kinematic path against
  tiles and remove it on the server's hit or despawn event. The shooter's client shows its own shot at once as a
  predicted cosmetic bullet and matches it to the server's spawn by (shooter, input `seq`). Hits, damage and kills
  are decided only by the server. **(proposal)** No lag-compensation rewind at first, because bullets are visible,
  travelling projectiles; revisit after a networked playtest.
- **N7 Interest management.** The server builds each peer's snapshot through one filter, `NetServer.relevant(viewer,
  entity)`. Slice 1: every avatar is relevant (two players, no fog or mobs on the network yet). From slice 2: an
  entity's state is sent to a peer only while it is in sight of that peer's player by the fog's own rule (cast from
  the shoulder; solid tiles and closed doors block; `LineOfSight`), computed on the server. When sight is lost the
  server sends one "gone" notice and no further state, and the client hides the entity at once, as the fog does
  today ("shown only while ... exactly in sight, and never remembered"). No grace period of live state. Allies' sight widens the filter once alliances exist. Sounds are sent as
  positional cue events (what the design already reveals), never as entity state. A hidden enemy's state never
  reaches the client, so a wallhack has nothing to show.
- **N8 Launch flags and process model.** One binary. `--server [--port N] [--bind IP] [--seed S]` runs a dedicated
  server for one raid (run it with `--headless`); `--connect <host> [--port N]` joins as a client. Flags are read
  from both `OS.get_cmdline_args()` and `OS.get_cmdline_user_args()`, so they work before or after `--` (CE4). No
  flag: single-player exactly as today. `--server` and `--connect` are the real launch path and are not debug-gated.
  Tests and dev runs bind `127.0.0.1`, which avoids the Windows firewall prompt; a real server binds `*`.
  - A client that fails to connect within 10 s prints `NET: connection failed` and quits with 1 when headless. On
    `server_disconnected` a headless client prints `NET: disconnected` and quits with 0.
  - Debug-only test hooks (honoured only when `OS.is_debug_build()`): `--net-quit-after <seconds>` (any role: quit
    after that many wall-clock seconds); `--net-token <t>` (server: echo `t` in `raid_info`; client: quit with
    `NET: token mismatch` if it differs, so a test's clients never join another test's server);
    `--net-autopilot right:<ticks>` (client: once it has seen at least 2 avatars in snapshots for 30 consecutive
    ticks, hold `move_x = 1` for that many ticks, then idle); `--net-report <path>` (client: append one line per
    snapshot with its tick, its autopilot phase (`wait`, `run`, `done`), its own reconciled position and every
    puppet's position).
  - SERVER and headless CLIENT modes set `Engine.max_fps = 120` at runtime so a headless process does not spin a full
    core (`project.godot` untouched).
- **N9 Test harness.** In-process: three `SubViewport` branches (server, client A, client B), each with its own
  `World2D` (separate physics) and its own `SceneMultiplayer`, joined over real ENet on 127.0.0.1 at a random port
  (CE1, CE3). Process level: the test starts three Godot processes with the real flags and reads the clients'
  report files and logs.
- **N10 Slice 1 raid.** The server raid is the `Level` built from the server's seed plus one avatar per connected
  peer at `level.player_spawn`. No mobs, crates, doors, vault door, extracts, raid timer, fog, darkness, HUD or
  profile reads/writes on the network path. On join the server sends `raid_info(protocol_version, seed, your_peer_id,
  server_tick, room_ids, token)`; the client disconnects with `NET: protocol mismatch` if the version differs, builds
  `Level` with that seed and the default layout parameters (`avoid_rooms` empty, `smuggler` true, default `cells`,
  the whole `RoomLibrary`), which the server also uses, and disconnects with `NET: map mismatch` if its built
  `room_ids` differ from the server's (different room files). Empty `avoid_rooms` is a slice-1 simplification; the
  RoomHistory soft-avoid moves to the server with server-side profiles.

Also update `### Multiplayer and PvP` ("Single-player first, structured for the server") to the owner's round-11
decision: online-only at launch; single-player stays for dev and offline tests. The server's peer cap (8) is a
technical limit in code, not written into design.md as a party-size rule.

## 4. Affected areas and interfaces

| Area | Change |
|---|---|
| `scripts/net/net_input.gd` (new, `class_name NetInput`) | One input frame: fields from N3; `encode() -> Array`, `static decode(v: Variant) -> NetInput` (null when malformed), `static sample_local(player) -> NetInput` (keyboard axes plus the shoulder-relative aim from the mouse, or `aim_target()` and `_pad_in_panel()` if #148 has landed), button bit constants, `merge_edges(older)`. |
| `scripts/net/net_launch.gd` (new, `class_name NetLaunch`) | `static parse(args: PackedStringArray, debug := OS.is_debug_build()) -> Dictionary` (`mode` OFFLINE/SERVER/CLIENT, `host`, `port`, `bind`, `seed`, debug hooks only when `debug`), and `static current()` from both arg lists. Pure, unit-tested. |
| `scripts/net/net_raid.gd` (new, `class_name NetRaid`, Node2D) | The networked raid root, the same node name on every peer so RPC paths match. Holds every `@rpc` method (one script on both sides, so RPC configs match) and delegates to the server or client logic. Sets `server_relay = false` on its `SceneMultiplayer` before assigning `multiplayer_peer`. Its `_physics_process` drives the tick order (N4). Builds `Level` from the seed; owns the avatars; runs the debug hooks; sets `Engine.max_fps` in SERVER and headless CLIENT modes. |
| `scripts/net/net_server.gd` (new, `class_name NetServer`, RefCounted) | Peer join/leave, `raid_info` handshake, per-peer input buffers and validation (N3), the 60 Hz step of every avatar, 20 Hz per-peer snapshots through `relevant()` (N7). Test counters: `rejected`, per-peer `repeated_ticks` and `dropped_frames` with the server tick of each, and a per-avatar position history by server tick (a ring buffer of about 10 s). |
| `scripts/net/net_client.gd` (new, `class_name NetClient`, RefCounted) | Connect, send input frames (N2), store the newest snapshot, reconcile and predict (N4), puppet interpolation (N5), camera on the local avatar. `input_override` and `pause_sending` for tests so the harness never reads the global `Input`. Test record (ring buffers of about 10 s): predicted state by `seq` (overwritten by replays), each puppet's rendered (fractional) server tick per client tick, and starved ticks. |
| `scenes/net_raid.tscn` (new) | A root `Node2D` named `NetRaid` with `net_raid.gd`, so Boot can change scene to it. |
| `scripts/player.gd` | Input seam: movement reads `input: NetInput` instead of `Input`. `enum NetRole { OFFLINE, SERVER, PREDICTED, PUPPET }`, set before `add_child`. `step_movement(frame, delta)` (asserts the physics frame in debug). `get_move_state()`/`set_move_state()`; `apply_puppet(entry)`. A `_floor` flag set after each `move_and_slide` and read where `is_on_floor()` started `_normal_physics`. Movement timers split from gun and visual timers. A `_replaying` flag that mutes movement sounds. OFFLINE keeps today's `_physics_process` order exactly, including today's `_update_aim` (mouse or `aim_target()`), so OFFLINE aim and facing are untouched; network roles set `aim_angle`/`facing` from `input.aim`. Only OFFLINE and SERVER join `damageable`. SERVER, PREDICTED and PUPPET call `set_physics_process(false)` and are stepped or posed by `NetRaid`; SERVER and PUPPET also call `set_process_input(false)` and `set_process_unhandled_input(false)`; PREDICTED keeps `_input` (mouse capture) but skips the gun, melee, med, grenade, flashlight, weapon-key and debug-key handling. `step_movement` and `apply_puppet` call `queue_redraw()` themselves. PUPPET drawing reads the snapshot fields (N5). |
| `scripts/meta/boot.gd` | Before any profile work: `NetLaunch.current()`; SERVER or CLIENT goes to `scenes/net_raid.tscn` with no profile load or save; OFFLINE runs today's path unchanged. |
| `tests/test_move_trace.gd` (new) + `tests/data/move_trace_golden.txt` (new) | Golden per-tick movement trace recorded on `main` before the refactor (T11). |
| `tests/test_net.gd` (new) | In-process harness (N9): AC2, AC3, prediction, and units for `NetInput` and `NetLaunch`. |
| `tests/test_net_processes.gd` (new) | Process-level check of B4 and AC2 with the real flags. |
| `hive.conf` | Append the three tests to `TEST_CMD` (append only). |
| `docs/design.md` | `## Networking` with N1-N10; the `Multiplayer and PvP` bullet. |
| `test-results/` | Evidence (§7). |

Domain terms introduced (no `GLOSSARY.md` exists; `docs/agents/domain.md` says do not create one upfront):
**dedicated server**, **avatar** (a player's body in a networked raid), **input frame**, **snapshot**,
**prediction**, **reconciliation**, **puppet** (a remote avatar), **interest management**. They are defined in the
design.md Networking section.

## 5. Declared scope and exclusions

In scope: the files in §4 and their `.uid` files.

Out of scope: `project.godot` (D6), `scripts/main.gd` and `scenes/main.tscn` (single-player path untouched), mobs,
loot, crates, doors, shooting, melee, meds, grenades, extracts and the raid timer on the network path (B3),
client-side fog, darkness and HUD in the networked raid, accounts and Steam login, matchmaking, server-side saves,
the slice-2 LOS filter (N7 records the policy; slice 1 ships the seam), lag compensation, players colliding with each
other, remote players' footstep sounds, and more than one raid per server process.

## 6. Ordered steps

0. **Golden movement trace, on `main` before any refactor.** `tests/test_move_trace.gd` drives one OFFLINE `Player`
   on `Level.fixed()` with a scripted `Input.action_press` sequence: run, jump with early release, buffered jump,
   drop-through, ladder grab, climb, ladder jump, crouch under a ceiling, stand. It records position, velocity,
   crouching, on_ladder, the floor state, `aim_angle` and `facing` per tick (with `Input.warp_mouse` placing the
   cursor at known points so aim and facing change). A `--record` user arg writes `tests/data/move_trace_golden.txt`.
   Without it the test compares positions and velocities within 0.05 px (platform float tolerance) and the discrete
   states exactly, and it self-checks that every scripted phase happened (a ladder grab, a drop-through, a crouch
   under the ceiling, a ladder jump), so the golden file cannot silently record a stuck player. Commit the golden file
   in its own commit.
1. **Input seam, offline only (no behaviour change).** Add `NetInput` with `sample_local`. In `Player`, sample once
   at the top of `_physics_process` (OFFLINE) and make `_tick_timers` (movement part), `_normal_physics`,
   `_ladder_physics` and `_jump_held` read `input` (`_ladder_physics` reads `input.move_y`). `_update_aim` is
   unchanged for OFFLINE. Add `_floor`. Split movement timers from gun and visual timers, keeping the OFFLINE order
   of every decrement. Gun, med, grenade and melee code keep reading `Input`. **Checkpoint:** T11 and the full
   `TEST_CMD` pass.
2. **Net roles and movement state.** `NetRole`, `step_movement`, `get_move_state`/`set_move_state`, `apply_puppet`,
   `_replaying`, and the per-role group and processing rules (§4). Unit (inside an awaited `physics_frame`):
   `set_move_state(get_move_state())` and then a step gives the same result as the step alone.
3. **`NetLaunch` and Boot routing.** Units for both flag forms (CE4), missing values, a bad port, the debug hooks
   ignored in a non-debug parse, and no flags → OFFLINE. **Checkpoint:** smoke and `test_flow` unchanged.
4. **`NetRaid` + `NetServer`.** `server_relay = false`, `raid_info` handshake with `protocol_version`, avatar per
   peer, input validation and buffering (N3), 60 Hz step, 20 Hz snapshots through `relevant()`, avatar removed on
   disconnect, test counters. The server prints `NET: server listening on <bind>:<port> seed <seed>`.
5. **`NetClient`.** Connect with the 10 s timeout, protocol check, build `Level` from `raid_info`, local avatar in
   PREDICTED role, input packets with redundancy, store-newest snapshot plus reconcile at the start of the physics
   tick (N4), puppets with interpolation (N5), `GameCamera` on the local avatar, disconnect handling (N8).
6. **`tests/test_net.gd`** (T1-T4), then the debug hooks and **`tests/test_net_processes.gd`** (T5).
7. **Docs and suite.** design.md Networking section; append the three tests to the end of `TEST_CMD` (after the
   current last entries, which now include `test_battery`); clear `test-results/`,
   run everything, capture T7-T10 outputs to files, commit the evidence.
8. Rebase on `origin/main` (§9 R1), rerun T11 and `TEST_CMD`, open the PR.

## 7. Verification map

Run surface: **local only** (`docs/agents/testing.md`). Real dependencies: Godot 4.6.2 and real ENet sockets on
127.0.0.1; no external services, accounts or fixtures. Shared fixture: `Level.layout_seed = 4242` (fixed for
repeatable logs). Every test binds 127.0.0.1 on a random port in 20000-45000 and retries once on a bind failure. All
frame counts are awaited `physics_frame`s. `test_net.gd` sets `Engine.max_physics_steps_per_frame = 1` at runtime, so
the multiplayer poll runs between every two ticks, and has a 60 s global `SceneTreeTimer` watchdog that prints
`FAIL: watchdog` and quits 1; every network await has its own timeout that prints `FAIL:`. Before any scripted input,
`test_net.gd` waits (timeout 10 s) until both clients have built their `Level` and the server has run 30 consecutive
ticks with zero repeats and zero drops for both avatars, and it checks that the fixture has at least 96 px of open
floor on each side of the spawn (with a clear failure message). Cleanup: the harness closes every peer and frees its branches; the process
test kills all three child PIDs in every exit path, including its watchdog, and deletes its report and log files.

| ID | Criterion | Command / action | Expected result | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| T1 | AC2, B1, B2, B3 | `godot --headless --path . -s tests/test_net.gd`, scenario `two_clients_see_each_other`: both clients join; A's scripted input is `move_x = 1` for 40 ticks, then 0; B idle; then B moves left for 40 ticks while A is idle | (a) A's predicted avatar moves right on the first tick after the input, before any snapshot acks it. (b) The server's A moves at least 40 px right. (c) Reconciliation mid-move: for every snapshot during A's run whose interval (since the previous snapshot) has no repeated tick and no dropped frame for A, A's recorded predicted state at the acked `seq` equals the server's within 0.01 px; at least 10 snapshots are checked. (d) Each client tick during the move, B's puppet of A is within 1.0 px of the server's A history interpolated to the fractional server tick the puppet rendered; at least 30 ticks are checked and B's starved ticks are reported and must be 0. (e) **N = 60** physics frames after A stops, B's puppet of A is within **1.0 px** of the server's A, and A's predicted avatar is within **0.5 px** of it. (f) The same (d) and (e) hold for A's puppet of B during and after B's move. (g) B3: the server branch has no `Mob`, loot container, `Door` or `Projectile` node. | `test-results/net-test/output.txt` | Step 6 | Changes to `player.gd` movement, `net_*.gd`, rates or delays in N2/N5 |
| T2 | AC3, B1, D5 | Same file, scenario `forged_position_ignored`, both clients joined and idle, B's sender paused (`pause_sending`) for the whole scenario and the test sending B's packets itself with `seq`s above B's last real one. B sends: (1) four malformed packets: a flat `[seq, 0.0, 0.0, 0, 0.0, 9999.0, 0.0]`, a nested `[[seq, 0.0, 0.0, 0, 0.0, 9999.0, 0.0]]`, a Dictionary `{position = Vector2(9999, 0)}` and a 9-frame packet; (2) a call to the snapshot RPC on the server carrying B's own state at x = 9999; (3) an attempted `rpc_id(A_id, ...)` snapshot putting B at x = 9999 (the test supplies A's id); (4) one frame with `move_x = 50`, then idle frames; (5) 8 valid `move_x = 1` frames in one packet in one tick, compared with a control run on a fresh pair of avatars receiving the same 8 frames one per tick | After 30 ticks: (1)-(3) leave the server's B at its spawn (within 0.01 px), and A's puppet of B never moves; `NetServer.rejected` increased by exactly 4 for (1); the server branch's `multiplayer.server_relay` is false; (4) moves B no faster than `run_speed` (displacement ≤ `run_speed` × ticks / 60 + 1 px); (5) B's displacement after the burst is within one tick of motion (2.2 px) of the control run's | `test-results/net-test/output.txt` | Step 6 | Changes to `NetInput.decode`, RPC annotations, `server_relay`, `NetServer` input handling |
| T3 | N3, N4 (supports AC2/AC3) | Same file, unit scenarios: `NetInput` round trip, malformed and out-of-range frames, whole-packet rejection counted once, `seq <= highest_received`, the buffer trim with edge folding (a dropped jump press still jumps), `Player` state round trip, a no-loss reconcile that does not replay, and a reconcile from a grounded acked state while the current prediction is airborne past a ledge (lands on the server's path), all run inside an awaited `physics_frame`. `sample_local` aim from a known target point equals today's `_update_aim` result | All checks PASS | `test-results/net-test/output.txt` | Steps 2 and 4 | Changes to `net_input.gd`, `net_server.gd` buffering, `player.gd` state methods |
| T4 | AC4, N8 | Same file: `NetLaunch.parse([])` is OFFLINE; both flag forms parse (CE4); debug hooks ignored when parsed as non-debug. Plus the smoke `godot --headless --path . --quit-after 300` | OFFLINE with no flag; smoke ends with no `SCRIPT ERROR`; every existing suite passes unchanged in T6 | `test-results/net-test/output.txt`, `test-results/net-smoke/output.txt` | Step 1 (suites), step 3 (parse) | Any change to `boot.gd`, `player.gd`, `net_launch.gd` |
| T5 | B4, AC2 (process level) | `godot --headless --path . -s tests/test_net_processes.gd`. All paths are absolute (globalized user dir); a random port P and a random token K per run. Starts: server `--log-file <abs>/net_server.log --server --bind 127.0.0.1 --port P --seed 4242 --net-token K --net-quit-after 40`; client A `--log-file <abs>/net_a.log -- --connect 127.0.0.1 --port P --net-token K --net-autopilot right:40 --net-report <abs>/net_a.txt --net-quit-after 35` (the `--` form for the game flags; `--log-file` stays before `--`); client B `--log-file <abs>/net_b.log --connect 127.0.0.1 --port P --net-token K --net-report <abs>/net_b.txt --net-quit-after 35`. Polls the reports for up to 25 s; then stops the server first so the clients print `NET: disconnected` and exit, waits up to 5 s, and uses `OS.kill` only as a fallback; a 40 s `SceneTreeTimer` watchdog kills the children and prints `FAIL:` | B's report shows A at least 32 px right of where B first saw it. At least 60 ticks after A's report enters phase `done`, B's view of A is within **1.0 px** of A's reconciled position in A's report. All three logs exist (a missing log is `FAIL:`), each is printed into the test output, and any `SCRIPT ERROR` or `Parse Error` in them prints `FAIL:`. All children have exited and the files are deleted | `test-results/net-processes/output.txt` | Step 6 | Changes to `boot.gd`, `net_launch.gd`, `net_raid.gd`, `net_client.gd`, the debug hooks |
| T6 | AC5, D1 | `TEST_CMD` from `hive.conf` (sourced and run with `bash -c "$TEST_CMD"`, as `hive-ship.sh` does) | Exit 0; no `SCRIPT ERROR`, `Parse Error` or `FAIL:`; `test_move_trace`, `test_net` and `test_net_processes` appear in the output | `test-results/net-suite/output.txt` | Step 7 | Any code change after the run |
| T7 | AC1, D2 | `git diff origin/main -- docs/design.md` | A `## Networking` section states N1-N10, with the (proposal) items marked; the Multiplayer and PvP bullet reflects online-only at launch; no party-size rule | `test-results/net-design/diff.txt` | Step 7 | Edits to the section |
| T8 | D4 | `grep -rn "net-autopilot\|net-report\|net-quit-after\|net-token" scripts/` plus T4's non-debug parse | Every hook is parsed only behind `OS.is_debug_build()` | `test-results/net-gating/output.txt` | Step 6 | Changes to `net_launch.gd`, `net_raid.gd` |
| T9 | D5 | `grep -rn "@rpc\|server_relay" scripts/net/` plus T2's runtime `server_relay` check | Only the input method is `any_peer`; every other RPC is `authority`; `server_relay = false` | `test-results/net-authority/output.txt` | Step 5 | Any new RPC |
| T10 | D6 | `git diff --name-only origin/main...HEAD` | `project.godot` and `scripts/main.gd` absent | `test-results/net-scope/output.txt` | Step 8 | Any later commit |
| T11 | AC4 (movement unchanged) | `godot --headless --path . -s tests/test_move_trace.gd` | Matches the golden trace recorded on `main` in step 0 (positions and velocities within 0.05 px; crouching, on_ladder, floor, `aim_angle` and `facing` exactly); every scripted phase observed | `test-results/net-move-trace/output.txt` | Step 1, and again after the rebase | Any change to `player.gd` movement or a re-record of the golden file |

Human-gated (playtest at human review, not a blocker for AI verification):

- Prerequisite: the PR branch checked out; `godot --headless --path . --import --quit` run once.
- Action: start `godot --headless --path . -- --server --bind 127.0.0.1`, then two windows with
  `godot --path . -- --connect 127.0.0.1`; walk, jump, climb a ladder and crouch in both.
- Expected: each window shows both avatars; your own movement responds at once; the other avatar moves smoothly and
  shows crouch and ladder poses.
- Post-check: the owner comments on the PR whether movement feel and the 100 ms remote delay are acceptable; tuning
  goes to a follow-up ticket.

## 8. Repository-specific considerations (`docs/agents/planning.md`)

- **Server authority** (Atlas recommendation, adopted): clients send input frames only; positions come from the
  server; all server-to-client RPCs are authority-only; `server_relay` is off; the input path is validated and
  rate-bounded (N3); T2 and T9 prove it.
- **design.md in the same PR** (team policy): T7.
- **project.godot** (hot file): not touched (D6, T10). No new autoload, input action or physics setting is needed.
  This keeps #154 from being conflict-risk.
- **Debug gating** (CLAUDE.md): the test hooks are debug-only (T8); `--server`/`--connect` are real features.
- **Pixel art and 16 px grid**: no new art; puppets use `Player`'s existing drawing.
- **Inventory/stash data model**: untouched (no profile work on the network path).
- **Party size beyond duos** (unresolved question): untouched. The server's peer cap of 8 is a technical limit in
  code only.

## 9. Risks

- **R1 Merge conflicts on `player.gd` and `boot.gd`.** #148 changes aim and jump input in `player.gd`; #164 touches
  `player.gd` and `boot.gd`. Whichever lands first, fold its input reads into `NetInput.sample_local` (pad aim via
  `aim_target()`, `_pad_in_panel()` gating jumps) rather than re-adding direct `Input` reads. If #148 lands after
  step 0, re-record the golden trace on the new `main` before rebasing (its jump gating does not change the KBM
  trace, so the file should not change). Rerun T11 and T1-T6 after the rebase.
- **R2 Offline movement drift from the refactor.** Guarded by T11's trace (including aim and facing) and the full
  `TEST_CMD` at the step 1 checkpoint. T11 uses a 0.05 px position tolerance because the golden file is recorded on
  one platform and `TEST_CMD` also runs on the owner's Mac; if a platform still differs beyond it, record per-platform
  golden files rather than widening the tolerance. Sampling happens once per tick where `Input.is_action_just_pressed` was read, so edges are unchanged.
- **R3 Shared static state in the in-process harness.** `Level.W/H`, `RoomLibrary`, `Sfx`, autoloads and the
  `damageable` group are shared across the three branches. All branches use the same seed, so `W/H` agree; no
  damage exists in slice 1; the harness never reads the global `Input`. This is why T5 exists: it proves AC2 with
  three separate processes. Document both at the top of `test_net.gd`.
- **R4 Test flakiness** (ports, CPU contention while other suites run). In-process (T1-T3): one physics step per
  frame, a settle precondition, coverage minimums, comparisons against the server's history rather than its live
  position, and a watchdog. Process level (T5): the autopilot start condition, seconds-based quit timers, a per-run
  token and random port, graceful shutdown, the watchdog, a 25 s poll and a port retry. If it still proves flaky on a dev
  machine, the fallback is to keep it out of `TEST_CMD` and run it as a separate evidence step; that needs a human
  decision because AC5 names `TEST_CMD`.
- **R5 Floating-point divergence between server and client.** Same binary and fixed 1/60 delta make it exact on one
  machine (CE3: dx = 0.0); T1(c) checks it; across platforms small errors are corrected by N4.

## 10. Open items for the human approver

- **H1** Default port 24600 (any free UDP port works; nothing depends on it yet).
- **H2** N6's "no lag-compensation rewind at first" is a PvP fairness choice, recorded as a proposal. Slice 1 does
  not depend on it.
- **H3** N5's 100 ms remote interpolation delay sets PvP feel; recorded as a playtest-tuned default.
- **H4** N7 has no grace period of live state after sight is lost, and the client hides the entity at once, as the
  fog does today (the owner's "never send hidden enemies" rule is kept strictly). Say if a short grace or a fade is
  wanted as an explicit design change.
- **H6** N3's input buffer cap (trim after the buffer stays above 6 frames for 10 ticks) is a tunable default;
  localhost tests cannot show real-network jitter, so tune it in the first remote playtest.
- **H7 Review status.** Rev 3 is unreviewed after two failed red-team cycles. Choose one: approve rev 3 as is, ask
  for a third red-team cycle, or narrow the work package (for example, split the decisions and design.md section from
  the build).
- **H5** `--connect` is not debug-gated (it is the only way to join until matchmaking exists). Say if release builds
  should refuse it until Steam login lands.

## 11. Red-team cycle 1 (FAIL) → rev 2

| Finding | Change |
|---|---|
| B1 replay outside the physics frame | §2 fact; N4 store-newest and reconcile at the start of the physics tick; debug assert; T1(c) mid-move reconciliation check; T3 in `physics_frame` |
| B2 T5 race and undefined terms | N8 autopilot start condition, seconds-based `--net-quit-after`, client quit on disconnect; T5 watchdog |
| W1 T5 lacks a tolerance | A reports too; T5 1.0 px check after A stops |
| W2 child output not grepped | `--log-file` per child, printed and grepped by T5 |
| W3 typed param and relay | N3 `Variant` param and `is_server()` guard; N1 `server_relay = false`; T2 (3) relayed snapshot |
| W4 weak drift guard | Step 0 golden trace (T11); step 1 checkpoint is the full `TEST_CMD` |
| W5 per-role input, puppet fields | §4 `player.gd` row; N5 puppet entry |
| W6 grace period and shooter leak | N7 no live grace; N6 no shooter id for unseen shooters; H4 |
| W7 buffer latency | N3 trim to 2 with edge folding; T3 |
| W8 tight tolerances | T1(d) against the server's history at the render tick; N = 60 |
| M1 floor snap, crouch collider | N4 |
| M2 timers in replay | N4 and step 1 timer split |
| M3 seq rule, early size check | N3 |
| M4 nested forgery, flooding | T2 (1) and (5) |
| M5 protocol version, layout params | N10 |
| M6 both directions | T1(f) |
| M7 evidence files | T7-T10 evidence paths |
| M8 `--` form, default port | T5 |
| M9 peer cap | §3 tail, §8 |
| M10 disconnect behaviour | N8 |

## 12. Red-team cycle 2 (FAIL) → rev 3 (unreviewed)

| Finding | Change |
|---|---|
| B1 T1 (c)/(d) vacuous or flaky | §7 preamble: `max_physics_steps_per_frame = 1`, settle precondition, watchdog; T1(c) per-interval exclusion of repeats and drops, at least 10 checks; replays overwrite recorded predictions (N4); T1(d) against the server history interpolated to the fractional render tick, at least 30 checks, zero starved ticks |
| W1 offline aim and facing | OFFLINE `_update_aim` unchanged (N3, §4, step 1); T11 records `aim_angle` and `facing`; T3 `sample_local` aim unit |
| W2 exact golden across platforms | T11 0.05 px tolerance, exact discrete states, phase self-checks; R2 |
| W3 T5 logs, port, shutdown | `--log-file` before `--`, absolute paths, random port, `--net-token`, server-first shutdown, missing log is `FAIL:` |
| W4 no watchdog in `test_net.gd` | §7 preamble |
| W5 T2 ambiguities | Whole-packet rejection counted once (N3); B's sender paused; (5) against a control run; runtime `server_relay` check |
| W6 hidden floor state | N4 reconcile only on mismatch, `apply_floor_snap()`; T3 ledge case |
| W7 fade changes the fog rule | N7 instant hide as today; H4 |
| W8 buffer trim of 2 | N3 (proposal) cap 6 sustained 10 ticks, `dropped_frames`; H6 |
| M1 grep `-r` | T8, T9 |
| M2 non-debug parse | `NetLaunch.parse(args, debug)` (§4) |
| M3 unbounded records | Ring buffers (§4) |
| M4 room files | `room_ids` check in N10; slice-1 note on `avoid_rooms` |
| M5 B3 unverified | T1(g) |
| M6 stale base | Planning base note; step 7 append position |
| M7 puppet redraw | §4 `player.gd` row |
| M8 analog ladder | N3 `move_y`; step 1 |
| M9 fixture clearance | §7 preamble precondition |
| M10 autopilot end marker | N8 report phase; T5 |
| M11 tick order | N4 and §4: `NetRaid._physics_process` order; PREDICTED physics off |
| M12 headless CPU | N8 `Engine.max_fps = 120` (verify in step 4 that headless is otherwise uncapped) |
| M13 handler guards | N3 |
