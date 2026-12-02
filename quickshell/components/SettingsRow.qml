// SettingsRow.qml — macOS-style settings row: title (+ optional subtitle) on
// the left; a value label, chevron and/or switch on the right.
import QtQuick
import ".."

Item {
    id: row

    property string title: ""
    property string subtitle: ""
    property bool monoTitle: false
    property string valueText: ""
    property bool chevron: false
    property bool clickable: false
    property bool hasSwitch: false
    property bool switchOn: false
    property bool divider: false

    signal clicked()
    signal switchToggled(bool value)

    implicitHeight: row.subtitle !== "" ? 54 : 42
    implicitWidth: 320

    Rectangle {
        anchors.fill: parent
        color: row.clickable && rowHover.hovered ? Theme.overlay10 : "transparent"
    }

    Column {
        anchors {
            left: parent.left
            leftMargin: 14
            right: rightBlock.left
            rightMargin: 12
            verticalCenter: parent.verticalCenter
        }
        spacing: 2

        Text {
            width: parent.width
            text: row.title
            color: Theme.textPrimary
            font.family: row.monoTitle ? Theme.monoFamily : Theme.fontFamily
            font.pixelSize: Theme.fontLg
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            visible: row.subtitle !== ""
            text: row.subtitle
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontXs
            elide: Text.ElideRight
        }
    }

    Row {
        id: rightBlock
        anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: row.valueText !== ""
            text: row.valueText
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
            elide: Text.ElideRight
            width: Math.min(implicitWidth, 250)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: row.chevron
            text: "›"
            color: Theme.textMuted
            font.pixelSize: Theme.fontXl
            font.weight: Font.Light
        }

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            visible: row.hasSwitch
            width: 40
            height: 22
            radius: 11
            color: row.switchOn ? Theme.accent : Theme.track22
            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

            Rectangle {
                width: 16
                height: 16
                radius: 8
                y: 3
                x: row.switchOn ? parent.width - width - 3 : 3
                color: Theme.white
                Behavior on x { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: row.switchToggled(!row.switchOn)
            }
        }
    }

    HoverHandler { id: rowHover }

    MouseArea {
        anchors.fill: parent
        enabled: row.clickable && !row.hasSwitch
        cursorShape: row.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: row.clicked()
    }

    Rectangle {
        visible: row.divider
        anchors { left: parent.left; leftMargin: 14; right: parent.right; bottom: parent.bottom }
        height: 1
        color: Theme.separator
    }
}
