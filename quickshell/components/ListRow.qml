// ListRow.qml — one selectable row: icon + title + subtitle + trailing slot.
// Used by notification history, wifi list, bluetooth devices, clipboard items.
import QtQuick
import QtQuick.Layouts
import ".."

Rectangle {
    id: root

    property string iconSource: ""
    property string title: ""
    property string subtitle: ""
    property bool selected: false
    property int rowHeight: 44

    default property alias trailing: slot.data

    signal clicked()

    implicitHeight: root.rowHeight
    implicitWidth: parent ? parent.width : 240
    radius: Theme.radiusButton
    color: root.selected ? Theme.glassHover
                         : (hover.hovered ? Theme.overlay14 : "transparent")

    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

    HoverHandler { id: hover }

    RowLayout {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        anchors.right: slot.left
        anchors.leftMargin: Theme.spaceSm
        anchors.rightMargin: slot.width > 0 ? Theme.spaceSm : 0
        spacing: Theme.spaceMd

        Image {
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: 20
            Layout.preferredHeight: 20
            sourceSize.width: 40; sourceSize.height: 40
            fillMode: Image.PreserveAspectFit
            visible: root.iconSource !== ""
            source: root.iconSource
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 1

            Text {
                Layout.fillWidth: true
                text: root.title
                color: Theme.textPrimary
                font.pixelSize: Theme.fontMd
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                text: root.subtitle
                visible: root.subtitle !== ""
                color: Theme.textMuted
                font.pixelSize: Theme.fontXs
                elide: Text.ElideRight
            }
        }
    }

    Item {
        id: slot
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        anchors.rightMargin: Theme.spaceSm
        height: parent.height
        width: childrenRect.width
    }

    MouseArea {
        z: -1
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
