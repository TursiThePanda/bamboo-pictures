import QtQuick

// The bar of the window on Windows, as tall as the bar with tabs in Explorer. WinFrame tells the system what lies where.
Item {
    id: root
    required property var frame
    required property Window window
    readonly property int bar: 40
    implicitHeight: bar + frame.inset

    Image { x: 16; y: root.frame.inset + (root.bar - height) / 2; width: 16; height: 16; sourceSize: Qt.size(32, 32); source: "qrc:/assets/bamboo-pictures.png" }
    Text { x: 44; y: root.frame.inset; height: root.bar; verticalAlignment: Text.AlignVCenter; text: root.window.title; color: Theme.ink; opacity: root.window.active ? 1 : 0.6; font.pixelSize: 12 }
    component Sign: Rectangle {
        id: sign
        property string text
        property bool over: mouse.containsMouse
        property bool down: mouse.pressed
        property bool closes: false
        property alias name: sign.objectName
        signal clicked()
        width: 46; height: root.bar
        color: closes && over ? (down ? "#b3c42b1c" : "#c42b1c") : over ? Theme.veil(Theme.ink, down ? 0.04 : 0.08) : "transparent"
        Text { anchors.centerIn: parent; text: sign.text; color: sign.closes && sign.over ? "white" : Theme.ink; opacity: root.window.active || sign.over ? 1 : 0.6; font { family: root.frame.icons; pixelSize: 10 } renderType: Text.NativeRendering }
        MouseArea { id: mouse; anchors.fill: parent; hoverEnabled: true; onClicked: sign.clicked() }
    }
    Row {
        anchors.right: parent.right; y: root.frame.inset
        Sign { objectName: "minimize"; text: "\ue921"; onClicked: root.window.showMinimized(); Accessible.role: Accessible.Button; Accessible.name: qsTr("Minimize") }
        Sign { objectName: "maximize"; text: root.frame.maximized ? "\ue923" : "\ue922"; over: root.frame.over; down: root.frame.down; onClicked: root.frame.toggle(); Accessible.role: Accessible.Button; Accessible.name: qsTr("Maximize") }
        Sign { objectName: "close"; text: "\ue8bb"; closes: true; onClicked: root.window.close(); Accessible.role: Accessible.Button; Accessible.name: qsTr("Close") }
    }
}
