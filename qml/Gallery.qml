import QtQuick
import QtQuick.Controls.Basic

FocusScope {
    id: root
    required property Library library
    property int hiddenIndex: -1
    property int current: 0         // the picture of the film strip and of the arrow keys
    property bool keys: false       // show the cursor only while the keyboard is used
    readonly property bool film: library.mode === "film"
    readonly property real margin: library.margin
    signal openPicture(int index)
    signal menuFor(int index)
    signal trash(int index)
    signal dragged(int index, Item art)
    // What a key works on: -1 the selection, -2 nothing. Never a picture that nobody pointed at.
    readonly property int target: library.selected > 0 ? -1 : library.count && (keys || film) ? current : -2
    signal askFolder()
    onWidthChanged: library.paneWidth = width
    Component.onCompleted: library.paneWidth = width

    function choose(i, range) { current = i; keys = false; forceActiveFocus(); library.toggle(i, range) }
    function touch(i) {
        current = i; keys = false; forceActiveFocus()
        if (library.selected > 0 && !film) library.toggle(i, false)
        else openPicture(i)
    }
    function reveal(i, centre) {
        glide.stop()
        const r = library.rect(i)
        if (film) {
            const x = Math.max(0, Math.min(strip.contentWidth - strip.width, r.x + r.width / 2 - strip.width / 2))
            strip.contentX = x
        } else if (centre && (r.y < pane.contentY || r.y + r.height > pane.contentY + pane.height)) {
            pane.contentY = Math.max(0, Math.min(pane.contentHeight - pane.height, r.y + r.height / 2 - pane.height / 2))
        } else if (!centre) {
            if (r.y - margin < pane.contentY) pane.contentY = Math.max(0, r.y - margin)
            else if (r.y + r.height + margin > pane.contentY + pane.height) pane.contentY = Math.min(Math.max(0, pane.contentHeight - pane.height), r.y + r.height + margin - pane.height)
        }
    }
    // Where the picture is drawn, in this item's coordinates. The tile is brought into view first.
    function frameOf(i) {
        current = i
        reveal(i, true)
        if (film) return Qt.rect(bigArt.x + big.x, bigArt.y + big.y, bigArt.width, bigArt.height)
        const r = library.rect(i)
        return library.mode === "list" ? Qt.rect(r.x + 4, r.y + 2 - pane.contentY, Math.round((r.height - 4) * 10 / 7), r.height - 4) : Qt.rect(r.x, r.y - pane.contentY, r.width, r.height)
    }
    function resizeTiles(factor, px, py) {
        glide.stop()
        if (film || !library.count) return
        // The picture under the pointer stays under it.
        const y = pane.contentY + py, a = library.firstVisible(y, y), b = library.lastVisible(y, y)
        let i = a
        for (let k = a; k <= b; ++k) { const r = library.rect(k); if (px >= r.x) i = k }
        const before = library.rect(i), part = before.height ? Math.max(0, Math.min(1, (y - before.y) / before.height)) : 0
        if (library.mode === "list") library.rowSize = library.rowSize * factor
        else library.tileSize = library.tileSize * factor
        const after = library.rect(i)
        pane.contentY = Math.max(0, Math.min(Math.max(0, library.length - pane.height), after.y + after.height * part - py))
    }

    Connections {
        target: root.library
        function onScopeChanged() { glide.stop(); pane.contentY = 0; strip.contentX = 0; root.current = 0 }
        function onLayoutChanged() { if (root.current >= root.library.count) root.current = Math.max(0, root.library.count - 1) }
        function onViewChanged() { if (root.film) Qt.callLater(root.reveal, root.current, true) }
    }

    Keys.onPressed: event => {
        const step = { [Qt.Key_Left]: [-1, 0], [Qt.Key_Right]: [1, 0], [Qt.Key_Up]: [0, -1], [Qt.Key_Down]: [0, 1] }[event.key]
        if (step) {
            if (keys || film) current = Math.max(0, library.neighbour(current, step[0], step[1]))
            keys = true; reveal(current, false); event.accepted = true
            if (event.modifiers & Qt.ShiftModifier && !film) library.toggle(current, true)
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { openPicture(library.count ? current : -1); event.accepted = true }
        else if (event.key === Qt.Key_Space) { if (library.count) library.toggle(current, false); event.accepted = true }
        else if (event.key === Qt.Key_S && event.modifiers === Qt.NoModifier) { if (library.count) library.star(library.selected ? -1 : current); event.accepted = true }
        else if (event.key === Qt.Key_Delete) { if (target > -2) trash(target); event.accepted = true }
        else if (event.key === Qt.Key_Home) { current = 0; reveal(0, false); event.accepted = true }
        else if (event.key === Qt.Key_End) { current = Math.max(0, library.count - 1); reveal(current, false); event.accepted = true }
        else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) { glide.stop(); pane.contentY = Math.max(0, Math.min(Math.max(0, pane.contentHeight - pane.height), pane.contentY + (event.key === Qt.Key_PageDown ? 0.9 : -0.9) * pane.height)); event.accepted = true }
    }

    // A fixed set of tiles is reused while scrolling: tile n shows picture n, n + pool, n + 2 pool and so on.
    component Pool: Repeater {
        id: pool
        required property real from
        required property real window
        property bool line: false
        property bool strip: false
        readonly property int first: root.library.firstVisible(from - 400, from + window + 400, root.library.revision)
        readonly property int last: root.library.lastVisible(from - 400, from + window + 400, root.library.revision)
        readonly property int need: Math.ceil((root.library.mostVisible(window + 800, root.library.revision) + 4) / 32) * 32
        property int size: 32
        onNeedChanged: if (need > size || need < size / 3) size = need
        Component.onCompleted: size = need
        model: size
        Tile {
            required property int modelData
            library: root.library; line: pool.line; strip: pool.strip
            index: { const n = pool.first + ((modelData - pool.first) % pool.size + pool.size) % pool.size; return n <= pool.last ? n : -1 }
            current: pool.strip && index === root.current
            cursor: root.keys && root.activeFocus && !pool.strip && index === root.current
            ghost: !pool.strip && index >= 0 && index === root.hiddenIndex
            onOpened: if (pool.strip) { root.current = index; root.forceActiveFocus(); root.reveal(index, true) } else root.touch(index)
            onPicked: range => root.choose(index, range)
            onMenu: root.menuFor(index)
            onDragged: art => root.dragged(index, art)
        }
    }

    Flickable {
        id: pane
        objectName: "pane"
        anchors.fill: parent
        visible: !root.film
        contentHeight: Math.max(height, root.library.length)
        acceptedButtons: Qt.NoButton // a mouse drags pictures out, only fingers move the view
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        ScrollBar.vertical: ScrollBar { width: 14; padding: 3; policy: ScrollBar.AsNeeded; minimumSize: 0.06; onPressedChanged: if (pressed) glide.stop() }
        // A notch of the wheel goes a fifth of the window, and further the faster the wheel turns.
        NumberAnimation { id: glide; target: pane; property: "contentY"; duration: 170; easing.type: Easing.OutCubic }
        WheelHandler {
            property real boost: 1
            property real last: 0
            acceptedDevices: PointerDevice.Mouse
            acceptedModifiers: Qt.NoModifier
            onWheel: event => {
                const now = Date.now(), turns = event.angleDelta.y / 120, on = glide.running && (glide.to - pane.contentY) * turns < 0
                boost = on && now - last < 90 ? Math.min(6, boost + 0.35 * Math.abs(turns)) : 1
                last = now
                const y = (on ? glide.to : pane.contentY) - turns * pane.height * 0.2 * boost
                glide.stop()
                glide.to = Math.max(0, Math.min(pane.contentHeight - pane.height, y))
                glide.start()
            }
        }
        Repeater {
            model: root.film ? 0 : Math.min(root.library.headingCount, 40)
            Row {
                required property int index
                readonly property int first: root.library.headingAt(pane.contentY - 100, root.library.revision)
                readonly property int which: { const p = Math.min(root.library.headingCount, 40); return first + ((index - first) % p + p) % p }
                readonly property var head: root.library.heading(which, root.library.revision)
                visible: head.pos !== undefined
                x: Math.max(16, root.margin); y: head.pos ?? 0; height: 21; spacing: 10
                Text { text: parent.head.title ?? ""; color: Theme.ink; font { pixelSize: 15; weight: Font.DemiBold } }
                Text { anchors.baseline: parent.children[0].baseline; text: parent.head.count === 1 ? qsTr("1 picture") : qsTr("%1 pictures").arg(parent.head.count ?? 0); color: Theme.dim; font.pixelSize: 12 }
            }
        }
        Item { Pool { from: pane.contentY; window: root.film ? 0 : pane.height; line: root.library.mode === "list" } }
    }
    WheelHandler {
        acceptedModifiers: Qt.ControlModifier
        onWheel: event => root.resizeTiles(Math.exp((event.angleDelta.y || event.pixelDelta.y) * 0.0012), event.x, event.y)
    }
    PinchHandler { target: null; onScaleChanged: delta => root.resizeTiles(delta, centroid.position.x, centroid.position.y) }

    Item {
        anchors { fill: parent; margins: root.margin }
        visible: root.film && root.library.count > 0
        Item {
            id: big
            x: root.margin; y: root.margin
            parent: root; visible: root.film && root.library.count > 0
            width: root.width - 2 * root.margin
            height: root.height - 2 * root.margin - 116 - (root.library.group === "none" ? 0 : 20)
            readonly property var pic: root.library.info(root.current, root.library.revision)
            Picture {
                id: bigArt
                aspect: parent.pic.aspect ?? 1
                width: Math.min(parent.width, parent.height * aspect); height: width / aspect
                anchors.centerIn: parent
                radius: root.library.radius
                source: root.film ? root.library.thumb(root.current, 300, root.library.revision) : ""
                better: root.film ? root.library.full(root.current, Math.ceil(Math.max(width, height) * Screen.devicePixelRatio / 256) * 256, root.library.revision) : ""
                opacity: root.hiddenIndex === root.current ? 0 : 1
                TapHandler { onTapped: root.touch(root.current) }
                DragHandler { target: null; acceptedDevices: PointerDevice.Mouse; onActiveChanged: if (active) root.dragged(root.current, bigArt) }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.menuFor(root.current) }
            }
        }
        Flickable {
            id: strip
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: root.library.group === "none" ? 96 : 116
            contentWidth: root.library.length; contentHeight: height; acceptedButtons: Qt.NoButton
            boundsBehavior: Flickable.StopAtBounds; clip: true
            Behavior on contentX { enabled: !strip.moving && !stripBar.pressed; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            ScrollBar.horizontal: ScrollBar { id: stripBar; height: 8; policy: ScrollBar.AsNeeded; minimumSize: 0.04 }
            Repeater {
                model: root.film ? Math.min(root.library.headingCount, 80) : 0
                Text {
                    required property int index
                    readonly property int first: root.library.headingAt(strip.contentX - 300, root.library.revision)
                    readonly property int which: { const p = Math.min(root.library.headingCount, 80); return first + ((index - first) % p + p) % p }
                    readonly property var head: root.library.heading(which, root.library.revision)
                    readonly property var after: root.library.heading(which + 1, root.library.revision)
                    visible: head.pos !== undefined && root.library.group !== "none"
                    x: head.pos ?? 0; y: 0; width: Math.max(30, (after.pos ?? root.library.length) - x - 10)
                    text: head.title ?? ""; elide: Text.ElideRight; color: Theme.dim; font.pixelSize: 12
                }
            }
            Item { y: 4; Pool { from: strip.contentX; window: root.film ? strip.width : 0; strip: true } }
            WheelHandler { acceptedDevices: PointerDevice.Mouse; onWheel: event => strip.contentX = Math.max(0, Math.min(Math.max(0, strip.contentWidth - strip.width), strip.contentX - event.angleDelta.y)) }
        }
    }

    Column {
        anchors.centerIn: parent; spacing: 10; width: Math.min(420, parent.width - 40)
        visible: root.library.count === 0
        readonly property bool fresh: !root.library.hasFolders
        component Line: Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 13 }
        Line {
            color: Theme.ink; font { pixelSize: 16; weight: Font.DemiBold }
            text: root.library.problem !== "" ? qsTr("The library cannot be opened") : parent.fresh ? qsTr("Add a folder with pictures") : root.library.scanning && root.library.total === 0 ? qsTr("Reading pictures…") : root.library.search !== "" || root.library.filters > 0 ? qsTr("Nothing found") : root.library.scope.startsWith("album:") ? qsTr("This album is empty") : root.library.scope === "starred" ? qsTr("No starred pictures") : qsTr("No pictures here")
        }
        Line { text: root.library.problem !== "" ? root.library.problem : parent.fresh ? qsTr("Pictures stay where they are. Bamboo Pictures only remembers them.") : root.library.filters > 0 ? qsTr("Filters are on. They are in the search field.") : root.library.search === "" && root.library.scope.startsWith("album:") ? qsTr("Select pictures and use Add to Album.") : root.library.search === "" && root.library.scope.startsWith("folder:") && !root.library.subfolders ? qsTr("Pictures in its subfolders are left out. Include subfolders is in the menu Sort and group.") : "" ; visible: text !== "" }
        TextButton { anchors.horizontalCenter: parent.horizontalCenter; visible: parent.fresh && root.library.problem === ""; text: qsTr("Add Folder…"); main: true; onClicked: root.askFolder() }
    }
}
