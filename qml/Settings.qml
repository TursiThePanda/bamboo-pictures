import QtQuick
import QtQuick.Controls.Basic

Rectangle {
    id: root
    required property Library library
    width: 320; height: body.height + 34; radius: 14; color: "#232b2c"; border { width: 1; color: "#3c4647" }
    TapHandler {}
    HoverHandler { blocking: true } // the tiles below do not react
    Column {
        id: body
        x: 18; y: 16; width: parent.width - 36; spacing: 14
        Item {
            width: parent.width; height: 30
            Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Appearance"); color: "#eef2f0"; font { pixelSize: 16; weight: Font.DemiBold } }
            IconButton { anchors.right: parent.right; implicitWidth: 30; implicitHeight: 30; glyph: "close"; glyphSize: 14; tip: qsTr("Close settings"); onClicked: root.visible = false }
        }
        Item {
            width: parent.width; height: 18
            Text { text: qsTr("Gaps between pictures"); color: "#eef2f0"; font.pixelSize: 13 }
            Text { anchors.right: parent.right; text: root.library.gap === 0 ? qsTr("None, edge to edge") : qsTr("%1 px").arg(root.library.gap); color: "#c4ccc9"; font.pixelSize: 13 }
        }
        Slider {
            id: gaps
            width: parent.width; height: 22; from: 0; to: 24; stepSize: 1; snapMode: Slider.SnapAlways
            value: root.library.gap
            onMoved: root.library.gap = value
            Accessible.name: qsTr("Gaps between pictures")
            background: Rectangle { y: 9; width: gaps.width; height: 4; radius: 2; color: "#4a5556"; Rectangle { width: gaps.visualPosition * parent.width; height: 4; radius: 2; color: "#87c653" } }
            handle: Rectangle { x: gaps.visualPosition * (gaps.width - width); y: 2; width: 18; height: 18; radius: 9; color: "white"; border { width: gaps.visualFocus ? 3 : 0; color: "#9bd766" } }
        }
        Text { width: parent.width; wrapMode: Text.Wrap; text: qsTr("The margin and round corners follow the gap."); color: "#c4ccc9"; font.pixelSize: 12 }
        TextButton { text: qsTr("Default"); implicitHeight: 32; enabled: root.library.gap !== 6 || root.library.tileSize !== 1; onClicked: { root.library.gap = 6; root.library.tileSize = 1 } }
        Rectangle {
            width: parent.width; height: 32; radius: 8; color: "#17ffffff"
            Row {
                anchors { fill: parent; margins: 2 } spacing: 2
                Repeater {
                    model: [["system", qsTr("System")], ["light", qsTr("Light")], ["dark", qsTr("Dark")]]
                    TextButton { required property var modelData; width: (parent.width - 4) / 3; implicitHeight: 28; text: modelData[1]; fill: root.library.theme === modelData[0] ? "#617f8c86" : "transparent"; onClicked: root.library.theme = modelData[0] }
                }
            }
        }
    }
}
