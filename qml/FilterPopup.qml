import QtQuick
import QtQuick.Controls.Basic

// Narrows what is shown. Works as it is typed.
Popup {
    id: root
    required property Library library
    readonly property var now: library.filter
    function set(name, value) { const f = Object.assign({}, library.filter); f[name] = value; library.filter = f }
    popupType: Popup.Item
    width: 340; padding: 14
    background: Rectangle { radius: 10; color: Theme.popup; border { width: 1; color: Theme.line } }
    onAboutToShow: { kinds.model = [""].concat(library.present("kind")); cameras.model = [""].concat(library.present("camera")) }
    onOpened: first.box.forceActiveFocus()

    component Name: Text { width: 84; anchors.verticalCenter: parent?.verticalCenter; color: Theme.dim; font.pixelSize: 13; elide: Text.ElideRight }
    component Box: TextField {
        id: box
        required property string field
        objectName: "filter-" + field
        property bool wrong: root.library.wrongFilters.includes(field)
        width: 84; height: 28; color: Theme.ink; font.pixelSize: 13; placeholderTextColor: Theme.dim
        topPadding: 0; bottomPadding: 0; leftPadding: 8; rightPadding: 8; verticalAlignment: Text.AlignVCenter
        background: Rectangle { radius: 6; color: Theme.field; border { width: box.activeFocus || box.wrong ? 2 : 0; color: box.wrong ? "#e5484d" : Theme.accent } }
        text: root.now[field] ?? ""
        onTextEdited: root.set(field, text)
        Accessible.name: field
    }
    component Range: Row {
        id: range
        property string label
        property string unit
        property string low
        property string high
        property string hint
        property alias box: lowBox
        height: 28; spacing: 6
        Name { text: range.label }
        Box { id: lowBox; field: range.low; placeholderText: range.hint || qsTr("from") }
        Text { width: 8; horizontalAlignment: Text.AlignHCenter; anchors.verticalCenter: parent.verticalCenter; text: "–"; color: Theme.dim; font.pixelSize: 13 }
        Box { field: range.high; placeholderText: range.hint || qsTr("to") }
        Text { visible: text !== ""; anchors.verticalCenter: parent.verticalCenter; text: range.unit; color: Theme.dim; font.pixelSize: 12 }
    }
    component Pick: Row {
        id: pick
        property string label
        property string field
        property alias model: choice.model
        property var show: v => v
        height: 28; spacing: 6
        Name { text: pick.label }
        ComboBox {
            id: choice
            objectName: "filter-" + pick.field
            width: 188; height: 28 // as wide as two fields and the dash
            Accessible.name: pick.label
            currentIndex: Math.max(0, (model ?? []).indexOf(root.now[pick.field] ?? ""))
            displayText: root.now[pick.field] ? pick.show(root.now[pick.field]) : qsTr("Any")
            onActivated: i => root.set(pick.field, model[i])
            background: Rectangle { radius: 6; color: Theme.field; border { width: choice.visualFocus ? 2 : 0; color: Theme.accent } }
            contentItem: Text { leftPadding: 8; rightPadding: 24; text: choice.displayText; color: Theme.ink; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight; textFormat: Text.PlainText }
            indicator: Glyph { x: choice.width - 20; anchors.verticalCenter: parent.verticalCenter; size: 12; name: "chevron"; color: Theme.dim }
            delegate: ItemDelegate { id: row; required property string modelData; required property int index; width: ListView.view.width; height: 28; highlighted: choice.highlightedIndex === index; contentItem: Text { text: row.modelData ? pick.show(row.modelData) : qsTr("Any"); textFormat: Text.PlainText; color: row.highlighted ? Theme.accentInk : Theme.ink; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight } background: Rectangle { radius: 6; color: row.highlighted ? Theme.accent : "transparent" } }
            popup: Popup { popupType: Popup.Item; y: choice.height + 4; width: choice.width; padding: 5; implicitHeight: Math.min(260, contentItem.implicitHeight + 10); background: Rectangle { radius: 10; color: Theme.popup; border { width: 1; color: Theme.line } } contentItem: ListView { clip: true; implicitHeight: contentHeight; model: choice.delegateModel; currentIndex: choice.highlightedIndex } }
        }
    }

    contentItem: Column {
        spacing: 9
        Range { id: first; label: qsTr("Taken"); low: "from"; high: "to" }
        Text { x: 90; width: 222; wrapMode: Text.Wrap; color: root.library.wrongFilters.some(w => w === "from" || w === "to") ? "#e5484d" : Theme.dim; font.pixelSize: 11; text: qsTr("2024, 2024-07 or 2024-07-15") }
        Range { label: qsTr("File size"); low: "minSize"; high: "maxSize"; unit: qsTr("MB") }
        Range { label: qsTr("Resolution"); low: "minMp"; high: "maxMp"; unit: qsTr("MP") }
        Pick { id: kinds; label: qsTr("Kind"); field: "kind"; show: v => v.toUpperCase() }
        Pick { id: cameras; label: qsTr("Camera"); field: "camera" }
        Pick { label: qsTr("Shape"); field: "shape"; model: ["", "landscape", "portrait", "square"]; show: v => ({ landscape: qsTr("Landscape"), portrait: qsTr("Portrait"), square: qsTr("Square") })[v] }
        Toggle { objectName: "filter-starred"; width: 312; inset: 0; ink: Theme.dim; text: qsTr("Starred only"); on: root.now.starred ?? false; onTurned: v => root.set("starred", v) }
        Item {
            width: 312; height: 34
            Text { anchors.verticalCenter: parent.verticalCenter; color: Theme.dim; font.pixelSize: 13; text: root.library.count === 1 ? qsTr("1 picture") : qsTr("%1 pictures").arg(root.library.count) }
            TextButton { anchors.right: parent.right; text: qsTr("Clear Filters"); enabled: Object.keys(root.now).length > 0; onClicked: root.library.filter = {} }
        }
    }
}
