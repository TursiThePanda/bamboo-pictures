#!/bin/sh
# Makes "Bamboo-Pictures-<version>.dmg" and its .sha256 from a built app.
#   mac/make-dmg.sh <Bamboo Pictures.app> <folder for the image>
set -eu
APP=$1 OUT=$(cd "$2" && pwd)
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
[ "$(get CFBundleIdentifier)" = cz.red-panda.bamboo-pictures ] || { echo "$APP is not the app of a release" >&2; exit 1; }
DMG="Bamboo-Pictures-$(get CFBundleShortVersionString).dmg"
W=$(mktemp -d "${TMPDIR:-/tmp}/bamboo-dmg.XXXXXX"); trap 'rm -rf "$W"' EXIT
ditto "$APP" "$W/Bamboo Pictures.app"; ln -s /Applications "$W/Applications"
hdiutil create -quiet -ov -srcfolder "$W" -volname "Bamboo Pictures" -fs APFS -format ULFO "$OUT/$DMG"
(cd "$OUT" && shasum -a 256 "$DMG" | tee "$DMG.sha256")
