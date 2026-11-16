#!/bin/bash
# Sends this account's usage beacon, in the foreground, when it is due: a USAGE message on the private channel (hive-msg.sh),
# the only usage beacon (nothing is posted on GitHub). Built from $HIVE_STATE/usage-snapshot.json (saved by statusline.sh or
# hive-usage.sh). Format: "<5h>% <7d>% <7d reset ISO> r5=<5h reset ISO> agents=<n> at=<snapshot ISO> [claude_at=<ISO>]".
# pace=<AHEAD|ON_PACE|BEHIND> [win5=<last window's final 5h %> idle=<its idle minutes with ready work>] come from hive-pace.sh (issue #274).
# claude_at = newest Claude transcript write on this account (hive_claude_at), omitted when unknown; the triagemaster wakes
# DEV_IDLE when it is old while work waits.
# Change-only gate (issue #111, the ntfy daily quota): due when the 5h % or the 7d % moved 5 points or more, the 5h reset
# moved (by over 5 min; the status line and the usage endpoint disagree by seconds), or agents= changed since the last USAGE
# sent; else hourly as a keepalive; never within 10 min of the last one. The last sent values are in .usage-last-sent
# ("<epoch> <5h> <7d> <5h reset> <agents>"). Not due: exit 0, sends nothing. HIVE_NOW overrides now (tests).
# Errors go to $HIVE_STATE/beacon.log; exit 1 when a due beacon was not sent. A no-op in SINGLE_ACCOUNT (and PRIVATE) mode.
# Run by statusline.sh, hive-usage.sh, and `windows/hive-supervise.sh beacon`, which outlives the status line: all go
# through this gate, so they only refresh the snapshot as often as they like.
. "$(dirname "$0")/hive-env.sh" || exit 1
[ "$SINGLE_ACCOUNT" = 1 ] && exit 0
log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*" >> "$HIVE_STATE/beacon.log"; }
snap=$HIVE_STATE/usage-snapshot.json
[ -s "$snap" ] || { log "no usage snapshot yet (status line not run?)"; exit 1; }
t=${HIVE_NOW:-$(date -u +%s)}
# running worker agents = live worktrees on an issue branch (hive_live_agents; the status line counts them the same way)
agents=$(hive_live_agents | wc -l | tr -d " "); agents=${agents:-0}
# Pace telemetry (issue #274, zero tokens): one row per tick in pace-log.csv, and a window close + tuning when the 5h window rolled.
# Runs on every tick, before the send gate and even with no channel, so the log is dense; failures never stop the beacon.
bash "$HIVE_DIR/hive-pace.sh" log "$agents" >/dev/null 2>>"$HIVE_STATE/beacon.log" || true
[ -f "$HIVE_STATE/msg.conf" ] || { log "no channel configured (hive-msg.sh init); USAGE not sent"; exit 1; }
cur=$(jq -r '"\(.rate_limits.five_hour.used_percentage // 0|floor) \(.rate_limits.seven_day.used_percentage // 0|floor) \(.rate_limits.five_hour.resets_at // 0|floor)"' "$snap") \
  || { log "bad snapshot"; exit 1; }
read -r p5 p7 r5 <<EOT
$cur
EOT
last=$HIVE_STATE/.usage-last-sent
read -r lt l5 l7 lr la <<EOT
$(cat "$last" 2>/dev/null)
EOT
num() { case $1 in ''|*[!0-9]*) echo 0;; *) echo "$1";; esac; }
lt=$(num "$lt"); l5=$(num "$l5"); l7=$(num "$l7"); lr=$(num "$lr")
d() { local x=$(( $1 - $2 )); [ $x -lt 0 ] && x=$(( -x )); echo $x; }
age=$(( t - lt ))
[ "$age" -ge 600 ] || exit 0
if ! { [ "$(d "$p5" "$l5")" -ge 5 ] || [ "$(d "$p7" "$l7")" -ge 5 ] || [ "$(d "$r5" "$lr")" -gt 300 ] || [ "$agents" != "$la" ] || [ "$age" -ge 3600 ]; }; then
  exit 0
fi
# Stamp the beacon with when the snapshot was taken, not now: if the status line stops running, the
# beacon must look stale instead of republishing old numbers as fresh.
sat=$(hive_mtime "$snap")
msg=$(jq -r --arg ag "$agents" --argjson sat "${sat:-0}" '"\(.rate_limits.five_hour.used_percentage // 0|floor)% \(.rate_limits.seven_day.used_percentage // 0|floor)% \(.rate_limits.seven_day.resets_at // 0|floor|todate) r5=\(.rate_limits.five_hour.resets_at // 0|floor|todate) agents=\($ag) at=\($sat|todate)"' "$snap") \
  || { log "bad snapshot"; exit 1; }
# pace=<state> and the last closed window's final used5 and idle minutes (win5=, idle=): the triagemaster sees who paces well
msg="$msg pace=$(bash "$HIVE_DIR/hive-pace.sh" state 2>/dev/null || echo ON_PACE)"
lw=$(bash "$HIVE_DIR/hive-pace.sh" lastwin 2>/dev/null)
[ -n "$lw" ] && msg="$msg win5=${lw% *} idle=${lw#* }"
ca=$(hive_claude_at)
[ -n "$ca" ] && msg="$msg claude_at=$(TZ=UTC hive_fmt "$ca" +%Y-%m-%dT%H:%M:%SZ)"
# hive-msg.sh logs its own failures (budget drop, 429 backoff, HTTP code) to beacon.log
bash "$HIVE_DIR/hive-msg.sh" send USAGE "$msg" >/dev/null 2>>"$HIVE_STATE/beacon.log" || exit 1
echo "$t $p5 $p7 $r5 $agents" > "$last"
