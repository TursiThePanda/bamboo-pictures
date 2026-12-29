import QtQuick
import QtQuick.Controls.Basic

// All albums with their depth. index -1 means the selected pictures.
ActionMenu {
    id: root
    required property Library library
    property int index: -1
    signal newAlbum(int index)
    signal added(string name)
    title: qsTr("Add to Album")
    readonly property real tall: Math.min(12 + 30 * (names.length + 1), 420)
    height: tall
    readonly property var names: {
        const out = [], path = []
        for (const a of library.albumTree) { path[a.depth] = a.name; if (!a.smart) out.push({ id: a.id, name: path.slice(0, a.depth + 1).join(" / ") }) }
        return out
    }
    Instantiator {
        model: root.names
        delegate: MenuRow { required property var modelData; glyph: "album"; text: modelData.name; onTriggered: { root.library.addToAlbum(modelData.id, root.index); root.added(modelData.name) } }
        onObjectAdded: (i, o) => root.insertItem(i, o)
        onObjectRemoved: (i, o) => root.removeItem(o)
    }
    MenuRow { glyph: "plus"; text: qsTr("New Album…"); onTriggered: root.newAlbum(root.index) }
}
