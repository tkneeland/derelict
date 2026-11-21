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
# Word arguments filter the files by substring of their path (any word matches; `bash tests/run_all.sh hud battery`, also
# with --list). A filter that matches no file prints a message and exits 2. The import always runs (#503).
# Each PASS/FAIL summary line ends with the file's wall time, e.g. "(12s)", and a "slowest 5" list follows the summary.
# Not parallel on purpose: the tests share user://.
# The whole run (import included) gets its own throwaway HOME / XDG_DATA_HOME / APPDATA under the temp dir, so user://
# (Godot's app_userdata dir) starts empty and never reads or writes the developer's own: stale leftovers there, e.g.
# user://server_profiles/dev_fr_*.json from test_net_full_raid_processes, used to fail tests/test_net.gd (#509). Removed
# on exit. The import cache lives in the project's .godot/, not HOME, so the fresh HOME costs no re-import.
# INT/TERM stops the in-flight godot/bash child, removes the temp dir and exits 130/143.

cd "$(dirname "$0")/.." || exit 1

list_only=0
filters=""
for a in "$@"; do
  case "$a" in
    --list) list_only=1 ;;
    -*) echo "run_all.sh: unknown option $a (usage: run_all.sh [--list] [name-substring...])"; exit 2 ;;
    *) filters="$filters $a" ;;
  esac
done

# The test files, one per line, sorted, narrowed to those whose path contains any filter word. Computed here, not by
# re-running "$0", so it works from any start directory.
list_tests() {
  for f in tests/test_*.gd tests/test_*.sh; do
    [ -f "$f" ] || continue
    if [ -z "$filters" ]; then echo "$f"; continue; fi
    for w in $filters; do
      case "$f" in *"$w"*) echo "$f"; break ;; esac
    done
  done | LC_ALL=C sort
}

# a filter that matches nothing is a usage error, not a vacuous pass
if [ -n "$filters" ] && [ -z "$(list_tests)" ]; then
  echo "run_all.sh: no test file matches filter:$filters (see: bash tests/run_all.sh --list)"
  exit 2
fi

if [ "$list_only" = 1 ]; then list_tests; exit 0; fi

tmp=${TMPDIR:-/tmp}
tmp=${tmp%/} # macOS TMPDIR ends in "/": a "//" in HOME breaks user:// path handling (test_net_raid_rules saw 0 saved profiles, #509)
out=$(mktemp -d "$tmp/derelict-tests.XXXXXX") || exit 1
trap 'rm -rf "$out"' EXIT

mkdir -p "$out/home/.local/share" "$out/home/AppData" || exit 1
export HOME="$out/home" XDG_DATA_HOME="$out/home/.local/share" APPDATA="$out/home/AppData"

cpid="" # the in-flight child, so INT/TERM can stop it (bash only runs a trap between foreground commands, hence run_step)
# on_signal <exit-code>: TERM the child, KILL it if it lingers (about 3 s), then exit (the EXIT trap removes $out).
# Repeat INT/TERM are ignored meanwhile. Never signals the process group: the caller's own processes may share it.
on_signal() {
  trap '' INT TERM
  local tries=0
  if [ -n "$cpid" ]; then
    kill -TERM "$cpid" 2>/dev/null
    while kill -0 "$cpid" 2>/dev/null && [ "$tries" -le 15 ]; do tries=$((tries + 1)); sleep 0.2; done
    kill -KILL "$cpid" 2>/dev/null
  fi
  exit "$1"
}
trap 'on_signal 130' INT
trap 'on_signal 143' TERM

# run_step <output-file> <command...>: run one step with stdin closed and stdout+stderr in the file; returns its exit code
run_step() {
  local o=$1 rc
  shift
  "$@" </dev/null >"$o" 2>&1 &
  cpid=$!
  wait "$cpid"
  rc=$?
  cpid=""
  return $rc
}

