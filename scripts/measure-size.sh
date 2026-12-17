#!/usr/bin/env bash
# Sizes build/LinkFork.app (T-5). Usage: measure-size.sh [--build]
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root" || exit 1
limit_kb=10240

if [ "${1:-}" = "--build" ]; then
  "$root/scripts/build-app.sh" || { echo "FAIL: scripts/build-app.sh failed" >&2; exit 1; }
fi

app="$root/build/LinkFork.app"
[ -d "$app" ] || { echo "FAIL: $app does not exist (run with --build)" >&2; exit 1; }

kb="$(du -sk "$app" | awk '{print $1}')"
case "$kb" in
  ''|*[!0-9]*) echo "FAIL: du gave no number" >&2; exit 1 ;;
esac

echo "bundle size: $kb KB (limit $limit_kb KB)"
if [ "$kb" -gt "$limit_kb" ]; then
  echo "FAIL: bundle is over the limit" >&2
  exit 1
fi
echo "ok"
