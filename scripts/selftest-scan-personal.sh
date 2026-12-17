#!/usr/bin/env bash
# Test of scripts/scan-personal.sh. Test terms are built at run time from
# two parts so that the scan of scripts/ never finds them in this file.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
scan="$root/scripts/scan-personal.sh"

fail() { echo "selftest-scan-personal: FAIL: $*" >&2; exit 1; }

"$root/scripts/build-app.sh" >/dev/null

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Refuses with no argument.
if "$scan" >/dev/null 2>&1; then fail "ran with no terms file"; fi

# Refuses with a terms file inside the checkout.
if "$scan" "$root/README.md" >/dev/null 2>&1; then fail "accepted a terms file inside the checkout"; fi

# Refuses with a missing terms file.
if "$scan" "$tmp/absent.txt" >/dev/null 2>&1; then fail "accepted a missing terms file"; fi

# Passes with a made-up term over the whole scope.
a='zq-no-such'; b='term-4711'; term="$a-$b"
printf '%s\n' "$term" > "$tmp/pass.txt"
out="$("$scan" "$tmp/pass.txt" 2>&1)" || fail "made-up term was found: $out"
case "$out" in *"$term"*) fail "output holds the term";; esac

# The scope holds the scripts themselves and the bundle.
list="$("$scan" --list)"
printf '%s\n' "$list" | grep -qx 'scripts/scan-personal.sh' || fail "scan script not in scope"
printf '%s\n' "$list" | grep -qx 'scripts/selftest-scan-personal.sh' || fail "selftest not in scope"
printf '%s\n' "$list" | grep -q '^build/LinkFork.app/Contents/MacOS/' || fail "bundle binary not in scope"

# Fails on a word the README holds, printing the file and a count, not the term.
c='Gate'; d='keeper'; word="$c$d"
printf '%s\n' "$word" > "$tmp/fail.txt"
rc=0
out="$("$scan" "$tmp/fail.txt" 2>&1)" || rc=$?
[ "$rc" -ne 0 ] || fail "README word was not found"
printf '%s\n' "$out" | grep -Eq '^README\.md: [0-9]+$' || fail "README.md and a count not printed"
case "$out" in *"$word"*) fail "output holds the term";; esac

# --list never names the harness, the records or the engine state.
if [ -n "$(git ls-files .claude)" ]; then
  if printf '%s\n' "$list" | grep -Eq '^(\.claude|factory|\.bf)/'; then
    fail "--list names a file of the harness, records or engine state"
  fi
fi

# README headings, in order.
heads="$(grep -E '^## ' README.md | head -n 4 | tr '\n' '|')"
[ "$heads" = '## Build|## Install|## First open|## Default browser|' ] || fail "README headings: $heads"

echo "selftest-scan-personal: ok"
