#!/usr/bin/env bash
# Run the whole headless test suite: one import, then every tests/test_*.gd and tests/test_*.sh in C-locale sorted order.
# Adding a test file needs no other edit (hive.conf's TEST_CMD just calls this script).
#  - Keeps going past a failing file, so one run reports every failure.
#  - A file fails on a non-zero exit OR any "SCRIPT ERROR|Parse Error|FAIL:" line in its output
#    (Godot exits 0 on a parse error, so the output is grepped).
#  - A non-zero exit with none of those lines gets a "FAIL: <file> exited with code N" line appended, so every
#    failing file shows a FAIL: line in the output (#358).
#  - Prints a one-line PASS/FAIL summary per file first, then every file's full output.
#  - A test_*.gd file runs under godot; a test_*.sh file runs under bash (same PASS/FAIL rule).
#  - Only test_*.gd and test_*.sh run: capture_*.gd, perf_*.gd and other manual scripts are never picked up.
# Portable bash: Git Bash on Windows, macOS, Linux. Exit 0 = all passed, 1 = anything failed.
# `bash tests/run_all.sh --list` prints the files it would run, without running them.
# Not parallel on purpose: the tests share user://.

cd "$(dirname "$0")/.." || exit 1

# The test files, one per line, sorted. Computed here, not by re-running "$0", so it works from any start directory.
list_tests() {
  for f in tests/test_*.gd tests/test_*.sh; do [ -f "$f" ] && echo "$f"; done | LC_ALL=C sort
}

if [ "$1" = "--list" ]; then list_tests; exit 0; fi

out=$(mktemp -d "${TMPDIR:-/tmp}/derelict-tests.XXXXXX") || exit 1
trap 'rm -rf "$out"' EXIT

bad_pattern='SCRIPT ERROR|Parse Error|FAIL:'
status=0
summary=""

# check <label> <output-file> <exit-code>: record PASS/FAIL for one step
check() {
  if [ "$3" -ne 0 ] && ! grep -qE "$bad_pattern" "$2"; then # a crash, signal or quit(1) that printed nothing (#358)
    echo "FAIL: $1 exited with code $3 and printed no FAIL:/SCRIPT ERROR line (crash, signal or silent quit)" >>"$2"
  fi
  if [ "$3" -ne 0 ] || grep -qE "$bad_pattern" "$2"; then
    summary="${summary}FAIL $1
"
    status=1
  else
    summary="${summary}PASS $1
"
  fi
}

godot --headless --path . --import --quit </dev/null >"$out/import.txt" 2>&1
check "import" "$out/import.txt" $?
if [ "$status" -ne 0 ]; then # a failed import leaves a stale class cache: every test after it would mislead
  printf '%s' "$summary"; echo "TESTS FAILED (import failed; no tests run)"
  echo "=== import ==="; cat "$out/import.txt"
  exit 1
fi

files=$(list_tests)
if [ -z "$files" ]; then # zero tests is never a pass: the gate must not go green vacuously
  echo "TESTS FAILED (no tests/test_*.gd or tests/test_*.sh found from $(pwd))"
  exit 1
fi
n=0
for f in $files; do
  n=$((n + 1))
  case "$f" in
    *.sh) bash "$f" </dev/null >"$out/$n.txt" 2>&1 ;;
    *) godot --headless --path . -s "$f" </dev/null >"$out/$n.txt" 2>&1 ;;
  esac
  check "$f" "$out/$n.txt" $?
done

printf '%s' "$summary"
if [ "$status" -eq 0 ]; then echo "ALL PASSED ($n test files)"; else echo "TESTS FAILED"; fi

echo "=== import ==="
cat "$out/import.txt"
n=0
for f in $files; do
  n=$((n + 1))
  echo "=== $f ==="
  cat "$out/$n.txt"
done

exit $status
