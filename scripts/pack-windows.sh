#!/bin/sh
# Packs the built Windows program with exactly the libraries it needs. Runs in the MSYS2 UCRT64 shell:
#   scripts/pack-windows.sh <folder for the build>     (after scripts/build-windows.sh)
# Every run makes a new folder pack-<time> with BambooPictures/ and a .zip.
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
out=$1; pack=$out/pack-$(date +%Y%m%d-%H%M%S); app=$pack/BambooPictures
qt=/ucrt64/share/qt6
mkdir -p "$app/platforms" "$app/imageformats" "$app/sqldrivers" "$app/qml/QtQuick/Controls"
cp "$out/build/bamboo-pictures.exe" "$src/LICENSE" "$app/"
strip "$app/bamboo-pictures.exe"
cp $qt/plugins/platforms/qwindows.dll "$app/platforms/"
cp $qt/plugins/sqldrivers/qsqlite.dll "$app/sqldrivers/"
for f in qjpeg qgif qwebp qtiff kimg_heif kimg_avif kimg_jxl kimg_raw; do cp $qt/plugins/imageformats/$f.dll "$app/imageformats/"; done
cp -r $qt/qml/QtQml $qt/qml/QML "$app/qml/"
for f in $qt/qml/QtQuick/*; do [ -f "$f" ] && cp "$f" "$app/qml/QtQuick/"; done
for d in Templates Window Dialogs Layouts; do [ -d $qt/qml/QtQuick/$d ] && cp -r $qt/qml/QtQuick/$d "$app/qml/QtQuick/"; done
for f in $qt/qml/QtQuick/Controls/*; do [ -f "$f" ] && cp "$f" "$app/qml/QtQuick/Controls/"; done
cp -r $qt/qml/QtQuick/Controls/Basic $qt/qml/QtQuick/Controls/impl "$app/qml/QtQuick/Controls/"
# Qt from MSYS2 looks for these in share/qt6, here they are beside the program.
printf '[Paths]\nPrefix = .\nPlugins = .\nQmlImports = qml\n' > "$app/qt.conf"
# Libraries of the program, of the plug-ins, and of those libraries, until nothing new comes.
todo=$(find "$app" -name '*.exe' -o -name '*.dll')
while [ -n "$todo" ]; do
  new=
  for n in $(objdump -p $todo | sed -n 's/.*DLL Name: //p' | sort -u); do
    from=/ucrt64/bin/$n; [ -e "$out/deps/bin/$n" ] && from=$out/deps/bin/$n
    if [ -e "$from" ] && [ ! -e "$app/$n" ]; then cp "$from" "$app/"; new="$new $app/$n"; fi
    case $n in api-ms-*|ext-ms-*) ;; *) [ -e "$app/$n" ] || [ -e "/c/Windows/System32/$n" ] || { echo "Missing library: $n"; exit 1; };; esac
  done
  todo=$new
done
cd "$pack"
/c/Windows/System32/tar.exe -a -cf BambooPictures.zip BambooPictures
# Smaller, but takes about two minutes: scripts/pack-windows.sh <folder> 7z
[ "$2" = 7z ] && /c/Windows/System32/tar.exe -a -cf BambooPictures.7z BambooPictures
du -sm BambooPictures*
echo "$app"
