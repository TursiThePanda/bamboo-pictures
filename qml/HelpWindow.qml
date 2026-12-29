import QtQuick
import QtQuick.Controls.Basic

// The help: its pages on the left, the chosen one on the right.
Window {
    id: root
    required property Library library
    property string page: "README"
    readonly property var pages: Help.pages(library.language, search.text)
    readonly property var now: pages.find(p => p.id === page) ?? pages[0]
    function open() { if (!visible) { search.text = ""; page = "README" } show(); raise(); requestActivate() }
    function go(id) { search.text = ""; page = id }
    onNowChanged: body.contentY = 0
    title: qsTr("Bamboo Pictures Help")
    color: Theme.back
    width: 820; height: 600; minimumWidth: 560; minimumHeight: 360
    Shortcut { sequences: ["Escape", "Ctrl+W"]; onActivated: root.close(); onActivatedAmbiguously: root.close() }

    Rectangle {
        id: side
        width: 232; height: parent.height; color: Theme.panel
        TextField {
            id: search
            objectName: "helpSearch"
            x: 10; y: 12; width: parent.width - 20; height: 30; leftPadding: 32; rightPadding: 32; topPadding: 0; bottomPadding: 0; verticalAlignment: Text.AlignVCenter
            placeholderText: qsTr("Search Help"); placeholderTextColor: Theme.dim; color: Theme.ink; font.pixelSize: 13
            background: Rectangle { radius: 8; color: Theme.field; border { width: search.activeFocus ? 2 : 0; color: Theme.accent } }
            Glyph { x: 10; anchors.verticalCenter: parent.verticalCenter; size: 14; name: "search"; color: Theme.dim }
            IconButton { visible: search.text !== ""; anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter } implicitWidth: 24; implicitHeight: 24; corner: 6; glyph: "close"; glyphSize: 11; tip: qsTr("Clear search"); onClicked: search.text = "" }
        }
        Column {
            x: 10; y: 52; width: parent.width - 20; spacing: 1
            Repeater {
                model: root.pages
                AbstractButton {
                    id: line
                    required property var modelData
                    readonly property bool on: root.now?.id === modelData.id
                    width: parent.width; height: 28; focusPolicy: Qt.TabFocus
                    text: modelData.id === "README" ? qsTr("Contents") : modelData.title
                    onClicked: root.page = modelData.id
                    background: Rectangle { radius: 7; color: line.on ? Theme.accent : line.hovered ? Theme.hover : "transparent"; border { width: line.visualFocus ? 2 : 0; color: Theme.accent } }
                    contentItem: Text { leftPadding: 10; rightPadding: 8; text: line.text; color: line.on ? Theme.accentInk : Theme.ink; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight }
                }
            }
            Text { visible: root.pages.length === 0; x: 10; text: qsTr("Nothing found"); color: Theme.dim; font.pixelSize: 13 }
        }
    }
    Flickable {
        id: body
        anchors { left: side.right; right: parent.right; top: parent.top; bottom: parent.bottom }
        contentHeight: text.height + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 14; padding: 3 }
        Column {
            id: text
            x: 28; y: 28; width: Math.min(640, body.width - 56); spacing: 10
            Text { width: parent.width; wrapMode: Text.Wrap; bottomPadding: 4; text: root.now?.title ?? ""; color: Theme.ink; font { pixelSize: 24; weight: Font.Bold } }
            Repeater {
                model: root.now?.blocks ?? []
                Item {
                    id: block
                    required property var modelData
                    readonly property bool list: modelData.kind === "b"
                    readonly property bool head: modelData.kind === "h"
                    width: text.width; height: words.height + (head ? 10 : 0)
                    Text { visible: block.list; x: 4; text: "•"; color: Theme.dim; font.pixelSize: 14 }
                    Text {
                        id: words
                        x: block.list ? 20 : 0; y: block.head ? 10 : 0; width: parent.width - x; wrapMode: Text.Wrap; textFormat: Text.RichText
                        text: block.modelData.text; color: Theme.ink; linkColor: Theme.accent; lineHeight: 1.15
                        font { pixelSize: block.head ? 17 : 14; weight: block.head ? Font.DemiBold : Font.Normal }
                        onLinkActivated: link => root.go(link.replace(".md", ""))
                        HoverHandler { enabled: words.hoveredLink !== ""; cursorShape: Qt.PointingHandCursor }
                    }
                }
            }
        }
    }
}
