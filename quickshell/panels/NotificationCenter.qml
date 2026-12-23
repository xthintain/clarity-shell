// NotificationCenter.qml — notification history popover (SUPER+N).
// Groups entries by appName; each group is a header row plus its cards.
// Replaces the swaync control-center notification list.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: center

    screen: ShellState.popoverScreen
    visible: ShellState.notificationCenterOpen
    WlrLayershell.namespace: "clarity-notification-center"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    readonly property real screenH: center.screen ? center.screen.height : 1200
    anchors { top: true; right: true }
    margins { top: 16; right: 16 }
    implicitWidth: 380
    implicitHeight: Math.min(560, Math.max(280, center.screenH - Theme.dockHeight - 40))
    color: "transparent"

    // Outside clicks are dismissed by MenuCatcher (ShellState.anyPopoverOpen)
    // and Dock's click handlers. Avoid HyprlandFocusGrab here so clicking the
    // Dock clock trigger never clears-on-press and re-opens-on-release.

    readonly property var groupList: NotificationStore.groups()

    // The layer surface has OnDemand keyboard focus. PanelWindow is not an
    // Item, so Keys must be attached to an Item; this one holds focus unless a
    // reply TextInput steals it, in which case that field handles Escape.

    function close() {
        ShellState.notificationCenterOpen = false;
    }

    onVisibleChanged: {
        if (visible)
            focusSink.forceActiveFocus();
    }

    // Focus sink for Escape. Sits under the panel content so the reply field
    // can take focus on top of it.
    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: center.close()
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassRaised
        showHighlight: false

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceMd

            // ---- header ------------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "Notifications" }

                Text {
                    visible: NotificationStore.history.length > 0
                    text: NotificationStore.history.length
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                }

                Item { Layout.fillWidth: true }

                // Do not disturb toggle
                Rectangle {
                    width: 74; height: 22
                    radius: Theme.radiusChip
                    color: ShellState.dndEnabled ? Theme.accentSoft
                                                 : (dndHover.hovered ? Theme.overlay1E : Theme.overlay14)
                    border.width: 1
                    border.color: ShellState.dndEnabled ? Theme.accentBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: dndHover }

                    Text {
                        anchors.centerIn: parent
                        text: ShellState.dndEnabled ? "DND on" : "DND"
                        color: ShellState.dndEnabled ? Theme.textPrimary : Theme.textSecondary
                        font.pixelSize: Theme.fontXs
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.dndEnabled = !ShellState.dndEnabled
                    }
                }

                Rectangle {
                    width: 22; height: 22
                    radius: Theme.radiusChip
                    color: clrHover.hovered ? Theme.overlay24 : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: clrHover }

                    Image {
                        anchors.centerIn: parent
                        width: 12; height: 12
                        sourceSize.width: 24; sourceSize.height: 24
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.75
                        source: Theme.themedIcon("edit-clear-all-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/edit-clear-all-symbolic.svg")
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NotificationStore.clearHistory()
                    }
                }

                Rectangle {
                    width: 22; height: 22
                    radius: Theme.radiusChip
                    color: xHover.hovered ? Theme.overlay24 : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: xHover }

                    Image {
                        anchors.centerIn: parent
                        width: 10; height: 10
                        sourceSize.width: 20; sourceSize.height: 20
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.75
                        source: Theme.themedIcon("window-close-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: center.close()
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            // ---- empty state -------------------------------------------------
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: NotificationStore.history.length === 0

                Column {
                    anchors.centerIn: parent
                    spacing: Theme.spaceSm

                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 28; height: 28
                        sourceSize.width: 56; sourceSize.height: 56
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.35
                        source: Theme.themedIcon("preferences-system-notifications-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/legacy/preferences-system-notifications-symbolic.svg")
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "No notifications"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontMd
                    }
                }
            }

            // ---- grouped history ---------------------------------------------
            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: NotificationStore.history.length > 0
                clip: true
                contentWidth: width
                contentHeight: list.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: list
                    width: parent.width
                    spacing: Theme.spaceSm

                    Repeater {
                        model: center.groupList

                        ColumnLayout {
                            id: groupCol
                            Layout.fillWidth: true
                            spacing: Theme.spaceXs

                            // Group header
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.topMargin: index > 0 ? Theme.spaceSm : 0
                                spacing: Theme.spaceSm

                                Image {
                                    width: 14; height: 14
                                    sourceSize.width: 28; sourceSize.height: 28
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    visible: modelData.iconSource !== ""
                                    source: modelData.iconSource
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.appName
                                    color: Theme.textSecondary
                                    font.pixelSize: Theme.fontXs
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }

                                Text {
                                    text: modelData.items.length
                                    color: Theme.textMuted
                                    font.pixelSize: Theme.fontXs
                                }
                            }

                            Repeater {
                                model: modelData.items

                                HistoryCard {
                                    Layout.fillWidth: true
                                    entry: modelData

                                    onDismissRequested: NotificationStore.dismissEntry(entry.key)

                                    onReplySubmitted: function (text) {
                                        if (!NotificationStore.replyTo(entry.key, text)) {
                                            // The tracked object is gone (restored
                                            // from disk); surface the failure
                                            // instead of silently dropping it.
                                            console.warn("inline reply unavailable for", entry.key);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true; height: Theme.spaceSm }
                }
            }
        }
    }
}
