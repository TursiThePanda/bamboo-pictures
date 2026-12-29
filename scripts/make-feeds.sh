#!/bin/sh
# Makes the lists of updates of a release: appcast.xml for the Mac and, when there is a setup.exe, appcast-windows.xml for
# Windows. Runs on the Mac. A release on GitHub makes the list for the Mac by itself (.github/workflows/release.yml); this is for
# doing it by hand and for Windows later.
#   scripts/make-feeds.sh <folder with Bamboo-Pictures-<version>.dmg and maybe Bamboo-Pictures-<version>-setup.exe>
# Signs with the key "bamboo-files" in the login keychain, the same as Bamboo Files; macOS asks for permission.
# KEY_FILE takes a key from a file instead, for a trial; SITE says where the files of the release will be.
set -eu
src=$(cd "$(dirname "$0")/.." && pwd); dir=$(cd "$1" && pwd)
bin=${SPARKLE:-$HOME/.local/share/ailurus/bamboo-pictures-mac/sparkle-2.10.1}/bin
dmg=$(ls "$dir"/Bamboo-Pictures-*.dmg); exe=$(ls "$dir"/Bamboo-Pictures-*-setup.exe 2>/dev/null || true)
v=$(basename "$dmg" .dmg); v=${v#Bamboo-Pictures-}
[ -z "$exe" ] || [ "$(basename "$exe")" = "Bamboo-Pictures-$v-setup.exe" ] || { echo "The two files are not of one version" >&2; exit 1; }
site=${SITE:-https://github.com/TursiThePanda/bamboo-pictures/releases/download/v$v}
page=https://github.com/TursiThePanda/bamboo-pictures/releases/tag/v$v
if [ -n "${KEY_FILE:-}" ]; then set -- --ed-key-file "$KEY_FILE"; else set -- --account bamboo-files; fi
notes=$(awk '/^- /{ if (!l) print "<ul>"; l = 1; print "<li>" substr($0, 3) "</li>"; next } { if (l) print "</ul>"; l = 0 } NF { print "<p>" $0 "</p>" } END { if (l) print "</ul>" }' "$src/docs/release-notes/$v.md")
feed() { # file for-the-system attributes
    sig=$("$bin/sign_update" "$@" -p "$file")
    cat <<X
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Bamboo Pictures</title>
<item>
<title>$v</title>
<pubDate>$(LC_ALL=C date -R)</pubDate>
<link>$page</link>
<sparkle:version>$v</sparkle:version>
<sparkle:shortVersionString>$v</sparkle:shortVersionString>
$system
<description><![CDATA[$notes]]></description>
<enclosure url="$site/$(basename "$file")" length="$(stat -f %z "$file")" type="application/octet-stream" sparkle:edSignature="$sig" $more/>
</item>
</channel>
</rss>
X
}
file=$dmg system="<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>" more=
feed "$@" > "$dir/appcast.xml"
"$bin/sign_update" "$@" "$dir/appcast.xml"      # the app takes only a signed list
feeds=appcast.xml
if [ -n "$exe" ]; then
    file=$exe system= more='sparkle:os="windows-x64" sparkle:installerArguments="/S /RUN" '
    feed "$@" > "$dir/appcast-windows.xml"; feeds="$feeds appcast-windows.xml"
fi
for f in $feeds; do xmllint --noout "$dir/$f"; grep -q 'edSignature="[^"]\{80,\}"' "$dir/$f"; done
(cd "$dir" && shasum -a 256 Bamboo-Pictures-*)
