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
    Behavior on slide { NumberAnimation { duration: Theme.ms(280); easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] } } }
    readonly property real room: width - 290 * slide
    // A row of small pictures under the open one.
    readonly property bool film: library.viewerFilm && !bare && active && !leaving
    property real rise: film ? 1 : 0
    Behavior on rise { NumberAnimation { duration: Theme.ms(280); easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] } } }
    readonly property real tall: height - 96 * rise
    readonly property size fit: fitOf(aspect)
    function fitOf(a) { const h = Math.min(tall, room / a); return Qt.size(h * a, h) }

    function start(i) { index = i; pictureId = library.info(i).id ?? 0; goHome(); prepare() }
    function tile() { const r = gallery.frameOf(index); return Qt.rect(gallery.x + r.x, gallery.y + r.y, r.width, r.height) }
    function open(i) {
        rest(); leaving = false; bare = false; details = false
        start(i); from = tile()
        forceActiveFocus()
        motion.to = 1; motion.restart()
    }
    // At once, for a picture that comes from outside or back from the Trash.
    function show(i) {
        if (!library.count || i < 0) return
        motion.stop(); rest(); leaving = false; bare = false
        if (!active) details = false
        start(i); from = tile(); grow = 1
        forceActiveFocus()
    }
    function close() {
        if (!active || leaving) return
        rest(); details = false
        from = tile(); leaving = true
        motion.to = 0; motion.restart()
    }
    function step(n) {
        const i = Math.max(0, Math.min(library.count - 1, index + n))
        if (i === index || leaving) return
        const now = Date.now(), quick = !library.slides || now - lastStep < 150 || grow < 1
        lastStep = now
        go(i, !quick)
    }

    // The pictures lie beside each other on a reel. Fingers on a touchpad pull it, as on a phone; keys and the wheel move it by one.
    // Going through many quickly just changes them.
    property real pull: 0           // where the open picture is, in widths: 1 = outside on the right
    property int side: 1
    property int former: -1         // the picture that was open before
    property bool jump: false       // it is no neighbour, but lies beside the open one until the reel stops
    property bool cut: false        // changed without moving: the former one stays until the new one is ready
    property real leftZoom: 1
    property point leftShift: Qt.point(0, 0)
    property real lastStep: 0
    readonly property real pitch: room + 24
    NumberAnimation { id: glide; target: root; property: "pull"; to: 0; duration: Theme.ms(280); easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] } }
    function go(i, moves) {
        const n = i - index, s = Math.sign(n), at = pull
        glide.stop(); former = index; leftZoom = zoom; leftShift = shift; side = s
        jump = Math.abs(n) > 1; cut = !moves
        start(i); gallery.current = i
        pull = moves ? (jump ? s : Math.max(-1.9, Math.min(1.9, at + s))) : 0
        if (moves) glide.restart()
    }
    function rest() { glide.stop(); release.stop(); pull = 0; held = false }

    property bool held: false       // by fingers
    property real heldFrom: 0
    property int axis: 0
    property real speed: 0          // widths in a second
    property real lastPull: 0
    function hold() {
        if (held) return
        glide.stop(); held = true; heldFrom = pull; axis = 0; speed = 0; lastPull = Date.now()
        if (pull === 0) { jump = false; cut = false }
    }
    function drag(dx, dy) {
        hold()
        if (!axis && (dx || dy)) axis = Math.abs(dx) >= Math.abs(dy) ? 1 : 2
        let d = (axis === 2 ? dy : dx) / pitch
        const now = Date.now(), t = Math.max(4, now - lastPull) / 1000
        speed = t > 0.1 ? 0 : speed * 0.4 + d / t * 0.6
        lastPull = now
        const to = pull + d
        if (to > 0 && index <= 0 || to < 0 && index >= library.count - 1) d *= 0.3 // nothing there: it only gives way a little
        pull = Math.max(-1.9, Math.min(1.9, pull + d))
    }
    function letGo() {
        if (!held) return
        held = false; release.stop()
        const v = Date.now() - lastPull > 100 ? 0 : speed
        const n = Math.abs(v) > 0.35 ? -Math.sign(v) : Math.abs(pull) > 0.5 ? -Math.sign(pull) : 0
        // Back towards the open picture is no step, unless the reel was still coming in from there.
        if (n && (pull * n <= 0 || heldFrom * n > 0) && index + n >= 0 && index + n < library.count) { lastStep = Date.now(); go(index + n, true) }
        else glide.restart()
    }
    Timer { id: release; onTriggered: root.letGo() }

    // Four places for pictures: the open one, the last one and both neighbours, which are ready before they are needed.
    // A place keeps its picture as long as it can, so nothing is loaded again.
    property var art: null
    function prepare() {
        const want = []
        for (const i of [index, former, index + side, index - side, index - 2 * side]) if (i >= 0 && i < library.count && !want.includes(i)) want.push(i)
        const free = []
        for (let k = 0; k < places.count; ++k) { const p = places.itemAt(k), at = want.indexOf(p.index); if (at >= 0) want.splice(at, 1); else free.push(p) }
        for (const p of free) { p.index = want.length ? want.shift() : -1; p.pictureId = p.index < 0 ? 0 : library.info(p.index).id ?? 0 }
        for (let k = 0; k < places.count; ++k) if (places.itemAt(k).index === index) art = places.itemAt(k)
    }
    function follow() { // the order has changed
        for (let k = 0; k < places.count; ++k) { const p = places.itemAt(k); if (p.index === former && former >= 0) former = library.indexOf(p.pictureId); p.index = p.pictureId ? library.indexOf(p.pictureId) : -1 }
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
    readonly property real home: homeOf(pic, fit)
    function homeOf(pic, fit) {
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
    function setSize(s) { library.pictureSize = s; goHome() }
    function toggleActual() { setSize(library.pictureSize === "actual" ? "fit" : "actual") }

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
        target: root; property: "grow"; duration: Theme.ms(280)
        easing { type: Easing.Bezier; bezierCurve: [0.2, 0.8, 0.2, 1, 1, 1] }
        onFinished: if (to === 0) { root.index = -1; root.leaving = false; root.closed() }
    }
    Connections {
        // While pictures are being read the order changes: stay on the same picture.
        target: root.library
        function onLayoutChanged() {
            if (!root.active) return
            const i = root.library.indexOf(root.pictureId)
            root.rest(); root.follow()
            if (i >= 0) { root.index = i; root.prepare() }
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
        case Qt.Key_Delete: if (!event.isAutoRepeat) trash(); break // a held key would take one picture after another
        case Qt.Key_I: toggleDetails(); break
        case Qt.Key_F: toggleFilm(); break
        case Qt.Key_Plus: case Qt.Key_Equal: zoomAt(1.5, room / 2, tall / 2); break
        case Qt.Key_Minus: zoomAt(1 / 1.5, room / 2, tall / 2); break
        case Qt.Key_0: goHome(); break
        case Qt.Key_1: toggleActual(); break
        default: event.accepted = false
        }
    }

    // In an item of their own: the open one lies over the others, but not over the controls.
    Item {
        objectName: "reel"
        anchors.fill: parent
        Repeater {
            id: places
            model: 4
            Picture {
                id: place
                property int index: -1
                property int pictureId: 0
                readonly property bool now: root.active && index === root.index
                readonly property bool last: !now && index >= 0 && index === root.former
                readonly property var pic: root.library.info(index, root.library.revision)
                readonly property size fit: now ? root.fit : root.fitOf(aspect)
                readonly property real home: root.homeOf(pic, fit)
                readonly property real zoom: now ? root.zoom : last ? root.leftZoom : home
                readonly property point shift: now ? root.shift : last ? root.leftShift : Qt.point(0, 0)
                readonly property real t: root.grow
                readonly property real aside: now ? root.pull : root.jump ? (last ? root.pull - root.side : 2) : index - root.index + root.pull
                // The former one stays under a new one that is not ready yet, so the window is never empty in between.
                readonly property bool waits: root.cut && last && !(root.art?.ready || root.art?.failed || root.pic.readable === false)
                visible: root.active && index >= 0 && (now || t === 1 && (waits || root.pull !== 0 && Math.abs(aside) < 1))
                z: now ? 1 : 0
                // On whole points of the screen, or a picture at its actual size would be blurred.
                function whole(v) { return t === 1 ? Math.round(v * Screen.devicePixelRatio) / Screen.devicePixelRatio : v }
                x: whole(root.from.x * (1 - t) + ((root.room - width) / 2 + shift.x + (waits ? 0 : aside * root.pitch)) * t)
                y: whole(root.from.y * (1 - t) + ((root.tall - height) / 2 + shift.y) * t)
                width: root.from.width * (1 - t) + fit.width * zoom * t
                height: root.from.height * (1 - t) + fit.height * zoom * t
                aspect: pic.aspect ?? 1
                radius: root.library.radius * (1 - t)
                source: root.active && index >= 0 ? root.library.thumb(index, 640, root.library.revision) : ""
                // The large picture waits for the end of the animation, so decoding cannot disturb it. Neighbours wait for the open one.
                property bool wanted: false
                readonly property bool may: root.active && t === 1 && index >= 0 && root.pull === 0 && (now || root.art?.sharp === true && large < 8192)
                onMayChanged: if (may) wanted = true
                onIndexChanged: wanted = may
                Connections { target: root; function onActiveChanged() { if (!root.active) { place.index = -1; place.pictureId = 0; place.wanted = false; root.former = -1 } } }
                better: wanted && index >= 0 ? root.library.full(index, large, root.library.revision) : ""
                readonly property int large: zoom > 1.2 || zoom > 1 && root.library.pictureSize === "actual" ? 8192 : Math.max(1024, Math.ceil(Math.max(root.width, root.height) * Screen.devicePixelRatio / 512) * 512)
            }
        }
    }
    Text { x: (root.room - width) / 2; y: (root.tall - height) / 2; visible: root.grow === 1 && (root.pic.readable === false || root.art?.failed); text: qsTr("This picture cannot be read"); color: Theme.dim; font.pixelSize: 15 }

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
            if (root.zoom <= 1) { if (far > 10 && !dragged) { dragged = true; root.dragged(root.art) } return } // out into another program
            if (far > 4) dragged = true
            if (dragged) root.place(root.zoom, was.x + mouse.x - at.x, was.y + mouse.y - at.y)
        }
        onClicked: mouse => {
            if (dragged || root.grow < 1) return
            if (mouse.button === Qt.RightButton) root.askMenu(); else root.bare = !root.bare
        }
        onWheel: wheel => {
            const ctrl = wheel.modifiers & Qt.ControlModifier, stepping = !ctrl && root.library.wheel !== "zoom"
            // Fingers send phases on Wayland, and steps smaller than a notch elsewhere.
            const phased = wheel.phase !== undefined && wheel.phase !== Qt.NoScrollPhase
            const touchpad = phased || wheel.angleDelta.y % 120 !== 0 || wheel.angleDelta.x % 120 !== 0
            const px = wheel.pixelDelta.x || wheel.pixelDelta.y ? wheel.pixelDelta : Qt.point(wheel.angleDelta.x * 0.8, wheel.angleDelta.y * 0.8)
            if (touchpad && stepping && root.roams) root.place(root.zoom, root.shift.x + px.x, root.shift.y + px.y)
            else if (touchpad && stepping && root.library.slides && root.grow === 1 && !root.leaving) {
                if (wheel.phase === Qt.ScrollEnd) { root.letGo(); return }
                if (wheel.phase === Qt.ScrollMomentum) return
                root.drag(px.x, px.y)
                release.interval = phased ? 1500 : 110; release.restart()
            }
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
            highlightRangeMode: ListView.ApplyRange; preferredHighlightBegin: width / 2 - 60; preferredHighlightEnd: width / 2 + 60; highlightMoveDuration: Theme.ms(200); highlightMoveVelocity: -1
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
            WheelGlide { id: stripGlide; view: strip; across: true }
            onCurrentIndexChanged: stripGlide.stop()
        }
    }

    component Bar: Rectangle {
        color: "#c7101414"; radius: 24; height: 48
        opacity: root.controls ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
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
