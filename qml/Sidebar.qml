import QtQuick
import QtQuick.Controls.Basic

Rectangle {
    id: root
    required property Library library
    required property Updater updater
    signal askFolder()
    signal relocate(string path)
    signal askSettings()
    signal askHelp()
    signal made(int id)
    signal dropped()
    signal searchLeft() // the keys go back to the pictures
    property var held: []        // ids of pictures that are dragged now
    signal added(int count, string name)
    readonly property bool typing: search.activeFocus || filters.visible || naming !== null
    // The name being typed: { parent, rename } where rename is the album's id or 0, or { folder } with its path
    property var naming: null
    property var still: [] // the folders while one gets a name: a scan would take the field away

    readonly property bool noAlbums: library.hiddenSections.includes("albums")
    readonly property bool noFolders: library.hiddenSections.includes("folders")
    function openAlbums() { library.hideSection("albums", false); albums.open = true }
    function hide(section) { library.hideSection(section, true); hidden.open = true }
    function newAlbum(parent) { openAlbums(); if (parent) library.unfold(parent); naming = { parent: parent, rename: 0, text: "" } }
    function find() { search.forceActiveFocus(); search.selectAll() }
    function clearSearch() { search.text = ""; wait.stop() }
    function endNaming(save, text) {
        const n = naming
        if (!n) return
        naming = null
        const ok = save && text.trim() !== ""
        if (n.folder) { if (ok) library.renameFolder(n.folder, text) }
        else if (n.rule) { if (ok) { const id = library.createSmartAlbum(text, n.rule); if (id) show("album:" + id) } }
        else if (n.rename) { if (ok) library.renameAlbum(n.rename, text) }
        else if (ok) made(library.createAlbum(text, n.parent))
        else dropped()
    }

    // Shows a place without a search, used after a search became an album.
    function show(place) { clearSearch(); library.search = ""; library.filter = {}; library.scope = place }
    function saveSearch() {
        library.search = search.text; wait.stop()
        const rule = library.currentRule(), id = filters.editing
        if (id && library.place("album:" + id).smart) { filters.close(); filters.editing = 0; library.setRule(id, rule); show("album:" + id); searchLeft(); return }
        filters.editing = 0; filters.waiting = rule; filters.close()
    }
    function editRule(id) {
        const rule = library.place("album:" + id).rule, f = {}
        for (const k in rule.filter ?? {}) if (rule.filter[k]) f[k] = rule.filter[k]
        library.scope = rule.within ?? "all"; search.text = rule.search ?? ""; wait.stop(); library.search = search.text; library.filter = f
        filters.editing = id; filters.open()
    }
    function renameFolder(path, name) {
        library.hideSection("folders", false); folders.open = true; library.unfoldFolder(path)
        still = Array.from(library.folderRows, r => Object.assign({}, r)) // rows of the list itself change with it
        naming = { parent: -1, rename: 0, folder: path, text: name }
    }
    function placeMenu(key) { places.show(key) }

    component NameField: Item {
        id: line
        property int depth: 0
        width: parent ? parent.width : 0; implicitHeight: 28
        TextField {
            x: 10 + line.depth * 16; width: parent.width - x - 6; height: 26; anchors.verticalCenter: parent.verticalCenter
            objectName: "nameField"; placeholderText: root.naming?.folder ? qsTr("Name") : qsTr("Album name"); placeholderTextColor: Theme.dim; color: Theme.ink; font.pixelSize: 13
            topPadding: 0; bottomPadding: 0; leftPadding: 8; verticalAlignment: Text.AlignVCenter
            background: Rectangle { radius: 6; color: Theme.field; border { width: 1; color: Theme.accent } }
            Component.onCompleted: { text = root.naming?.text ?? ""; forceActiveFocus(); selectAll() }
            Keys.onEscapePressed: root.endNaming(false, "")
            onAccepted: root.endNaming(true, text)
            onActiveFocusChanged: if (!activeFocus && root.naming) root.endNaming(text !== "" && !root.naming.folder, text) // a folder on the disk only with Enter
        }
    }

    PlaceMenu {
        id: places
        objectName: "placeMenu"
        library: root.library
        onNewAlbum: parent => root.newAlbum(parent)
        onRename: (id, name) => { root.openAlbums(); root.library.unfold(id); root.naming = { parent: -1, rename: id, text: name } }
        onRenameFolder: (path, name) => root.renameFolder(path, name)
        onRelocate: path => root.relocate(path)
        onHide: key => root.hide(key)
        onChangeRule: id => root.editRule(id)
        onRemove: place => remove.ask(place)
    }
    Dialog {
        id: remove
        property var album: null
        function ask(a) { album = a; open() }
        popupType: Popup.Item
        parent: Overlay.overlay; anchors.centerIn: parent; modal: true; width: 380; padding: 20
        background: Rectangle { radius: 14; color: Theme.popup }
        contentItem: Column {
            spacing: 12
            Text { width: parent.width; wrapMode: Text.Wrap; color: Theme.ink; font { pixelSize: 16; weight: Font.DemiBold } textFormat: Text.PlainText; text: qsTr("Delete the album “%1”?").arg(remove.album?.name ?? "") }
            Text {
                width: parent.width; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 13
                readonly property int inside: remove.album ? root.library.albumsInside(remove.album.id) : 0
                text: (inside ? qsTr("Albums inside it go too: %1.").arg(inside) + " " : "") + qsTr("The pictures stay where they are.")
            }
            Row {
                anchors.right: parent.right; spacing: 8
                TextButton { text: qsTr("Cancel"); onClicked: remove.close() }
                TextButton { text: qsTr("Delete Album"); main: true; onClicked: { root.library.deleteAlbum(remove.album.id); remove.close() } }
            }
        }
    }

    Column {
        id: top
        x: 10; y: 12; width: parent.width - 20; spacing: 9
        TextField {
            id: search
            width: parent.width; height: 30
            leftPadding: 32; rightPadding: search.text !== "" ? 56 : 32; topPadding: 0; bottomPadding: 0; verticalAlignment: Text.AlignVCenter
            placeholderText: qsTr("Search"); placeholderTextColor: Theme.dim; color: Theme.ink; font.pixelSize: 13
            background: Rectangle { radius: 8; color: Theme.field; border { width: search.activeFocus ? 2 : 0; color: Theme.accent } }
            onTextChanged: wait.restart()
            Keys.onEscapePressed: { text = ""; focus = false; root.library.search = ""; root.searchLeft() }
            Timer { id: wait; interval: 120; onTriggered: root.library.search = search.text }
            Glyph { x: 10; anchors.verticalCenter: parent.verticalCenter; size: 14; name: "search"; color: Theme.dim }
            IconButton { visible: search.text !== ""; anchors { right: parent.right; rightMargin: 30; verticalCenter: parent.verticalCenter } implicitWidth: 24; implicitHeight: 24; corner: 6; glyph: "close"; glyphSize: 11; ink: Theme.ink; tip: qsTr("Clear search"); onClicked: { search.text = ""; root.library.search = "" } }
            IconButton {
                id: narrow
                objectName: "filters"
                readonly property bool on: root.library.filters > 0
                anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
                implicitWidth: 24; implicitHeight: 24; corner: 6; glyph: "filter"; glyphSize: 14
                ink: on ? Theme.accentInk : Theme.ink; fill: on ? Theme.accent : filters.visible ? Theme.chosen : "transparent"; tip: qsTr("Filters")
                onClicked: filters.visible ? filters.close() : filters.open()
                FilterPopup {
                    id: filters
                    property var waiting: null // the search that becomes an album when it has a name
                    onSave: root.saveSearch()
                    // Later: the closing popup still gives the keys back to where they were.
                    onClosed: { editing = 0; if (waiting) Qt.callLater(() => { root.openAlbums(); root.naming = { parent: 0, rename: 0, text: "", rule: waiting }; waiting = null }) }
                    library: root.library; y: narrow.height + 8; closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent }
            }
        }
        // A filter that was forgotten would look like lost pictures.
        Item {
            visible: root.library.filters > 0
            width: parent.width; height: 24
            Text { x: 10; anchors.verticalCenter: parent.verticalCenter; color: Theme.ink; font.pixelSize: 12; text: qsTr("%n filters are on", "", root.library.filters) }
            IconButton { objectName: "noFilters"; anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter } implicitWidth: 24; implicitHeight: 24; corner: 6; glyph: "close"; glyphSize: 11; ink: Theme.ink; tip: qsTr("Clear filters"); onClicked: { filters.editing = 0; root.library.filter = {} } }
        }
        Row {
            width: parent.width; spacing: 6
            Rectangle {
                width: parent.width - 38; height: 32; radius: 8; color: Theme.field
                Row {
                    anchors { fill: parent; margins: 2 } spacing: 2
                    Repeater {
                        model: [["tiles", qsTr("Tiles")], ["squares", qsTr("Squares")], ["list", qsTr("List")], ["film", qsTr("Film strip")]]
                        IconButton { required property var modelData; width: (parent.width - 6) / 4; height: 28; corner: 6; ink: Theme.ink; glyph: modelData[0]; tip: modelData[1]; enabled: !root.library.copiesShown; fill: root.library.mode === modelData[0] ? Theme.chosen : "transparent"; onClicked: root.library.mode = modelData[0] }
                    }
                }
            }
            IconButton {
                id: order
                objectName: "order"
                width: 32; height: 32; ink: Theme.ink; fill: orderMenu.visible ? Theme.chosen : Theme.field; glyph: "sort"; tip: qsTr("Sort and group")
                onClicked: orderMenu.visible ? orderMenu.close() : orderMenu.popup(order, 0, height + 4)
                OrderMenu { id: orderMenu; library: root.library }
            }
        }
    }
    Flickable {
        id: lists
        WheelGlide { view: lists }
        anchors { top: top.bottom; topMargin: 9; left: parent.left; right: parent.right; bottom: bottom.top; bottomMargin: 6 }
        contentHeight: list.height; clip: true; boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 6; policy: ScrollBar.AsNeeded }
        Column {
            id: list
            x: 10; width: root.width - 20; spacing: 1
            NavRow { glyph: "all"; text: qsTr("All Pictures"); count: root.library.total; current: root.library.scope === "all"; onGo: root.library.scope = "all" }
            NavRow { glyph: "star"; text: qsTr("Starred"); count: root.library.starredCount; current: root.library.scope === "starred"; onGo: root.library.scope = "starred" }
            NavRow { objectName: "duplicates"; glyph: "copy"; text: root.library.copiesFolder !== "" ? qsTr("Duplicates in %1").arg(root.library.copiesFolder.split("/").pop()) : qsTr("Duplicates"); count: root.library.spare || -1; current: root.library.copiesShown; onGo: root.library.findCopies("") }
            NavRow {
                objectName: "guest"
                visible: root.library.guest !== ""; glyph: "folder"; text: root.library.guest.split("/").pop() || root.library.guest; count: root.library.guestCount; current: root.library.scope === "opened"
                canAdd: true; addTip: qsTr("Add this folder to the library")
                onGo: root.library.scope = "opened"; onAdd: root.library.keepGuest()
            }
            Item { width: 1; height: 9 }
            SectionHeader { id: albums; objectName: "albumsHeader"; visible: !root.noAlbums; canHide: true; onHide: root.hide("albums"); text: qsTr("Albums"); addTip: qsTr("New album"); place: true; current: root.library.scope === "albums"; onGo: root.library.scope = "albums"; onAdd: root.newAlbum(0) }
            Repeater {
                model: albums.open && !root.noAlbums ? root.library.albumRows : []
                Column {
                    id: album
                    required property var modelData
                    width: list.width; spacing: 1
                    readonly property bool renamed: root.naming?.rename === modelData.id
                    NavRow {
                        visible: !album.renamed
                        tree: true; canAdd: !album.modelData.smart; addSpace: true; glyph: album.modelData.smart ? "smart" : "album"; takes: root.held.length > 0 && !album.modelData.smart; onTaken: { root.library.addIds(album.modelData.id, root.held); root.added(root.held.length, album.modelData.name) } text: album.modelData.name; count: album.modelData.count; depth: album.modelData.depth; kids: album.modelData.kids; open: album.modelData.open
                        current: root.library.scope === album.modelData.key
                        onGo: root.library.scope = album.modelData.key; onFlip: root.library.flip(album.modelData.key); onAdd: root.newAlbum(album.modelData.id)
                        onMenu: places.show(album.modelData.key)
                    }
                    Loader { active: album.renamed; visible: active; width: parent.width; sourceComponent: NameField { depth: album.modelData.depth } }
                    Loader { active: root.naming !== null && root.naming.rename === 0 && root.naming.parent === album.modelData.id; visible: active; width: parent.width; sourceComponent: NameField { depth: album.modelData.depth + 1 } }
                }
            }
            Loader { active: albums.open && !root.noAlbums && root.naming !== null && root.naming.rename === 0 && root.naming.parent === 0; visible: active; width: parent.width; sourceComponent: NameField {} }
            Item { visible: !root.noAlbums; width: 1; height: 9 }
            SectionHeader { id: folders; objectName: "foldersHeader"; visible: !root.noFolders; canHide: true; onHide: root.hide("folders"); text: qsTr("Folders"); addTip: qsTr("Add a folder"); onAdd: root.askFolder() }
            Repeater {
                model: !folders.open || root.noFolders ? [] : root.naming?.folder ? root.still : root.library.folderRows
                Column {
                id: folder
                required property var modelData
                width: list.width
                readonly property bool renamed: root.naming?.folder === modelData.path
                Loader { active: folder.renamed; visible: active; width: parent.width; sourceComponent: NameField { depth: folder.modelData.depth } }
                NavRow {
                    readonly property var modelData: folder.modelData
                    visible: !folder.renamed
                    tree: true; glyph: "folder"; text: modelData.name; count: modelData.count; depth: modelData.depth; kids: modelData.kids; open: modelData.open
                    current: root.library.scope === modelData.key
                    onGo: root.library.scope = modelData.key; onFlip: root.library.flip(modelData.key)
                    onMenu: places.show(modelData.key)
                }
                }
            }
            // What was put away, and the way back
            Item { visible: hidden.visible && !root.noFolders; width: 1; height: 9 }
            SectionHeader { id: hidden; objectName: "hiddenHeader"; visible: root.library.hiddenRows.length > 0; open: false; text: qsTr("Hidden") }
            Repeater {
                model: hidden.open ? root.library.hiddenRows : []
                NavRow {
                    required property var modelData
                    objectName: "hidden-" + modelData.key
                    glyph: modelData.glyph; text: modelData.name
                    canAdd: true; addGlyph: "eye"; addAlways: true; addTip: qsTr("Show Again")
                    onGo: root.library.hideSection(modelData.key, false); onAdd: root.library.hideSection(modelData.key, false)
                }
            }
        }
    }
    Column {
        id: bottom
        x: 10; width: parent.width - 20; anchors { bottom: parent.bottom; bottomMargin: 12 }
        Text { visible: root.library.scanning && root.library.scanned > 0; x: 10; height: 24; text: qsTr("Reading pictures: %1").arg(root.library.scanned); color: Theme.dim; font.pixelSize: 12 }
        NavRow { objectName: "updateRow"; visible: root.updater.newer !== ""; glyph: "scan"; text: qsTr("Version %1 is available").arg(root.updater.newer); onGo: root.updater.get() }
        Row {
            width: parent.width; spacing: 4
            NavRow { id: gear; objectName: "settingsRow"; width: parent.width - height - 4; glyph: "gear"; text: qsTr("Settings"); onGo: root.askSettings() }
            IconButton { objectName: "helpButton"; width: gear.height; height: gear.height; corner: 7; glyph: "help"; ink: Theme.ink; hoverFill: Theme.hover; tip: qsTr("Help"); onClicked: root.askHelp() }
        }
    }
}
