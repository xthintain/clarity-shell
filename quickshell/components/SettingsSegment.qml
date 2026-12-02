// SettingsSegment.qml — macOS-style segmented control (network method picker).
import QtQuick
import QtQuick.Layouts
import ".."

Rectangle {
    id: seg

    // [{ key: "auto", label: "自动" }, ...]
    property var options: []
    property string value: ""

    signal picked(string key)

    implicitHeight: 30
    radius: Theme.radiusPill
    color: Theme.overlay0A
    border.width: 1
    border.color: Theme.border

    RowLayout {
        anchors { fill: parent; margins: 3 }
        spacing: 2

        Repeater {
            model: seg.options
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusSmall
                color: seg.value === modelData.key
                       ? Theme.accent
                       : (segHover.hovered ? Theme.overlay12 : "transparent")

                HoverHandler { id: segHover }

                Text {
                    anchors.centerIn: parent
                    text: modelData.label
                    color: seg.value === modelData.key ? Theme.white : Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: seg.picked(modelData.key)
                }
            }
        }
    }
}
