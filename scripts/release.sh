#!/usr/bin/env bash
# Build build/TodoIsland-<version>.dmg (app + Applications shortcut, app icon as volume icon) and
# build/appcast.xml, the Sparkle feed that points at it.
# Requires the "TodoIsland Release" signing certificate, Resources/google-oauth.json, and the Sparkle EdDSA private key
# (created by Sparkle's generate_keys) in the login keychain.
# Usage: scripts/release.sh
#   then publish both files: gh release create v<version> build/TodoIsland-<version>.dmg build/appcast.xml
# Installed apps read releases/latest/download/appcast.xml, so every release must carry its appcast.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! security find-identity -p codesigning 2>/dev/null | grep -q '"TodoIsland Release"'; then
    echo "error: \"TodoIsland Release\" certificate not found; releases must keep the same signature" >&2
    exit 1
fi
if [[ ! -f Resources/google-oauth.json ]]; then
    echo "error: Resources/google-oauth.json not found; releases must bundle the Google OAuth client" >&2
    exit 1
fi

./build.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' Resources/Info.plist)"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' Resources/Info.plist)"
DMG="build/TodoIsland-$VERSION.dmg"
REPO="https://github.com/cynicalight/todo-island"

WORK="$(mktemp -d)"
trap 'hdiutil detach -quiet "$WORK/mnt" 2>/dev/null || true; rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir -p "$STAGE"
ditto build/TodoIsland.app "$STAGE/TodoIsland.app"
ln -s /Applications "$STAGE/Applications"
cp Resources/AppIcon.icns "$STAGE/.VolumeIcon.icns"

hdiutil create -quiet -volname "TodoIsland $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDRW "$WORK/rw.dmg"
mkdir "$WORK/mnt"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$WORK/mnt" "$WORK/rw.dmg"
SetFile -a C "$WORK/mnt"          # show .VolumeIcon.icns as the mounted volume's icon
hdiutil detach -quiet "$WORK/mnt"

rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
codesign --force --timestamp=none --sign "$(security find-identity -p codesigning | awk 'index($0, "\"TodoIsland Release\"") { print $2; exit }')" "$DMG"
shasum -a 256 "$DMG"

# Sparkle verifies the download with this EdDSA signature against SUPublicEDKey in Info.plist.
SPARKLE_SIGNATURE="$(.build/artifacts/sparkle/Sparkle/bin/sign_update "$DMG")"
cat > build/appcast.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>TodoIsland</title>
    <item>
      <title>TodoIsland $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>$REPO/releases/tag/v$VERSION</sparkle:releaseNotesLink>
      <enclosure url="$REPO/releases/download/v$VERSION/TodoIsland-$VERSION.dmg" $SPARKLE_SIGNATURE type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
echo "Wrote build/appcast.xml"
