// MenuCatcher.qml — full-screen click catcher behind ALL open popovers & dock menu.
// Instantiated per-screen via `Variants { model: Quickshell.screens; MenuCatcher { screen: modelData } }`
// so clicks on any monitor dismiss open popovers and dock/tray menus cleanly.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: catcher

    visible: DockState.menuKey !== "" || DockState.menuName !== ""
             || ShellState.anyPopoverOpen || TrayMenuState.menuVisible
    WlrLayershell.namespace: "clarity-menu-catcher"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: {
            TrayMenuState.closeMenu();
            DockState.closeMenu();
            DockState.clearPreview();
            ShellState.closeAll();
        }
    }
}
