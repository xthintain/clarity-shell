// Notifications.qml — top-right toast stack (replaces swaync).
// One layer surface, keyboard-focus-free, above every other clarity panel.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: toastWindow

    screen: ShellState.focusedScreen
    // Hidden while the history panel is open, otherwise the toast stack
    // (same top-right corner) would cover it.
    visible: NotificationStore.visibleToasts.length > 0
             && !ShellState.notificationCenterOpen
    WlrLayershell.namespace: "clarity-notifications"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { top: true; right: true }
    margins { top: 16; right: 16 }
    implicitWidth: 360
    implicitHeight: stack.implicitHeight
    color: "transparent"

    ColumnLayout {
        id: stack
        anchors { top: parent.top; left: parent.left; right: parent.right }
        spacing: Theme.spaceSm

        Repeater {
            model: NotificationStore.visibleToasts

            ToastCard {
                Layout.fillWidth: true
                entry: modelData

                // Fade in when the card is created.
                opacity: 0
                NumberAnimation on opacity {
                    from: 0
                    to: 1
                    duration: Motion.animMed
                    easing.type: Motion.easeType
                }

                onCloseRequested: NotificationStore.remove(
                    entry ? (entry.id !== undefined ? entry.id : (entry.ntf ? entry.ntf.id : -1)) : -1)
            }
        }

        // Overflow chip: everything past the 4 visible cards is folded here,
        // with a count. Clicking it opens the history panel (where the folded
        // notifications are all reachable).
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            visible: NotificationStore.overflowCount > 0
            radius: Theme.radiusButton
            color: moreHover.hovered ? Theme.overlay24 : Theme.overlay14

            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

            HoverHandler { id: moreHover }

            Text {
                anchors.centerIn: parent
                text: "+" + NotificationStore.overflowCount + " more"
                color: Theme.textSecondary
                font.pixelSize: Theme.fontSm
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    ShellState.openOnly("notifications");
                    NotificationStore.markRead();
                }
            }
        }
    }
}
