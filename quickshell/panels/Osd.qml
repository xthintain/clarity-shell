// Osd.qml — bottom-centred Liquid Obsidian volume / brightness / mic OSD (v4.2).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: osd

    screen: ShellState.focusedScreen
    visible: OsdState.shown || panelRoot.opacity > 0.01
    WlrLayershell.namespace: "clarity-osd"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { bottom: true }
    margins { bottom: Theme.dockHeight + 36 }
    implicitWidth: 276
    implicitHeight: 58
    color: "transparent"
    exclusiveZone: 0

    function fallbackIcon() {
        if (OsdState.kind === "brightness")
            return "/usr/share/icons/Adwaita/symbolic/status/display-brightness-symbolic.svg";
        if (OsdState.kind === "kbd")
            return "/usr/share/icons/Adwaita/symbolic/status/keyboard-brightness-symbolic.svg";
        if (OsdState.kind === "power") {
            if (OsdState.value <= 0.4)
                return "/usr/share/icons/Adwaita/symbolic/status/power-profile-power-saver-symbolic.svg";
            if (OsdState.value >= 0.85)
                return "/usr/share/icons/Adwaita/symbolic/status/power-profile-performance-symbolic.svg";
            return "/usr/share/icons/Adwaita/symbolic/status/power-profile-balanced-symbolic.svg";
        }
        if (OsdState.kind === "rfkill")
            return OsdState.muted
                   ? "/usr/share/icons/Adwaita/symbolic/status/airplane-mode-symbolic.svg"
                   : "/usr/share/icons/Adwaita/symbolic/status/airplane-mode-disabled-symbolic.svg";
        if (OsdState.kind === "camera")
            return OsdState.muted
                   ? "/usr/share/icons/Adwaita/symbolic/status/camera-disabled-symbolic.svg"
                   : "/usr/share/icons/Adwaita/symbolic/devices/camera-web-symbolic.svg";
        if (OsdState.kind === "mic")
            return OsdState.muted
                   ? "/usr/share/icons/Adwaita/symbolic/status/microphone-sensitivity-muted-symbolic.svg"
                   : "/usr/share/icons/Adwaita/symbolic/devices/audio-input-microphone-symbolic.svg";
        if (OsdState.muted || OsdState.value <= 0.001)
            return "/usr/share/icons/Adwaita/symbolic/status/audio-volume-muted-symbolic.svg";
        return "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg";
    }

    GlassPanel {
        id: panelRoot
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        opacity: OsdState.shown ? 1.0 : 0.0
        scale: OsdState.shown ? 1.0 : 0.95
        Behavior on opacity { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
        Behavior on scale { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }

        RowLayout {
            anchors { fill: parent; leftMargin: Theme.spaceLg; rightMargin: Theme.spaceLg }
            spacing: Theme.spaceMd

            Rectangle {
                Layout.preferredWidth: 30; Layout.preferredHeight: 30; radius: 15
                color: OsdState.muted ? Theme.overlay14 : Theme.accentTile
                Image {
                    anchors.centerIn: parent
                    width: 16; height: 16
                    sourceSize.width: 32; sourceSize.height: 32
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: Theme.themedIcon(OsdState.iconName, osd.fallbackIcon())
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: OsdState.label
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMd
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                    Text {
                        text: OsdState.valueText !== ""
                              ? OsdState.valueText
                              : (OsdState.muted ? "MUTE" : Math.round(OsdState.value * 100) + "%")
                        color: OsdState.muted ? Theme.textMuted : Theme.textSecondary
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontXs
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 6
                    radius: 3
                    color: Theme.track22

                    Rectangle {
                        width: parent.width * Math.max(0, Math.min(1, OsdState.value))
                        height: parent.height
                        radius: parent.radius
                        color: OsdState.muted ? Theme.textMuted : Theme.accent
                        Behavior on width { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    }
                }
            }
        }
    }
}
