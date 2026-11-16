# #274 acceptance evidence (all from `bash tools/agents/tests/pace.sh`, output in pace.txt: 91 passed, 0 failed)

| Criterion | Proof in tests/pace.sh |
|---|---|
| AHEAD / ON_PACE / BEHIND at several window points | sections 1-3 (early, mid, late, edges), 4 (no window / ended window = BEHIND) |
| Weekly cap overrides the 5h pace | section 5 (used7 over elapsed7+5, MIN_WEEKLY_REMAINING_FOR_TICKETS, unknown weekly) |
| Missing or stale snapshot is ON_PACE | section 6 (missing, garbage, 2h stale, no rate_limits) |
| r5=1970 with a real weekly % does not trigger the ASK | section 14 |
| Log, window close, tuning bounds and one-knob rule, pruning, report table | sections 9, 10, 11, 12 |
| No code path invokes claude | section 15 (static scan + runtime shim) |
| Beacon carries pace= and the last window | section 13 |
| Existing hive tests pass | all.txt in ../hive-pace-agents-tests (Git Bash, exit 0); Godot suite in ../hive-pace-godot-suite (exit 0) |
