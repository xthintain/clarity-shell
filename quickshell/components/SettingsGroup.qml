// SettingsGroup.qml — rounded card that groups SettingsRow items, matching
// the card-style groups in macOS System Settings.
import QtQuick
import QtQuick.Layouts
import ".."

Rectangle {
    id: group

    default property alias content: groupCol.data

    Layout.fillWidth: true
    implicitWidth: 320
    implicitHeight: groupCol.implicitHeight + 8
    radius: 10
    color: Theme.glassRaised
    border.width: 1
    border.color: Theme.border

    ColumnLayout {
        id: groupCol
        anchors { fill: parent; margins: 4 }
        spacing: 0
    }
}
