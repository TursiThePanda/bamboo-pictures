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
    font.family: "Inter"
    color: theme.back

    readonly property bool dark: library.theme === "dark" || (library.theme !== "light" && Application.styleHints.colorScheme !== Qt.Light)
    readonly property QtObject theme: QtObject {
        readonly property color back: app.dark ? "#1b2122" : "#f1f4f2"
        readonly property color panel: app.dark ? "#23292a" : "#e6ebe8"
        readonly property color ink: app.dark ? "#eef2f0" : "#17201d"
        readonly property color dim: app.dark ? "#a9b2af" : "#54605b"
        readonly property color accent: app.dark ? "#86c250" : "#356b12"
        readonly property color navOn: app.dark ? "#43602f" : "#41791a"
        readonly property color navInk: "#ffffff"
        readonly property color hover: app.dark ? "#12ffffff" : "#12000000"
        readonly property color field: app.dark ? "#17ffffff" : "#14000000"
        readonly property color chosen: app.dark ? "#617f8c86" : "#c8d2cd"
        readonly property color empty: app.dark ? "#2a3132" : "#dde3e0"
    }
    readonly property alias gallery: gallery
    readonly property alias viewer: viewer
    readonly property alias sidebar: sidebar
    readonly property alias settings: settings

    function open(index) { if (!viewer.active && index >= 0) viewer.open(index) }
    function askFolder() { folders.open() }
    // A new album may be made for pictures: they go in as soon as it has a name.
    property int waiting: -2 // -2 nothing, -1 the selection, else one picture
    function newAlbumFor(index) { if (viewer.active) viewer.close(); waiting = index; sidebar.newAlbum(0) }
    function albumMade(id) { if (waiting > -2 && id) { library.addToAlbum(id, waiting); library.clearSelection() } waiting = -2 }

    FolderDialog { id: folders; title: qsTr("Choose a folder with pictures"); onAccepted: app.library.addFolder(selectedFolder) }

    Sidebar {
        id: sidebar
        library: app.library; theme: app.theme
        width: 232; height: parent.height
        x: -width * viewer.grow
        visible: viewer.grow < 1
        enabled: !viewer.active
        settingsOpen: settings.visible
        onAskFolder: app.askFolder()
        onToggleSettings: settings.visible = !settings.visible
        onMade: id => app.albumMade(id)
        onDropped: app.waiting = -2
    }
    Gallery {
        id: gallery
        library: app.library; theme: app.theme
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
        onAskAlbum: { albumMenu.index = -1; albumMenu.popup(app.contentItem, x + width / 2 - 110, y - Math.min(albumMenu.implicitHeight, 420) - 8) }
    }
    Settings { id: settings; visible: false; library: app.library; x: 244; anchors { bottom: parent.bottom; bottomMargin: 12 } }
    Viewer {
        id: viewer
        anchors.fill: parent
        library: app.library; gallery: gallery
        onClosed: gallery.forceActiveFocus()
        onAskAlbum: item => { albumMenu.index = index; const p = item.mapToItem(app.contentItem, 0, 0); albumMenu.popup(app.contentItem, p.x, p.y - Math.min(albumMenu.implicitHeight, 420) - 10) }
    }

    AlbumMenu { id: albumMenu; library: app.library; onNewAlbum: i => app.newAlbumFor(i); onAdded: name => { if (index < 0) app.library.clearSelection(); note.show(qsTr("Added to %1").arg(name)) } }
    ActionMenu {
        id: pictureMenu
        property int index: -1
        // The menu of a selected picture works on the whole selection.
        readonly property bool many: index >= 0 && app.library.isSelected(index) && app.library.selected > 1
        readonly property int target: many ? -1 : index
        readonly property int album: app.library.scope.startsWith("album:") ? Number(app.library.scope.slice(6)) : 0
        function show(i) { index = -1; index = i; popup() }
        MenuItem { text: qsTr("Open"); onTriggered: app.open(pictureMenu.index) }
        MenuItem { text: qsTr("Add or Remove Star"); onTriggered: app.library.star(pictureMenu.target) }
        MenuItem { text: qsTr("Add to Album…"); onTriggered: { albumMenu.index = pictureMenu.target; albumMenu.popup() } }
        MenuItem { text: qsTr("Remove from This Album"); visible: pictureMenu.album > 0; onTriggered: app.library.removeFromAlbum(pictureMenu.album, pictureMenu.target) }
        MenuItem { text: qsTr("Show in Folder"); onTriggered: app.library.showInFolder(pictureMenu.index) }
        MenuItem { text: qsTr("Copy Path"); onTriggered: app.library.copyPath(pictureMenu.index) }
    }

    Rectangle {
        id: note
        function show(t) { noteText.text = t; opacity = 1; fade.restart() }
        opacity: 0; visible: opacity > 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 90 }
        width: noteText.implicitWidth + 32; height: 38; radius: 19; color: "#ee232b2c"
        Text { id: noteText; anchors.centerIn: parent; color: "white"; font.pixelSize: 13; textFormat: Text.PlainText }
        Behavior on opacity { NumberAnimation { duration: 150 } }
        Timer { id: fade; interval: 1800; onTriggered: note.opacity = 0 }
    }

    Shortcut { sequences: [StandardKey.SelectAll]; enabled: !viewer.active && !sidebar.typing; onActivated: app.library.selectAll() }
    Shortcut { sequences: [StandardKey.Find]; enabled: !viewer.active; onActivated: sidebar.find() }
    Shortcut { sequence: "Escape"; enabled: !viewer.active && !sidebar.typing; onActivated: settings.visible ? settings.visible = false : app.library.clearSelection() }
    Shortcut { sequences: [StandardKey.Quit]; onActivated: Qt.quit() }

    Loader { active: app.script.toString() !== ""; Component.onCompleted: if (active) setSource(app.script, { app: app }) }
}
