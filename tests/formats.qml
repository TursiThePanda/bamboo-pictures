import QtQuick

// Decodes every picture of a small folder: --script tests/formats.qml <folder>
Item {
    id: t
    required property var app
    property int todo: -1
    property int bad: 0
    function say(i, ok) { const p = app.library.info(i); console.info((ok && p.width ? "ok    " : "FAIL  ") + p.name + " " + p.width + " x " + p.height); if (!ok || !p.width) ++bad; if (--todo === 0) { console.info(bad ? "FAILED " + bad : "ALL PASSED"); Qt.exit(bad ? 1 : 0) } }
    Timer { interval: 300; running: true; repeat: true; onTriggered: if (!app.library.scanning && app.library.count) { stop(); t.todo = app.library.count; all.model = app.library.count } }
    Repeater {
        id: all
        Image { required property int index; source: t.app.library.full(index, 1024); asynchronous: true; onStatusChanged: if (status === Image.Ready || status === Image.Error) t.say(index, status === Image.Ready); Component.onCompleted: if (!t.app.library.info(index).width) t.say(index, false) }
    }
}
