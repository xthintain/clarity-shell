// PowerPanel.qml — battery, power profile, brightness and quick toggles.
// This is the real content of the control centre's power section; the old
// ControlCenter.qml only had placeholder tiles that shelled out to pavucontrol
// and friends.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: panel

    screen: ShellState.popoverScreen
    visible: ShellState.powerOpen
    WlrLayershell.namespace: "clarity-power"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    readonly property real screenH: panel.screen ? panel.screen.height : 1200
    anchors { bottom: true; right: true }
    margins { bottom: Theme.dockHeight + 16; right: 16 }
    implicitWidth: 340
    implicitHeight: Math.min(bodyCol.implicitHeight + Theme.spaceLg * 2,
                             Math.max(240, panel.screenH - Theme.dockHeight - 32))
    color: "transparent"

    function close() {
        ShellState.powerOpen = false;
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: panel.close()
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassRaised
        showHighlight: false

        Flickable {
            anchors { fill: parent; margins: Theme.spaceLg }
            clip: true
            contentWidth: width
            contentHeight: bodyCol.implicitHeight
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: bodyCol
            width: parent.width
            spacing: Theme.spaceMd

            // ---- header ------------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "Power" }

                Item { Layout.fillWidth: true }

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
                        onClicked: panel.close()
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            // ---- battery -----------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceMd
                visible: PowerState.isLaptop

                Image {
                    Layout.alignment: Qt.AlignVCenter
                    width: 26; height: 26
                    sourceSize.width: 52; sourceSize.height: 52
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: Theme.themedIcon(PowerState.batteryIcon(),
                            PowerState.batteryIconFallback())
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spaceSm

                        Text {
                            text: Math.round(PowerState.percentage * 100) + "%"
                            color: Theme.textPrimary
                            font.pixelSize: Theme.fontXl
                            font.weight: Font.Medium
                        }

                        Text {
                            Layout.fillWidth: true
                            text: PowerState.batteryStatusText()
                            color: Theme.textMuted
                            font.pixelSize: Theme.fontXs
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: PowerState.timeLeft > 0
                            text: PowerState.fmtTime(PowerState.timeLeft)
                            color: Theme.textMuted
                            font.pixelSize: Theme.fontXs
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 5
                        radius: 3
                        color: Theme.highlight26

                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, PowerState.percentage))
                            height: parent.height
                            radius: parent.radius
                            color: PowerState.percentage <= 0.15 ? Theme.danger
                                   : (PowerState.percentage <= 0.3 ? Theme.warn : Theme.accent)

                            Behavior on width {
                                NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType }
                            }
                            Behavior on color {
                                ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.separator
                visible: PowerState.isLaptop
            }

            // ---- power profile (three-way pill) ------------------------------
            ColumnLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceXs
                visible: PowerState.hasPpd

                Text {
                    text: "Power mode"
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spaceXs

                    Repeater {
                        model: PowerState.hasPerformance
                               ? [["power-saver", "Saver"], ["balanced", "Balanced"], ["performance", "Perf"]]
                               : [["power-saver", "Saver"], ["balanced", "Balanced"]]

                        Rectangle {
                            Layout.fillWidth: true
                            height: 28
                            radius: Theme.radiusChip
                            readonly property bool active: PowerState.profileName() === modelData[0]
                            color: active ? Theme.accentSoft
                                          : (segHover.hovered ? Theme.overlay1E : Theme.overlay14)
                            border.width: 1
                            border.color: active ? Theme.accentBorder : Theme.border

                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                            HoverHandler { id: segHover }

                            Row {
                                anchors.centerIn: parent
                                spacing: 4

                                Image {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 12; height: 12
                                    sourceSize.width: 24; sourceSize.height: 24
                                    fillMode: Image.PreserveAspectFit
                                    opacity: parent.parent.active ? 1.0 : 0.7
                                    source: Theme.themedIcon(
                                        modelData[0] === "power-saver" ? "power-profile-power-saver-symbolic"
                                        : (modelData[0] === "performance" ? "power-profile-performance-symbolic"
                                                                          : "power-profile-balanced-symbolic"),
                                        "/usr/share/icons/Adwaita/symbolic/status/power-profile-"
                                        + (modelData[0] === "power-saver" ? "power-saver"
                                           : (modelData[0] === "performance" ? "performance" : "balanced"))
                                        + "-symbolic.svg")
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData[1]
                                    color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                    font.pixelSize: Theme.fontXs
                                }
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

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.separator
                visible: PowerState.hasPpd
            }

            // ---- brightness ---------------------------------------------------
            SliderRow {
                Layout.fillWidth: true
                visible: PowerState.hasBacklight
                label: "Brightness"
                iconSource: Theme.themedIcon("display-brightness-symbolic",
                        "/usr/share/icons/Adwaita/symbolic/status/display-brightness-symbolic.svg")
                value: PowerState.brightness
                onCommit: function (v) { PowerBus.setBrightness(v); }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.separator
                visible: PowerState.hasBacklight
            }

            // ---- quick toggles ------------------------------------------------
            GridLayout {
                Layout.fillWidth: true
                columns: 2
                rowSpacing: Theme.spaceSm
                columnSpacing: Theme.spaceSm

                Repeater {
                    model: [
                        { key: "wifi",    label: "Wi-Fi",     icon: "network-wireless-symbolic",
                          fb: "/usr/share/icons/Adwaita/symbolic/devices/network-wireless-symbolic.svg" },
                        { key: "bt",      label: "Bluetooth", icon: "bluetooth-symbolic",
                          fb: "/usr/share/icons/Adwaita/symbolic/devices/bluetooth-symbolic.svg" },
                        { key: "dnd",     label: "Do not disturb", icon: "notifications-disabled-symbolic",
                          fb: "/usr/share/icons/Adwaita/symbolic/status/notifications-disabled-symbolic.svg" },
                        { key: "night",   label: "Night light", icon: "night-light-symbolic",
                          fb: "/usr/share/icons/Adwaita/symbolic/status/night-light-symbolic.svg" },
                        { key: "airplane", label: "Airplane",  icon: "airplane-mode-symbolic",
                          fb: "/usr/share/icons/Adwaita/symbolic/status/airplane-mode-symbolic.svg" },
                        { key: "audio",   label: "Audio",     icon: "audio-volume-high-symbolic",
                          fb: "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg" }
                    ]

                    Rectangle {
                        id: tile
                        Layout.fillWidth: true
                        height: 34
                        radius: Theme.radiusCard

                        readonly property bool available: {
                            if (modelData.key === "wifi")
                                return NetState.hasWifi;
                            if (modelData.key === "bt")
                                return NetState.hasBt;
                            return true;
                        }

                        readonly property bool on: {
                            if (modelData.key === "wifi")
                                return NetState.hasWifi && NetState.wifiEnabled;
                            if (modelData.key === "bt")
                                return NetState.hasBt && NetState.btEnabled;
                            if (modelData.key === "dnd")
                                return ShellState.dndEnabled;
                            if (modelData.key === "audio")
                                return !AudioState.sinkMuted;
                            if (modelData.key === "night")
                                return PowerBus.nightLightOn;
                            if (modelData.key === "airplane")
                                return PowerBus.airplaneOn;
                            return false;
                        }

                        readonly property string tileIcon: {
                            if (modelData.key === "audio")
                                return AudioState.sinkMuted
                                       ? "audio-volume-muted-symbolic"
                                       : "audio-volume-high-symbolic";
                            return modelData.icon;
                        }

                        readonly property string tileIconFb: {
                            if (modelData.key === "audio")
                                return AudioState.sinkMuted
                                       ? "/usr/share/icons/Adwaita/symbolic/status/audio-volume-muted-symbolic.svg"
                                       : "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg";
                            return modelData.fb;
                        }

                        opacity: tile.available ? 1.0 : 0.42
                        color: on ? Theme.accentSoft
                                  : ((tile.available && tileHover.hovered) ? Theme.overlay1E : Theme.overlay12)
                        border.width: 1
                        border.color: on ? Theme.accentBorder : Theme.border

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler { id: tileHover }

                        Row {
                            anchors.centerIn: parent
                            spacing: Theme.spaceSm

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15
                                sourceSize.width: 30; sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: tile.on ? 1.0 : 0.6
                                source: Theme.themedIcon(tile.tileIcon, tile.tileIconFb)
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.label
                                color: tile.on ? Theme.textPrimary : Theme.textSecondary
                                font.pixelSize: Theme.fontSm
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: tile.available
                            cursorShape: tile.available ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (modelData.key === "wifi") {
                                    if (NetState.hasWifi)
                                        NetState.wifiEnabled ? NetBus.wifiOff() : NetBus.wifiOn();
                                } else if (modelData.key === "bt") {
                                    if (NetState.hasBt)
                                        NetBus.btPower(!NetState.btEnabled);
                                } else if (modelData.key === "dnd")
                                    ShellState.dndEnabled = !ShellState.dndEnabled;
                                else if (modelData.key === "audio")
                                    AudioBus.toggleSinkMute();
                                else if (modelData.key === "night")
                                    PowerBus.toggleNightLight();
                                else if (modelData.key === "airplane")
                                    PowerBus.toggleAirplane();
                            }
                        }
                    }
                }
            }
        }
        }
    }
}
