#509 evidence. Real Godot user dir was only listed (real-home-userdata-listing.txt), never modified.
repro-net-run1/2: test_net.gd twice under one empty temp HOME: both pass (state from its own run is not the cause).
repro-net-dirty: test_net.gd under a temp HOME seeded with a COPY of the real user dir: fails (3 FAIL lines).
bisect-*: leftover user://server_profiles/dev_fr_hunter_*.json / dev_fr_victim_*.json (test_net_full_raid_processes leftovers) trigger it.
repro-double-slash-home / full-suite-run1,2: HOME containing "//" (macOS TMPDIR ends in "/") fails test_net_raid_rules; fixed by stripping the trailing "/".
full-suite-after-fix + dirtyC-*-final.sha: final run, HOME=dirty copy, ALL PASSED (124 files), dirty home checksums identical.
signal-test: TERM mid-run exits 143, temp dir removed, child stopped.
