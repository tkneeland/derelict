# Technical plan: #81 Live raid instances (shared raids of about 6 players, late joins)

Status: **UNAPPROVED DRAFT rev 5** (2026-11-19). **Not approved, and rev 5's fixes have not been red-teamed.** Rev 2
answered the red-team review of rev 1 (PR #367, verdict BLOCKED at head 0443c03); rev 3 answered the review of rev 2
(BLOCKED, one blocking finding); rev 4 answered the review of rev 3 (BLOCKED, two blocking findings); rev 5 answers
the review of rev 4 (BLOCKED, one blocking finding) and is published as a draft at Sam's direction without a further
review. The plan gets a fresh red team after tkneeland answers H3, H5 and H7 (HG1b), since H7 may change C1. §12 maps
every finding to its fix. This is still a reversible default: the owner has not said which epic goes first and has not
answered §5. H3, H5 and H7 are the owner's to answer (HG1b) before C4 is dispatched (H7's answer may also change
C1's capacity rule); an answer that drops or weakens a #81 line needs his `[SCOPE CHANGE]` comment on #81. No child issues are filed until approval (§11).

Work package: `tkneeland/derelict#81` (epic; `p1`, `epic`, `needs-plan`; assigned to schans2; un-parked by default on
2026-11-19, see the triage comment on #81). Planning base: `main` @ 7ac62b1. Code read at d6eb0f0 for rev 1 and
re-read at 7ac62b1 for rev 2; between them only blueprints (#378: `profile.gd` gains a `learned` field, which is not a
raid field), the workbench, loot tables, `raid_summary.gd`, `pause_menu.gd`, `input_glyphs.gd` and test tooling
changed. No file under `scripts/net`, `scripts/mob`, `scripts/overworld` or `scripts/meta/boot.gd` changed. Depends on
#36 (every child closed; #36 is `ready-for-human` with the HG2/HG3 playtests open). Related: #69 (space map and
flight), #155/#156 (server profile and login, closed), open PR #295 (plan for #161 pirates; no file overlap).

## 1. Intent and relationship to the contract

The fixed contract is issue #81; it is not restated. Its four scope lines map to this plan as follows:

| #81 scope line | This plan |
|---|---|
| About 6 players each; join one with room and at least 8 min left, otherwise a new one starts | L1-L7, children C1-C3, C5. "A new one starts" holds up to the host's capacity (`--max-instances`, a RAM bound on one host); past it the request is refused `busy` (H7). The fleet (H5) removes the bound. Because this qualifies the line, H5 and H7 are owner answers (HG1b) |
| Late joiners land in a picked-over map with stirred-up mobs | L8, H3, H4, child C4 |
| Sectors become shared once the server lands | Child epic C6 under #81, planned on its own after C5 (H1 default); not designed here |
| Related: #36 multiplayer | Builds on #36's dedicated server; reopens none of N1-N15 |

Owner records this plan builds on (`docs/grill-decisions.md`): **Q16** own servers, US-East only for EA, autoscaling
fleet; **Q20/Q36** at most 8 players per raid, typically ~6, late joiners fill slots; **Q21** no matchmaking (sector
depth is the difficulty band); **Q23** disconnect body stays, no reconnect yet; **Q37** normal raids 20 min, boss 30 min;
**Q38** sectors are one shared world each with interest management. design.md "Raids on planets" holds the #81 wording.

## 2. Epic exit criteria (proposed; HG1a approves them)

- **X1 Allocation by the server.** A player who asks to raid a derelict is placed by the server, never by the client, in
  a running instance of that derelict that has room, has at least 8 minutes left and that the player has not already
  raided; when none has, a new instance starts and the player joins it.
- **X2 Late joiners.** A late joiner enters the live world as the earlier players left it (looted containers, bodies,
  opened or broken doors, mobs where they are and in whatever state they are), with the server's remaining clock, and
  meets stirred-up mobs under the H3 rule.
- **X3 One run per player across the host.** A player id has at most one seat, live run or open server profile across
  every instance the director runs; an instance in director mode admits only a player the director seated there. This
  holds by construction (L4-L7); an ungranted join is detected and logged as an error, which contains but cannot undo a
  double open, so it is never relied on. No
  client message can pick an instance, a port, a seed, or bypass the room, the 8-minute or the already-raided rule.
- **X4 Lifecycle.** The director launches instances and reaps them when they exit. A crashed instance, a lost link or a
  restarted director never lets a player id hold two runs or two open profiles; players in an instance that crashed or
  ended without saving are settled by the existing profile crash guard (`Profile.resolve_abandoned_raid`: a death).
- **X5 Unchanged paths.** `--server`/`--connect` without a director, the debug "Join dev server"/F7 path (HG2 of #36),
  and offline single-player behave exactly as today; the full suite passes; `docs/design.md` records every decision.
- **X6 Shared sectors.** Child epic C6 is closed (H1 default), or the owner has moved that line out of #81 with a
  `[SCOPE CHANGE]`.
- **Out of the epic:** a multi-host or autoscaling fleet and regions (Q16; H5), parties joining together (Q15), the
  2-minute reconnect (Q23), an online hub or stash (#72), matchmaking by skill (Q21 says none), spectating.

## 3. Current state (planning read, `main` @ 7ac62b1)

- **One raid per process.** `NetRaid.start_server` builds one level (seed from `--seed` or `randi()`), mobs, crates,
  doors, events and the `Raid` rules, and the clock starts at server start, not at the first join (design.md "Raid
  clock"). When every run has ended (or the clock ran out with no run) the server prints `NET: raid finished`; a real
  `--server` then disconnects every peer after `RESULT_GRACE_SEC` (1 s) and quits with exit 0 (`net_raid.gd:1320-1335`).
  `Raid.is_finished()` is "at least one run and every run over" (`raid.gd:290-291`), and `Raid.step` returns early once
  it holds, so the clock stops (`raid.gd:320-321`): today a raid whose last current run ends is over at once, even with
  most of its clock left (design.md "Raid end and process exit").
- **Late join already works inside one process.** `_on_peer_packet` admits a hello while `rules.time_left > 0`;
  `raid_info`'s seventh field carries the remaining clock "so a late joiner starts right" (`net_raid.gd:481-482`). A
  late joiner already shares the live world (containers, bodies, doors and mobs are server state). Refusals exist for
  `in_use`, `played` (one run per player per raid, `_had_run`, `net_raid.gd:449-458`) and `raid_over`.
- **A settled peer keeps its profile open.** `_settle` removes a peer and calls `profiles.close` only when it is
  already disconnected (`net_raid.gd:1220-1228`). An extracted peer "stays connected until the process ends"
  (`_leave_world`, `net_raid.gd:1302-1304`), and once `in_raid` is false `NetServer.receive_intent` applies and saves
  its profile intents (`net_server.gd:1040`). A connected peer's profile closes only on its disconnect
  (`_on_peer_disconnected`, `net_raid.gd:642-643`). The client's Continue disconnects cleanly (`leave_to_menu`), and a
  server disconnect while the result screen is up leaves the client on that screen (`_server_disconnected`,
  `net_raid.gd:690-696`). Continue (`leave_to_menu`), `_login_failed` and `_fail_to_title` all set
  `NetLaunch.net_disabled = true` (`net_raid.gd:755, 781, 843`), after which `NetLaunch.current()` parses no flags
  (`net_launch.gd:179-180`), so today no net session survives a return to the title route.
- **Every avatar spawns at `level.player_spawn`** (`NetRaid._spawn_avatar`).
- **Capacity.** `NetRaid.MAX_PEERS := 8` is the ENet connection cap. A disconnected avatar whose run is unfinished keeps
  its `NetServer.Peer` (`remote` false) but frees its ENet slot, so ENet alone does not cap live avatars at 8; and a
  settled peer that is still connected holds an ENet slot with no run.
- **The session lock is per process.** `in_use` checks only this process's `server.peers`; `_had_run` is per process.
  `ProfileStore` reads and writes `user://server_profiles/<id>.json`, shared by every server process on a host, and its
  cache is per process. **Hazard for #81:** two instances on one host could each open the same player id. The second
  `open` sees the first's raid-started mark and runs `resolve_abandoned_raid` (a death: loadout cleared, so it gets the
  loaner kit), while the first still holds the profile in memory and still saves it (at settle, or on a profile intent
  after settle); whichever saves last wins. That is a duplication and loss path (planning.md: single owner per item).
  X3 and L4 close it.
- **Processes.** `OS.create_process` children are tracked: `OS.is_process_running(pid)` and
  `OS.get_process_exit_code(pid)` work for them (`tests/test_net_full_raid_processes.gd:102-107`). The red team's
  probe (Godot 4.6.2, Windows) found `OS.is_process_running` **false** for a live process the caller did not start, so a
  restarted director cannot use it on instances launched by its predecessor. `OS.create_process` has no environment
  parameter; children inherit the parent's environment.
- **Mobs calm down.** `Mob.hear` puts a patrolling mob in ALERT for `HEARD_TIME` (4 s); then it patrols again. Swarm
  packmates alert each other within 160 px. So today a late joiner meets mobs displaced by earlier fights, not mobs that
  stay stirred up (H3). The base `Mob` has `patrol_speed` and `retreat_speed` but no alert speed (ALERT stands still,
  `mob.gd:200`) and a `notice_range` (220). `hear` is called by gunfire for kinds with a `_gunfire_range` (scavenger,
  stalker, vent moth; the base gunner is deaf), and by doors, grenades and the captain. Brute, captain, scavenger,
  spitter, stalker and vent moth run their own movement states on top of the base ones.
- **The overworld is local.** `SpaceMap.dock()` on a derelict calls `Profile.get_current().begin_raid()` and loads
  `main.tscn` (offline raid). Both derelict docks (`derelict_a`, `derelict_b`, `Sector.docks()`) start the same random
  raid. The debug dev path (`NetLaunch.dev_join`, stash button and F7) joins `127.0.0.1:24600` directly.
- **Launch.** `NetLaunch.Mode { OFFLINE, SERVER, CLIENT }`; debug hooks are read only when `OS.is_debug_build()`. No
  `--online`, `--director*` or `--net-dock` flag exists yet.
- **Steam.** `SteamTicket.fetch()` calls GodotSteam `getAuthSessionTicket`; the path is unverified against real Steam
  (`steam_ticket.gd:4-6`); the server side runs with a stubbed validator in tests.
- Reject codes travel as `NetAuth.encode_reject(code)` (at most 31 bytes); `NetAuth.message_for` falls back to "The
  server refused the login." for an unknown code, so new codes need no protocol bump.
- `tests/run_all.sh` runs every `tests/test_*.gd` and `tests/test_*.sh` one at a time; `test_net_full_raid_processes.gd`
  (three Godot children) is already part of every suite run.
- No `GLOSSARY.md` or `docs/adr/`; design.md "Networking" holds the network terms.

## 4. Decisions (proposed; written to design.md "Networking" by the child that builds each)

New terms (added to the Networking "Terms" line by C1): **raid instance** (one dedicated server process running one
raid of one derelict), **director** (the server process that places players in instances and launches and reaps them),
**seat** (the director's short-lived grant of one slot in one instance to one player id), **session lock** (the
director's record that a player id holds a seat, a live run or an open server profile in some instance; at most one per
id), **played set** (the player ids that have had a run in an instance), **orphan end** (an instance that lost its
director link for too long quitting without saving), **starting instance** (launched, not yet `ready`; it takes
reservations), **reservation** (a seat held by the director on a starting instance), **retire** (the director asking an
idle instance to finish normally to free a capacity slot), **idle instance** (linked, no live run, no open profile, no
seat or reservation), **unlinked server** (a `--server` started without `--director-link`, as every server is today;
distinct from `NetRaid.standalone`, which means "a real process, not the in-process test harness").

- **L1 Process model.** One raid per process stays (N8). A new server launch mode in the same binary,
  `--director [--port N] [--bind IP] [--public-host H] [--instance-ports A-B] [--max-instances K]` (headless), runs the
  director. It launches `--server` children on the same host through an `InstanceLauncher` interface;
  `LocalProcessLauncher` uses `OS.create_process` with the real executable and `--headless`, plus `--path <project
  dir>` (`ProjectSettings.globalize_path("res://")`) when the director runs from the editor binary rather than an
  export, `--log-file <director dir>/logs/instance_<n>.log`, then `--server`, a free port from the range, `--bind` equal
  to the director's `--bind`, `--director-link <port> --instance-id <n> --instance-min-left <s>` (the director's
  `MIN_TIME_LEFT`, L12). The director's own data directory is `user://director` (registry, link secret,
  instance logs). Instance ids never repeat on a host: the next id is kept in the registry and continues after a
  director restart, so a new instance never reuses an adopted instance's log file. A cloud fleet launcher replaces the
  local one later (H5). Defaults *(default)*: director port 24590, director bind `127.0.0.1` (the `--director` mode has
  its own defaults; `NetLaunch.parse` records whether `--port` and `--bind` were given, since its shared defaults are
  24600 and `*`), instance ports 24601-24640, `--max-instances` 4 (RAM).
  - *Log lines* (exact strings; tests and HG2 read them). Director: `NET: director listening on <bind>:<port>`,
    `NET: instance <n> launched pid <pid> port <port> pool <pool>`, `NET: instance <n> linked`,
    `NET: instance <n> re-linked`, `NET: instance <n> dropped`, `NET: instance <n> exited code <c>`
    (`OS.get_process_exit_code`), `NET: assigned <player_id> to instance <n>`, `NET: refused <player_id|-> <code>`.
    Instance: `NET: director link up`, `NET: director link lost`, `NET: director link re-linked`, `NET: player
    <player_id> joined` (L4), and the orphan lines (L7).
  - *Startup checks.* The director refuses to start (exit 1, message naming the values) when any pool's raid length
    (`Raid.duration_for`, or `--director-raid-duration`) is below `MIN_TIME_LEFT + SEAT_TTL + STATUS_SLACK +
    READY_TIMEOUT`, because a fresh instance could then never be seated (with the defaults: 480 + 20 + 2 + 20 = 522 s,
    against 1200 s raids). It also takes a host lock: a `TCPServer` bound on `127.0.0.1:HOST_LOCK_PORT` (24589), held
    for its lifetime; a second director on the same host fails to bind and refuses to start, because two directors would
    share `user://server_profiles` outside each other's locks. The OS frees the port when the process ends, so the lock
    is never stale. Tests pass a random port with the debug hook `--director-host-lock-port`.
- **L2 Pools.** Instances are pooled by derelict id (the `Sector` dock id the player docked at). A request names a
  derelict id the director knows; anything else is refused `unknown_derelict`. A new instance gets a fresh layout seed
  (the server's own roll; the director never passes `--seed` outside debug tests).
- **L3 Allocation rule (#81, Q20/Q36).** An instance is eligible for a request when all hold: it is in the request's
  pool; it is either *starting* (launched, `ready` not yet received) or linked (L6) and `ready`; it is accepting (not
  finishing, not retiring, not in an adoption hold); the requesting player id is **not in its played set** (L4);
  `live + seats < ROOM_CAP`, where `live` is its unfinished runs including disconnected avatars and `seats` counts seats
  and reservations; `connected + seats < NetRaid.MAX_PEERS`, where `connected` is its ENet peers (so a lingering settled
  peer can never make a seated joiner's connect fail); and its remaining clock is at least
  `MIN_TIME_LEFT + SEAT_TTL + STATUS_SLACK` (480 + 20 + 2 = 502 s) at the moment of seating, so a joiner who uses the
  whole seat time still enters with at least 8 minutes left even on a status report up to 1 s old. A starting
  instance's `live` and `connected` are 0 and its time left is its full raid length. Among eligible instances the
  director picks the most occupied (`live + seats`; fill first), then the most time left, then the oldest.
  - *Request lifetime.* Every request has a deadline of `REQUEST_DEADLINE` = 60 s from its arrival (login validation,
    retires, a launch and the seat ack all count); at the deadline it is refused `busy`. If the client's connection
    closes while its request waits, the director cancels it: a reservation is dropped, a pending retire for it is kept
    (the slot is still useful), and a seat already sent is unseated under L5's rules. The client's "Finding a raid"
    screen waits up to 75 s, longer than the deadline, so it always receives the director's answer.
  - *Reservations (concurrent requests).* A request placed on a starting instance gets a reservation and waits (the
    client stays on "Finding a raid"). When `ready` arrives, the director sends `seat` for each reservation (each
    `expires_at` computed then) and answers each request as its `seated` ack arrives (L5). So N requests for one pool
    that arrive while its first instance starts cause one launch, up to `ROOM_CAP` of them. If `ready` does not arrive
    within `READY_TIMEOUT` = 20 s of the launch, every waiting request gets `busy`, the director kills that child (an
    own child that never received a seat, so it holds no player and no profile; L7) and frees its slot when it is
    reaped.
  - *Capacity.* None eligible and the host below `--max-instances`: launch a new instance in that pool and place the
    request on it as a reservation. None eligible at `--max-instances`: if some instance is idle (linked, no live run,
    no open profile, no seat or reservation), the director retires the idle instance with the least time left (L12
    `retire`), keeps the request waiting, and launches once the retired instance has finished (its link closes after
    `finished`, or its process exits); a retire that does not finish within 10 s, or a `retire_refused`, moves to the
    next idle instance or ends in `busy`. Only when no instance is idle is the request refused `busy`. So `busy` means
    every slot holds a player, an open profile or a seat.
  - `ROOM_CAP` = 8 *(default, H2)*. So a normal instance takes new players during its first ~11.6 minutes and a boss
    instance during its first ~21.6.
- **L4 Session lock and played sets (X3).** The director keeps `player_id -> (instance, seat | run | open)`. The lock
  is taken at seating and held until the instance reports `released {player_id}`, which it sends only after it has
  removed that peer and called `profiles.close(player_id)`, so the instance can no longer save that profile. `settled`
  alone never releases a lock. The lock also ends when the director forgets the whole instance (L7). A request for a
  locked player id is refused `in_raid`. In director mode the instance drops a settled peer that is still connected
  `RESULT_GRACE_SEC` after its RESULT went out (the client stays on its result screen: `_server_disconnected`), so
  `released` follows `settled` within about 1.3 s and a settled peer holds no ENet slot and applies no profile intent
  afterwards; an unlinked `--server` keeps today's behaviour. The director adds each `joined` player id to that
  instance's played set and never seats that id there again; the instance's own `played` refusal stays as defence in
  depth. An instance started by the director admits a hello only when, after its existing login check derives the
  player id and **before** `profiles.open` (so a refused hello never resolves or saves a profile), it holds an
  unexpired seat for that id (else `no_seat`); it consumes the seat, logs `NET: player <player_id> joined` (a dev id
  or a Steam id; both are server-side identifiers on the operator's own host, already used as profile file names), and
  reports `joined`. A `joined` the director did not grant (no seat of its own for that id in that instance) is an
  invariant breach that the design rules out (seat check before open, L5 expiry, L7 refused re-links); if one arrives
  anyway it is logged as `NET: ERROR ungranted join`, the director locks the id to that instance when the id is free,
  and otherwise sends `kick {player_id}`, on which the instance disconnects that peer (Q23: its avatar stays until its
  result) and both locks hold until each instance reports `released`. This only detects and contains the breach: by
  then the second instance has already opened and saved the profile, so it is not a repair and no AC relies on it
  for X3. The
  existing `in_use`, `played` and `raid_over` checks stay, and an instance also refuses `full` when its live runs are
  already `ROOM_CAP`. An unlinked `--server` admits exactly as today.
- **L5 Seats.** The director sends `seat {player_id, expires_at}`; the instance stores it and acks `seated {player_id}`; only
  then does the director reply `assigned` to the client, so the client's hello can never arrive before the seat. No ack
  within 2 s: the director refuses the request `busy` and sends `unseat`, but keeps the slot and the lock (state
  *unseating*) until the instance acks `unseated {player_id}`, or reports `joined` (the lock becomes a run), or one
  second after the seat's expiry, or the link-loss rules (L7) release it. A seat lives `SEAT_TTL` = 20 s: the `seat`
  message carries its absolute expiry (`expires_at`, `Time.get_unix_time_from_system()`; director and instance share one
  host clock), and the instance refuses a hello at or after it, so a slow instance can never honour a seat the director
  has already released. The director holds every seat's lock and slot until `expires_at + LINK_TIMEOUT + 1 s` (4 s
  after expiry), not just until `expires_at`, and a `joined` that arrives in that time counts as granted. A hello
  consumed just before expiry therefore reports `joined` while the lock still holds; an instance that stalls between
  the seat check and `joined` stops sending `status`, so the director declares a link loss (3 s) before the seat lock
  would lapse, and the link-loss rules (L7) keep all of that instance's locks, seats included. An unused seat then
  frees the slot and the lock. An instance refuses a
  `seat` (`seat_refused {player_id}`) when it is finishing, retiring or has sent `finished`, or when its clock is below
  `--instance-min-left` plus the seat's remaining time; the director then frees the lock and places the request again
  (another instance or a launch).
- **L6 Instance link.** The director listens on `127.0.0.1` only (link port = director port + 1). The link secret is 32
  random bytes (`Crypto.generate_random_bytes`), hex-encoded, created once in `<director dir>/link_secret` and read from
  there on every later start, so it survives a director restart. At start the director calls
  `OS.set_environment("DERELICT_LINK_SECRET", ...)` before its first `OS.create_process` (which has no environment
  parameter; children inherit it). The secret is never on a command line, in a log line, in a registry entry or in any
  client-facing message. Messages are length-prefixed JSON over TCP (`StreamPeerTCP`/`TCPServer`), each at most 4 KB
  except the `hello`, which may be up to 64 KB (its `played[]` grows over a raid; 64 KB holds well over a thousand
  32-character ids), versioned by `DirectorLink.VERSION`. Instance to director: `hello {id, secret, version, port, pool, played[], live[],
  open[], seats[{player_id, expires_at}]}` (the first message, within 5 s, or the link is closed; `open` is every id whose
  profile it holds open without a live run), `ready`, `status {time_left, live, connected, accepting}` once a second and
  on every change, `seated {player_id}`, `seat_refused {player_id}`, `unseated {player_id}`, `joined {player_id}`,
  `settled {player_id}`, `released {player_id}`, `retire_refused`, `finished`. Director to instance: `welcome` (the
  answer to an accepted `hello`), `ping {sent_at}` once a second (`sent_at` = the director's
  `Time.get_unix_time_from_system()`; director and instance share one host clock, as for `expires_at`),
  `seat {player_id, expires_at}`, `unseat {player_id}`, `kick {player_id}`, `retire`.
  - *Link loss, defined.* The instance declares the link lost on a TCP close or when its *orphan age* reaches
    `LINK_TIMEOUT` = 3 s; the director declares it lost on a TCP close or when no `status` has arrived for 3 s
    (`Time.get_ticks_msec`). The side that declares a loss closes its socket.
  - *Orphan age* = now (`Time.get_unix_time_from_system()`) minus the newest `sent_at` among the pings the instance has
    read; before its first ping it counts from the instance's process start. It is measured from when the director
    *sent* the newest ping, not from when the instance read it, so pings left in the socket buffer by a director that
    has since given up carry their old send times and cannot make a resumed instance look freshly linked.
  - *Save gate state* (L7): open while linked; **shut from the moment the instance declares a loss** and kept shut,
    whatever is read afterwards, until the director accepts a re-link (`welcome`); latched shut for good once the
    orphan age reaches `ORPHAN_SEC` or a re-link is refused.
  - An instance whose link is lost refuses every new hello (`no_seat`), keeps running its raid, and retries the link
    every 2 s; on reconnect it sends a fresh `hello`, and the director rebuilds that instance's locks (live, open and
    seat ids) and played set from it and answers `welcome`, unless it has dropped that instance (L7), in which case the
    hello is refused and closed. An id that the hello names but that the director has locked to another instance is handled as an
    ungranted join (L4).
- **L7 Link loss, director restart and crashes (X4).** No decision relies on `OS.is_process_running` for a process the
  director did not start, and the director never kills by a pid read from disk. The only kill is of an own child that
  never became `ready` (L3), which never received a seat.
  - *Own children.* An instance launched by this director run is reaped when `OS.is_process_running(pid)` turns false:
    its seats and locks are released and its exit code logged. A player whose run was unsettled is settled by the
    profile crash guard on the next login (a death), exactly as after a single-server crash today.
  - *Orphan end.* An instance whose orphan age (L6) reaches `ORPHAN_SEC` = 60 s prints
    `NET: director link lost for 60 s; ending without saving`, prints `NET: exiting with code 3` and quits with exit
    code 3. Its unsettled runs keep their raid-started mark on disk, so the crash guard settles each as a death on the
    next login.
  - *Save gate (hard guard).* In director mode every server `Profile` the instance opens carries a `save_gate`
    (a `Callable`, not serialized; `Profile.save()` returns false without writing when the gate says no, next to its
    existing `read_only` check). The gate follows L6's state: shut from a declared loss until `welcome`, and latched
    shut for good at the orphan decision or a refused re-link; it also checks the orphan age itself on every call, so
    a stalled instance that resumes is refused by its very first save attempt even before its link code has run. A
    save refused while the gate is shut but not latched is **deferred, not dropped**: the profile is marked dirty, its
    peer's `profiles.close` and `released` are held back (the profile stays in the hello's `open[]`, so the director
    keeps its lock), and every dirty profile is saved right after `welcome`. At the latch the instance also sets
    `read_only` on every cached profile and makes its `ProfileStore` refuse further `open` calls; dirty profiles are
    then never saved, and the crash guard settles those runs as deaths on the next login. So no save can happen after
    the director could have released a lock, whatever runs first in the frame (packets, the raid tick, a settle,
    `pay_smuggler`, a profile intent). Unlinked servers have no gate.
  - *Director side of a lost link.* A link that closes after the instance sent `finished` counts as the instance's exit
    (its locks are released at once; an own child is still reaped by pid). Any other loss: the director keeps that
    instance's locks until it re-links, until the process exits (own children), or until `ORPHAN_SEC + END_MARGIN`
    (`END_MARGIN` = 10 s) after the time it last heard from the instance, by which time the instance's save gate has
    been closed for at least `END_MARGIN` minus the 1 s heartbeat skew. When the director releases an instance's locks
    this way it **drops** that instance: its registry entry is removed, its slot and port are freed (for an own child,
    only once the process is reaped, since a stalled child may still hold its port), and any later re-link hello from
    it is refused and closed, so its own orphan end follows (and its save gate is already latched).
  - *Registry.* The director writes `<director dir>/instances.json` (the next instance id; per instance: id, port,
    pool, launch time, and the pid for the log only). It writes the entry **before** `OS.create_process` (so a director
    crash between the two cannot leave an unregistered child), updates it with the pid after, and rewrites the file on
    every re-link, reap, drop and adoption-window close.
  - *Director restart.* A director that starts with a non-empty registry holds an adoption window of
    `ADOPT_SEC = ORPHAN_SEC + END_MARGIN` from its start and refuses every request `busy` until each registered instance
    has re-linked or the window has closed. A re-link `hello` with the right secret from a registered id with a matching
    port and pool restores that instance: its live ids re-lock, its played ids refill its played set. When the window
    closes, every registered instance that did not re-link is dropped and its port freed (it has ended itself by then).
    A link hello from an id that is not registered, or was dropped, is refused and closed; that instance then reaches
    its orphan end.
  - *Dead-empty and idle instances.* Handled through the instance itself (L12): with no live run, no open profile and
    no seat, once its clock is below `MIN_TIME_LEFT` it finishes and exits 0; an idle instance the director needs the
    slot of is asked to `retire`. The director never kills a `ready` instance to end it.
- **L8 Late joiners (#81 line 2).** A late joiner joins the live world as is: nothing is reset or refilled for them.
  They spawn at `level.player_spawn` like everyone *(default, H4)*. Stirred-up mobs follow H3 *(default: option b, a
  server-raid stirred rule)*.
- **L9 Client join path.** A new real launch flag `--online <host> [--port N]` (release builds too, like `--connect`)
  marks an online session (`NetLaunch.online`); it is distinct from the server mode `--director`. In an online session,
  docking at a derelict on the space map does not start an offline raid and does not call the local
  `Profile.begin_raid()`: it opens a "Finding a raid" screen that connects to the director, sends a join request
  (`DirectorProtocol` hello: protocol version, a login credential, the derelict id), and on `assigned [host, port]`
  hands the client config to `NetRaid` through `NetLaunch.pending` (the #269 hand-off) and connects as today. A refusal
  shows `NetAuth.message_for(code)` on the existing `LoginFailed` screen; a failed connect to the instance shows "Could
  not connect to the server." as today (`_connection_failed`). The result screen's Continue returns to the title route,
  as today (no online overworld yet). The online session outlives that return: `NetLaunch.online` (host and port) is a
  static set once from `--online` at boot and is not cleared by `net_disabled` (which keeps meaning "do not auto-start a
  raid from the launch flags"), so after Continue, a refusal or a failed connect, the next dock asks the director again
  and never starts an offline raid or calls the local `begin_raid()`. With `--online`, a port not given explicitly is
  the director port 24590 (`NetLaunch.parse` records whether `--port` was given, since its shared default is 24600);
  `--online` together with `--connect`, `--server` or `--director` is a parse error, handled by Boot's existing rule
  (`Boot.net_decision`, `boot.gd:27-30`, #197): with `--server` or `--director` present the mode is a server mode, so
  the process exits non-zero (a misconfigured server is loud); with `--connect` it starts single-player instead. `--net-dock` (L11) is handled by Boot before it touches the local profile (no
  `Profile.get_current()`, no `resolve_abandoned_raid()`), so headless test clients sharing
  `user://profile_headless.json` never write it. An online dock also skips `SpaceMap.persist()` (`space_map.gd:432-433`,
  which saves the local profile before the derelict branch), so it writes nothing locally. The director's reply carries only host and port: never another player, an instance id, a seed or a
  count. The debug "Join dev server"/F7 path is unchanged. Without `--online`, docking stays offline.
- **L10 Director login and reply host.** The director validates the credential with the same `NetAuth` rules and
  validator as the raid server (Steam ticket, or a dev login only in debug builds with `--allow-dev-login`), derives the
  player id the same way, and takes one request per connection (then disconnects; a connection silent for 5 s or
  sending a malformed or oversized request is refused `bad_hello`). The instance validates its own hello's credential
  again (L4), so a forged director reply cannot get anyone in. The client fetches a fresh Steam ticket
  (`SteamTicket.fetch()`) for each of the two connections rather than reusing one. The reply's host is `--public-host`
  when given, else the director's `--bind`; a director started with a wildcard bind (`0.0.0.0`, `::` or `*`) and no
  `--public-host` refuses to start with a message naming `--public-host`. The director's `--bind` (default
  `127.0.0.1`) is what every instance binds.
- **L11 Debug hooks** (read only when `OS.is_debug_build()`): director `--director-min-left <s>` (overrides
  `MIN_TIME_LEFT`), `--director-raid-duration <s>` (passed to every instance as `--net-raid-duration`),
  `--director-seat-ttl <s>`, `--director-orphan-sec <s>` (passed to every instance; overrides `ORPHAN_SEC`, and with
  it `ADOPT_SEC`), `--director-dir <path>` (the director's data directory, for tests) and `--director-host-lock-port <p>` (L1); the existing
  `--allow-dev-login` is passed through to instances. Client `--net-dock <derelict id>` asks the director for that
  derelict at boot instead of flying (needs `--online`). No hook seats, moves or settles a player.
- **L12 Open instances (late joiners need a live raid).** Today a raid ends when its last current run ends (§3). In
  director mode (`--director-link`) an instance stays open instead: `Raid` gets a `keep_open` switch (off by default, so
  offline raids and unlinked servers are unchanged) under which `is_finished()` no longer stops the clock; `NetRaid` decides
  the end. A director-mode instance finishes (`NET: raid finished`, `finished` on the link, exit 0) only when it has no
  live run, no open profile and no unexpired seat, and either its clock is below `--instance-min-left` (the director's
  `MIN_TIME_LEFT`, so it could never be seated again) or the clock ran out. It never finishes while it holds an
  unexpired seat, so a seated joiner always finds the raid running: seating needs at least 480 s left and a seat lives
  20 s. An empty instance with 480 s or more left therefore lives on, with its world as the last player left it, and
  takes the next joiner of its pool (design.md "Raid end and process exit" records this for director mode).
  On `retire`, an instance that is idle at that moment (no live run, no open profile, no seat) finishes through this
  same path (`finished`, `NET: raid finished`, exit 0) and refuses every later `seat`; one that is not idle (a seat or
  a join raced the retire) answers `retire_refused` and carries on. Retiring closes no profile early and kills
  nothing. An unlinked `--server` keeps today's rule. `--instance-min-left` is a real flag read only with
  `--director-link`.
- **Deployment rule** (design.md "Networking"): never run an unlinked `--server` (the dev server or the F7 target) on a
  host that runs a director, because both use `user://server_profiles` and the unlinked server is outside the
  director's lock. Two directors on one host are prevented by the host lock (L1).
- Records with no new decision, written by the child that builds them: Q20/Q36 (cap 8, late joiners fill slots), Q21
  (no matchmaking), Q16 (own servers; one host now).

## 5. Owner questions (the plan builds the default unless told otherwise)

Asked on #81 at publication (§11). Every default is reversible in a later PR. **Owner-only answers (HG1b):** H3 (a
gameplay rule with numbers), H5 and H7 (together they bound #81 line 1 by one host's capacity), and the alternatives of
H1 and H3 (they drop or weaken a #81 line, so they come as a `[SCOPE CHANGE]` comment on #81). The assignee may accept
the defaults of H1, H2, H4, H6, H8 and H9 (HG1a).

- **H1 Shared sectors.** #81 lists "Sectors become shared once the server lands". A shared sector (Q38: one world per
  sector, no player cap, interest management for ships, Q40 space disconnects) is a separate server and state model
  from raid instances, and Q35's build order puts online raids first, then travel, pirates and boarding.
  *Default:* keep the line in #81 as child epic C6 "Shared sectors", filed after HG1a with `needs-plan` and blocked by
  C5, and planned by its own `/atlas-plan` (it is not designed here). #81 closes only after C6 (X6). Alternative (owner
  `[SCOPE CHANGE]` only): move the line to #69.
- **H2 Room.** *Default:* `ROOM_CAP` 8 (Q20/Q36), fill the most occupied instance first, so a typical raid has ~6 once
  extracts and deaths thin it. Alternative: fill to 6 and keep slots 7-8 for parties later (Q15).
- **H3 Stirred-up mobs (owner answer needed before C4 is dispatched; C4 builds it).** *Proposed (b):* a "stirred"
  rule in server raids only. **Trigger:** a heard gunshot (kinds that hear gunfire), door, grenade or captain sound,
  any damage taken, or entering FIGHT. **Not** footsteps: `Mob._listen_footsteps` also calls `hear` for any running
  player within 140 px (`mob.gd:128-136`), and counting it would stir nearly every mob a player runs past (the owner
  may choose to count it). Melee noise (`player.gd:1427-1429`, also a `hear` call) is not a trigger by default either;
  the owner may add it. C4 adds `Mob.stir()` and calls it **at the loud-sound call sites, never inside any `hear`
  implementation** (a `stir()` in `VentMoth.hear` would fire on footsteps, because `vent_moth.gd:192` reaches it through
  `_listen_footsteps`): gunfire in `Mob._on_candidate_shot` (`mob.gd:366-368`), doors (`door.gd:106`, `:121`), grenades
  (`weapons/grenade.gd:100`) and the captain (`captain.gd:352`). For damage it calls `stir()` in `Mob.take_damage` and
  in every override that does not call `super`, which includes `Stalker.take_damage` (`stalker.gd:175`); for FIGHT, in
  `Mob._enter_fight` and in every override that does not call `super`. C4 lists each override it touched in its PR. **Effect, for the rest of the raid:** `notice_range` x1.25 for every
  kind; and for mobs that use the base PATROL movement (gunner, crawler/swarm), `patrol_speed` x1.5. Kinds with their
  own movement states (brute, captain, scavenger, spitter, stalker, vent moth) keep their movement and get only the
  range. `NetRaid` turns the rule on for its mobs; offline raids never do, so single-player is unchanged (X5). design.md
  "AI mobs" records it, and C4 adds it with tests. The owner may change the trigger, the kinds or the two multipliers.
  Option (a) (a `[SCOPE CHANGE]`, since it weakens the line): emergent only, no new mob rule (mobs still calm down after
  4 s). Option (c): the owner's own rule.
- **H4 Late-joiner spawn.** *Default:* the level's one spawn, as now. Alternative: a late joiner spawns at the spawn
  point farthest from every living avatar among the level's start rooms (needs a second spawn per layout; C4 would add
  it). Note for the choice: PvP is on in raids (N15), so with one spawn earlier players can camp late joiners at
  `level.player_spawn`.
- **H5 Fleet (owner answer).** *Default:* one director on one host launching local processes; a multi-host, autoscaling US-East fleet
  (Q16) is a later epic. Alternative: plan the fleet now.
- **H6 Pools.** *Default:* one pool per derelict dock id (`derelict_a`, `derelict_b`). Alternative: one pool for all.
- **H7 Full host (owner answer).** *Default:* at `--max-instances` (4), with no eligible instance and no idle instance
  to retire (L3), the request is refused `busy` ("All raid servers are busy. Try again shortly."); the player docks
  again to retry (L9). `busy` therefore means four raids each holding a player, an open profile or a seat. This bounds
  #81's "otherwise a new one starts" by one host's RAM until the fleet (H5). Alternatives: a queue with an ETA; or a
  higher cap.
- **H8 Director architecture.** The owner has not chosen how players are placed. *Default (L1, L6, L9):* a `--director`
  mode in the same game binary that launches `--server` children on one host, talks to them over a localhost TCP link
  with a shared secret, and is reached by clients through an `--online <host>` launch flag. Alternative: no director;
  raid servers pre-started on fixed ports and the client tries them in order (simpler, but the client then picks the
  instance, which breaks X3 and server authority). Another alternative: wait for the fleet epic (H5) and build placement
  there.
- **H9 Epic order.** The owner has not said whether #81 goes before the other open epics. *Default:* plan #81 now
  (un-parked by the triagemaster) and file children only after HG1a; nothing here blocks another epic from going first.

## 5b. Child work packages, order and dependencies

Every child is `p1`, `Part of #81`, updates `docs/design.md` in the same PR, and runs the DoD in §8. C2, C3 and C4 all
edit `scripts/net/net_raid.gd`, so they run strictly one at a time (as #36's network slices did). C1 adds new files only.

| Child | Files it edits or adds | Shares a file with |
|---|---|---|
| C1 | new `scripts/net/director/{instance_director,instance_launcher,local_process_launcher,director_registry}.gd`, new `tests/test_director.gd`, `docs/design.md` | none |
| C2 | new `scripts/net/director/director_link.gd`, `scripts/net/net_raid.gd` (admission, link, reports, settled-peer drop, kick, open-instance end rule, orphan end), `scripts/raid/raid.gd` (`keep_open` switch only, L12), `scripts/meta/profile.gd` (`save_gate` only; no save-format change), `scripts/net/profile_store.gd` (refuse `open` after the orphan end), `scripts/net/net_launch.gd` (`--director-link`, `--instance-id`, `--instance-min-left`, `--director-orphan-sec`), `scripts/net/net_auth.gd` (codes), `scripts/net/director/local_process_launcher.gd` (link flags, log file, secret), new `tests/test_director_link.gd`, `docs/design.md` | C1 (launcher), C3 (`net_raid.gd`, `net_launch.gd`, `net_auth.gd`), C4 (`net_raid.gd`) |
| C3 | new `scripts/net/director/{director_server,director_protocol,director_client}.gd`, new `scenes/finding_raid.tscn` + `scripts/net/finding_raid.gd`, `scripts/net/net_launch.gd` (`--director` server mode, `--online` client mode, L11 hooks incl. `--net-dock`), `scripts/meta/boot.gd` (director mode route), `scripts/overworld/space_map.gd` (online dock), `scripts/net/net_auth.gd` (messages), `scripts/net/net_raid.gd` (pending hand-off; the online session kept through `net_disabled`), `scripts/overworld/space_map.gd` (online dock skips `persist()` and `begin_raid()`), new `tests/test_director_join.gd`, `docs/design.md` | C2, C4 |
| C4 | `scripts/mob/mob.gd` (stirred rule, off by default; `stir()` in `_on_candidate_shot`, `take_damage`, `_enter_fight`), the other `scripts/mob/*.gd` (`stir()` only, in `take_damage`/`_enter_fight` overrides that skip `super`, e.g. `stalker.gd`; and at `captain.gd:352`), `scripts/door.gd` and `scripts/weapons/grenade.gd` (`stir()` beside their `hear` calls), `scripts/raid/raid_run.gd` (late joiner's elapsed time), `scripts/net/net_raid.gd` or `scripts/net/net_mobs.gd` (turn it on for server mobs; spawn rule only if H4 changes), new `tests/test_net_late_join.gd`, `tests/test_mob_stirred.gd`, `docs/design.md` | C2, C3 |
| C5 | new `tests/test_net_instances_processes.gd`, new `tests/test_net_director_restart_processes.gd`, `test-results/`, `docs/design.md` (epic exit for C1-C5) | none (runs last) |
| C6 | child epic "Shared sectors" (H1 default): no plan here; its own `/atlas-plan` after C5 | not known yet |

Order: `C1 → C2 → C3 → C4 → C5`, never two at once; C6 follows C5 as its own epic.

### C1 Instance director core (offline logic)
- **Scope:** L1-L5 and L7 as pure logic with injected time and launcher: the instance table, pools, played sets, the
  allocation rule, seats with TTL and the `seated` ack, session locks from seat to `released`, launching and reaping
  through `InstanceLauncher`, starting instances and reservations, the ready timeout, retiring idle instances,
  link-loss lock holding and dropping, the registry (write before launch, persistent ids), the adoption window, and
  ungranted joins (`kick`). `LocalProcessLauncher` (real `OS.create_process`, port allocation from the range, `OS.is_process_running`
  and `OS.get_process_exit_code` on its own children only, `OS.kill` only on its own children). No network I/O yet:
  link and front door messages arrive as method calls.
- **AC (`tests/test_director.gd`, fake launcher and clock unless stated):**
  - C1.1 Allocation: a request with no instance launches one and seats the player after `ready` and `seated`; a second
    request for the same pool joins it; an instance at `live + seats` = 8 is skipped; an instance at
    `connected + seats` = 8 is skipped (W1: 7 live plus 1 settled still connected); an instance under 480 s left is
    skipped and a new one launched; fill-first, then most-time-left, then oldest holds over three instances; pools
    never mix; `unknown_derelict`; an instance with 501 s left is skipped and one with 502 s is seated; a
    `seat_refused` frees the lock and places the request elsewhere.
  - C1.1b Concurrent requests (B1 of rev 3): five requests for one empty pool, all arriving before `ready`, cause
    exactly one launch; each holds a reservation; on `ready` each gets `seat`, and on each `seated` its `assigned`;
    a ninth concurrent request (after eight reservations) causes a second launch. With no `ready` within 20 s every
    waiting request gets `busy`, the fake launcher records one kill of that own child, and its slot frees on reap.
  - C1.1c Capacity and retire (B2 of rev 3): at `max_instances` with every instance holding a live run, `busy`; at
    `max_instances` with one idle instance, a request that no instance can take sends `retire` to the idle instance
    with the least time left, waits, and launches after its `finished` and link close; a `retire_refused` moves to
    the next idle instance or gives `busy`.
  - C1.1d Startup and request lifetime (B1 of rev 4): a director whose raid length is below
    `MIN_TIME_LEFT + SEAT_TTL + STATUS_SLACK + READY_TIMEOUT` refuses to start; a second director object cannot take
    the host lock while the first holds it; a request still unanswered at `REQUEST_DEADLINE` gets `busy`; a request
    whose client disconnects while it holds a reservation releases it, and one whose seat was already sent is unseated
    (its lock held under L5's rules).
  - C1.2 Repeat raider (B2): a player id that `joined` instance 1 and was `released` there asks again for the same
    pool: it is seated in another instance (a new launch when needed), never instance 1, even when instance 1 is the
    most occupied. At `max_instances` where every instance is idle and in that id's played set (a solo raider who died
    quickly four times), the request retires one and gets a new instance, never `busy` and never a seat in a played
    instance.
  - C1.3 Locks (B1): a locked id gets `in_raid` while it holds a seat, a live run, and after `settled` until
    `released`; `released` frees it; an expired seat frees its slot and lock; a missing `seated` ack within 2 s gives
    the client `busy` but keeps the slot and lock (unseating) until `unseated`, `joined` (the lock becomes a run) or one
    second after `expires_at`; an unused seat's lock is held until `expires_at` + 4 s and a `joined` arriving 3 s after
    `expires_at` still counts as granted (W2 of rev 4); a reaped own child frees every seat and lock it held; a link close after `finished`
    frees the instance's locks at once.
  - C1.3b Ungranted join: a `joined` for an id with no seat of this director in that instance locks the id there when
    it is free, and sends `kick` when the id is locked to another instance; both locks then hold until each
    `released`.
  - C1.4 Link loss and restart (B3): after a link loss the instance's locks hold until it re-links (restored from its
    hello's live, open and seat ids) or `ORPHAN_SEC + END_MARGIN` passes after the last `status`; a loss is declared on
    a close or 3 s without `status`; once released, the instance is dropped (slot and port freed, registry entry
    removed; an own child's port only after it is reaped) and its later re-link hello is refused; a director built on a registry naming two
    instances refuses every request `busy` until both re-linked or `ADOPT_SEC` passed; a re-link restores live, open and
    seat ids as locks (a restored seat keeps its `expires_at`) and played ids as the played set, so a player holding a
    seat or an open profile from before the restart gets `in_raid`; an instance not re-linked by then is dropped and its port freed; a link hello from an
    unregistered or dropped id is refused; the fake launcher records that no `kill` and no `is_process_running` was
    ever called for a registry entry; the registry entry exists before the fake launcher's `launch` is called; instance
    ids continue after a restart.
  - C1.5 Open instances: an instance whose last run was `released` but which reports 480 s or more left and
    `accepting` stays eligible and takes the next request of its pool; one that reported `finished` is never seated
    again.
  - C1.6 (real processes) `LocalProcessLauncher` starts a real child (a headless Godot with `--quit-after 600`),
    reports it running, then exited with its exit code, and kills a second child it started.
- **Exclusions:** no change to `net_raid.gd`, `net_server.gd`, `net_client.gd`; no protocol change.

### C2 Instance link and director-mode admission (needs C1)
- **Scope:** L4, L5 (instance side), L6, and L7's instance side. `DirectorLink` on both ends (director: `TCPServer` on
  127.0.0.1; instance: `StreamPeerTCP` client with retry), the link secret file and `OS.set_environment`, the message
  set and size limit. In `NetRaid` with a link: the seat store and `seated` ack, the seat check after login
  (`no_seat`), the `full` check, `joined`/`settled`/`released`/`finished` reports, `status` once a second and on
  change, the settled-peer drop after `RESULT_GRACE_SEC`, `unseated`, `kick`, the open-instance end rule with
  `Raid.keep_open` (L12), `retire`/`retire_refused`, `seat_refused`, `ping` and link-loss detection, the orphan end
  with the save gate (`Profile.save_gate`, deferred dirty saves, `ProfileStore` refusal), `welcome`, `ping {sent_at}`
  and orphan age, and the L1 instance log lines. Without a link, admission, settled peers, saves and the raid end are
  unchanged. `LocalProcessLauncher` passes the link flags and `--log-file`. New reject codes `no_seat`,
  `full` in `NetAuth.MESSAGES`.
- **AC (`tests/test_director_link.gd`, in process with the net harness and a real `InstanceDirector` over real TCP):**
  - C2.1 A seated player's hello is admitted; the director receives `seated`, `joined`, then `settled` after the run
    extracts, then `released` within `RESULT_GRACE_SEC` + 1 s once the instance drops the still-connected peer; between
    `settled` and `released` a director request for that id gets `in_raid`; after `released` the instance's
    `ProfileStore` no longer holds the id and a profile intent from that client changes nothing on disk. After a
    mid-raid disconnect the run ends KIA at the clock (Q23), then `settled` and `released`.
  - C2.2 A hello with no seat, with another player's seat, or after the seat expired is refused `no_seat` and spawns
    nothing.
  - C2.3 Live runs at 8 refuse `full` even with a seat.
  - C2.4 A link hello with a wrong secret or version, an oversized or malformed message, and a client-side forged link
    message are refused and change nothing.
  - C2.5 Link down: the instance refuses new hellos and keeps its raid running; on reconnect its hello carries its
    played, live, open and seat ids and the director's locks and played set match the instance's.
  - C2.5b Open instance: A is the only run; B is seated; A extracts and is released while B's seat is unexpired: the
    instance does not finish, its clock keeps running, and B's hello is admitted with the remaining clock. With no run,
    no open profile and no seat, the instance stays open while its clock is at least `--instance-min-left`, takes a
    newly seated C, and finishes (`finished`, `NET: raid finished`) once it is empty again below
    `--instance-min-left`. An unlinked `--server` still finishes when its last run ends (`test_net_raid_rules.gd`
    unchanged).
  - C2.5c Seats on the instance: a hello at or after `expires_at` is refused `no_seat`; `unseat` removes the seat and
    acks `unseated`; a hello after `unseat` is refused `no_seat`; a refused hello never calls `profiles.open` (the
    player's profile file is unchanged); a `seat` arriving after `finished` or during a retire, or one that would expire
    below `--instance-min-left`, gets `seat_refused`.
  - C2.5d Retire: an idle instance answers `retire` with `finished`, `NET: raid finished` and (as a real process,
    `NetRaid.standalone`) exit 0; an
    instance holding a seat or a live run answers `retire_refused` and keeps running.
  - C2.5e Heartbeat: with the director's pings stopped but its socket left open (a stalled director), the instance
    declares the link lost after 3 s, closes its socket and starts retrying; with the instance's status stopped, the
    director declares the loss after 3 s and closes its socket.
  - C2.5f Deferred save (W1 of rev 4): during a declared loss a run extracts; its save is refused, the profile stays
    open and no `released` is sent; after the re-link's `welcome` the profile is saved, then closed and `released`.
  - C2.6 Director restart (B3, real TCP): the director object is freed, a new one starts on the same `--director-dir`
    (same registry and secret file) and port; the instance re-links within 2 s; the director's locks and played set
    match the instance's; a request for a live player id gets `in_raid`.
  - C2.6b Dropped instance: with short orphan and margin times, a director that released an instance's locks refuses
    its later re-link hello, and that instance reaches its orphan end.
  - C2.7 Orphan end and save gate (W1/W3 of rev 3): with the orphan time set to 3 s and no director, the instance
    prints the orphan line and stops (in the harness: emits its end signal; as a real process: exit code 3); the player's
    profile file is unchanged from before the link loss and still carries the raid-started mark. After the orphan
    decision the test drives each save path: it resolves a run (extract), calls `pay_smuggler`, and sends a profile
    intent; every `Profile.save()` returns false and the file's bytes and modification time are unchanged; a new
    `ProfileStore.open` returns null. Simulated stall: the instance's last-director-message time is set 70 s in the
    past and a settle is triggered in the same frame before the orphan check runs: the save is refused by the gate.
    Buffered pings (W1 of rev 4): the director's pings are written to the socket, then the director stops; the
    instance stalls (its loop is held) past `ORPHAN_SEC`, then reads the buffered pings: its orphan age stays at least
    `ORPHAN_SEC` (their `sent_at` is old), the gate stays latched, and a settle in that frame does not save.
  - C2.8 The secret never appears in any log line, registry file, command line passed to `OS.create_process`, or outbox
    payload.
  - C2.9 `tests/test_net.gd`, `test_net_raid_rules.gd`, `test_net_auth.gd`, `test_net_profile.gd` pass unchanged
    (unlinked admission and settled peers).
- **Exclusions:** no client-facing director port; no client change beyond reject messages.

### C3 Director front door and the client join path (needs C2)
- **Scope:** L9, L10, L11. `--director` server mode (`DirectorServer`: ENet listener, one request per connection,
  login validation, allocation through `InstanceDirector`, the `assigned`/refusal reply, the reply-host rule) and the
  `--online <host>` client mode (online session; `DirectorClient`; "Finding a raid" screen; `--net-dock`; the
  `NetLaunch.pending` hand-off to `NetRaid`); the space map's online dock (no offline `begin_raid()`); `Boot` routes for
  both modes.
- **AC (`tests/test_director_join.gd`, in process: a director whose `LocalProcessLauncher` is replaced by an in-process
  launcher that starts harness server branches with real links):**
  - C3.1 Two clients ask for `derelict_a`: both are assigned the same instance and join it; a client asking for
    `derelict_b` gets a different instance.
  - C3.2 Forged requests are refused and launch nothing: an unknown derelict, a request naming a host, port, seed or
    instance, a second request on one connection, an oversized or malformed request, a dev login without
    `--allow-dev-login`, a release-build dev login.
  - C3.3 The reply carries only host and port (shape-checked by the client; a malformed reply fails to the title route
    with a message).
  - C3.4 A player already in a run asking again gets `in_raid`.
  - C3.5 Repeat raider end to end (B2): A extracts from instance 1 and presses Continue; A asks again for `derelict_a`
    and is assigned a different instance while instance 1 still has room and time.
  - C3.5b Online session survives: after Continue, after a `busy` refusal and after a failed connect to an assigned
    instance, the next dock on the space map asks the director again (a second request reaches it) and neither starts
    an offline raid nor calls the local `begin_raid()`.
  - C3.6 Docking at a derelict with no `--online` starts the offline raid exactly as before (`test_overworld.gd`,
    `test_overworld2.gd`, `test_net_launch_path.gd` pass unchanged); with `--online` the local profile file is
    untouched.
  - C3.7 Reply host (W5): with `--bind 127.0.0.1` the reply host is `127.0.0.1`; with `--public-host 203.0.113.5` it is
    that address and the instance is launched with the director's `--bind`; `--bind 0.0.0.0` without `--public-host`
    refuses to start with a message naming `--public-host`.
  - C3.8 A release build parses `--online` and `--director` (real paths) and ignores every L11 hook, `--net-dock`
    included.
  - C3.9 Launch flags: `--online h` without `--port` uses 24590 and with `--port 30000` uses 30000; a bare
    `--director` listens on `127.0.0.1:24590`; `--online` with `--connect` is a parse error that starts single-player,
    and `--online` with `--server` or `--director` is a parse error that exits non-zero (`Boot.net_decision`);
    `--online --net-dock derelict_a` reaches the director without `Profile.get_current()` being called (the local
    profile file is neither created nor changed); an online dock from the space map leaves the local profile file's
    bytes and modification time unchanged (no `persist()`).
  - C3.10 A client that disconnects from the front door while its request waits leaves no reservation, seat or lock
    behind beyond L5's hold, and its next dock is not refused `in_raid` once that hold has passed.
- **Exclusions:** no online overworld, hub or stash; no change to the raid protocol beyond C2's codes.

### C4 Late joiners: picked-over world and stirred-up mobs (needs C3)
- **Scope:** L8 and the H3/H4 answers (dispatched only after HG1b: the owner's answers to H3, H5 and H7). With the
  proposed H3: the stirred rule in `mob.gd` (off unless the owner turns it
  on), turned on by `NetRaid` for server mobs, and the late-join proof. With H4's alternative it adds the spawn rule;
  with H3 (a) it adds no mob code and C4.3/C4.4 are dropped by that `[SCOPE CHANGE]`.
- **AC:**
  - C4.1 (`tests/test_net_late_join.gd`, in process) The fixture places a crate, a mob and a door in view of
    `level.player_spawn`. A loots the crate, kills the mob and opens the door; B joins 30 s later: B's first snapshots
    and `CONTENTS` show the crate without A's items, the mob as a body, the door open, and B's clock equals the
    server's within one tick of rounding.
  - C4.2 B's join changes no container, body, door or mob state.
  - C4.3 A second mob, of a kind that hears gunfire (a scavenger or stalker; the base gunner is deaf), that heard A's
    shots is still stirred when B joins 30 s later: its stirred flag is set and its notice range (and, for a base
    PATROL kind, its patrol speed) carry the H3 multipliers, even though its state is back to PATROL after `HEARD_TIME`;
    a mob that heard only A's footsteps (the fixture may use a vent moth, whose perch listens to footsteps), and a mob
    that heard nothing, are not stirred; a stalker that A shoots is stirred (its `take_damage` override).
  - C4.4 (`tests/test_mob_stirred.gd`) Offline: a mob that hears a shot calms down after `HEARD_TIME` exactly as today,
    and the stirred rule is off in an offline raid; with the rule on, it holds for the rest of the raid.
  - C4.5 No N7a leak to B at the join of anything out of B's sight: the fixture also places a crate and a mob out of
    view of the spawn, and the outbox check (as in `test_net_interest.gd`) finds neither in B's first snapshots.
  - C4.6 A late joiner's result counts from its join: `RaidRun` records the clock at its start and `RaidStats.elapsed`
    is that minus the clock at its end (`raid_run.gd:106` today counts from the raid's start); B's elapsed after a
    30 s late join and a 20 s run is 20 s within a tick; offline results are unchanged (the run starts with the raid).

### C5 Process tests and epic exit for C1-C5 (needs C4)
- **Scope:** the process-level proofs and design.md "Raids on planets" and "Multiplayer and PvP" for what is built.
- **AC:**
  - C5.1 `tests/test_net_instances_processes.gd` starts a real debug director (`--director --bind 127.0.0.1
    --allow-dev-login --max-instances 2 --director-raid-duration 90 --director-min-left 30 --director-seat-ttl 5
    --director-dir user://test_director_<rand> --port <random> --instance-ports <random 8-port block>
    --director-host-lock-port <random>`): seat threshold 30 + 5 + 2 = 37 s, startup check 37 + 20 = 57 s ≤ 90 s, so the
    director starts and a fresh instance (90 s) takes seats until it is under 37 s left), then headless clients with
    `--online 127.0.0.1 --port <p> --dev-login <name> --net-dock derelict_a`. A joins (instance 1 launched); B joins 5 s later (same instance: the
    instance log has `NET: player dev_t_a joined` and `NET: player dev_t_b joined`) and B's client then quits; once
    instance 1 is under 37 s left (about 53 s after its launch), C joins (instance 2 launched). Peak: five Godot
    children (director, two instances, A, C). Expected: the director log has `NET: assigned dev_t_a to instance 1`,
    `NET: assigned dev_t_b to instance 1` and `NET: assigned dev_t_c to instance 2`, two `launched` lines and two
    `exited code 0` lines; each instance log (from `<director dir>/logs/`) shows `NET: raid finished`; no child log has
    `SCRIPT ERROR` or `Parse Error`. Watchdog 200 s (instance 2 ends about 145 s in).
  - C5.2 `tests/test_net_director_restart_processes.gd` (B3 at process level): before any process starts, the test
    writes A's server profile (`user://server_profiles/dev_t_a.json`) with a known non-empty loadout made only of item
    ids that are not in the N15 loaner kit; a director with
    `--director-orphan-sec 10` and a random port, instance-port block and host-lock port; client A joins instance 1; the
    test kills the director and starts a second one on the same `--director-dir`, port and host-lock port; the instance
    log shows `NET: director link re-linked`, the second director's log shows `NET: instance 1 re-linked`, and a second
    client process with A's dev login is refused (`NET: refused dev_t_a in_raid`); the test kills the second director and waits: instance 1 logs the orphan line and
    `NET: exiting with code 3` (instance 1 is not the test's child, so `OS.is_process_running` cannot see it; the test
    instead proves it gone by binding a UDP socket on its game port); a third director starts, its adoption window closes after 20 s, and
    A's login then gets `NET: assigned dev_t_a to instance 2` (ids continue after restarts); A's profile file then holds none of the seeded item ids in its
    loadout (the abandoned raid resolved as a death; the kit armed afterwards cannot be mistaken for them). Peak:
    four Godot children. Watchdog 120 s.
  - Both tests: random ports 20000-45000 with one retry; instance pids read from the director log; every director,
    instance and client pid killed on every exit path (instances are the director's children, killed by pid; `OS.kill`
    on a pid the test did not start is unverified, so C5's first run confirms with `tasklist` or `ps` that no Godot
    process with `--instance-id` is left, and records that in the evidence);
    the second director binding the first one's port is also the Windows proof that the killed director's sockets
    were not inherited by its instances (R9); the `--director-dir` directory and the `dev_t_*` profiles in `user://server_profiles` deleted at the end.
  - C5.3 Human playtest HG2 (§8) passes.
  - C5.4 Single-player and #36 suites unchanged.

## 6. Declared scope and exclusions (epic level)

In scope across C1-C5: new `scripts/net/director/*`, `scripts/net/finding_raid.gd`, `scenes/finding_raid.tscn`,
`scripts/net/net_raid.gd` (admission, link, reports, settled-peer drop in director mode, orphan end, hand-off, stirred
switch, spawn only), `scripts/raid/raid.gd` (`keep_open` only), `scripts/raid/raid_run.gd` (join-relative elapsed),
`scripts/meta/profile.gd` (`save_gate` only), `scripts/net/profile_store.gd` (refuse `open` after an orphan end),
`scripts/mob/stalker.gd` and `scripts/mob/vent_moth.gd` (`stir()` only), `scripts/net/net_mobs.gd` (stirred switch only, if C4 puts it there), `scripts/net/net_launch.gd`,
`scripts/net/net_auth.gd` (codes and messages), `scripts/meta/boot.gd` (routes), `scripts/overworld/space_map.gd`
(online dock), `scripts/mob/mob.gd` (stirred rule), new `tests/test_director*.gd`, `tests/test_net_late_join.gd`,
`tests/test_mob_stirred.gd`, `tests/test_net_instances_processes.gd`, `tests/test_net_director_restart_processes.gd`,
`docs/design.md`, `test-results/`.

Out of scope: `project.godot` (hive HOT_FILE; no new input action, autoload or setting is needed: the director classes
are `class_name` scripts); `net_server.gd` and `net_client.gd` beyond what C2's reports need (expected none); the raid
protocol and snapshot format; the profile save format (no field added: `save_gate` is not serialized; the lock lives
in the director); shared sectors
(C6, its own plan); everything listed out of the epic in §2.

## 7. Risks and repository considerations

- **R1 `net_raid.gd` serialises C2, C3, C4.** Dispatch one at a time.
- **R2 Server authority (planning.md).** The client sends a derelict id and a credential; the server decides the
  instance, the seed and admission. Forged-traffic ACs: C2.2, C2.4, C2.5c, C3.2, C3.4. The instance re-validates the
  login, so the director's reply is not a capability. The instance sends the link secret to whatever listens on the
  director port + 1 on 127.0.0.1 without authenticating the director; that is accepted on a trusted single-tenant host
  and recorded in design.md.
- **R3 Duplication (planning.md: single owner per item).** The cross-process session lock held until `released`
  (L4), the seat check before `profiles.open`, seats with an absolute expiry and unseating held until acked (L5), seats
  and open profiles carried by re-link hellos (L6), ungranted joins, the director-mode settled-peer drop, link-loss lock
  holding and dropping, the heartbeat, the save gate, the adoption window and the orphan end without saving (L7)
  close the hazard in §3, including the pouch path
  (a death keeps the pouch, `profile.gd:317-325`, so two open profiles could use one pouch twice); C1.3, C1.3b, C1.4,
  C2.1, C2.5-C2.7 (with C2.5e, C2.6b), C5.2 test it. No save-format change, so save
  compatibility is untouched (no migration).
- **R4 RAM.** Each instance is a headless Godot process; `--max-instances` defaults to 4. `run_all.sh` runs tests one
  at a time, so the suite's peak is C5.1's five Godot children (`test_net_full_raid_processes.gd` already runs three in
  every suite run). Any suite run that includes C5 follows the machine's existing heavy-job rule (at least 4.5 GB free
  RAM, no parallel Godot work); no opt-in gate is added.
- **R5 Port use.** Tests use random ports 20000-45000 with one retry, as #36's harness does; the instance port range
  in tests is a random 8-port block; the link port is the director port + 1.
- **R6 Shared statics in process.** `ProfileStore` defaults to `user://server_profiles`; in-process tests give each
  branch its own directory as the harness does (design.md N9), while C5's processes share the real one by design (that
  is the case L4 protects). Each test passes its own `--director-dir`.
- **R7 Online overworld gap.** In an online session the space map, fuel and stash still use the local profile while
  raids use the server profile. That gap predates #81 (the #269 F7 path has it too) and belongs to #69/#72; C3 must not
  widen it (no local `begin_raid()`, no local write on an online dock).
- **R8 Steam.** The client now logs in twice per raid (director, then instance). The Steam path is already unverified
  (`steam_ticket.gd:4-6`); whether one session ticket can be validated twice is unknown, so the client fetches a fresh
  ticket for each connection (L10). Both stay unverified against real Steam until GodotSteam is bundled; tests use dev
  logins and the stubbed validator.
- **R9 Process behaviour on Linux.** The production host is expected to be Linux; this machine runs Windows. The
  design avoids the one known cross-platform gap (`is_process_running` on a non-child), but C1.6 and C5 run only on
  Windows here, so `OS.kill`, exit codes and inherited environment on Linux stay untested until a Linux host runs the
  suite. Socket-handle inheritance matters most: on Linux `OS.create_process` forks, and if the director's ENet and TCP
  sockets are not close-on-exec, instances inherit them, so a killed director's port stays bound and its link sockets
  never close. The heartbeat (L6) still lets an instance detect a dead director and reach its orphan end, but the
  killed director's ports, including the host lock (L1), would stay bound, so a new director could not start. C5.2 proves the Windows case (a new
  director binds the killed one's port and the instance sees the link close). Before any Linux deployment (the fleet epic, H5) a probe lists `/proc/<pid>/fd` of
  an instance and runs C5.2 on Linux; until then L7 is proven on Windows only.
- **R10 A suspended instance.** An instance frozen (not ticking) that later resumes measures its orphan age from the
  last director message, so the save gate refuses its first save attempt once that age is at least `ORPHAN_SEC`,
  whatever runs first in the frame (C2.7 simulates it). A file write already in progress at the instant of the freeze
  completes when it resumes; that write began while the director still held the lock, so it is the instance's own
  legitimate save. Not covered: a stall that starts inside a save and lasts past `ORPHAN_SEC + END_MARGIN`.
- **R11 Remote clients.** Every automated test runs on 127.0.0.1. HG3 is the only check of a client on another machine.
- **R13 Request latency.** At a full host a request may wait for login validation (up to 12 s for Steam,
  `net_raid.gd:55`), retires (up to 10 s each), a launch (up to 20 s) and a seat ack (2 s); `REQUEST_DEADLINE` (60 s)
  bounds the whole wait with `busy`, and the client waits 75 s, so it always gets an answer (L3).
- **R12 Same-host unlinked servers.** An unlinked `--server` on a host with a director shares
  `user://server_profiles` outside the director's lock; L12's deployment rule forbids it (design.md), nothing enforces
  it.

## 8. Verification map

Run surface: local only. Real dependencies: Godot 4.6.2, real ENet and TCP on 127.0.0.1, real child processes
(`OS.create_process`). No external service: Steam is not exercised (dev login, as in #36; the Steam validator stays
stubbed). Fixtures: dev logins `dev_t_*` with profiles in per-test directories (in process) or the real
`user://server_profiles` deleted at the end (C5); per-test `--director-dir` directories deleted at the end; the seat
TTL, min-left, raid duration and orphan hooks of L11. Every network test keeps #36's rules: random ports,
`max_physics_steps_per_frame = 1`, a watchdog printing `FAIL:` (60 s in process, 200 s for C5.1, 120 s for C5.2), a
timeout on every await, cleanup of every peer, socket and child PID on every exit path.

Commands (`docs/agents/testing.md`): build `godot --headless --path . --import --quit`; smoke
`godot --headless --path . --quit-after 300`; one file `godot --headless --path . -s tests/<file>.gd`; suite
`bash tests/run_all.sh` (picks up new `tests/test_*.gd`; pass = exit 0 and no `SCRIPT ERROR|Parse Error|FAIL:`);
before a PR adding or changing a network test, `bash tests/flake_hunt.sh <name> 10 1`. "Unchanged" means
`git diff --exit-code <child base SHA> -- <test files>` exits 0 and they pass, where the child base SHA is the `main`
commit the child's branch was cut from, recorded in its PR.

| ID | Criterion | Command / action | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|---|
| V-C1 | C1.1-C1.6 (incl. C1.1b, C1.1c, C1.3b), X1, X3, X4 | `-s tests/test_director.gd` | all checks pass; real child started, killed, exit code reported | `test-results/director/output.txt` | C1, after the allocation rule | `scripts/net/director/*` |
| V-C2 | C2.1-C2.9 (incl. C2.5b-e, C2.6b), X3, X4 | `-s tests/test_director_link.gd`, then the C2.9 files; unchanged diff; flake hunt 10 | pass; refusals counted, nothing spawned; diff empty; 0/10 failed | `test-results/director-link/output.txt` | C2, after the seat check | `director_link.gd`, `instance_director.gd`, `net_raid.gd` admission/settle/end/orphan, `raid.gd`, `profile.gd` `save()`, `profile_store.gd`, `net_auth.gd` |
| V-C3 | C3.1-C3.9, X1, X5 | `-s tests/test_director_join.gd`; overworld and launch tests unchanged; flake hunt 10 | pass; forged requests launch nothing | `test-results/director-join/output.txt` | C3, after the front door | `director_server/protocol/client.gd`, `net_launch.gd`, `boot.gd`, `space_map.gd` |
| V-C4 | C4.1-C4.6, X2 | `-s tests/test_net_late_join.gd`, `-s tests/test_mob_stirred.gd`, offline mob tests unchanged | B sees the picked-over world and stirred mobs; zero N7a leaks; offline mobs unchanged | `test-results/net-late-join/output.txt` | C4 | `net_raid.gd` spawn/admission, `mob.gd`, `stalker.gd`, `vent_moth.gd`, `raid_run.gd`, loot/door state |
| V-C5 | C5.1, C5.2, X1-X5 | `-s tests/test_net_instances_processes.gd`, `-s tests/test_net_director_restart_processes.gd` (after checking free RAM); flake hunt 5 each | C5.1: 3 assignments, 2 launches, 2 exits code 0; C5.2: re-link, `in_raid`, orphan exit 3, re-assignment after the window, death resolved | `test-results/net-instances/output.txt`, `test-results/net-director-restart/output.txt` | C5 | any director, link or `net_raid.gd` change, L11 hooks |
| V-ALL | X5, D1 | build, smoke, `bash tests/run_all.sh` | exit 0, clean output | `test-results/suite/output.txt` | every child, before PR | any change |

**Human gates.**
- **HG1a Plan approval (C1, C2).** Prerequisite: this draft with a red-team pass (§9). Human action: the owner, or
  schans2 as assignee as for #36, accepts or answers H1, H2, H4, H6, H8 and H9 and approves the plan. Expected: the
  Status line reads APPROVED (HG1a) with the revision. Post-check: the `[EXECUTION PLAN]` comment on #81 links the
  approved revision before any child is filed. C1 and C2 change nothing a player sees, so they may run after HG1a.
- **HG1b Owner answers (before C4).** Prerequisite: HG1a. Human action: tkneeland answers H3 (trigger, kinds and
  multipliers, or option a/c), H5 and H7 on #81; an answer that drops or weakens a #81 line is a `[SCOPE CHANGE]`
  comment. Expected: the plan is revised to the answers (H7 may change C1's capacity rule, through a follow-up change
  to C1 if it has merged), then gets a fresh red team, and the Status line records HG1b. Post-check: C4 is not
  dispatched (it stays `needs-info`) until the #81 comment with the answers exists and the revised plan passed its
  red team.
- **HG2 Late-join playtest (C3, C5).** Prerequisite: the child's PR branch builds, and the local profile is past the
  guided first raid (else Boot routes to the stash screen or the first raid, `boot.gd:18-21`); the windows share
  `user://profile.json` for the space map, which is harmless because raids use the server profiles. Human action: run
  `godot --headless --path . -- --director --bind 127.0.0.1 --allow-dev-login`, then two windows
  `godot --path . -- --online 127.0.0.1 --dev-login a` (and `b`) that fly to the Derelict Freighter and dock; play a
  minute (loot a crate, shoot a mob); then a third window (`c`) docks at the same derelict. Expected: all three are in
  one raid; `c` finds the crate empty, the mob's body and stirred mobs near the fight, and its clock matches; a fourth
  window docking at the Derelict Cruiser gets a different raid; `a`, after extracting and pressing Continue, docks at
  the Freighter again and lands in a new raid. Post-check: owner comment on the PR naming what was tried, and the
  director log shows one `assigned` per dock.
- **HG3 Remote client (C5; optional, needs a second machine).** Prerequisite: two machines on one LAN. Human action:
  `godot --headless --path . -- --director --bind 0.0.0.0 --public-host <LAN IP> --allow-dev-login` on one, then
  `godot --path . -- --online <LAN IP> --dev-login r` on the other, dock at a derelict. Expected: the remote client
  joins the raid. Post-check: the director log shows the assignment and the instance log the login. Not run is
  recorded as not run (R11), never as PASS.

**Candidate evidence (planning).** No Godot check was run for rev 2 (this machine is RAM-limited and Godot work runs in
other worktrees). Facts reused from the red-team review at head 0443c03 against `main` @ 2ec3b15: `OS.is_process_running`
returns false for a live process the caller did not start (headless probe, Godot 4.6.2, Windows); invalidated by a
Godot upgrade or a different OS. Code reads at 7ac62b1: `net_raid.gd:443-498` (admission), `:618-650` (disconnect),
`:683-696` (client disconnect), `:1187-1228` (`_settle`), `:1300-1335` (leave world, raid finished, process end);
`net_server.gd:1030-1048` (`receive_intent`); `profile_store.gd`; `tests/test_net_full_raid_processes.gd:100-107`
(exit codes of own children); `steam_ticket.gd`; invalidated by changes to those lines.

### Definition of Done (every child)

- **D1** Build, smoke and `bash tests/run_all.sh` pass (exit 0, clean of `SCRIPT ERROR|Parse Error|FAIL:`), with the
  child's new tests picked up by `run_all.sh`.
- **D2** `docs/design.md` records the child's decisions (§4) in the same PR; C5 updates "Raids on planets" and
  "Multiplayer and PvP" to describe what is built.
- **D3** Evidence committed under `test-results/` (root cleared first) and linked from the PR.
- **D4** Debug-only flags and hooks (L11, `--net-dock`) are read only when `OS.is_debug_build()`.
- **D5** Server authority: no client message picks an instance, port, seed or seat, or sets a position, HP, inventory,
  outcome or result; the link secret is never logged, written outside `link_secret`, put on a command line or sent to a
  client.
- **D6** `project.godot` untouched (hive HOT_FILE).
- **D7** "Pass unchanged" tests are byte-identical to the child's base SHA and pass.
- **D8** The child's §8 rows are PASS with evidence; nothing BLOCKED or SKIPPED is reported as PASS.

## 9. Review

`docs/agents/planning.md` (Review and publication) requires a red team for p1 tickets and for plans that change
networking/server authority or the save/stash data model; this plan is all three. Rev 1 was red-teamed at Sam's
request (verdict BLOCKED; PR #367 comment of 2026-11-19 19:20Z). Rev 2 and rev 3 were red-teamed by the planner
(each BLOCKED), and so was rev 4 (BLOCKED, one blocking finding: C5.1's test values made every seat impossible).
At Sam's direction rev 5 fixes rev 4's findings and is published as an unapproved draft **without a further red team**;
the next red team runs after HG1b's answers, because H7 may change C1. HG1a needs a red-team pass, so it cannot happen
before that review. §12 records each finding and its fix.

## 10. Repository considerations from planning.md

- Gameplay or design decision change: every child updates design.md in its PR (D2); H3's stirred rule is a gameplay
  decision recorded in design.md "AI mobs" by C4.
- Epic: planned here first (rule 14).
- `project.godot`: untouched, so no child is `conflict-risk` on that ground.
- Networking/loot/extraction: server authority (R2, D5).
- Inventory/stash: duplication safety by the session lock held until the profile closes; no save-format change (R3).
- Pre-made party size: not touched (H2's alternative names parties only as a reason, and decides nothing about them).

## 11. Publication

Done with rev 1 (the hive's planning run): this file on branch `plan/81-live-raid-instances` (worktree
`.claude/worktrees/81/derelict`) as draft PR #367 "Plan #81: live raid instances (draft)"; a `[PLAN]` comment on #81
listing H1-H9; `needs-plan` added to #81. The Atlas `atlas:plan-review` state label is not used: it does not exist in
this repository.

Rev 5 (this revision; revs 2-4 were never published): this file committed to the same branch and pushed to PR #367,
which stays a draft; one comment on PR #367 with the rev summary, the rev 2, rev 3 and rev 4 red-team reports and the
rev 4 -> rev 5 fix map; a short `[BLOCKED]` pointer on #81 (planning waits on H3, H5 and H7). No label, assignee or
state change: #81 keeps `needs-plan` and is not moved to `ready-for-agent`.

**After HG1a approval** (not now): update the Status line, then create 6 child issues (`gh issue create --parent 81`),
the first five labelled `p1`, no assignee (C1, C2 and C3 `ready-for-agent`; C4 and C5 `needs-info` until HG1b, then
`ready-for-agent`), titled
"Instance director core: pools, allocation, seats and session locks (#81 C1)",
"Instance link and seated admission on the raid server (#81 C2)",
"Director front door and the client's join path (#81 C3)",
"Late joiners: picked-over world and stirred-up mobs (#81 C4)",
"Instance process tests and epic exit (#81 C5)";
and the sixth "Epic: Shared sectors (#81 C6)" labelled `epic`, `p1`, `needs-plan`; with blocked-by edges C2←C1,
C3←C2, C4←C3, C5←C4, C6←C5 (`gh api --method POST repos/tkneeland/derelict/issues/<child>/dependencies/blocked_by -F
issue_id=<db id>`).

No other tracker writes: no reassignment, no change to #36 or #69.

## 12. Red-team findings and their fixes

### Rev 1 review (PR #367, 2026-11-19 19:20Z), fixed in rev 2

| Finding | Fix in rev 2 |
|---|---|
| B1 lock released at `settled` while the instance still holds and saves the profile | L4: lock held until `released` (peer removed and `profiles.close`); director-mode settled-peer drop after `RESULT_GRACE_SEC`; C1.3, C2.1 |
| B2 allocation ignores the per-instance `played` rule | L3/L4: played sets from `joined` and re-link hellos; X1 wording; C1.2, C3.5, HG2 |
| B3 re-adoption relies on `is_process_running` on non-children and a per-run secret; fake-only test | L6: secret persisted in `<director dir>/link_secret`; L7: no `is_process_running` or kill on registry pids, link-loss lock holding, adoption window, orphan end without saving, no kill of a registry pid; C1.4 plus real coverage in C2.6, C2.7, C5.2 |
| W1 ENet cap counts settled-but-connected peers | L3 `connected + seats < MAX_PEERS`; settled-peer drop (L4); C1.1 |
| W2 C5 cannot read instance logs, exit codes or pids; cleanup misses the registry | L1 `--log-file` per instance and launch/exit log lines; `--director-dir` hook; C5 cleanup list |
| W3 R4's "run alone" contradicts `run_all.sh` | R4 rewritten: sequential suite, peak five children, the existing heavy-job RAM rule; C5.1 peak reduced (B quits) |
| W4 H1/H3 defaults drop or weaken contract lines | H1 default keeps the line as child epic C6 (X6); H3 default is the stirred rule (b), server-only; alternatives need the owner's `[SCOPE CHANGE]`; C4.3 always runs |
| W5 reply host and instance bind unspecified | L10 `--public-host` rule, instances bind the director's `--bind`; C3.7; HG3; R11 |
| M1 `--director` used for two things | client flag renamed `--online <host>` |
| M2 HG1 named only H1-H7 | HG1a and HG1b together cover H1-H9 |
| M3 "C4 may swap ahead of C3" | removed; C4←C3 |
| M4 `--net-dock` missing from L11 and C3 | in L11 and C3.8 |
| M5 cross-socket ordering assumed | L5 `seated` ack before `assigned` |
| M6 C4.1 vs C4.4 fixture | C4.1 places objects in view; C4.5 places others out of view |
| M7 "byte-identical to `main`" | the child's base SHA (§8, D7) |
| M8 secret in the environment needs `OS.set_environment` | L6 says so |
| M9 one Steam ticket validated twice | L10 fresh ticket per connection; R8 |

### Rev 2 review (planner's red-team run, 2026-11-19), fixed in rev 3

| Finding | Fix in rev 3 |
|---|---|
| B1 an instance ends when its last current run ends, so a seated joiner can meet `raid_over`; empty instances do not live on | L12 open instances: `Raid.keep_open` in director mode, never finish while a seat is unexpired, finish only when empty below `--instance-min-left`; `raid.gd` added to C2 and §6; C1.5, C2.5b |
| W1 lock gaps: re-link drops seats and open profiles; ack-timeout unseat frees the lock early; ungranted `joined` undefined | L6 hello carries `open[]` and `seats[]`; L5 absolute `expires_at`, unseating held until `unseated`; L4 ungranted join and `kick`; seat check before `profiles.open`; C1.3, C1.3b, C1.4, C2.5c |
| W2 `net_disabled` ends the online session at Continue and on refusals | L9 `NetLaunch.online` kept outside `net_disabled`; C3.5b |
| W3 the H3 rule named a non-existent alert speed and no trigger or kinds | H3 names trigger, covered kinds and both multipliers; owner answer required (HG1b) before C3; C4.3 fixture uses a kind that hears gunfire |
| W4 H7's `busy` qualifies "otherwise a new one starts" | §1 states the capacity bound; H5 and H7 are owner answers (HG1b) |
| W5 Linux socket-handle inheritance unverified | R9 extended; C5.2 is the Windows proof; Linux probe before any Linux deployment |
| M1 `--online` default port | L9: 24590 |
| M2 C5.1 instance ports | `--instance-ports <random block>` in C5.1 and C5.2 |
| M3 child args lack `--headless`/`--path` | L1 |
| M4 C5.2 death unobservable on an empty loadout | C5.2 seeds A's profile with a loadout |
| M5 adopted instances hold locks 70 s after a clean exit | L7: link close after `finished` counts as exit |
| M6 line drift | §3 cites `net_raid.gd:481-482` |
| M7 HG2 prerequisites | HG2 prerequisite text |
| M8 same-host standalone servers bypass the lock | L12 deployment rule; R12 |
| M9 spawn camping; unauthenticated link listener | H4 note; R2 note |

### Rev 3 review (planner's red-team run, 2026-11-19), fixed in rev 4

| Finding | Fix in rev 4 |
|---|---|
| B1 a starting instance is never eligible, so concurrent requests each launch an instance | L3 reservations on starting instances, seated on `ready`; ready timeout gives every waiter `busy` and kills that own child; C1.1b |
| B2 empty open instances hold capacity, so a lone player can get `busy` on an idle host | L3 capacity rule and L12 `retire`/`retire_refused`; `busy` only when no instance is idle; H7 restated; C1.1c, C1.2, C2.5d; R13 |
| W1 link loss undefined; orphan timer cannot catch a stalled instance | L6 `ping` each second, loss = close or 3 s silence, the declaring side closes; orphan age from the last director message; C2.5e |
| W2 re-link after locks were released; ungranted join cannot undo a double open | L7 drop on release, later re-link refused; L4 and X3 state that ungranted-join handling only detects and contains; C1.4, C2.6b |
| W3 orphan end has no hard guard on saves | L7 save gate (`Profile.save_gate`, `read_only`, `ProfileStore` refusal); C2.7 drives every save path and a simulated stall; `profile.gd`/`profile_store.gd` in C2 scope; R10 rewritten |
| M1 seat threshold race; "8 minutes" measured at seating | L3 seats at 502 s; L5 `seat_refused` when finishing, retiring or below the threshold; C1.1, C2.5c |
| M2 footsteps call `hear`; `Stalker`/`VentMoth` override it; C4.3 "state" ambiguous | H3 excludes footsteps and names `stir()` in the overrides; C4.3 checks the stirred flag and effects |
| M3 no log line names logins | L4 `NET: player <id> joined` (Steam ids acceptable on the operator's host); C5.1 checks it |
| M4 registry lifecycle | L1 persistent ids; L7 entry before `create_process`, rewritten on drop and window close; C1.4 |
| M5 4 KB cap on the re-link hello | L6 hello up to 64 KB |
| M6 late joiner's elapsed counts from instance start | C4.6, `raid_run.gd` in C4 scope |
| M7 C5.2 loadout could match the loaner kit | C5.2 seeds item ids outside the kit and checks them |
| M8 launch-flag details | L9 port default, mode conflicts, `--net-dock` before the local profile; C3.9 |

### Rev 4 review (planner's red-team run, 2026-11-19), fixed in rev 5 (not red-teamed)

| Finding | Fix in rev 5 |
|---|---|
| B1 C5.1's values (min-left 45, seat TTL 20, raid 60 s) make every seat impossible; launch/retire loops without end | C5.1 uses raid 90 s, min-left 30, `--director-seat-ttl 5` (threshold 37 s); L1 startup check refuses a raid length below `MIN_TIME_LEFT + SEAT_TTL + STATUS_SLACK + READY_TIMEOUT`; C1.1d |
| W1 buffered pings can reopen the save gate on a resumed instance | L6 `ping {sent_at}`, orphan age from the newest send time; gate shut from a declared loss until `welcome`, latched at the orphan decision or a refused re-link; refused saves deferred (profile kept open and locked) and flushed after `welcome`; C2.5f, C2.7 buffered-ping case |
| W2 a seat can expire at the director while the instance consumes it | L5: every seat's lock held until `expires_at + LINK_TIMEOUT + 1 s`, a `joined` in that time counts as granted; a stall in between trips link loss first; C1.3 |
| W3 `stir()` in `hear` overrides fires on footsteps; Stalker damage skips `super` | H3: `stir()` only at loud-sound call sites (`_on_candidate_shot`, doors, grenades, captain) and in `take_damage`/`_enter_fight` incl. overrides that skip `super` (Stalker); melee excluded by default; C4 scope and C4.3 |
| M1 bare `--director` inherits `*` bind and 24600 | L1 own defaults (127.0.0.1:24590), explicit-flag tracking; C3.9 |
| M2 `--online` with `--server` exits, not single-player | L9 follows `Boot.net_decision`: server modes exit, `--connect` falls back; C3.9 |
| M3 test log lines undefined | L1 exact log strings; C5.1, C5.2 read them |
| M4 client gives up before the director; no cancel | L3 request deadline 60 s, client waits 75 s, cancel on disconnect; R13; C1.1d, C3.10 |
| M5 two directors on one host | L1 host lock on `127.0.0.1:24589`; deployment rule; C1.1d |
| M6 dropped own child's port freed while it may run | L7: own child's port freed only on reap; C1.4 |
| M7 orphan age before the first ping | L6: counts from process start |
| M8 "standalone" collides with `NetRaid.standalone` | plan term "unlinked server"; C2.5d/C2.7 say "as a real process" |
| M9 owner gate on the wrong child | HG1b gates C4 (H3); H7 may change C1; fresh red team after the answers |
| M10 online dock still calls `persist()` | L9 and C3 scope skip `persist()`; C3.9 checks the local file |
