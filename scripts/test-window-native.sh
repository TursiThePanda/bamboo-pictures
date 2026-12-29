#!/bin/sh
# The same window test on a KDE host: real graphics card, the user's own colours, no window on the desktop.
# test-window-native.sh <folder with pictures> <folder for results>
# COPIES=1 puts some pictures there twice, for SCRIPT=copies.qml.
# SCRIPT names another test, PLAY a program that runs beside it: SCRIPT=wheel.qml PLAY=wheel.py turns a real wheel.
set -e
script=${SCRIPT:-window.qml}
src=$(cd "$(dirname "$0")/.." && pwd)
build=${BUILD:-$HOME/.local/share/ailurus/bamboo-pictures/build}
mkdir -p "$2"; cd "$2"; rm -rf data share own; mkdir share; rm -f shot-*.png
cp -r "$1" own # a copy: the test moves pictures to the Trash and back
[ -z "$COPIES" ] || { n=0; for p in own/Mountains/*.jpg; do n=$((n + 1)); [ $n -le 5 ] || break; cp -p "$p" "own/Phone/$(basename "$p" .jpg) (1).jpg"; [ $((n % 2)) = 0 ] || cp "$p" own/Desert/; done; }
[ -z "$PLAY" ] || play="python3 \"$src/tests/$PLAY\" &"
cat > run.sh <<X
#!/bin/sh
export QT_QPA_PLATFORM=wayland QT_FORCE_STDERR_LOGGING=1 XDG_CURRENT_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6
export XDG_DATA_HOME="$2/share" # so that its Trash is not the one of the user
$play
timeout 150 "$build/bamboo-pictures" --data "$2/data" --script "$src/tests/$script" "$2/own" >log.txt 2>&1 || echo "FAIL the program ended with \$?" >>log.txt
X
chmod +x run.sh
env -u DISPLAY -u WAYLAND_DISPLAY KWIN_WAYLAND_NO_PERMISSION_CHECKS=1 timeout 160 dbus-run-session kwin_wayland --virtual --width 1280 --height 860 --no-lockscreen --socket bamboo-test --exit-with-session "$2/run.sh" >kwin.txt 2>&1 || true
cat log.txt
