#!/usr/bin/env bash
# Tests tests/flake_hunt.sh signal handling and normal completion, using a stand-in for godot (FLAKE_HUNT_GODOT).
# Never runs real Godot. Prints "PASS: <case>" / "FAIL: <case> (<detail>)"; exit 1 if any case failed.
#   bash tests/test_flake_hunt_signals.sh

cd "$(dirname "$0")/.." || exit 1
repo=$(pwd)

work=$(mktemp -d "${TMPDIR:-/tmp}/derelict-fhsig.XXXXXX") || exit 1
mkdir -p "$work/tmp"
pids_file="$work/pids"
: >"$pids_file"

cleanup() {
  local p
  for p in $(cat "$pids_file" 2>/dev/null); do kill -KILL "$p" 2>/dev/null; done
  rm -rf "$work"
}
trap cleanup EXIT

cat >"$work/standin.sh" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do [ "$a" = "--import" ] && exit 0; done
mode=$(cat "$STANDIN_DIR/mode")
case "$mode" in
  sleep) echo $$ >>"$STANDIN_DIR/pids"; exec sleep 30 ;;
  pass) echo "stand-in ok"; exit 0 ;;
  fail) echo "FAIL: stand-in failure"; exit 0 ;;
esac
SH
chmod +x "$work/standin.sh"

status=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 ($2)"; status=1; }

# hunt <args...>: run flake_hunt with the stand-in, capture output to $work/out.txt, set $rc
hunt() {
  STANDIN_DIR="$work" FLAKE_HUNT_GODOT="$work/standin.sh" TMPDIR="$work/tmp" \
    bash "$repo/tests/flake_hunt.sh" shadow_budget "$@" >"$work/out.txt" 2>&1
  rc=$?
}

# signal_case <SIGNAL> <expected-rc>
signal_case() {
  local sig=$1 want=$2 label="$1 mid-hunt" i=0 n p alive
  echo sleep >"$work/mode"
  : >"$pids_file"
  set -m
  STANDIN_DIR="$work" FLAKE_HUNT_GODOT="$work/standin.sh" TMPDIR="$work/tmp" \
    bash "$repo/tests/flake_hunt.sh" shadow_budget 6 3 >"$work/sig_out.txt" 2>&1 &
  local hpid=$!
  set +m
  while [ "$i" -lt 150 ]; do
    n=$(wc -l <"$pids_file" | tr -d ' ')
    [ "$n" -ge 3 ] && break
    sleep 0.1; i=$((i + 1))
  done
  if [ "$n" -lt 3 ]; then
    kill -KILL "$hpid" 2>/dev/null
    fail "$label" "only $n stand-ins started"; return
  fi
  kill -"$sig" "$hpid"
  wait "$hpid"; local got=$?
  [ "$got" -eq "$want" ] && pass "$label exits $want" || fail "$label exits $want" "got $got"
  i=0
  while [ "$i" -lt 20 ]; do
    alive=""
    for p in $(cat "$pids_file"); do kill -0 "$p" 2>/dev/null && alive="$alive $p"; done
    [ -z "$alive" ] && break
    sleep 0.1; i=$((i + 1))
  done
  [ -z "$alive" ] && pass "$label leaves no stand-in running" || fail "$label leaves no stand-in running" "alive:$alive"
  if ls -d "$work"/tmp/derelict-flake.* >/dev/null 2>&1; then
    fail "$label removes temp dir" "$(ls -d "$work"/tmp/derelict-flake.*)"
    rm -rf "$work"/tmp/derelict-flake.*
  else
    pass "$label removes temp dir"
  fi
}

signal_case INT 130
signal_case TERM 143

echo pass >"$work/mode"
hunt 4 2
if [ "$rc" -eq 0 ] && [ "$(cat "$work/out.txt")" = "shadow_budget: 0/4 failed" ]; then pass "all-pass hunt"
else fail "all-pass hunt" "rc=$rc out=$(cat "$work/out.txt")"; fi

echo fail >"$work/mode"
hunt 3 1
if [ "$rc" -eq 1 ] && grep -qF "shadow_budget: 3/3 failed" "$work/out.txt" \
   && grep -qF "first distinct failures:" "$work/out.txt" && grep -qF "FAIL: stand-in failure" "$work/out.txt"; then
  pass "all-fail hunt"
else fail "all-fail hunt" "rc=$rc out=$(cat "$work/out.txt")"; fi

exit $status
