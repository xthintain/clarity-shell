// SliderRow.qml — macOS Control Center 26px tactile pill slider with debounced commit.
// Keeps 100% identical property/signal API for AudioPanel, PowerPanel & ControlCenter.
import QtQuick
import ".."

Item {
    id: root

    property string label: ""
    property string iconSource: ""
    property real value: 0.5          // 0.0 .. 1.0
    property int debounceMs: 180
    property bool dragging: false
    property bool muted: false
    property color fillColor: Theme.accent

    signal commit(real value)

    implicitHeight: root.label !== "" ? 46 : 28
    implicitWidth: parent ? parent.width : 280

    readonly property real clampedValue: Math.max(0, Math.min(1, root.value))

    Timer {
        id: debounce
        interval: root.debounceMs
        repeat: false
        onTriggered: root.commit(root.clampedValue)
    }

    // Optional label + right-aligned tabular percentage header
    Item {
        visible: root.label !== ""
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: 16

        Text {
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            text: root.label
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
            font.weight: Font.Medium
        }

        Text {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            text: root.muted ? "Muted" : Math.round(root.clampedValue * 100) + "%"
            color: Theme.textMuted
            font.family: Theme.monoFamily
            font.pixelSize: Theme.fontXs
        }
    }

    // 26px macOS pill track
    Rectangle {
        id: trackArea
        anchors {
            bottom: parent.bottom
            left: parent.left
            right: parent.right
        }
        height: 26
        radius: 13
        color: Theme.track22
        border.width: 1
        border.color: trackHover.hovered || root.dragging ? Theme.borderStrong : Theme.border
        clip: true

        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
        HoverHandler { id: trackHover }

        // Active filled pill bar (keeps min width=26 so thumb stays nested cleanly)
        Rectangle {
            id: fillBar
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: Math.max(26, parent.width * root.clampedValue)
            radius: 13
            color: root.muted ? Theme.textMuted : root.fillColor
            opacity: root.muted ? 0.55 : 0.95

            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
            Behavior on opacity { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
        }

        // Left-end embedded icon inside the pill
        Image {
            anchors { left: parent.left; leftMargin: 7; verticalCenter: parent.verticalCenter }
            width: 13; height: 13
            sourceSize.width: 26; sourceSize.height: 26
            fillMode: Image.PreserveAspectFit
            smooth: true
            visible: root.iconSource !== ""
            opacity: root.muted ? 0.55 : 0.92
            source: root.iconSource
        }

        // Floating tactile knob at right edge of fillBar
        Rectangle {
            id: handle
            width: 20; height: 20
            radius: 10
            anchors.verticalCenter: parent.verticalCenter
            x: Math.max(3, Math.min(trackArea.width - width - 3, fillBar.width - width - 3))
            color: Theme.white
            opacity: root.muted ? 0.65 : 1.0
            scale: root.dragging ? 1.06 : 1.0

            Behavior on scale { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
            Behavior on opacity { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: function (m) {
                root.dragging = true;
                root.value = Math.max(0, Math.min(1, m.x / Math.max(1, trackArea.width)));
            }
            onPositionChanged: function (m) {
                if (pressed)
                    root.value = Math.max(0, Math.min(1, m.x / Math.max(1, trackArea.width)));
            }
            onReleased: {
                root.dragging = false;
                debounce.restart();
            }
        }
    }
}
