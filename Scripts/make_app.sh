#!/usr/bin/env bash
# Assemble and ad-hoc sign MeetingScribe.app from the release build.
# Usage: bash Scripts/make_app.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "Building release binary..."
swift build -c release --product MeetingScribe

BIN="$ROOT/.build/release/MeetingScribe"
FRAMEWORK="$ROOT/.build/release/whisper.framework"
APP="$ROOT/build/MeetingScribe.app"

[ -f "$BIN" ] || { echo "error: $BIN not found" >&2; exit 1; }
[ -d "$FRAMEWORK" ] || { echo "error: $FRAMEWORK not found" >&2; exit 1; }

echo "Assembling $APP ..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/MeetingScribe"
cp "$ROOT/Resources/MeetingScribe-Info.plist" "$APP/Contents/Info.plist"
cp -R "$FRAMEWORK" "$APP/Contents/Frameworks/whisper.framework"

# The binary looks for whisper.framework via @loader_path; add the bundle's Frameworks dir too.
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/MeetingScribe" 2>/dev/null || true

echo "Signing (ad-hoc)..."
codesign --force --sign - --timestamp=none \
    "$APP/Contents/Frameworks/whisper.framework"
codesign --force --sign - --timestamp=none \
    --entitlements "$ROOT/Resources/MeetingScribe.entitlements" \
    "$APP"

echo
echo "Built $APP"
codesign -dv "$APP" 2>&1 | sed -n '1,4p' || true
echo
echo "Install:  cp -R \"$APP\" /Applications/ && open /Applications/MeetingScribe.app"
echo "First launch prompts for Microphone, Screen Recording and Calendars."
echo "Screen Recording and Automation take effect after you quit and reopen the app."
