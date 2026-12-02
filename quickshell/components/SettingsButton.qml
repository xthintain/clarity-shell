// SettingsButton.qml — compact button for Settings actions (apply / revert).
import QtQuick
import ".."

Rectangle {
    id: button

    property string text: ""
    property bool primary: false
    property bool danger: false

    signal clicked()

    implicitWidth: Math.max(76, label.implicitWidth + 28)
    implicitHeight: 30
    radius: Theme.radiusChip
    opacity: enabled ? 1.0 : 0.45
    color: button.primary
           ? (enabled ? (btnHover.hovered ? Theme.accentHi : Theme.accent) : Theme.overlay10)
           : (btnHover.hovered ? Theme.overlay14 : Theme.overlay0A)
    border.width: button.primary ? 0 : 1
    border.color: button.danger ? "#66FF6B63" : Theme.border

    Behavior on opacity { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

    HoverHandler { id: btnHover }

    Text {
        id: label
        anchors.centerIn: parent
        text: button.text
        color: button.primary ? Theme.white
                              : (button.danger ? "#FF6B63" : Theme.textSecondary)
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSm
    }

    MouseArea {
        anchors.fill: parent
        enabled: button.enabled
        cursorShape: button.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: button.clicked()
    }
}
