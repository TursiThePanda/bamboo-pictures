import QtQuick
import QtQuick.Controls.Basic

// One choice of a list that opens. The model holds plain values, show gives their names.
ComboBox {
    id: root
    property var value: ""
    property var show: v => v
    signal picked(var v)
    height: 28
    currentIndex: Math.max(0, (model ?? []).indexOf(value))
    displayText: show(value)
    onActivated: i => picked(model[i])
    background: Rectangle { radius: 6; color: Theme.field; border { width: root.visualFocus ? 2 : 0; color: Theme.accent } }
    contentItem: Text { leftPadding: 8; rightPadding: 24; text: root.displayText; color: Theme.ink; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight; textFormat: Text.PlainText }
    indicator: Glyph { x: root.width - 20; anchors.verticalCenter: parent.verticalCenter; size: 12; name: "chevron"; color: Theme.dim }
    delegate: ItemDelegate { id: row; required property string modelData; required property int index; width: ListView.view.width; height: 28; highlighted: root.highlightedIndex === index; contentItem: Text { text: root.show(row.modelData); textFormat: Text.PlainText; color: row.highlighted ? Theme.accentInk : Theme.ink; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight } background: Rectangle { radius: 6; color: row.highlighted ? Theme.accent : "transparent" } }
    popup: Popup { popupType: Popup.Item; y: root.height + 4; width: root.width; padding: 5; implicitHeight: Math.min(260, contentItem.implicitHeight + 10); background: Rectangle { radius: 10; color: Theme.popup; border { width: 1; color: Theme.line } } contentItem: ListView { clip: true; implicitHeight: contentHeight; model: root.delegateModel; currentIndex: root.highlightedIndex; ScrollBar.vertical: ScrollBar { width: 6 } } }
}
