import QtQuick
import QtQuick.Controls.Basic

Item {
    id: root
    property string text
    property string addTip
    property bool open: true
    property bool place: false   // the name shows a place, only the arrow folds
    property bool current: false
    property bool canHide: false
    signal hide()
    signal add()
    signal go()
    readonly property color ink: current ? Theme.accentInk : Theme.dim
    implicitHeight: place ? 26 : 22
    width: parent ? parent.width : 0
    Rectangle { visible: root.place; anchors.fill: parent; radius: 7; color: root.current ? Theme.accent : hover.hovered ? Theme.hover : "transparent" }
    HoverHandler { id: hover }
    AbstractButton {
        id: fold
        anchors { left: parent.left; right: root.place ? arrow.left : root.canHide ? eye.left : plus.left; top: parent.top; bottom: parent.bottom }
        focusPolicy: Qt.TabFocus
        Accessible.name: root.text
        onClicked: if (root.place) root.go(); else root.open = !root.open
        contentItem: Item {
            Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: root.text; color: root.ink; font { pixelSize: 12; weight: Font.DemiBold; underline: fold.visualFocus } }
            Glyph { visible: !root.place; anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter } size: 12; name: "chevron"; color: Theme.dim; rotation: root.open ? 0 : -90 }
        }
    }
    IconButton {
        id: arrow
        visible: root.place; anchors { right: root.canHide ? eye.left : plus.left; verticalCenter: parent.verticalCenter }
        implicitWidth: 22; implicitHeight: 22; corner: 6; glyphSize: 12; glyph: "chevron"; ink: root.ink; rotation: root.open ? 0 : -90
        Accessible.name: qsTr("Inside %1").arg(root.text); onClicked: root.open = !root.open
    }
    IconButton {
        id: eye
        objectName: "hide"
        visible: root.canHide; anchors { right: plus.left; verticalCenter: parent.verticalCenter }
        implicitWidth: 22; implicitHeight: 22; corner: 6; glyphSize: 13; glyph: "eyeOff"; ink: root.ink; tip: qsTr("Hide")
        Accessible.description: root.text; onClicked: root.hide()
    }
    IconButton {
        id: plus
        visible: root.addTip !== ""
        anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
        implicitWidth: 22; implicitHeight: 22; corner: 6; glyphSize: 12; glyph: "plus"; ink: root.ink; tip: root.addTip
        onClicked: { root.open = true; root.add() }
    }
}
