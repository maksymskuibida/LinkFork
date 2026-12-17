#!/usr/bin/env bash
# Checks README.md: the six sections in order, no download link, example domains only,
# and that the Rules example, saved as rules.json, is read by the resolve mode with no error.
#   check-readme.sh [--build]   (with --build, runs scripts/build-app.sh first)
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root" || exit 1
readme="$root/README.md"

fail() { echo "check-readme.sh: FAIL: $1" >&2; exit 1; }

if [ "${1:-}" = "--build" ]; then
  scripts/build-app.sh >/dev/null || fail "scripts/build-app.sh failed"
elif [ "$#" -gt 0 ]; then
  echo "usage: check-readme.sh [--build]" >&2
  exit 2
fi

[ -f "$readme" ] || fail "README.md is missing"

# 1. The five sections, in order.
got="$(grep '^## ' "$readme" | tr '\n' '|')"
want="## Build|## Install|## First open|## Default browser|## Rules|## License|"
[ "$got" = "$want" ] || fail "sections: want '$want', found '$got'"

# 2. Build and First open name the script and hold no download link.
section() { awk -v h="## $1" '$0 == h {on=1; next} /^## / {on=0} on' "$readme"; }
for name in "Build" "First open"; do
  section "$name" | grep -q 'scripts/build-app\.sh' || fail "section '$name' does not name scripts/build-app.sh"
done
for name in "Build" "Install" "First open"; do
  if section "$name" | grep -Eiq 'https?://|www\.|download|\.dmg|\.zip|\.pkg'; then
    fail "section '$name' holds a download link"
  fi
done

# 3. Every dotted host-like token in the whole README (prose and code, any top-level
#    domain) is reserved, or on a short allowlist of non-host names that really occur.
hosts="$(grep -Eo '[A-Za-z0-9*_-]+(\.[A-Za-z0-9_-]+)+' "$readme" \
  | sed -E 's/^\*\.//' | tr 'A-Z' 'a-z' | sort -u)"
[ -n "$hosts" ] || fail "no example host found in README.md"
while IFS= read -r h; do
  if [[ "$h" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then continue; fi
  case "$h" in
    example.com|example.org|example.net|*.example.com|*.example.org|*.example.net) ;;
    *.example|*.invalid|*.test) ;;
    rules.json|build-app.sh|unregister-test-bundle.sh|linkfork.app|local.linkfork) ;;
    coreservices.framework|launchservices.framework) ;;
    *) fail "host-like token '$h' is not a reserved example domain or an allowed name" ;;
  esac
done <<< "$hosts"

# 3b. First open holds a Profile access heading; Rules holds one example of each R-22 form and names the catch-all.
section "First open" | grep -qx '### Profile access' || fail "First open has no '### Profile access' heading"
rules_json="$(section "Rules" | awk '/^```json[[:space:]]*$/ {on=1; next} /^```/ && on {exit} on')"
printf '%s\n' "$rules_json" | grep -Eq '"match": *"\*\*\.' || fail "Rules example has no '**.' host rule"
printf '%s\n' "$rules_json" | grep -Eq '"match": *"\*\.' || fail "Rules example has no '*' label rule"
printf '%s\n' "$rules_json" | grep -Eq '"match": *"[^"]*/[^"]*\*"' || fail "Rules example has no path rule ending in '/*'"
printf '%s\n' "$rules_json" | grep -Eq '"match": *"\*\*"' && fail "Rules example holds a '**' rule"
section "Rules" | grep -Fq '"match": "**"' || fail "Rules does not name the catch-all \"match\": \"**\""

# 3c. Install names the test copy, its default-browser warning and the cleanup script; nothing says it takes no links.
for needle in 'LinkFork Test' 'Default web browser' 'scripts/unregister-test-bundle.sh'; do
  section "Install" | grep -Fq "$needle" || fail "Install does not name '$needle'"
done
grep -Eiq 'takes no links|take no links' "$readme" && fail "README says the test copy takes no links"

# 4. The first json block of the Rules section, saved as rules.json, reads with no error.
# The test bundle, since it honours the folder switches below (D-19).
app="$root/build/test/LinkFork.app/Contents/MacOS/LinkFork"
[ -x "$app" ] || fail "$app is missing (run scripts/build-app.sh or pass --build)"
work="$(mktemp -d "${TMPDIR:-/tmp}/check-readme.XXXXXX")" || fail "no temporary folder"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/support" "$work/chrome" "$work/logs"
section "Rules" | awk '/^```json[[:space:]]*$/ {on=1; next} /^```/ && on {exit} on' > "$work/support/rules.json"
[ -s "$work/support/rules.json" ] || fail "the Rules section has no json block"
out="$(LINKFORK_SUPPORT_DIR="$work/support" LINKFORK_CHROME_DATA="$work/chrome" \
  LINKFORK_LOG_DIR="$work/logs" "$app" --resolve https://example.com)" \
  || fail "the resolve mode exited with an error"
[ -n "$out" ] || fail "the resolve mode printed no line"
case "$out" in
  *rules-broken*) fail "the Rules example is read as broken: $out" ;;
esac

echo "check-readme.sh: ok ($out)"
