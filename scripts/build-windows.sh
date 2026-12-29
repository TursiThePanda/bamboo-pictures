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
cmake -S "$src" -B "$out/build" -G Ninja -DCMAKE_BUILD_TYPE=Release >"$out/cmake.log" 2>&1 || { tail -30 "$out/cmake.log"; exit 1; }
cmake --build "$out/build"
QT_QPA_PLATFORM=offscreen ctest --test-dir "$out/build" --output-on-failure
