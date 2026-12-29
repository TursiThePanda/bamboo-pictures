import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs

ApplicationWindow {
    id: app
    required property Library library
    required property Updater updater
    property url script
    width: 1280; height: 800
    minimumWidth: 760; minimumHeight: 480
    visible: true
    title: qsTr("Bamboo Pictures")
    // Windows only: the bar of the window is ours there, and the system's material lies behind it and the panel.
    property var frame: null
    readonly property bool glass: frame !== null && frame.glass
    color: glass ? "transparent" : Theme.panel
    header: Loader { active: app.frame !== null; visible: active; sourceComponent: TitleBar { frame: app.frame; window: app } }
    Binding { target: Theme; property: "motion"; value: app.library.slides }
    Connections { target: Theme; enabled: app.frame !== null; function onDarkChanged() { app.frame.dark(Theme.dark) } }
    Component.onCompleted: if (frame) frame.dark(Theme.dark)
    Rectangle { // under the pictures
        x: app.panel * (1 - viewer.grow); width: parent.width - x; height: parent.height; color: Theme.back
        topLeftRadius: app.frame ? 8 * (1 - viewer.grow) : 0
    }

    Binding { target: Theme; property: "mode"; value: app.library.theme }
    // Never so wide that the pictures have no room; the wish stays for a larger window.
    readonly property real panel: Math.min(library.panelWidth, width - 480)
    readonly property alias gallery: gallery
    readonly property alias viewer: viewer
    readonly property alias sidebar: sidebar
    readonly property alias settings: settings
    readonly property alias help: help
    readonly property alias note: note
    readonly property alias pictureMenu: pictureMenu

    function open(index) { if (!viewer.active && index >= 0) viewer.open(index) }
    function askFolder(window) { folders.parentWindow = window ?? app; folders.open() }
    onClosing: settings.close()
    // A new album may be made for pictures: they go in as soon as it has a name.
    property var waiting: null // null nothing, 0 the selection, else the id of a picture
    function newAlbumFor(picture) { if (viewer.active) viewer.close(); waiting = picture; sidebar.newAlbum(0) }
    function albumMade(id) { if (waiting !== null && id) { if (waiting) library.addIds(id, [waiting]); else library.addToAlbum(id, -1); library.clearSelection() } waiting = null }

    function trash(index) { library.trash(index) }
    function copy() { const i = viewer.active ? viewer.index : gallery.target; if (i > -2) { library.copy(i); note.show(i < 0 && library.selected > 1 ? qsTr("%n pictures copied", "", library.selected) : qsTr("Copied")) } }
    // Gives the file to another program. A selected picture takes the whole selection with it.
    function drag(index, art) {
        const data = library.dragData(!viewer.active && library.isSelected(index) ? -1 : index), k = Math.min(1, 160 / Math.max(art.width, art.height))
        if (!data["text/uri-list"]) return
        held = library.dragIds(!viewer.active && library.isSelected(index) ? -1 : index)
        dragger.Drag.mimeData = data; dragger.Drag.imageSource = library.dragPicture(index)
        dragger.Drag.hotSpot = Qt.point(art.width * k / 2, art.height * k / 2); dragger.Drag.active = true
    }
    property var held: [] // ids of the pictures on the way; inside the window they go into an album or to another place in it
    function added(count, name) { note.show(count === 1 ? qsTr("Added to %1").arg(name) : qsTr("%n pictures added to %1", "", count).arg(name)) }
    Item { id: dragger; objectName: "dragger"; Drag.dragType: Drag.Automatic; Drag.supportedActions: Qt.CopyAction; Drag.proposedAction: Qt.CopyAction; Drag.onDragFinished: { Drag.active = false; app.held = [] } }
    Connections {
        target: app.library
        function onFileOpened(index) { settings.close(); sidebar.clearSearch(); viewer.show(index) }
        function onTrashed(count, canUndo) { note.show(count === 1 ? qsTr("Moved to Trash") : qsTr("%n pictures moved to Trash", "", count), canUndo) }
        function onDeleted(count) { note.show(count === 1 ? qsTr("Deleted") : qsTr("%n pictures deleted", "", count)) }
        function onRestored(index, count) { if (viewer.active && index >= 0) viewer.show(index); note.show(count === 1 ? qsTr("Brought back from the Trash") : qsTr("%n pictures brought back from the Trash", "", count)) }
        function onFolderRelocated(path) { note.show(qsTr("Now in %1").arg(path)) }
        function onFolderRenamed(name) { note.show(qsTr("Renamed to %1").arg(name)) }
        function onFolderScanned(name, fresh, readable) { note.show(!readable ? qsTr("%1 cannot be read now").arg(name) : !fresh ? qsTr("No new pictures in %1").arg(name) : fresh === 1 ? qsTr("1 new picture in %1").arg(name) : qsTr("%n new pictures in %1", "", fresh).arg(name)) }
        function onFailed(text) { note.show(text) }
        function onCannotTrash(count, name) { forever.count = count; forever.name = name; forever.open() }
    }
    Popup {
        id: forever
        property int count: 0
        property string name
        popupType: Popup.Item
        parent: Overlay.overlay; anchors.centerIn: parent; modal: true; focus: true; width: 400; padding: 20
        background: Rectangle { radius: 14; color: Theme.popup }
        onClosed: if (viewer.active) viewer.forceActiveFocus(); else gallery.forceActiveFocus()
        contentItem: Column {
            spacing: 12
            Text { width: parent.width; wrapMode: Text.WrapAtWordBoundaryOrAnywhere; color: Theme.ink; font { pixelSize: 16; weight: Font.DemiBold } textFormat: Text.PlainText; text: forever.count === 1 ? qsTr("Delete “%1” permanently?").arg(forever.name) : qsTr("Delete %n pictures permanently?", "", forever.count) }
            Text { width: parent.width; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 13; text: qsTr("It cannot be moved to the Trash, most likely because that disk has none. A deleted picture cannot be brought back.") }
            Row {
                anchors.right: parent.right; spacing: 8
                TextButton { text: qsTr("Cancel"); onClicked: forever.close() }
                TextButton { text: qsTr("Delete Permanently"); main: true; onClicked: { app.library.deleteForever(); forever.close() } }
            }
        }
    }

    Popup {
        id: copies
        objectName: "copies"
        popupType: Popup.Item
        parent: Overlay.overlay; anchors.centerIn: parent; modal: true; focus: true; width: 420; padding: 20
        background: Rectangle { radius: 14; color: Theme.popup }
        onClosed: gallery.forceActiveFocus()
        contentItem: Column {
            spacing: 12
            Text { width: parent.width; wrapMode: Text.Wrap; color: Theme.ink; font { pixelSize: 16; weight: Font.DemiBold } text: qsTr("Move the copies to the Trash?") }
            Text { width: parent.width; color: Theme.ink; font.pixelSize: 13; text: qsTr("Copies to remove: %1 (%2)").arg(app.library.shownSpare).arg(app.library.spareSize) }
            Text { width: parent.width; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 13; text: qsTr("One of each picture stays and gets the stars and albums of its copies. Every file is compared once more before it goes.") }
            Row {
                anchors.right: parent.right; spacing: 8
                TextButton { text: qsTr("Cancel"); onClicked: copies.close() }
                TextButton { text: qsTr("Move to Trash"); main: true; onClicked: { app.library.trashCopies(); copies.close() } }
            }
        }
    }

    FolderDialog { id: folders; title: qsTr("Choose a folder with pictures"); onAccepted: app.library.addFolder(selectedFolder) }
    FolderDialog { id: moved; objectName: "relocateDialog"; property string from; title: qsTr("Where is “%1” now?").arg(from.split("/").pop() || from); onAccepted: app.library.relocateFolder(from, selectedFolder) }

    Sidebar {
        id: sidebar
        color: app.glass ? "transparent" : Theme.panel
        library: app.library; updater: app.updater
        width: app.panel; height: parent.height
        x: -width * viewer.grow
        visible: viewer.grow < 1
        enabled: !viewer.active
        onAskFolder: app.askFolder()
        onRelocate: path => { moved.from = path; moved.open() }
        onAskSettings: settings.open()
        onAskHelp: help.open()
        onMade: id => app.albumMade(id)
        onDropped: app.waiting = null
        onSearchLeft: gallery.forceActiveFocus()
        held: app.held; onAdded: (count, name) => app.added(count, name)
    }
    Gallery {
        id: gallery
        library: app.library
        x: app.panel; width: parent.width - app.panel; height: parent.height
        opacity: 1 - viewer.grow
        visible: viewer.grow < 1
        enabled: !viewer.active
        hiddenIndex: viewer.active ? viewer.index : -1
        focus: true
        onOpenPicture: i => app.open(i)
        onMenuFor: i => pictureMenu.show(i)
        onTrash: i => app.trash(i)
        onDragged: (i, art) => app.drag(i, art)
        onAskFolder: app.askFolder()
        held: app.held; onAdded: (count, name) => app.added(count, name)
        onPlaceMenu: key => sidebar.placeMenu(key); onNewAlbum: sidebar.newAlbum(0)
    }
    // The edge of the panel: drag it to make the panel wider, a double click brings the usual width back.
    MouseArea {
        id: edge
        objectName: "edge"
        property real grab: 0
        x: app.panel - 3; width: 7; height: parent.height
        visible: !viewer.active && viewer.grow === 0
        cursorShape: Qt.SplitHCursor
        preventStealing: true
        onPressed: mouse => grab = mouse.x + x - app.panel
        onPositionChanged: mouse => { if (pressed) app.library.panelWidth = Math.min(mouse.x + x - grab, app.width - 480) }
        onDoubleClicked: app.library.panelWidth = 232
    }
    SelectionBar {
        library: app.library
        visible: !viewer.active && app.library.selected > 0
        x: app.panel + (parent.width - app.panel - width) / 2
        anchors { bottom: parent.bottom; bottomMargin: gallery.film ? 122 : 26 }
        onTrash: app.trash(-1)
        onAskAlbum: { albumMenu.take(-1); albumMenu.popup(app.contentItem, x + width / 2 - 110, y - albumMenu.tall - 8) }
    }
    CopyBar {
        library: app.library
        visible: !viewer.active && app.library.copiesShown && app.library.selected === 0 && (busy || app.library.shownSpare > 0)
        x: app.panel + (parent.width - app.panel - width) / 2
        anchors { bottom: parent.bottom; bottomMargin: gallery.film ? 122 : 26 }
        onRemove: copies.open()
    }
    HelpWindow { id: help; library: app.library }
    Settings { id: settings; library: app.library; updater: app.updater; onAskFolder: app.askFolder(settings) }
    Viewer {
        id: viewer
        anchors.fill: parent
        library: app.library; gallery: gallery
        onClosed: gallery.forceActiveFocus()
        onAskMenu: pictureMenu.show(index)
        onTrash: app.trash(index)
        onDragged: art => app.drag(index, art)
        onAskAlbum: item => { albumMenu.take(index); const p = item.mapToItem(app.contentItem, 0, 0); albumMenu.popup(app.contentItem, p.x, p.y - albumMenu.tall - 10) }
    }

    AlbumMenu { id: albumMenu; library: app.library; onNewAlbum: i => app.newAlbumFor(i); onAdded: name => { if (!picture) app.library.clearSelection(); note.show(qsTr("Added to %1").arg(name)) } }
    ActionMenu {
        id: pictureMenu
        property int picture: 0 // its id: a scan may move it to another place while the menu is open
        readonly property int index: picture ? app.library.indexOf(picture, app.library.revision) : -1
        // The menu of a selected picture works on the whole selection.
        readonly property bool many: !viewer.active && index >= 0 && app.library.isSelected(index, app.library.marks + app.library.revision) && app.library.selected > 1
        readonly property int target: many ? -1 : index < 0 ? -2 : index
        readonly property int album: app.library.scopeAlbum
        readonly property bool guest: app.library.scope === "opened"
        function show(i) { picture = 0; picture = app.library.info(i).id ?? 0; popup() }
        MenuRow { glyph: "open"; text: qsTr("Open"); visible: !viewer.active; onTriggered: app.open(pictureMenu.index) }
        MenuRow { glyph: "star"; text: qsTr("Add or Remove Star"); visible: !pictureMenu.guest; onTriggered: app.library.star(pictureMenu.target) }
        MenuRow { glyph: "album"; text: qsTr("Add to Album…"); visible: !pictureMenu.guest; onTriggered: { albumMenu.take(pictureMenu.target); albumMenu.popup() } }
        MenuRow { glyph: "all"; text: qsTr("Use as Album Cover"); visible: pictureMenu.album > 0; onTriggered: { app.library.setCover(pictureMenu.album, pictureMenu.index); note.show(qsTr("This is the cover of %1 now").arg(app.library.place(app.library.scope).name)) } }
        MenuRow { glyph: "minus"; text: qsTr("Remove from This Album"); visible: pictureMenu.album > 0 && !app.library.scopeSmart; onTriggered: app.library.removeFromAlbum(pictureMenu.album, pictureMenu.target) }
        MenuRow { glyph: "folder"; text: qsTr("Show in Folder"); onTriggered: app.library.showInFolder(pictureMenu.index) }
        MenuRow { glyph: "copy"; text: qsTr("Copy"); onTriggered: { app.library.copy(pictureMenu.target); note.show(pictureMenu.many ? qsTr("%n pictures copied", "", app.library.selected) : qsTr("Copied")) } }
        MenuRow { glyph: "link"; text: qsTr("Copy Path"); onTriggered: app.library.copyPath(pictureMenu.index) }
        MenuRow { glyph: "fit"; text: qsTr("Fit in the Window"); visible: viewer.active; chosen: app.library.pictureSize === "fit"; onTriggered: viewer.setSize("fit") }
        MenuRow { glyph: "fill"; text: qsTr("Fill the Window"); visible: viewer.active; chosen: app.library.pictureSize === "fill"; onTriggered: viewer.setSize("fill") }
        MenuRow { glyph: "actual"; text: qsTr("Actual Size"); visible: viewer.active; chosen: app.library.pictureSize === "actual"; onTriggered: viewer.setSize("actual") }
        MenuRow { glyph: "info"; text: viewer.details ? qsTr("Hide Details") : qsTr("Show Details"); visible: viewer.active; onTriggered: viewer.toggleDetails() }
        MenuRow { glyph: "film"; text: app.library.viewerFilm ? qsTr("Hide Film Strip") : qsTr("Show Film Strip"); visible: viewer.active; onTriggered: viewer.toggleFilm() }
        MenuRow { glyph: "check"; text: qsTr("Keep This One"); visible: app.library.copiesShown; onTriggered: app.library.keepCopy(pictureMenu.index) }
        MenuRow { glyph: "all"; text: qsTr("Keep All Copies"); visible: app.library.copiesShown; onTriggered: app.library.keepAllCopies(pictureMenu.index) }
        MenuRow { glyph: "trash"; text: qsTr("Move to Trash"); onTriggered: app.trash(pictureMenu.target) }
    }

    Rectangle {
        id: note
        objectName: "note"
        readonly property alias text: noteText.text
        property bool undo: false
        function show(t, back) { noteText.text = t; undo = back === true; opacity = 1; fade.interval = undo ? 6000 : 1800; fade.restart() }
        opacity: 0; visible: opacity > 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 90 + (viewer.active ? 96 * viewer.rise : 0) }
        width: noteText.implicitWidth + 32 + (undo ? undoButton.width + 6 : 0); height: 38; radius: 19; color: Theme.popup; border { width: 1; color: Theme.line }
        Text { id: noteText; x: 16; anchors.verticalCenter: parent.verticalCenter; color: Theme.ink; font.pixelSize: 13; textFormat: Text.PlainText }
        TextButton { id: undoButton; visible: note.undo; x: noteText.x + noteText.width + 10; y: 5; implicitHeight: 28; text: qsTr("Undo"); onClicked: { note.opacity = 0; app.library.undo() } }
        Behavior on opacity { NumberAnimation { duration: Theme.ms(150) } }
        Timer { id: fade; interval: 1800; onTriggered: note.opacity = 0 }
    }

    // A window that is closed does not tell that it is no longer active, so its visibility is asked too.
    readonly property bool elsewhere: settings.visible && settings.active || help.visible && help.active
    Shortcut { sequences: [StandardKey.SelectAll]; enabled: !elsewhere && !viewer.active && !sidebar.typing; onActivated: app.library.selectAll() }
    Shortcut { sequences: [StandardKey.Find]; enabled: !elsewhere && !viewer.active; onActivated: sidebar.find() }
    Shortcut { sequence: "Escape"; enabled: !elsewhere && !viewer.active && !sidebar.typing; onActivated: app.library.clearSelection() }
    Shortcut { sequences: [StandardKey.Copy]; enabled: !elsewhere && !sidebar.typing; onActivated: app.copy() }
    Shortcut { sequences: [StandardKey.Undo]; enabled: !elsewhere && !sidebar.typing && app.library.canUndo; onActivated: app.library.undo() }
    Shortcut { sequence: "Ctrl+,"; onActivated: settings.open() }
    Shortcut { sequences: [StandardKey.HelpContents]; onActivated: help.open() }
    Shortcut { sequences: [StandardKey.Quit]; onActivated: Qt.quit() }

    Loader { active: app.script.toString() !== ""; Component.onCompleted: if (active) setSource(app.script, { app: app }); onStatusChanged: if (status === Loader.Error) Qt.exit(2) }
}
