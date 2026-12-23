// LockScreen.qml — self-drawn session lock & boot login screen (replaces hyprlock).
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
            console.warn("LockScreen: compositor dropped ext-session-lock while LockState.locked is true");
    }

    surface: Component {
        WlSessionLockSurface {
            id: surface
            color: Theme.lockSurface

            // Pending power action requiring a second click within 4s.
            property string pendingPowerAction: ""

            Timer {
                id: powerConfirmReset
                interval: 4000
                repeat: false
                onTriggered: surface.pendingPowerAction = ""
            }

            // Re-assert keyboard focus briefly after surface creation so cold
            // boot Wayland seat focus always lands in the password box.
            Timer {
                id: bootFocusTimer
                interval: 120
                repeat: false
                onTriggered: {
                    if (LockState.locked && !LockState.coolingDown)
                        pw.forceActiveFocus();
                }
            }

            function triggerPowerAction(action) {
                if (surface.pendingPowerAction !== action) {
                    surface.pendingPowerAction = action;
                    powerConfirmReset.restart();
                    return;
                }
                surface.pendingPowerAction = "";
                powerConfirmReset.stop();
                if (action === "suspend")
                    SessionState.suspend();
                else if (action === "reboot")
                    SessionState.reboot();
                else if (action === "poweroff")
                    SessionState.poweroff();
            }

            // Blurred wallpaper stand-in: a calm theme-synced gradient wash, no
            // live screencopy (capturing the locked surface would be recursive).
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.lockTop }
                    GradientStop { position: 0.55; color: Theme.lockMid }
                    GradientStop { position: 1.0; color: Theme.lockBottom }
                }
            }

            // Soft radial accent so the surface is not flat.
            Rectangle {
                anchors.centerIn: parent
                width: Math.min(surface.width, 900)
                height: width
                radius: width / 2
                color: Theme.accentGlow
                opacity: 0.5
            }

            // Clicking anywhere on the backdrop focuses the password box and
            // cancels any pending power confirmation.
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    surface.pendingPowerAction = "";
                    powerConfirmReset.stop();
                    if (!LockState.coolingDown)
                        pw.forceActiveFocus();
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                spacing: Theme.spaceLg

                // ---- clock ----------------------------------------------------
                ColumnLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: Theme.spaceXs

                    Text {
                        id: timeText
                        Layout.alignment: Qt.AlignHCenter
                        text: Qt.formatTime(new Date(), ShellState.use24h ? "HH:mm" : "h:mm AP")
                        color: Theme.textPrimary
                        font.pixelSize: 78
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

                // ---- user identity --------------------------------------------
                ColumnLayout {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: Theme.spaceSm
                    spacing: Theme.spaceSm

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        width: 56
                        height: 56
                        radius: 28
                        color: Theme.accentTile
                        border.width: 1
                        border.color: Theme.accentBorder

                        Text {
                            anchors.centerIn: parent
                            text: (LockState.userName && LockState.userName.length > 0)
                                  ? LockState.userName.charAt(0).toUpperCase()
                                  : "U"
                            color: Theme.accent
                            font.pixelSize: 24
                            font.weight: Font.DemiBold
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: LockState.userName || "User"
                        color: Theme.textPrimary
                        font.pixelSize: Theme.fontXl
                        font.weight: Font.DemiBold
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: LockState.bootLogin ? "开机登录校验 · 请输入系统密码" : "会话已锁定"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontSm
                        opacity: 0.85
                    }
                }

                // ---- password -------------------------------------------------
                Rectangle {
                    id: pwCard
                    Layout.alignment: Qt.AlignHCenter
                    width: 316
                    height: 46
                    radius: Theme.radiusButton
                    color: Theme.fieldDark
                    border.width: 1
                    border.color: pw.activeFocus ? Theme.accentBorder : Theme.border

                    transform: Translate { id: shakeTx; x: 0 }

                    Behavior on border.color {
                        ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                    }

                    // Shake on a failed attempt without revealing the reason.
                    SequentialAnimation {
                        id: shakeAnim
                        running: false
                        NumberAnimation { target: shakeTx; property: "x"; to: -9; duration: 45 }
                        NumberAnimation { target: shakeTx; property: "x"; to: 9; duration: 45 }
                        NumberAnimation { target: shakeTx; property: "x"; to: -6; duration: 45 }
                        NumberAnimation { target: shakeTx; property: "x"; to: 6; duration: 45 }
                        NumberAnimation { target: shakeTx; property: "x"; to: 0; duration: 45 }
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
                        anchors { fill: parent; leftMargin: 14; rightMargin: 8 }
                        spacing: Theme.spaceSm

                        TintedIcon {
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                            opacity: 0.72
                            tint: Theme.textPrimary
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

                            Behavior on opacity {
                                NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                            }

                            Component.onCompleted: {
                                if (LockState.password !== "")
                                    pw.text = LockState.password;
                            }

                            onTextChanged: {
                                if (LockState.password !== text)
                                    LockState.password = text;
                            }

                            Connections {
                                target: LockState
                                function onPasswordChanged() {
                                    if (pw.text !== LockState.password)
                                        pw.text = LockState.password;
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: pw.text === ""
                                text: LockState.bootLogin ? "输入密码登录" : "输入密码解锁"
                                color: Theme.textMuted
                                font.pixelSize: Theme.fontLg
                            }

                            Keys.onReturnPressed: LockState.submit()
                            Keys.onEnterPressed: LockState.submit()
                            Keys.onEscapePressed: {
                                LockState.password = "";
                                surface.pendingPowerAction = "";
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            radius: 15
                            color: LockState.canSubmit
                                   ? (submitMouse.containsMouse ? Theme.accent : Theme.accentTile)
                                   : "transparent"
                            border.width: LockState.canSubmit ? 1 : 0
                            border.color: Theme.accentBorder
                            opacity: LockState.canSubmit ? 1.0 : 0.35

                            Text {
                                anchors.centerIn: parent
                                text: LockState.authenticating ? "…" : "→"
                                color: (LockState.canSubmit && submitMouse.containsMouse)
                                       ? Theme.white : Theme.textPrimary
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: submitMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: LockState.canSubmit
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: LockState.submit()
                            }
                        }
                    }
                }

                // ---- status ---------------------------------------------------
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredHeight: 18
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
                          ? "连续失败 3 次，请等待 " + LockState.cooldownLeft + " 秒后重试"
                          : (LockState.bootLogin ? "按 Enter 键登录桌面" : "按 Enter 键解锁")
                    color: LockState.coolingDown ? Theme.danger : Theme.textMuted
                    font.pixelSize: Theme.fontXs
                    opacity: 0.65
                }
            }

            // ---- bottom power bar (essential when used as boot login screen) -
            RowLayout {
                anchors {
                    bottom: parent.bottom
                    bottomMargin: 36
                    horizontalCenter: parent.horizontalCenter
                }
                spacing: Theme.spaceMd

                Repeater {
                    model: [
                        { key: "suspend",  label: "挂起", confirm: "确认挂起?", icon: "media-playback-pause-symbolic", danger: false },
                        { key: "reboot",   label: "重启", confirm: "确认重启?", icon: "system-reboot-symbolic",        danger: false },
                        { key: "poweroff", label: "关机", confirm: "确认关机?", icon: "system-shutdown-symbolic",      danger: true  }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool isPending: surface.pendingPowerAction === modelData.key
                        implicitWidth: btnRow.implicitWidth + 24
                        implicitHeight: 34
                        radius: 17
                        color: isPending
                               ? (modelData.danger ? Theme.dangerTint : Theme.accentTile)
                               : (btnHover.hovered ? Theme.cardHover : Theme.cardSurface)
                        border.width: 1
                        border.color: isPending
                                      ? (modelData.danger ? Theme.dangerBorder : Theme.accentBorder)
                                      : Theme.border

                        Behavior on color {
                            ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType }
                        }

                        HoverHandler { id: btnHover }

                        RowLayout {
                            id: btnRow
                            anchors.centerIn: parent
                            spacing: 6

                            TintedIcon {
                                Layout.preferredWidth: 14
                                Layout.preferredHeight: 14
                                opacity: isPending ? 1.0 : 0.85
                                tint: isPending
                                      ? (modelData.danger ? Theme.danger : Theme.accent)
                                      : Theme.textPrimary
                                source: Theme.themedIcon(modelData.icon,
                                        "/usr/share/icons/Adwaita/symbolic/actions/" + modelData.icon + ".svg")
                            }

                            Text {
                                text: isPending ? modelData.confirm : modelData.label
                                color: isPending
                                       ? (modelData.danger ? Theme.danger : Theme.accent)
                                       : Theme.textPrimary
                                font.pixelSize: Theme.fontSm
                                font.weight: isPending ? Font.DemiBold : Font.Normal
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: surface.triggerPowerAction(modelData.key)
                        }
                    }
                }
            }

            // Re-focus the field whenever the surface appears or auth resets.
            Connections {
                target: LockState
                function onLockedChanged() {
                    if (LockState.locked) {
                        pw.forceActiveFocus();
                        bootFocusTimer.restart();
                    }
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

            Component.onCompleted: {
                pw.forceActiveFocus();
                bootFocusTimer.restart();
            }
        }
    }
}
