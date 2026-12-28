import QtQuick

// On a KDE host the folder dialog has to be KDE's own: SCRIPT=dialog.qml scripts/test-window-native.sh <pictures> <results>
Item {
    id: t
    required property var app
    property int step: 0
    property int failed: 0
    function check(what) { const c = shots.saveDialog("shot-dialog" + step + ".png"); const ok = c.startsWith("KDE") || c.startsWith("KFile"); console.info((ok ? "ok    " : "FAIL  ") + what + ": " + (c || "no dialog of the desktop")); if (!ok) ++failed }
    Timer {
        interval: 1800; running: true; repeat: true
        onTriggered: {
            if (t.step === 0) t.app.askFolder()
            else { t.check("the folder dialog is KDE's"); console.info(t.failed ? "FAILED " + t.failed : "ALL PASSED"); Qt.exit(t.failed) }
            ++t.step
        }
    }
}
