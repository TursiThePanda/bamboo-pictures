import QtQuick
import QtQuick.Controls.Basic

// One picture over the whole window. It grows from its tile and goes back into it.
FocusScope {
    id: root
    required property Library library
    required property Gallery gallery
    property int index: -1
    property int pictureId: 0
    readonly property bool active: index >= 0
    property real grow: 0           // 0 = in the tile, 1 = over the window
    property rect from
    property bool bare: false       // controls hidden by a click
    property bool details: false
    property real zoom: 1
    property point shift: Qt.point(0, 0)
    property bool leaving: false
    readonly property var pic: library.info(index, library.revision)
    readonly property bool controls: active && !leaving && !bare
    signal closed()
    signal askAlbum(Item item)
    visible: active

    readonly property real aspect: pic.aspect ?? 1
    readonly property size fit: { const h = Math.min(height, width / aspect); return Qt.size(h * aspect, h) }

    function start(i) { index = i; pictureId = library.info(i).id ?? 0; zoom = 1; shift = Qt.point(0, 0) }
    function tile() { const r = gallery.frameOf(index); return Qt.rect(gallery.x + r.x, gallery.y + r.y, r.width, r.height) }
    function open(i) {
        leaving = false; bare = false; details = false
        start(i); from = tile()
        forceActiveFocus()
        motion.to = 1; motion.restart()
    }
    function close() {
        if (!active || leaving) return
        zoom = 1; shift = Qt.point(0, 0); details = false
        from = tile(); leaving = true
        motion.to = 0; motion.restart()
    }
    function step(n) {
        const i = Math.max(0, Math.min(library.count - 1, index + n))
        if (i !== index && !leaving) { start(i); gallery.current = i }
    }
    function zoomAt(factor, px, py) {
        if (grow < 1) return
        const z = Math.max(1, Math.min(8, zoom * factor)), q = z / zoom, cx = px - width / 2, cy = py - height / 2
        place(z, cx - (cx - shift.x) * q, cy - (cy - shift.y) * q)
    }
    function place(z, x, y) {
        if (z <= 1.001) { zoom = 1; shift = Qt.point(0, 0); return }
        const mx = Math.max(0, (fit.width * z - width) / 2), my = Math.max(0, (fit.height * z - height) / 2)
        zoom = z; shift = Qt.point(Math.max(-mx, Math.min(mx, x)), Math.max(-my, Math.min(my, y)))
    }
    onWidthChanged: if (zoom > 1) place(zoom, shift.x, shift.y)

    NumberAnimation {
        id: motion
        target: root; property: "grow"; duration: 280
        easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] }
        onFinished: if (to === 0) { root.index = -1; root.leaving = false; root.closed() }
    }
    Connections {
        // While pictures are being read the order changes: stay on the same picture.
        target: root.library
        function onLayoutChanged() {
            if (!root.active) return
            const i = root.library.indexOf(root.pictureId)
            if (i >= 0) root.index = i
            else { motion.stop(); root.grow = 0; root.index = -1; root.leaving = false; root.closed() }
        }
    }

    Keys.onPressed: event => {
        event.accepted = true
        switch (event.key) {
        case Qt.Key_Escape: if (details) details = false; else close(); break
        case Qt.Key_Left: step(-1); break
        case Qt.Key_Right: case Qt.Key_Space: step(1); break
        case Qt.Key_S: library.star(index); break
        case Qt.Key_I: details = !details; bare = false; break
        case Qt.Key_Plus: case Qt.Key_Equal: zoomAt(1.5, width / 2, height / 2); break
        case Qt.Key_Minus: zoomAt(1 / 1.5, width / 2, height / 2); break
        case Qt.Key_0: place(1, 0, 0); break
        default: event.accepted = false
        }
    }

    Picture {
        id: art
        readonly property real t: root.grow
        x: root.from.x * (1 - t) + ((root.width - width) / 2 + root.shift.x) * t
        y: root.from.y * (1 - t) + ((root.height - height) / 2 + root.shift.y) * t
        width: root.from.width * (1 - t) + root.fit.width * root.zoom * t
        height: root.from.height * (1 - t) + root.fit.height * root.zoom * t
        aspect: root.aspect
        radius: root.library.radius * (1 - t)
        source: root.active ? root.library.thumb(root.index, 640) : ""
        // The large picture waits for the end of the animation, so decoding cannot disturb it.
        better: root.active && t === 1 ? root.library.full(root.index, large) : ""
        readonly property int large: root.zoom > 1.2 ? 8192 : Math.max(1024, Math.ceil(Math.max(root.width, root.height) * Screen.devicePixelRatio / 512) * 512)
    }
    Text { anchors.centerIn: parent; visible: root.grow === 1 && (root.pic.readable === false || art.failed); text: qsTr("This picture cannot be read"); color: Theme.dim; font.pixelSize: 15 }

    MouseArea {
        anchors.fill: parent
        property point at
        property point was
        property bool dragged
        cursorShape: root.zoom > 1 ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor
        onPressed: mouse => { at = Qt.point(mouse.x, mouse.y); was = root.shift; dragged = false; root.forceActiveFocus() }
        onPositionChanged: mouse => {
            if (root.zoom <= 1) return
            if (Math.hypot(mouse.x - at.x, mouse.y - at.y) > 4) dragged = true
            if (dragged) root.place(root.zoom, was.x + mouse.x - at.x, was.y + mouse.y - at.y)
        }
        onClicked: if (!dragged && root.grow === 1) { if (root.details) root.details = false; else root.bare = !root.bare }
        onWheel: wheel => {
            if (wheel.pixelDelta.y && !(wheel.modifiers & Qt.ControlModifier) && root.zoom > 1) root.place(root.zoom, root.shift.x + wheel.pixelDelta.x, root.shift.y + wheel.pixelDelta.y)
            else root.zoomAt(Math.exp(Math.max(-240, Math.min(240, wheel.angleDelta.y)) * 0.002), wheel.x, wheel.y)
        }
    }
    PinchHandler { target: null; onScaleChanged: delta => root.zoomAt(delta, centroid.position.x, centroid.position.y) }

    component Bar: Rectangle {
        color: "#c7101414"; radius: 24; height: 48
        opacity: root.controls ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        MouseArea { anchors.fill: parent }
    }
    component Round: IconButton { ink: "white"; implicitWidth: 38; implicitHeight: 38; corner: 19; glyphSize: 18 }
    Bar {
        x: 16; y: 16; width: Math.min(names.x + names.width + 18, root.width - 32)
        Round { x: 5; y: 5; glyph: "back"; tip: qsTr("Back"); onClicked: root.close() }
        Column {
            id: names
            x: 47; anchors.verticalCenter: parent.verticalCenter
            Text { text: root.pic.name ?? ""; color: "white"; font { pixelSize: 13; weight: Font.DemiBold } textFormat: Text.PlainText }
            Text { text: root.pic.folder ?? ""; color: "#d3dad7"; font.pixelSize: 12; textFormat: Text.PlainText }
        }
    }
    Bar {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 22 }
        width: tools.width + 10
        Row {
            id: tools
            x: 5; y: 5; spacing: 4
            Round { glyph: "back"; tip: qsTr("Previous"); enabled: root.index > 0; onClicked: root.step(-1) }
            Round { glyph: "next"; tip: qsTr("Next"); enabled: root.index < root.library.count - 1; onClicked: root.step(1) }
            Round { glyph: root.pic.starred ? "starFull" : "star"; ink: "white"; tip: root.pic.starred ? qsTr("Remove star") : qsTr("Star"); onClicked: root.library.star(root.index) }
            Round { glyph: "info"; tip: qsTr("Details"); fill: root.details ? "#33ffffff" : "transparent"; onClicked: root.details = !root.details }
            TextButton { id: albumButton; ink: "white"; implicitHeight: 38; fill: "transparent"; text: qsTr("Add to Album…"); onClicked: root.askAlbum(albumButton) }
        }
    }
    Rectangle {
        visible: root.details && root.controls
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 84 }
        width: 360; height: facts.height + 32; radius: 14; color: Theme.popup; border { width: 1; color: Theme.line }
        MouseArea { anchors.fill: parent }
        Column {
            id: facts
            x: 18; y: 16; width: parent.width - 36; spacing: 8
            Repeater {
                model: [[qsTr("Name"), root.pic.name], [qsTr("Folder"), root.pic.folder], [root.pic.fromFile ? qsTr("File date") : qsTr("Taken"), root.pic.when], [qsTr("Size"), root.pic.width ? root.pic.width + " × " + root.pic.height + ", " + root.pic.size : root.pic.size], [qsTr("Camera"), root.pic.camera]].filter(r => r[1])
                Row {
                    required property var modelData
                    Text { width: 76; text: parent.modelData[0]; color: Theme.dim; font.pixelSize: 13 }
                    Text { width: facts.width - 76; text: parent.modelData[1]; color: Theme.ink; font.pixelSize: 13; wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText }
                }
            }
        }
    }
}
