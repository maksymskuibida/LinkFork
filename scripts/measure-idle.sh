#!/bin/zsh
# T-4: resident memory and CPU of the idle app after a burst of links.
# Usage: measure-idle.sh. Exits non-zero past 81,920 KB of resident memory or a mean of 0.5 % CPU.
# The binary is started directly with the environment switches; `open` only sends the links. Only absolute paths go in.

root="${0:A:h:h}"
app="$root/build/test/LinkFork.app"
rss_limit_kb=81920
cpu_limit=0.5

[[ -d "$app" ]] || { echo "FAIL: $app does not exist (run scripts/build-app.sh)" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/idle.XXXXXX")" || exit 1
tmp="${tmp:A}"
mkdir -p "$tmp/support" "$tmp/log"
: > "$tmp/launch-record"
cat > "$tmp/support/rules.json" <<'JSON'
{
  "rules": [
    { "host": "*.example.com", "profile": "Profile 1" }
  ]
}
JSON
log="$tmp/log/events.log"
pid=""
start_pid=""

cleanup() {
  [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
  [[ -n "$start_pid" ]] && kill "$start_pid" 2>/dev/null
  # Every other process of the test executable, then the test copy's registration (D-20).
  pkill -f -- "$app/Contents/MacOS/LinkFork" 2>/dev/null
  "$root/scripts/unregister-test-bundle.sh"
  rm -rf "$tmp"
}
trap cleanup EXIT

# Quit an earlier test instance only, never the installed copy the human uses (X-40, D-20).
osascript -e 'tell application id "local.LinkFork.test" to quit' >/dev/null 2>&1
for _ in {1..100}; do
  pgrep -f "$app/Contents/MacOS/LinkFork" >/dev/null 2>&1 || break
  sleep 0.1
done

# The binary is started directly, as the other scripts do: `open -n` does not start the app in the engine's sandbox.
env \
  LINKFORK_CHROME_DATA="$root/Fixtures/chrome-3" \
  LINKFORK_SUPPORT_DIR="$tmp/support" \
  LINKFORK_LAUNCH_RECORD="$tmp/launch-record" \
  LINKFORK_LOG_DIR="$tmp/log" \
  LINKFORK_PICKER_TIMEOUT_MS=500 \
  "$app/Contents/MacOS/LinkFork" >/dev/null 2>&1 &
start_pid=$!

for _ in {1..1200}; do
  line="$(grep -m1 ' process-started pid=' "$log" 2>/dev/null)"
  [[ -n "$line" ]] && break
  sleep 0.05
done
[[ -n "$line" ]] || { echo "FAIL: no process-started line within 60 s" >&2; ls -la "$tmp/log" >&2; exit 1; }
pid="${${line##* pid=}%% *}"
kill -0 "$pid" 2>/dev/null || { echo "FAIL: the instance (pid $pid) is not running" >&2; exit 1; }

# The links go to the instance this script started. `open -a` picks whichever copy the system has registered
# and starts a new one when none is registered yet, so the script sends only once the system knows this pid,
# and fails (killing the stray) if any other LinkFork process exists.
others() { pgrep -f "$app/Contents/MacOS/LinkFork" 2>/dev/null | grep -vx "$pid"; }
guard_strays() {
  local stray
  stray="$(others)"
  if [[ -n "$stray" ]]; then
    echo "FAIL: another test process is running (pid ${stray//$'\n'/ }); open started or reached a copy that is not pid $pid" >&2
    for s in ${(f)stray}; do kill "$s" 2>/dev/null; done
    return 1
  fi
}
guard_strays || exit 1
# The process registers with the system a moment after it starts: wait until lsappinfo lists this pid.
registered=0
for _ in {1..200}; do
  kill -0 "$pid" 2>/dev/null || { echo "FAIL: the instance (pid $pid) is not running" >&2; exit 1; }
  if [[ -n "$(lsappinfo find pid="$pid" 2>/dev/null)" ]]; then registered=1; break; fi
  sleep 0.1
done
(( registered )) || { echo "FAIL: the system did not register pid $pid within 20 s" >&2; exit 1; }
send_link() {
  local url="$1" _
  for _ in {1..100}; do
    kill -0 "$pid" 2>/dev/null || { echo "FAIL: the instance (pid $pid) is not running" >&2; return 1; }
    guard_strays || return 1
    if open -a "$app" "$url" 2>/dev/null; then guard_strays; return $?; fi
    sleep 0.1
  done
  echo "FAIL: open could not send $url" >&2
  return 1
}
for n in {1..10}; do
  send_link "https://www.example.com/page$n" || exit 1
done
send_link "https://www.example.org/" || exit 1

# Prove the burst reached the instance before sampling.
count_lines() { grep -c -- "$1" "$2" 2>/dev/null || true; }
for _ in {1..300}; do
  arrived="$(count_lines ' url-arrived ' "$log")"
  matched="$(count_lines ' rule-matched ' "$log")"
  shown="$(count_lines ' picker-shown ' "$log")"
  launched="$(wc -l < "$tmp/launch-record" | tr -d ' ')"
  (( arrived >= 11 && matched >= 10 && shown >= 1 && launched >= 10 )) && break
  sleep 0.1
done
if (( arrived != 11 || matched != 10 || shown != 1 || launched != 10 )); then
  echo "FAIL: the burst did not reach the instance: url-arrived $arrived (want 11), rule-matched $matched (want 10), picker-shown $shown (want 1), launch record $launched lines (want 10)" >&2
  exit 1
fi

sleep 10
kill -0 "$pid" 2>/dev/null || { echo "FAIL: the instance (pid $pid) exited" >&2; exit 1; }

max_rss=0
cpu_sum=0
for i in {1..10}; do
  # ps and top are not allowed in the engine's sandbox: proc-sample.py reads the same figures with libproc, over one second.
  kill -0 "$pid" 2>/dev/null || { echo "FAIL: the instance (pid $pid) exited" >&2; exit 1; }
  sample="$(/usr/bin/python3 -I "$root/scripts/proc-sample.py" "$pid" 2>"$tmp/sample.err")" || { echo "FAIL: no sample of pid $pid: $(cat "$tmp/sample.err")" >&2; exit 1; }
  rss="${${(s: :)sample}[1]}"
  cpu="${${(s: :)sample}[2]}"
  printf 'sample %d: rss %d KB, cpu %s %%\n' "$i" "$rss" "$cpu"
  (( rss > max_rss )) && max_rss=$rss
  (( cpu_sum += cpu ))
done
typeset -F 3 mean=$(( cpu_sum / 10 ))
printf 'max rss %d KB (limit %d), mean cpu %.3f %% (limit %s)\n' "$max_rss" "$rss_limit_kb" "$mean" "$cpu_limit"

fail=0
(( max_rss > rss_limit_kb )) && { echo "FAIL: resident memory is over the limit" >&2; fail=1; }
(( mean > cpu_limit )) && { echo "FAIL: mean CPU is over the limit" >&2; fail=1; }
(( fail )) && exit 1
echo "ok"
