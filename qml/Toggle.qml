import QtQuick
import QtQuick.Controls.Basic

// A line of text with a switch at its right end. Set on, act on turned.
AbstractButton {
    id: root
    property bool on: false
    property color ink: Theme.ink
    property int inset: 14
    signal turned(bool on)
    implicitHeight: 24
    focusPolicy: Qt.TabFocus
    opacity: enabled ? 1 : 0.45
    Accessible.role: Accessible.CheckBox
    Accessible.name: text
    Accessible.checked: on
    onClicked: turned(!on)
    contentItem: Item {
        Text { x: root.inset; anchors.verticalCenter: parent.verticalCenter; text: root.text; color: root.ink; font.pixelSize: 13 }
        Rectangle {
            anchors { right: parent.right; rightMargin: root.inset; verticalCenter: parent.verticalCenter }
            width: 34; height: 20; radius: 10; color: root.on ? Theme.accent : Theme.veil(Theme.ink, 0.25)
            border { width: root.visualFocus ? 2 : 0; color: Theme.ink }
            Rectangle { x: root.on ? 16 : 2; y: 2; width: 16; height: 16; radius: 8; color: root.on ? Theme.accentInk : "white"; Behavior on x { NumberAnimation { duration: Theme.ms(120) } } }
        }
    }
}
