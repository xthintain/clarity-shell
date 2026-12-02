// ToggleRow.qml — self-drawn switch row (label + animated track).
// Deliberately avoids QtQuick.Controls.Switch so the look matches the panels.
import QtQuick
import ".."

Item {
    id: root

    property string label: ""
    property bool checked: false
    property string iconSource: ""
    property int rowHeight: 34

    signal toggled(bool value)

    implicitHeight: root.rowHeight
    implicitWidth: parent ? parent.width : 240

    Row {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        spacing: Theme.spaceSm

        Image {
            anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16
            sourceSize.width: 32; sourceSize.height: 32
            fillMode: Image.PreserveAspectFit
            visible: root.iconSource !== ""
            source: root.iconSource
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: Theme.textSecondary
            font.pixelSize: Theme.fontMd
        }
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        width: 40; height: 22
        radius: 11
        color: root.checked ? Theme.accent : Theme.track22

        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

        Rectangle {
            id: knob
            width: 16; height: 16
            radius: 8
            y: 3
            x: root.checked ? track.width - width - 3 : 3
            color: Theme.white

            Behavior on x { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.checked = !root.checked;
                root.toggled(root.checked);
            }
        }
    }
}
