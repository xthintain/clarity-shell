// SettingsSlider.qml — caption + value on top, SliderRow track below.
import QtQuick
import QtQuick.Layouts
import ".."
import "."

Item {
    id: root

    property string title: ""
    property string valueLabel: ""
    property real value: 0

    signal moved(real value)

    implicitHeight: 60
    implicitWidth: 320

    // Mirror the external value into the slider, but never while the user is
    // dragging and never before the debounced commit has been delivered.
    // (A `Binding { when: !dragging }` loses the value: release re-enables it
    // before SliderRow's 180ms commit fires, snapping the thumb back.)
    function syncFromExternal() {
        if (!inner.dragging)
            inner.value = root.value;
    }

    onValueChanged: root.syncFromExternal()
    Component.onCompleted: root.syncFromExternal()

    ColumnLayout {
        anchors { fill: parent; leftMargin: 14; rightMargin: 14; topMargin: 8; bottomMargin: 8 }
        spacing: 4

        RowLayout {
            Layout.fillWidth: true

            Text {
                Layout.fillWidth: true
                text: root.title
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
            }

            Text {
                text: root.valueLabel
                color: Theme.textMuted
                font.family: Theme.monoFamily
                font.pixelSize: Theme.fontXs
            }
        }

        SliderRow {
            id: inner
            Layout.fillWidth: true
            onCommit: function (v) { root.moved(v) }
        }
    }
}
