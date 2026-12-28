import QtQuick
import QtQuick.Controls.Basic

Rectangle {
    id: root
    required property Library library
    required property var theme
    property bool settingsOpen
    signal askFolder()
    signal toggleSettings()
    signal made(int id)
    signal dropped()
    readonly property bool typing: search.activeFocus || naming !== null
    // The name being typed: { parent, rename } where rename is the album's id or 0
    property var naming: null
    color: theme.panel

    function newAlbum(parent) { albums.open = true; naming = { parent: parent, rename: 0, text: "" } }
    function find() { search.forceActiveFocus(); search.selectAll() }
    function endNaming(save, text) {
        const n = naming
        if (!n) return
        naming = null
        const ok = save && text.trim() !== ""
        if (n.rename) { if (ok) library.renameAlbum(n.rename, text) }
        else if (ok) made(library.createAlbum(text, n.parent))
        else dropped()
    }

    component NameField: Item {
        id: line
        property int depth: 0
        width: parent ? parent.width : 0; implicitHeight: 28
        TextField {
            x: 10 + line.depth * 16; width: parent.width - x - 6; height: 26; anchors.verticalCenter: parent.verticalCenter
            placeholderText: qsTr("Album name"); placeholderTextColor: root.theme.dim; color: root.theme.ink; font.pixelSize: 13
            topPadding: 0; bottomPadding: 0; leftPadding: 8; verticalAlignment: Text.AlignVCenter
            background: Rectangle { radius: 6; color: root.theme.field; border { width: 1; color: "#87c653" } }
            Component.onCompleted: { text = root.naming?.text ?? ""; forceActiveFocus(); selectAll() }
            Keys.onEscapePressed: root.endNaming(false, "")
            onAccepted: root.endNaming(true, text)
            onActiveFocusChanged: if (!activeFocus && root.naming) root.endNaming(text !== "", text)
        }
    }

    ActionMenu {
        id: albumMenu
        property var album: null
        MenuItem { text: qsTr("New Album Inside…"); onTriggered: root.newAlbum(albumMenu.album.id) }
        MenuItem { text: qsTr("Rename…"); onTriggered: root.naming = { parent: -1, rename: albumMenu.album.id, text: albumMenu.album.name } }
        MenuItem { text: qsTr("Delete Album…"); onTriggered: remove.ask(albumMenu.album) }
    }
    ActionMenu {
        id: folderMenu
        property var folder: null
        MenuItem { text: qsTr("Look for New Pictures"); onTriggered: root.library.rescan() }
        MenuItem { text: qsTr("Remove from Library"); visible: folderMenu.folder?.root ?? false; onTriggered: root.library.removeFolder(folderMenu.folder.path) }
    }
    Dialog {
        id: remove
        property var album: null
        function ask(a) { album = a; open() }
        parent: Overlay.overlay; anchors.centerIn: parent; modal: true; width: 380; padding: 20
        background: Rectangle { radius: 14; color: "#232b2c" }
        contentItem: Column {
            spacing: 12
            Text { width: parent.width; wrapMode: Text.Wrap; color: "#eef2f0"; font { pixelSize: 16; weight: Font.DemiBold } textFormat: Text.PlainText; text: qsTr("Delete the album “%1”?").arg(remove.album?.name ?? "") }
            Text {
                width: parent.width; wrapMode: Text.Wrap; color: "#c4ccc9"; font.pixelSize: 13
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
            leftPadding: 32; rightPadding: 28; topPadding: 0; bottomPadding: 0; verticalAlignment: Text.AlignVCenter
            placeholderText: qsTr("Search"); placeholderTextColor: root.theme.dim; color: root.theme.ink; font.pixelSize: 13
            background: Rectangle { radius: 8; color: root.theme.field; border { width: search.activeFocus ? 2 : 0; color: "#9bd766" } }
            onTextChanged: wait.restart()
            Keys.onEscapePressed: { text = ""; focus = false; root.library.search = "" }
            Timer { id: wait; interval: 120; onTriggered: root.library.search = search.text }
            Glyph { x: 10; anchors.verticalCenter: parent.verticalCenter; size: 14; name: "search"; color: root.theme.dim }
            IconButton { visible: search.text !== ""; anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter } implicitWidth: 24; implicitHeight: 24; corner: 6; glyph: "close"; glyphSize: 11; ink: root.theme.ink; tip: qsTr("Clear search"); onClicked: { search.text = ""; root.library.search = "" } }
        }
        Rectangle {
            width: parent.width; height: 32; radius: 8; color: root.theme.field
            Row {
                anchors { fill: parent; margins: 2 } spacing: 2
                Repeater {
                    model: [["tiles", qsTr("Tiles")], ["squares", qsTr("Squares")], ["list", qsTr("List")], ["film", qsTr("Film strip")]]
                    IconButton { required property var modelData; width: (parent.width - 6) / 4; height: 28; corner: 6; ink: root.theme.ink; glyph: modelData[0]; tip: modelData[1]; fill: root.library.mode === modelData[0] ? root.theme.chosen : "transparent"; onClicked: root.library.mode = modelData[0] }
                }
            }
        }
        Item {
            width: parent.width; height: 28
            Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Group by"); color: root.theme.dim; font.pixelSize: 13 }
            ComboBox {
                id: groups
                anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                width: 92; height: 26
                textRole: "text"; valueRole: "value"
                model: [{ value: "none", text: qsTr("None") }, { value: "hour", text: qsTr("Hour") }, { value: "day", text: qsTr("Day") }, { value: "week", text: qsTr("Week") }, { value: "month", text: qsTr("Month") }, { value: "year", text: qsTr("Year") }]
                readonly property string chosen: root.library.group
                onChosenChanged: currentIndex = indexOfValue(chosen)
                Component.onCompleted: currentIndex = indexOfValue(chosen)
                onActivated: root.library.group = currentValue
                Accessible.name: qsTr("Group by")
                background: Rectangle { radius: 6; color: root.theme.field; border { width: groups.visualFocus ? 2 : 0; color: "#9bd766" } }
                contentItem: Text { leftPadding: 8; text: groups.displayText; color: root.theme.ink; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter }
                indicator: Glyph { x: groups.width - 18; anchors.verticalCenter: parent.verticalCenter; size: 12; name: "chevron"; color: root.theme.dim }
                delegate: ItemDelegate { id: choice; required property var modelData; required property int index; width: ListView.view.width; height: 28; highlighted: groups.highlightedIndex === index; contentItem: Text { text: choice.modelData.text; color: "#eef2f0"; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter } background: Rectangle { radius: 6; color: choice.highlighted ? "#4a6b33" : "transparent" } }
                popup: Popup { y: groups.height + 4; width: 120; padding: 5; implicitHeight: contentItem.implicitHeight + 10; background: Rectangle { radius: 10; color: "#232b2c"; border { width: 1; color: "#3c4647" } } contentItem: ListView { implicitHeight: contentHeight; model: groups.delegateModel; currentIndex: groups.highlightedIndex } }
            }
        }
    }
    Flickable {
        anchors { top: top.bottom; topMargin: 9; left: parent.left; right: parent.right; bottom: bottom.top; bottomMargin: 6 }
        contentHeight: list.height; clip: true; boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 6; policy: ScrollBar.AsNeeded }
        Column {
            id: list
            x: 10; width: root.width - 20; spacing: 1
            NavRow { theme: root.theme; glyph: "all"; text: qsTr("All Pictures"); count: root.library.total; current: root.library.scope === "all"; onGo: root.library.scope = "all" }
            NavRow { theme: root.theme; glyph: "star"; text: qsTr("Starred"); count: root.library.starredCount; current: root.library.scope === "starred"; onGo: root.library.scope = "starred" }
            Item { width: 1; height: 9 }
            SectionHeader { id: albums; theme: root.theme; text: qsTr("Albums"); addTip: qsTr("New album"); onAdd: root.newAlbum(0) }
            Repeater {
                model: albums.open ? root.library.albumRows : []
                Column {
                    id: album
                    required property var modelData
                    width: list.width; spacing: 1
                    readonly property bool renamed: root.naming?.rename === modelData.id
                    NavRow {
                        visible: !album.renamed
                        theme: root.theme; tree: true; canAdd: true; glyph: "album"; text: album.modelData.name; count: album.modelData.count; depth: album.modelData.depth; kids: album.modelData.kids; open: album.modelData.open
                        current: root.library.scope === album.modelData.key
                        onGo: root.library.scope = album.modelData.key; onFlip: root.library.flip(album.modelData.key); onAdd: root.newAlbum(album.modelData.id)
                        onMenu: { albumMenu.album = album.modelData; albumMenu.popup() }
                    }
                    Loader { active: album.renamed; visible: active; width: parent.width; sourceComponent: NameField { depth: album.modelData.depth } }
                    Loader { active: root.naming !== null && root.naming.rename === 0 && root.naming.parent === album.modelData.id; visible: active; width: parent.width; sourceComponent: NameField { depth: album.modelData.depth + 1 } }
                }
            }
            Loader { active: albums.open && root.naming !== null && root.naming.rename === 0 && root.naming.parent === 0; visible: active; width: parent.width; sourceComponent: NameField {} }
            Item { width: 1; height: 9 }
            SectionHeader { id: folders; theme: root.theme; text: qsTr("Folders"); addTip: qsTr("Add a folder"); onAdd: root.askFolder() }
            Repeater {
                model: folders.open ? root.library.folderRows : []
                NavRow {
                    required property var modelData
                    theme: root.theme; tree: true; glyph: "folder"; text: modelData.name; count: modelData.count; depth: modelData.depth; kids: modelData.kids; open: modelData.open
                    current: root.library.scope === modelData.key
                    onGo: root.library.scope = modelData.key; onFlip: root.library.flip(modelData.key)
                    onMenu: { folderMenu.folder = modelData; folderMenu.popup() }
                }
            }
        }
    }
    Column {
        id: bottom
        x: 10; width: parent.width - 20; anchors { bottom: parent.bottom; bottomMargin: 12 }
        Text { visible: root.library.scanning && root.library.scanned > 0; x: 10; height: 24; text: qsTr("Reading pictures: %1").arg(root.library.scanned); color: root.theme.dim; font.pixelSize: 12 }
        NavRow { theme: root.theme; glyph: "gear"; text: qsTr("Settings"); current: root.settingsOpen; onGo: root.toggleSettings() }
    }
}
