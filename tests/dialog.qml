import QtQuick

// The folder dialog has to be the one of the system. On a KDE host: SCRIPT=dialog.qml scripts/test-window-native.sh <pictures> <results>
Item {
    id: t
    required property var app
    property int step: 0
    property int failed: 0
    function check(what) { const c = shots.saveDialog("shot-dialog" + step + ".png"); const ok = c.startsWith("KDE") || c.startsWith("KFile") || c === "Windows dialog"; console.info((ok ? "ok    " : "FAIL  ") + what + ": " + (c || "no dialog of the desktop")); if (!ok) ++failed }
    Timer {
        interval: 1800; running: true; repeat: true
        onTriggered: {
            if (t.step === 0) t.app.askFolder()
            else { t.check("the folder dialog is the system's"); console.info(t.failed ? "FAILED " + t.failed : "ALL PASSED"); Qt.exit(t.failed) }
            ++t.step
        }
    }
}
