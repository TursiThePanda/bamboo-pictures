import QtQuick

Item {
    id: root
    objectName: "tile"
    required property Library library
    property int index: -1       // of the picture, -1 = this tile is not needed now
    property bool line: false    // a row of the list
    property bool strip: false   // a small picture of the film strip
    property bool current: false
    property bool cursor: false  // chosen by the keyboard
    property bool ghost: false   // its picture is open and drawn by the viewer
    signal opened()
    signal picked(bool range)
    signal menu()
    signal dragged(Item art)
    readonly property rect place: library.rect(index, library.revision)
    readonly property var pic: library.info(index, library.revision)
    readonly property bool marked: library.isSelected(index, library.marks + library.revision)
    readonly property bool hot: hover.hovered || cursor
    readonly property string copy: pic.copy ?? "" // of the same files: stays, goes or nothing
    visible: index >= 0
    x: place.x; y: place.y; width: place.width; height: place.height
    Accessible.role: Accessible.Button
    Accessible.name: pic.name ?? ""

    Rectangle { visible: root.line; anchors.fill: parent; radius: 6; color: root.marked ? Theme.veil(Theme.accent, 0.35) : root.hot ? Theme.hover : "transparent" }
    Rectangle { anchors.fill: art; radius: art.radius; color: Theme.empty; visible: !art.ready && !root.ghost }
    Picture {
        id: art
        x: root.line ? 4 : 0; y: root.line ? 2 : 0
        width: root.line ? Math.round(height * 10 / 7) : parent.width; height: root.line ? parent.height - 4 : parent.height
        aspect: root.pic.aspect ?? 1
        radius: root.line || root.strip ? 4 : root.library.radius
        source: root.index < 0 ? "" : root.library.thumb(root.index, Math.max(width, height * aspect, height, width / aspect) * Screen.devicePixelRatio, root.library.revision)
        opacity: root.ghost ? 0 : root.strip && !root.current ? 0.72 : root.copy === "goes" ? 0.6 : 1
    }
    Text { objectName: "unreadable"; visible: !root.line && !root.strip && (art.failed || root.pic.readable === false); anchors.centerIn: parent; width: parent.width - 16; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; text: qsTr("Cannot be read"); color: Theme.dim; font.pixelSize: 12 }

    Row {
        visible: root.line && root.copy === ""
        anchors { left: parent.left; leftMargin: art.width + 18; right: parent.right; rightMargin: 40; verticalCenter: parent.verticalCenter }
        component Cell: Text { color: Theme.dim; font.pixelSize: 13; elide: Text.ElideMiddle; rightPadding: 14; textFormat: Text.PlainText }
        Cell { width: parent.width * 0.36; text: root.pic.name ?? ""; color: Theme.ink; font.weight: Font.DemiBold }
        Cell { width: parent.width * 0.36; text: root.pic.folder ?? "" }
        Cell { width: parent.width * 0.28; text: root.pic.moment ?? ""; elide: Text.ElideRight }
    }
    Column { // of a copy: all that tells it from the others, nothing left out
        visible: root.line && root.copy !== ""
        anchors { left: parent.left; leftMargin: art.width + 18; right: parent.right; rightMargin: 44; verticalCenter: parent.verticalCenter }
        spacing: 3
        component Fact: Text { width: parent.width; color: Theme.dim; font.pixelSize: 12; elide: Text.ElideRight; textFormat: Text.PlainText }
        Fact { text: root.pic.name ?? ""; color: Theme.ink; font { pixelSize: 13; weight: Font.DemiBold } }
        Fact { objectName: "wholePath"; text: root.pic.wholePath ?? ""; color: Theme.ink; wrapMode: Text.WrapAnywhere; maximumLineCount: 3 }
        Fact { objectName: "facts"; text: root.pic.facts ?? ""; wrapMode: Text.Wrap; maximumLineCount: 2 }
    }
    Rectangle {
        visible: root.hot && !root.line && !root.strip && !root.ghost && root.width > 70
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 52; color: "#c20c1010"
        bottomLeftRadius: art.radius; bottomRightRadius: art.radius
        Text { x: 10; y: 8; width: parent.width - 20; text: root.pic.name ?? ""; color: "white"; elide: Text.ElideMiddle; font { pixelSize: 13; weight: Font.DemiBold } textFormat: Text.PlainText }
        Text { x: 10; y: 27; width: parent.width - 20; text: root.pic.folder ?? ""; color: "#d3dad7"; elide: Text.ElideMiddle; font.pixelSize: 12; textFormat: Text.PlainText }
    }
    // Which of the copies stay. It is on the picture, so that nobody has to guess which one it belongs to.
    Rectangle {
        id: keep
        objectName: "keep"
        readonly property bool on: root.copy === "stays"
        visible: root.copy !== "" && root.line && !root.ghost
        x: art.x + 7; y: art.y + 7 // on its picture
        width: keepText.implicitWidth + 35; height: 24; radius: 12; color: on ? Theme.accent : "#a60c1010"; border { width: on ? 0 : 1; color: "#80ffffff" }
        Rectangle {
            x: 7; anchors.verticalCenter: parent.verticalCenter; width: 14; height: 14; radius: 4; color: "transparent"; border { width: 1.5; color: keepText.color }
            Glyph { anchors.centerIn: parent; size: 12; name: "check"; color: keepText.color; visible: keep.on }
        }
        Text { id: keepText; x: 26; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Stays"); color: keep.on ? Theme.accentInk : "white"; font { pixelSize: 12; weight: Font.DemiBold } }
        Accessible.role: Accessible.CheckBox
        Accessible.name: qsTr("Stays") + ", " + (root.pic.wholePath ?? "")
        Accessible.checked: on
        Accessible.onPressAction: root.library.tickCopy(root.index)
        MouseArea { anchors { fill: parent; margins: -6 } cursorShape: Qt.PointingHandCursor; onClicked: root.library.tickCopy(root.index) }
    }
    Glyph { visible: root.pic.starred === true && !root.line && !root.strip && !root.ghost && root.width > 70; x: 9; y: 9; name: "starFull"; color: "#ffffff" }
    Rectangle {
        visible: (root.marked && !root.line || root.strip && root.current || root.cursor) && !root.ghost
        anchors { fill: parent; margins: root.strip ? -3 : 0 }
        radius: root.strip ? 6 : art.radius; color: "transparent"; border { width: root.strip ? 3 : root.marked ? 3 : 2; color: root.marked || root.strip ? Theme.accent : "white" }
    }
    HoverHandler { id: hover; enabled: root.enabled }
    DragHandler { target: null; acceptedDevices: PointerDevice.Mouse; enabled: root.index >= 0; onActiveChanged: if (active) root.dragged(art) }
    TapHandler { acceptedModifiers: Qt.NoModifier; onTapped: root.opened() }
    TapHandler { acceptedModifiers: Qt.ControlModifier; onTapped: root.picked(false) }
    TapHandler { acceptedModifiers: Qt.ShiftModifier; onTapped: root.picked(true) }
    TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.menu() }
    Rectangle {
        id: circle
        visible: (root.hot && root.copy === "" || root.marked) && !root.strip && !root.ghost && root.width > 50 // beside a copy one tick is enough
        x: parent.width - width - 8; y: root.line ? (parent.height - height) / 2 : 8
        width: 24; height: 24; radius: 12
        color: root.marked ? Theme.accent : "#800c1010"
        border { width: root.marked ? 0 : 1.5; color: "white" }
        Glyph { anchors.centerIn: parent; size: 14; name: "check"; color: Theme.accentInk; visible: root.marked }
        Accessible.role: Accessible.CheckBox
        Accessible.name: qsTr("Select %1").arg(root.pic.name ?? "")
        Accessible.checked: root.marked
        MouseArea { anchors { fill: parent; margins: -6 } onClicked: mouse => root.picked(!!(mouse.modifiers & Qt.ShiftModifier)) }
    }
}
