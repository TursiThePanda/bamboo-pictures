import QtQuick
import QtQuick.Controls.Basic

// What can be done with an album or a folder, in the panel and on its tile.
ActionMenu {
    id: root
    required property Library library
    property var place: ({})
    signal newAlbum(int parent)
    signal rename(int id, string name)
    signal renameFolder(string path, string name)
    signal relocate(string path)
    signal changeRule(int id)
    signal remove(var place)
    signal hide(string key)
    readonly property bool folder: place.path !== undefined
    readonly property bool first: library.start === place.key
    function show(key) { place = library.place(key); popup() }
    MenuRow { glyph: "plus"; text: qsTr("New Album Inside…"); visible: !root.folder && !root.place.smart; onTriggered: root.newAlbum(root.place.id) }
    MenuRow { glyph: "search"; text: qsTr("Change Search…"); visible: root.place.smart === true; onTriggered: root.changeRule(root.place.id) }
    MenuRow { glyph: "pencil"; text: qsTr("Rename…"); onTriggered: root.folder ? root.renameFolder(root.place.path, root.place.name) : root.rename(root.place.id, root.place.name) }
    MenuRow { glyph: "star"; text: root.place.starred ? qsTr("Remove Star") : qsTr("Add Star"); onTriggered: root.library.starPlace(root.place.key) }
    MenuRow { glyph: "home"; text: root.first ? qsTr("Do Not Show After Start") : qsTr("Show After Start"); onTriggered: root.library.start = root.first ? "all" : root.place.key }
    MenuRow { glyph: root.place.hidden ? "eye" : "eyeOff"; text: root.place.hidden ? qsTr("Show Again") : qsTr("Hide"); onTriggered: root.place.hidden ? root.library.hideSection(root.place.key, false) : root.hide(root.place.key) }
    MenuRow { glyph: "all"; text: qsTr("Choose Cover Automatically"); visible: (root.place.cover ?? 0) > 0; onTriggered: root.library.setCover(root.place.id, -1) }
    MenuRow { glyph: "trash"; text: qsTr("Delete Album…"); visible: !root.folder; onTriggered: root.remove(root.place) }
    MenuRow { glyph: "folder"; text: qsTr("Show in Folder"); visible: root.folder; onTriggered: root.library.showFolder(root.place.path) }
    MenuRow { glyph: "copy"; text: qsTr("Find Duplicates"); visible: root.folder; onTriggered: root.library.findCopies(root.place.path) }
    MenuRow { glyph: "scan"; text: qsTr("Scan Folder"); visible: root.folder; onTriggered: root.library.scanFolder(root.place.path) }
    MenuRow { glyph: "disk"; text: qsTr("Change Location…"); visible: root.place.root === true; onTriggered: root.relocate(root.place.path) }
    MenuRow { glyph: "minus"; text: qsTr("Remove from Library"); visible: root.place.root === true; onTriggered: root.library.removeFolder(root.place.path) }
}
