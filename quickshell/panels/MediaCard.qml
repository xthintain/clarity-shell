// MediaCard.qml — MPRIS media card above the dock.
// Shows the first player that is actually playing (falls back to the first
// controllable player). Hidden entirely when no player exists.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Mpris
import ".."
import "../components"

PanelWindow {
    id: card

    // Mpris.players is an UntypedObjectModel (QAbstractListModel). `.values`
    // gives a plain QObjectList, which is what the JS scanning below needs.
    readonly property var players: Mpris.players.values
    readonly property int playerCount: players ? players.length : 0

    // Pick the playing player; otherwise the first one that can be controlled.
    readonly property var player: {
        var list = card.players;
        if (!list || list.length === 0)
            return null;
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying)
                return list[i];
        }
        for (var j = 0; j < list.length; j++) {
            if (list[j] && list[j].canControl)
                return list[j];
        }
        return list[0];
    }

    readonly property bool hasPlayer: player !== null

    visible: hasPlayer
    WlrLayershell.namespace: "clarity-media"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors { bottom: true; right: true }
    margins { bottom: Theme.dockHeight + 48; right: 16 }
    implicitWidth: 320
    implicitHeight: 76
    color: "transparent"
    exclusiveZone: 0

    // MPRIS `position` is only pushed on change, not on a timer, so the
    // progress bar is advanced locally between updates.
    property real shownPosition: player ? player.position : 0
    onPlayerChanged: shownPosition = player ? player.position : 0

    Connections {
        target: card.player
        ignoreUnknownSignals: true
        function onPositionChanged() {
            card.shownPosition = card.player ? card.player.position : 0;
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: card.hasPlayer && card.player.isPlaying
        onTriggered: {
            if (!card.player)
                return;
            var p = card.player.position + 1;
            if (card.player.lengthSupported && card.player.length > 0 && p > card.player.length)
                p = card.player.length;
            card.shownPosition = p;
        }
    }

    function fmt(sec) {
        if (!isFinite(sec) || sec < 0)
            sec = 0;
        var s = Math.floor(sec % 60);
        var m = Math.floor(sec / 60);
        return m + ":" + (s < 10 ? "0" + s : s);
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassRaised
        showHighlight: false

        RowLayout {
            anchors {
                fill: parent
                leftMargin: Theme.spaceMd
                rightMargin: Theme.spaceMd
                topMargin: Theme.spaceSm
                bottomMargin: Theme.spaceSm
            }
            spacing: Theme.spaceMd

            // Cover art
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 48; height: 48
                radius: Theme.radiusCard
                color: Theme.glassIdle
                clip: true

                Image {
                    anchors.fill: parent
                    sourceSize.width: 96; sourceSize.height: 96
                    fillMode: Image.PreserveAspectCrop
                    smooth: true
                    visible: card.hasPlayer && card.player.trackArtUrl !== ""
                    source: card.hasPlayer ? card.player.trackArtUrl : ""
                }

                Image {
                    anchors.centerIn: parent
                    width: 20; height: 20
                    sourceSize.width: 40; sourceSize.height: 40
                    fillMode: Image.PreserveAspectFit
                    opacity: 0.55
                    visible: !(card.hasPlayer && card.player.trackArtUrl !== "")
                    source: Theme.themedIcon("audio-x-generic-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/mimetypes/audio-x-generic-symbolic.svg")
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: card.hasPlayer && card.player.trackTitle !== ""
                          ? card.player.trackTitle
                          : (card.hasPlayer ? card.player.identity : "")
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontMd
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: card.hasPlayer && card.player.trackArtist !== ""
                          ? card.player.trackArtist
                          : (card.hasPlayer ? card.player.identity : "")
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                    elide: Text.ElideRight
                }

                // Progress: only when the player supports both position+length
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spaceXs
                    visible: card.hasPlayer && card.player.positionSupported
                             && card.player.lengthSupported

                    Text {
                        text: card.fmt(card.shownPosition)
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontXs
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 3
                        radius: 2
                        color: Theme.highlight26

                        Rectangle {
                            width: card.hasPlayer && card.player.length > 0
                                   ? parent.width * Math.min(1, card.shownPosition / card.player.length)
                                   : 0
                            height: parent.height
                            radius: parent.radius
                            color: Theme.accent

                            Behavior on width {
                                NumberAnimation {
                                    duration: Motion.animMed
                                    easing.type: Motion.easeType
                                }
                            }
                        }
                    }

                    Text {
                        text: card.hasPlayer ? card.fmt(card.player.length) : "0:00"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontXs
                    }
                }
            }

            // Transport controls
            RowLayout {
                Layout.alignment: Qt.AlignVCenter
                spacing: Theme.spaceXs

                IconButton {
                    buttonSize: 24
                    iconSize: 13
                    visible: card.hasPlayer && card.player.canGoPrevious
                    iconSource: Theme.themedIcon("media-skip-backward-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/actions/media-skip-backward-symbolic.svg")
                    onClicked: if (card.player) card.player.previous()
                }

                IconButton {
                    buttonSize: 28
                    iconSize: 15
                    visible: card.hasPlayer && card.player.canTogglePlaying
                    active: card.hasPlayer && card.player.isPlaying
                    iconSource: card.hasPlayer && card.player.isPlaying
                        ? Theme.themedIcon("media-playback-pause-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/media-playback-pause-symbolic.svg")
                        : Theme.themedIcon("media-playback-start-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/media-playback-start-symbolic.svg")
                    onClicked: if (card.player) card.player.togglePlaying()
                }

                IconButton {
                    buttonSize: 24
                    iconSize: 13
                    visible: card.hasPlayer && card.player.canGoNext
                    iconSource: Theme.themedIcon("media-skip-forward-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/actions/media-skip-forward-symbolic.svg")
                    onClicked: if (card.player) card.player.next()
                }
            }
        }
    }
}
