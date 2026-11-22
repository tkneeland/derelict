#!/usr/bin/env bash
# Tests run_all.sh -j N (#501) against tests/fixtures/run_all/ (RUN_ALL_TESTS_DIR) with a stub godot (RUN_ALL_GODOT):
# serial and -j 2 give the same summary, output order and exit code (timings stripped); parallel files get distinct
# private HOMEs that are removed afterwards; a bad -j is a usage error; a failed import stops the run.
cd "$(dirname "$0")/.." || exit 1
t=$(mktemp -d "${TMPDIR:-/tmp}/derelict-rap.XXXXXX") || exit 1
t=${t%/}
trap 'rm -rf "$t"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }

printf '#!/bin/sh\nexit 0\n' >"$t/godot_ok"
printf '#!/bin/sh\necho import boom\nexit 1\n' >"$t/godot_bad"
chmod +x "$t/godot_ok" "$t/godot_bad"
export RUN_ALL_TESTS_DIR=tests/fixtures/run_all RUN_ALL_GODOT="$t/godot_ok"

norm() { sed -E 's/\([0-9]+s\)//; /^slowest 5:/,/^=== import ===/{/^=== import ===/!d;}' "$1"; }

: >"$t/log1"; RUN_ALL_FIXTURE_LOG="$t/log1" bash tests/run_all.sh >"$t/s.txt" 2>&1; rc_s=$?
: >"$t/log2"; RUN_ALL_FIXTURE_LOG="$t/log2" bash tests/run_all.sh -j 2 >"$t/p.txt" 2>&1; rc_p=$?
: >"$t/log3"; RUN_ALL_FIXTURE_LOG="$t/log3" RUN_ALL_JOBS=3 bash tests/run_all.sh >"$t/e.txt" 2>&1; rc_e=$?

[ "$rc_s" = 1 ] || bad "serial exit code $rc_s, want 1"
[ "$rc_p" = "$rc_s" ] || bad "-j 2 exit code $rc_p differs from serial $rc_s"
[ "$rc_e" = "$rc_s" ] || bad "RUN_ALL_JOBS=3 exit code $rc_e differs from serial $rc_s"
norm "$t/s.txt" >"$t/s.n"; norm "$t/p.txt" >"$t/p.n"; norm "$t/e.txt" >"$t/e.n"
cmp -s "$t/s.n" "$t/p.n" || { bad "-j 2 output differs from serial"; diff "$t/s.n" "$t/p.n"; }
cmp -s "$t/s.n" "$t/e.n" || { bad "RUN_ALL_JOBS=3 output differs from serial"; diff "$t/s.n" "$t/e.n"; }
grep -q '^PASS tests/fixtures/run_all/test_a_pass.sh' "$t/p.txt" || bad "pass fixture not reported PASS"
grep -q '^FAIL tests/fixtures/run_all/test_b_fail.sh' "$t/p.txt" || bad "fail fixture not reported FAIL"
grep -q 'exited with code 3' "$t/p.txt" || bad "silent non-zero exit not reported"
grep -q '^TESTS FAILED' "$t/p.txt" || bad "no TESTS FAILED line"

# the file order in the output is sorted: a, b, c
order=$(grep '^=== tests/' "$t/p.txt" | tr '\n' ' ')
[ "$order" = "=== tests/fixtures/run_all/test_a_pass.sh === === tests/fixtures/run_all/test_b_fail.sh === === tests/fixtures/run_all/test_c_silent.sh === " ] || bad "output order: $order"

# private homes: parallel files see distinct HOMEs, all gone afterwards; serial shares one
[ "$(sort -u "$t/log2" | wc -l | tr -d ' ')" = 3 ] || bad "-j 2 files did not get 3 distinct HOMEs: $(cat "$t/log2")"
[ "$(sort -u "$t/log1" | wc -l | tr -d ' ')" = 1 ] || bad "serial files should share one HOME"
while read -r h; do [ -e "$h" ] && bad "temp HOME $h left behind"; done <"$t/log2"


# usage errors and a failing import
bash tests/run_all.sh -j 0 >"$t/u.txt" 2>&1; [ $? = 2 ] || bad "-j 0 should exit 2"
bash tests/run_all.sh -j >"$t/u.txt" 2>&1; [ $? = 2 ] || bad "bare -j should exit 2"
RUN_ALL_GODOT="$t/godot_bad" bash tests/run_all.sh -j 2 >"$t/i.txt" 2>&1; rc=$?
[ "$rc" = 1 ] || bad "failed import should exit 1, got $rc"
grep -q 'import failed; no tests run' "$t/i.txt" || bad "failed import did not stop the run"
grep -q '^=== tests/fixtures' "$t/i.txt" && bad "tests ran after a failed import"

# --list unchanged by -j
[ "$(bash tests/run_all.sh --list)" = "$(bash tests/run_all.sh -j 4 --list)" ] || bad "--list differs with -j"

[ "$fail" = 0 ] && echo "test_run_all_parallel: ok"
exit $fail
