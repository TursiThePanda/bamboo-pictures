import QtQuick

// The folder dialog has to be the one of the system. On a KDE host: SCRIPT=dialog.qml scripts/test-window-native.sh <pictures> <results>
Item {
    id: t
    required property var app
    property int step: 0
    // The first dialog after a start of the system takes its time, so it gets up to twelve seconds.
    Timer {
        interval: 1500; running: true; repeat: true
        onTriggered: {
            if (t.step++ === 0) return t.app.askFolder()
            const c = shots.saveDialog("shot-dialog.png"), ok = c.startsWith("KDE") || c.startsWith("KFile") || c === "Windows dialog"
            if (!ok && t.step < 9) return
            console.info((ok ? "ok    " : "FAIL  ") + "the folder dialog is the system's: " + (c || "no dialog of the desktop"))
            console.info(ok ? "ALL PASSED" : "FAILED 1"); Qt.exit(ok ? 0 : 1)
        }
    }
}
