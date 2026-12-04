# Technical plan: #457 Net: the blackout raid event reaches clients so the lights go out together

Status: **draft, red-team PASS** (rev 6; round 3 passed on rev 3, with W1-W4 applied in rev 4; rev 5's owner
standing-line decision passed a narrow check, with its findings applied in rev 6). Red team: required by `docs/agents/planning.md` (the ticket is `conflict-risk`
and the plan adds a server-to-client message, so it touches networking/server authority). Rev 1 was red-teamed once:
REVISE, with one blocking finding (F1: the version bump breaks #493's exact version pin, which sat outside the declared
scope) and eight non-blocking ones (F2-F9). Rev 2 folds in all nine (section 10).

Work package: `tkneeland/derelict#457` (p3, `conflict-risk`, `needs-plan`, `ready-for-agent`, assigned to schans2).
Planning base: `origin/main` @ fbf54f2. Plan branch `plan/457-net-blackout` (this file only). Implementation: one
repository, one deliverable (D1), one PR. `project.godot` is untouched, so no hive HOT_FILE is involved.

**Start gate.** The triagemaster's order on the ticket (#411, then #363, then #444, then this one) is met: all three
are merged. But **#493** (the net announcement) is claimed and in flight. Its execution plan takes `ANNOUNCE = 15` and
protocol 17, and its claim says #457's implementation waits for it. Hive rule 6 allows one conflict-risk ticket at a
time. So implementation starts after #493's PR merges, from the main branch at that point. #494 edits the same files
and also waits; the triagemaster picks the order between #457 and #494.

## 1. Intent and contract

The fixed contract is issue #457, which is not restated here. This plan refers to its criteria as:

- **AC1 Event**: a server blackout start and end each produce one event to every client in the raid. A malformed or
  unknown value is refused like other N11 events.
- **AC2 Apply**: the client's `ambience.blackout` and level lights match the server's state. A client that joins
  mid-blackout starts dark.
- **AC3 Authority**: a client never changes blackout state on its own.
- **AC4 Tests**: new cases cover the event, the client apply and the version bump.
- **AC5 Verify**: `godot --headless --path . -s tests/test_net_events.gd` and the new test both PASS.
- **Ticket "What" items**: bump `PROTOCOL_VERSION`. Update the design.md "Not built" note, keeping `LairLights` and
  `StalkerDread` listed as not built.
- **Open question for the plan**: how the client finds its lights, and how a late joiner or reconnect learns the
  current state. Decisions P6 and P5 answer it.
- **DoD (repository policy)**:
  - D1: build, smoke and `bash tests/run_all.sh` pass, with no `SCRIPT ERROR|Parse Error|FAIL:` lines.
  - D2: `docs/design.md` is updated in the same PR (confirmed team policy).
  - D3: evidence is committed under `test-results/457/`, after the `test-results/` root is cleared (testing.md).
  - D4: server authority. Only the server decides the blackout. The client sends nothing new and trusts only the
    server's event.
  - D5: no debug-only input or HUD hint is added. The only trigger seam is `RaidEvents.force`, which tests call on the
    server object.

**Contract discrepancy, resolved here (not a scope change).** The ticket says "the server runs the blackout raid event
(`RaidEvents._set_lights`, `blackout_changed`)". On main it does not. `RaidEvents._trigger` returns early on the
server for `Kind.BLACKOUT` (`raid_events.gd:228-229`, "the server's blackout comes with S7"), so the server never
starts a blackout. Its `restore_power` is a no-op, and `blackout_changed` never fires. AC1 cannot be met without
removing that early return (P1). Evidence: `grep -n "_server and kind == Kind.BLACKOUT" scripts/raid/raid_events.gd`
on fbf54f2 matches line 228.

## 2. Decisions resolved in this plan

