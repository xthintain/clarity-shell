// SectionHeader.qml — small uppercase section label used inside panels.
import QtQuick
import ".."

Text {
    id: root

    property string section: ""

    text: root.section.toUpperCase()
    color: Theme.textMuted
    font.pixelSize: Theme.fontXs
    font.letterSpacing: 0.6
    font.weight: Font.Medium
}
