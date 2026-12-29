import QtQuick

// An album or a folder as a tile: its cover, below it the name and the number of pictures.
Item {
    id: root
    objectName: "card"
    required property Library library
    required property var card
    required property int index
    property bool near: true     // on screen or close to it
    property bool cursor: false  // chosen by the keyboard
    property bool target: false  // pictures are held over it
    signal opened()
    signal menu()
    readonly property rect spot: library.cardRect(index, library.revision)
    readonly property string sign: card.kind === "folder" ? "folder" : card.kind === "smart" ? "smart" : "album"
    readonly property string pictures: card.count === 0 ? qsTr("No pictures") : card.count === 1 ? qsTr("1 picture") : qsTr("%1 pictures").arg(card.count)
    readonly property string detail: card.away ? qsTr("Not connected") : card.inside === 0 ? pictures : pictures + ", " + (card.inside === 1 ? qsTr("1 album") : qsTr("%1 albums").arg(card.inside))
    x: spot.x; y: spot.y; width: spot.width; height: spot.height
    Accessible.role: Accessible.Button
    Accessible.name: card.name + ", " + detail
    Accessible.onPressAction: opened()

    Item {
        id: cover
        width: parent.width; height: parent.height - 42; opacity: root.card.away ? 0.35 : 1
        Rectangle { anchors.fill: parent; radius: 9; visible: !art.ready; color: hover.hovered ? Theme.veil(Theme.ink, 0.13) : Theme.veil(Theme.ink, 0.08); Glyph { anchors.centerIn: parent; size: 34; name: root.sign; color: Theme.veil(Theme.ink, 0.3) } }
        Picture { id: art; anchors.fill: parent; radius: 9; aspect: root.card.aspect; source: root.near && root.card.cover ? root.library.cover(root.card.cover, Math.max(width, height * aspect, height, width / aspect) * Screen.devicePixelRatio) : "" }
        Glyph { visible: root.card.starred && art.ready; x: 9; y: 9; name: "starFull"; color: "#ffffff" }
        Glyph { visible: root.card.starred && !art.ready; x: 9; y: 9; name: "starFull"; color: Theme.dim }
    }
    Rectangle {
        anchors.fill: cover; radius: 9
        color: root.target ? Theme.veil(Theme.accent, 0.25) : "transparent"
        border { width: root.target ? 3 : root.cursor ? 2 : hover.hovered ? 1 : 0; color: root.target || root.cursor ? Theme.accent : Theme.veil(Theme.ink, 0.35) }
    }
    Row {
        x: 2; y: cover.height + 6; spacing: 6; width: parent.width - 4
        Glyph { id: icon; visible: root.card.kind !== "album"; size: 14; anchors.verticalCenter: parent.verticalCenter; name: root.sign; color: Theme.accent }
        Text { width: parent.width - (icon.visible ? 20 : 0); text: root.card.name; color: root.card.away ? Theme.dim : Theme.ink; elide: Text.ElideRight; font { pixelSize: 13; weight: Font.DemiBold } textFormat: Text.PlainText }
    }
    Text { x: 2; y: cover.height + 24; width: parent.width - 4; text: root.card.kind === "folder" ? qsTr("Folder") + ", " + root.detail.toLowerCase() : root.detail; color: Theme.dim; elide: Text.ElideRight; font.pixelSize: 12 }
    HoverHandler { id: hover; enabled: root.enabled }
    TapHandler { onTapped: root.opened() }
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.menu() }
}
