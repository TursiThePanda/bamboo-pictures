import QtQuick
import QtQuick.Controls.Basic

Item {
    id: root
    required property var theme
    property string text
    property string addTip
    property bool open: true
    signal add()
    implicitHeight: 22
    width: parent ? parent.width : 0
    AbstractButton {
        id: fold
        anchors { left: parent.left; right: plus.left; top: parent.top; bottom: parent.bottom }
        focusPolicy: Qt.TabFocus
        Accessible.name: root.text
        onClicked: root.open = !root.open
        contentItem: Item {
            Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: root.text; color: root.theme.dim; font { pixelSize: 12; weight: Font.DemiBold; underline: fold.visualFocus } }
            Glyph { anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter } size: 12; name: "chevron"; color: root.theme.dim; rotation: root.open ? 0 : -90 }
        }
    }
    IconButton {
        id: plus
        anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
        implicitWidth: 22; implicitHeight: 22; corner: 6; glyphSize: 12; glyph: "plus"; ink: root.theme.dim; tip: root.addTip
        onClicked: { root.open = true; root.add() }
    }
}
