// DockPreview.qml — hover thumbnail card above a dock icon (v4.2).
// Fixes: multi-monitor screen binding (P1-23), workspace isolation + other-workspace
// switcher indicator (P1-19), GridLayout wrapping + overflow badge (P1-19).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import ".."
import "../components"

PanelWindow {
    id: preview

    screen: DockState.dockScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    readonly property real screenW: preview.screen ? preview.screen.width : 1920
    readonly property real screenH: preview.screen ? preview.screen.height : 1200
    readonly property real screenX: preview.screen ? preview.screen.x : 0
    readonly property real screenY: preview.screen ? preview.screen.y : 0
    readonly property int cardW: 214
    readonly property int cardH: 136
    readonly property int gap: Theme.spaceMd
    readonly property int maxVisibleCards: 8

    readonly property bool hasActiveWindows: DockState.previewWindows.length > 0
    readonly property bool isOtherWorkspace: !preview.hasActiveWindows && DockState.previewOtherWs > 0
    readonly property var displayedWindows: preview.hasActiveWindows
        ? DockState.previewWindows.slice(0, preview.maxVisibleCards)
        : []
    readonly property int overflowCount: Math.max(0, DockState.previewWindows.length - preview.displayedWindows.length)

    readonly property int cols: preview.hasActiveWindows
        ? Math.max(1, Math.min(4, preview.displayedWindows.length))
        : 1
    readonly property int rows: preview.hasActiveWindows
        ? Math.max(1, Math.ceil(preview.displayedWindows.length / preview.cols))
        : 1
    readonly property int panelW: preview.hasActiveWindows
        ? (preview.cols * preview.cardW + (preview.cols - 1) * preview.gap + Theme.spaceLg * 2)
        : 268
    readonly property int panelH: preview.hasActiveWindows
        ? (preview.rows * preview.cardH + (preview.rows - 1) * preview.gap + 36 + Theme.spaceLg * 2)
        : (78 + 36 + Theme.spaceLg * 2)

    visible: (preview.hasActiveWindows || preview.isOtherWorkspace) && DockState.menuKey === ""
    WlrLayershell.namespace: "clarity-dock-preview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { bottom: true; left: true }
    margins {
        bottom: Theme.dockHeight + 14
        left: Math.max(10, Math.min(preview.screenW - preview.panelW - 10,
                                      DockState.anchorCenter - preview.panelW / 2))
    }
    implicitWidth: preview.panelW
    implicitHeight: preview.panelH
    color: "transparent"

    // The dock's layer-shell exclusive zone (dock height + Theme.dockMargin).
    readonly property real dockZone: Theme.dockHeight + Theme.dockMargin

    // Ground truth, independent of hover events: while the card is visible,
    // sample the compositor cursor and keep the preview while the pointer is
    // over the card, the vertical corridor between the card and the dock, or
    // the docked icon's slot.
    function checkCursor(line) {
        var p = line.split(",");
        if (p.length < 2)
            return;
        var cx = parseFloat(p[0]);
        var cy = parseFloat(p[1]);
        if (isNaN(cx) || isNaN(cy))
            return;
        var left = preview.screenX + preview.margins.left;
        var top = preview.screenY + preview.screenH - preview.dockZone
                  - preview.implicitHeight - preview.margins.bottom;
        var dockTop = preview.screenY + preview.screenH - preview.dockZone;
        var inCardOrSlope = cx >= left - 14 && cx <= left + preview.panelW + 14
                            && cy >= top - 14 && cy <= dockTop + 24;
        var inSlot = cy >= dockTop - 24
                     && Math.abs(cx - (preview.screenX + DockState.anchorCenter)) <= 30;
        var keep = inCardOrSlope || inSlot;
        DockState.previewCursorKeep = keep;
        if (keep)
            DockState.cancelClearPreview();
        else
            DockState.scheduleClearPreview();
    }

    Connections {
        target: preview
        function onVisibleChanged() { cursorWatch.running = preview.visible; }
    }

    Process {
        id: cursorWatch
        command: ["sh", "-c", "while :; do hyprctl cursorpos; sleep 0.25; done"]
        running: false
        stdout: SplitParser {
            onRead: function (line) { preview.checkCursor(line); }
        }
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        // Clicking unused space on the card dismisses it; thumbnail clicks are
        // handled by the MouseAreas drawn above this one.
        MouseArea {
            anchors.fill: parent
            onClicked: DockState.clearPreview()
        }

        // Keep preview alive while cursor rests on the preview card.
        // For single-window previews, hovering anywhere on the preview card
        // immediately expands the full source-size Aero Peek overlay.
        HoverHandler {
            id: previewHover
            onHoveredChanged: {
                if (previewHover.hovered) {
                    DockState.cancelClearPreview();
                    if (preview.displayedWindows.length === 1)
                        DockState.startPeek(preview.displayedWindows[0]);
                } else {
                    DockState.scheduleClearPreview();
                    DockState.scheduleClearPeek(null);
                }
            }
        }

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: DockState.previewName }

                Text {
                    text: preview.hasActiveWindows
                          ? DockState.previewWindows.length
                          : DockState.previewOtherCount
                    color: Theme.textMuted
                    font.family: Theme.monoFamily
                    font.pixelSize: Theme.fontXs
                }

                Rectangle {
                    visible: preview.overflowCount > 0
                    implicitWidth: overflowLbl.implicitWidth + 10
                    implicitHeight: 18
                    radius: Theme.radiusSmall
                    color: Theme.overlay14
                    border.width: 1
                    border.color: Theme.borderInner

                    Text {
                        id: overflowLbl
                        anchors.centerIn: parent
                        text: "+" + preview.overflowCount + " more"
                        color: Theme.textSecondary
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontXs
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: preview.isOtherWorkspace ? "Click to switch" : "Click to focus"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontXs
                }
            }

            // Active-workspace thumbnails (GridLayout wraps cleanly for >4 windows)
            GridLayout {
                visible: preview.hasActiveWindows
                Layout.fillWidth: true
                columns: preview.cols
                rowSpacing: preview.gap
                columnSpacing: preview.gap

                Repeater {
                    model: preview.displayedWindows

                    Rectangle {
                        id: card
                        Layout.preferredWidth: preview.cardW
                        Layout.preferredHeight: preview.cardH
                        radius: Theme.radiusCard
                        color: cardHover.hovered ? Theme.squircleHi : Theme.squircle
                        border.width: 1
                        border.color: cardHover.hovered ? Theme.accent : Theme.borderInner
                        clip: true

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler {
                            id: cardHover
                            onHoveredChanged: {
                                if (cardHover.hovered)
                                    DockState.startPeek(modelData);
                                else if (preview.displayedWindows.length > 1 || !previewHover.hovered)
                                    DockState.scheduleClearPeek(modelData);
                            }
                        }

                        ScreencopyView {
                            id: thumb
                            anchors { top: parent.top; left: parent.left; right: parent.right }
                            height: parent.height - 28
                            captureSource: modelData
                            live: false
                            paintCursor: false
                            visible: thumb.hasContent
                        }

                        Text {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -12
                            visible: !thumb.hasContent
                            text: String(modelData.appId || "?").slice(0, 1).toUpperCase()
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: 26
                            font.weight: Font.Medium
                            opacity: 0.55
                        }

                        Rectangle {
                            anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                            height: 28
                            color: Theme.titleStrip

                            Text {
                                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                verticalAlignment: Text.AlignVCenter
                                text: DockState.label(modelData)
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ShellState.closeAll();
                                DockState.clearPeek();
                                DockState.activateWindow(modelData);
                                DockState.clearPreview();
                            }
                        }
                    }
                }
            }

            // Other-workspace indicator card: switches workspace ONLY via activateApp
            Rectangle {
                visible: preview.isOtherWorkspace
                Layout.fillWidth: true
                Layout.preferredHeight: 74
                radius: Theme.radiusCard
                color: otherHover.hovered ? Theme.squircleHi : Theme.squircle
                border.width: 1
                border.color: otherHover.hovered ? Theme.accent : Theme.borderInner

                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                HoverHandler {
                    id: otherHover
                    onHoveredChanged: {
                        if (otherHover.hovered)
                            DockState.startPeekOtherWorkspace(DockState.previewApp);
                        else
                            DockState.scheduleClearPeek(null);
                    }
                }

                Column {
                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 14 }
                    spacing: 4

                    Text {
                        width: parent.width
                        text: "On Workspace " + DockState.previewOtherWs
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMd
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: DockState.previewOtherCount === 1
                              ? "1 window · Switch to workspace " + DockState.previewOtherWs
                              : (DockState.previewOtherCount + " windows · Switch to workspace " + DockState.previewOtherWs)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var targetApp = DockState.previewApp;
                        ShellState.closeAll();
                        DockState.clearPreview();
                        if (targetApp)
                            DockState.activateApp(targetApp);
                    }
                }
            }
        }
    }
}
