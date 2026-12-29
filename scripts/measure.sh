#!/bin/sh
# Measures a large library with tests/load.qml. On Linux in a hidden KDE session with the real graphics card.
# measure.sh <folder with pictures> <folder for results>      KEEP=1 uses the index and previews of the last run
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
build=${BUILD:-$HOME/.local/share/ailurus/bamboo-pictures/build}
mkdir -p "$2/share"; cd "$2"; [ -n "$KEEP" ] || rm -rf data
cat > run.sh <<X
#!/bin/sh
export QT_QPA_PLATFORM=wayland QT_FORCE_STDERR_LOGGING=1 XDG_CURRENT_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6 XDG_DATA_HOME="$2/share"
timeout ${LIMIT:-500} "$build/bamboo-pictures" --data "$2/data" --script "$src/tests/load.qml" "$1" >log.txt 2>&1 || echo "FAIL the program ended with \$?" >>log.txt
X
chmod +x run.sh
env -u DISPLAY -u WAYLAND_DISPLAY KWIN_WAYLAND_NO_PERMISSION_CHECKS=1 timeout $((${LIMIT:-500} + 10)) dbus-run-session kwin_wayland --virtual --width 1920 --height 1200 --no-lockscreen --socket bamboo-measure-$$ --exit-with-session "$2/run.sh" >kwin.txt 2>&1 || true
grep -E "MEASURE|FAIL|rror" log.txt
