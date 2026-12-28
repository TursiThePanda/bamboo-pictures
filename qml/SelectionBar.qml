import QtQuick

Rectangle {
    id: root
    required property Library library
    signal askAlbum()
    readonly property int album: library.scope.startsWith("album:") ? Number(library.scope.slice(6)) : 0
    width: row.width + 24; height: 52; radius: 14; color: Theme.popup; border { width: 1; color: Theme.line }
    HoverHandler { blocking: true }
    TapHandler {} // clicks do not fall through to the pictures
    Row {
        id: row
        x: 16; anchors.verticalCenter: parent.verticalCenter; spacing: 8
        Text { anchors.verticalCenter: parent.verticalCenter; rightPadding: 8; text: qsTr("%1 selected").arg(root.library.selected); color: Theme.ink; font { pixelSize: 13; weight: Font.DemiBold } }
        IconButton { implicitWidth: 40; glyph: "star"; fill: Theme.field; tip: qsTr("Add or remove star"); onClicked: root.library.star(-1) }
        TextButton { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Add to Album…"); onClicked: root.askAlbum() }
        TextButton { anchors.verticalCenter: parent.verticalCenter; visible: root.album > 0; text: qsTr("Remove from Album"); onClicked: root.library.removeFromAlbum(root.album, -1) }
        IconButton { glyph: "close"; tip: qsTr("Clear selection"); onClicked: root.library.clearSelection() }
    }
}
