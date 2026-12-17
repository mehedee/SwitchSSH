#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
BUNDLE_ID="${BUNDLE_ID:-com.workerslab.switchssh}"
HELP_BUNDLE_ID="${HELP_BUNDLE_ID:-$BUNDLE_ID.help}"
APP_VERSION="${APP_VERSION:-0.1.0}"
APP_BUILD="${APP_BUILD:-1}"
BUILD=$(cd "$ROOT" && swift build -c release --show-bin-path)
DIST="$ROOT/dist"
STAGE="$ROOT/.dmg-stage"
ICON_SOURCE="$ROOT/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
README_SOURCE="$ROOT/Resources/Distribution-ReadMe.md"
ICONSET="$ROOT/.dmg-icon.iconset"
RESOURCE_BUNDLE="$BUILD/SwitchSSH_SwitchSSH.bundle"
OUTPUT="$DIST/SwitchSSH-$APP_VERSION-arm64.dmg"

# A local review build must leave existing installers and their staging area intact.
if [[ "${SWITCHSSH_APP_ONLY:-0}" == 1 ]]; then
  mkdir -p "$ROOT/.build"
  STAGE=$(mktemp -d "$ROOT/.build/local-app.XXXXXXXX")
  ICONSET="$STAGE/SwitchSSH.iconset"
  DIST="$STAGE"
else
  rm -rf "$DIST" "$STAGE" "$ICONSET"
fi
APP="$STAGE/SwitchSSH.app"
mkdir -p "$DIST" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ICONSET"
[[ -s "$README_SOURCE" ]] || { echo "Distribution README is missing: $README_SOURCE" >&2; exit 1; }
cp "$README_SOURCE" "$DIST/ReadMe.md"

cd "$ROOT"
swift build -c release
HELP_BOOK=$(HELP_BUNDLE_ID="$HELP_BUNDLE_ID" APP_VERSION="$APP_VERSION" APP_BUILD="$APP_BUILD" "$ROOT/Scripts/build-help-book.sh")
cp "$BUILD/SwitchSSH" "$APP/Contents/MacOS/SwitchSSH"
[[ -d "$RESOURCE_BUNDLE" ]] || { echo "Required SwiftPM resource bundle is missing: $RESOURCE_BUNDLE" >&2; exit 1; }
ditto "$RESOURCE_BUNDLE" "$APP/Contents/Resources/SwitchSSH_SwitchSSH.bundle"
ditto "$HELP_BOOK" "$APP/Contents/Resources/SwitchSSH.help"

for spec in '16 icon_16x16.png' '32 icon_16x16@2x.png' '32 icon_32x32.png' '64 icon_32x32@2x.png' '128 icon_128x128.png' '256 icon_128x128@2x.png' '256 icon_256x256.png' '512 icon_256x256@2x.png' '512 icon_512x512.png' '1024 icon_512x512@2x.png'; do
  size=${spec%% *}
  name=${spec#* }
  sips -z "$size" "$size" "$ICON_SOURCE" --out "$ICONSET/$name" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/SwitchSSH.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDisplayName</key><string>SwitchSSH</string>
  <key>CFBundleExecutable</key><string>SwitchSSH</string>
  <key>CFBundleIconFile</key><string>SwitchSSH.icns</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>SwitchSSH</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleVersion</key><string>$APP_BUILD</string>
  <key>CFBundleHelpBookFolder</key><string>SwitchSSH.help</string>
  <key>CFBundleHelpBookName</key><string>$HELP_BUNDLE_ID</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><false/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 WorkersLab. All rights reserved.</string>
</dict></plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Resources/SwitchSSH.help/Contents/Info.plist" >/dev/null
[[ -s "$APP/Contents/Resources/SwitchSSH.help/Contents/Resources/en.lproj/SwitchSSH.cshelpindex" ]] || { echo "Packaged Help index is missing." >&2; exit 1; }
[[ -s "$APP/Contents/Resources/SwitchSSH.help/Contents/Resources/en.lproj/SwitchSSH.helpindex" ]] || { echo "Packaged compatibility Help index is missing." >&2; exit 1; }

# Runtime icon selection is optional, but a release must contain every icon the
# persisted AppIconChoice model can reference. Fail here instead of shipping a
# bundle that only works because the developer machine has a build-path copy.
for icon in \
  IconTerminalKey IconSshTunnel IconAgentOrbit IconRepositoryBridge IconCoffeeTerminal \
  IconPhpTerminal IconNodeTerminal IconReactTerminal IconPythonTerminal IconGoTerminal; do
  [[ -s "$APP/Contents/Resources/SwitchSSH_SwitchSSH.bundle/$icon.png" ||
     -s "$APP/Contents/Resources/SwitchSSH_SwitchSSH.bundle/Contents/Resources/$icon.png" ]] || {
    echo "Required packaged icon is missing: $icon.png" >&2
    exit 1
  }
done

if [[ "${SWITCHSSH_APP_ONLY:-0}" == 1 ]]; then
  echo "$APP"
  exit 0
fi

ln -s /Applications "$STAGE/Applications"
cp "$README_SOURCE" "$STAGE/ReadMe.md"
cat > "$STAGE/Install SwitchSSH.txt" <<'GUIDE'
Install SwitchSSH

1. Drag SwitchSSH.app onto the Applications shortcut.
2. Open SwitchSSH from your Applications folder.
3. Eject this installer when you are finished.

This development build is not Apple-notarized. If macOS blocks the first launch,
Control-click SwitchSSH in Applications, choose Open, then confirm Open. Do not
re-sign or alter the application bundle; request a fresh DMG if integrity fails.
GUIDE

# The Finder window opens with only the application, Applications shortcut,
# and this guide. Keeping the staging folder separate prevents build artifacts
# from appearing in the installer.
hdiutil create -volname "SwitchSSH" -srcfolder "$STAGE" -ov -format UDZO -imagekey zlib-level=9 "$OUTPUT"
rm -rf "$ICONSET" "$STAGE"
echo "Created $OUTPUT"
