# Technical plan: #81 Live raid instances (shared raids of about 6 players, late joins)

Status: **DRAFT rev 1** (2026-11-19). Not approved. This is a reversible default: the owner has not said which epic goes
first, and has not answered the questions in §5. Each question has a default that this plan builds unless the owner
answers otherwise. The draft is published as a draft PR with a [PLAN] comment on #81; no child issues are filed until
approval (§11).

Work package: `tkneeland/derelict#81` (epic; `p1`, `epic`; assigned to schans2; un-parked by default on 2026-11-19, see
the triage comment on #81). Planning base: `main` @ 0475981 (code read at d6eb0f0; the commits between touch only
`tests/flake_hunt.sh`, `tests/test_debug_gate_guard.gd` and `docs/agents/testing.md`). Depends on #36 (every child closed; #36 is
`ready-for-human` with the HG2/HG3 playtests open). Related: #69 (space map and flight), #155/#156 (server profile and
login, closed), open PR #295 (plan for #161 pirates; no file overlap).

## 1. Intent and relationship to the contract

The fixed contract is issue #81; it is not restated. Its four scope lines map to this plan as follows:

| #81 scope line | This plan |
|---|---|
| About 6 players each; join one with room and at least 8 min left, otherwise a new one starts | L1-L7, children C1-C3, C5 |
| Late joiners land in a picked-over map with stirred-up mobs | L8, H3, H4, child C4 |
| Sectors become shared once the server lands | **Not planned here by default** (H1): a separate system (a sector server, Q38), proposed for #69 |
| Related: #36 multiplayer | Builds on #36's dedicated server; reopens none of N1-N15 |

Owner records this plan builds on (`docs/grill-decisions.md`): **Q16** own servers, US-East only for EA, autoscaling
fleet; **Q20/Q36** at most 8 players per raid, typically ~6, late joiners fill slots; **Q21** no matchmaking (sector
depth is the difficulty band); **Q23** disconnect body stays, no reconnect yet; **Q37** normal raids 20 min, boss 30 min;
**Q38** sectors are one shared world each with interest management. design.md "Raids on planets" holds the #81 wording.

## 2. Epic exit criteria (proposed; HG1 approves them)

- **X1 Allocation by the server.** A player who asks to raid a derelict is placed by the server, never by the client, in
  a running instance of that derelict that has room and at least 8 minutes left; when none has, a new instance starts
  and the player joins it.
- **X2 Late joiners.** A late joiner enters the live world as the earlier players left it (looted containers, bodies,
  opened or broken doors, mobs where they are and in whatever state they are), with the server's remaining clock, plus
  the stirred-up rule chosen in H3.
- **X3 One run per player across the host.** A player id has at most one active raid run across every instance the
  director runs; an instance in director mode admits only a player the director seated there. No client message can
  pick an instance, a port, a seed, or bypass the room or 8-minute rule.
- **X4 Lifecycle.** The director launches instances and reaps them when they exit; a crashed instance or a restarted
  director never lets a player id hold two runs, and a crashed instance's players are settled by the existing profile
  crash guard (`Profile.resolve_abandoned_raid`: a death).
