import QtQuick

// The wheel of a mouse over a long list. A notch goes a third of the view, and further the faster the wheel turns. A finger that
// goes back for the next stroke does not lose the speed: the first notch after a pause is a plain one, the next quick one goes on
// as fast as before. The longer the list, the faster it can get.
WheelHandler {
    id: root
    required property Flickable view
    property bool across: false
    property real boost: 1
    property real kept: 1       // the boost before a pause
    property real slow: 0       // notches turned slowly since the last quick one
    property int way: 0
    property real last: 0
    readonly property real page: across ? view.width : view.height
    readonly property real end: Math.max(0, (across ? view.contentWidth : view.contentHeight) - page)
    readonly property real start: across ? view.originX : view.originY
    readonly property real most: Math.max(6, Math.min(40, end / Math.max(1, page) / 30))
    property NumberAnimation move: NumberAnimation { target: root.view; property: root.across ? "contentX" : "contentY"; duration: Theme.motion ? 170 : 0; easing.type: Easing.OutCubic }
    function stop() { move.stop() }
    property bool fingers: false // the view is moved by a touchpad right now, without the animation
    // A long list follows the fingers by itself. A strip would not: they go up and down over it, and it lies across.
    acceptedDevices: across ? PointerDevice.Mouse | PointerDevice.TouchPad : PointerDevice.Mouse
    acceptedModifiers: Qt.NoModifier
    onWheel: event => {
        if (across && event.device?.type === PointerDevice.TouchPad) {
            move.stop(); fingers = true
            view.contentX = Math.max(start, Math.min(start + end, view.contentX + (event.pixelDelta.y || event.angleDelta.y * 0.8) * -1))
            fingers = false
            return
        }
        const turns = event.angleDelta.y / 120, size = Math.abs(turns)
        if (!size) return
        const now = Date.now(), pause = now - last, same = Math.sign(turns) === way && pause < 700
        // Notches in a second, as wheels with fine steps send many small ones for each.
        const quick = same && size / Math.max(4, pause) * 1000 > 11
        if (!same) { boost = 1; kept = 1; slow = 0 }
        else if (quick) { boost = Math.min(most, Math.max(boost, kept) + 0.5 * size); kept = boost; slow = 0 }
        else { boost = 1; slow += size; if (slow > 1.5) kept = 1 }
        last = now; way = Math.sign(turns)
        const at = across ? view.contentX : view.contentY, from = move.running && (move.to - at) * turns < 0 ? move.to : at
        move.stop()
        move.to = Math.max(start, Math.min(start + end, from - turns * page / 3 * boost))
        move.start()
    }
}
