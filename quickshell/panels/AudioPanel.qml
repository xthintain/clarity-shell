// AudioPanel.qml — PipeWire audio control (replaces the pavucontrol entry point).
// Sink/source volume + mute, per-stream volume, output device switching.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: panel

    screen: ShellState.popoverScreen
    visible: ShellState.audioOpen
    WlrLayershell.namespace: "clarity-audio"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    readonly property real screenH: panel.screen ? panel.screen.height : 1200
    anchors { bottom: true; right: true }
    margins { bottom: Theme.dockHeight + 16; right: 16 }
    implicitWidth: 360
    implicitHeight: Math.min(Math.min(540, Math.max(360, bodyCol.implicitHeight + 92)),
                             Math.max(240, panel.screenH - Theme.dockHeight - 32))
    color: "transparent"

    readonly property var streamNodes: AudioState.streamNodes
    readonly property var sinkList: AudioState.sinkList
    readonly property var sourceList: AudioState.sourceList

    function close() {
        ShellState.audioOpen = false;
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

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceMd

            // ---- header ------------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "Audio" }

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

            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: bodyCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: bodyCol
                    width: parent.width
                    spacing: Theme.spaceMd

                    Text {
                        Layout.fillWidth: true
                        visible: !AudioState.ready
                        text: "PipeWire not ready"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontMd
                    }

                    // ---- output ----------------------------------------------
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spaceXs
                        visible: AudioState.ready

                        Text {
                            Layout.fillWidth: true
                            text: AudioState.sinkName
                            color: Theme.textSecondary
                            font.pixelSize: Theme.fontXs
                            elide: Text.ElideRight
                        }

                        SliderRow {
                            Layout.fillWidth: true
                            label: "Output"
                            iconSource: Theme.themedIcon("audio-volume-high-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg")
                            value: AudioState.sinkVolume
                            muted: AudioState.sinkMuted
                            onCommit: function (v) { AudioBus.setSinkVolume(v); }
                        }

                        ToggleRow {
                            Layout.fillWidth: true
                            label: "Mute output"
                            checked: AudioState.sinkMuted
                            onToggled: AudioBus.toggleSinkMute()
                        }
                    }

                    // ---- output devices --------------------------------------
                    SectionHeader {
                        section: "Output device"
                        visible: AudioState.ready && panel.sinkList.length > 0
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        visible: AudioState.ready && panel.sinkList.length > 0

                        Repeater {
                            model: panel.sinkList

                            ListRow {
                                Layout.fillWidth: true
                                rowHeight: 34
                                title: modelData.label
                                subtitle: modelData.isDefault ? "default" : ""
                                selected: modelData.isDefault
                                onClicked: AudioBus.setDefaultSink(modelData.id)
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator; visible: AudioState.ready }

                    // ---- input -----------------------------------------------
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spaceXs
                        visible: AudioState.ready

                        Text {
                            Layout.fillWidth: true
                            text: AudioState.sourceName
                            color: Theme.textSecondary
                            font.pixelSize: Theme.fontXs
                            elide: Text.ElideRight
                        }

                        SliderRow {
                            Layout.fillWidth: true
                            label: "Input"
                            iconSource: Theme.themedIcon("audio-input-microphone-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/devices/audio-input-microphone-symbolic.svg")
                            value: AudioState.sourceVolume
                            muted: AudioState.sourceMuted
                            onCommit: function (v) { AudioBus.setSourceVolume(v); }
                        }

                        ToggleRow {
                            Layout.fillWidth: true
                            label: "Mute input"
                            checked: AudioState.sourceMuted
                            onToggled: AudioBus.toggleSourceMute()
                        }
                    }

                    // ---- input devices ---------------------------------------
                    SectionHeader {
                        section: "Input device"
                        visible: AudioState.ready && panel.sourceList.length > 0
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        visible: AudioState.ready && panel.sourceList.length > 0

                        Repeater {
                            model: panel.sourceList

                            ListRow {
                                Layout.fillWidth: true
                                rowHeight: 34
                                title: modelData.label
                                subtitle: modelData.isDefault ? "default" : ""
                                selected: modelData.isDefault
                                onClicked: AudioBus.setDefaultSource(modelData.id)
                            }
                        }
                    }

                    // ---- application streams ---------------------------------
                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: Theme.separator
                        visible: panel.streamNodes.length > 0
                    }

                    SectionHeader {
                        section: "Applications"
                        visible: panel.streamNodes.length > 0
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spaceXs
                        visible: panel.streamNodes.length > 0

                        Repeater {
                            model: panel.streamNodes

                            SliderRow {
                                Layout.fillWidth: true
                                label: AudioState.streamLabel(modelData)
                                iconSource: Theme.themedIcon("audio-x-generic-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/mimetypes/audio-x-generic-symbolic.svg")
                                value: (modelData && modelData.audio) ? modelData.audio.volume : 0
                                muted: (modelData && modelData.audio) ? (modelData.audio.muted === true) : false
                                onCommit: function (v) {
                                    if (modelData)
                                        AudioBus.setStreamVolume(modelData.id, v);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
