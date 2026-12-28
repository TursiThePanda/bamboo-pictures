import QtQuick
import QtQuick.Controls.Basic

Menu {
    id: root
    property real wide: 220
    popupType: Popup.Item
    topPadding: 6; bottomPadding: 6
    background: Rectangle { implicitWidth: root.wide; radius: 10; color: "#232b2c"; border { width: 1; color: "#3c4647" } }
    delegate: MenuItem {
        id: item
        implicitHeight: visible ? 30 : 0
        height: implicitHeight
        contentItem: Text { leftPadding: 8; rightPadding: 16; text: item.text; textFormat: Text.PlainText; color: item.enabled ? "#eef2f0" : "#87918e"; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight }
        background: Rectangle { anchors { fill: parent; leftMargin: 5; rightMargin: 5 } radius: 6; color: item.highlighted ? "#4a6b33" : "transparent" }
        arrow: Glyph { x: item.width - 22; anchors.verticalCenter: parent.verticalCenter; size: 12; name: "chevron"; rotation: -90; visible: item.subMenu; color: "#eef2f0" }
    }
}
