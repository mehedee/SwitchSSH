#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
: "${DEVELOPER_ID_APPLICATION:?Set DEVELOPER_ID_APPLICATION to the full Developer ID Application identity}"
: "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID}"
BUNDLE_ID="${BUNDLE_ID:-com.workerslab.switchssh}"
APP_VERSION="${APP_VERSION:-0.1.0}"
APP_BUILD="${APP_BUILD:-1}"
ICLOUD_CONTAINER="${ICLOUD_CONTAINER:-iCloud.$BUNDLE_ID}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
PROVISIONING_PROFILE="${PROVISIONING_PROFILE:-}"
WORK="$ROOT/.signed-stage"
MOUNT="$WORK/mount"
ENTITLEMENTS="$WORK/SwitchSSH.entitlements"
PROFILE_PLIST="$WORK/SwitchSSH.provisioning.plist"
UNSIGNED_OUTPUT="$ROOT/dist/SwitchSSH-$APP_VERSION-arm64.dmg"
OUTPUT="$ROOT/dist/SwitchSSH-$APP_VERSION-arm64-signed.dmg"

command -v codesign >/dev/null
if ! xcodebuild -version >/dev/null 2>&1 && [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
xcodebuild -version >/dev/null || { echo "Full Xcode must be installed." >&2; exit 1; }
security find-identity -v -p codesigning | grep -F "$DEVELOPER_ID_APPLICATION" >/dev/null || { echo "Developer ID identity is not installed in Keychain." >&2; exit 1; }

BUNDLE_ID="$BUNDLE_ID" HELP_BUNDLE_ID="$BUNDLE_ID.help" APP_VERSION="$APP_VERSION" APP_BUILD="$APP_BUILD" "$ROOT/Scripts/package-dmg.sh"
rm -rf "$WORK"; mkdir -p "$MOUNT"
hdiutil attach "$UNSIGNED_OUTPUT" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
cp -R "$MOUNT/SwitchSSH.app" "$WORK/SwitchSSH.app"
hdiutil detach "$MOUNT" >/dev/null
sed -e "s/TEAM_ID/$APPLE_TEAM_ID/g" -e "s/BUNDLE_ID/$BUNDLE_ID/g" -e "s#ICLOUD_CONTAINER#$ICLOUD_CONTAINER#g" "$ROOT/Config/SwitchSSH.entitlements.template" > "$ENTITLEMENTS"
plutil -lint "$ENTITLEMENTS" >/dev/null
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$WORK/SwitchSSH.app/Contents/Info.plist"
plutil -replace CFBundleHelpBookName -string "$BUNDLE_ID.help" "$WORK/SwitchSSH.app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID.help" "$WORK/SwitchSSH.app/Contents/Resources/SwitchSSH.help/Contents/Info.plist"
if [[ -n "$PROVISIONING_PROFILE" ]]; then
  [[ -f "$PROVISIONING_PROFILE" ]] || { echo "PROVISIONING_PROFILE does not exist: $PROVISIONING_PROFILE" >&2; exit 1; }
  security cms -D -i "$PROVISIONING_PROFILE" > "$PROFILE_PLIST"
  PROFILE_APP_ID=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$PROFILE_PLIST")
  PROFILE_TEAM_ID=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.team-identifier' "$PROFILE_PLIST")
  PROFILE_ICLOUD_CONTAINER=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.icloud-container-identifiers:0' "$PROFILE_PLIST")
  [[ "$PROFILE_APP_ID" == "$APPLE_TEAM_ID.$BUNDLE_ID" ]] || { echo "Provisioning profile App ID mismatch: $PROFILE_APP_ID" >&2; exit 1; }
  [[ "$PROFILE_TEAM_ID" == "$APPLE_TEAM_ID" ]] || { echo "Provisioning profile Team ID mismatch: $PROFILE_TEAM_ID" >&2; exit 1; }
  [[ "$PROFILE_ICLOUD_CONTAINER" == "$ICLOUD_CONTAINER" ]] || { echo "Provisioning profile iCloud container mismatch: $PROFILE_ICLOUD_CONTAINER" >&2; exit 1; }
  cp "$PROVISIONING_PROFILE" "$WORK/SwitchSSH.app/Contents/embedded.provisionprofile"
else
  echo "Warning: no provisioning profile supplied. CloudKit entitlement validation may fail for Developer ID distribution." >&2
fi

find "$WORK/SwitchSSH.app/Contents/Resources" -type d \( -name '*.bundle' -o -name '*.help' \) -print0 | while IFS= read -r -d '' bundle; do
  if [[ -f "$bundle/Contents/Info.plist" ]]; then
    codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID_APPLICATION" "$bundle"
  fi
done
codesign --force --timestamp --options runtime --entitlements "$ENTITLEMENTS" --sign "$DEVELOPER_ID_APPLICATION" "$WORK/SwitchSSH.app"
codesign --verify --deep --strict --verbose=2 "$WORK/SwitchSSH.app"
# Gatekeeper reports an otherwise valid Developer ID app as "Unnotarized"
# until Apple's notary service accepts the enclosing distribution artifact.
# Enforce Gatekeeper assessment after notarization instead of failing here.

mkdir -p "$WORK/dmg"
cp -R "$WORK/SwitchSSH.app" "$WORK/dmg/"
cp "$ROOT/dist/ReadMe.md" "$WORK/dmg/ReadMe.md"
ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -volname "SwitchSSH" -srcfolder "$WORK/dmg" -ov -format UDZO "$OUTPUT" >/dev/null
codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$OUTPUT"
if [[ -n "$NOTARY_PROFILE" ]]; then
  xcrun notarytool submit "$OUTPUT" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$OUTPUT"
  xcrun stapler validate "$OUTPUT"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$OUTPUT"
else
  echo "Signed DMG created without notarization. Set NOTARY_PROFILE to submit and staple."
fi
shasum -a 256 "$OUTPUT" > "$OUTPUT.sha256"
echo "Created $OUTPUT"
