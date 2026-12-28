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
    signal askMenu()
    signal trash()
    signal dragged(Item art)
    function toggleDetails() { details = bare || !details; bare = false }
    function toggleFilm() { library.viewerFilm = bare || !library.viewerFilm; bare = false }
    visible: active

    readonly property real aspect: pic.aspect ?? 1
    // The details come in from the right and the picture moves over.
    readonly property bool aside: details && !bare && active && !leaving
    property real slide: aside ? 1 : 0
    Behavior on slide { NumberAnimation { duration: 280; easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] } } }
    readonly property real room: width - 290 * slide
    // A row of small pictures under the open one.
    readonly property bool film: library.viewerFilm && !bare && active && !leaving
    property real rise: film ? 1 : 0
    Behavior on rise { NumberAnimation { duration: 280; easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] } } }
    readonly property real tall: height - 96 * rise
    readonly property size fit: { const h = Math.min(tall, room / aspect); return Qt.size(h * aspect, h) }

    function start(i) { index = i; pictureId = library.info(i).id ?? 0; goHome() }
    function tile() { const r = gallery.frameOf(index); return Qt.rect(gallery.x + r.x, gallery.y + r.y, r.width, r.height) }
    function open(i) {
        leaving = false; bare = false; details = false
        start(i); from = tile()
        forceActiveFocus()
        motion.to = 1; motion.restart()
    }
    // At once, for a picture that comes from outside or back from the Trash.
    function show(i) {
        if (!library.count || i < 0) return
        motion.stop(); leaving = false; bare = false
        if (!active) details = false
        start(i); from = tile(); grow = 1
        forceActiveFocus()
    }
    function close() {
        if (!active || leaving) return
        details = false
        from = tile(); leaving = true
        motion.to = 0; motion.restart()
    }
    function step(n) {
        const i = Math.max(0, Math.min(library.count - 1, index + n))
        if (i !== index && !leaving) { start(i); gallery.current = i }
    }
    function zoomAt(factor, px, py) {
        if (grow < 1) return
        const z = Math.max(Math.min(1, home), Math.min(Math.max(8, home * 2), zoom * factor)), q = z / zoom; free = true; const cx = px - room / 2, cy = py - tall / 2
        place(z, cx - (cx - shift.x) * q, cy - (cy - shift.y) * q)
    }
    function place(z, x, y) {
        if (Math.abs(z - 1) < 0.001) z = 1
        const mx = Math.max(0, (fit.width * z - room) / 2), my = Math.max(0, (fit.height * z - tall) / 2)
        zoom = z; shift = Qt.point(Math.max(-mx, Math.min(mx, x)), Math.max(-my, Math.min(my, y)))
    }
    // The zoom counts from the size that fits the window. Home is where a picture starts and where 0 goes back to:
    // fit = the whole picture, never enlarged; fill = as large as the window; actual = one point of it is one point of the screen.
    readonly property real home: {
        if (library.pictureSize === "fill" || !(pic.width > 0) || fit.width <= 0) return 1
        const actual = pic.width / Screen.devicePixelRatio / fit.width
        return library.pictureSize === "actual" ? actual : Math.min(1, actual)
    }
    property bool free: false       // zoomed by hand
    readonly property bool roams: free && zoom > 1 // two fingers move it
    onHomeChanged: if (!free) place(home, shift.x, shift.y)
    onFitChanged: place(free ? zoom : home, shift.x, shift.y)
    onRoomChanged: place(zoom, shift.x, shift.y)
    onTallChanged: place(zoom, shift.x, shift.y)
    function goHome() { free = false; place(home, 0, 0) }
    function toggleActual() { library.pictureSize = library.pictureSize === "actual" ? "fit" : "actual"; goHome() }

    // Scrolling goes to the next or previous picture: one for each notch of a wheel, one for each movement on a touchpad.
    property real turned: 0
    property real lastTurn: 0
    property bool spent: false
    function turn(angle, touchpad) {
        const now = Date.now()
        if (now - lastTurn > 250) { turned = 0; spent = false }
        lastTurn = now
        if (spent) return
        turned += angle
        if (Math.abs(turned) < 120) return
        step(turned < 0 ? 1 : -1)
        turned = 0
        spent = touchpad
    }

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
            else if (root.library.count > 0 && !root.leaving) { root.start(Math.min(root.index, root.library.count - 1)); root.gallery.current = root.index } // it is gone, the next one takes its place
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
        case Qt.Key_Delete: trash(); break
        case Qt.Key_I: toggleDetails(); break
        case Qt.Key_F: toggleFilm(); break
        case Qt.Key_Plus: case Qt.Key_Equal: zoomAt(1.5, room / 2, tall / 2); break
        case Qt.Key_Minus: zoomAt(1 / 1.5, room / 2, tall / 2); break
        case Qt.Key_0: goHome(); break
        case Qt.Key_1: toggleActual(); break
        default: event.accepted = false
        }
    }

    Picture {
        id: art
        readonly property real t: root.grow
        // On whole points of the screen, or a picture at its actual size would be blurred.
        function whole(v) { return t === 1 ? Math.round(v * Screen.devicePixelRatio) / Screen.devicePixelRatio : v }
        x: whole(root.from.x * (1 - t) + ((root.room - width) / 2 + root.shift.x) * t)
        y: whole(root.from.y * (1 - t) + ((root.tall - height) / 2 + root.shift.y) * t)
        width: root.from.width * (1 - t) + root.fit.width * root.zoom * t
        height: root.from.height * (1 - t) + root.fit.height * root.zoom * t
        aspect: root.aspect
        radius: root.library.radius * (1 - t)
        source: root.active ? root.library.thumb(root.index, 640, root.library.revision) : ""
        // The large picture waits for the end of the animation, so decoding cannot disturb it.
        better: root.active && t === 1 ? root.library.full(root.index, large, root.library.revision) : ""
        readonly property int large: root.zoom > 1.2 || root.zoom > 1 && root.library.pictureSize === "actual" ? 8192 : Math.max(1024, Math.ceil(Math.max(root.width, root.height) * Screen.devicePixelRatio / 512) * 512)
    }
    Text { x: (root.room - width) / 2; y: (root.tall - height) / 2; visible: root.grow === 1 && (root.pic.readable === false || art.failed); text: qsTr("This picture cannot be read"); color: Theme.dim; font.pixelSize: 15 }

    MouseArea {
        anchors.fill: parent
        property point at
        property point was
        property bool dragged
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: root.zoom > 1 ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor
        onPressed: mouse => { at = Qt.point(mouse.x, mouse.y); was = root.shift; dragged = false; root.forceActiveFocus() }
        onPositionChanged: mouse => {
            if (!(mouse.buttons & Qt.LeftButton) || root.grow < 1) return
            const far = Math.hypot(mouse.x - at.x, mouse.y - at.y)
            if (root.zoom <= 1) { if (far > 10 && !dragged) { dragged = true; root.dragged(art) } return } // out into another program
            if (far > 4) dragged = true
            if (dragged) root.place(root.zoom, was.x + mouse.x - at.x, was.y + mouse.y - at.y)
        }
        onClicked: mouse => {
            if (dragged || root.grow < 1) return
            if (mouse.button === Qt.RightButton) root.askMenu(); else root.bare = !root.bare
        }
        onWheel: wheel => {
            const ctrl = wheel.modifiers & Qt.ControlModifier, stepping = !ctrl && root.library.wheel !== "zoom"
            const touchpad = (wheel.pixelDelta.x !== 0 || wheel.pixelDelta.y !== 0) && Math.abs(wheel.angleDelta.y) < 120
            if (touchpad && stepping && root.roams) root.place(root.zoom, root.shift.x + wheel.pixelDelta.x, root.shift.y + wheel.pixelDelta.y)
            else if (stepping) root.turn(Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y) ? wheel.angleDelta.x : wheel.angleDelta.y, touchpad)
            else root.zoomAt(Math.exp(Math.max(-240, Math.min(240, wheel.angleDelta.y)) * 0.002), wheel.x, wheel.y)
        }
    }
    PinchHandler { target: null; onScaleChanged: delta => root.zoomAt(delta, centroid.position.x, centroid.position.y) }

    Rectangle {
        visible: root.rise > 0
        y: root.height - 96 * root.rise
        width: root.room; height: 96; color: Theme.back
        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = true }
        ListView {
            id: strip
            objectName: "viewerStrip"
            anchors { fill: parent; topMargin: 12; bottomMargin: 12; leftMargin: 12; rightMargin: 12 }
            orientation: ListView.Horizontal; spacing: 6; clip: true; cacheBuffer: 300; boundsBehavior: Flickable.StopAtBounds
            model: root.rise > 0 ? root.library.count : 0
            currentIndex: root.index
            highlightRangeMode: ListView.ApplyRange; preferredHighlightBegin: width / 2 - 60; preferredHighlightEnd: width / 2 + 60; highlightMoveDuration: 200; highlightMoveVelocity: -1
            onModelChanged: positionViewAtIndex(root.index, ListView.Center)
            delegate: Item {
                id: small
                required property int index
                readonly property var pic: root.library.info(index, root.library.revision)
                readonly property bool on: index === root.index
                width: Math.max(24, Math.min(260, Math.round((pic.aspect ?? 1) * 72))); height: 72
                Rectangle { anchors.fill: parent; radius: 4; color: Theme.empty }
                Picture { anchors.fill: parent; aspect: small.pic.aspect ?? 1; radius: 4; opacity: small.on ? 1 : 0.72; source: root.library.thumb(small.index, 160, root.library.revision) }
                Rectangle { anchors.fill: parent; radius: 4; color: "transparent"; border { width: small.on ? 3 : 0; color: Theme.accent } }
                Accessible.role: Accessible.Button
                Accessible.name: pic.name ?? ""
                TapHandler { onTapped: { root.step(small.index - root.index); root.forceActiveFocus() } }
            }
            WheelHandler { acceptedDevices: PointerDevice.Mouse; onWheel: event => strip.contentX = Math.max(strip.originX, Math.min(strip.originX + Math.max(0, strip.contentWidth - strip.width), strip.contentX - event.angleDelta.y)) }
        }
    }

    component Bar: Rectangle {
        color: "#c7101414"; radius: 24; height: 48
        opacity: root.controls ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        MouseArea { anchors.fill: parent }
    }
    component Round: IconButton { ink: "white"; implicitWidth: 38; implicitHeight: 38; corner: 19; glyphSize: 18 }
    Bar {
        x: 16; y: 16; width: Math.min(names.x + names.width + 18, root.room - 32)
        Round { x: 5; y: 5; glyph: "back"; tip: qsTr("Back"); onClicked: root.close() }
        Column {
            id: names
            x: 47; anchors.verticalCenter: parent.verticalCenter
            Text { text: root.pic.name ?? ""; color: "white"; font { pixelSize: 13; weight: Font.DemiBold } textFormat: Text.PlainText }
            Text { text: root.pic.folder ?? ""; color: "#d3dad7"; font.pixelSize: 12; textFormat: Text.PlainText }
        }
    }
    Bar {
        x: (root.room - width) / 2
        anchors { bottom: parent.bottom; bottomMargin: 22 + 96 * root.rise }
        width: tools.width + 10
        Row {
            id: tools
            x: 5; y: 5; spacing: 4
            Round { glyph: "back"; tip: qsTr("Previous"); enabled: root.index > 0; onClicked: root.step(-1) }
            Round { glyph: "next"; tip: qsTr("Next"); enabled: root.index < root.library.count - 1; onClicked: root.step(1) }
            Round { visible: !root.pic.guest; glyph: root.pic.starred ? "starFull" : "star"; ink: "white"; tip: root.pic.starred ? qsTr("Remove star") : qsTr("Star"); onClicked: root.library.star(root.index) }
            Round { glyph: "info"; tip: qsTr("Details"); fill: root.details ? "#33ffffff" : "transparent"; onClicked: root.details = !root.details }
            Round { glyph: "film"; tip: qsTr("Film strip"); fill: root.library.viewerFilm ? "#33ffffff" : "transparent"; onClicked: root.library.viewerFilm = !root.library.viewerFilm }
            Round { glyph: "trash"; tip: qsTr("Move to Trash"); onClicked: root.trash() }
            TextButton { id: albumButton; visible: !root.pic.guest; ink: "white"; implicitHeight: 38; fill: "transparent"; text: qsTr("Add to Album…"); onClicked: root.askAlbum(albumButton) }
        }
    }
    Rectangle {
        objectName: "details"
        visible: root.slide > 0
        x: parent.width - 290 * root.slide
        width: 290; height: parent.height; color: Theme.panel
        Rectangle { width: 1; height: parent.height; color: Theme.line }
        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = true }
        Text { x: 20; y: 22; text: qsTr("Details"); color: Theme.ink; font { pixelSize: 16; weight: Font.DemiBold } }
        IconButton { anchors { right: parent.right; rightMargin: 12 } y: 16; implicitWidth: 30; implicitHeight: 30; glyph: "close"; glyphSize: 14; tip: qsTr("Close details"); onClicked: root.details = false }
        Column {
            id: facts
            x: 20; y: 64; width: parent.width - 40; spacing: 16
            Repeater {
                model: [[qsTr("Name"), root.pic.name], [qsTr("Folder"), root.pic.folder], [root.pic.fromFile ? qsTr("File date") : qsTr("Taken"), root.pic.when], [qsTr("Size"), root.pic.width ? root.pic.width + " × " + root.pic.height + ", " + root.pic.size : root.pic.size], [qsTr("Camera"), root.pic.camera]].filter(r => r[1])
                Column {
                    id: fact
                    required property var modelData
                    spacing: 3
                    Text { text: fact.modelData[0]; color: Theme.dim; font.pixelSize: 12 }
                    Text { width: facts.width; text: fact.modelData[1]; color: Theme.ink; font.pixelSize: 13; wrapMode: Text.WrapAtWordBoundaryOrAnywhere; textFormat: Text.PlainText }
                }
            }
        }
    }
}
