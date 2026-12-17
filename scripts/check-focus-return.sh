#!/usr/bin/env bash
# Proves focus goes back to the user's app when a picker closes with nothing opened (D-17, J-4).
# Usage: check-focus-return.sh   (starts the GUI app from build/)
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
app="$root/build/test/LinkFork.app"
[ -d "$app" ] || { echo "FAIL: $app does not exist (run scripts/build-app.sh)" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/focus-return.XXXXXX")" || exit 1
tmp="$(cd "$tmp" && pwd -P)"
mkdir -p "$tmp/support" "$tmp/log"
: > "$tmp/launch-record"
log="$tmp/log/events.log"

cleanup() {
  local pid
  for pid in $(sed -n 's/.* process-started pid=\([0-9][0-9]*\) .*/\1/p' "$log" 2>/dev/null); do
    kill "$pid" 2>/dev/null || true
  done
  # Also any process of this build's bundle executable (e.g. one Launch Services started).
  pkill -f -- "$app/Contents/MacOS/LinkFork" 2>/dev/null || true
  # The test copy must not stay offered as a browser once the check ends (D-20).
  "$root/scripts/unregister-test-bundle.sh" || true
  rm -rf "$tmp"
}
trap cleanup EXIT

frontmost() { lsappinfo info -only bundleid "$(lsappinfo front)" 2>/dev/null; }

wait_for() { # pattern, seconds
  local i=0 max=$(( $2 * 20 ))
  while [ "$i" -lt "$max" ]; do
    grep -q "$1" "$log" 2>/dev/null && return 0
    sleep 0.05
    i=$((i + 1))
  done
  return 1
}

# The switches are exported and the executable is started directly: a child process keeps its
# environment under sandbox-exec, where `open --env` is dropped. `open` only sends the link.
export LINKFORK_CHROME_DATA="$root/Fixtures/chrome-3"
export LINKFORK_SUPPORT_DIR="$tmp/support"
export LINKFORK_LOG_DIR="$tmp/log"
export LINKFORK_LAUNCH_RECORD="$tmp/launch-record"
export LINKFORK_PICKER_TIMEOUT_MS=300

open -a Finder || { echo "FAIL: could not bring Finder to the front" >&2; exit 1; }
sleep 1
before="$(frontmost)"
[ -n "$before" ] || { echo "FAIL: no frontmost bundle identifier" >&2; exit 1; }
echo "frontmost before: $before"

"$app/Contents/MacOS/LinkFork" >/dev/null 2>&1 &
wait_for ' process-started ' 10 || { echo "FAIL: no process-started line" >&2; exit 1; }
pid="$(sed -n 's/.* process-started pid=\([0-9][0-9]*\) .*/\1/p' "$log" | head -n 1)"

# The process registers with the system a moment after it starts: wait until lsappinfo lists this pid,
# so `open -a` never cold-starts a second test copy without the switches (F-116).
registered=0
for _ in $(seq 1 200); do
  kill -0 "$pid" 2>/dev/null || { echo "FAIL: the test instance (pid $pid) is not running" >&2; exit 1; }
  if [ -n "$(lsappinfo find pid="$pid" 2>/dev/null)" ]; then registered=1; break; fi
  sleep 0.1
done
[ "$registered" -eq 1 ] || { echo "FAIL: the system did not list pid $pid within 20 s; no link sent" >&2; exit 1; }
stray="$(pgrep -f "$app/Contents/MacOS/LinkFork" 2>/dev/null | grep -vx "$pid")"
if [ -n "$stray" ]; then
  echo "FAIL: another test process is running (pid $(echo $stray)); no link sent" >&2
  exit 1
fi

sent=0
for _ in $(seq 1 100); do
  # A dead test instance would be replaced by one on the user's own folders: fail instead.
  kill -0 "$pid" 2>/dev/null || { echo "FAIL: the test instance (pid $pid) is not running" >&2; exit 1; }
  if open -a "$app" https://example.com 2>/dev/null; then sent=1; break; fi
  sleep 0.1
done
[ "$sent" -eq 1 ] || { echo "FAIL: open could not send the link" >&2; exit 1; }
wait_for ' picker-shown ' 10 || { echo "FAIL: no picker-shown line" >&2; exit 1; }
sleep 1

after="$(frontmost)"
echo "frontmost after:  $after"
status=0
if [ "$after" != "$before" ]; then
  echo "FAIL: focus did not return to $before" >&2
  status=1
fi
if [ -s "$tmp/launch-record" ]; then
  echo "FAIL: the launch-record file is not empty" >&2
  status=1
fi
[ "$status" -eq 0 ] && echo "ok: focus returned, nothing launched"
exit "$status"
