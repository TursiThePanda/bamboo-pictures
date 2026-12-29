import QtQuick
import QtQuick.Controls.Basic

FocusScope {
    id: root
    readonly property alias wheel: glide
    required property Library library
    property int hiddenIndex: -1
    property int current: 0         // the picture of the film strip and of the arrow keys
    property bool keys: false       // show the cursor only while the keyboard is used
    readonly property bool film: library.mode === "film" && library.scope !== "albums"
    property int card: -1           // the arrow keys are on an album above the pictures
    property var held: []           // ids of pictures that are dragged now
    signal placeMenu(string key)
    signal newAlbum()
    signal added(int count, string name)
    readonly property real margin: library.margin
    signal openPicture(int index)
    signal menuFor(int index)
    signal trash(int index)
    signal dragged(int index, Item art)
    // What a key works on: -1 the selection, -2 nothing. Never a picture that nobody pointed at.
    readonly property int target: library.selected > 0 ? -1 : library.count && card < 0 && (keys || film) ? current : -2
    signal askFolder()
    onWidthChanged: library.paneWidth = width
    Component.onCompleted: library.paneWidth = width

    // The picture that current stands on. New ones that come before it must not push another one under the keys.
    property int currentId: 0
    function remember() { currentId = library.info(current).id ?? 0 }
    function follow() {
        const i = currentId && (keys || film || current > 0) ? library.indexOf(currentId) : -1
        if (i >= 0) current = i
        else if (current >= library.count) current = Math.max(0, library.count - 1)
        remember()
    }
    onCurrentChanged: remember()
    onFilmChanged: remember()

    function choose(i, range) { current = i; card = -1; keys = false; forceActiveFocus(); library.toggle(i, range) }
    function touch(i) {
        current = i; card = -1; keys = false; forceActiveFocus()
        if (library.selected > 0 && !film) library.toggle(i, false)
        else openPicture(i)
    }
    function reveal(i, centre) {
        glide.stop(); stripGlide.stop()
        const r = library.rect(i)
        if (film) {
            const x = Math.max(0, Math.min(strip.contentWidth - strip.width, r.x + r.width / 2 - strip.width / 2))
            strip.contentX = x
        } else if (centre && (r.y < pane.contentY || r.y + r.height > pane.contentY + pane.height)) {
            pane.contentY = Math.max(0, Math.min(pane.contentHeight - pane.height, r.y + r.height / 2 - pane.height / 2))
        } else if (!centre) {
            const top = margin + (library.grouped ? sticky.height : 0)
            if (r.y - top < pane.contentY) pane.contentY = Math.max(0, r.y - top)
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
        if (film) return
        if (!library.count) { library.tileSize = library.tileSize * factor; return }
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

    // The albums above the pictures: a grid, below its last row the pictures begin.
    function moveCards(dx, dy) {
        const n = library.cards.length, cols = library.cardColumns, last = Math.floor((n - 1) / cols), some = library.count > 0, mid = r => r.x + r.width / 2
        if (film || !n) return false
        if (card >= 0) {
            let to = card + dx + dy * cols
            if (to >= n && dy > 0) {
                if (Math.floor(card / cols) < last) to = n - 1
                else if (some) {
                    const x = mid(library.cardRect(card)), y = library.rect(0).y
                    let best = 0
                    for (let i = 1; i < library.count && library.rect(i).y === y; ++i) if (Math.abs(mid(library.rect(i)) - x) < Math.abs(mid(library.rect(best)) - x)) best = i
                    card = -1; current = best; reveal(best, false); return true
                } else to = card
            }
            card = to < 0 ? (dy < 0 ? card : 0) : Math.min(n - 1, to)
        } else if (!some || !keys && current === 0) card = 0
        else if (keys && (dy < 0 ? library.neighbour(current, 0, -1) === current : dx < 0 && current === 0)) {
            let best = n - 1
            const x = mid(library.rect(current))
            if (dy < 0) for (let i = last * cols; i < n; ++i) if (Math.abs(mid(library.cardRect(i)) - x) < Math.abs(mid(library.cardRect(best)) - x)) best = i
            card = best
        } else return false
        keys = true
        glide.stop()
        const r = library.cardRect(card)
        if (r.y - 20 < pane.contentY) pane.contentY = Math.max(0, r.y - 20)
        else if (r.y + r.height + 20 > pane.contentY + pane.height) pane.contentY = r.y + r.height + 20 - pane.height
        return true
    }
    function openCard(i) { keys = false; forceActiveFocus(); library.scope = library.cards[i].key }

    // Pictures dropped on an album or on another place in the shown one.
    property int overCard: -1
    property var spot: null         // { index, after }
    function hold(x, y) {
        const c = library.cardAt(x, y), i = c < 0 && library.scopeAlbum ? library.nearest(x, y) : -1
        overCard = held.length && c >= 0 && library.cards[c].kind === "album" ? c : -1
        if (!held.length || i < 0) { spot = null; return overCard >= 0 }
        const r = library.rect(i)
        spot = { index: i, after: library.mode === "list" ? y > r.y + r.height / 2 : x > r.x + r.width / 2 }
        return true
    }
    function letGo() { overCard = -1; spot = null }
    function drop(x, y) {
        if (!hold(x, y)) return false
        if (overCard >= 0) { const c = library.cards[overCard]; library.addIds(Number(c.key.slice(6)), held); added(held.length, c.name) }
        else library.moveTo(held, spot.index, spot.after)
        letGo()
        return true
    }

    Connections {
        target: root.library
        function onCardsChanged() { if (root.card >= root.library.cards.length) root.card = -1 }
        function onScopeChanged() { glide.stop(); pane.contentY = 0; strip.contentX = 0; root.current = 0; root.card = -1; root.remember() }
        function onLayoutChanged() { root.follow() }
        function onViewChanged() { if (root.film) Qt.callLater(root.reveal, root.current, true) }
    }

    Keys.onPressed: event => {
        const step = { [Qt.Key_Left]: [-1, 0], [Qt.Key_Right]: [1, 0], [Qt.Key_Up]: [0, -1], [Qt.Key_Down]: [0, 1] }[event.key]
        if (step && moveCards(step[0], step[1])) event.accepted = true
        else if (step) {
            if (!library.count) return
            if (keys || film) current = Math.max(0, library.neighbour(current, step[0], step[1]))
            keys = true; reveal(current, false); event.accepted = true
            if (event.modifiers & Qt.ShiftModifier && !film) library.toggle(current, true)
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { if (card >= 0) openCard(card); else openPicture(library.count ? current : -1); event.accepted = true }
        else if (event.key === Qt.Key_Space) { if (library.count && card < 0) library.toggle(current, false); event.accepted = true }
        else if (event.key === Qt.Key_S && event.modifiers === Qt.NoModifier) { if (card >= 0 && !library.selected) library.starPlace(library.cards[card].key); else if (library.count) library.star(library.selected ? -1 : current); event.accepted = true }
        else if (event.key === Qt.Key_Delete) { if (target > -2 && !event.isAutoRepeat) trash(target); event.accepted = true }
        else if (event.key === Qt.Key_Home) { current = 0; card = library.cards.length && !film ? 0 : -1; if (film) reveal(0, false); else { glide.stop(); pane.contentY = 0 } event.accepted = true }
        else if (event.key === Qt.Key_End && library.count) { card = -1; current = Math.max(0, library.count - 1); reveal(current, false); event.accepted = true }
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
            cursor: root.keys && root.card < 0 && root.activeFocus && !pool.strip && index === root.current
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
        ScrollBar.vertical: ScrollBar { z: 2; width: 14; padding: 3; policy: ScrollBar.AsNeeded; minimumSize: 0.06; onPressedChanged: if (pressed) glide.stop() }
        WheelGlide { id: glide; view: pane }
        // It has to be here: outside, the list takes the wheel first and scrolls, and only at its ends the size would change.
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            acceptedModifiers: Qt.ControlModifier
            onWheel: event => { // told in the coordinates of the long list, not of what is seen of it
                const p = pane.contentItem.mapToItem(root, event.x, event.y)
                root.resizeTiles(Math.exp((event.angleDelta.y || event.pixelDelta.y) * 0.0012), p.x, p.y)
            }
        }
        Repeater {
            model: root.film ? 0 : Math.min(root.library.headingCount, 40)
            Row {
                required property int index
                readonly property int first: root.library.headingAt(pane.contentY - 100, root.library.revision)
                readonly property int which: { const p = Math.min(root.library.headingCount, 40); return first + ((index - first) % p + p) % p }
                readonly property var head: root.library.heading(which, root.library.revision)
                visible: head.pos !== undefined && which !== sticky.which
                x: Math.max(16, root.margin); y: head.pos ?? 0; height: 21; spacing: 10
                Text {
                    text: parent.head.title ?? ""; color: Theme.ink; font { pixelSize: 15; weight: Font.DemiBold } elide: Text.ElideRight
                    width: parent.which === 0 && copyLine.visible ? Math.min(implicitWidth, copyLine.x - parent.x - parent.children[1].width - 26) : implicitWidth
                }
                Text { anchors.baseline: parent.children[0].baseline; text: qsTr("%n pictures", "", parent.head.count ?? 0); color: Theme.dim; font.pixelSize: 12 }
            }
        }
        Repeater {
            model: root.film ? [] : root.library.cards
            CardTile {
                required property var modelData
                library: root.library; card: modelData
                near: y + height > pane.contentY - 600 && y < pane.contentY + pane.height + 600
                cursor: root.keys && root.activeFocus && root.card === index; target: root.overCard === index
                onOpened: root.openCard(index); onMenu: root.placeMenu(card.key)
            }
        }
        // Tells about copies in this folder that an earlier search found: beside the first title, or in a line of its own.
        Rectangle {
            id: copyLine
            objectName: "folderCopies"
            readonly property bool beside: root.library.grouped && root.library.headingCount > 0
            readonly property real edge: Math.max(12, root.margin)
            visible: root.library.folderCopies > 0
            x: beside ? pane.width - edge - width : edge; y: beside ? root.library.heading(0, root.library.revision).pos - 9 : 10
            width: beside ? Math.ceil(toldSize.advanceWidth) + 2 + lines.width + 10 : pane.width - 2 * edge
            height: 38; radius: 10; color: beside ? "transparent" : Theme.veil(Theme.ink, 0.07)
            Text {
                id: told
                anchors { left: parent.left; leftMargin: copyLine.beside ? 0 : 14; right: lines.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                text: copyLine.beside && pane.width < (root.library.folderCopiesDeep ? 1000 : 800) ? qsTr("Duplicates") + ": " + root.library.folderCopies : (root.library.folderCopiesDeep ? qsTr("There are duplicates in this folder and its subfolders: %1") : qsTr("There are duplicates in this folder: %1")).arg(root.library.folderCopies)
                color: copyLine.beside ? Theme.dim : Theme.ink; elide: Text.ElideRight; font.pixelSize: 13
            }
            TextMetrics { id: toldSize; font: told.font; text: told.text }
            Row {
                id: lines
                anchors { right: parent.right; rightMargin: copyLine.beside ? 0 : 5; verticalCenter: parent.verticalCenter } spacing: 6
                TextButton { implicitHeight: copyLine.beside ? 24 : 28; text: qsTr("Show"); onClicked: root.library.findCopies(root.library.scope.slice(7)) }
                TextButton { implicitHeight: copyLine.beside ? 24 : 28; text: root.library.folderCopiesDeep ? qsTr("Hide Here and in Subfolders") : qsTr("Hide for This Folder"); onClicked: root.library.hideCopies() }
            }
        }
        Item { Pool { from: pane.contentY; window: root.film ? 0 : pane.height; line: root.library.mode === "list" } }
        // The title of the group that is seen stays at the top until the next one pushes it away.
        Rectangle {
            id: sticky
            objectName: "sticky"
            readonly property real inset: 8
            readonly property int which: !root.film && root.library.grouped && root.library.headingCount > 0 && pane.contentY + inset >= root.library.heading(0, root.library.revision).pos
                                         ? root.library.headingAt(pane.contentY + inset, root.library.revision) : -1
            readonly property var head: root.library.heading(which, root.library.revision)
            readonly property var after: root.library.heading(which + 1, root.library.revision)
            readonly property string title: head.title ?? ""
            parent: pane; z: 1; visible: which >= 0
            width: pane.width; height: 32; color: Theme.veil(Theme.back, 0.94)
            y: Math.min(0, (after.pos ?? Infinity) - inset - pane.contentY - height)
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; hoverEnabled: true } // not the picture under it
            Row {
                x: Math.max(16, root.margin); y: sticky.inset; height: 21; spacing: 10
                Text { text: sticky.title; color: Theme.ink; font { pixelSize: 15; weight: Font.DemiBold } }
                Text { anchors.baseline: parent.children[0].baseline; text: qsTr("%n pictures", "", sticky.head.count ?? 0); color: Theme.dim; font.pixelSize: 12 }
            }
        }
    }
    DropArea {
        id: area
        anchors.fill: pane; enabled: !root.film && root.held.length > 0
        onPositionChanged: drag => drag.accepted = root.hold(drag.x, drag.y + pane.contentY)
        onExited: root.letGo()
        onDropped: drop => { if (root.drop(drop.x, drop.y + pane.contentY)) drop.accept(Qt.CopyAction) }
        Timer { interval: 16; repeat: true; running: area.containsDrag && (area.drag.y < 40 || area.drag.y > area.height - 40); onTriggered: pane.contentY = Math.max(0, Math.min(pane.contentHeight - pane.height, pane.contentY + (area.drag.y < 40 ? -10 : 10))) }
        // The line where the pictures will go.
        Rectangle {
            readonly property rect r: root.spot ? root.library.rect(root.spot.index, root.library.revision) : Qt.rect(0, 0, 0, 0)
            readonly property bool line: root.library.mode === "list"
            readonly property real half: Math.max(3, root.library.gap) / 2
            visible: root.spot !== null; color: Theme.accent; radius: 1.5
            x: line ? r.x : Math.max(0, Math.min(root.width - 3, (root.spot?.after ? r.x + r.width + half : r.x - half) - 1.5))
            y: (line ? (root.spot?.after ? r.y + r.height + 1 : r.y - 1) - 1.5 : r.y) - pane.contentY
            width: line ? r.width : 3; height: line ? 3 : r.height
        }
    }
    PinchHandler { target: null; onScaleChanged: delta => root.resizeTiles(delta, centroid.position.x, centroid.position.y) }

    Item {
        anchors { fill: parent; margins: root.margin }
        visible: root.film && root.library.count > 0
        Item {
            id: big
            objectName: "big"
            x: root.margin; y: root.margin
            parent: root; visible: root.film && root.library.count > 0
            width: root.width - 2 * root.margin
            height: root.height - 2 * root.margin - 116 - (root.library.grouped ? 20 : 0)
            readonly property var pic: root.library.info(root.current, root.library.revision)
            // Over the large picture the wheel goes to the next one, as in the viewer.
            WheelHandler {
                property real sum: 0
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                acceptedModifiers: Qt.NoModifier
                onWheel: event => {
                    if (event.angleDelta.y * sum < 0) sum = 0
                    sum += event.angleDelta.y
                    const steps = Math.trunc(sum / 120)
                    if (!steps) return
                    sum -= steps * 120
                    root.current = Math.max(0, Math.min(root.library.count - 1, root.current - steps)); root.reveal(root.current, true)
                }
            }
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
            objectName: "strip"
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: root.library.grouped ? 116 : 96
            contentWidth: root.library.length; contentHeight: height; acceptedButtons: Qt.NoButton
            boundsBehavior: Flickable.StopAtBounds; clip: true
            Behavior on contentX { enabled: !strip.moving && !stripBar.pressed && !stripGlide.fingers; NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutCubic } }
            ScrollBar.horizontal: ScrollBar { id: stripBar; height: 8; policy: ScrollBar.AsNeeded; minimumSize: 0.04 }
            Repeater {
                model: root.film ? Math.min(root.library.headingCount, 80) : 0
                Text {
                    required property int index
                    readonly property int first: root.library.headingAt(strip.contentX - 300, root.library.revision)
                    readonly property int which: { const p = Math.min(root.library.headingCount, 80); return first + ((index - first) % p + p) % p }
                    readonly property var head: root.library.heading(which, root.library.revision)
                    readonly property var after: root.library.heading(which + 1, root.library.revision)
                    visible: head.pos !== undefined && root.library.grouped
                    readonly property real start: head.pos ?? 0
                    readonly property real room: Math.max(30, (after.pos ?? root.library.length) - start - 10)
                    width: Math.min(room, Math.ceil(implicitWidth))
                    x: Math.max(start, Math.min(strip.contentX + 4, start + room - width)); y: 0 // stays in sight until the next one comes
                    text: head.title ?? ""; elide: Text.ElideRight; color: Theme.dim; font.pixelSize: 12
                }
            }
            Item { y: 4; Pool { from: strip.contentX; window: root.film ? strip.width : 0; strip: true } }
            WheelGlide { id: stripGlide; view: strip; across: true }
        }
    }

    Column {
        anchors.centerIn: parent; spacing: 10; width: Math.min(420, parent.width - 40)
        visible: root.library.count === 0 && root.library.cards.length === 0
        readonly property bool overview: root.library.scope === "albums"
        readonly property bool fresh: !root.library.hasFolders
        component Line: Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 13 }
        Line {
            color: Theme.ink; font { pixelSize: 16; weight: Font.DemiBold }
            text: root.library.problem !== "" ? qsTr("The library cannot be opened") : parent.fresh ? qsTr("Add a folder with pictures") : root.library.scanning && root.library.total === 0 ? qsTr("Reading pictures…") : parent.overview ? (root.library.search !== "" ? qsTr("No album has that name") : qsTr("No albums yet")) : root.library.search !== "" || root.library.filters > 0 ? qsTr("Nothing found") : root.library.scope.startsWith("album:") ? qsTr("This album is empty") : root.library.scope === "starred" ? qsTr("No starred pictures") : root.library.copiesShown ? (root.library.copySearch ? qsTr("Looking for copies…") : qsTr("No duplicates")) : qsTr("No pictures here")
        }
        Line { text: root.library.problem !== "" ? root.library.problem : parent.fresh ? qsTr("Pictures stay where they are. Bamboo Pictures only remembers them.") : parent.overview ? "" : root.library.scopeSmart ? qsTr("Nothing in the library fits the search of this album.") : root.library.filters > 0 ? qsTr("Filters are on. They are in the search field.") : root.library.search === "" && root.library.scope.startsWith("album:") ? qsTr("Select pictures and use Add to Album.") : root.library.search === "" && root.library.scope.startsWith("folder:") && !root.library.subfolders ? qsTr("Pictures in its subfolders are left out. Include subfolders is in the menu Sort and group.") : root.library.search === "" && root.library.copiesShown && !root.library.copySearch ? qsTr("Every picture is in the library only once.") : "" ; visible: text !== "" }
        TextButton { anchors.horizontalCenter: parent.horizontalCenter; visible: parent.fresh && root.library.problem === ""; text: qsTr("Add Folder…"); main: true; onClicked: root.askFolder() }
        TextButton { anchors.horizontalCenter: parent.horizontalCenter; visible: parent.overview && !parent.fresh && root.library.search === "" && root.library.problem === ""; text: qsTr("New Album…"); onClicked: root.newAlbum() }
    }
}
