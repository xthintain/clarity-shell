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

    screen: ShellState.popoverScreen
    visible: ShellState.controlCenterOpen
    WlrLayershell.namespace: "clarity-control-center"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    readonly property real screenH: cc.screen ? cc.screen.height : 1200
    anchors { bottom: true; right: true }
    margins { bottom: Theme.dockHeight + 16; right: 16 }
    implicitWidth: 364
    implicitHeight: Math.min(contentCol.implicitHeight + Theme.spaceLg * 2,
                             Math.max(240, cc.screenH - Theme.dockHeight - 32))
    color: "transparent"

    // Outside clicks are dismissed by MenuCatcher (ShellState.anyPopoverOpen)
    // and Dock's click handlers. Avoid HyprlandFocusGrab here so clicking the
    // Dock trigger never clears-on-press and re-opens-on-release.

    function close() {
        ShellState.controlCenterOpen = false;
    }

    onVisibleChanged: {
        if (visible)
            focusSink.forceActiveFocus();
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

        Flickable {
            anchors { fill: parent; margins: Theme.spaceLg }
            clip: true
            contentWidth: width
            contentHeight: contentCol.implicitHeight
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: contentCol
            width: parent.width
            spacing: Theme.spaceMd

            // ---- Header -----------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "Control Center" }
                Item { Layout.fillWidth: true }

                // Opens the central settings window (SUPER+, does the same).
                Rectangle {
                    Layout.preferredWidth: 24; Layout.preferredHeight: 24; radius: Theme.radiusChip
                    color: gearHover.hovered ? Theme.overlay24 : Theme.overlay0A
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: gearHover }
                    TintedIcon {
                        anchors.centerIn: parent
                        width: 12; height: 12
                        opacity: 0.85
                        tint: Theme.textPrimary
                        source: Theme.themedIcon("preferences-system-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/categories/preferences-system-symbolic.svg")
                    }
                    Rectangle {
                        width: 6; height: 6; radius: 3
                        color: Theme.accent
                        visible: ShellState.pendingUpdatesCount > 0
                        anchors { top: parent.top; right: parent.right; margins: 3 }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ShellState.closeAll();
                            ShellState.launchNativeApp("clarity-settings", []);
                        }
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 24; Layout.preferredHeight: 24; radius: Theme.radiusChip
                    color: xHover.hovered ? Theme.overlay24 : Theme.overlay0A
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: xHover }
                    TintedIcon {
                        anchors.centerIn: parent
                        width: 10; height: 10
                        opacity: 0.85
                        tint: Theme.textPrimary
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
                    id: wifiTile
                    readonly property bool active: NetState.hasWifi && NetState.wifiEnabled
                    readonly property bool online: NetState.hasWifi && NetState.wifiConnected
                    Layout.fillWidth: true
                    Layout.preferredHeight: 58
                    radius: Theme.radiusCard
                    opacity: NetState.hasWifi ? 1.0 : 0.55
                    color: wifiTile.active
                           ? (wifiHover.hovered ? Theme.accentSoft33 : Theme.accentTile)
                           : (wifiHover.hovered ? Theme.cardHover : Theme.cardSurface)
                    border.width: 1
                    border.color: wifiTile.active ? Theme.accentBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: wifiHover }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                            color: wifiTile.active ? Theme.accent : Theme.overlay16
                            TintedIcon {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                tint: wifiTile.active ? Theme.white : Theme.textPrimary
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
                                      : (wifiTile.online ? NetState.currentSsid()
                                                         : (wifiTile.active ? "On" : "Off"))
                                color: wifiTile.online ? Theme.accentHi : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: NetState.hasWifi
                        cursorShape: NetState.hasWifi ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: ShellState.openOnly("network")
                    }
                }

                // Bluetooth tile
                Rectangle {
                    id: btTile
                    readonly property bool active: NetState.hasBt && NetState.btEnabled
                    Layout.fillWidth: true
                    Layout.preferredHeight: 58
                    radius: Theme.radiusCard
                    opacity: NetState.hasBt ? 1.0 : 0.55
                    color: btTile.active
                           ? (btHover.hovered ? Theme.accentSoft33 : Theme.accentTile)
                           : (btHover.hovered ? Theme.cardHover : Theme.cardSurface)
                    border.width: 1
                    border.color: btTile.active ? Theme.accentBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: btHover }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                            color: btTile.active ? Theme.accent : Theme.overlay16
                            TintedIcon {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                tint: btTile.active ? Theme.white : Theme.textPrimary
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
                                text: !NetState.hasBt ? "No adapter" : (btTile.active ? "On" : "Off")
                                color: btTile.active ? Theme.accentHi : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: NetState.hasBt
                        cursorShape: NetState.hasBt ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: ShellState.openOnly("network")
                    }
                }

                // Power / Battery tile
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 58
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
                            TintedIcon {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                tint: PowerState.isCharging ? Theme.success : Theme.textPrimary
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
                    Layout.preferredHeight: 58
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
                            TintedIcon {
                                anchors.centerIn: parent
                                width: 14; height: 14
                                tint: ShellState.dndEnabled ? Theme.white : Theme.textPrimary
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
                Layout.preferredHeight: 66
                radius: Theme.radiusCard
                color: Theme.cardSurface
                border.width: 1
                border.color: Theme.border

                SliderRow {
                    id: ccVolumeSlider
                    anchors { fill: parent; leftMargin: 12; rightMargin: 12; topMargin: 10; bottomMargin: 10 }
                    label: "Sound"
                    value: AudioState.sinkVolume
                    muted: AudioState.sinkMuted
                    iconSource: Theme.themedIcon(
                        AudioState.sinkMuted ? "audio-volume-muted-symbolic" : "audio-volume-high-symbolic",
                        "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg")
                    onCommit: function (v) { AudioBus.setSinkVolume(v); }
                }
            }

            // ---- Segmented Power Profile Pill -------------------------------
            Rectangle {
                visible: PowerState.hasPpd
                Layout.fillWidth: true
                Layout.preferredHeight: 36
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
                Layout.preferredHeight: 36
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

            // ---- Quick Action Footer: Audio / Monitor / Alerts / Lock --------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36; radius: Theme.radiusCard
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
                    Layout.preferredHeight: 36; radius: Theme.radiusCard
                    color: monHover.hovered ? Theme.cardHover : Theme.cardSurface
                    border.width: 1; border.color: Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: monHover }
                    Text {
                        anchors.centerIn: parent
                        text: "Monitor"
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ShellState.closeAll();
                            ShellState.launchNativeApp("clarity-monitor", []);
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36; radius: Theme.radiusCard
                    color: notifHover.hovered ? Theme.cardHover : Theme.cardSurface
                    border.width: 1; border.color: Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: notifHover }
                    Text {
                        anchors.centerIn: parent
                        text: "Alerts"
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
                    Layout.preferredHeight: 36; radius: Theme.radiusCard
                    color: lockHover.hovered ? Theme.dangerTint : Theme.cardSurface
                    border.width: 1
                    border.color: lockHover.hovered ? Theme.dangerBorder : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: lockHover }
                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        TintedIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 13; height: 13
                            opacity: 0.9
                            tint: Theme.textPrimary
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

            // ---- Pending Updates (hidden when no updates are available) -----
            Rectangle {
                visible: ShellState.pendingUpdatesCount > 0
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                radius: Theme.radiusCard
                color: updHover.hovered ? Theme.accentSoft33 : Theme.accentTile
                border.width: 1
                border.color: Theme.accentBorder
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                HoverHandler { id: updHover }

                RowLayout {
                    anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                    spacing: 8
                    TintedIcon {
                        Layout.preferredWidth: 14; Layout.preferredHeight: 14
                        tint: Theme.accentHi
                        source: Theme.themedIcon("software-update-available-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/status/software-update-available-symbolic.svg")
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "有 " + ShellState.pendingUpdatesCount + " 项应用更新"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                    TintedIcon {
                        Layout.preferredWidth: 12; Layout.preferredHeight: 12
                        opacity: 0.75
                        tint: Theme.textSecondary
                        source: Theme.themedIcon("go-next-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/go-next-symbolic.svg")
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        ShellState.closeAll();
                        ShellState.launchNativeApp("clarity-settings", ["--page", "updates"]);
                    }
                }
            }

            // ---- Log Out -----------------------------------------------------
            // Two-step: the first click arms the button for 3 s, the second
            // click logs out. A single stray click must never end the session.
            Rectangle {
                id: logoutBtn
                property bool armed: false
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                radius: Theme.radiusCard
                color: logoutBtn.armed ? Theme.dangerTint
                       : (logoutHover.hovered ? Theme.cardHover : Theme.cardSurface)
                border.width: 1
                border.color: logoutBtn.armed ? Theme.dangerBorder : Theme.border
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                HoverHandler { id: logoutHover }

                Timer {
                    id: logoutDisarm
                    interval: 3000
                    onTriggered: logoutBtn.armed = false
                }

                Connections {
                    target: ShellState
                    function onControlCenterOpenChanged() {
                        if (!ShellState.controlCenterOpen)
                            logoutBtn.armed = false;
                    }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 7
                    TintedIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14
                        opacity: 0.9
                        tint: Theme.textPrimary
                        source: Theme.themedIcon("system-log-out-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/system-log-out-symbolic.svg")
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: logoutBtn.armed ? "Click again to log out" : "Log Out"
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
                        if (!logoutBtn.armed) {
                            logoutBtn.armed = true;
                            logoutDisarm.restart();
                            return;
                        }
                        logoutDisarm.stop();
                        logoutBtn.armed = false;
                        ShellState.closeAll();
                        SessionState.logout();
                    }
                }
            }
        }
        }
    }
}
