#!/bin/sh
# Runs tests/window.qml in a hidden screen in the container. test-window.sh <folder with pictures> <folder for results>
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
build=${BUILD:-$HOME/.local/share/ailurus/bamboo-pictures/build}
mkdir -p "$2"
exec podman run --rm --security-opt label=disable -v "$src":/src:ro -v "$build":/build:ro -v "$1":/pictures:ro -v "$2":/out localhost/bamboo-pictures-build:44 sh -c '
  # A copy: the test moves pictures to the Trash and back.
  mkdir -p /out/share && export XDG_DATA_HOME=/out/share
  cd /out && rm -rf data own shot-*.png && cp -r /pictures own && export QT_QPA_PLATFORM=xcb QSG_RHI_BACKEND=opengl LIBGL_ALWAYS_SOFTWARE=1 QT_FORCE_STDERR_LOGGING=1
  timeout 170 xvfb-run -a -s "-screen 0 1280x800x24" /build/bamboo-pictures --data /out/data --script /src/tests/window.qml /out/own 2>&1 || echo "FAIL the program ended with $?"'
