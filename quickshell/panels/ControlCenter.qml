// ControlCenter.qml — Clarity Shell v4.2 Liquid Obsidian Control Center.
// Fixes: LockState.lock() instead of hyprlock bypass (G2), mutual exclusion (G4),
// embedded live Volume slider + interactive circular badge tiles (G7), visual polish (G8).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: cc

    visible: ShellState.controlCenterOpen
    WlrLayershell.namespace: "clarity-control-center"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors { bottom: true; right: true }
    margins { bottom: Theme.dockHeight + 16; right: 16 }
    implicitWidth: 364
    implicitHeight: 520
    color: "transparent"

    function close() {
        ShellState.controlCenterOpen = false;
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: cc.close()
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceMd

            // ---- Header -----------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "Control Center" }
                Item { Layout.fillWidth: true }

                // Opens the central settings window (SUPER+, does the same).
                Rectangle {
                    width: 24; height: 24; radius: Theme.radiusChip
                    color: gearHover.hovered ? Theme.overlay24 : Theme.overlay0A
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: gearHover }
                    Image {
                        anchors.centerIn: parent
                        width: 12; height: 12
                        sourceSize.width: 24; sourceSize.height: 24
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.78
                        source: Theme.themedIcon("preferences-system-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/categories/preferences-system-symbolic.svg")
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.openOnly("settings")
                    }
                }

                Rectangle {
                    width: 24; height: 24; radius: Theme.radiusChip
                    color: xHover.hovered ? Theme.overlay24 : Theme.overlay0A
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: xHover }
                    Image {
                        anchors.centerIn: parent
                        width: 10; height: 10
                        sourceSize.width: 20; sourceSize.height: 20
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.78
                        source: Theme.themedIcon("window-close-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: cc.close()
                    }
                }
            }

            // ---- 2x2 macOS-style Quick Tiles with Circular Badges -----------
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                rowSpacing: Theme.spaceSm
                columnSpacing: Theme.spaceSm

                // Wi-Fi tile
                Rectangle {
                    Layout.fillWidth: true
                    height: 58
                    radius: Theme.radiusCard
                    color: NetState.wifiEnabled
                           ? (wifiHover.hovered ? Theme.accentSoft33 : Theme.accentTile)
                           : (wifiHover.hovered ? Theme.cardHover : Theme.cardSurface)
                    border.width: 1
                    border.color: NetState.wifiEnabled ? Theme.accentBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: wifiHover }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                            color: NetState.wifiEnabled ? Theme.accent : Theme.overlay16
                            Image {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                sourceSize.width: 30; sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                source: Theme.themedIcon("network-wireless-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/devices/network-wireless-symbolic.svg")
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: "Wi-Fi"
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMd
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: !NetState.hasWifi ? "No adapter"
                                      : (NetState.wifiConnected ? NetState.currentSsid()
                                                                : (NetState.wifiEnabled ? "On" : "Off"))
                                color: NetState.wifiConnected ? Theme.accentHi : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.openOnly("network")
                    }
                }

                // Bluetooth tile
                Rectangle {
                    Layout.fillWidth: true
                    height: 58
                    radius: Theme.radiusCard
                    color: NetState.btEnabled
                           ? (btHover.hovered ? Theme.accentSoft33 : Theme.accentTile)
                           : (btHover.hovered ? Theme.cardHover : Theme.cardSurface)
                    border.width: 1
                    border.color: NetState.btEnabled ? Theme.accentBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: btHover }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                            color: NetState.btEnabled ? Theme.accent : Theme.overlay16
                            Image {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                sourceSize.width: 30; sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                source: Theme.themedIcon("bluetooth-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/devices/bluetooth-symbolic.svg")
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: "Bluetooth"
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMd
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: !NetState.hasBt ? "No adapter" : (NetState.btEnabled ? "On" : "Off")
                                color: NetState.btEnabled ? Theme.accentHi : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.openOnly("network")
                    }
                }

                // Power / Battery tile
                Rectangle {
                    Layout.fillWidth: true
                    height: 58
                    radius: Theme.radiusCard
                    color: pwrHover.hovered ? Theme.cardHover : Theme.cardSurface
                    border.width: 1
                    border.color: PowerState.isCharging ? Theme.successBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: pwrHover }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                            color: PowerState.isCharging ? Theme.successSoft : Theme.overlay16
                            Image {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                sourceSize.width: 30; sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                source: Theme.themedIcon(PowerState.batteryIcon(), PowerState.batteryIconFallback())
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: PowerState.isLaptop
                                      ? Math.round(PowerState.percentage * 100) + "%"
                                      : "AC Power"
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMd
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: PowerState.isCharging ? "Charging"
                                      : (PowerState.isFull ? "Full"
                                         : (PowerState.isDischarging ? "On battery" : "Plugged in"))
                                color: PowerState.isCharging ? Theme.success : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.openOnly("power")
                    }
                }

                // Focus / DND tile
                Rectangle {
                    Layout.fillWidth: true
                    height: 58
                    radius: Theme.radiusCard
                    color: ShellState.dndEnabled
                           ? (dndHover.hovered ? Theme.accentSoft33 : Theme.accentTile)
                           : (dndHover.hovered ? Theme.cardHover : Theme.cardSurface)
                    border.width: 1
                    border.color: ShellState.dndEnabled ? Theme.accentBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: dndHover }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                            color: ShellState.dndEnabled ? Theme.accent : Theme.overlay16
                            Image {
                                anchors.centerIn: parent
                                width: 14; height: 14
                                sourceSize.width: 28; sourceSize.height: 28
                                fillMode: Image.PreserveAspectFit
                                source: Theme.themedIcon("notifications-disabled-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/status/notifications-disabled-symbolic.svg")
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: "Focus"
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMd
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: ShellState.dndEnabled ? "Do Not Disturb" : "Off"
                                color: ShellState.dndEnabled ? Theme.accentHi : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.dndEnabled = !ShellState.dndEnabled
                    }
                }
            }

            // ---- Live Sound Pill Slider (direct control without leaving CC) ---
            Rectangle {
                Layout.fillWidth: true
                height: 66
                radius: Theme.radiusCard
                color: Theme.cardSurface
                border.width: 1
                border.color: Theme.border

                SliderRow {
                    id: ccVolumeSlider
                    anchors { fill: parent; leftMargin: 12; rightMargin: 12; topMargin: 10; bottomMargin: 10 }
                    label: "Sound"
                    muted: AudioState.sinkMuted
                    iconSource: Theme.themedIcon(
                        AudioState.sinkMuted ? "audio-volume-muted-symbolic" : "audio-volume-high-symbolic",
                        "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg")
                    onCommit: function (v) { AudioBus.setSinkVolume(v); }
                }

                Binding {
                    target: ccVolumeSlider
                    property: "value"
                    value: AudioState.sinkVolume
                    when: !ccVolumeSlider.dragging
                }
            }

            // ---- Segmented Power Profile Pill -------------------------------
            Rectangle {
                Layout.fillWidth: true
                height: 36
                radius: Theme.radiusButton
                color: Theme.overlay0A
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    anchors { fill: parent; margins: 3 }
                    spacing: 3

                    Repeater {
                        model: PowerState.hasPerformance
                               ? [["power-saver", "Saver"], ["balanced", "Balanced"], ["performance", "Performance"]]
                               : [["power-saver", "Saver"], ["balanced", "Balanced"]]

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusChip
                            readonly property bool active: PowerState.profileName() === modelData[0]
                            color: active ? Theme.accentSoft
                                          : (profHover.hovered ? Theme.overlay18 : "transparent")
                            border.width: active ? 1 : 0
                            border.color: Theme.accentBorder
                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            HoverHandler { id: profHover }

                            Text {
                                anchors.centerIn: parent
                                text: modelData[1]
                                color: parent.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                font.weight: parent.active ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: PowerBus.setProfile(modelData[0])
                            }
                        }
                    }
                }
            }

            // ---- Appearance: Dark / Light / Warm segmented pill --------------
            Rectangle {
                Layout.fillWidth: true
                height: 36
                radius: Theme.radiusButton
                color: Theme.overlay0A
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    anchors { fill: parent; margins: 3 }
                    spacing: 3

                    Repeater {
                        model: [["dark", "Dark"], ["light", "Light"], ["warm", "Warm"]]

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusChip
                            readonly property bool active: Theme.variant === modelData[0]
                            color: active ? Theme.accentSoft
                                          : (appHover.hovered ? Theme.overlay18 : "transparent")
                            border.width: active ? 1 : 0
                            border.color: Theme.accentBorder
                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            HoverHandler { id: appHover }

                            Text {
                                anchors.centerIn: parent
                                text: modelData[1]
                                color: parent.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                font.weight: parent.active ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Theme.variant = modelData[0]
                            }
                        }
                    }
                }
            }

            // ---- Quick Action Footer: Audio Details / Notifications / Lock ---
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Rectangle {
                    Layout.fillWidth: true
                    height: 36; radius: Theme.radiusCard
                    color: audHover.hovered ? Theme.cardHover : Theme.cardSurface
                    border.width: 1; border.color: Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: audHover }
                    Text {
                        anchors.centerIn: parent
                        text: "Audio"
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.openOnly("audio")
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 36; radius: Theme.radiusCard
                    color: notifHover.hovered ? Theme.cardHover : Theme.cardSurface
                    border.width: 1; border.color: Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: notifHover }
                    Text {
                        anchors.centerIn: parent
                        text: "Notifications"
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.openOnly("notifications")
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 84
                    height: 36; radius: Theme.radiusCard
                    color: lockHover.hovered ? Theme.dangerTint : Theme.cardSurface
                    border.width: 1
                    border.color: lockHover.hovered ? Theme.dangerBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: lockHover }
                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        Image {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 13; height: 13
                            sourceSize.width: 26; sourceSize.height: 26
                            fillMode: Image.PreserveAspectFit
                            opacity: 0.85
                            source: Theme.themedIcon("system-lock-screen-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/status/system-lock-screen-symbolic.svg")
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Lock"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSm
                            font.weight: Font.Medium
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ShellState.closeAll();
                            LockState.lock();
                        }
                    }
                }
            }

            // ---- Log Out -----------------------------------------------------
            Rectangle {
                Layout.fillWidth: true
                height: 38
                radius: Theme.radiusCard
                color: logoutHover.hovered ? Theme.dangerTint : Theme.cardSurface
                border.width: 1
                border.color: logoutHover.hovered ? Theme.dangerBorder : Theme.border
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                HoverHandler { id: logoutHover }

                Row {
                    anchors.centerIn: parent
                    spacing: 7
                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14
                        sourceSize.width: 28; sourceSize.height: 28
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.9
                        source: Theme.themedIcon("system-log-out-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/system-log-out-symbolic.svg")
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Log Out"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        ShellState.closeAll();
                        SessionState.logout();
                    }
                }
            }
        }
    }
}
