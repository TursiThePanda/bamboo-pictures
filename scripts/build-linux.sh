#!/bin/sh
# Builds and tests in the container. The source may be on the NAS, the build folder is on the local disk.
#   podman build -t localhost/bamboo-pictures-build:44 packaging     (once)
#   scripts/build-linux.sh [build folder]
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$HOME/.local/share/ailurus/bamboo-pictures/build}
mkdir -p "$out"
exec podman run --rm --security-opt label=disable -v "$src":/src:ro -v "$out":/build localhost/bamboo-pictures-build:44 sh -c '
  cmake -S /src -B /build -G Ninja -DCMAKE_BUILD_TYPE=Release >/build/cmake.log 2>&1 || { tail -30 /build/cmake.log; exit 1; }
  # The home folder is on a real disk: on the layers of a container nothing can be moved to the Trash.
  cmake --build /build && mkdir -p /build/home/.local/share && HOME=/build/home QT_QPA_PLATFORM=offscreen ctest --test-dir /build --output-on-failure'
