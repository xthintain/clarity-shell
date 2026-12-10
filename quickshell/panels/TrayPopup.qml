// TrayPopup.qml — overflow grid for StatusNotifierItems beyond the dock limit.
// A separate layer surface because the 46px dock would clip an embedded popup.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: popup

    screen: TrayState.popupScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    readonly property int columns: Math.max(1, Math.min(4, TrayState.overflowItems.length))
    readonly property int cell: 40
    readonly property int rows: Math.max(1, Math.ceil(TrayState.overflowItems.length / Math.max(1, columns)))
    readonly property int bottomGap: 10

    readonly property real screenW: popup.screen ? popup.screen.width : 1920
    readonly property real screenH: popup.screen ? popup.screen.height : 1080
    readonly property real desiredW: Math.max(176, columns * cell + (columns - 1) * 4 + Theme.spaceLg * 2)
    readonly property real desiredH: rows * cell + (rows - 1) * 4 + Theme.spaceLg * 2 + 28
    readonly property real anchorX: TrayState.popupAnchorX > 0
        ? TrayState.popupAnchorX
        : (popup.screenW - popup.desiredW / 2 - 220)
    readonly property int targetLeft: Math.round(Math.max(12, Math.min(popup.screenW - popup.desiredW - 12,
                                                                       popup.anchorX - popup.desiredW / 2)))

    visible: ShellState.trayOpen && TrayState.hasOverflow
    WlrLayershell.namespace: "clarity-tray-popup"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors { bottom: true; left: true }
    margins { bottom: popup.bottomGap; left: popup.targetLeft }
    implicitWidth: Math.round(popup.desiredW)
    implicitHeight: Math.round(popup.desiredH)
    color: "transparent"

    // Absolute screen origin of this surface, handed to TrayIcon so its context
    // menu is anchored to the real icon position. Bottom-anchored layer surfaces
    // sit directly above the dock's exclusive zone (dockHeight + dockMargin).
    readonly property real hostX: popup.targetLeft
    readonly property real hostY: popup.screenH - Theme.dockHeight - Theme.dockMargin
                                  - popup.implicitHeight - popup.bottomGap

    // No overflow left (items unregistered) -> close instead of showing an
    // empty grid. `hasOverflow` lives on the TrayState singleton, so this must
    // be a Connections block, not an onHasOverflowChanged handler on the window.
    Connections {
        target: TrayState
        function onHasOverflowChanged() {
            if (!TrayState.hasOverflow)
                ShellState.trayOpen = false;
        }
    }

    function close() {
        ShellState.trayOpen = false;
    }

    // Outside clicks are dismissed by MenuCatcher (ShellState.anyPopoverOpen)
    // and Dock's click handlers. Do not attach HyprlandFocusGrab here: clicking
    // the Dock chevron clears the grab on mouse-press (setting trayOpen=false)
    // right before MouseArea.onClicked calls toggleOnly("tray") on release,
    // which immediately re-opens the popup in an unclosable loop.

    onVisibleChanged: {
        if (visible) {
            TrayState.hoveredLabel = "";
            focusSink.forceActiveFocus();
        } else {
            TrayState.hoveredLabel = "";
        }
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: popup.close()
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusCard
        showHighlight: false
        topColor: Qt.rgba(Theme.glassRaisedTop.r, Theme.glassRaisedTop.g, Theme.glassRaisedTop.b, 1.0)
        bottomColor: Qt.rgba(Theme.glassRaisedBottom.r, Theme.glassRaisedBottom.g, Theme.glassRaisedBottom.b, 1.0)

        ColumnLayout {
            anchors {
                fill: parent
                margins: Theme.spaceLg
            }
            spacing: Theme.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader {
                    section: TrayState.hoveredLabel !== "" ? TrayState.hoveredLabel : "系统托盘"
                }

                Text {
                    visible: TrayState.hoveredLabel === ""
                    text: TrayState.overflowItems.length
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: 22; height: 22
                    radius: Theme.radiusChip
                    color: xHover.hovered ? Theme.overlay24 : Theme.overlay10

                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: xHover }

                    Image {
                        anchors.centerIn: parent
                        width: 10; height: 10
                        sourceSize.width: 20; sourceSize.height: 20
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.9
                        source: Theme.themedIcon("window-close-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.close()
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                columns: popup.columns
                rowSpacing: 4
                columnSpacing: 4

                Repeater {
                    model: TrayState.overflowItems

                    TrayIcon {
                        Layout.preferredWidth: popup.cell
                        Layout.preferredHeight: popup.cell
                        compact: true
                        iconSize: 20
                        item: modelData
                        hostX: popup.hostX
                        hostY: popup.hostY

                        onActivated: {
                            TrayState.activate(modelData);
                            ShellState.closeAll();
                        }
                        onSecondaryActivated: {
                            TrayState.secondaryActivate(modelData);
                            ShellState.closeAll();
                        }
                        onWheeled: function (delta) { TrayState.scroll(modelData, delta); }
                    }
                }
            }
        }
    }
}
