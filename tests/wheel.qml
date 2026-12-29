import QtQuick

// What a real wheel does to the list; tests/wheel.py turns it through KWin. No QtTest here: it brings a mouse of its own, and what is
// tested is how the app knows one. Run by scripts/test-window-native.sh with SCRIPT=wheel.qml PLAY=wheel.py.
Item {
    id: t
    required property var app
    property var pane: named(app.gallery, "pane")
    property var stops: []
    property real last: 0
    property int still: 0
    property int waited: 0
    function named(item, n) { if (item.objectName === n) return item; for (const c of item.children ?? []) { const f = named(c, n); if (f) return f } return null }
    Component.onCompleted: { app.library.mode = "tiles"; app.library.tileSize = 2.4 }
    Timer {
        interval: 100; running: true; repeat: true
        onTriggered: {
            const y = t.pane.contentY
            t.still = y === t.last ? t.still + 1 : 0; t.last = y
            if (t.still === 5 && y > (t.stops[t.stops.length - 1] ?? 0)) t.stops.push(y)
            if (++t.waited < 150 && t.stops.length < 2) return
            const pages = t.stops.map(s => s / t.pane.height), ok = pages.length === 2 && pages[0] > 3 && pages[1] - pages[0] > 3
            console.info((ok ? "ok    " : "FAIL  ") + "quick strokes of six notches go far: " + pages.map(p => p.toFixed(1)).join(", ") + " pages of " + (t.app.library.length / t.pane.height).toFixed(1))
            console.info(ok ? "ALL PASSED" : "FAILED 1"); Qt.exit(ok ? 0 : 1)
        }
    }
}
