#!/usr/bin/env bash
# Flake hunt: repeat one headless test file N times (optionally under parallel load) and report the failure rate.
#   bash tests/flake_hunt.sh <test_name> [runs] [parallel_load]
#   e.g. bash tests/flake_hunt.sh durability 30 4
# Runs `godot --headless --path . -s tests/test_<name>.gd` `runs` times (default 20). With parallel_load > 1 it
# runs that many copies at once to simulate a loaded machine; each copy counts as a run, `runs` is the total.
# Same failure rule as tests/run_all.sh: non-zero exit OR any "SCRIPT ERROR|Parse Error|FAIL:" line.
# Prints "<name>: <failed>/<runs> failed" plus the first distinct FAIL: lines. Exit 0 only if every run passed,
# 1 if any failed, 2 on bad usage / unknown test. Import runs once up front. Keeps a rolling pool of `load` runs
# in flight; for the first failed run with no FAIL: line (crash) it prints the last 15 lines of that run's output. Portable bash (3.2, Git Bash).
# Not picked up by run_all.sh (it only runs tests/test_*.gd).

cd "$(dirname "$0")/.." || exit 1

usage() { echo "usage: bash tests/flake_hunt.sh <test_name> [runs=20] [parallel_load=1]  (e.g. durability 30 4)" >&2; exit 2; }

name=$1
runs=${2:-20}
load=${3:-1}
[ -n "$name" ] || usage
case "$runs" in ''|*[!0-9]*) usage ;; esac
case "$load" in ''|*[!0-9]*) usage ;; esac
[ "$runs" -ge 1 ] && [ "$load" -ge 1 ] || usage
name=${name#test_}; name=${name%.gd}
case "$name" in */*|*..*|'') usage ;; esac
file="tests/test_$name.gd"
if [ ! -f "$file" ]; then echo "flake_hunt: no such test file: $file" >&2; usage; fi

out=$(mktemp -d "${TMPDIR:-/tmp}/derelict-flake.XXXXXX") || exit 1
trap 'rm -rf "$out"' EXIT

bad_pattern='SCRIPT ERROR|Parse Error|FAIL:'

godot --headless --path . --import --quit </dev/null >"$out/import.txt" 2>&1
if [ $? -ne 0 ] || grep -qE "$bad_pattern" "$out/import.txt"; then
  echo "flake_hunt: import failed"; cat "$out/import.txt"; exit 1
fi

# run_one <index>: write the run's output and a .rc file holding its exit code
run_one() {
  godot --headless --path . -s "$file" </dev/null >"$out/$1.txt" 2>&1
  echo $? >"$out/$1.rc"
}

# Rolling pool: keep `load` runs in flight, starting a new one as each finishes (a run is done once its .rc exists).
i=0
active=""
while [ "$i" -lt "$runs" ] || [ -n "$active" ]; do
  still=""
  count=0
  for a in $active; do
    if [ ! -f "$out/$a.rc" ]; then still="$still $a"; count=$((count + 1)); fi
  done
  active=$still
  while [ "$count" -lt "$load" ] && [ "$i" -lt "$runs" ]; do
    i=$((i + 1)); count=$((count + 1))
    run_one "$i" &
    active="$active $i"
  done
  [ -n "$active" ] && sleep 0.2
done
wait

failed=0
first_tail=""
n=1
: >"$out/fails.txt"
while [ "$n" -le "$runs" ]; do
  rc=$(cat "$out/$n.rc" 2>/dev/null || echo 1)
  if [ "$rc" -ne 0 ] || grep -qE "$bad_pattern" "$out/$n.txt"; then
    failed=$((failed + 1))
    grep -E "$bad_pattern" "$out/$n.txt" >>"$out/fails.txt"
    [ "$rc" -ne 0 ] && echo "(exit code $rc)" >>"$out/fails.txt"
    # a failed run with no FAIL: line (crash, non-zero exit): remember the first one's output tail
    if [ -z "$first_tail" ] && ! grep -q 'FAIL:' "$out/$n.txt"; then first_tail=$n; fi
  fi
  n=$((n + 1))
done

echo "$name: $failed/$runs failed"
if [ "$failed" -gt 0 ]; then
  echo "first distinct failures:"
  awk '!seen[$0]++' "$out/fails.txt" | head -10
  if [ -n "$first_tail" ]; then
    echo "last 15 lines of run $first_tail output (failed without a FAIL: line):"
    tail -n 15 "$out/$first_tail.txt"
  fi
  exit 1
fi
exit 0
