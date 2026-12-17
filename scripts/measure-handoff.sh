#!/bin/sh
# Measures T-7 from the app's event log (component C-25).
#
#   scripts/measure-handoff.sh [--log <file>] <count>
#   scripts/measure-handoff.sh --selftest
#
# Reads <file>.1 (when it exists and can be read) and then <file>, by default
# $HOME/Library/Logs/LinkFork/events.log, as one stream. Lines have the form
# "<seconds.micro> <event> seq=<n>". Seq numbers start again at 1 at each start of the
# app, so every line is read within its run: the span from one process-started line to
# the next, with the lines above the stream's first process-started line as a run of
# their own. For each of the last <count> handoff-started lines it prints
#   seq=<n> path=<picker|rule> route=<socket|open|none> ms=<integer or none>
# and then PASS (exit 0) only when every hand-off went by the socket, has a start, has a
# chrome-active line and took at most 500 ms, and exactly half of them are on each path.
# Otherwise it prints FAIL: with the count of each failure kind and exits 1. A missing or
# unreadable log, a count that is not an even whole number above 0, or fewer
# handoff-started lines than the count exits 2 with one line saying which.
#
# It only reads the log: it starts no app, sends no link and touches no browser.
set -eu

self=$0

die() {
  echo "measure-handoff: $*" >&2
  exit 2
}

