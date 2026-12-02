// ScreenshotOverlay.qml — frozen-frame region selector (SUPER+SHIFT+4).
// Shows the grim still as a full-screen background, dims everything, and lets
// the user drag a rectangle. Enter copies, SUPER+S saves, Escape cancels.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import ".."
import "../components"

PanelWindow {
    id: overlay

    // Full-screen on every monitor; the selection coordinates are absolute.
    readonly property int screenW: overlay.screen ? overlay.screen.width : 1920
    readonly property int screenH: overlay.screen ? overlay.screen.height : 1200

    visible: ScreenshotState.active
    WlrLayershell.namespace: "clarity-screenshot"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.exclusiveZone: -1

    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"

    // Drag bookkeeping.
    property bool dragging: false
    property real dragStartX: 0
    property real dragStartY: 0

    function clamp(v, lo, hi) {
        return Math.max(lo, Math.min(hi, v));
    }

    function beginDrag(px, py) {
        dragging = true;
        dragStartX = clamp(px, 0, screenW);
        dragStartY = clamp(py, 0, screenH);
        ScreenshotState.setSelection(dragStartX, dragStartY, 0, 0);
    }

    function updateDrag(px, py) {
        if (!dragging)
            return;
        var cx = clamp(px, 0, screenW);
        var cy = clamp(py, 0, screenH);
        ScreenshotState.setSelection(Math.min(dragStartX, cx),
                                     Math.min(dragStartY, cy),
                                     Math.abs(cx - dragStartX),
                                     Math.abs(cy - dragStartY));
    }

    function endDrag(px, py) {
        updateDrag(px, py);
        dragging = false;
    }

    HyprlandFocusGrab {
        windows: [overlay]
        active: overlay.visible
        onCleared: ScreenshotState.cancel()
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: ScreenshotState.cancel()
        Keys.onReturnPressed: if (ScreenshotState.hasSelection) ScreenshotState.confirm("copy")
        Keys.onEnterPressed: if (ScreenshotState.hasSelection) ScreenshotState.confirm("copy")
        Keys.onPressed: function (ev) {
            if (ev.key === Qt.Key_S && (ev.modifiers & Qt.SuperModifier)) {
                if (ScreenshotState.hasSelection)
                    ScreenshotState.confirm("save");
                ev.accepted = true;
            }
        }
    }

    // ---- frozen frame + dim ------------------------------------------------
    Image {
        anchors.fill: parent
        source: ScreenshotState.frozenPath !== ""
                ? "file://" + ScreenshotState.frozenPath : ""
        fillMode: Image.PreserveAspectFit
        cache: false
        smooth: true
    }

    // Dim everything outside the selection with four plain rectangles. The old
    // approach (full-screen scrim + a second Image cropped with sourceClipRect)
    // re-cropped a 1920×1200 PNG on every mouse move, which made dragging
    // stutter badly. Moving/resizing opaque rectangles costs almost nothing.
    Rectangle {
        id: dimTop
        x: 0
        y: 0
        width: overlay.screenW
        height: ScreenshotState.hasSelection ? ScreenshotState.selY : overlay.screenH
        color: Theme.scrim
    }

    Rectangle {
        x: 0
        y: ScreenshotState.selY + ScreenshotState.selH
        width: overlay.screenW
        height: Math.max(0, overlay.screenH - (ScreenshotState.selY + ScreenshotState.selH))
        visible: ScreenshotState.hasSelection
        color: Theme.scrim
    }

    Rectangle {
        x: 0
        y: ScreenshotState.selY
        width: ScreenshotState.selX
        height: ScreenshotState.selH
        visible: ScreenshotState.hasSelection
        color: Theme.scrim
    }

    Rectangle {
        x: ScreenshotState.selX + ScreenshotState.selW
        y: ScreenshotState.selY
        width: Math.max(0, overlay.screenW - (ScreenshotState.selX + ScreenshotState.selW))
        height: ScreenshotState.selH
        visible: ScreenshotState.hasSelection
        color: Theme.scrim
    }

    // ---- selection border + size label -------------------------------------
    Rectangle {
        visible: ScreenshotState.hasSelection
        x: ScreenshotState.selX
        y: ScreenshotState.selY
        width: ScreenshotState.selW
        height: ScreenshotState.selH
        color: "transparent"
        border.width: 1
        border.color: Theme.accent

        // Corner ticks
        Repeater {
            model: 4
            Rectangle {
                width: 12
                height: 2
                color: Theme.accent
                x: (index % 2 === 0) ? 0 : parent.width - width
                y: (index < 2) ? 0 : parent.height - height
            }
        }
        Repeater {
            model: 4
            Rectangle {
                width: 2
                height: 12
                color: Theme.accent
                x: (index % 2 === 0) ? 0 : parent.width - width
                y: (index < 2) ? 0 : parent.height - height
            }
        }
    }

    Rectangle {
        visible: ScreenshotState.hasSelection
        x: Math.min(ScreenshotState.selX + ScreenshotState.selW - 96,
                    overlay.screenW - 110)
        y: Math.max(6, ScreenshotState.selY - 30)
        width: 96
        height: 24
        radius: Theme.radiusChip
        color: Theme.glassDeeper
        border.width: 1
        border.color: Theme.border

        Text {
            anchors.centerIn: parent
            text: ScreenshotState.selW + " x " + ScreenshotState.selH
            color: Theme.textPrimary
            font.pixelSize: Theme.fontSm
        }
    }

    // ---- hint bar ----------------------------------------------------------
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: overlay.screenH - 76
        width: hintRow.implicitWidth + Theme.spaceXl
        height: 34
        radius: Theme.radiusPill
        color: Theme.glassDeeper
        border.width: 1
        border.color: Theme.border

        RowLayout {
            id: hintRow
            anchors.centerIn: parent
            spacing: Theme.spaceMd

            Text {
                text: ScreenshotState.busy ? "Working…"
                      : (ScreenshotState.hasSelection
                         ? "Drag to adjust"
                         : "Drag to select")
                color: Theme.textPrimary
                font.pixelSize: Theme.fontSm
            }

            Rectangle { width: 1; height: 14; color: Theme.separator }

            Text {
                text: "Enter copy · SUPER+S save · Esc cancel"
                color: Theme.textMuted
                font.pixelSize: Theme.fontXs
            }
        }
    }

    // ---- mouse surface -----------------------------------------------------
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.CrossCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton

        onPressed: function (mouse) {
            if (mouse.button === Qt.RightButton) {
                ScreenshotState.cancel();
                return;
            }
            overlay.beginDrag(mouse.x, mouse.y);
        }
        onPositionChanged: function (mouse) {
            overlay.updateDrag(mouse.x, mouse.y);
        }
        onReleased: function (mouse) {
            if (mouse.button === Qt.LeftButton)
                overlay.endDrag(mouse.x, mouse.y);
        }
    }
}
