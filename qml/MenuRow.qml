import QtQuick
import QtQuick.Controls.Basic

MenuItem {
    id: root
    implicitWidth: 220
    implicitHeight: visible ? 30 : 0
    height: implicitHeight
    padding: 0
    contentItem: Text { leftPadding: 14; rightPadding: 14; text: root.text; textFormat: Text.PlainText; color: root.highlighted ? Theme.accentInk : root.enabled ? Theme.ink : Theme.dim; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight }
    background: Item { Rectangle { anchors { fill: parent; leftMargin: 5; rightMargin: 5 } radius: 6; color: root.highlighted ? Theme.accent : "transparent" } }
}
