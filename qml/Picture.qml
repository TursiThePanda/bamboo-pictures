import QtQuick

// One picture cropped to its frame with round corners. A second, larger source replaces the first when ready.
Item {
    id: root
    property string source
    property string better
    property real aspect: 1
    property real radius: 0
    // The large image stays while a larger one of the same picture loads, but never stands in for another picture.
    property string held
    readonly property bool sharp: better !== "" && held === source && large.sourceSize.width > 0
    readonly property bool ready: small.status === Image.Ready || sharp
    readonly property bool failed: source !== "" && small.status === Image.Error

    Image { id: small; source: root.source; asynchronous: true; visible: false; smooth: true; mipmap: true }
    Image { id: large; source: root.better; asynchronous: true; visible: false; smooth: true; mipmap: true; retainWhileLoading: true; cache: false; onStatusChanged: if (status === Image.Ready && source.toString() !== "") root.held = root.source }
    ShaderEffect {
        anchors.fill: parent
        visible: root.ready
        property var source: root.sharp ? large : small
        property real radius: root.radius
        property size frame: Qt.size(width, height)
        property real aspect: root.aspect
        fragmentShader: "qrc:/shaders/picture.frag.qsb"
    }
}
