#!/bin/sh
# Signs a built app and the parts inside it, in place.
#   mac/sign.sh <Bamboo Pictures.app>
# BAMBOO_SIGN_IDENTITY is the name or fingerprint of a certificate and BAMBOO_SIGN_KEYCHAIN its keychain; a release needs them.
# It is the certificate of Bamboo Files: macOS then knows a new version as the same app, and no other program can pass for it.
# Without them the signature is ad hoc. Its requirement then names the id, so macOS keeps the permissions after a new build.
set -eu
APP=$1 SRC=$(cd "$(dirname "$0")" && pwd)
ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")
XPC="$APP/Contents/XPCServices/Bamboo Decoder.xpc" F="$APP/Contents/Frameworks/Sparkle.framework"
sign() {    # target, id, entitlements
    if [ -n "${BAMBOO_SIGN_IDENTITY:-}" ]; then
        t=$1 e=$3; set --
        [ -n "${BAMBOO_SIGN_KEYCHAIN:-}" ] && set -- --keychain "$BAMBOO_SIGN_KEYCHAIN"
        codesign --force --sign "$BAMBOO_SIGN_IDENTITY" --options runtime "$@" --entitlements "$e" "$t"
    else codesign --force --sign - --options runtime --entitlements "$3" -r="designated => identifier \"$2\"" "$1"; fi
}
sign "$XPC" "$ID.decoder" "$SRC/Decoder/Decoder.entitlements"
for f in "$F/Versions/B/Autoupdate" "$F/Versions/B/Updater.app" "$F"; do codesign --force --sign - --options runtime "$f"; done
sign "$APP" "$ID" "$SRC/App.entitlements"
codesign --verify --strict --deep "$APP"
