// SettingsDragLayer.qml — full-screen input layer for the Settings window.
//
// A layer surface cannot be moved by the compositor, so dragging rewrites the
// window's margins. Measuring the pointer against the moving window feeds back
// into itself (the surface lags the requested origin), which shook the window
// at high event rates; polling `hyprctl cursorpos` fixed the shaking but cost a
// process spawn per sample. This layer is the hardware-accelerated path: it
// never moves, only accepts input over the Settings title strip (mask), and so
// its MouseArea reports true screen coordinates at the compositor's native
// pointer rate — no polling, no spawns, no feedback. The traffic lights live
// here too, which is why the strip can be one solid input region.
//
// It is mounted at ShellRoot level on purpose: a layer surface nested inside
// another PanelWindow's QML renders but never receives pointer input in this
// Quickshell version.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: layer

    visible: ShellState.settingsOpen
    WlrLayershell.namespace: "clarity-settings-drag"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"

    readonly property real screenW: layer.screen ? layer.screen.width : 1920
    readonly property real screenH: layer.screen ? layer.screen.height : 1200

    // Input only over the title strip; every other click goes through to the
    // Settings window below or to applications.
    mask: Region {
        x: ShellState.settingsWinX
        y: ShellState.settingsWinY
        width: ShellState.settingsWinW
        height: 36
    }

    property bool dragging: false
    property bool dragMoved: false
    property real startWinX: 0
    property real startWinY: 0
    property real startMX: 0
    property real startMY: 0
    property real pendingX: 0
    property real pendingY: 0

    // Coalesce margin commits to ~120 Hz: a 1000 Hz mouse must not force a
    // surface configure per event; the newest target wins.
    Timer {
        interval: 8
        repeat: true
        running: layer.dragging && layer.dragMoved
        onTriggered: {
            if (ShellState.settingsWinX !== layer.pendingX)
                ShellState.settingsWinX = layer.pendingX;
            if (ShellState.settingsWinY !== layer.pendingY)
                ShellState.settingsWinY = layer.pendingY;
        }
    }

    function recenter() {
        ShellState.settingsWinX = Math.round(Math.max(16, (layer.screenW - ShellState.settingsWinW) / 2));
        ShellState.settingsWinY = Math.round(Math.max(16, (layer.screenH - ShellState.settingsWinH) / 2));
    }

    function toggleMaximize() {
        ShellState.settingsMaximized = !ShellState.settingsMaximized;
        if (ShellState.settingsMaximized) {
            ShellState.settingsWinW = Math.round(layer.screenW - 80);
            ShellState.settingsWinH = Math.round(layer.screenH - 80);
        } else {
            ShellState.settingsWinW = 900;
            ShellState.settingsWinH = 620;
        }
        layer.recenter();
    }

    onVisibleChanged: {
        if (!visible)
            layer.dragging = false;
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.ArrowCursor

        onPressed: function (m) {
            layer.dragging = true;
            layer.dragMoved = false;
            layer.startWinX = ShellState.settingsWinX;
            layer.startWinY = ShellState.settingsWinY;
            layer.startMX = m.x;
            layer.startMY = m.y;
            layer.pendingX = ShellState.settingsWinX;
            layer.pendingY = ShellState.settingsWinY;
        }

        onPositionChanged: function (m) {
            if (!pressed)
                return;
            var dx = m.x - layer.startMX;
            var dy = m.y - layer.startMY;
            if (!layer.dragMoved && Math.abs(dx) < 4 && Math.abs(dy) < 4)
                return;
            layer.dragMoved = true;
            layer.pendingX = Math.round(Math.max(0, Math.min(layer.screenW - ShellState.settingsWinW,
                    layer.startWinX + dx)));
            layer.pendingY = Math.round(Math.max(0, Math.min(layer.screenH - ShellState.settingsWinH,
                    layer.startWinY + dy)));
        }

        onReleased: {
            if (layer.dragMoved) {
                ShellState.settingsWinX = layer.pendingX;
                ShellState.settingsWinY = layer.pendingY;
            }
            layer.dragging = false;
            layer.dragMoved = false;
        }

        onDoubleClicked: {
            layer.dragging = false;
            layer.dragMoved = false;
            layer.toggleMaximize();
        }
    }

    // macOS traffic lights, in the same surface as the drag handle.
    Row {
        x: ShellState.settingsWinX + 14
        y: ShellState.settingsWinY + 12
        spacing: 8

        Rectangle {
            width: 12
            height: 12
            radius: 6
            color: dotClose.hovered ? "#FF6B63" : "#FF5F57"
            HoverHandler { id: dotClose }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: ShellState.settingsOpen = false
            }
        }

        Rectangle {
            width: 12
            height: 12
            radius: 6
            color: dotCenter.hovered ? "#FFD54A" : "#FEBC2E"
            HoverHandler { id: dotCenter }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: layer.recenter()
            }
        }

        Rectangle {
            width: 12
            height: 12
            radius: 6
            color: dotZoom.hovered ? "#4ADE6A" : "#28C840"
            HoverHandler { id: dotZoom }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: layer.toggleMaximize()
            }
        }
    }
}
