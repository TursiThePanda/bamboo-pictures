import QtQuick

// What can be done with all copies at once, and how far the search for them is.
Rectangle {
    id: root
    objectName: "copyBar"
    required property Library library
    signal remove()
    readonly property bool busy: library.copySearch || library.comparing
    width: row.width + 32; height: 52; radius: 14; color: Theme.popup; border { width: 1; color: Theme.line }
    HoverHandler { blocking: true }
    TapHandler {} // clicks do not fall through to the pictures
    Row {
        id: row
        x: 16; anchors.verticalCenter: parent.verticalCenter; spacing: 16
        Text {
            objectName: "copyText"
            anchors.verticalCenter: parent.verticalCenter; color: Theme.ink; font { pixelSize: 13; weight: Font.DemiBold }
            text: root.library.comparing ? qsTr("Comparing the copies…") : root.library.copySearch ? qsTr("Looking for copies: %1 of %2").arg(root.library.copiesRead).arg(root.library.copiesToRead)
                : qsTr("Copies to remove: %1 (%2)").arg(root.library.shownSpare).arg(root.library.spareSize)
        }
        TextButton { anchors.verticalCenter: parent.verticalCenter; visible: !root.busy; main: true; text: qsTr("Move Copies to Trash…"); onClicked: root.remove() }
    }
}
