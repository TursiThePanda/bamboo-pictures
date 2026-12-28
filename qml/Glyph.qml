import QtQuick

Image {
    property string name
    property color color: "white"
    property real size: 16
    width: size
    height: size
    source: name === "" ? "" : "image://glyph/" + name + "/" + Math.round(size * Screen.devicePixelRatio) + "/" + color.toString().slice(1)
}
