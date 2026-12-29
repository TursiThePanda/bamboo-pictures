import QtQuick
import QtQuick.Controls.Basic

// How the pictures are put in order. A choice leaves it open, so more can be changed at once.
ActionMenu {
    id: root
    required property Library library
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
    component Choice: MenuRow {
        property bool ticked: false
        signal picked()
        inset: 32
        Accessible.checkable: true
        Accessible.checked: ticked
        Glyph { x: 13; anchors.verticalCenter: parent.verticalCenter; size: 13; name: "check"; visible: parent.ticked; color: parent.highlighted ? Theme.accentInk : Theme.ink }
        // Not triggered(): that closes the menu.
        MouseArea { anchors.fill: parent; enabled: parent.enabled; onClicked: parent.picked() }
        Keys.onReturnPressed: picked()
        Keys.onSpacePressed: picked()
    }
    component Line: MenuSeparator { topPadding: 5; bottomPadding: 5; leftPadding: 14; rightPadding: 14; contentItem: Rectangle { implicitHeight: 1; color: Theme.line } }

    Choice { text: qsTr("Own order of this album"); visible: root.library.scopeAlbum > 0; ticked: root.library.ownOrder; onPicked: root.library.ownOrder = true }
    Choice { text: qsTr("Date taken"); ticked: !root.library.ownOrder && root.library.sort === "taken"; onPicked: root.library.sort = "taken" }
    Choice { text: qsTr("Date created"); ticked: !root.library.ownOrder && root.library.sort === "created"; onPicked: root.library.sort = "created" }
    Choice { text: qsTr("Date modified"); ticked: !root.library.ownOrder && root.library.sort === "modified"; onPicked: root.library.sort = "modified" }
    Choice { text: qsTr("Added to library"); ticked: !root.library.ownOrder && root.library.sort === "added"; onPicked: root.library.sort = "added" }
    Choice { text: qsTr("Name"); ticked: !root.library.ownOrder && root.library.sort === "name"; onPicked: root.library.sort = "name" }
    Choice { text: qsTr("Size"); ticked: !root.library.ownOrder && root.library.sort === "size"; onPicked: root.library.sort = "size" }
    Choice { text: qsTr("Kind"); ticked: !root.library.ownOrder && root.library.sort === "kind"; onPicked: root.library.sort = "kind" }
    Choice { text: qsTr("Dimensions"); ticked: !root.library.ownOrder && root.library.sort === "dimensions"; onPicked: root.library.sort = "dimensions" }
    Line {}
    Choice { text: qsTr("Ascending"); enabled: !root.library.ownOrder; ticked: root.library.ascending; onPicked: root.library.ascending = true }
    Choice { text: qsTr("Descending"); enabled: !root.library.ownOrder; ticked: !root.library.ascending; onPicked: root.library.ascending = false }
    Line {}
    ActionMenu {
        id: groups
        objectName: "groups"
        title: qsTr("Group by")
        enabled: !root.library.ownOrder
        closePolicy: root.closePolicy
        Choice { text: qsTr("None"); ticked: root.library.group === "none"; onPicked: root.library.group = "none" }
        Choice { text: qsTr("Hour"); ticked: root.library.group === "hour"; onPicked: root.library.group = "hour" }
        Choice { text: qsTr("Day"); ticked: root.library.group === "day"; onPicked: root.library.group = "day" }
        Choice { text: qsTr("Week"); ticked: root.library.group === "week"; onPicked: root.library.group = "week" }
        Choice { text: qsTr("Month"); ticked: root.library.group === "month"; onPicked: root.library.group = "month" }
        Choice { text: qsTr("Year"); ticked: root.library.group === "year"; onPicked: root.library.group = "year" }
        Choice { text: qsTr("Folder"); ticked: root.library.group === "folder"; onPicked: root.library.group = "folder" }
    }
    Line {}
    Choice { text: qsTr("Include subfolders"); ticked: root.library.subfolders; onPicked: root.library.subfolders = !root.library.subfolders }
    // The row that opens a menu inside this one.
    delegate: MenuRow { inset: 32; more: true }
}
