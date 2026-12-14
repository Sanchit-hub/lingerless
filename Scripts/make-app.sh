#!/bin/zsh
# Builds build/Lingerless.app (menu-bar only, universal arm64 + x86_64) and build/Lingerless-<version>.zip.
#   ./Scripts/make-app.sh            universal release build
#   ARCH=native ./Scripts/make-app.sh   faster, this Mac's architecture only
# Set SIGN_ID="Developer ID Application: ..." to sign for distribution; default is ad-hoc.
# SWIFT_BUILD_FLAGS is passed to every `swift build` (Homebrew uses --disable-sandbox).
# NO_ZIP=1 skips the zip.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"
if [[ "${ARCH:-universal}" == "native" ]]; then ARCH_FLAGS=(); else ARCH_FLAGS=(--arch arm64 --arch x86_64); fi
ARCH_FLAGS+=(${=SWIFT_BUILD_FLAGS:-})
swift build -c release "${ARCH_FLAGS[@]}" --product LingerlessApp
swift build -c release "${ARCH_FLAGS[@]}" --product lingerless
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
APP=build/Lingerless.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/LingerlessApp" "$APP/Contents/MacOS/Lingerless"
cp "$BIN/lingerless" "$APP/Contents/Resources/lingerless"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Lingerless</string>
  <key>CFBundleDisplayName</key><string>Lingerless</string>
  <key>CFBundleIdentifier</key><string>dev.lingerless.app</string>
  <key>CFBundleExecutable</key><string>Lingerless</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Sanchit Thareja. MIT License.</string>
</dict></plist>
PLIST
SIGN_ID="${SIGN_ID:--}"
if [[ "$SIGN_ID" == "-" ]]; then
  codesign --force --sign - "$APP/Contents/Resources/lingerless"
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP/Contents/Resources/lingerless"
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Lingerless"))"
[[ -n "${NO_ZIP:-}" ]] && exit 0
ZIP="build/Lingerless-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Zipped $ZIP"
shasum -a 256 "$ZIP"
