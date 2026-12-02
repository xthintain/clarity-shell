// SettingsField.qml — label + inline text field inside a SettingsGroup.
// Used by the network adapter editor for IP addresses, masks, routers and DNS.
// The text is mirrored from `value` explicitly (no binding): a TextInput user
// edit breaks a text binding, so external loads must push the new value.
import QtQuick
import QtQuick.Layouts
import ".."

RowLayout {
    id: field

    property string label: ""
    property string value: ""
    property string placeholder: ""
    property bool mono: false
    property bool invalid: false
    property bool secret: false
    property int labelWidth: 168

    signal valueEdited(string value)

    Layout.fillWidth: true
    Layout.leftMargin: 14
    Layout.rightMargin: 14
    Layout.preferredHeight: 38
    spacing: 10

    function sync() {
        if (input.text !== field.value)
            input.text = field.value;
    }

    onValueChanged: sync()
    Component.onCompleted: sync()

    Text {
        Layout.preferredWidth: field.labelWidth
        Layout.alignment: Qt.AlignVCenter
        text: field.label
        color: Theme.textPrimary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontLg
        elide: Text.ElideRight
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        Layout.preferredHeight: 28
        radius: Theme.radiusChip
        color: Theme.overlay0A
        border.width: 1
        border.color: field.invalid ? "#FF6B63"
                      : (input.activeFocus ? Theme.borderHover : Theme.border)

        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 9; rightMargin: 9 }
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.textPrimary
            font.family: field.mono ? Theme.monoFamily : Theme.fontFamily
            font.pixelSize: Theme.fontSm
            selectByMouse: true
            clip: true
            echoMode: field.secret ? TextInput.Password : TextInput.Normal

            onTextChanged: {
                if (text !== field.value)
                    field.valueEdited(text);
            }
            Keys.onEscapePressed: {
                input.text = field.value;
                input.focus = false;
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: input.text === ""
                text: field.placeholder
                color: Theme.textMuted
                font.family: field.mono ? Theme.monoFamily : Theme.fontFamily
                font.pixelSize: Theme.fontSm
            }
        }
    }
}