bad_pattern='SCRIPT ERROR|Parse Error|FAIL:'
status=0
summary=""
times="" # "<seconds> <file>" per test file, for the slowest-5 list

# check <label> <output-file> <exit-code> <seconds>: record PASS/FAIL (with wall time) for one step
check() {
  if [ "$3" -ne 0 ] && ! grep -qE "$bad_pattern" "$2"; then # a crash, signal or quit(1) that printed nothing (#358)
    echo "FAIL: $1 exited with code $3 and printed no FAIL:/SCRIPT ERROR line (crash, signal or silent quit)" >>"$2"
  fi
  if [ "$3" -ne 0 ] || grep -qE "$bad_pattern" "$2"; then
    summary="${summary}FAIL $1 ($4s)
"
    status=1
  else
    summary="${summary}PASS $1 ($4s)
"
  fi
}

t0=$SECONDS
run_step "$out/import.txt" godot --headless --path . --import --quit
rc=$?
check "import" "$out/import.txt" $rc $((SECONDS - t0))
if [ "$status" -ne 0 ]; then # a failed import leaves a stale class cache: every test after it would mislead
  printf '%s' "$summary"; echo "TESTS FAILED (import failed; no tests run)"
  echo "=== import ==="; cat "$out/import.txt"
  exit 1
fi

# #504: files proven 5/5 green under `godot --fixed-fps 60`, which steps every frame by 1/60 s as fast as the CPU allows instead
# of waiting real time (a 5 s frame loop took 5 s). Opt-in only: tests that touch real sockets/processes (test_net_*) are
# timing-dependent and stay on real time. Add a file only after `FLAKE_HUNT_GODOT` with a --fixed-fps wrapper passes it 5 times.
fixed_fps_tests="
  tests/test_vent_moth.gd tests/test_spitter.gd tests/test_boss.gd tests/test_fog.gd tests/test_meds.gd
  tests/test_stalker.gd tests/test_brute.gd tests/test_crawler.gd tests/test_mob_targets.gd
  tests/test_combat_trace.gd tests/test_mob.gd tests/test_quick_keys.gd tests/test_sfx.gd tests/test_chunks.gd
  tests/test_vault.gd tests/test_scav.gd tests/test_guns.gd tests/test_doors.gd tests/test_player.gd
  tests/test_pad.gd tests/test_move_trace.gd tests/test_grenades.gd tests/test_swarm.gd tests/test_level.gd
  tests/test_battery.gd
"
fixed_fps_tests=" $(echo $fixed_fps_tests) " # one line, space-delimited, for the match below
files=$(list_tests)
if [ -z "$files" ]; then # zero tests is never a pass: the gate must not go green vacuously
  echo "TESTS FAILED (no tests/test_*.gd or tests/test_*.sh found from $(pwd))"
  exit 1
fi
n=0
for f in $files; do
  n=$((n + 1))
  t0=$SECONDS
  case "$f" in
    *.sh) run_step "$out/$n.txt" bash "$f" ;;
    *)
      fps=""
      case "$fixed_fps_tests" in *" $f "*) fps="--fixed-fps 60" ;; esac
      run_step "$out/$n.txt" godot --headless --path . $fps -s "$f" ;;
  esac
  rc=$?
  dt=$((SECONDS - t0))
  check "$f" "$out/$n.txt" $rc $dt
  times="${times}${dt} $f
"
done

printf '%s' "$summary"
if [ "$status" -eq 0 ]; then echo "ALL PASSED ($n test files)"; else echo "TESTS FAILED"; fi
echo "slowest 5:"
printf '%s' "$times" | LC_ALL=C sort -k1,1nr -k2 | head -5 | while read -r secs name; do echo "  ${secs}s $name"; done

echo "=== import ==="
cat "$out/import.txt"
n=0
for f in $files; do
  n=$((n + 1))
  echo "=== $f ==="
  cat "$out/$n.txt"
done

exit $status
