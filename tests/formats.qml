import QtQuick

// Decodes every picture of a small folder: --script tests/formats.qml <folder>
// The folder needs one picture of every kind in "kinds". A kind without a decoder is not listed at all, so it is looked for.
Item {
    id: t
    required property var app
    property int todo: -1
    property int bad: 0
    readonly property var kinds: ["jpg", "png", "gif", "bmp", "tiff", "webp", "heic", "avif", "jxl"]
    function say(i, ok) { const p = app.library.info(i); console.info((ok && p.width ? "ok    " : "FAIL  ") + p.name + " " + p.width + " x " + p.height); if (!ok || !p.width) ++bad; if (--todo === 0) { console.info(bad ? "FAILED " + bad : "ALL PASSED"); Qt.exit(bad ? 1 : 0) } }
    Timer { interval: 300; running: true; repeat: true; onTriggered: if (!app.library.scanning && app.library.count) {
            stop()
            const names = []; for (let i = 0; i < app.library.count; ++i) names.push(app.library.info(i).name)
            for (const k of t.kinds) if (!names.some(n => n.endsWith("." + k))) { console.info("FAIL  no picture of the kind " + k); ++t.bad }
            t.todo = app.library.count; all.model = app.library.count } }
    Repeater {
        id: all
        Image { required property int index; source: t.app.library.full(index, 1024); asynchronous: true; onStatusChanged: if (status === Image.Ready || status === Image.Error) t.say(index, status === Image.Ready); Component.onCompleted: if (!t.app.library.info(index).width) t.say(index, false) }
    }
}
