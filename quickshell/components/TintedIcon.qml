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
        sourceSize.width: Math.max(24, Math.ceil(root.width * 2))
        sourceSize.height: Math.max(24, Math.ceil(root.height * 2))
        fillMode: Image.PreserveAspectFit
        visible: false
    }

    MultiEffect {
        anchors.fill: sourceImage
        source: sourceImage
        // Lift dark symbolic SVG strokes (#2e3436) to full white before
        // colorization multiplies by luma, so every theme tint renders at full
        // target brightness (crisp white on Dark, exact ink on Light/Warm).
        brightness: 1.0
        colorization: 1.0
        colorizationColor: root.tint
    }
}
