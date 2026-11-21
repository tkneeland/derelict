#509 evidence. The real Godot user dir was only listed and copied into temp HOMEs, never modified. The machine-local listing is not committed.
repro-net-run1/2: test_net.gd twice under one empty temp HOME: both pass (state from its own run is not the cause).
repro-net-dirty: test_net.gd under a temp HOME seeded with a COPY of the real user dir: fails (3 FAIL lines).
bisect-*: leftover user://server_profiles/dev_fr_hunter_*.json / dev_fr_victim_*.json (test_net_full_raid_processes leftovers) trigger it (follow-up: #512).
repro-double-slash-home: HOME containing "//" (macOS TMPDIR ends in "/") fails test_net_raid_rules; fixed by stripping the trailing "/". The two full-suite logs of that failure are not committed (800 KB each, same failure).
full-suite-after-fix + dirtyC-*-final.sha: final run, HOME=dirty copy, ALL PASSED (124 files), dirty home checksums identical.
signal-test: TERM mid-run exits 143, temp dir removed, child stopped.
