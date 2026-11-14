#175 raid freezes: reproduction attempt and hitch-log instrumentation.
Machine: Windows 11, NVIDIA T1200 Laptop GPU, GL Compatibility (OpenGL 3.3), Godot 4.6.2. Other hive workers (#154, #160)
ran Godot processes the whole time, so the machine was never idle. The owner plays on a Mac (AMD Radeon Pro 5300M via
ANGLE/Metal, see test-results/hitch-profile/), which this machine cannot stand in for.

Reproduction (game code at ba23447, the same game code as the owner's b0dbeb3 plus #107 raid events and #193):
  soak-windowed-600s.txt            godot --path . --resolution 1280x720 -s tests/perf_raid.gd -- --seconds=600
                                    35973 frames, max 79.2 ms (the first frame after the raid load), 0 over 100 ms.
                                    Objects ~2570-2620 and nodes ~190-198 for the whole run: no growth, no churn.
                                    Its tail is the shared user://hitches.log over those 10 minutes: 439 lines from OTHER
                                    processes (hive tests), up to 11.7 s, some with "level build / spawn mobs" events and
                                    two with scene=Main (22:05:45), while this game process logged only its load frame.
  soak-windowed-420s-with-suite.txt same harness, 420 s, while the full TEST_CMD suite ran (the owner's playtest setup):
                                    25134 frames, max 62.3 ms, 0 over 100 ms.
  soak-windowed-full-raid.txt       same harness, 1560 s (past the 25 min raid timer), on the instrumented build:
                                    93071 frames, max 155.7 ms, 2 over 100 ms (none over 250 ms), raid ended at 1500 s and
                                    reloaded. Its hitch lines show the new phases on the real raid, e.g. 153 ms =
                                    render 63 + physics 66 + process 24 while other test runs loaded the machine. The
                                    raid-load frame reads physics=568: in a `-s` harness the load runs in a coroutine that
                                    resumed before HitchWatch connected (documented in hitch_logger.gd).
  Result: the ~5 s freeze did NOT reproduce here, idle or under suite load. No gameplay fix is shipped.

What the evidence does show: the hitch log the issue relied on is shared by every Godot process of the project
(user:// is per project name, not per checkout), and headless tests on a busy machine write 1-15 s "frames" into it:
  suite-tagged-hitch-lines.txt      every line this branch's test processes wrote, tagged with the new run= field,
                                    with a per-test summary (test_boss 15.7 s, test_chunks 15.5 s, test_vault 8.0 s ...).
                                    Tests turn the debug gate on, so their lines carry level-build / spawn / profile-save
                                    events, the same shape as the owner's lines. Which process wrote the owner's 8 lines
                                    cannot be told from the old format (no pid, no run mode).

Instrumentation (scripts/debug/hitch_logger.gd), proven by tests/test_hitch.gd:
  test_hitch-red-before-headless.txt   new test vs the original logger: 5 checks fail (no run tag, no monitors, test runs
                                       write the player's log, no phases).
  test_hitch-green-after-headless.txt  all pass; 150 ms stalls injected in process and physics land in that phase.
  test_hitch-green-after-windowed.txt  all pass; also render and os (draw signals exist only with a window).
  suite.txt                            full TEST_CMD on the final commit.

Next playtest: a freeze line now reads e.g.
  <time> frame=5400.0ms scene=Main run=1234:game phases=[process=.. render=.. os=.. physics=..] mon=[...] events=[...]
run=...:game confirms it was the game; the largest phase says whether the main thread was in scripts (process), the
GPU driver / swap / shader compile (render), OS events, input, joypads, audio update or pacing (os), or physics.
