#!/bin/zsh
# Picker latency from the event log (D-18, T-1, T-2).
# Usage: measure-latency.sh warm|cold <runs>
zmodload zsh/datetime

mode="${1:-}"
runs="${2:-}"
if [[ "$mode" != warm && "$mode" != cold ]] || [[ "$runs" != <1-> ]]; then
  echo "usage: measure-latency.sh warm|cold <runs>" >&2
  exit 2
fi

root="${0:A:h:h}"
app="$root/build/test/LinkFork.app"
[[ -d "$app" ]] || { echo "FAIL: $app does not exist (run scripts/build-app.sh)" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/latency.XXXXXX")" || exit 1
tmp="${tmp:A}"
mkdir -p "$tmp/support" "$tmp/log"
: > "$tmp/launch-record"
log="$tmp/log/events.log"
cap="$tmp/capture"
: > "$cap"
tailpid=""
exe="$app/Contents/MacOS/LinkFork"

cleanup() {
  local pid
  for pid in $(sed -n 's/.* process-started pid=\([0-9][0-9]*\) .*/\1/p' "$log" "$cap" 2>/dev/null); do
    kill "$pid" 2>/dev/null
  done
  # Also any process of this build's bundle executable (e.g. one Launch Services started).
  pkill -f -- "$exe" 2>/dev/null
  [[ -n "$tailpid" ]] && kill "$tailpid" 2>/dev/null
  # The test copy must not stay offered as a browser once the script ends (D-20).
  "$root/scripts/unregister-test-bundle.sh"
  rm -rf "$tmp"
}
trap cleanup EXIT

# The clock must read a decimal number, or a run would be timed as 0 ms.
now() {
  local t="$EPOCHREALTIME"
  if [[ ! "$t" =~ '^[0-9]+\.[0-9]+$' ]]; then
    echo "FAIL: the clock read '$t', not a decimal number" >&2
    exit 1
  fi
  REPLY="$t"
}

tail -n 0 -F "$log" > "$cap" 2>/dev/null &
tailpid=$!

# The switches are exported and the executable is started directly: a child process keeps its
# environment under sandbox-exec, where `open --env` is dropped. `open` only sends links.
export LINKFORK_CHROME_DATA="$root/Fixtures/chrome-3"
export LINKFORK_SUPPORT_DIR="$tmp/support"
export LINKFORK_LOG_DIR="$tmp/log"
export LINKFORK_LAUNCH_RECORD="$tmp/launch-record"
export LINKFORK_PICKER_TIMEOUT_MS=500

# wait_line <pattern> <skip lines> <seconds>: prints the first matching line after the first <skip> lines.
wait_line() {
  local i=0 max=$(( $3 * 20 )) line
  while (( i < max )); do
    line="$(tail -n +$(( $2 + 1 )) "$cap" 2>/dev/null | grep -m1 -E "$1")"
    if [[ -n "$line" ]]; then REPLY="$line"; return 0; fi
    sleep 0.05
    (( i++ ))
  done
  return 1
}

# Starts a fresh instance; sets pid and kernel_start.
start_instance() { # [url]
  local skip; skip=$(wc -l < "$cap")
  "$exe" >/dev/null 2>&1 &
  wait_line ' process-started pid=' "$skip" 10 || { echo "FAIL: no process-started line" >&2; exit 1; }
  pid="${${REPLY##* pid=}%% *}"
  kernel_start="${REPLY##*kernel-start=}"
  # No link is sent unless lsappinfo lists this pid and no other test process runs, so `open -a`
  # never cold-starts a second copy without the switches (F-116).
  local reg=0 stray k
  for k in {1..200}; do
    kill -0 "$pid" 2>/dev/null || { echo "FAIL: the test instance (pid $pid) is not running" >&2; exit 1; }
    if [[ -n "$(lsappinfo find pid="$pid" 2>/dev/null)" ]]; then reg=1; break; fi
    sleep 0.1
  done
  (( reg )) || { echo "FAIL: the system did not list pid $pid within 20 s; no link sent" >&2; exit 1; }
  stray="$(pgrep -f "$exe" 2>/dev/null | grep -vx "$pid")"
  if [[ -n "$stray" ]]; then
    echo "FAIL: another test process is running (pid ${stray//$'\n'/ }); no link sent" >&2
    exit 1
  fi
  if (( $# )); then
    local sent=0
    for k in {1..200}; do
      kill -0 "$pid" 2>/dev/null || { echo "FAIL: the test instance (pid $pid) is not running" >&2; exit 1; }
      if open -a "$app" "$@" 2>/dev/null; then sent=1; break; fi
      sleep 0.05
    done
    (( sent )) || { echo "FAIL: open could not send the link" >&2; exit 1; }
  fi
}

# Pairs the url-arrived and picker-shown lines of one link by seq; sets shown_ts.
await_shown() { # <skip lines> <seconds>
  local arrived seq
  wait_line ' url-arrived seq=' "$1" "$2" || { echo "FAIL: no url-arrived line" >&2; exit 1; }
  arrived="$REPLY"
  seq="${arrived##*seq=}"
  wait_line " picker-shown seq=$seq\$" "$1" "$2" || { echo "FAIL: no picker-shown line for seq=$seq" >&2; exit 1; }
  shown_ts="${REPLY%% *}"
}

stop_instance() {
  kill "$pid" 2>/dev/null
  local i=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep 0.05
    (( i++ ))
    (( i > 200 )) && { echo "FAIL: pid $pid did not exit" >&2; exit 1; }
  done
}

typeset -F 6 delta t0 shown_ts kernel_start
fail=0

if [[ "$mode" == warm ]]; then
  limit=300
  start_instance
  sleep 1
  for (( n = 1; n <= runs; n++ )); do
    skip=$(wc -l < "$cap")
    now; t0="$REPLY"
    kill -0 "$pid" 2>/dev/null || { echo "FAIL: the test instance (pid $pid) is not running" >&2; exit 1; }
    open -a "$app" https://example.com || { echo "FAIL: open could not send the link" >&2; exit 1; }
    await_shown "$skip" 10
    delta=$(( (shown_ts - t0) * 1000 ))
    printf 'warm run %d: %.1f ms (limit %d ms)\n' "$n" "$delta" "$limit"
    (( delta > limit )) && fail=1
    sleep 1   # the 500 ms time-out closes the picker before the next link
  done
else
  limit=1500
  # Only an earlier test instance is quit, never the installed copy (D-20).
  osascript -e 'tell application id "local.LinkFork.test" to quit' >/dev/null 2>&1
  for (( n = 1; n <= runs; n++ )); do
    skip=$(wc -l < "$cap")
    start_instance https://example.com
    await_shown "$skip" 10
    delta=$(( (shown_ts - kernel_start) * 1000 ))
    printf 'cold run %d: %.1f ms (limit %d ms)\n' "$n" "$delta" "$limit"
    (( delta > limit )) && fail=1
    stop_instance
  done
fi

if (( fail )); then
  echo "FAIL: a run was over the limit" >&2
  exit 1
fi
echo "ok"
