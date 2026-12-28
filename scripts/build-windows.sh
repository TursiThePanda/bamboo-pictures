#!/bin/sh
# Builds, tests and packs the Windows version. Runs in the MSYS2 UCRT64 shell:
#   scripts/build-windows.sh <folder for the build>
# Packages (prefix mingw-w64-ucrt-x86_64-): gcc cmake ninja qt6-base qt6-declarative qt6-shadertools qt6-svg
#   qt6-imageformats exiv2 kimageformats ntldd
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
out=$1; app=$out/BambooPictures
mkdir -p "$out"
cmake -S "$src" -B "$out/build" -G Ninja -DCMAKE_BUILD_TYPE=Release >"$out/cmake.log" 2>&1 || { tail -30 "$out/cmake.log"; exit 1; }
cmake --build "$out/build"
QT_QPA_PLATFORM=offscreen ctest --test-dir "$out/build" --output-on-failure
rm -rf "$app"; mkdir -p "$app"
cp "$out/build/bamboo-pictures.exe" "$src/LICENSE" "$app/"
windeployqt6 --release --no-translations --qmldir "$src/qml" "$app/bamboo-pictures.exe" >"$out/deploy.log" 2>&1 || { tail -20 "$out/deploy.log"; exit 1; }
# Qt from MSYS2 looks for these in share/qt6, the packed folder has them beside the program.
printf '[Paths]\nPrefix = .\nPlugins = .\nQmlImports = qml\n' > "$app/qt.conf"
# The picture plug-ins of KDE (HEIC, AVIF, JPEG XL, RAW) and every library outside Windows itself.
mkdir -p "$app/imageformats"
cp /ucrt64/share/qt6/plugins/imageformats/kimg_*.dll "$app/imageformats/"
find "$app" -name '*.exe' -o -name '*.dll' | xargs ntldd -R 2>/dev/null | tr '\\' '/' | grep -o -i '[a-z]:/[^ ]*/ucrt64/bin/[^ ]*\.dll' | sort -u | while read -r f; do cp -n "$(cygpath -u "$f")" "$app/"; done
du -sh "$app"
