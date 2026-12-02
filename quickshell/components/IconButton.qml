// IconButton.qml — square icon button with hover/press feedback.
// No QtQuick.Controls: Rectangle + Image + MouseArea + HoverHandler only.
import QtQuick
import ".."

Rectangle {
    id: root

    property string iconSource: ""
    property int buttonSize: Theme.dockIcon
    property int iconSize: 20
    property int buttonRadius: Theme.radiusButton
    property bool active: false

    signal clicked()

    width: root.buttonSize
    height: root.buttonSize
    radius: root.buttonRadius
    color: root.active ? Theme.glassHover
                       : (hover.hovered ? Theme.glassHover : Theme.glassIdle)
    // Unified hover/press feedback: every IconButton in the shell uses the
    // same Motion tokens, so hover feels identical in dock, panels and rows.
    scale: area.pressed ? Motion.scalePress
                        : (hover.hovered ? Motion.scaleHover : 1.0)

    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
    Behavior on scale { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

    HoverHandler { id: hover }

    Image {
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize
        sourceSize.width: root.iconSize * 2
        sourceSize.height: root.iconSize * 2
        fillMode: Image.PreserveAspectFit
        smooth: true
        source: root.iconSource
    }

    MouseArea {
        id: area
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
