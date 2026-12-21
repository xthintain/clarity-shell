// HistoryCard.qml — one notification history entry with inline reply.
// Icon + app + summary + body + time + dismiss; expands an input row when the
// notification declared hasInlineReply (WeChat / Telegram / Discord style).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Notifications
import ".."

Rectangle {
    id: card

    // entry from NotificationStore.history
    property var entry: null
    readonly property string iconSource: NotificationStore.iconFor(card.entry)
    readonly property var live: entry ? entry.live : null
    readonly property bool canReply: live !== null && live.hasInlineReply
    readonly property bool critical: entry && entry.urgency === NotificationUrgency.Critical

    property bool replyOpen: false

    signal dismissRequested()
    signal replySubmitted(string text)

    implicitWidth: parent ? parent.width : 340
    implicitHeight: col.implicitHeight + Theme.spaceMd * 2
    radius: Theme.radiusCard
    color: critical ? Theme.dangerTint : (hover.hovered ? Theme.overlay18 : Theme.overlay0A)
    border.width: 1
    border.color: critical ? Theme.dangerSoft : Theme.border

    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

    HoverHandler { id: hover }

    // Body click = open the sending app / default action. z:-1 keeps the
    // dismiss and inline-reply controls above it.
    MouseArea {
        anchors.fill: parent
        z: -1
        cursorShape: Qt.PointingHandCursor
        onClicked: NotificationStore.activate(card.entry)
    }

    function submit() {
        var t = replyField.text;
        if (t === "")
            return;
        card.replySubmitted(t);
        replyField.text = "";
        card.replyOpen = false;
    }

    ColumnLayout {
        id: col
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            margins: Theme.spaceMd
        }
        spacing: Theme.spaceXs

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spaceSm

            Image {
                Layout.alignment: Qt.AlignTop
                width: 18; height: 18
                sourceSize.width: 36; sourceSize.height: 36
                fillMode: Image.PreserveAspectFit
                smooth: true
                visible: card.iconSource !== ""
                source: card.iconSource
            }

            Text {
                Layout.fillWidth: true
                text: card.entry ? (card.entry.appName || "Other") : ""
                color: Theme.textMuted
                font.pixelSize: Theme.fontXs
                elide: Text.ElideRight
            }

            Text {
                text: card.entry ? Qt.formatTime(new Date(card.entry.time), "hh:mm") : ""
                color: Theme.textMuted
                font.pixelSize: Theme.fontXs
            }

            // Dismiss
            Rectangle {
                width: 16; height: 16
                radius: 8
                color: disArea.pressed ? Theme.press33 : (disHover.hovered ? Theme.overlay24 : "transparent")
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                HoverHandler { id: disHover }
                Image {
                    anchors.centerIn: parent
                    width: 8; height: 8
                    sourceSize.width: 16; sourceSize.height: 16
                    fillMode: Image.PreserveAspectFit
                    opacity: 0.7
                    source: Theme.themedIcon("window-close-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                }
                MouseArea {
                    id: disArea
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.dismissRequested()
                }
            }
        }

        Text {
            Layout.fillWidth: true
            Layout.leftMargin: 26
            text: card.entry ? card.entry.summary : ""
            color: Theme.textPrimary
            font.pixelSize: Theme.fontMd
            font.weight: Font.Medium
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        Text {
            Layout.fillWidth: true
            Layout.leftMargin: 26
            visible: card.entry && card.entry.body !== ""
            text: card.entry ? card.entry.body : ""
            color: Theme.textSecondary
            font.pixelSize: Theme.fontSm
            wrapMode: Text.WordWrap
            maximumLineCount: card.replyOpen ? 2 : 3
            elide: Text.ElideRight
        }

        // ---- inline reply ---------------------------------------------------
        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 26
            Layout.topMargin: Theme.spaceXs
            visible: card.canReply && !card.replyOpen
            height: 22
            radius: Theme.radiusChip
            color: replyBtnHover.hovered ? Theme.overlay24 : Theme.overlay14
            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

            HoverHandler { id: replyBtnHover }

            Row {
                anchors.centerIn: parent
                spacing: Theme.spaceXs
                Image {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 11; height: 11
                    sourceSize.width: 22; sourceSize.height: 22
                    fillMode: Image.PreserveAspectFit
                    opacity: 0.75
                    source: Theme.themedIcon("mail-reply-sender-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/actions/mail-reply-sender-symbolic.svg")
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: card.live && card.live.inlineReplyPlaceholder !== ""
                          ? card.live.inlineReplyPlaceholder : "Reply"
                    color: Theme.textSecondary
                    font.pixelSize: Theme.fontXs
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    card.replyOpen = true;
                    replyField.forceActiveFocus();
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 26
            Layout.topMargin: Theme.spaceXs
            visible: card.canReply && card.replyOpen
            spacing: Theme.spaceSm

            Rectangle {
                Layout.fillWidth: true
                height: 26
                radius: Theme.radiusChip
                color: Theme.overlay18
                border.width: 1
                border.color: replyField.activeFocus ? Theme.borderHover : Theme.border

                TextInput {
                    id: replyField
                    anchors {
                        fill: parent
                        leftMargin: Theme.spaceSm
                        rightMargin: Theme.spaceSm
                    }
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontSm
                    clip: true
                    selectByMouse: true
                    focus: true

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: replyField.text === ""
                        text: card.live && card.live.inlineReplyPlaceholder !== ""
                              ? card.live.inlineReplyPlaceholder : "Type a reply…"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontSm
                    }

                    Keys.onReturnPressed: card.submit()
                    Keys.onEnterPressed: card.submit()
                    Keys.onEscapePressed: {
                        card.replyOpen = false;
                        replyField.text = "";
                    }
                }
            }

            Rectangle {
                width: 26; height: 26
                radius: Theme.radiusChip
                color: sendArea.pressed ? Theme.press33 : Theme.accentSoft
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                Image {
                    anchors.centerIn: parent
                    width: 12; height: 12
                    sourceSize.width: 24; sourceSize.height: 24
                    fillMode: Image.PreserveAspectFit
                    source: Theme.themedIcon("mail-send-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/actions/mail-send-symbolic.svg")
                }

                MouseArea {
                    id: sendArea
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.submit()
                }
            }
        }
    }
}
