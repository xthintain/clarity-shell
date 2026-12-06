// DockPeek.qml — Full source-window-sized live Aero Peek overlay.
// Appears while hovering a thumbnail inside DockPreview at the exact screen
// geometry (x, y, width, height) of the source window. Sits on WlrLayer.Top
// (above normal app windows, below WlrLayer.Overlay DockPreview) with an empty
// input mask so it never steals mouse hover or clicks.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: peek

    screen: DockState.dockScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    readonly property real screenX: peek.screen ? peek.screen.x : 0
    readonly property real screenY: peek.screen ? peek.screen.y : 0
    readonly property real screenW: peek.screen ? peek.screen.width : 1920
    readonly property real screenH: peek.screen ? peek.screen.height : 1080
    readonly property bool hasGeom: DockState.peekW > 40 && DockState.peekH > 40

    readonly property int targetW: Math.round(peek.hasGeom ? DockState.peekW : peek.screenW * 0.72)
    readonly property int targetH: Math.round(peek.hasGeom ? DockState.peekH : peek.screenH * 0.78)
    readonly property int targetX: Math.round(peek.hasGeom
        ? (DockState.peekX - peek.screenX)
        : Math.max(12, (peek.screenW - peek.targetW) / 2))
    readonly property int targetY: Math.round(peek.hasGeom
        ? (DockState.peekY - peek.screenY)
        : Math.max(12, (peek.screenH - peek.targetH) / 2))

    visible: DockState.peekToplevel !== null
    WlrLayershell.namespace: "clarity-dock-peek"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore

    // Fully click-through and hover-through so DockPreview keeps pointer focus.
    mask: Region {}

    anchors { top: true; left: true }
    margins {
        left: peek.targetX
        top: peek.targetY
    }
    implicitWidth: Math.max(1, peek.targetW)
    implicitHeight: Math.max(1, peek.targetH)
    color: "transparent"

    Rectangle {
        anchors.fill: parent
        radius: 14
        color: Theme.glassRaised
        border.width: 2
        border.color: Theme.accentBorder
        clip: true
        opacity: liveView.hasContent ? 1.0 : 0.0

        ScreencopyView {
            id: liveView
            anchors { fill: parent; margins: 2 }
            captureSource: DockState.peekToplevel
            live: true
            paintCursor: false
        }
    }
}
