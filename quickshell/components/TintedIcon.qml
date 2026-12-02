// TintedIcon.qml — a symbolic icon recoloured to one flat tint.
// Used for the white glyphs on the Settings sidebar's coloured tiles.
import QtQuick
import QtQuick.Effects

Item {
    id: root

    property string source: ""
    property color tint: "white"

    Image {
        id: sourceImage
        anchors.fill: parent
        source: root.source
        sourceSize.width: 64
        sourceSize.height: 64
        fillMode: Image.PreserveAspectFit
        visible: false
    }

    MultiEffect {
        anchors.fill: sourceImage
        source: sourceImage
        colorization: 1.0
        colorizationColor: root.tint
    }
}
