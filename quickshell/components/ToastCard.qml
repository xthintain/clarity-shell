// ToastCard.qml — one frosted notification card.
// Icon + app name + summary + body + fold counter + close button.
// Owns its own auto-expiry timer, driven by notification urgency.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Notifications
import ".."

GlassPanel {
    id: card

    // { ntf, count, stamp } as produced by NotificationStore
    property var entry: null
    readonly property var ntf: entry ? entry.ntf : null
    readonly property string iconSource: NotificationStore.iconFor(card.ntf)
    readonly property int foldCount: entry ? entry.count : 1

    readonly property int urgency: ntf ? ntf.urgency : NotificationUrgency.Normal
    readonly property bool critical: urgency === NotificationUrgency.Critical

    visible: card.ntf !== null
    implicitWidth: 360
    implicitHeight: content.implicitHeight + Theme.spaceLg * 2
    panelRadius: Theme.radiusCard
    panelColor: Theme.glassRaised
    showHighlight: false
    border.color: card.critical ? Theme.dangerToast : Theme.border

    signal closeRequested()

    // Body click = open the sending app / default action, as on Windows and
    // macOS. z:-1 keeps it below the close button and the reply controls.
    MouseArea {
        anchors.fill: parent
        z: -1
        cursorShape: Qt.PointingHandCursor
        onClicked: NotificationStore.activate(card.entry)
    }

    // Auto-expiry. Critical cards stay until dismissed (timeoutFor returns 0).
    Timer {
        id: expiry
        interval: card.ntf ? NotificationStore.timeoutFor(card.urgency) : 0
        running: interval > 0
        repeat: false
        onTriggered: card.closeRequested()
    }

    // A fold bumps entry.stamp -> re-arm the countdown.
    onEntryChanged: if (expiry.interval > 0) expiry.restart()

    HoverHandler {
        id: hover
        onHoveredChanged: {
            if (expiry.interval <= 0)
                return;
            if (hovered) expiry.stop();
            else expiry.restart();
        }
    }

    ColumnLayout {
        id: content
        anchors {
            fill: parent
            margins: Theme.spaceLg
        }
        spacing: Theme.spaceSm

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spaceMd

            Image {
                Layout.alignment: Qt.AlignTop
                width: 22; height: 22
                sourceSize.width: 44; sourceSize.height: 44
                fillMode: Image.PreserveAspectFit
                smooth: true
                visible: card.iconSource !== ""
                source: card.iconSource
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spaceSm

                    Text {
                        Layout.fillWidth: true
                        text: card.ntf ? (card.ntf.appName || "Notification") : ""
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontXs
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: card.foldCount > 1
                        text: "×" + card.foldCount
                        color: Theme.warn
                        font.pixelSize: Theme.fontXs
                        font.bold: true
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: card.ntf ? card.ntf.summary : ""
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontLg
                    font.weight: Font.Medium
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }

            // Close button
            Rectangle {
                Layout.alignment: Qt.AlignTop
                width: 20; height: 20
                radius: 10
                color: closeArea.pressed ? Theme.press33
                       : (closeHover.hovered ? Theme.overlay24 : "transparent")

                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                HoverHandler { id: closeHover }

                Image {
                    anchors.centerIn: parent
                    width: 10; height: 10
                    sourceSize.width: 20; sourceSize.height: 20
                    fillMode: Image.PreserveAspectFit
                    opacity: 0.7
                    source: Theme.themedIcon("window-close-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                }

                MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.closeRequested()
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: card.ntf && card.ntf.body !== ""
            text: card.ntf ? card.ntf.body : ""
            color: Theme.textSecondary
            font.pixelSize: Theme.fontMd
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            elide: Text.ElideRight
        }
    }
}
