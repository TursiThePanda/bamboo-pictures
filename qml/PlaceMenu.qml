import QtQuick
import QtQuick.Controls.Basic

// What can be done with an album or a folder, in the panel and on its tile.
ActionMenu {
    id: root
    required property Library library
    property var place: ({})
    signal newAlbum(int parent)
    signal rename(int id, string name)
    signal changeRule(int id)
    signal remove(var place)
    readonly property bool folder: place.path !== undefined
    readonly property bool first: library.start === place.key
    function show(key) { place = library.place(key); popup() }
    MenuRow { text: qsTr("New Album Inside…"); visible: !root.folder && !root.place.smart; onTriggered: root.newAlbum(root.place.id) }
    MenuRow { text: qsTr("Change Search…"); visible: root.place.smart === true; onTriggered: root.changeRule(root.place.id) }
    MenuRow { text: qsTr("Rename…"); visible: !root.folder; onTriggered: root.rename(root.place.id, root.place.name) }
    MenuRow { text: root.place.starred ? qsTr("Remove Star") : qsTr("Add Star"); onTriggered: root.library.starPlace(root.place.key) }
    MenuRow { text: root.first ? qsTr("Do Not Show After Start") : qsTr("Show After Start"); onTriggered: root.library.start = root.first ? "all" : root.place.key }
    MenuRow { text: qsTr("Choose Cover Automatically"); visible: (root.place.cover ?? 0) > 0; onTriggered: root.library.setCover(root.place.id, -1) }
    MenuRow { text: qsTr("Delete Album…"); visible: !root.folder; onTriggered: root.remove(root.place) }
    MenuRow { text: qsTr("Show in Folder"); visible: root.folder; onTriggered: root.library.showFolder(root.place.path) }
    MenuRow { text: qsTr("Look for New Pictures"); visible: root.folder && !root.library.autoLook; onTriggered: root.library.rescan() }
    MenuRow { text: qsTr("Remove from Library"); visible: root.place.root === true; onTriggered: root.library.removeFolder(root.place.path) }
}
