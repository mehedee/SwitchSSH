#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
SOURCE="$ROOT/Sources/SwitchSSH/Resources/SwitchSSH.help"
OUTPUT_ROOT="$ROOT/.build/helpbook"
OUTPUT="$OUTPUT_ROOT/SwitchSSH.help"
LOCALE="$OUTPUT/Contents/Resources/en.lproj"
INDEX="$LOCALE/SwitchSSH.cshelpindex"
LEGACY_INDEX="$LOCALE/SwitchSSH.helpindex"
HELP_BUNDLE_ID="${HELP_BUNDLE_ID:-com.workerslab.switchssh.help}"
APP_VERSION="${APP_VERSION:-0.1.0}"
APP_BUILD="${APP_BUILD:-1}"

[[ -d "$SOURCE" ]] || { echo "Help Book source is missing: $SOURCE" >&2; exit 1; }
command -v hiutil >/dev/null || { echo "hiutil is required to build SwitchSSH Help." >&2; exit 1; }

rm -rf "$OUTPUT_ROOT"
mkdir -p "$OUTPUT_ROOT"
ditto "$SOURCE" "$OUTPUT"

plutil -replace CFBundleIdentifier -string "$HELP_BUNDLE_ID" "$OUTPUT/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$OUTPUT/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$APP_BUILD" "$OUTPUT/Contents/Info.plist"

# Keep the AppleTitle identifier synchronized when a packaging build overrides
# the application bundle identifier.
/usr/bin/sed -i '' -E 's/content="[^"]*switchssh\.help"/content="'"$HELP_BUNDLE_ID"'"/' "$LOCALE/index.html"

/usr/bin/hiutil -I corespotlight -Caf "$INDEX" "$LOCALE"
[[ -s "$INDEX" ]] || { echo "hiutil did not create a usable Help index: $INDEX" >&2; exit 1; }

# Keep the requested legacy index beside the modern Core Spotlight index for
# older Help Viewer consumers. Both files are regenerated from the same HTML.
/usr/bin/hiutil -I lsm -Caf "$LEGACY_INDEX" "$LOCALE"
[[ -s "$LEGACY_INDEX" ]] || { echo "hiutil did not create the compatibility Help index: $LEGACY_INDEX" >&2; exit 1; }

INDEXED_FILES=$(/usr/bin/hiutil -I corespotlight -Ff "$INDEX")
INDEXED_ANCHORS=$(/usr/bin/hiutil -I corespotlight -Af "$INDEX")
grep -q "index.html" <<< "$INDEXED_FILES" || { echo "Help index does not contain index.html" >&2; exit 1; }
grep -qx "index" <<< "$INDEXED_ANCHORS" || { echo "Help index does not contain the index anchor" >&2; exit 1; }

echo "$OUTPUT"
