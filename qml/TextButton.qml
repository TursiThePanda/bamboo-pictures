import QtQuick
import QtQuick.Controls.Basic

AbstractButton {
    id: root
    property bool main: false
    property color ink: main ? Theme.accentInk : Theme.ink
    property color fill: main ? Theme.accent : Theme.veil(Theme.ink, 0.13)
    implicitHeight: 34
    implicitWidth: label.implicitWidth + 28
    focusPolicy: Qt.TabFocus
    opacity: enabled ? 1 : 0.4
    background: Rectangle {
        radius: 8
        color: root.fill
        Rectangle { anchors.fill: parent; radius: 8; color: Theme.veil(root.ink, 0.12); visible: root.hovered || root.down }
        Rectangle { anchors { fill: parent; margins: -2 } radius: 10; color: "transparent"; border { width: 2; color: Theme.accent } visible: root.visualFocus }
    }
    contentItem: Text {
        id: label
        text: root.text
        color: root.ink
        font { pixelSize: 13; weight: Font.DemiBold }
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
