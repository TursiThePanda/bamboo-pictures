import QtQuick
import QtQuick.Controls.Basic

// Holds MenuRow items.
Menu {
    popupType: Popup.Item
    topPadding: 6; bottomPadding: 6
    background: Rectangle { implicitWidth: 220; radius: 10; color: Theme.popup; border { width: 1; color: Theme.line } }
}
