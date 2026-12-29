#!/bin/sh
# Builds "Bamboo Pictures.app" for Apple silicon, macOS 26 or newer. Needs Xcode, nothing else.
#   mac/build.sh [--test | --dmg] [folder]     default folder: ~/.local/share/ailurus/bamboo-pictures-mac
# --test builds and runs the tests of the core and makes "Bamboo Pictures Test.app", which holds the test of the window
# and has an id, settings and a library of its own.
# BAMBOO_VERSION, BAMBOO_FEED and BAMBOO_ED_KEY replace the version, the feed of updates and its key, for a trial of an update.
# --dmg also makes the disk image of a release, "Bamboo-Pictures-<version>.dmg".
set -eu
SRC=$(cd "$(dirname "$0")" && pwd)
TEST=0 DMG=0
[ "${1:-}" = --test ] && { TEST=1; shift; }
[ "${1:-}" = --dmg ] && { DMG=1; shift; }
OUT=${1:-$HOME/.local/share/ailurus/bamboo-pictures-mac}
VERSION=${BAMBOO_VERSION:-0.2.0}
FEED=${BAMBOO_FEED:-https://github.com/TursiThePanda/bamboo-pictures/releases/latest/download/appcast.xml}
ED_KEY=${BAMBOO_ED_KEY:-$(cat "$SRC/../packaging/update-key.txt")}
ID=cz.red-panda.bamboo-pictures NAME="Bamboo Pictures" FLAGS=
[ $TEST = 1 ] && { ID=$ID.test; NAME="Bamboo Pictures Test"; ED_KEY=${BAMBOO_ED_KEY:-}; FLAGS="-D TESTING"; }
# The compiler reads a local copy: over a network share it takes files for changed during the build.
W="$OUT/work"; mkdir -p "$W"
rsync -a --delete --exclude .DS_Store "$SRC/" "$W/src/"
S="$W/src" T=arm64-apple-macos26.0
APP="$OUT/$NAME.app"
# Sparkle brings new versions. Its two services are for apps in a sandbox.
SPV=2.10.1 SP="$OUT/sparkle-2.10.1"
if [ ! -d "$SP/Sparkle.framework" ]; then
    mkdir -p "$SP"
    curl -fsSL -o "$SP/s.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$SPV/Sparkle-$SPV.tar.xz"
    echo "1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27  $SP/s.tar.xz" | shasum -a 256 -c - >/dev/null || { echo "Sparkle has a wrong checksum" >&2; rm "$SP/s.tar.xz"; exit 1; }
    tar -xJf "$SP/s.tar.xz" -C "$SP"
fi
rm -rf "${APP:?}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" "$APP/Contents/XPCServices/Bamboo Decoder.xpc/Contents/MacOS"
XPC="$APP/Contents/XPCServices/Bamboo Decoder.xpc"
pids=
swiftc -O -wmo -swift-version 6 -target $T $FLAGS -F "$SP" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks -parse-as-library "$S"/Core/*.swift "$S"/App/*.swift "$S/Decoder/DecoderProtocol.swift" -o "$APP/Contents/MacOS/Bamboo Pictures" & pids="$pids $!"
swiftc -O -wmo -swift-version 6 -target $T "$S"/Decoder/*.swift -o "$XPC/Contents/MacOS/Bamboo Decoder" & pids="$pids $!"
(mkdir -p "$W/icon"; xcrun actool "$S/AppIcon.icon" --compile "$W/icon" --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon --target-device mac \
    --output-partial-info-plist "$W/icon/partial.plist" >"$W/icon.log" || { cat "$W/icon.log"; exit 1; }) & pids="$pids $!"
if [ $TEST = 1 ]; then
    (swiftc -O -wmo -swift-version 6 -target $T "$S"/Core/*.swift "$S/Decoder/ImageDecoding.swift" "$S/Tests/main.swift" -o "$W/core-tests" && "$W/core-tests" "$W/layout.json" "$SRC/../i18n") & pids="$pids $!"
fi
for p in $pids; do wait "$p"; done
F="$APP/Contents/Frameworks/Sparkle.framework"; ditto --arch arm64 "$SP/Sparkle.framework" "$F"
rm -rf "$F/XPCServices" "$F/Versions/B/XPCServices" "$F/Headers" "$F/PrivateHeaders" "$F/Modules" "$F/Versions/B/Headers" "$F/Versions/B/PrivateHeaders" "$F/Versions/B/Modules"
cp "$SP/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
cp "$W/icon/Assets.car" "$W/icon/AppIcon.icns" "$S/../LICENSE" "$APP/Contents/Resources/" 2>/dev/null || cp "$W/icon/Assets.car" "$W/icon/AppIcon.icns" "$SRC/../LICENSE" "$APP/Contents/Resources/"
# Texts and help are shared with Linux and Windows. The .lproj folders tell macOS which languages the app has.
R="$APP/Contents/Resources"; mkdir -p "$R/Languages" "$R/Help"
cp "$SRC"/../i18n/*.json "$R/Languages/"
cp "$SRC"/../docs/help/*.md "$R/Help/"
for l in en cs de fr pl es it; do
    [ $l = en ] || { mkdir -p "$R/Help/$l"; cp "$SRC/../docs/help/$l/"*.md "$R/Help/$l/"; }
    mkdir -p "$R/$l.lproj"; cp "$S/Languages/$l.strings" "$R/$l.lproj/InfoPlist.strings"
done
sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUNDLE_ID@/$ID/g" -e "s|@FEED@|$FEED|" -e "s|@ED_KEY@|$ED_KEY|" "$S/Info.plist" > "$APP/Contents/Info.plist"
[ $TEST = 1 ] && /usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$APP/Contents/Info.plist"    # not offered in the Finder
sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUNDLE_ID@/$ID/g" "$S/Decoder/Info.plist" > "$XPC/Contents/Info.plist"
xattr -cr "$APP"
# As Bamboo Files (scripts/sign.sh there explains it): BAMBOO_SIGN_IDENTITY names a certificate and BAMBOO_SIGN_KEYCHAIN its
# keychain, a release needs them. Without them the signature is ad hoc. Its requirement then names the id, so macOS keeps the
# permissions given to the app after a new build.
sign() {    # target, id, further arguments
    t=$1 i=$2; shift 2
    if [ -n "${BAMBOO_SIGN_IDENTITY:-}" ]; then
        [ -n "${BAMBOO_SIGN_KEYCHAIN:-}" ] && set -- "$@" --keychain "$BAMBOO_SIGN_KEYCHAIN"
        codesign --force --sign "$BAMBOO_SIGN_IDENTITY" --options runtime "$@" "$t"
    else codesign --force --sign - --options runtime "$@" -r="designated => identifier \"$i\"" "$t"; fi
}
sign "$XPC" "$ID.decoder" --entitlements "$S/Decoder/Decoder.entitlements"
for f in "$F/Versions/B/Autoupdate" "$F/Versions/B/Updater.app" "$F"; do codesign --force --sign - --options runtime "$f"; done
sign "$APP" "$ID" --entitlements "$S/App.entitlements"
codesign --verify --strict --deep "$APP"
du -sh "$APP"
if [ $DMG = 1 ]; then
    rm -rf "$W/dmg"; mkdir "$W/dmg"; cp -R "$APP" "$W/dmg/"; ln -s /Applications "$W/dmg/Applications"
    hdiutil create -quiet -ov -srcfolder "$W/dmg" -volname "$NAME" -fs APFS -format ULFO "$OUT/Bamboo-Pictures-$VERSION.dmg"
    ls -lh "$OUT/Bamboo-Pictures-$VERSION.dmg"
fi