- **X5 Unchanged paths.** `--server`/`--connect` without a director, the debug "Join dev server"/F7 path (HG2 of #36),
  and offline single-player behave exactly as today; the full suite passes; `docs/design.md` records every decision.
- **Out of the epic:** shared sectors (H1), a multi-host or autoscaling fleet and regions (Q16; H5), parties joining
  together (Q15), the 2-minute reconnect (Q23), an online overworld, hub or stash (#69, #72), matchmaking by skill
  (Q21 says none), spectating.

## 3. Current state (planning read, `main` @ d6eb0f0)

- **One raid per process.** `NetRaid.start_server` builds one level (seed from `--seed` or `randi()`), mobs, crates,
  doors, events and the `Raid` rules, and the clock starts at server start, not at the first join (design.md "Raid
  clock"). When every run has ended (or the clock ran out with no run) the server prints `NET: raid finished` and a
  real `--server` quits with exit 0 (`net_raid.gd` `raid_finished`, design.md "Raid end and process exit").
- **Late join already works inside one process.** `_on_peer_packet` admits a hello while `rules.time_left > 0`;
  `raid_info`'s seventh field carries the remaining clock "so a late joiner starts right" (`net_raid.gd:481-482`). A
  late joiner already shares the live world (containers, bodies, doors and mobs are server state). Refusals exist for
  `in_use`, `played` (one run per player per raid, `_had_run`) and `raid_over`
  (`tests/test_net_raid_rules.gd:767-772`).
- **Every avatar spawns at `level.player_spawn`** (`NetRaid._spawn_avatar`, `net_raid.gd:1408-1421`).
- **Capacity.** `NetRaid.MAX_PEERS := 8` is the ENet connection cap. A disconnected avatar whose run is unfinished keeps
  its `NetServer.Peer` (`remote` false) but frees its ENet slot, so ENet alone does not cap live avatars at 8.
- **The session lock is per process.** `in_use` checks only this process's `server.peers`; `_had_run` is per process.
  `ProfileStore` reads and writes `user://server_profiles/<id>.json`, shared by every server process on a host.
  **Hazard for #81:** two instances on one host could each admit the same player id. The second `open` sees the first's
  raid-started mark and runs `resolve_abandoned_raid` (a death: loadout cleared, so it gets the loaner kit), while the
  first still holds the original loadout in memory; whichever saves last wins. That is a duplication and loss path
  (planning.md: single owner per item). X3 and L4 close it.
- **Mobs calm down.** `Mob.hear` puts a patrolling mob in ALERT for `HEARD_TIME` (4 s); then it patrols again. Swarm
  packmates alert each other within 160 px. So today a late joiner meets mobs displaced by earlier fights, not mobs that
  stay stirred up (H3).
- **The overworld is local.** `SpaceMap.dock()` on a derelict calls `Profile.get_current().begin_raid()` and loads
  `main.tscn` (offline raid). Both derelict docks (`derelict_a`, `derelict_b`, `Sector.docks()`) start the same random
  raid. The debug dev path (`NetLaunch.dev_join`, stash button and F7) joins `127.0.0.1:24600` directly.
- **Launch.** `NetLaunch.Mode { OFFLINE, SERVER, CLIENT }`; debug hooks are read only when `OS.is_debug_build()`.
  `tests/test_net_processes.gd` and `tests/test_net_full_raid_processes.gd` already start real Godot children with
  `OS.create_process(OS.get_executable_path(), ...)` and kill them on every exit path.
- Reject codes travel as `NetAuth.encode_reject(code)` (at most 31 bytes); `NetAuth.message_for` falls back to "The
  server refused the login." for an unknown code, so new codes need no protocol bump.
- No `GLOSSARY.md` or `docs/adr/`; design.md "Networking" holds the network terms.

## 4. Decisions (proposed; written to design.md "Networking" by the child that builds each)

New terms (added to the Networking "Terms" line by C1): **raid instance** (one dedicated server process running one
raid of one derelict), **director** (the server process that places players in instances and launches and reaps them),
**seat** (the director's short-lived grant of one slot in one instance to one player id), **session lock** (the
director's record that a player id holds a seat or a live run somewhere; at most one per id).

- **L1 Process model.** One raid per process stays (N8). A new launch mode in the same binary,
  `--director [--port N] [--bind IP] [--instance-ports A-B] [--max-instances K]` (headless), runs the director. It
  launches `--server` children on the same host through an `InstanceLauncher` interface; `LocalProcessLauncher` uses
  `OS.create_process` with the real executable and a free port from the range. A cloud fleet launcher replaces it later
  (H5). Defaults *(default)*: director port 24590, instance ports 24601-24640, `--max-instances` 4 (RAM).
- **L2 Pools.** Instances are pooled by derelict id (the `Sector` dock id the player docked at). A request names a
  derelict id the director knows; anything else is refused `unknown_derelict`. A new instance gets a fresh layout seed
  (the server's own roll; the director never passes `--seed` outside debug tests).
- **L3 Allocation rule (#81, Q20/Q36).** An instance is eligible for a request when it is in the request's pool, linked
  (L6) and running, `occupied < ROOM_CAP` where `occupied` = its live runs (unfinished, including disconnected avatars)
  plus its unexpired seats, and its remaining clock is at least `MIN_TIME_LEFT` = 480 s at the moment of seating. Among
  eligible instances the director picks the most occupied (fill first), then the most time left, then the oldest.
  None eligible: launch a new instance in that pool, wait for its `ready` (timeout 20 s), seat the player there. At
  `--max-instances` with none eligible: refuse `busy`. `ROOM_CAP` = 8 *(default, H2)*. So a normal instance takes new
  players during its first 12 minutes and a boss instance during its first 22.
- **L4 Session lock (X3).** The director keeps `player_id -> (instance, seat | run)` from seating until the instance
  reports that player's run settled. A request for a locked player id is refused `in_raid`. An instance started by the
  director (`--director-link`) admits a hello only when, after its existing login check derives the player id, it holds
  an unexpired seat for that id (else `no_seat`); it consumes the seat and reports `joined`. The existing `in_use`,
  `played` and `raid_over` checks stay, and an instance also refuses `full` when its live runs are already `ROOM_CAP`
  (defence in depth). Standalone `--server` (no link) admits exactly as today.
- **L5 Seats.** A seat lives `SEAT_TTL` = 20 s. An unused seat expires on both sides (director and instance) and frees
  the slot and the lock. The director sends the seat to the instance before it replies to the client, so the client's
  hello can never arrive before the seat.
- **L6 Instance link.** The director listens on `127.0.0.1` only (link port = director port + 1). It starts each
  instance with `--director-link <port> --instance-id <n>` and passes a per-director random secret in the environment
  (`DERELICT_LINK_SECRET`, never on the command line, never logged). Messages are length-prefixed JSON over TCP
  (`StreamPeerTCP`/`TCPServer`), each at most 4 KB, versioned by `DirectorLink.VERSION`. Instance to director: `hello
  {id, secret, version}`, `ready`, `status {time_left, live, accepting}` once a second and on every change, `joined
  {player_id}`, `settled {player_id}`, `finished`. Director to instance: `seat {player_id, ttl}`, `unseat {player_id}`.
  The first message must be a valid hello within 5 s or the link is closed. An instance whose link is down refuses every
  new hello (`no_seat`) and keeps running its raid; it retries the link every 2 s and on reconnect sends `hello` plus one
  `joined` per live run.
- **L7 Director restart and crashes (X4).** The director writes a registry (`user://director/instances.json`: id,
  pid, port, pool, start time) on every launch and reap. On start it reads it: instances still running
  (`OS.is_process_running`) are re-adopted when they re-link within 10 s, and their live runs re-lock their player ids;
  any that do not re-link are killed. Until adoption ends the director refuses requests `busy`. An instance process that
  exits or dies is reaped: its seats and locks are released; a player whose run was unsettled is settled by the profile
  crash guard on the next login (a death), exactly as after a single-server crash today. An instance with no live run and
  no seat whose clock is below `MIN_TIME_LEFT` can never take a player again: the director stops it.
- **L8 Late joiners (#81 line 2).** A late joiner joins the live world as is: nothing is reset or refilled for them.
  They spawn at `level.player_spawn` like everyone *(default, H4)*. Stirred-up mobs follow H3 *(default: option a,
  emergent only; no new mob rule)*.
- **L9 Client join path.** A new real launch flag `--director <host> [--port N]` (release builds too, like `--connect`)
  marks an online session (`NetLaunch.online`). In an online session, docking at a derelict on the space map does not
  start an offline raid and does not call the local `Profile.begin_raid()`: it opens a "Finding a raid" screen that
  connects to the director, sends a join request (`DirectorProtocol` hello: protocol version, the same login credential
  as the raid hello, the derelict id), and on `assigned [host, port]` hands the client config to `NetRaid` through
  `NetLaunch.pending` (the #269 hand-off) and connects as today. A refusal shows `NetAuth.message_for(code)` on the
  existing `LoginFailed` screen. The result screen's Continue returns to the title route, as today (no online overworld
  yet). The director's reply carries only host and port: never another player, an instance id, a seed or a count. The
  debug "Join dev server"/F7 path is unchanged. Without `--director`, docking stays offline.
- **L10 Director login.** The director validates the credential with the same `NetAuth` rules and validator as the
  raid server (Steam ticket, or a dev login only in debug builds with `--allow-dev-login`), derives the player id the
  same way, and takes one request per connection (then disconnects; a connection silent for 5 s or sending a malformed
  or oversized request is refused `bad_hello`). The instance validates the credential again on its own hello (L4), so a
  forged director reply cannot get anyone in.
- **L11 Debug hooks** (read only when `OS.is_debug_build()`): director `--director-min-left <s>` (overrides
  `MIN_TIME_LEFT`), `--director-raid-duration <s>` (passed to every instance as `--net-raid-duration`), and
  `--director-seat-ttl <s>`; the existing `--allow-dev-login` is passed through to instances. No hook seats, moves or
  settles a player.
- Records with no new decision, written by the child that builds them: Q20/Q36 (cap 8, late joiners fill slots), Q21
  (no matchmaking), Q16 (own servers; one host now).

## 5. Owner questions (the plan builds the default unless told otherwise)

Asked on #81 at publication (§11). Every default is reversible in a later PR.

- **H1 Shared sectors.** #81 lists "Sectors become shared once the server lands". A shared sector (Q38: one world per
  sector, no player cap, interest management for ships, Q40 space disconnects) is a separate server and state model
  from raid instances, and Q35's build order puts online raids first, then travel, pirates and boarding.
  *Default:* not planned or filed under #81; move the line to #69 (space map and flight) by a comment on both issues.
  Alternative: a child epic under #81 planned separately.
- **H2 Room.** *Default:* `ROOM_CAP` 8 (Q20/Q36), fill the most occupied instance first, so a typical raid has ~6 once
  extracts and deaths thin it. Alternative: fill to 6 and keep slots 7-8 for parties later (Q15).
- **H3 Stirred-up mobs.** *Default (a):* emergent only: late joiners meet mobs where earlier fights left them, with no
  new mob rule (mobs that heard a fight still calm down after 4 s, as today). Option (b): a "stirred" rule: a mob that
  has heard or fought any player this raid keeps patrolling at alert speed and notices at 1.25x range for the rest of the
  raid; design.md "AI mobs" would record it, and C4 adds it with a test. Option (c): the owner's own rule.
- **H4 Late-joiner spawn.** *Default:* the level's one spawn, as now. Alternative: a late joiner spawns at the spawn
  point farthest from every living avatar among the level's start rooms (needs a second spawn per layout; C4 would add
  it).
- **H5 Fleet.** *Default:* one director on one host launching local processes; a multi-host, autoscaling US-East fleet
  (Q16) is a later epic. Alternative: plan the fleet now.
- **H6 Pools.** *Default:* one pool per derelict dock id (`derelict_a`, `derelict_b`). Alternative: one pool for all.
- **H7 Full host.** *Default:* at `--max-instances` with no eligible instance the request is refused `busy` ("All raid
  servers are busy. Try again shortly."). Alternative: a queue with an ETA.
- **H8 Director architecture.** The owner has not chosen how players are placed. *Default (L1, L6, L9):* a `--director`
  mode in the same game binary that launches `--server` children on one host, talks to them over a localhost TCP link
  with a shared secret, and is reached by clients through a `--director <host>` launch flag. Alternative: no director;
  raid servers pre-started on fixed ports and the client tries them in order (simpler, but the client then picks the
  instance, which breaks X3 and server authority). Another alternative: wait for the fleet epic (H5) and build placement
  there.
- **H9 Epic order.** The owner has not said whether #81 goes before the other open epics. *Default:* plan #81 now
  (un-parked by the triagemaster) and file children only after HG1; nothing here blocks another epic from going first.

## 5b. Child work packages, order and dependencies

Every child is `p1`, `Part of #81`, updates `docs/design.md` in the same PR, and runs the DoD in §8. C2, C3 and C4 all
edit `scripts/net/net_raid.gd`, so they run strictly one at a time (as #36's network slices did). C1 adds new files only.

| Child | Files it edits or adds | Shares a file with |
|---|---|---|
| C1 | new `scripts/net/director/{instance_director,instance_launcher,local_process_launcher,director_registry}.gd`, new `tests/test_director.gd`, `docs/design.md` | none |
| C2 | new `scripts/net/director/director_link.gd`, `scripts/net/net_raid.gd` (admission, link, reports), `scripts/net/net_launch.gd` (`--director-link`, `--instance-id`), `scripts/net/net_auth.gd` (codes), new `tests/test_director_link.gd`, `docs/design.md` | C3 (`net_raid.gd`, `net_launch.gd`, `net_auth.gd`), C4 (`net_raid.gd`) |
| C3 | new `scripts/net/director/{director_server,director_protocol,director_client}.gd`, new `scenes/finding_raid.tscn` + `scripts/net/finding_raid.gd`, `scripts/net/net_launch.gd` (`--director` client and server modes, L11 hooks), `scripts/meta/boot.gd` (director mode route), `scripts/overworld/space_map.gd` (online dock), `scripts/net/net_auth.gd` (messages), `scripts/net/net_raid.gd` (pending hand-off only), new `tests/test_director_join.gd`, `docs/design.md` | C2, C4 |
| C4 | `scripts/net/net_raid.gd` (spawn rule if H4 changes), `scripts/mob/mob.gd` (only if H3 is b or c), new `tests/test_net_late_join.gd`, `docs/design.md` | C2, C3 |
| C5 | new `tests/test_net_instances_processes.gd`, `test-results/`, `docs/design.md` (epic exit) | none (runs last) |

Order: `C1 → C2 → C3 → C4 → C5` (C4 may swap ahead of C3 if H3/H4 are answered first; never in parallel with either).

### C1 Instance director core (offline logic)
- **Scope:** L1-L5 and L7 as pure logic with injected time and launcher: the instance table, pools, the allocation rule,
  seats with TTL, session locks, launching and reaping through `InstanceLauncher`, the registry with re-adoption and
  stopping of dead-empty instances. `LocalProcessLauncher` (real `OS.create_process`, port allocation from the range,
  `OS.kill`, `OS.is_process_running`). No network I/O yet: link and front door messages arrive as method calls.
- **AC:** C1.1 with a fake launcher and clock (`tests/test_director.gd`): a request with no instance launches one and
  seats the player after `ready`; a second request for the same pool joins it; an instance at `occupied` = 8 (live
  plus seats) is skipped; an instance under 480 s left is skipped and a new one launched; fill-first then most-time-left
  ordering holds over three instances; pools never mix; `unknown_derelict` and `busy` at `max_instances`. C1.2 locks: a
  locked id gets `in_raid`; the lock holds from seat to `settled`; an expired seat frees its slot and lock; a reaped
  instance frees every seat and lock it held. C1.3 restart: a registry naming a running instance that re-links
  restores its locks; one that does not re-link within 10 s is killed; requests during adoption get `busy`. C1.4 a
  dead-empty instance (no runs, no seats, under 480 s) is stopped. C1.5 `LocalProcessLauncher` starts and kills a real
  child (a headless Godot with `--quit-after 600`) and reports it exited.
- **Exclusions:** no change to `net_raid.gd`, `net_server.gd`, `net_client.gd`; no protocol change.

### C2 Instance link and director-mode admission (needs C1)
- **Scope:** L4, L5 (instance side), L6. `DirectorLink` on both ends (director: `TCPServer` on 127.0.0.1; instance:
  `StreamPeerTCP` client with retry), the secret from `DERELICT_LINK_SECRET`, the message set and size limit. In
  `NetRaid`: with a link, the seat check after login (`no_seat`), the `full` check, `joined`/`settled`/`finished`
  reports, `status` once a second and on change; without a link, admission unchanged. New reject codes `no_seat`,
  `full` in `NetAuth.MESSAGES`.
- **AC (`tests/test_director_link.gd`, in process with the net harness and a real `InstanceDirector` over real TCP):**
  C2.1 a seated player's hello is admitted and the director receives `joined`, then `settled` after the run extracts,
  and after a mid-raid disconnect ends as KIA at the clock (Q23). C2.2 a hello with no seat, with another player's seat,
  or after the seat expired is refused `no_seat` and spawns nothing. C2.3 live runs at 8 refuse `full` even with a seat.
  C2.4 a link hello with a wrong secret or version, an oversized or malformed message, and a client-side forged link
  message are refused and change nothing. C2.5 link down: the instance refuses new hellos and keeps its raid running;
  on reconnect the director's locks match the instance's live runs. C2.6 the secret never appears in any log line or
  outbox payload. C2.7 `tests/test_net.gd`, `test_net_raid_rules.gd`, `test_net_auth.gd`, `test_net_profile.gd` pass
  unchanged (standalone admission).
- **Exclusions:** no client-facing director port; no client change beyond reject messages.

### C3 Director front door and the client join path (needs C2)
- **Scope:** L9, L10, L11. `--director` server mode (`DirectorServer`: ENet listener, one request per connection,
  login validation, allocation through `InstanceDirector`, the `assigned`/refusal reply) and client mode (`--director
  <host>`: online session; `DirectorClient`; "Finding a raid" screen; the `NetLaunch.pending` hand-off to `NetRaid`);
  the space map's online dock (no offline `begin_raid()`); `Boot` routes for both modes.
- **AC (`tests/test_director_join.gd`, in process: a director with `LocalProcessLauncher` replaced by an in-process
  launcher that starts harness server branches):** C3.1 two clients ask for `derelict_a`: both are assigned the same
  instance and join it; a client asking for `derelict_b` gets a different instance. C3.2 forged requests are refused and
  launch nothing: an unknown derelict, a request naming a host, port, seed or instance, a second request on one
  connection, an oversized or malformed request, a dev login without `--allow-dev-login`, a release-build dev login.
  C3.3 the reply carries only host and port (shape-checked by the client; a malformed reply fails to the title route
  with a message). C3.4 a player already in a run asking again gets `in_raid`. C3.5 docking at a derelict with no
  `--director` starts the offline raid exactly as before (`test_overworld.gd`, `test_overworld2.gd`,
  `test_net_launch_path.gd` pass unchanged);
  with `--director` the local profile file is untouched. C3.6 a release build parses `--director` (real path) and
  ignores every L11 hook.
- **Exclusions:** no online overworld, hub or stash; no change to the raid protocol beyond C2's codes.

### C4 Late joiners: picked-over world and stirred-up mobs (needs C2; after C3 in time)
- **Scope:** L8 and the H3/H4 answers. With the defaults this child adds no gameplay code: it proves X2 and records it.
  With H3 (b) or (c) it adds the mob rule in `mob.gd` (server and offline alike) and its test; with H4's alternative it
  adds the spawn rule.
- **AC (`tests/test_net_late_join.gd`, in process):** C4.1 A loots a crate, kills a mob and opens a door; B joins 30 s
  later: B's first snapshots and `CONTENTS` show the crate without A's items, the mob as a body, the door open, and B's
  clock equals the server's within one tick of rounding. C4.2 B's join changes no container, body, door or mob state.
  C4.3 (only with H3 b/c) a mob that heard A's shots still has the stirred rule when B arrives, and an offline mob test
  pins the same rule. C4.4 no N7a leak to B of anything out of B's sight at the join (outbox check as in
  `test_net_interest.gd`).

### C5 Full instances process test and epic exit (needs C3, C4)
- **Scope:** the process-level proof and the epic closeout in design.md.
- **AC:** C5.1 `tests/test_net_instances_processes.gd` starts a real debug director (`--director --bind 127.0.0.1
  --allow-dev-login --max-instances 2 --director-raid-duration 90 --director-min-left 60`), then headless clients with
  `--director 127.0.0.1 --dev-login <name>` and a debug-only `--net-dock derelict_a` (C3 adds it to L11: the client asks
  for that derelict at boot instead of flying). A joins (instance 1 launched); B joins 5 s later (same instance: one
  server log names both logins); once instance 1 is under 60 s left, C joins (instance 2 launched). The director logs one
  `assigned` per client and two launches, every instance exits 0 after its raid, the director reaps both, no child log
  has `SCRIPT ERROR` or `Parse Error`; watchdog 180 s; every child killed on every exit path; dev profiles deleted. C5.2
  human playtest HG2 (§8) passes. C5.3 single-player and #36 suites unchanged.

## 6. Declared scope and exclusions (epic level)

In scope across the children: new `scripts/net/director/*`, `scripts/net/finding_raid.gd`, `scenes/finding_raid.tscn`,
`scripts/net/net_raid.gd` (admission, link, reports, hand-off, spawn only), `scripts/net/net_launch.gd`,
`scripts/net/net_auth.gd` (codes and messages), `scripts/meta/boot.gd` (routes), `scripts/overworld/space_map.gd`
(online dock), `scripts/mob/mob.gd` (only for H3 b/c), new `tests/test_director*.gd`, `tests/test_net_late_join.gd`,
`tests/test_net_instances_processes.gd`, `docs/design.md`, `test-results/`.

Out of scope: `project.godot` (hive HOT_FILE; no new input action, autoload or setting is needed: the director classes
are `class_name` scripts); `net_server.gd` and `net_client.gd` beyond what C2's reports need (expected none); the raid
protocol and snapshot format; the profile save format (no field added; the lock lives in the director); everything
listed out of the epic in §2.

## 7. Risks and repository considerations

- **R1 `net_raid.gd` serialises C2, C3, C4.** Dispatch one at a time.
- **R2 Server authority (planning.md).** The client sends a derelict id and a credential; the server decides the
  instance, the seed and admission. Forged-traffic ACs: C2.2, C2.4, C3.2, C3.4. The instance re-validates the login, so
  the director's reply is not a capability.
- **R3 Duplication (planning.md: single owner per item).** The cross-process session lock (L4) and restart adoption
  (L7) are the fix for the hazard in §3; C1.2, C1.3, C2.1, C2.5 test it. No save-format change, so save compatibility is
  untouched (no migration).
- **R4 RAM.** Each instance is a headless Godot process. `--max-instances` defaults to 4. C5.1 runs six Godot processes
  (director, two instances, three clients) and must run alone on the RAM-limited machine (free RAM at least 4.5 GB),
  outside parallel Godot work.
- **R5 Port use.** Tests use random ports 20000-45000 with one retry, as #36's harness does; the instance port range
  in tests is a random 8-port block.
- **R6 Shared statics in process.** `ProfileStore` defaults to `user://server_profiles`; in-process tests give each
  branch its own directory as the harness does (design.md N9), while C5's processes share the real one by design (that
  is the case L4 protects).
- **R7 Online overworld gap.** In an online session the space map, fuel and stash still use the local profile while
  raids use the server profile. That gap predates #81 (the #269 F7 path has it too) and belongs to #69/#72; C3 must not
  widen it (no local `begin_raid()`, no local write on an online dock).

## 8. Verification map

Run surface: local only. Real dependencies: Godot 4.6.2, real ENet and TCP on 127.0.0.1, real child processes
(`OS.create_process`). No external service: Steam is not exercised (dev login, as in #36; the Steam validator stays
stubbed). Fixtures: dev logins `dev_t_*` with profiles in per-test directories (in process) or the real
`user://server_profiles` deleted at the end (C5); the seat TTL, min-left and raid duration hooks of L11. Every network
test keeps #36's rules: random ports, `max_physics_steps_per_frame = 1`, a watchdog printing `FAIL:` (60 s in process,
180 s for C5.1), a timeout on every await, cleanup of every peer, socket and child PID on every exit path.

Commands (`docs/agents/testing.md`): build `godot --headless --path . --import --quit`; smoke
`godot --headless --path . --quit-after 300`; one file `godot --headless --path . -s tests/<file>.gd`; suite
`bash tests/run_all.sh` (picks up new `tests/test_*.gd`; pass = exit 0 and no `SCRIPT ERROR|Parse Error|FAIL:`);
before a PR touching a new network test, `bash tests/flake_hunt.sh <name> 10 1`. "Unchanged" means
`git diff --exit-code main -- <test files>` exits 0 and they pass.

| ID | Criterion | Command / action | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| V-C1 | C1.1-C1.5, X1, X3, X4 | `-s tests/test_director.gd` | all checks pass; real child started, killed, reported exited | `test-results/director/output.txt` | C1, after the allocation rule | `scripts/net/director/*` |
| V-C2 | C2.1-C2.7, X3 | `-s tests/test_director_link.gd`, then the C2.7 files; unchanged diff | pass; refusals counted, nothing spawned; diff empty | `test-results/director-link/output.txt` | C2, after the seat check | `director_link.gd`, `net_raid.gd` admission, `net_auth.gd` |
| V-C3 | C3.1-C3.6, X1, X5 | `-s tests/test_director_join.gd`; overworld and launch tests unchanged | pass; forged requests launch nothing | `test-results/director-join/output.txt` | C3, after the front door | `director_server/protocol/client.gd`, `net_launch.gd`, `boot.gd`, `space_map.gd` |
| V-C4 | C4.1-C4.4, X2 | `-s tests/test_net_late_join.gd` | B sees the picked-over world; zero N7a leaks at join | `test-results/net-late-join/output.txt` | C4 | `net_raid.gd` spawn/admission, mob rules, loot/door state |
| V-C5 | C5.1, X1-X5 | `-s tests/test_net_instances_processes.gd` (alone, after checking free RAM) | 3 assignments, 2 launches, both instances exit 0 and are reaped | `test-results/net-instances/output.txt` | C5 | any director or `net_raid.gd` change, L11 hooks |
| V-ALL | X5, D1 | build, smoke, `bash tests/run_all.sh` | exit 0, clean output | `test-results/suite/output.txt` | every child, before PR | any change |

**Human gates.**
- **HG1 Plan approval.** Prerequisite: this draft. Human action: the owner (or schans2 as assignee, as for #36)
  answers H1-H7 or accepts the defaults and approves. Expected: Status line reads APPROVED with the revision. Post-check:
  the [EXECUTION PLAN] comment on #81 links the approved revision before any child is filed.
- **HG2 Late-join playtest (C3, C5).** Prerequisite: the child's PR branch builds. Human action: run
  `godot --headless --path . -- --director --bind 127.0.0.1 --allow-dev-login`, then two windows
  `godot --path . -- --director 127.0.0.1 --dev-login a` (and `b`) that fly to the Derelict Freighter and dock; play a
  minute (loot a crate, shoot a mob); then a third window (`c`) docks at the same derelict. Expected: all three are in one
  raid; `c` finds the crate empty and the mob's body, and its clock matches; a fourth window docking at the Derelict
  Cruiser gets a different raid. Post-check: owner comment on the PR naming what was tried.

**Candidate evidence (planning).** None run: this machine is RAM-limited and another worker had Godot running. The §3
facts are from code reads at d6eb0f0 (`net_raid.gd:383-483`, `:1408-1421`; `profile_store.gd`; `mob.gd:116-127`;
`space_map.gd:418-437`; `tests/test_net_raid_rules.gd:767-772`), invalidated by changes to those lines.

### Definition of Done (every child)

- **D1** Build, smoke and `bash tests/run_all.sh` pass (exit 0, clean of `SCRIPT ERROR|Parse Error|FAIL:`), with the
  child's new tests picked up by `run_all.sh`.
- **D2** `docs/design.md` records the child's decisions (§4) in the same PR; C5 updates "Raids on planets" and
  "Multiplayer and PvP" to describe what is built.
- **D3** Evidence committed under `test-results/` (root cleared first) and linked from the PR.
- **D4** Debug-only flags and hooks (L11, `--net-dock`) are read only when `OS.is_debug_build()`.
- **D5** Server authority: no client message picks an instance, port, seed or seat, or sets a position, HP, inventory,
  outcome or result; the link secret is never logged or sent to a client.
- **D6** `project.godot` untouched (hive HOT_FILE).
- **D7** "Pass unchanged" tests are byte-identical to `main` and pass.
- **D8** The child's §8 rows are PASS with evidence; nothing BLOCKED or SKIPPED is reported as PASS.

## 9. Review

Red-team: not run. `docs/agents/planning.md` classifies "/atlas-red-team only when the owner asks" (hive.md rule 14)
as confirmed team policy, which this plan follows. Its Review section also lists networking/server-authority plans as
red-team-required; because L4/L7 change server authority and duplication safety, **the planner recommends the owner
ask for `/atlas-red-team` on this plan before HG1**.

## 10. Repository considerations from planning.md

- Gameplay or design decision change: every child updates design.md in its PR (D2).
- Epic: planned here first (rule 14).
- `project.godot`: untouched, so no child is `conflict-risk` on that ground.
- Networking/loot/extraction: server authority (R2, D5).
- Inventory/stash: duplication safety by the session lock; no save-format change (R3).
- Pre-made party size: not touched (H2's alternative names parties only as a reason, and decides nothing about them).

## 11. Publication

Done with this draft (the hive's planning run):

1. This file committed on branch `plan/81-live-raid-instances` (worktree `.claude/worktrees/81/derelict`) and opened as
   a draft PR "Plan #81: live raid instances (draft)" that references #81.
2. A short `[PLAN]` comment on #81 linking the PR and listing H1-H9 with their defaults.
3. `needs-plan` added to #81 (no other label or assignee change). The Atlas `atlas:plan-review` state label is not
   used: it does not exist in this repository.

**After HG1 approval** (not now): update the Status line, then create 5 child issues
   (`gh issue create --parent 81`, labels `ready-for-agent`, `p1`, no assignee), titled
   "Instance director core: pools, allocation, seats and session locks (#81 C1)",
   "Instance link and seated admission on the raid server (#81 C2)",
   "Director front door and the client's join path (#81 C3)",
   "Late joiners: picked-over world and stirred-up mobs (#81 C4)",
   "Full instances process test and epic exit (#81 C5)", with blocked-by edges C2←C1, C3←C2, C4←C2 and C3, C5←C3 and
   C4 (`gh api --method POST repos/tkneeland/derelict/issues/<child>/dependencies/blocked_by -F issue_id=<db id>`); and
   for H1's default, a comment on #69 moving the shared-sectors line there.

No other tracker writes: no reassignment, no change to #36 or #69 labels.
