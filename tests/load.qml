import QtQuick
import QtTest

// Measures a large library: time of reading it, frames and memory while scrolling and in the viewer. It changes nothing in the
// folder. scripts/measure.sh <folder with pictures> <folder for results>
TestCase {
    id: t
    required property var app
    name: "load"
    when: false
    property var frames: []
    property real began: Date.now()
    FrameAnimation { running: true; onTriggered: t.frames.push(frameTime * 1000) }
    Timer { interval: 100; running: true; onTriggered: { try { t.run() } catch (e) { console.info("FAIL exception " + e + " " + e.stack) } Qt.exit(0) } }
    function named(item, n) { if (item.objectName === n) return item; for (const c of item.children ?? []) { const f = named(c, n); if (f) return f } return null }
    function tell(what) {
        const f = frames.slice(1).sort((a, b) => a - b), m = shots.memory()
        console.info("MEASURE " + ((Date.now() - began) / 1000).toFixed(1) + " s  " + what + ": memory " + m[0] + " MB, peak " + m[1] + " MB, frames " + f.length + (f.length ? ", 99 % under " + f[Math.floor(f.length * 0.99)].toFixed(0) + " ms, worst " + f[f.length - 1].toFixed(0) + " ms, over 50 ms: " + f.filter(x => x > 50).length : ""))
        frames = []
    }
    function run() {
        const lib = app.library, pane = named(app.gallery, "pane"), view = app.viewer
        tell("start")
        for (let n = 0; n < 6000 && (lib.scanning || !lib.total); ++n) { wait(50); if (n % 200 === 199) tell("reading, " + lib.total) }
        tell("read, " + lib.total + " pictures"); lib.scope = "all"; lib.mode = "tiles"; wait(1500); tell("still")
        // Two windows a second for new previews, then through everything.
        for (let n = 0; n < 40; ++n) { pane.contentY = Math.min(pane.contentHeight - pane.height, pane.contentY + pane.height / 2); wait(250) }
        tell("slow scrolling"); const step = (pane.contentHeight - pane.height - pane.contentY) / 600
        for (let n = 0; n < 600; ++n) { pane.contentY = Math.min(pane.contentHeight - pane.height, pane.contentY + step); wait(16); if (n % 100 === 99) tell("fast scrolling, " + (n + 1)) }
        wait(4000); tell("rest")
        view.open(Math.min(lib.count - 1, 40)); wait(600)
        for (let n = 1; n <= 100; ++n) { view.step(1); wait(150); if (n % 25 === 0) tell("viewer, " + n) }
        view.zoomAt(4, 500, 400); wait(1500); tell("viewer, zoomed"); view.close(); wait(4000); tell("rest")
        const at = Date.now(); lib.search = "img"; const a = Date.now(); lib.search = ""; const b = Date.now(); lib.group = "month"; const c = Date.now(); lib.group = "none"
        console.info("MEASURE search " + (a - at) + " ms, back " + (b - a) + " ms, groups " + (c - b) + " ms"); wait(10000); tell("rest")
    }
}
