// LockScreen.qml — self-drawn session lock (replaces hyprlock).
// WlSessionLock takes the ext-session-lock protocol lock; the surface component
// is instantiated once per screen. PAM conversation lives in LockState.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

WlSessionLock {
    id: lockRoot

    locked: LockState.locked

    // WlSessionLock is a Reloadable: a stable reloadableId keeps the lock
    // object (and therefore the locked surface) alive across soft reloads
    // instead of tearing it down and re-requesting the protocol object.
    reloadableId: "clarity-lock"

    // WlSessionLock's default property IS `surface`, so a Binding sibling would
    // compete with the surface component. Report the protocol-level state from
    // the signals instead, which also keeps it correct across reloads.
    onSecureChanged: LockState.secure = lockRoot.secure
    onLockedChanged: {
        LockState.secure = lockRoot.secure;
        if (!lockRoot.locked && LockState.locked)
            LockState.unlock();
    }

    surface: Component {
        WlSessionLockSurface {
            id: surface
            color: Theme.lockSurface

            // Blurred wallpaper stand-in: a dark gradient wash, no live capture
            // (a screencopy of the locked surface would be recursive).
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.lockTop }
                    GradientStop { position: 0.55; color: Theme.lockMid }
                    GradientStop { position: 1.0; color: Theme.lockBottom }
                }
            }

            // Soft radial accent so the surface is not flat black.
            Rectangle {
                anchors.centerIn: parent
                width: Math.min(surface.width, 900)
                height: width
                radius: width / 2
                color: Theme.accentGlow
                opacity: 0.5
            }

            ColumnLayout {
                anchors.centerIn: parent
                spacing: Theme.spaceXl

                // ---- clock ----------------------------------------------------
                ColumnLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: Theme.spaceXs

                    Text {
                        id: timeText
                        Layout.alignment: Qt.AlignHCenter
                        text: Qt.formatTime(new Date(), ShellState.use24h ? "HH:mm" : "h:mm AP")
                        color: Theme.textPrimary
                        font.pixelSize: 76
                        font.weight: Font.Light

                        Timer {
                            interval: 5000
                            running: LockState.locked
                            repeat: true
                            triggeredOnStart: true
                            onTriggered: {
                                var now = new Date();
                                timeText.text = Qt.formatTime(now, ShellState.use24h ? "HH:mm" : "h:mm AP");
                                dateText.text = Qt.formatDate(now, "dddd, d MMMM");
                            }
                        }
                    }

                    Text {
                        id: dateText
                        Layout.alignment: Qt.AlignHCenter
                        text: Qt.formatDate(new Date(), "dddd, d MMMM")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontXl
                    }
                }

                // ---- password -------------------------------------------------
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 300
                    height: 44
                    radius: Theme.radiusButton
                    color: Theme.fieldDark
                    border.width: 1
                    border.color: pw.activeFocus ? Theme.borderHover : Theme.border

                    Behavior on border.color {
                        ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                    }

                    // Shake on a failed attempt without revealing the reason.
                    SequentialAnimation {
                        id: shakeAnim
                        running: false
                        NumberAnimation { target: pwBox; property: "x"; to: pwBox.x - 8; duration: 50 }
                        NumberAnimation { target: pwBox; property: "x"; to: pwBox.x + 8; duration: 50 }
                        NumberAnimation { target: pwBox; property: "x"; to: pwBox.x - 5; duration: 50 }
                        NumberAnimation { target: pwBox; property: "x"; to: pwBox.x + 5; duration: 50 }
                        NumberAnimation { target: pwBox; property: "x"; to: pwBox.x; duration: 50 }
                    }

                    Connections {
                        target: LockState
                        function onShakeChanged() {
                            if (LockState.shake)
                                shakeAnim.restart();
                        }
                    }

                    RowLayout {
                        id: pwBox
                        anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                        spacing: Theme.spaceSm

                        Image {
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                            sourceSize.width: 28; sourceSize.height: 28
                            fillMode: Image.PreserveAspectFit
                            opacity: 0.6
                            source: Theme.themedIcon("system-lock-screen-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/status/system-lock-screen-symbolic.svg")
                        }

                        TextInput {
                            id: pw
                            Layout.fillWidth: true
                            color: Theme.textPrimary
                            font.pixelSize: Theme.fontXl
                            echoMode: TextInput.Password
                            selectionColor: Theme.accentSoft
                            selectedTextColor: Theme.textPrimary
                            clip: true
                            focus: !LockState.coolingDown
                            // Forced stay: after 3 failures the field is refused
                            // for LockState.cooldownSeconds, so the user cannot
                            // keep hammering PAM.
                            enabled: !LockState.coolingDown
                            opacity: LockState.coolingDown ? 0.45 : 1.0
                            text: LockState.password

                            Behavior on opacity {
                                NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                            }

                            onTextChanged: LockState.password = text

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: pw.text === ""
                                text: "Password"
                                color: Theme.textMuted
                                font.pixelSize: Theme.fontXl
                            }

                            Keys.onReturnPressed: LockState.submit()
                            Keys.onEnterPressed: LockState.submit()
                            Keys.onEscapePressed: LockState.password = ""
                        }
                    }
                }

                // ---- status ---------------------------------------------------
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredHeight: 16
                    text: LockState.statusText
                    color: (LockState.failedAttempts > 0 || LockState.coolingDown
                            || LockState.lastResult === "cooldown")
                           ? Theme.danger : Theme.textMuted
                    font.pixelSize: Theme.fontMd
                    opacity: text === "" ? 0 : 1

                    Behavior on opacity {
                        NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: LockState.coolingDown
                          ? "Locked for " + LockState.cooldownLeft + "s after 3 failed attempts"
                          : "Return to unlock"
                    color: LockState.coolingDown ? Theme.danger : Theme.textMuted
                    font.pixelSize: Theme.fontXs
                    opacity: 0.55
                }
            }

            // Re-focus the field whenever the surface appears or auth resets.
            Connections {
                target: LockState
                function onLockedChanged() {
                    if (LockState.locked)
                        pw.forceActiveFocus();
                }
                function onAuthenticatingChanged() {
                    if (!LockState.authenticating && !LockState.coolingDown)
                        pw.forceActiveFocus();
                }
                function onCoolingDownChanged() {
                    if (!LockState.coolingDown)
                        pw.forceActiveFocus();
                }
            }

            Component.onCompleted: pw.forceActiveFocus()
        }
    }
}
