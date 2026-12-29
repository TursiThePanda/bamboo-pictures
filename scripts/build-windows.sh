#!/bin/sh
# Builds and tests the Windows version. Runs in the MSYS2 UCRT64 shell:
#   scripts/build-windows.sh <folder for the build>     then scripts/pack-windows.sh
# Packages (prefix mingw-w64-ucrt-x86_64-): gcc cmake ninja qt6-base qt6-declarative qt6-shadertools qt6-svg
#   qt6-imageformats exiv2 pkgconf kimageformats libheif libavif libjxl libraw
# With the smaller libraries of scripts/deps-windows.sh in <folder>/deps it uses those.
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"; out=$(cd "$1" && pwd)
[ -d "$out/deps/bin" ] && export PATH="$out/deps/bin:$PATH" PKG_CONFIG_PATH="$out/deps/lib/pkgconfig:$PKG_CONFIG_PATH" CMAKE_PREFIX_PATH="$(cygpath -m "$out/deps")"
# The updater. The package of MSYS2 needs wxWidgets and OpenSSL beside it, the one of its authors is a single library.
ws=$out/winsparkle/WinSparkle-0.9.4
if [ ! -f "$ws/include/winsparkle.h" ]; then
  mkdir -p "$out/winsparkle"; zip=$out/winsparkle/WinSparkle-0.9.4.zip
  curl -fsSL -o "$zip" https://github.com/vslavik/winsparkle/releases/download/v0.9.4/WinSparkle-0.9.4.zip
  echo "6037df37fc263bd1650a1c4949681a9d40ffe991d01f35892a406cb5d103c976  $zip" | sha256sum -c - || { rm -f "$zip"; exit 1; }
  (cd "$out/winsparkle" && /c/Windows/System32/tar.exe -xf WinSparkle-0.9.4.zip)
fi
cmake -DWINSPARKLE="$(cygpath -m "$ws/x64/Release/WinSparkle.lib")" -DWINSPARKLE_INCLUDE="$(cygpath -m "$ws/include")" $BAMBOO_CMAKE -S "$src" -B "$out/build" -G Ninja -DCMAKE_BUILD_TYPE=Release >"$out/cmake.log" 2>&1 || { tail -30 "$out/cmake.log"; exit 1; }
cmake --build "$out/build"
cp "$ws/x64/Release/WinSparkle.dll" "$out/build/"
QT_QPA_PLATFORM=offscreen ctest --test-dir "$out/build" --output-on-failure
