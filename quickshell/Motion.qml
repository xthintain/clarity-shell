// Motion.qml — Clarity Shell v4.2 motion tokens (singleton).
pragma Singleton
import QtQuick

QtObject {
    readonly property int animFast:  120
    readonly property int animMed:   190
    readonly property int animSlow:  280
    readonly property int easeType:  Easing.OutCubic
    readonly property int easeBack:  Easing.OutBack

    readonly property real scaleHover: 1.09
    readonly property real scalePress: 0.91
    readonly property real hoverLift:  -2.0
}