# measure <log> <count>: reads <log>.1 then <log>; prints the report; exit status 0, 1 or 2.
measure() {
  m_log=$1
  m_count=$2
  case $m_log in
    /* | ./* | ../*) ;;
    *) m_log=./$m_log ;;
  esac
  if [ ! -f "$m_log" ] || [ ! -r "$m_log" ]; then
    die "$m_log is missing or not readable"
  fi
  case $m_count in
    '' | *[!0-9]*) die "count must be an even whole number above 0, got '$m_count'" ;;
  esac
  m_zeros=${m_count%%[!0]*}
  m_count=${m_count#"$m_zeros"}
  if [ -z "$m_count" ] || [ "${#m_count}" -gt 9 ] || [ $((m_count % 2)) -ne 0 ]; then
    die "count must be an even whole number above 0, got '$2'"
  fi
  # The files go to awk as separate arguments, so a path with a space stays whole.
  if [ -f "$m_log.1" ] && [ -r "$m_log.1" ]; then
    set -- "$m_log.1" "$m_log"
  else
    set -- "$m_log"
  fi
  m_rc=0
  awk -v cnt="$m_count" '
function tous(s,   a, n, mic) {
  n = split(s, a, ".")
  mic = 0
  if (n > 1) mic = substr(a[2] "000000", 1, 6) + 0
  return (a[1] + 0) * 1000000 + mic
}
BEGIN { run = 0; n = 0; nh = 0 }
$1 !~ /^[0-9]+(\.[0-9]+)?$/ { next }
$2 == "process-started" { run++; next }
$2 != "url-arrived" && $2 != "rule-matched" && $2 != "handoff-started" && $2 != "handoff-socket" && $2 != "handoff-open" && $2 != "chrome-active" { next }
{
  found = 0
  for (k = 3; k <= NF; k++) {
    if ($k ~ /^seq=[0-9]+$/) { sq = substr($k, 5) + 0; found = 1; break }
  }
  if (!found) next
  n++
  E[n] = $2
  R[n] = run
  Q[n] = sq
  T[n] = tous($1)
  if ($2 == "handoff-started") { nh++; hs[nh] = n }
}
END {
  if (nh < cnt + 0) {
    printf "measure-handoff: fewer than %d handoff-started lines in the stream (found %d)\n", cnt, nh > "/dev/stderr"
    exit 2
  }
  np = 0; nr = 0; ks = 0; kr = 0; ka = 0; kn = 0
  for (x = nh - cnt + 1; x <= nh; x++) {
    i = hs[x]; s = Q[i]; r = R[i]
    hasurl = 0; us = 0; rule = 0
    # Before the handoff-started line and inside its run only: the last url-arrived and
    # any rule-matched line of its seq. The run boundary is the process-started line.
    for (j = i - 1; j >= 1 && R[j] == r; j--) {
      if (Q[j] != s) continue
      if (E[j] == "rule-matched") rule = 1
      else if (E[j] == "url-arrived" && !hasurl) { hasurl = 1; us = T[j] }
    }
    route = "none"; rt = 0; act = 0; at = 0
    # After it and before the next process-started line: the first route line and the
    # first chrome-active line of its seq.
    for (j = i + 1; j <= n && R[j] == r; j++) {
      if (Q[j] != s) continue
      if (route == "none" && E[j] == "handoff-socket") { route = "socket"; rt = T[j] }
      else if (route == "none" && E[j] == "handoff-open") { route = "open"; rt = T[j] }
      else if (!act && E[j] == "chrome-active") { act = 1; at = T[j] }
    }
    if (rule) { path = "rule"; nr++; start = us; hasstart = hasurl }
    else { path = "picker"; np++; start = T[i]; hasstart = 1 }
    ms = "none"
    if (hasstart && act) {
      end = (rt > at) ? rt : at
      d = end - start
      if (d < 0) d = 0
      ms = int((d + 500) / 1000)
    }
    if (!hasstart) kn++
    if (route != "socket") kr++
    if (!act) ka++
    if (ms != "none" && ms + 0 > 500) ks++
    printf "seq=%s path=%s route=%s ms=%s\n", s, path, route, ms
  }
  if (ks + kr + ka + kn == 0 && np * 2 == cnt + 0 && nr * 2 == cnt + 0) {
    print "PASS"
    exit 0
  }
  printf "FAIL: slow=%d route=%d no-active=%d no-start=%d picker=%d rule=%d\n", ks, kr, ka, kn, np, nr
  exit 1
}
' "$@" || m_rc=$?
  return "$m_rc"
}

# ---------------------------------------------------------------------------------------
# Selftest: writes its own logs below a folder from mktemp -d and checks exit and output.

# ev <ms> <event> <seq>: one log line, time = fixed base + <ms>.
ev() {
  printf '%d.%03d000 %s seq=%s\n' $((1700000000 + $1 / 1000)) $(($1 % 1000)) "$2" "$3"
}

# hand <picker|rule> <seq> <ms> <socket delay|-> <active delay|-> <socket|open> <url lead|->
# One hand-off: handoff-started at <ms>; a rule one has its url-arrived <url lead> ms before
# (none for "-") and a rule-matched line just after it. The route and chrome-active lines
# come after, in time order; "-" leaves one out.
hand() {
  h_path=$1 h_seq=$2 h_ms=$3 h_sd=$4 h_ad=$5 h_route=$6 h_ub=$7
  if [ "$h_path" = rule ]; then
    if [ "$h_ub" = - ]; then
      ev $((h_ms - 1)) rule-matched "$h_seq"
    else
      ev $((h_ms - h_ub)) url-arrived "$h_seq"
      ev $((h_ms - h_ub + 1)) rule-matched "$h_seq"
    fi
  fi
  ev "$h_ms" handoff-started "$h_seq"
  if [ "$h_sd" != - ] && [ "$h_ad" != - ] && [ "$h_sd" -gt "$h_ad" ]; then
    ev $((h_ms + h_ad)) chrome-active "$h_seq"
    ev $((h_ms + h_sd)) "handoff-$h_route" "$h_seq"
  else
    if [ "$h_sd" != - ]; then ev $((h_ms + h_sd)) "handoff-$h_route" "$h_seq"; fi
    if [ "$h_ad" != - ]; then ev $((h_ms + h_ad)) chrome-active "$h_seq"; fi
  fi
}

# std_run <first seq> <last seq> <start ms> [skip seq] [alt|picker|six]
# Fast hand-offs two seconds apart: picker 120 ms, rule 220 ms (url 100 ms before the
# start). alt: odd seq picker, even rule; picker: all picker; six: seq 1 to 6 picker.
# The skip seq gets no route and no chrome-active line.
std_run() {
  sr_n=$1
  while [ "$sr_n" -le "$2" ]; do
    sr_ms=$(($3 + (sr_n - $1) * 2000))
    case ${5:-alt} in
      picker) sr_p=picker ;;
      six) if [ "$sr_n" -le 6 ]; then sr_p=picker; else sr_p=rule; fi ;;
      *) if [ $((sr_n % 2)) -eq 1 ]; then sr_p=picker; else sr_p=rule; fi ;;
    esac
    if [ "${4:-0}" = "$sr_n" ]; then
      hand "$sr_p" "$sr_n" "$sr_ms" - - socket 100
    else
      hand "$sr_p" "$sr_n" "$sr_ms" 50 120 socket 100
    fi
    sr_n=$((sr_n + 1))
  done
}

st_failed=0
st_cases=0

newcase() {
  cdir=$tmp/$1
  mkdir "$cdir"
}

# t_run <case> <wanted exit> <count> <check>...
# A check "=<line>" wants that exact output line, "~<text>" wants the text inside the
# output, "#1" wants an output of exactly one line.
t_run() {
  tr_name=$1 tr_want=$2 tr_count=$3
  shift 3
  st_cases=$((st_cases + 1))
  tr_rc=0
  tr_out=$(sh "$self" --log "$cdir/events.log" "$tr_count" 2>&1) || tr_rc=$?
  tr_bad=
  if [ "$tr_rc" -ne "$tr_want" ]; then
    tr_bad="exit $tr_rc, wanted $tr_want"
  fi
  for tr_p in "$@"; do
    case $tr_p in
      =*)
        printf '%s\n' "$tr_out" | grep -qxF -- "${tr_p#?}" || tr_bad="$tr_bad; no line '${tr_p#?}'"
        ;;
      '#1')
        if [ "$(printf '%s\n' "$tr_out" | wc -l)" -ne 1 ]; then tr_bad="$tr_bad; not one line"; fi
        ;;
      *)
        printf '%s\n' "$tr_out" | grep -qF -- "${tr_p#?}" || tr_bad="$tr_bad; no text '${tr_p#?}'"
        ;;
    esac
  done
  if [ -n "$tr_bad" ]; then
    echo "selftest: FAIL: case $tr_name:$tr_bad"
    printf '%s\n' "$tr_out" | sed 's/^/    | /'
    st_failed=$((st_failed + 1))
  fi
}

selftest() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 1' HUP INT TERM

  newcase pass-ten
  {
    ev 5000 process-started 0
    std_run 1 10 10000
  } >"$cdir/events.log"
  t_run pass-ten 0 10 =PASS "=seq=1 path=picker route=socket ms=120" "=seq=2 path=rule route=socket ms=220"

  newcase pass-500
  {
    ev 5000 process-started 0
    std_run 1 8 10000
    hand picker 9 26000 50 500 socket 100
    hand rule 10 28000 50 120 socket 100
  } >"$cdir/events.log"
  t_run pass-500 0 10 =PASS "=seq=9 path=picker route=socket ms=500"

  newcase slow-501
  {
    ev 5000 process-started 0
    std_run 1 8 10000
    hand picker 9 26000 50 501 socket 100
    hand rule 10 28000 50 120 socket 100
  } >"$cdir/events.log"
  t_run slow-501 1 10 "=seq=9 path=picker route=socket ms=501" "~FAIL: slow=1 route=0 no-active=0 no-start=0 picker=5 rule=5"

  newcase route-open
  {
    ev 5000 process-started 0
    std_run 1 8 10000
    hand picker 9 26000 50 120 open 100
    hand rule 10 28000 50 120 socket 100
  } >"$cdir/events.log"
  t_run route-open 1 10 "=seq=9 path=picker route=open ms=120" "~FAIL: slow=0 route=1 no-active=0 no-start=0"

  newcase no-chrome-active
  {
    ev 5000 process-started 0
    std_run 1 8 10000
    hand picker 9 26000 50 - socket 100
    hand rule 10 28000 50 120 socket 100
  } >"$cdir/events.log"
  t_run no-chrome-active 1 10 "=seq=9 path=picker route=socket ms=none" "~FAIL: slow=0 route=0 no-active=1 no-start=0"

  newcase rule-url-600
  {
    ev 5000 process-started 0
    std_run 1 9 10000
    hand rule 10 28000 50 100 socket 500
  } >"$cdir/events.log"
  t_run rule-url-600 1 10 "=seq=10 path=rule route=socket ms=600" "~FAIL: slow=1 route=0 no-active=0 no-start=0"

  newcase picker-socket-late
  {
    ev 5000 process-started 0
    std_run 1 8 10000
    hand picker 9 26000 600 100 socket 100
    hand rule 10 28000 50 120 socket 100
  } >"$cdir/events.log"
  t_run picker-socket-late 1 10 "=seq=9 path=picker route=socket ms=600" "~FAIL: slow=1 "

  newcase picker-active-late
  {
    ev 5000 process-started 0
    std_run 1 8 10000
    hand picker 9 26000 100 600 socket 100
    hand rule 10 28000 50 120 socket 100
  } >"$cdir/events.log"
  t_run picker-active-late 1 10 "=seq=9 path=picker route=socket ms=600" "~FAIL: slow=1 "

  # Run A: seq 1 to 5, seq 3 never acknowledged. Run B: seq 2 to 6, so seq 3 comes again
  # with its route and chrome-active lines, which belong to the later process only.
  newcase seq-reused
  {
    ev 5000 process-started 0
    std_run 1 5 10000 3
    ev 30000 process-started 0
    std_run 2 6 32000
  } >"$cdir/events.log"
  t_run seq-reused 1 10 "=seq=3 path=picker route=none ms=none" "~FAIL: slow=0 route=1 no-active=1 no-start=0 picker=5 rule=5"

  newcase older-url
  {
    ev 7000 process-started 0
    ev 7900 url-arrived 2
    ev 7950 process-started 0
    std_run 1 10 8000
  } >"$cdir/events.log"
  t_run older-url 0 10 =PASS "=seq=2 path=rule route=socket ms=220"

  newcase older-url-only
  {
    ev 7000 process-started 0
    ev 7900 url-arrived 2
    ev 7950 process-started 0
    hand picker 1 8000 50 120 socket 100
    hand rule 2 10000 50 120 socket -
    std_run 3 10 12000
  } >"$cdir/events.log"
  t_run older-url-only 1 10 "=seq=2 path=rule route=socket ms=none" "~FAIL: slow=0 route=0 no-active=0 no-start=1 picker=5 rule=5"

  newcase earlier-run-rule
  {
    ev 6000 process-started 0
    ev 6400 url-arrived 1
    ev 6500 rule-matched 1
    ev 7000 process-started 0
    std_run 1 10 10000
  } >"$cdir/events.log"
  t_run earlier-run-rule 0 10 =PASS "=seq=1 path=picker route=socket ms=120"

  newcase all-picker
  {
    ev 5000 process-started 0
    std_run 1 10 10000 0 picker
  } >"$cdir/events.log"
  t_run all-picker 1 10 "~FAIL: slow=0 route=0 no-active=0 no-start=0 picker=10 rule=0"

  newcase six-four
  {
    ev 5000 process-started 0
    std_run 1 10 10000 0 six
  } >"$cdir/events.log"
  t_run six-four 1 10 "~FAIL: slow=0 route=0 no-active=0 no-start=0 picker=6 rule=4"

  newcase count-checks
  {
    ev 5000 process-started 0
    std_run 1 10 10000
  } >"$cdir/events.log"
  t_run count-odd 2 9 '#1' "~even whole number"
  t_run count-zero 2 0 '#1' "~even whole number"
  t_run count-text 2 ten '#1' "~even whole number"

  newcase too-few
  {
    ev 5000 process-started 0
    std_run 1 6 10000
  } >"$cdir/events.log"
  t_run too-few 2 10 '#1' "~fewer than 10"

  newcase missing-log
  t_run missing-log 2 10 '#1' "~missing or not readable"

  # Rotation: the run begins in events.log.1 and goes on in events.log.
  newcase rotation-split
  {
    ev 8000 process-started 0
    ev 9700 url-arrived 2
    ev 9701 rule-matched 2
  } >"$cdir/events.log.1"
  {
    ev 10000 handoff-started 2
    ev 10050 handoff-socket 2
    ev 10080 chrome-active 2
    hand picker 1 12000 50 120 socket 100
    std_run 3 10 14000
  } >"$cdir/events.log"
  t_run rotation-split 0 10 =PASS "=seq=2 path=rule route=socket ms=380"

  # The same, with the rule-matched line the first line of events.log: without
  # events.log.1 the hand-off is a rule one with no start and is timed from no other line.
  newcase rotation-lost
  {
    ev 8000 process-started 0
    ev 9700 url-arrived 2
  } >"$cdir/events.log.1"
  {
    ev 9701 rule-matched 2
    ev 10000 handoff-started 2
    ev 10050 handoff-socket 2
    ev 10080 chrome-active 2
    hand picker 1 12000 50 120 socket 100
    std_run 3 10 14000
  } >"$cdir/events.log"
  t_run rotation-lost-with-first-file 0 10 =PASS "=seq=2 path=rule route=socket ms=380"
  rm "$cdir/events.log.1"
  t_run rotation-lost 1 10 "=seq=2 path=rule route=socket ms=none" "~FAIL: slow=0 route=0 no-active=0 no-start=1 picker=5 rule=5"

  newcase lines-above-first-start
  {
    ev 5000 url-arrived 1
    ev 5001 rule-matched 1
    ev 8000 process-started 0
    std_run 1 10 10000
  } >"$cdir/events.log"
  t_run lines-above-first-start 0 10 =PASS "=seq=1 path=picker route=socket ms=120"

  # A folder name with a space (finding F-203), with and without events.log.1 beside the log.
  newcase "a b"
  {
    ev 5000 process-started 0
    std_run 1 10 10000
  } >"$cdir/events.log"
  t_run space-in-path 0 10 =PASS "=seq=2 path=rule route=socket ms=220"
  newcase "c d"
  {
    ev 8000 process-started 0
    ev 9700 url-arrived 2
    ev 9701 rule-matched 2
  } >"$cdir/events.log.1"
  {
    ev 10000 handoff-started 2
    ev 10050 handoff-socket 2
    ev 10080 chrome-active 2
    hand picker 1 12000 50 120 socket 100
    std_run 3 10 14000
  } >"$cdir/events.log"
  t_run space-in-path-rotated 0 10 =PASS "=seq=2 path=rule route=socket ms=380"

  if [ "$st_failed" -ne 0 ]; then
    echo "selftest: FAIL: $st_failed of $st_cases checks failed"
    exit 1
  fi
  echo "selftest: PASS"
  exit 0
}

if [ "${1:-}" = "--selftest" ]; then
  if [ $# -ne 1 ]; then
    die "--selftest takes no other argument"
  fi
  selftest
fi

log=${HOME:-}/Library/Logs/LinkFork/events.log
while [ $# -gt 0 ]; do
  case $1 in
    --log)
      if [ $# -lt 2 ]; then die "--log needs a file"; fi
      log=$2
      shift 2
      ;;
    -*) die "unknown option $1; usage: measure-handoff.sh [--log <file>] <count> | --selftest" ;;
    *) break ;;
  esac
done
if [ $# -ne 1 ]; then
  die "usage: measure-handoff.sh [--log <file>] <count> | --selftest"
fi
measure "$log" "$1"
