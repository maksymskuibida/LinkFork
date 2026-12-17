#!/usr/bin/env bash
# Checks build/LinkFork.app and build/test/LinkFork.app. Usage: check-bundle.sh [--build]
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

if [ "${1:-}" = "--build" ]; then
  "$root/scripts/build-app.sh" || { echo "FAIL: scripts/build-app.sh failed" >&2; exit 1; }
fi

release_app="$root/build/LinkFork.app"
test_app="$root/build/test/LinkFork.app"
failed=0

ok()   { echo "ok:   $1"; }
fail() { echo "FAIL: $1" >&2; failed=1; }

# Per bundle state, set by select_bundle.
app="" plist="" bin="" label=""
select_bundle() { # path, label
  app="$1"; label="$2"
  plist="$app/Contents/Info.plist"
  bin="$app/Contents/MacOS/LinkFork"
}
check() { # description, command...
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$label: $d"; else fail "$label: $d"; fi
}
pl() { plutil -extract "$1" raw -o - "$plist" 2>/dev/null; }
expect() { # description, keypath, value
  local v; v="$(pl "$2")" || v=""
  if [ "$v" = "$3" ]; then ok "$label: $1"; else fail "$label: $1 (got '$v')"; fi
}
absent() { # description, keypath
  if pl "$2" >/dev/null; then fail "$label: $1"; else ok "$label: $1"; fi
}

check_common() { # the agent-app, signature, file and library checks
  check "codesign --verify --strict passes" codesign --verify --strict "$app"
  local dv
  dv="$(codesign -dv --verbose=2 "$app" 2>&1 || true)"
  if printf '%s\n' "$dv" | grep -q '^Signature=adhoc'; then ok "$label: signature is ad hoc"; else fail "$label: signature is ad hoc"; fi
  if printf '%s\n' "$dv" | grep -E 'flags=' | grep -q 'runtime'; then ok "$label: hardened runtime flag is set"; else fail "$label: hardened runtime flag is set"; fi
  local ent
  ent="$(codesign --display --entitlements - "$app" 2>&1 | grep -v -e '^Executable=' || true)"
  if [ -z "$ent" ]; then ok "$label: no entitlements"; else fail "$label: entitlements present: $ent"; fi

  expect "CFBundleIconName is AppIcon" CFBundleIconName AppIcon
  expect "CFBundleIconFile is AppIcon" CFBundleIconFile AppIcon
  check "Assets.car exists" test -s "$app/Contents/Resources/Assets.car"
  check "AppIcon.icns exists" test -s "$app/Contents/Resources/AppIcon.icns"
  expect "LSUIElement is true" LSUIElement true
  expect "LSMinimumSystemVersion is 14.0" LSMinimumSystemVersion 14.0

  local actual expected
  actual="$(cd "$app" && find . -mindepth 1 \( -type f -o -type l \) | sed 's|^\./||' | grep -v '^Contents/_CodeSignature/' | LC_ALL=C sort)"
  expected="$(printf '%s\n' Contents/Info.plist Contents/MacOS/LinkFork Contents/Resources/en.lproj/InfoPlist.strings Contents/Resources/en.lproj/Localizable.strings Contents/Resources/Assets.car Contents/Resources/AppIcon.icns | LC_ALL=C sort)"
  if [ "$actual" = "$expected" ]; then ok "$label: bundle holds only binary, Info.plist, en.lproj strings and _CodeSignature"; else fail "$label: bundle contents differ: $(echo "$actual" | tr '\n' ' ')"; fi
  check "_CodeSignature exists" test -d "$app/Contents/_CodeSignature"

  if [ -f "$bin" ]; then
    local bad
    bad="$(otool -L "$bin" | tail -n +2 | awk '{print $1}' | grep -v -e '^/usr/lib/' -e '^/System/' || true)"
    if [ -z "$bad" ]; then ok "$label: otool -L lists only /usr/lib and /System libraries"; else fail "$label: otool -L foreign libraries: $(echo "$bad" | tr '\n' ' ')"; fi
  else
    fail "$label: binary exists"
  fi
}

for b in "$release_app" "$test_app"; do
  if [ ! -d "$b" ]; then
    fail "bundle exists at $b"
    exit 1
  fi
done

select_bundle "$release_app" release
check_common
absent "no LinkForkTestBuild key" LinkForkTestBuild
expect "URL name is local.LinkFork.web" CFBundleURLTypes.0.CFBundleURLName local.LinkFork.web
absent "document type has no LSHandlerRank" CFBundleDocumentTypes.0.LSHandlerRank
expect "CFBundleIdentifier is local.LinkFork" CFBundleIdentifier local.LinkFork
expect "URL types role is Viewer" CFBundleURLTypes.0.CFBundleTypeRole Viewer
expect "URL scheme 0 is http" CFBundleURLTypes.0.CFBundleURLSchemes.0 http
expect "URL scheme 1 is https" CFBundleURLTypes.0.CFBundleURLSchemes.1 https
expect "document types role is Viewer" CFBundleDocumentTypes.0.CFBundleTypeRole Viewer
expect "document type 0 is public.html" CFBundleDocumentTypes.0.LSItemContentTypes.0 public.html
expect "document type 1 is public.xhtml" CFBundleDocumentTypes.0.LSItemContentTypes.1 public.xhtml

select_bundle "$test_app" test
check_common
expect "LinkForkTestBuild is true" LinkForkTestBuild true
expect "CFBundleIdentifier is local.LinkFork.test" CFBundleIdentifier local.LinkFork.test
expect "URL name is local.LinkFork.test.url" CFBundleURLTypes.0.CFBundleURLName local.LinkFork.test.url
expect "URL scheme 0 is http" CFBundleURLTypes.0.CFBundleURLSchemes.0 http
expect "URL scheme 1 is https" CFBundleURLTypes.0.CFBundleURLSchemes.1 https
expect "URL types role is Viewer" CFBundleURLTypes.0.CFBundleTypeRole Viewer
expect "document types role is Viewer" CFBundleDocumentTypes.0.CFBundleTypeRole Viewer
expect "document type name is local.LinkFork.test.html" CFBundleDocumentTypes.0.CFBundleTypeName local.LinkFork.test.html
expect "document LSHandlerRank is None" CFBundleDocumentTypes.0.LSHandlerRank None
expect "document type 0 is public.html" CFBundleDocumentTypes.0.LSItemContentTypes.0 public.html
expect "document type 1 is public.xhtml" CFBundleDocumentTypes.0.LSItemContentTypes.1 public.xhtml
test_strings="$test_app/Contents/Resources/en.lproj/InfoPlist.strings"
release_strings="$release_app/Contents/Resources/en.lproj/InfoPlist.strings"
if cmp -s "$test_strings" "$root/Resources/TestBundle/en.lproj/InfoPlist.strings"; then ok "test: InfoPlist.strings equals the test strings file"; else fail "test: InfoPlist.strings equals the test strings file"; fi
if cmp -s "$test_strings" "$release_strings"; then fail "test: InfoPlist.strings differs from the release bundle's"; else ok "test: InfoPlist.strings differs from the release bundle's"; fi

exit "$failed"
