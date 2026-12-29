import QtQuick
import QtQuick.Controls.Basic

MenuItem {
    id: root
    property string glyph
    property int inset: glyph !== "" ? 38 : 14
    property bool more: false // opens another menu
    property bool chosen: false // the one of several that holds now
    Accessible.checked: chosen
    implicitWidth: 220
    implicitHeight: visible ? 30 : 0
    height: implicitHeight
    padding: 0
    contentItem: Text { leftPadding: root.inset; rightPadding: 14; text: root.text; textFormat: Text.PlainText; color: root.highlighted ? Theme.accentInk : root.enabled ? Theme.ink : Theme.dim; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight }
    Glyph { objectName: "glyph"; visible: root.glyph !== ""; x: 14; anchors.verticalCenter: parent.verticalCenter; size: 15; name: root.glyph; color: root.highlighted ? Theme.accentInk : root.enabled ? Theme.ink : Theme.dim }
    Glyph { objectName: "chosen"; visible: root.chosen; x: root.width - 26; anchors.verticalCenter: parent.verticalCenter; size: 13; name: "check"; color: root.highlighted ? Theme.accentInk : Theme.ink }
    arrow: Glyph { visible: root.more; x: root.width - 26; anchors.verticalCenter: parent?.verticalCenter; size: 12; name: "next"; color: root.highlighted ? Theme.accentInk : Theme.dim }
    background: Item { Rectangle { anchors { fill: parent; leftMargin: 5; rightMargin: 5 } radius: 6; color: root.highlighted ? Theme.accent : "transparent" } }
}
