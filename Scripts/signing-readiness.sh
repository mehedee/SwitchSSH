#!/bin/zsh
set -u

if ! xcodebuild -version >/dev/null 2>&1 && [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

BUNDLE_ID="${BUNDLE_ID:-com.workerslab.switchssh}"
ICLOUD_CONTAINER="${ICLOUD_CONTAINER:-iCloud.$BUNDLE_ID}"

echo "SwitchSSH signing readiness"
echo ""
if xcodebuild -version 2>/dev/null; then
  echo "[ready] Full Xcode"
else
  echo "[missing] Full Xcode"
fi

IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null)
if print -r -- "$IDENTITIES" | grep -q "Developer ID Application"; then
  echo "[ready] Developer ID Application identity"
  print -r -- "$IDENTITIES" | grep "Developer ID Application"
else
  echo "[missing] Developer ID Application identity and private key"
fi

if [[ -n "${APPLE_TEAM_ID:-}" ]]; then echo "[ready] APPLE_TEAM_ID=$APPLE_TEAM_ID"; else echo "[missing] APPLE_TEAM_ID"; fi
if [[ -n "${PROVISIONING_PROFILE:-}" && -f "$PROVISIONING_PROFILE" ]]; then echo "[ready] CloudKit provisioning profile"; else echo "[missing] PROVISIONING_PROFILE for $BUNDLE_ID and $ICLOUD_CONTAINER"; fi
if [[ -n "${NOTARY_PROFILE:-}" ]] && xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then echo "[ready] notarytool Keychain profile"; else echo "[missing] working NOTARY_PROFILE"; fi

echo ""
echo "Signing can run after every item reports ready: ./Scripts/package-signed-dmg.sh"
