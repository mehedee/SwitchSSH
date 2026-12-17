#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
BUNDLE_ID="${BUNDLE_ID:-com.workerslab.switchssh}"
APP_VERSION="${APP_VERSION:-0.1.1}"
APP_BUILD="${APP_BUILD:-2}"
BASE_DMG="$ROOT/dist/SwitchSSH-$APP_VERSION-arm64.dmg"
OUTPUT="$ROOT/dist/SwitchSSH-$APP_VERSION-arm64-tester.dmg"
WORK="$ROOT/.tester-stage"
MOUNT="$WORK/mount"
PAYLOAD="$WORK/payload"
APP="$PAYLOAD/SwitchSSH.app"

cleanup() {
  if mount | grep -F " on $MOUNT " >/dev/null 2>&1; then hdiutil detach "$MOUNT" >/dev/null || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

BUNDLE_ID="$BUNDLE_ID" HELP_BUNDLE_ID="$BUNDLE_ID.help" APP_VERSION="$APP_VERSION" APP_BUILD="$APP_BUILD" \
  "$ROOT/Scripts/package-dmg.sh"

rm -rf "$WORK"
mkdir -p "$MOUNT" "$PAYLOAD"
hdiutil attach "$BASE_DMG" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
ditto "$MOUNT/SwitchSSH.app" "$APP"
ditto "$MOUNT/ReadMe.md" "$PAYLOAD/ReadMe.md"
hdiutil detach "$MOUNT" >/dev/null

# An ad-hoc signature seals the tester payload and catches transit corruption.
# It is intentionally not represented as Developer ID or notarization.
# Sign only nested bundles that have bundle metadata. SwiftPM's processed
# resource directory has a `.bundle` suffix but no Info.plist or executable;
# the outer application signature seals those files.
find "$APP/Contents/Resources" -type d \( -name '*.bundle' -o -name '*.help' \) -print0 | \
  while IFS= read -r -d '' bundle; do
    if [[ -f "$bundle/Contents/Info.plist" ]]; then codesign --force --sign - "$bundle" >/dev/null; fi
  done
codesign --force --sign - "$APP" >/dev/null
codesign --verify --deep --strict --verbose=2 "$APP"

ln -s /Applications "$PAYLOAD/Applications"
cat > "$PAYLOAD/Tester Notes.txt" <<'NOTES'
SwitchSSH Tester Build

1. Drag SwitchSSH.app to Applications.
2. Control-click SwitchSSH in Applications, choose Open, and confirm Open.
3. Do not run codesign or modify the app bundle.

This build is ad-hoc signed for integrity testing, but it is not yet notarized by
Apple. A Developer ID signed and notarized build will remove this extra first-run
step after the paid Apple Developer membership and certificate are available.
NOTES

rm -f "$OUTPUT"
hdiutil create -volname "SwitchSSH Tester" -srcfolder "$PAYLOAD" -ov -format UDZO -imagekey zlib-level=9 "$OUTPUT" >/dev/null
codesign --force --sign - "$OUTPUT" >/dev/null
shasum -a 256 "$OUTPUT" > "$OUTPUT.sha256"

echo "Created $OUTPUT"
echo "Checksum: $(cat "$OUTPUT.sha256")"
