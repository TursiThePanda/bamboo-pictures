import QtQuick
import QtQuick.Controls.Basic

AbstractButton {
    id: root
    property bool main: false
    property color ink: main ? "#10200a" : "white"
    property color fill: main ? "#87c653" : Qt.rgba(1, 1, 1, 0.13)
    implicitHeight: 34
    implicitWidth: label.implicitWidth + 28
    focusPolicy: Qt.TabFocus
    opacity: enabled ? 1 : 0.4
    background: Rectangle {
        radius: 8
        color: root.fill
        Rectangle { anchors.fill: parent; radius: 8; color: "#24ffffff"; visible: root.hovered || root.down }
        Rectangle { anchors { fill: parent; margins: -2 } radius: 10; color: "transparent"; border { width: 2; color: "#9bd766" } visible: root.visualFocus }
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
