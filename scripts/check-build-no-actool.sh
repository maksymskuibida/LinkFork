#!/usr/bin/env bash
# Proves the missing-actool path: with a stub xcrun that fails for `--find actool`,
# scripts/build-app.sh exits 1, names Xcode and leaves no bundle.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/xcrun" <<'EOF'
#!/bin/sh
if [ "$1" = "--find" ] && [ "$2" = "actool" ]; then
  exit 1
fi
exec /usr/bin/xcrun "$@"
EOF
chmod +x "$tmp/xcrun"

PATH="$tmp:$PATH" "$root/scripts/build-app.sh" >"$tmp/out" 2>"$tmp/err"
status=$?

failed=0
if [ "$status" -eq 1 ]; then echo "ok:   build exited with status 1"; else echo "FAIL: build exited with status $status, expected 1" >&2; failed=1; fi
if grep -q 'Xcode' "$tmp/err"; then echo "ok:   error output names Xcode"; else echo "FAIL: error output does not name Xcode" >&2; failed=1; fi
for b in "$root/build/LinkFork.app" "$root/build/test/LinkFork.app"; do
  if [ -e "$b" ]; then echo "FAIL: $b exists" >&2; failed=1; else echo "ok:   no $b"; fi
done
exit "$failed"
