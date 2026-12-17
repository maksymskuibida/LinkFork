#!/usr/bin/env bash
# Builds the ad-hoc signed build/LinkFork.app from this checkout.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

# Toolchain check: Swift 6.2 or later.
version_line="$(swift --version 2>&1 | head -n 2 | tr '\n' ' ')"
version="$(printf '%s' "$version_line" | sed -n 's/.*Swift version \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')"
major="${version%%.*}"
minor="${version#*.}"
if [ -z "$version" ] || [ "$major" -lt 6 ] || { [ "$major" -eq 6 ] && [ "$minor" -lt 2 ]; }; then
  echo "build-app.sh: Swift 6.2 or later is required, found: ${version:-unknown}" >&2
  exit 1
fi

# The app icon (D-28): compiling the Icon Composer file needs actool from the full Xcode.
icon_src="$root/Resources/AppIcon.icon"
icon_tmp=""
if [ -d "$icon_src" ]; then
  if ! xcrun --find actool >/dev/null 2>&1; then
    if [ -d "$root/build/test/LinkFork.app" ]; then
      "$root/scripts/unregister-test-bundle.sh" "$root/build/test/LinkFork.app" || true
    fi
    rm -rf "$root/build/LinkFork.app" "$root/build/test"
    echo "build-app.sh: actool not found; compiling Resources/AppIcon.icon needs the full Xcode 26 or later, not only the command line tools" >&2
    exit 1
  fi
  icon_tmp="$(mktemp -d)"
  trap 'rm -rf "$icon_tmp"' EXIT
fi

swift build --disable-sandbox -c release --product LinkFork \
  -Xswiftc -file-prefix-map -Xswiftc "$root=." \
  -Xswiftc -gnone \
  -Xlinker -oso_prefix -Xlinker "$root"

bin_dir="$(swift build --disable-sandbox -c release --product LinkFork --show-bin-path)"
binary="$bin_dir/LinkFork"
[ -f "$binary" ] || { echo "build-app.sh: built binary not found at $binary" >&2; exit 1; }

app="$root/build/LinkFork.app"
# No bundle but LinkFork.app may stay in build/ or build/test/.
for stale in "$root"/build/*.app "$root"/build/test/*.app; do
  [ -e "$stale" ] || continue
  [ "$(basename "$stale")" = "LinkFork.app" ] && continue
  rm -rf "$stale"
done
test_app="$root/build/test/LinkFork.app"
if [ -d "$test_app" ]; then
  "$root/scripts/unregister-test-bundle.sh" "$test_app" || true
fi
rm -rf "$app" "$root/build/test"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/LinkFork"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp -R "$root/Resources/en.lproj" "$app/Contents/Resources/en.lproj"

if [ -n "$icon_tmp" ]; then
  xcrun actool "$icon_src" --compile "$icon_tmp" --output-format human-readable-text \
    --output-partial-info-plist "$icon_tmp/partial.plist" --app-icon AppIcon --include-all-app-icons \
    --enable-on-demand-resources NO --development-region en --target-device mac \
    --minimum-deployment-target 14.0 --platform macosx >/dev/null
  [ -f "$icon_tmp/Assets.car" ] || { echo "build-app.sh: actool produced no Assets.car" >&2; exit 1; }
  [ -f "$icon_tmp/AppIcon.icns" ] || { echo "build-app.sh: actool produced no AppIcon.icns" >&2; exit 1; }
  [ "$(plutil -extract CFBundleIconName raw -o - "$icon_tmp/partial.plist" 2>/dev/null)" = "AppIcon" ] || { echo "build-app.sh: actool partial plist does not name AppIcon" >&2; exit 1; }
  cp "$icon_tmp/Assets.car" "$icon_tmp/AppIcon.icns" "$app/Contents/Resources/"
fi

strip -x -S "$app/Contents/MacOS/LinkFork"

# The test bundle: a copy of the unsigned bundle with its own names, the test key and the test strings (D-19, D-20).
mkdir -p "$root/build/test"
cp -R "$app" "$test_app"
test_plist="$test_app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.LinkFork.test "$test_plist"
plutil -replace CFBundleURLTypes.0.CFBundleURLName -string local.LinkFork.test.url "$test_plist"
plutil -replace CFBundleDocumentTypes.0.CFBundleTypeName -string local.LinkFork.test.html "$test_plist"
plutil -replace CFBundleDocumentTypes.0.LSHandlerRank -string None "$test_plist"
plutil -insert LinkForkTestBuild -bool true "$test_plist"
cp "$root/Resources/TestBundle/en.lproj/InfoPlist.strings" "$test_app/Contents/Resources/en.lproj/InfoPlist.strings"

for b in "$app" "$test_app"; do
  codesign --force --options runtime --sign - --timestamp=none "$b"
  codesign --verify --strict "$b"
done

echo "$app"
