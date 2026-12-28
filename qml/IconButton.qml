import QtQuick
import QtQuick.Controls.Basic

AbstractButton {
    id: root
    property string glyph
    property string tip
    property color ink: Theme.ink
    property color fill: "transparent"
    property color hoverFill: Qt.rgba(ink.r, ink.g, ink.b, 0.16)
    property real glyphSize: 16
    property real corner: 8
    implicitWidth: 36
    implicitHeight: 36
    focusPolicy: Qt.TabFocus
    opacity: enabled ? 1 : 0.35
    Accessible.name: tip
    background: Rectangle {
        radius: root.corner
        color: root.fill
        Rectangle { anchors.fill: parent; radius: parent.radius; color: root.hoverFill; visible: root.hovered || root.down }
        Rectangle { anchors.fill: parent; radius: parent.radius; color: "transparent"; border { width: 2; color: Theme.accent } visible: root.visualFocus }
    }
    contentItem: Item { Glyph { anchors.centerIn: parent; name: root.glyph; color: root.ink; size: root.glyphSize } }
    ToolTip.visible: hovered && tip !== ""
    ToolTip.delay: 700
    ToolTip.text: tip
}
