#!/bin/zsh
# T-3: times the resolve mode against a 1,000-rule file and a 12-profile Local State padded to 1 MB.
# T-6: with `mixed`, the 1,000 rules are `match` rules of four kinds, 400 of them matching the link,
# the winner (exact path, Profile 1) last behind the same exact path for Profile 2, so a first-match or a
# last-match resolver prints another line and the time covers the full pass.
# Usage: measure-resolve.sh <runs> [mixed]. Needs zsh for $EPOCHREALTIME (macOS /bin/bash 3.2 has none).
# Exits non-zero when the median is over 100 ms.
zmodload zsh/datetime 2>/dev/null

root="${0:A:h:h}"
limit_ms=100

runs="${1:-}"
mode="${2:-plain}"
case "$runs" in
  ''|*[!0-9]*|0) echo "usage: measure-resolve.sh <runs> [mixed]" >&2; exit 2 ;;
esac
case "$mode" in
  plain|mixed) ;;
  *) echo "usage: measure-resolve.sh <runs> [mixed]" >&2; exit 2 ;;
esac

# A missing clock must never time a run as 0 ms.
is_decimal() { [[ "$1" =~ '^[0-9]+(\.[0-9]+)?$' ]] }
t1="$EPOCHREALTIME"
t2="$EPOCHREALTIME"
if ! is_decimal "$t1" || ! is_decimal "$t2"; then
  echo "FAIL: the clock (EPOCHREALTIME) gave no decimal number: '$t1' '$t2'" >&2
  exit 1
fi
if ! (( t2 > t1 )); then
  echo "FAIL: the clock did not advance between two readings: '$t1' '$t2'" >&2
  exit 1
fi

app="$root/build/test/LinkFork.app/Contents/MacOS/LinkFork"
[[ -x "$app" ]] || { echo "FAIL: $app does not exist (run scripts/build-app.sh)" >&2; exit 1; }
fixture="$root/Fixtures/chrome-12/Local State"
[[ -f "$fixture" ]] || { echo "FAIL: $fixture does not exist" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/measure-resolve.XXXXXX")" || exit 1
# The test copy must not stay offered as a browser once the script ends (D-20).
trap '"$root/scripts/unregister-test-bundle.sh"; rm -rf "$work"' EXIT
mkdir -p "$work/chrome" "$work/support" "$work/logs"
cp -R "$root/Fixtures/chrome-12/." "$work/chrome/"

if [[ "$mode" == mixed ]]; then
  url="https://a.b.example.com/team/repo/x"
  expected="rule a.b.example.com/team/repo/x Profile 1"
  # 250 rules of each kind: `**.` hosts, `*`-label hosts, exact paths, path prefixes. 400 match the link:
  # 100 `**.`, 100 `*`, 100 exact path (98 less specific + the two winners), 100 prefixes. The 998
  # others come first in a fixed shuffle, then the exact path to Profile 1, then the same to Profile 2.
  python3 - "$work/support/rules.json" <<'PY' || exit 1
import json, random, sys
deep = ["**.example.com", "**.b.example.com", "**.a.b.example.com"]
single = ["*.b.example.com", "a.*.example.com", "*.*.example.com"]
exact = ["*.b.example.com/team/repo/x", "**.example.com/team/repo/x",
         "**.b.example.com/team/repo/x", "a.*.example.com/team/repo/x"]
prefix = ["a.b.example.com/team/*", "a.b.example.com/team/repo/*", "a.b.example.com/*",
          "**.example.com/team/*"]
rules = []
for i in range(250):
    rules.append(deep[i % 3] if i < 100 else "**.h%d.example.org" % i)
    rules.append(single[i % 3] if i < 100 else "*.h%d.example.org" % i)
    rules.append(prefix[i % 4] if i < 100 else "h%d.example.org/p/*" % i)
for i in range(248):
    rules.append(exact[i % 4] if i < 98 else "h%d.example.org/p/%d" % (i, i))
assert len(rules) == 998
random.Random(6).shuffle(rules)
items = [{"match": m, "profile": "Default"} for m in rules]
winner = "a.b.example.com/team/repo/x"
items.append({"match": winner, "profile": "Profile 1"})
items.append({"match": winner, "profile": "Profile 2"})
assert len(items) == 1000
json.dump({"rules": items}, open(sys.argv[1], "w"))
PY
else
  url="https://a.example.com/x"
  expected="rule a.example.com Profile 1"
  # 1,000 rules; the last one matches a.example.com.
  {
    print -r -- '{"rules": ['
    for i in {1..999}; do
      print -r -- "{\"host\": \"h$i.example.org\", \"profile\": \"Default\"},"
    done
    print -r -- '{"host": "a.example.com", "profile": "Profile 1"}'
    print -r -- ']}'
  } > "$work/support/rules.json"
fi

# Local State padded to 1 MB with unrelated keys, still valid JSON.
python3 - "$fixture" "$work/chrome/Local State" <<'PY' || exit 1
import json, sys
state = json.load(open(sys.argv[1]))
state["padding"] = {"k%d" % i: "x" * 90 for i in range(10500)}
text = json.dumps(state)
assert len(text) >= 1000000, len(text)
open(sys.argv[2], "w").write(text)
PY

export LINKFORK_CHROME_DATA="$work/chrome"
export LINKFORK_SUPPORT_DIR="$work/support"
export LINKFORK_LOG_DIR="$work/logs"

times=()
for ((n = 1; n <= runs; n++)); do
  start="$EPOCHREALTIME"
  out="$("$app" --resolve "$url")"
  code=$?
  end="$EPOCHREALTIME"
  if (( code != 0 )); then
    echo "FAIL: run $n exited with status $code" >&2
    exit 1
  fi
  if [[ "$out" != "$expected" && ( "$mode" == mixed || "$out" != "picker chrome-not-found" ) ]]; then
    echo "FAIL: run $n printed an unexpected line: $out" >&2
    exit 1
  fi
  ms=$(( (end - start) * 1000 ))
  times+=("$ms")
  printf 'run %d: %.1f ms (%s)\n' "$n" "$ms" "$out"
done

sorted=(${(on)times})
count=${#sorted}
if (( count % 2 == 1 )); then
  median=${sorted[$(( (count + 1) / 2 ))]}
else
  median=$(( (sorted[count / 2] + sorted[count / 2 + 1]) / 2 ))
fi
printf 'median: %.1f ms (limit %d ms)\n' "$median" "$limit_ms"
if (( median > limit_ms )); then
  echo "FAIL: median is over the limit" >&2
  exit 1
fi
echo "ok"
