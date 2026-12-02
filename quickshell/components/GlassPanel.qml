// GlassPanel.qml — Liquid Obsidian frosted glass surface with soft vertical depth
// gradient, inner rim ring, and feathered top specular highlight.
import QtQuick
import ".."

Rectangle {
    id: root

    property bool showHighlight: true
    property bool raised: true
    property int panelRadius: Theme.radiusPopover
    property color panelColor: root.raised ? Theme.glassRaised : Theme.glass
    property color topColor: root.raised ? Theme.glassRaisedTop : Theme.glassTop
    property color bottomColor: root.raised ? Theme.glassRaisedBottom : Theme.glassBottom

    radius: root.panelRadius
    color: root.panelColor
    border.width: 1
    border.color: root.raised ? Theme.borderStrong : Theme.border

    gradient: Gradient {
        GradientStop { position: 0.0; color: root.topColor }
        GradientStop { position: 1.0; color: root.bottomColor }
    }

    // Subtle inner rim ring for crisp macOS glass depth
    Rectangle {
        anchors { fill: parent; margins: 1 }
        radius: Math.max(0, root.panelRadius - 1)
        color: "transparent"
        border.width: 1
        border.color: Theme.innerRim
    }

    // Feathered 1px top specular highlight (fades smoothly into rounded corners)
    Rectangle {
        visible: root.showHighlight
        anchors {
            top: parent.top
            topMargin: 1
            left: parent.left
            right: parent.right
            leftMargin: root.panelRadius
            rightMargin: root.panelRadius
        }
        height: 1
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0;  color: Theme.specularEdge }
            GradientStop { position: 0.25; color: Theme.specularMid }
            GradientStop { position: 0.75; color: Theme.specularMid }
            GradientStop { position: 1.0;  color: Theme.specularEdge }
        }
    }
}
