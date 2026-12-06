#!/usr/bin/env bash
# Build a universal TodoIsland.app into ./build. Usage: ./build.sh [--run]
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64 --arch x86_64
PRODUCTS="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
APP="build/TodoIsland.app"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$PRODUCTS/TodoIsland" "$APP/Contents/MacOS/TodoIsland"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [[ -f Resources/google-oauth.json ]]; then
    cp Resources/google-oauth.json "$APP/Contents/Resources/google-oauth.json"
fi
# ditto keeps the framework's Versions symlinks.
ditto "$PRODUCTS/Sparkle.framework" "$SPARKLE"
# The XPC services are only needed by sandboxed apps.
rm -rf "$SPARKLE/Versions/B/XPCServices" "$SPARKLE/XPCServices"
# Readable by every user regardless of the builder's umask (copies keep these modes on install).
chmod -R u=rwX,go=rX "$APP"

# Signing identity, first found wins:
#   1. $SIGN_IDENTITY
#   2. "TodoIsland Release" — the self-signed release certificate (see README). Releases must use it:
#      macOS keys Accessibility / Screen Recording grants to the signing certificate, so a constant
#      certificate keeps those grants across updates.
#   3. any "Apple Development" certificate
#   4. ad-hoc ("-"): runs, but macOS asks for permissions again after every build.
# Self-signed certificates are untrusted, so look them up without `-v` and sign by SHA-1.
find_identity() {
    security find-identity -p codesigning 2>/dev/null | awk -v name="$1" 'index($0, "\"" name) { print $2; exit }'
}
IDENTITY="${SIGN_IDENTITY:-$(find_identity "TodoIsland Release")}"
IDENTITY="${IDENTITY:-$(find_identity "Apple Development")}"
# Inside-out: Sparkle's helpers, the framework, then the app. Sparkle checks that an update is
# signed by the same certificate as the running app, so all of it uses one identity.
sign() { codesign --force --options runtime --timestamp=none --sign "${IDENTITY:--}" "$@"; }
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign --entitlements Resources/TodoIsland.entitlements "$APP"
echo "Built $APP (signed with: $(codesign -dvv "$APP" 2>&1 | awk -F= '/^Authority=/ {print $2; exit}' || true))"

if [[ "${1:-}" == "--run" ]]; then
    pkill -x TodoIsland 2>/dev/null || true
    open "$APP"
fi
