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

    visible: ShellState.audioOpen
    WlrLayershell.namespace: "clarity-audio"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors { bottom: true; right: true }
    margins { bottom: 64; right: 16 }
    implicitWidth: 360
    implicitHeight: 440
    color: "transparent"

    readonly property var streamList: AudioState.streams()
    readonly property var sinkList: AudioState.sinks()

    // Local draft values so dragging is smooth. A Binding restores them from
    // PipeWire whenever the user is NOT holding the handle; while dragging the
    // Binding is suspended so it cannot fight the pointer.
    property real sinkDraft: 0
    property real sourceDraft: 0
    property bool draggingSink: false
    property bool draggingSource: false

    Binding {
        target: panel
        property: "sinkDraft"
        value: AudioState.sinkVolume
        when: !panel.draggingSink
        restoreMode: Binding.RestoreNone
    }

    Binding {
        target: panel
        property: "sourceDraft"
        value: AudioState.sourceVolume
        when: !panel.draggingSource
        restoreMode: Binding.RestoreNone
    }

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

            Text {
                Layout.fillWidth: true
                visible: !AudioState.ready
                text: "PipeWire not ready"
                color: Theme.textMuted
                font.pixelSize: Theme.fontMd
            }

            // ---- output ------------------------------------------------------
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
                    value: panel.sinkDraft
                    muted: AudioState.sinkMuted
                    dragging: panel.draggingSink
                    onDraggingChanged: panel.draggingSink = dragging
                    onCommit: function (v) { AudioBus.setSinkVolume(v); }
                }

                ToggleRow {
                    Layout.fillWidth: true
                    label: "Mute output"
                    checked: AudioState.sinkMuted
                    onToggled: AudioBus.toggleSinkMute()
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            // ---- input -------------------------------------------------------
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
                    value: panel.sourceDraft
                    muted: AudioState.sourceMuted
                    dragging: panel.draggingSource
                    onDraggingChanged: panel.draggingSource = dragging
                    onCommit: function (v) { AudioBus.setSourceVolume(v); }
                }

                ToggleRow {
                    Layout.fillWidth: true
                    label: "Mute input"
                    checked: AudioState.sourceMuted
                    onToggled: AudioBus.toggleSourceMute()
                }
            }

            // ---- application streams -----------------------------------------
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: Theme.separator
                visible: panel.streamList.length > 0
            }

            SectionHeader {
                section: "Applications"
                visible: panel.streamList.length > 0
            }

            Flickable {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(120, streamCol.implicitHeight)
                visible: panel.streamList.length > 0
                clip: true
                contentWidth: width
                contentHeight: streamCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: streamCol
                    width: parent.width
                    spacing: Theme.spaceXs

                    Repeater {
                        model: panel.streamList

                        SliderRow {
                            Layout.fillWidth: true
                            label: modelData.label
                            iconSource: Theme.themedIcon("audio-x-generic-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/mimetypes/audio-x-generic-symbolic.svg")
                            value: modelData.volume
                            muted: modelData.muted === true
                            onCommit: function (v) { AudioBus.setStreamVolume(modelData.id, v); }
                        }
                    }
                }
            }

            // ---- output devices ----------------------------------------------
            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            SectionHeader { section: "Output device" }

            Flickable {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(136, sinkCol.implicitHeight)
                clip: true
                contentWidth: width
                contentHeight: sinkCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: sinkCol
                    width: parent.width
                    spacing: 2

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
            }
        }
    }
}
