import QtQuick
import QtQuick.Controls.Basic

// Narrows what is shown. Works as it is typed.
Popup {
    id: root
    required property Library library
    readonly property var now: library.filter
    property int editing: 0 // the smart album whose rule is in the search field
    signal save()
    function set(name, value) { const f = Object.assign({}, library.filter); f[name] = value; library.filter = f }
    popupType: Popup.Item
    width: 360; padding: 14
    background: Rectangle { radius: 10; color: Theme.popup; border { width: 1; color: Theme.line } }
    onAboutToShow: { kinds.model = [""].concat(library.present("kind")); cameras.model = [""].concat(library.present("camera")) }
    onOpened: first.box.forceActiveFocus()

    component Name: Item {
        property alias text: name.text
        property string unit
        width: 138; height: 28 // the fields reach the right edge
        Text { id: name; width: Math.min(implicitWidth, parent.width - (unitText.visible ? unitText.width + 4 : 0)); anchors.verticalCenter: parent.verticalCenter; color: Theme.dim; font.pixelSize: 13; elide: Text.ElideRight }
        Text { id: unitText; objectName: "unit"; visible: parent.unit !== ""; anchors { left: name.right; leftMargin: 4; baseline: name.baseline } color: Theme.dim; font.pixelSize: 11; text: "(" + parent.unit + ")" }
    }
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
        Name { text: range.label; unit: range.unit }
        Box { id: lowBox; field: range.low; placeholderText: range.hint || qsTr("from") }
        Text { width: 8; horizontalAlignment: Text.AlignHCenter; anchors.verticalCenter: parent.verticalCenter; text: "–"; color: Theme.dim; font.pixelSize: 13 }
        Box { field: range.high; placeholderText: range.hint || qsTr("to") }
    }
    component Pick: Row {
        id: pick
        property string label
        property string field
        property alias model: choice.model
        property var show: v => v
        height: 28; spacing: 6
        Name { text: pick.label }
        Picker {
            id: choice
            objectName: "filter-" + pick.field
            width: 188 // as wide as two fields and the dash
            Accessible.name: pick.label
            value: root.now[pick.field] ?? ""
            show: v => v ? pick.show(v) : qsTr("Any")
            onPicked: v => root.set(pick.field, v)
        }
    }

    contentItem: Column {
        spacing: 9
        Range { id: first; label: qsTr("Taken"); low: "from"; high: "to" }
        Text { x: 144; width: 188; wrapMode: Text.Wrap; color: root.library.wrongFilters.some(w => w === "from" || w === "to") ? "#e5484d" : Theme.dim; font.pixelSize: 11; text: qsTr("2024, 2024-07 or 2024-07-15") }
        Range { label: qsTr("File size"); low: "minSize"; high: "maxSize"; unit: qsTr("MB") }
        Range { label: qsTr("Resolution"); low: "minMp"; high: "maxMp"; unit: qsTr("MP") }
        Pick { id: kinds; label: qsTr("Kind"); field: "kind"; show: v => v.toUpperCase() }
        Pick { id: cameras; label: qsTr("Camera"); field: "camera" }
        Pick { label: qsTr("Orientation"); field: "shape"; model: ["", "landscape", "portrait", "square"]; show: v => ({ landscape: qsTr("Landscape"), portrait: qsTr("Portrait"), square: qsTr("Square") })[v] }
        Toggle { objectName: "filter-starred"; width: 332; inset: 0; ink: Theme.dim; text: qsTr("Starred only"); on: root.now.starred ?? false; onTurned: v => root.set("starred", v) }
        Item {
            width: 332; height: 34
            Text { anchors.verticalCenter: parent.verticalCenter; color: Theme.dim; font.pixelSize: 13; text: qsTr("%n pictures", "", root.library.count) }
            TextButton { anchors.right: parent.right; text: qsTr("Clear Filters"); enabled: Object.keys(root.now).length > 0; onClicked: root.library.filter = {} }
        }
        TextButton { objectName: "saveRule"; width: 332; enabled: root.library.canSaveRule; text: root.editing ? qsTr("Save in “%1”").arg(root.library.place("album:" + root.editing).name ?? "") : qsTr("Save as Smart Album…"); onClicked: root.save() }
        Text {
            readonly property string within: root.library.scope
            readonly property string name: within === "starred" ? qsTr("Starred") : root.library.scopeAlbum ? root.library.place(within).name ?? "" : within.startsWith("folder:") ? within.split("/").pop() : ""
            width: 332; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 11; textFormat: Text.PlainText
            text: name ? qsTr("The album fills itself with what fits these filters and the searched words, only from “%1”.").arg(name) : qsTr("The album fills itself with what fits these filters and the searched words.")
        }
    }
}
