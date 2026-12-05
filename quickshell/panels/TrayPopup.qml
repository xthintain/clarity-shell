// TrayPopup.qml — overflow grid for StatusNotifierItems beyond the dock limit.
// A separate layer surface because the 46px dock would clip an embedded popup.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import ".."
import "../components"

PanelWindow {
    id: popup

    readonly property int columns: 4
    readonly property int cell: 38
    readonly property int rows: Math.max(1, Math.ceil(TrayState.overflowItems.length / columns))

    visible: ShellState.trayOpen && TrayState.hasOverflow
    WlrLayershell.namespace: "clarity-tray-popup"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors { bottom: true; right: true }
    margins { bottom: 64; right: 16 }
    implicitWidth: columns * cell + Theme.spaceLg * 2
    implicitHeight: rows * cell + Theme.spaceLg * 2 + 26
    color: "transparent"

    // Absolute screen origin of this surface, handed to TrayIcon so its context
    // menu is anchored to the real icon position. Bottom-anchored layer surfaces
    // are placed inside the work area, which the dock shrinks by its exclusive
    // zone (dock height + Theme.dockMargin).
    readonly property real screenW: popup.screen ? popup.screen.width : 1920
    readonly property real screenH: popup.screen ? popup.screen.height : 1200
    readonly property real hostX: popup.screenW - popup.implicitWidth - 16
    readonly property real hostY: popup.screenH - Theme.dockHeight - Theme.dockMargin
                                  - popup.implicitHeight - 64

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

    HyprlandFocusGrab {
        windows: [popup]
        active: popup.visible && !TrayMenuState.menuVisible
        onCleared: {
            if (!TrayMenuState.menuVisible)
                ShellState.trayOpen = false;
        }
    }

    onVisibleChanged: {
        if (visible)
            focusSink.forceActiveFocus();
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: popup.close()
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassDeeper
        showHighlight: true

        ColumnLayout {
            anchors {
                fill: parent
                margins: Theme.spaceLg
            }
            spacing: Theme.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "系统托盘" }

                Text {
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
                rowSpacing: 2
                columnSpacing: 2

                Repeater {
                    model: TrayState.overflowItems

                    TrayIcon {
                        Layout.preferredWidth: popup.cell
                        Layout.preferredHeight: popup.cell
                        compact: true
                        iconSize: 18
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
