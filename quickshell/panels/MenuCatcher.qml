// MenuCatcher.qml — full-screen click catcher behind ALL open popovers & dock menu.
// Fixes v4 gap where ControlCenter / TrayPopup / Audio / Network / Power could not
// be dismissed by clicking outside.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: catcher

    visible: DockState.menuName !== "" || ShellState.anyPopoverOpen
             || TrayMenuState.menuVisible
    WlrLayershell.namespace: "clarity-menu-catcher"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"

    MouseArea {
        anchors.fill: parent
        onClicked: {
            TrayMenuState.closeMenu();
            DockState.closeMenu();
            DockState.clearPreview();
            ShellState.closeAll();
        }
    }
}
