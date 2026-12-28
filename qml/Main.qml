import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs

ApplicationWindow {
    id: app
    required property Library library
    property url script
    width: 1280; height: 800
    minimumWidth: 760; minimumHeight: 480
    visible: true
    title: qsTr("Bamboo Pictures")
    color: Theme.back

    Binding { target: Theme; property: "mode"; value: app.library.theme }
    readonly property alias gallery: gallery
    readonly property alias viewer: viewer
    readonly property alias sidebar: sidebar
    readonly property alias settings: settings

    function open(index) { if (!viewer.active && index >= 0) viewer.open(index) }
    function askFolder(window) { folders.parentWindow = window ?? app; folders.open() }
    onClosing: settings.close()
    // A new album may be made for pictures: they go in as soon as it has a name.
    property int waiting: -2 // -2 nothing, -1 the selection, else one picture
    function newAlbumFor(index) { if (viewer.active) viewer.close(); waiting = index; sidebar.newAlbum(0) }
    function albumMade(id) { if (waiting > -2 && id) { library.addToAlbum(id, waiting); library.clearSelection() } waiting = -2 }

    FolderDialog { id: folders; title: qsTr("Choose a folder with pictures"); onAccepted: app.library.addFolder(selectedFolder) }

    Sidebar {
        id: sidebar
        library: app.library
        width: 232; height: parent.height
        x: -width * viewer.grow
        visible: viewer.grow < 1
        enabled: !viewer.active
        onAskFolder: app.askFolder()
        onAskSettings: settings.open()
        onMade: id => app.albumMade(id)
        onDropped: app.waiting = -2
    }
    Gallery {
        id: gallery
        library: app.library
        x: 232; width: parent.width - 232; height: parent.height
        opacity: 1 - viewer.grow
        visible: viewer.grow < 1
        enabled: !viewer.active
        hiddenIndex: viewer.active ? viewer.index : -1
        focus: true
        onOpenPicture: i => app.open(i)
        onMenuFor: i => pictureMenu.show(i)
        onAskFolder: app.askFolder()
    }
    SelectionBar {
        library: app.library
        visible: !viewer.active && app.library.selected > 0
        x: 232 + (parent.width - 232 - width) / 2
        anchors { bottom: parent.bottom; bottomMargin: gallery.film ? 122 : 26 }
        onAskAlbum: { albumMenu.index = -1; albumMenu.popup(app.contentItem, x + width / 2 - 110, y - albumMenu.tall - 8) }
    }
    Settings { id: settings; library: app.library; onAskFolder: app.askFolder(settings) }
    Viewer {
        id: viewer
        anchors.fill: parent
        library: app.library; gallery: gallery
        onClosed: gallery.forceActiveFocus()
        onAskMenu: pictureMenu.show(index)
        onAskAlbum: item => { albumMenu.index = index; const p = item.mapToItem(app.contentItem, 0, 0); albumMenu.popup(app.contentItem, p.x, p.y - albumMenu.tall - 10) }
    }

    AlbumMenu { id: albumMenu; library: app.library; onNewAlbum: i => app.newAlbumFor(i); onAdded: name => { if (index < 0) app.library.clearSelection(); note.show(qsTr("Added to %1").arg(name)) } }
    ActionMenu {
        id: pictureMenu
        property int index: -1
        // The menu of a selected picture works on the whole selection.
        readonly property bool many: !viewer.active && index >= 0 && app.library.isSelected(index) && app.library.selected > 1
        readonly property int target: many ? -1 : index
        readonly property int album: app.library.scope.startsWith("album:") ? Number(app.library.scope.slice(6)) : 0
        function show(i) { index = -1; index = i; popup() }
        MenuRow { text: qsTr("Open"); visible: !viewer.active; onTriggered: app.open(pictureMenu.index) }
        MenuRow { text: qsTr("Add or Remove Star"); onTriggered: app.library.star(pictureMenu.target) }
        MenuRow { text: qsTr("Add to Album…"); onTriggered: { albumMenu.index = pictureMenu.target; albumMenu.popup() } }
        MenuRow { text: qsTr("Remove from This Album"); visible: pictureMenu.album > 0; onTriggered: app.library.removeFromAlbum(pictureMenu.album, pictureMenu.target) }
        MenuRow { text: qsTr("Show in Folder"); onTriggered: app.library.showInFolder(pictureMenu.index) }
        MenuRow { text: qsTr("Copy Path"); onTriggered: app.library.copyPath(pictureMenu.index) }
        MenuRow { text: app.library.pictureSize === "actual" ? qsTr("Fit in the Window") : qsTr("Actual Size"); visible: viewer.active; onTriggered: viewer.toggleActual() }
        MenuRow { text: viewer.details ? qsTr("Hide Details") : qsTr("Show Details"); visible: viewer.active; onTriggered: viewer.toggleDetails() }
        MenuRow { text: app.library.viewerFilm ? qsTr("Hide Film Strip") : qsTr("Show Film Strip"); visible: viewer.active; onTriggered: viewer.toggleFilm() }
    }

    Rectangle {
        id: note
        function show(t) { noteText.text = t; opacity = 1; fade.restart() }
        opacity: 0; visible: opacity > 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 90 + (viewer.active ? 96 * viewer.rise : 0) }
        width: noteText.implicitWidth + 32; height: 38; radius: 19; color: Theme.popup; border { width: 1; color: Theme.line }
        Text { id: noteText; anchors.centerIn: parent; color: Theme.ink; font.pixelSize: 13; textFormat: Text.PlainText }
        Behavior on opacity { NumberAnimation { duration: 150 } }
        Timer { id: fade; interval: 1800; onTriggered: note.opacity = 0 }
    }

    Shortcut { sequences: [StandardKey.SelectAll]; enabled: !settings.active && !viewer.active && !sidebar.typing; onActivated: app.library.selectAll() }
    Shortcut { sequences: [StandardKey.Find]; enabled: !settings.active && !viewer.active; onActivated: sidebar.find() }
    Shortcut { sequence: "Escape"; enabled: !settings.active && !viewer.active && !sidebar.typing; onActivated: app.library.clearSelection() }
    Shortcut { sequence: "Ctrl+,"; onActivated: settings.open() }
    Shortcut { sequences: [StandardKey.Quit]; onActivated: Qt.quit() }

    Loader { active: app.script.toString() !== ""; Component.onCompleted: if (active) setSource(app.script, { app: app }) }
}