| # | Decision | Value | Why |
|---|---|---|---|
| P1 | Server blackout | Delete the `if _server and kind == Kind.BLACKOUT: return` early return in `RaidEvents._trigger`. The server's `lights` stays empty, so `_set_lights` hides nothing there and only emits `blackout_changed`. The existing `Raid._on_power_flipped` -> `events.restore_power()` path (a POWER intent, `NetServer` line ~598) now ends a server blackout early, exactly as offline. Update the `setup_server` doc comment ("A blackout (S7) triggers but does nothing yet"). | Without it there is nothing to send (section 1). `blackout_left` and the 60 s timer are already server simulation (`tick`). No gameplay rule reads the blackout: it changes only lights and ambience (design.md "Raid events"), so loot, damage and extraction are unaffected. |
| P2 | Event shape | `BLACKOUT [kind, tick, on: bool]`. One kind for both edges. `kind` is the next free N11 constant when implementation starts: **16** if #493 has landed `ANNOUNCE = 15` (expected), otherwise 15. Builder `NetEvent.blackout(tick, on) -> Array`. `valid` accepts only `size == 3 and typeof(a[2]) == TYPE_BOOL`. An int, string, null, extra field or missing field is malformed, and the client disconnects (`NET: malformed event`). | The same pattern as the other N11 events: type-checked, refused when malformed. A bool has no unknown values to range-check. |
| P3 | Audience | Every peer in `server.peers` that is not `kia`, through a new `NetServer.blackout_event(on: bool)`, which sits next to `map_wide_cue` and follows its rule: `for p in peers.values(): if not p.kia: _emit(p.id, NetEvent.blackout(tick, on))`. `_send` already drops a held peer, since `remote` is false while it is disconnected. | A blackout is map-wide offline, so every live raider sees it. A KIA or extracted peer (`kia` covers both, #268) is out of play and hears no map-wide cue (F7). "Every client in the raid" is read as every live in-raid peer. |
| P4 | One event per edge | `NetRaid` keeps `blackout_on := false` (server side), set only by its `blackout_changed` handler. A repeated emission with the same value sends nothing. | `RaidEvents.force(BLACKOUT)` during a blackout calls `_set_lights(false)` again and re-emits `true`. AC1 asks for exactly one event per start and one per end. |
| P5 | Late join and reconnect | Right after `_send(id, &"raid_info", ...)`, on both the first-join path (`net_raid.gd:505`) and in `_reattach` (`:527`), if `blackout_on`, send that peer one `BLACKOUT(true)` through `_send(id, &"event", ...)`. A new helper, `_send_blackout_state(entity_id)`, is called in both places, always with the **entity id**: `id` on a first join, and `p.id` (never `net`) in `_reattach`, so that `_send` finds the Peer and records the event in its outbox (red team F7). `raid_info` keeps its shape. | Blackout is a state, not a one-shot, so a peer that arrives mid-blackout needs it. #493's live announcement is never sent to a reattach, and a first entry gets only the standing line (P10); the blackout state is sent to both. `_net_raid_info` and `_net_event` are both `reliable` RPCs on the default channel, so they arrive in order and the client already exists when the event lands (`_on_event` drops events received before `raid_info`). Keeping `raid_info` unchanged avoids touching `_valid_raid_info` and its 13 malformed-form tests in `test_net.gd`. |
| P6 | Client state | `NetClient.blackout := false` and `signal blackout_changed(on: bool)`. In `_apply_event`, `NetEvent.BLACKOUT` calls `set_blackout(bool(ev[2]))`, which assigns the value and emits only when it changes. The event is logged in `events` and `events_received` like any other event (it is not periodic, unlike `RAID_STATE`). | A headless or bare client keeps the truth even with no presentation. It is a test record and the source for a presentation built later. |
| P7 | Client lights and ambience | Add the static helper `RaidEvents.show_lights(lights: Array, on: bool)`, which holds the visibility loop from `_set_lights` (`_set_lights` then calls it, so offline is unchanged). Add `NetRaid._apply_blackout(on)`: when `tint != null`, call `RaidEvents.show_lights(tint.get_meta("lights"), not on)`; when `ambience != null`, set `ambience.blackout = on`. `build_presentation()` connects `client.blackout_changed` to `_apply_blackout` and calls `_apply_blackout(client.blackout)` once after Ambience is built, so a presentation built after the event starts dark. Update the header comment ("Left out: blackout (RaidEvents does not reach clients), ..." at `net_raid.gd:1061`) to leave only LairLights, StalkerDread and damage numbers. | This answers the open question. The client's level lights are the list `Darkness.apply` returns as `tint.get_meta("lights")`, which `ShadowBudget` and `Ambience` already share. Offline's Main hands `RaidEvents.lights` the same list (`main.gd:91-93`). Only `RaidEvents` touches light `visible` (Ambience flickers energy, ShadowBudget toggles shadows), so nothing fights the hide. |
| P8 | Client authority (AC3) | The client has no `RaidEvents`: `NetRaid.events` is only set in `start_server`. The only writer of `client.blackout` is the BLACKOUT event. The client's interact key keeps sending only the POWER raid intent, and nothing local changes until the server's event arrives. No client message, field or intent about the blackout is added. | D4 and the planning.md recommendation: the client sends input only and the server owns outcomes. |
| P9 | Protocol | `PROTOCOL_VERSION` is the next free number: **18** if #493 landed 17 (expected), otherwise 17. Add the history entry to the `PROTOCOL_VERSION` comment ("vN (#457): the BLACKOUT event ...: a shape a v(N-1) peer would refuse as malformed, so the bump refuses it at the hello"), to `net_event.gd`'s header ("Protocol N (#457) adds ..."), and to design.md's protocol list. Every test that pins the previous version exactly is relaxed to `>=` its own number, keeping its point without pinning later bumps. On fbf54f2 that is `tests/test_net_attachments.gd:84` (`== 16`). #493's in-progress `tests/test_net_announce.gd:108` pins `== 17` (red team F1). At step 1 the worker runs `grep -rn "PROTOCOL_VERSION ==" tests/` on the rebased main and relaxes every hit. The new test pins nothing exactly either: U3 is `>=` (F2). | The ticket asks for a bump. A v(N-1) client would refuse the new kind mid-raid as malformed, so the hello refuses it cleanly instead. |
| P10 | Blackout announcement lines (cross-ticket) | Once #493 is on main, add its line ids for the blackout trigger line ("BLACKOUT: the emergency lights are down. Find the power switch.") and "POWER RESTORED" to #493's single-sourced line table in `RaidEvents`, so the server's `announced` relay sends them live, as it does the surge, breach and supply lines. **Standing line (schans2, 2026-11-21): the blackout matches the breach.** In #493's `RaidEvents.standing_line()`, add `if kind == Kind.BLACKOUT and blackout_left > 0: return <the blackout trigger line id>` beside the breach branch. So a peer's first entry during a running blackout is told the blackout trigger line (as a first entry into a sealed-breach raid is told the breach line); once the blackout has ended, `standing_line()` falls back to the roll line (ROLL_BLACKOUT). Reattaches still get no ANNOUNCE (#493's rule), and POWER RESTORED is never a standing line. Update #493's `Line` enum comment ("The blackout trigger line and POWER RESTORED have no id yet (#457)"), the `standing_line()` doc comment (add "the blackout trigger line while a blackout is running"), and the `NetRaid._send_line` comment ("never replayed to it" becomes "never replayed to it outside the standing line"). Record this as `[SCOPE CHANGE]` on #457 at implementation start. Update `tests/test_net_announce.gd`'s line-table checks (lines ~89-90 and ~111-119 in #493's in-progress worktree) for the two new ids. **Approved** at planning by schans2 (2026-11-21): the lines are in scope, so the rev-2 fallback (leave them unsent) is dropped. | #493's contract excludes these lines ("Do not change the server blackout's early return ...; its announcement arrives with #457"). P1 makes the server call `_announce` for both, so #457 has to deal with them either way. |
| P11 | Test placement and trigger seam | New file `tests/test_net_blackout.gd` on `tests/net_harness.gd`, seed 4242 (the harness's proven geometry), with the outbox captured (`H.start(SEED, true)`). The trigger is `S.events.force(RaidEvents.Kind.BLACKOUT)` on the server object, which goes through the same `tick` -> `_trigger` -> `_set_lights` -> `blackout_changed` path a seeded trigger takes. Seed 4242 rolls no event, and a seeded blackout fires 180-480 s in. The natural end uses the server seam `S.events.blackout_left = 0.5`. `tests/test_net_events.gd` is unchanged; it is run for AC5. | `test_net_events.gd` builds one server per seed for breach and supply, and a blackout needs a three-client flow (late joiner, reconnect), so a separate file stays readable. `run_all.sh` picks it up automatically. |
| P12 | Existing tests | `tests/test_net_presentation.gd:196` keeps its check (seed 4242 rolls no event, so the blackout stays off), but its message changes from "it does not reach clients" to "seed 4242 rolls no event". No other existing net test sees a server blackout: every networked test runs seed 4242 (roll NONE) or the breach and supply seeds 4, 9, 12 and 10, and none calls `force(BLACKOUT)` (candidate evidence E2). | Removing P1's early return changes no existing scenario. |

## 3. Affected areas and declared scope

In scope (D1):

- `scripts/raid/raid_events.gd`: delete the early return (P1); add the static `show_lights` and have `_set_lights`
  use it (P7); update the `setup_server` comment. After #493: the two line ids, the `Line` enum comment and the
  `standing_line()` blackout branch (P10).
- `scripts/net/net_event.gd`: add the `BLACKOUT` const, the `blackout()` builder and the `valid` branch, plus the
  header doc entry (P2, P9).
- `scripts/net/net_server.gd`: add `blackout_event(on)` (P3).
- `scripts/net/net_raid.gd`: `PROTOCOL_VERSION` and its comment (P9); `blackout_on` and the handler connected in
  `_spawn_events` (P4); `_send_blackout_state` called after both `raid_info` sends (P5); `_apply_blackout` and the
  `build_presentation` wiring and comment (P7).
- `scripts/net/net_client.gd`: `blackout`, `blackout_changed` and `set_blackout`, the `_apply_event` branch, and the
  doc comment on `_apply_event` (P6).
- `tests/test_net_blackout.gd` (new), `tests/test_net_attachments.gd` (the version pin, P9),
  `tests/test_net_presentation.gd` (message only, P12), and `tests/test_net_announce.gd` (#493's test, once merged:
  its version pin for P9 and its line-table checks for P10). Also any other test the step-1 `grep -rn
  "PROTOCOL_VERSION ==" tests/` finds.
- `docs/design.md`:
  - "Client presentation" > **Ambience**: the "Not built" note drops the blackout and keeps `LairLights` and
    `StalkerDread`. Add one sentence: the client hides its emergency lights and drops the drone on the server's
    `BLACKOUT` event, and a late joiner or reattach starts dark.
  - **N11 Events**: add a bullet for `BLACKOUT` (on/off, to every live peer, plus the late-join send).
  - Protocol history: add the new number (P9).
  - "Raid events (D3)" paragraph (around line 2055): the blackout now acts on the server and is sent. Remove it from
    "none of which are sent" without disturbing whatever #493 or #494 changed in that sentence.
  - #493's ANNOUNCE sentence (P10): replace "and none yet for the blackout trigger or POWER RESTORED" with the two new
    `Line` ids (sent live). In the same paragraph's standing-line sentence, add "the blackout line while a blackout is
    running" beside "the breach line when its zone is sealed"; widen the reason before it ("the roll and the breach
    happen at start ...") so it covers a blackout already running when a peer joins; and change "A line that fired
    before a peer joined is not replayed" to "Any other line that fired before a peer joined is not replayed".
  - The offline "Raid events" paragraph (around line 228): add a short "Networked (#457): ..." pointer.
  - "The client's side of the rules", the Interact/`POWER` description (around lines 2184-2188): add a clause saying a
    POWER flip also ends a running blackout on the server, which then sends `BLACKOUT` off (red team F9).
- `test-results/457/**` (evidence).

Out of scope: `project.godot`; the `raid_info` shape; `LairLights` and `StalkerDread`; the surge screech and supply
beacon (#494); the announcement machinery itself (#493, apart from P10's two table entries and its `standing_line()` branch); the minimap's power-switch
display; any client-side blackout timer or prediction; KIA spectators.

## 4. Ordered implementation steps (D1, one worker)

1. Rebase on main after #493 merges. Read #493's merged `NetEvent` constants, `PROTOCOL_VERSION` and announcement line
   table, and fix the numbers for P2 and P9 and the shape for P10. Run `grep -rn "PROTOCOL_VERSION ==" tests/` and note
   every exact pin to relax (P9).
2. `net_event.gd`: add the const, builder and `valid` branch, plus the header entry. Then `NetClient`: add the state,
   signal and `_apply_event` branch. Write the unit parts of the new test first (section 5, U1-U3) and watch them fail,
   then pass.
3. `raid_events.gd`: delete the early return (P1) and extract `show_lights` (P7). Run `tests/test_events.gd`, the
   offline blackout tests, which must stay green.
4. Server wiring (P3-P5): `NetServer.blackout_event`, NetRaid's `blackout_on` handler in `_spawn_events`, and
   `_send_blackout_state` after both `raid_info` sends.
5. Client presentation (P7) and the header comments.
6. `PROTOCOL_VERSION` bump and comment, and every exact version pin on step 1's grep list (P9).
7. P10 line ids (after #493), with a check in the new test.
8. Networked scenarios N1-N9 in `tests/test_net_blackout.gd`; the P12 message edit; design.md.
9. Run the verification in section 6 and commit the evidence under `test-results/457/`.

## 5. New test: `tests/test_net_blackout.gd`

Header in the house style (see `test_net_reconnect.gd`), with `H.arm_watchdog(180.0)`. Seed `NetHarness.SEED`
(4242), `H.start(SEED, true)` (capture on). A is given the presentation (`A.build_hud()`, `A.build_fog()`,
`A.build_presentation()`, as in `test_net_presentation.gd`); B stays bare. `BLACKOUT` below means the constant P2
fixes. Helpers: `_bo_out(id)` counts BLACKOUT events in `S.server.peers[id].outbox` (`[tick, &"event", ev]`, where
`ev[0] == NetEvent.BLACKOUT`), split by `ev[2]`. `_bo_in(raid)` counts them in `raid.client.events`. `_lights(raid)`
is `raid.tint.get_meta("lights")`.

**Counting rule (red team F3).** The outbox keeps only the last `NetServer.OUTBOX_TICKS` (600) ticks, and this flow
can run longer than that, so no phase diffs running totals:

- Each phase first settles at least one tick after the previous phase (`await H.ticks(2)`), so no earlier event shares
  its mark.
- Then, before its trigger, the phase records `var mark := S.server.tick`.
- Outbox counts include only entries whose tick is **at or above** `mark` (`>= mark`), split by `ev[2]`.
- Client `events` counts use the same mark, comparing the event's own tick (`ev[1] >= mark`).
- Why `>=` (re-check N1): `events.tick` runs before `server.step` raises the tick (`net_raid.gd:1199-1201`,
  `net_server.gd:1170`), and `force()` announces at once. So a forced start edge, and its roll line, carry the very
  tick stored in `mark`.

- **U1 shape (AC1, AC4)**: `NetEvent.blackout(7, true) == [NetEvent.BLACKOUT, 7, true]` and it is `valid`, and so is
  the `false` form. Each of these is refused: `[B, 0]`, `[B, 0, true, 1]`, `[B, 0, 1]`, `[B, 0, 0]`,
  `[B, 0, "on"]`, `[B, 0, null]`, `[B, 1.0, true]`, `[B, 0, Vector2.ZERO]`.
- **U2 client state (AC1 refusal, AC3)**: `var c := NetClient.new(null, null)`. A malformed one, `store_event([B, 0,
  1])`, returns false; `c.blackout` stays false and `events_received == 0`. `store_event(blackout(1, true))` returns
  true, `c.blackout` is true and `blackout_changed` fired once. A repeated `true` does not fire again, and `false`
  fires once and clears it.
- **U3 version (AC4)**: `NetRaid.PROTOCOL_VERSION >=` the number P9 fixes (F2: no exact pin, since #494 will bump
  again). N9 proves the bump.
- **N1 baseline (AC3)**: A's lights are all visible; `A.ambience.blackout`, `A.client.blackout` and
  `B.client.blackout` are all false; `A.events == null` and `B.events == null` (no client RaidEvents). After
  `H.ticks(60)` nothing has changed.
- **N2 start (AC1, AC2)**: call `S.events.force(RaidEvents.Kind.BLACKOUT)`, then wait for `A.client.blackout and
  B.client.blackout`. `S.events.blackout_left > 0`. The outbox of A and of B each holds exactly one BLACKOUT, `true`,
  and each client's `events` holds exactly one. Every one of A's lights is hidden and `A.ambience.blackout` is true.
- **N3 no duplicate (AC1, P4)**: call `S.events.force(BLACKOUT)` again mid-blackout and wait 10 ticks. N3 counts from **N2's** mark
  (`>=`): still exactly one `true` per peer in the outbox (from N3's own mark it would be zero).
- **N4 the client cannot end it (AC3)**: A's server avatar is away from the switch (fixture: `not
  sw.overlaps_body(avatar)`). `A.send_raid_intent({"action": RaidIntents.POWER})`, then wait for the REACH rejection
  (`raid_rejected[REACH]` +1) and 30 more ticks. `S.events.blackout_left > 0`, `A.client.blackout` is still true and
  A's lights are still hidden.
- **N5 late joiner (AC2)**: C logs in (`dev_login "t_c"`, the `_login` helper pattern from `test_net_reconnect.gd`).
  Wait for `C.client != null`, then wait (at most 10 ticks) for `C.client.blackout`. The outbox of C holds exactly one
  `true`, sent at or after its `raid_info` entry. After `C.build_hud()`, `C.build_fog()` and `C.build_presentation()`,
  every one of C's lights is hidden and `C.ambience.blackout` is true.
- **N6 reconnect (AC2, P5)**: B drops (`B.multiplayer.multiplayer_peer.close()`, then wait for
  `_peer(b_id).disconnected`). B2 logs in as `t_b`, and the wait covers the reattach (`not disconnected`, `B2.my_id
  == b_id`). Then wait for `B2.client.blackout`. `b_id`'s outbox holds one `true` at or after the reattach's
  `raid_info` entry (F7: the send names the entity id).
- **N6b held across an edge (P3, F6)**: B2 drops again (wait for `disconnected`). It stays held through N7's edge and
  reattaches as B3 after it (see N7).
- **N7 end by the power switch (AC1, AC2)**: place A's server avatar at the switch, using the
  `test_net_raid_rules.gd` `scenario_power` fixture (`sw.global_position + Vector2(s * 14, 0)` for s in ±1 until
  `sw.overlaps_body`). Then `A.send_raid_intent(POWER)` and wait for `sw.is_on` and `not A.client.blackout`.
  `S.events.blackout_left == 0`. The outbox of A and of C (the live peers) each holds exactly one `false` at or after
  (`>=`) the phase mark, and the held `b_id` holds none. A's and C's lights are all visible again, and `ambience.blackout` is
  false on both. Then B3 logs in as `t_b` and reattaches, still inside the window. `B3.client.blackout` is false and
  `B3.client.events` holds no BLACKOUT: a peer held across the end gets no stale `true` (F6).
- **N8 natural end (AC1, AC2)**: take a mark, call `force(BLACKOUT)` again and wait for A, C and B3 to go dark (one
  `true` each at or after (`>=`) the mark). Take a new mark, set `S.events.blackout_left = 0.5` and wait for all three
  to turn light: exactly one `false` each at or after (`>=`) that mark, and A's lights are visible.
- **N9 stale client refused (P9)**: a branch with `hello_version = PROTOCOL_VERSION - 1` is refused (no peer, no
  avatar, no `raid_info`), following the `test_net_presentation.gd` protocol-12 pattern.
- **N10 malformed on the wire (AC1, F8)**: `S._send(c_id, &"event", [NetEvent.BLACKOUT, S.server.tick, 1])`. C
  refuses it and disconnects: the server sees C's peer `disconnected`, or C's multiplayer peer closes. This follows
  #493's pattern (`test_net_announce.gd` ~236). It runs last, because it ends C.
- **(P10, after #493)**: `force()` also announces the roll line "EVENT: Blackout" (`raid_events.gd:192-193`), and #493
  sends that live. Each ANNOUNCE check runs at a fixed point, because later phases send more lines to the same clients
  (N8's re-force reaches C and B3 too):
  - **End of N2, before N3** (whose second `force` repeats both lines), counting from N2's mark (`>=`): each live
    client got exactly the roll id and the blackout line id.
  - **End of N5, before N6**: C's ANNOUNCE list `==` [the blackout trigger line id] (its standing line on first entry
    mid-blackout), not ROLL_BLACKOUT.
  - **End of N6, before N6b**: B2 (a reattach) got no ANNOUNCE.
  - **End of N7**: each live client got exactly one POWER RESTORED id, counting from N7's mark; B3, checked right
    after its reattach and before N8, got no ANNOUNCE.
  - **Unit** (offline `RaidEvents.new()`, no network): straight after `force(BLACKOUT)`, `standing_line()` is
    ROLL_BLACKOUT (`force` does not set `blackout_left`); after `tick(0.1)` (any delta below `BLACKOUT_TIME`), it is
    the blackout trigger line id; after `restore_power()`, it is ROLL_BLACKOUT again. `free()` the node afterwards, as
    #493's `test_text_table` does.
  - No `push_error` or `SCRIPT ERROR` in the run's output.

Fixture cleanup: `H.cleanup()` at the end (free the branches, wipe `user://test_net_harness_profiles`), as every
harness test does.

## 6. Verification map

Run surface: **local only**. Evidence: clear `test-results/` first, then save each check's captured output to
`test-results/457/<check>/output.txt` and commit it on the feature branch. Real dependencies: Godot 4.6 headless and
real ENet on 127.0.0.1 (the harness). No external fixtures.

| Criterion | Check (command or action) | Expected | Evidence | Earliest checkpoint | Invalidated by |
|---|---|---|---|---|---|
| D1 build | `godot --headless --path . --import --quit` | exit 0, no `SCRIPT ERROR`/`Parse Error` | `test-results/457/build/` | first, and after every script edit | any `.gd` change |
| AC1, AC4 (shape, refusal) | `godot --headless --path . -s tests/test_net_blackout.gd`: U1, U2, N10 (the disconnect on the wire) | PASS lines, 0 failed | `test-results/457/net_blackout/` | step 2 | `net_event.gd`, `net_client.gd` |
| AC1 (one per edge, every live client) | the same run: N2, N3, N7, N8 (outbox and client counts) | exactly one per edge per live peer | the same | step 8 | `net_raid.gd`, `net_server.gd`, `raid_events.gd` |
| AC2 (apply, late join, reconnect) | the same run: N2, N5, N6, N6b and N7 (B3), N8 | lights hidden or visible and `ambience.blackout` follow the server; C and B2 start dark | the same | step 8 | `net_raid.gd` presentation, `net_client.gd`, `raid_events.gd` `show_lights` |
| AC3 (client never on its own) | the same run: N1, N4, U2; review: no client writer of `blackout` except `_apply_event` (`grep -n "blackout" scripts/net/net_client.gd scripts/net/net_raid.gd`) | no change without the server's event | the same, plus the grep output in `test-results/457/grep/` | step 8 | any client code change |
| AC4 version bump | U3 and N9 | the version is at least the P9 number (U3); a hello with that number minus 1 is refused (N9 proves the bump) | `test-results/457/net_blackout/` | step 6 | the `PROTOCOL_VERSION` line |
| AC5 | `godot --headless --path . -s tests/test_net_events.gd` | PASS, 0 failed | `test-results/457/net_events/` | step 4 (the server wiring) | `raid_events.gd`, `net_raid.gd`, `net_server.gd` |
| Offline unchanged (P1, P7 refactor) | `godot --headless --path . -s tests/test_events.gd` | PASS | `test-results/457/events/` | step 3 | `raid_events.gd` |
| P12, P9 and P10 updated tests | `-s tests/test_net_presentation.gd`, `-s tests/test_net_attachments.gd`, `-s tests/test_net_announce.gd` (#493's), `-s tests/test_net_reconnect.gd` (P5 edits `_reattach`) | PASS | `test-results/457/<name>/` | step 8 | `net_raid.gd`; those test files |
| Flake hunt (testing.md: before a PR touching a test) | `bash tests/flake_hunt.sh net_blackout 10` | `net_blackout: 0/10 failed` | `test-results/457/flake_hunt/` | after step 8 | the new test, `net_raid.gd` |
| D1 suite | `bash tests/run_all.sh` | exit 0 | `test-results/457/run_all/` | integrated head before the PR | anything |
| D1 smoke | `godot --headless --path . --quit-after 300` | exit 0, no script errors | `test-results/457/smoke/` | integrated head before the PR | anything |
| D2 design.md | `grep -n "BLACKOUT\|blackout" docs/design.md` shows the Ambience note without the blackout, the N11 bullet, the protocol entry, the D3 paragraph, and the ANNOUNCE line list naming the blackout and POWER RESTORED ids; review | as in section 3 | `test-results/457/grep/` | step 8 | design.md edits |
| D4 server authority | aggregate review: no new client-to-server message; `NetIntent` unchanged (`git diff --stat` shows no `net_intent.gd` or `net_input.gd`) | none | PR review record | review | any client change |
| D5 debug gating | aggregate review: no new input or HUD hint; `force` is called only from tests | none | PR review record | review | any input or HUD change |

Human gate (optional, the owner's call at human review, not required before the PR):

- **Prerequisite**: a debug build. Server: `godot --headless --path . -- --server --seed 139 --allow-dev-login
  --net-raid-duration 600` (seed 139 rolls a blackout at about 183 s, candidate evidence E1). Two windowed clients:
  `godot --path . -- --connect 127.0.0.1 --dev-login p1` and `... --dev-login p2`. The names must differ, or the
  second is refused `in_use` (red team F4).
- **Action**: wait about 3 minutes in the raid.
- **Expected**: both clients' emergency lights go out at the same moment and the drone drops. One player flips the
  power switch, and both clients' lights come back.
- **Post-check**: the server log shows no `malformed` and no `SCRIPT ERROR`.

## 7. Candidate evidence gathered during planning

- **E1 blackout seeds.** A throwaway script (scratchpad, not committed) loops seeds 1-199 with
  `RaidEvents.roll(s) == Kind.BLACKOUT` and `trigger_time(s, BLACKOUT, 600)`. Result: 6@216s, 39@410s, 52@202s,
  67@335s, 69@301s, 87@447s, 108@411s, 131@458s, **139@183s**, 142@329s, 147@347s, 156@217s, 174@445s, 175@371s.
  `roll(4242) == NONE`. Environment: Godot 4.6.2, the main checkout @ 59bf0f9, whose `scripts/raid/raid_events.gd` is
  identical to fbf54f2 (`git diff --stat 59bf0f9 origin/main -- scripts/raid/raid_events.gd` is empty). Invalidated
  by: any change to `RaidEvents.roll`, `trigger_time`, `_rng` or the `BLACKOUT_*` constants.
- **E2 no existing net test sees a server blackout.** `grep` of `tests/test_net*.gd` and `tests/net_harness.gd`: every
  networked test starts seed 4242 (NONE) or `test_net_events.gd`'s 4, 9, 12 (breach) and 10 (supply). No test calls
  `force(` with `BLACKOUT` on a server, and the only `blackout` assertion is `test_net_presentation.gd:196` (seed
  4242). Environment: fbf54f2. Invalidated by: a new test, or a changed seed, that runs a networked blackout seed past
  180 s or forces one.
- **E3 the server never starts a blackout today.** `raid_events.gd:228-229` on fbf54f2. Invalidated by: any edit to
  `_trigger`.

## 8. Repository considerations (planning.md)

- **Server authority (Atlas recommendation)**: met by P1, P3, P5 and P8. The server decides the start and end, and the
  client only presents. The POWER intent is unchanged and already validated (reach, sight, state).
- **Gameplay or design decision change (confirmed team policy)**: design.md is updated in the same PR (section 3).
- **project.godot HOT_FILE**: untouched.
- **Conflict risk**: `net_event.gd`, `net_raid.gd`, `net_client.gd` and design.md are shared with #493 and #494. The
  start gate is in the header, and P2, P9 and P10 take whatever numbers and table #493 leaves.
- **Debug gating**: nothing new to gate (D5).
- Inventory and save data are not touched.

## 9. Execution structure

One deliverable, D1, for one worker (Sonnet is enough: the shapes and wiring above are fixed, and P10 is the only part
that depends on #493's merged code). It runs in a worktree at `.claude/worktrees/457/derelict` on branch
`feat/issue-457-net-blackout` from main after #493. The frontier orchestrator does review and verification (two axes:
correctness, and contract against this plan), then opens one PR with `gh pr create --base main --head
feat/issue-457-net-blackout`.

## 10. Revision history

- **Rev 1**: red-teamed. REVISE, with F1 blocking and F2-F9 non-blocking.
- **Rev 2** folds in all nine:
  - **F1** (blocking): P9 now relaxes every exact `PROTOCOL_VERSION ==` pin that a step-1 grep finds, #493's
    `tests/test_net_announce.gd` included. That file is in scope for P9 and P10.
  - **F2**: U3 is `>=`.
  - **F3**: outbox and client counts use per-phase tick marks, because the outbox keeps only `OUTBOX_TICKS` (600)
    ticks.
  - **F4**: the human-gate commands add `--allow-dev-login` and two distinct `--dev-login` names.
  - **F5**: P10's fallback guarantees no error and no ANNOUNCE for either text. The P10 check counts the roll line and
    runs before N3.
  - **F6**: new N6b. A peer held across an edge reattaches (B3) and gets no stale state.
  - **F7**: P5 names the entity id (`p.id`) in `_reattach`, and N6 asserts the outbox record.
  - **F8**: new N10. A malformed BLACKOUT on the wire disconnects the client.
  - **F9**: design.md's Interact/POWER description gets the blackout clause.
- **Rev 3**: the rev-2 re-check found F1-F9 resolved and returned REVISE for one new problem the F3 fix introduced.
  Both of its findings are applied as prescribed:
  - **N1** (blocking): mark counts are now `>= mark` (a forced start edge carries the mark's tick), with at least one
    settling tick between phases.
  - **N2**: step 6 and the AC4 row no longer refer to the old exact pin.
  - P10's announcement lines were approved by schans2 (2026-11-21), so the fallback is removed from P10 and the P10
    check.
  - schans2 approved a third red-team cycle (2026-11-21) to re-check rev 3.
- **Rev 4**: the third red-team round returned **PASS** (N1 and N2 confirmed against the code; no blocking findings).
  Its four non-blocking findings are applied:
  - **W1**: N7, N8 and the P10 check say `>=` (at or after) the mark, matching the counting rule.
  - **W2**: P10 and its check now expect #493's first-entry standing roll line (ROLL_BLACKOUT) for C, no trigger
    line, and no ANNOUNCE for reattaches. `standing_line()` stays unchanged. (Superseded by rev 5.)
  - **W3**: section 3 and the D2 row cover #493's ANNOUNCE sentence in design.md and the `Line` enum comment.
  - **W4**: N3 counts from N2's mark.
- **Rev 5** (schans2's decision on W2, 2026-11-21): the blackout matches the breach. `standing_line()` returns the
  blackout trigger line while a blackout is running, so a mid-blackout first entry is told it; P10, its checks
  (including a new offline unit check) and the design.md standing-line sentence are updated.
- **Rev 6**: a narrow red-team check of the rev-5 diff (requested by schans2) returned **PASS**, with no blocking
  findings, and confirmed the branch is correct in every blackout state and that no existing #493 test breaks. Its
  five non-blocking findings are applied:
  - **W1**: each ANNOUNCE check now runs at a fixed point (end of N2, N5, N6, N7), since C and B3 receive N8's
    lines too.
  - **W2**: the unit check states `tick(0.1)`, checks the value straight after `force`, and frees the node.
  - **W3**: the design.md edit also widens the standing-line reason and makes "not replayed" read "any other line".
  - **W4**: P5's reason, the `standing_line()` doc comment and the `_send_line` comment are updated.
  - **W5**: this history and the status line.
