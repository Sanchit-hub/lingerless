#!/bin/zsh
# Builds two throwaway test apps into build/fixtures:
#   FakeTray.app     – LSUIElement menu-bar app (like Cloudflare WARP)
#   FakeSticky.app   – same, but meant to be run by a KeepAlive LaunchAgent so it relaunches itself
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/fixtures
mkdir -p "$OUT"
for NAME in FakeTray FakeSticky FakeStubborn FakeSlow; do
  APP="$OUT/$NAME.app"
  rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
  swiftc -O Scripts/fixtures/FakeTray.swift -o "$APP/Contents/MacOS/$NAME"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string dev.lingerless.fixture.$NAME" \
    -c "Add :CFBundleName string $NAME" -c "Add :CFBundleExecutable string $NAME" \
    -c "Add :CFBundlePackageType string APPL" -c "Add :LSUIElement bool true" "$APP/Contents/Info.plist" >/dev/null
  codesign --force --sign - "$APP" 2>/dev/null
  echo "Built $APP"
done
