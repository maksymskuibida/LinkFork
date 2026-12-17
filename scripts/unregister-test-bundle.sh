#!/bin/sh
# Unregisters the test bundle from Launch Services. Usage: unregister-test-bundle.sh [bundle]
# Always exits 0, so an exit trap that calls it never fails because of it.
root="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd -P)"
bundle="${1:-$root/build/test/LinkFork.app}"
if [ -d "$bundle" ]; then
  abs="$(cd "$bundle" 2>/dev/null && pwd -P)"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "${abs:-$bundle}" >/dev/null 2>&1
fi
exit 0
