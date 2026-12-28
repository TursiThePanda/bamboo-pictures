import QtQuick

// Measures frames while a big library moves: --script tests/speed.qml <folder>. Only a real graphics card gives a meaningful answer.
Item {
    id: t
    required property var app
    property var times: []
    property int step: -1
    property real began: Date.now()
    property real speed: 0
    property real way: 1
    readonly property var steps: [["standing still", "tiles", 0], ["slow scroll", "tiles", 1500], ["fast scroll", "tiles", 12000], ["very fast scroll", "tiles", 120000], ["fast scroll, squares", "squares", 12000], ["fast scroll, list", "list", 12000]]
    function report() {
        const a = times.slice(3).sort((x, y) => x - y), n = a.length
        console.info(steps[step][0] + ": " + n + " frames, median " + a[n >> 1].toFixed(1) + " ms, 99 % " + a[Math.floor(n * 0.99)].toFixed(1) + " ms, worst " + a[n - 1].toFixed(1) + " ms, over 20 ms: " + a.filter(x => x > 20).length)
    }
    Timer { id: ready; interval: 100; running: true; repeat: true; onTriggered: if (!app.library.scanning && app.library.count) { stop(); console.info(app.library.count + " pictures ready after " + ((Date.now() - t.began) / 1000).toFixed(1) + " s, screen " + Screen.refreshRate + " Hz"); t.next() } }
    Timer { id: end; interval: 3500; onTriggered: { frames.stop(); t.report(); t.next() } }
    function next() {
        if (++step >= steps.length) { const d = Date.now(); app.library.group = "month"; const e = Date.now(); app.library.search = "p1"; const f = Date.now(); app.library.search = ""; console.info("grouping " + (e - d) + " ms, search " + (f - e) + " ms"); Qt.exit(0); return }
        app.library.mode = steps[step][1]; speed = steps[step][2]; pane.contentY = 0; times = []; frames.restart(); end.restart()
    }
    property var pane: { let p = null; const find = i => { for (const c of i.children ?? []) { if (c.contentY !== undefined && c.contentHeight !== undefined && !p) p = c; } }; find(app.gallery); return p }
    FrameAnimation { id: frames; onTriggered: { t.times.push(frameTime * 1000); t.pane.contentY = Math.min(t.pane.contentHeight - t.pane.height, t.pane.contentY + t.speed * frameTime) } }
}
