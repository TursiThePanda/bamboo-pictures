import QtQuick
import QtQuick.Controls.Basic

// A window of its own with icons on top, the same tabs as on the Mac. Changes show at once in the main window.
Window {
    id: root
    required property Library library
    required property Updater updater
    property int tab: 0
    signal askFolder()
    readonly property var names: [qsTr("View"), qsTr("Folders"), qsTr("Updates")]
    // The same for all tabs, so the window does not jump. The list of folders scrolls after six rows and always fits.
    readonly property int tall: head.height + view.height + 44
    readonly property real spare: view.height - folders.height
    readonly property int wide: 280 // all choices, so that they stand in one column

    function open() { show(); raise(); requestActivate() }
    title: names[tab]
    flags: Qt.Dialog
    color: Theme.panel
    width: 540; height: tall
    minimumWidth: width; maximumWidth: width; minimumHeight: tall; maximumHeight: tall

    Shortcut { sequences: ["Escape", "Ctrl+W"]; onActivated: root.close(); onActivatedAmbiguously: root.close() }

    component Card: Rectangle {
        default property alias rows: column.data
        width: parent.width; height: column.height; radius: 10; color: Theme.veil(Theme.ink, 0.05)
        Column { id: column; width: parent.width }
    }
    component Line: Rectangle { x: 14; width: parent.width - 28; height: 1; color: Theme.veil(Theme.ink, 0.1) }
    component Label: Text { color: Theme.ink; font.pixelSize: 13; textFormat: Text.PlainText }
    component Level: Item {
        id: level
        property string text
        property string shown
        property alias from: slider.from
        property alias to: slider.to
        property alias stepSize: slider.stepSize
        property real value
        signal moved(real v)
        width: parent.width; height: 44
        Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: level.text }
        Slider {
            id: slider
            anchors { right: number.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            width: 190; height: 22
            value: level.value
            onMoved: level.moved(value)
            Accessible.name: level.text
            background: Rectangle { y: 9; width: slider.width; height: 4; radius: 2; color: Theme.chosen; Rectangle { width: slider.visualPosition * parent.width; height: 4; radius: 2; color: Theme.accent } }
            handle: Rectangle { x: slider.visualPosition * (slider.width - width); y: 2; width: 18; height: 18; radius: 9; color: "white"; border { width: slider.visualFocus ? 3 : 1; color: slider.visualFocus ? Theme.accent : Theme.line } }
        }
        Label { id: number; anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter } width: 56; horizontalAlignment: Text.AlignRight; text: level.shown; color: Theme.dim }
    }
    component Choice: Rectangle {
        id: choice
        property var choices
        property string value
        signal chosen(string v)
        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
        width: root.wide; height: 32; radius: 8; color: Theme.field
        Row {
            anchors { fill: parent; margins: 2 } spacing: 2
            Repeater {
                model: choice.choices
                TextButton { required property var modelData; width: (parent.width - 2 * (choice.choices.length - 1)) / choice.choices.length; implicitHeight: 28; text: modelData[1]; fill: choice.value === modelData[0] ? Theme.chosen : "transparent"; onClicked: choice.chosen(modelData[0]) }
            }
        }
    }
    component Note: Text { x: 14; width: parent.width - 28; wrapMode: Text.Wrap; color: Theme.dim; font.pixelSize: 12; textFormat: Text.PlainText }

    Item {
        id: head
        width: parent.width; height: 74
        Row {
            anchors.centerIn: parent; spacing: 6
            Repeater {
                model: ["eye", "folder", "scan"]
                AbstractButton {
                    id: tabButton
                    required property int index
                    required property string modelData
                    objectName: "tab" + index
                    readonly property bool on: root.tab === index
                    width: 76; height: 58; focusPolicy: Qt.TabFocus
                    text: root.names[index]
                    Accessible.role: Accessible.PageTab
                    Accessible.name: text
                    onClicked: root.tab = index
                    background: Rectangle { radius: 8; color: tabButton.on ? Theme.veil(Theme.ink, 0.13) : tabButton.hovered ? Theme.hover : "transparent"; border { width: tabButton.visualFocus ? 2 : 0; color: Theme.accent } }
                    contentItem: Item {
                        Glyph { anchors.horizontalCenter: parent.horizontalCenter; y: 3; size: 24; name: tabButton.modelData; color: tabButton.on ? Theme.ink : Theme.dim }
                        Label { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom } font.pixelSize: 12; text: tabButton.text; color: tabButton.on ? Theme.ink : Theme.dim }
                    }
                }
            }
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
    }

    Column {
        id: view
        visible: root.tab === 0
        x: 20; y: head.height + 20; width: parent.width - 40; spacing: 12
        Card {
            Item {
                width: parent.width; height: 48
                Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Appearance") }
                Choice { choices: [["system", qsTr("System")], ["light", qsTr("Light")], ["dark", qsTr("Dark")]]; value: root.library.theme; onChosen: v => root.library.theme = v }
            }
            Line {}
            Item {
                width: parent.width; height: 48
                Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Language") }
                Picker {
                    objectName: "language"
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    width: root.wide; height: 32; Accessible.name: qsTr("Language")
                    model: ["system"].concat(root.library.languages)
                    value: root.library.language
                    show: v => v === "system" ? qsTr("System") : root.library.languageName(v)
                    onPicked: v => root.library.language = v
                }
            }
            Line {}
            Item {
                width: parent.width; height: 48
                Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: qsTr("After start show") }
                Picker {
                    objectName: "start"
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    width: root.wide; height: 32; Accessible.name: qsTr("After start show")
                    readonly property var inLibrary: root.library.roots.map(r => "folder:" + r)
                    readonly property var fixed: ({ all: qsTr("All Pictures"), last: qsTr("Last place"), albums: qsTr("Albums"), starred: qsTr("Starred") })
                    value: root.library.start
                    model: ["all", "last", "albums", "starred"].concat(root.library.albumTree.map(a => a.key), inLibrary, value.startsWith("folder:") && !inLibrary.includes(value) ? [value] : [])
                    show: v => { if (fixed[v]) return fixed[v]; if (v.startsWith("folder:")) return v.split("/").pop() || v.slice(7); const a = root.library.albumTree.find(a => a.key === v); return a ? "    ".repeat(a.depth) + a.name : qsTr("An album that is gone") }
                    onPicked: v => root.library.start = v
                }
            }
        }
        Card {
            Level { text: qsTr("Gaps between pictures"); from: 0; to: 24; stepSize: 1; value: root.library.gap; shown: root.library.gap === 0 ? qsTr("None") : qsTr("%1 px").arg(root.library.gap); onMoved: v => root.library.gap = v }
            Line {}
            Level { text: qsTr("Size of tiles"); from: 0.4; to: 2.4; value: root.library.tileSize; shown: qsTr("%1 %").arg(Math.round(root.library.tileSize * 100)); onMoved: v => root.library.tileSize = v }
            Line {}
            Level { text: qsTr("Size of list rows"); from: 0.7; to: 5; value: root.library.rowSize; shown: qsTr("%1 %").arg(Math.round(root.library.rowSize * 100)); onMoved: v => root.library.rowSize = v }
            Line {}
            Item {
                width: parent.width; height: 52
                TextButton { x: 14; anchors.verticalCenter: parent.verticalCenter; implicitHeight: 32; text: qsTr("Default Sizes"); enabled: root.library.gap !== 6 || root.library.tileSize !== 1 || root.library.rowSize !== 1; onClicked: { root.library.gap = 6; root.library.tileSize = 1; root.library.rowSize = 1 } }
            }
        }
        Note { text: qsTr("The margin and the round corners follow the gap. Without a gap the pictures go from edge to edge. The size of tiles and rows also changes with a pinch on the touchpad or with Ctrl and the mouse wheel.") }
        Card {
            Item {
                width: parent.width; height: 48
                Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Size of an open picture") }
                Choice { choices: [["fit", qsTr("Fit")], ["fill", qsTr("Fill")], ["actual", qsTr("Actual")]]; value: root.library.pictureSize; onChosen: v => root.library.pictureSize = v }
            }
            Line {}
            Item {
                width: parent.width; height: 48
                Label { x: 14; anchors.verticalCenter: parent.verticalCenter; text: qsTr("Scrolling an open picture") }
                Choice { choices: [["step", qsTr("Next, previous")], ["zoom", qsTr("Zoom")]]; value: root.library.wheel; onChosen: v => root.library.wheel = v }
            }
            Line {}
            Toggle { objectName: "slides"; width: parent.width; height: 48; text: qsTr("Animations"); on: root.library.slides; onTurned: v => root.library.slides = v }
        }
        Note { text: qsTr("Fit shows the whole picture and never enlarges it, so a small one stays sharp. Fill enlarges small ones to the window. At actual size a large picture reaches over the edges and is moved by dragging. A pinch on the touchpad, or Ctrl and the mouse wheel, always zooms.") }
    }

    Column {
        id: folders
        visible: root.tab === 1
        x: 20; y: head.height + 20; width: parent.width - 40; spacing: 12
        Card {
            Label { visible: list.count === 0; x: 14; height: 44; verticalAlignment: Text.AlignVCenter; text: qsTr("No folders yet"); color: Theme.dim }
            ListView {
                id: list
                width: parent.width; height: Math.min(6, count) * 45; clip: true; boundsBehavior: Flickable.StopAtBounds
                model: root.library.roots
                ScrollBar.vertical: ScrollBar { policy: list.count > 6 ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
                delegate: Item {
                    id: folder
                    required property string modelData
                    width: list.width; height: 45
                    Glyph { x: 14; anchors.verticalCenter: parent.verticalCenter; name: "folder"; color: Theme.ink }
                    Label { anchors { left: parent.left; leftMargin: 40; right: gone.left; rightMargin: 12; verticalCenter: parent.verticalCenter } elide: Text.ElideMiddle; text: folder.modelData }
                    TextButton { id: gone; anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter } implicitHeight: 30; text: qsTr("Remove"); Accessible.name: qsTr("Remove %1").arg(folder.modelData); onClicked: root.library.removeFolder(folder.modelData) }
                    Line { anchors.bottom: parent.bottom }
                }
            }
            Item {
                width: parent.width; height: 52
                Row {
                    x: 14; anchors.verticalCenter: parent.verticalCenter; spacing: 8
                    TextButton { implicitHeight: 32; text: qsTr("Add Folder…"); onClicked: root.askFolder() }
                    TextButton { implicitHeight: 32; text: qsTr("Look for New Pictures"); visible: !root.library.autoLook; enabled: list.count > 0 && !root.library.scanning; onClicked: root.library.rescan() }
                }
            }
        }
        Card { Toggle { objectName: "autoLook"; width: parent.width; height: 44; text: qsTr("Look for new pictures automatically"); on: root.library.autoLook; onTurned: v => root.library.autoLook = v } }
        Note { text: qsTr("The folders are watched and also read every five minutes, because network folders do not report what other computers change.") }
        Note { text: qsTr("Pictures stay where they are. A removed folder only leaves the library; its stars and albums come back when you add it again.") }
    }

    Column {
        visible: root.tab === 2
        x: 20; y: head.height + 20; width: parent.width - 40; spacing: 12
        Card {
            Item {
                width: parent.width; height: 52
                Column {
                    anchors { left: parent.left; leftMargin: 14; right: now.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    Label { text: qsTr("Version %1").arg(root.updater.version) }
                    Text {
                        objectName: "updateState"
                        visible: text !== ""; width: parent.width; elide: Text.ElideRight; color: Theme.dim; font.pixelSize: 12; textFormat: Text.PlainText
                        text: root.updater.state === "asking" ? qsTr("Looking for a newer version…") : root.updater.newer !== "" ? qsTr("Version %1 is available").arg(root.updater.newer)
                            : root.updater.state === "newest" ? qsTr("This is the newest version") : root.updater.state === "failed" ? qsTr("GitHub does not answer. Try again later.") : ""
                    }
                }
                TextButton {
                    id: now
                    readonly property bool got: root.updater.newer !== ""
                    objectName: "updateNow"
                    anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    implicitHeight: 32; main: got; enabled: root.updater.state !== "asking"
                    text: got ? qsTr("Download") : qsTr("Check Now"); onClicked: got ? root.updater.get() : root.updater.check()
                }
            }
            Line {}
            Toggle { objectName: "autoUpdate"; width: parent.width; height: 44; text: qsTr("Look for new versions automatically"); on: root.updater.automatic; onTurned: v => root.updater.automatic = v }
        }
        Note { text: qsTr("The app then asks GitHub once a day which version is the newest. It sends nothing about you or your pictures.") }
    }
}
