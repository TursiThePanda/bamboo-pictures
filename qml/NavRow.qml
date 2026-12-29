import QtQuick
import QtQuick.Controls.Basic

// One line of the left panel: a place, an album or a folder.
Item {
    id: root
    property string glyph
    property string text
    property int count: -1
    property int depth: 0
    property bool kids: false
    property bool open: false
    property bool current: false
    property bool canAdd: false
    property bool addSpace: canAdd // keeps the numbers of a list in one column
    property string addGlyph: "plus"
    property bool addAlways: false // not only under the pointer
    property bool tree: false
    property string addTip: qsTr("New album inside %1").arg(text)
    signal go()
    signal flip()
    signal add()
    signal menu()
    property bool takes: false   // pictures can be dropped on it
    signal taken()
    implicitHeight: 28
    width: parent ? parent.width : 0
    readonly property color ink: current ? Theme.accentInk : Theme.ink

    Rectangle {
        anchors.fill: parent
        radius: 7
        color: root.current ? Theme.accent : hover.hovered ? Theme.hover : "transparent"
        border { width: line.visualFocus || over.containsDrag ? 2 : 0; color: Theme.accent }
    }
    DropArea { id: over; anchors.fill: parent; enabled: root.takes; onDropped: drop => { drop.accept(Qt.CopyAction); root.taken() } }
    HoverHandler { id: hover }
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.menu() }
    AbstractButton {
        id: line
        anchors { left: parent.left; right: tail.left; top: parent.top; bottom: parent.bottom }
        focusPolicy: Qt.TabFocus
        Accessible.name: root.text
        onClicked: root.go()
        contentItem: Item {
            Glyph { id: icon; x: 10 + root.depth * 16; anchors.verticalCenter: parent.verticalCenter; name: root.glyph; color: root.current ? Theme.accentInk : Theme.ink }
            Text {
                anchors { left: icon.right; leftMargin: 10; right: number.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                text: root.text; color: root.ink; elide: Text.ElideRight; font.pixelSize: 13; textFormat: Text.PlainText
            }
            Text {
                id: number
                anchors { right: parent.right; rightMargin: root.tree ? 4 : 10; verticalCenter: parent.verticalCenter }
                text: root.count < 0 ? "" : root.count.toLocaleString(Qt.locale("cs_CZ"), "f", 0)
                color: root.current ? Theme.accentInk : Theme.dim; font.pixelSize: 12
            }
        }
    }
    Row {
        id: tail
        anchors { right: parent.right; rightMargin: root.tree ? 4 : 0; verticalCenter: parent.verticalCenter }
        IconButton {
            visible: root.addSpace; enabled: root.canAdd; opacity: root.canAdd && (root.addAlways || hover.hovered || visualFocus) ? 1 : 0
            implicitWidth: 20; implicitHeight: 22; corner: 6; glyphSize: root.addGlyph === "plus" ? 12 : 13; glyph: root.addGlyph; ink: root.ink
            tip: root.addTip; onClicked: root.add()
        }
        IconButton {
            visible: root.tree; opacity: root.kids ? 1 : 0; enabled: root.kids
            implicitWidth: 20; implicitHeight: 22; corner: 6; glyphSize: 12; glyph: "chevron"; ink: root.ink; rotation: root.open ? 0 : -90
            Accessible.name: qsTr("Inside %1").arg(root.text); onClicked: root.flip()
        }
    }
}
