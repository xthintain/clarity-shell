// NetworkPanel.qml — WiFi + Bluetooth control (replaces nm-applet / blueman entry points).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import ".."
import "../components"

PanelWindow {
    id: panel

    screen: ShellState.popoverScreen
    visible: ShellState.networkOpen
    WlrLayershell.namespace: "clarity-network"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    // Same anchor as the Control Center: clicking the Wi-Fi/Bluetooth tile
    // swaps the control center for this panel in place, instead of throwing it
    // into the opposite (bottom-left) corner of the screen.
    readonly property real screenH: panel.screen ? panel.screen.height : 1200
    anchors { bottom: true; right: true }
    margins { bottom: Theme.dockHeight + 16; right: 16 }
    implicitWidth: 380
    implicitHeight: Math.min(480, Math.max(280, panel.screenH - Theme.dockHeight - 32))
    color: "transparent"

    readonly property var networkList: NetState.networks()
    readonly property var deviceList: NetState.btDevices()

    // Pending password prompt: { ssid: "..." } or empty
    property string promptSsid: ""

    // Inline "join hidden network" form (SSID + optional password).
    property bool hiddenOpen: false

    // The scan list and the hidden-network form share one vertical slot, so
    // toggling the form never shifts the rows below it. The 132px floor keeps
    // the form's fields and hint fully visible when the scan finds few APs.
    readonly property real listSlotHeight: Math.max(132, Math.min(168, netCol.implicitHeight))

    // A layer surface with OnDemand keyboard focus never receives keys from
    // the compositor; the grab hands it the keyboard while either the hidden
    // network form or the password prompt is open (same pattern as ClipboardPanel).
    HyprlandFocusGrab {
        windows: [panel]
        active: panel.visible && (panel.hiddenOpen || panel.promptSsid !== "")
        onCleared: {
            panel.hiddenOpen = false;
            panel.promptSsid = "";
            pskField.text = "";
        }
    }

    onPromptSsidChanged: {
        if (promptSsid !== "")
            Qt.callLater(function () { pskField.forceActiveFocus(); });
    }

    onVisibleChanged: {
        if (!visible) {
            panel.promptSsid = "";
            panel.hiddenOpen = false;
            NetBus.wifiScan(false);
            if (NetState.hasBt && NetState.btDiscovering)
                NetBus.btScan(false);
            return;
        }
        // Scanning only while the panel is open keeps the radio quiet the rest
        // of the time. Also refresh NM liveness in case the daemon started late.
        NetState.probeNetworkManager();
        if (NetState.hasWifi && NetState.wifiEnabled)
            NetBus.wifiScan(true);
        if (NetState.hasBt && NetState.btEnabled)
            NetBus.btScan(true);
    }

    function close() {
        ShellState.networkOpen = false;
    }

    function submitHidden() {
        var ssid = String(hiddenSsidField.text || "").trim();
        if (ssid === "") {
            hiddenSsidField.forceActiveFocus();
            return;
        }
        NetBus.connectHidden(ssid, hiddenPskField.text);
        hiddenSsidField.text = "";
        hiddenPskField.text = "";
        panel.hiddenOpen = false;
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: {
            if (panel.promptSsid !== "")
                panel.promptSsid = "";
            else if (panel.hiddenOpen)
                panel.hiddenOpen = false;
            else
                panel.close();
        }
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassRaised
        showHighlight: false

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceSm

            // ---- header ------------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "Network" }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: mgrLbl.implicitWidth + 16
                    implicitHeight: 22
                    radius: Theme.radiusChip
                    color: mgrHover.hovered ? Theme.overlay24 : Theme.overlay0A
                    border.width: 1
                    border.color: Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: mgrHover }
                    Text {
                        id: mgrLbl
                        anchors.centerIn: parent
                        text: "连接管理"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            panel.close();
                            ShellState.launchNativeApp("clarity-network", []);
                        }
                    }
                }

                Rectangle {
                    width: 22; height: 22
                    radius: Theme.radiusChip
                    color: xHover.hovered ? Theme.overlay24 : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: xHover }
                    TintedIcon {
                        anchors.centerIn: parent
                        width: 10; height: 10
                        opacity: 0.8
                        tint: Theme.textPrimary
                        source: Theme.themedIcon("window-close-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.close()
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            // ---- wifi toggle -------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Image {
                    width: 16; height: 16
                    sourceSize.width: 32; sourceSize.height: 32
                    fillMode: Image.PreserveAspectFit
                    opacity: NetState.hasWifi ? 1.0 : 0.45
                    source: Theme.themedIcon(
                        (NetState.hasWifi && NetState.wifiEnabled)
                            ? "network-wireless-signal-excellent-symbolic"
                            : "network-wireless-offline-symbolic",
                        "/usr/share/icons/Adwaita/symbolic/status/network-wireless-signal-excellent-symbolic.svg")
                }

                Text {
                    Layout.fillWidth: true
                    text: !NetState.nmRunning ? "NetworkManager 未运行"
                          : (!NetState.hasWifi ? "No WiFi adapter"
                          : (NetState.wifiConnected ? ("WiFi: " + NetState.currentSsid())
                                                    : "WiFi"))
                    color: NetState.hasWifi ? Theme.textSecondary : Theme.textMuted
                    font.pixelSize: Theme.fontMd
                    elide: Text.ElideRight
                }

                Rectangle {
                    width: 40; height: 22; radius: 11
                    opacity: NetState.hasWifi ? 1.0 : 0.4
                    color: (NetState.hasWifi && NetState.wifiEnabled) ? Theme.accent : Theme.track22
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    Rectangle {
                        width: 16; height: 16; radius: 8; y: 3
                        x: (NetState.hasWifi && NetState.wifiEnabled) ? parent.width - width - 3 : 3
                        color: Theme.white
                        Behavior on x { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: NetState.hasWifi ? Qt.PointingHandCursor : Qt.ArrowCursor
                        enabled: NetState.hasWifi
                        onClicked: NetState.wifiEnabled ? NetBus.wifiOff() : NetBus.wifiOn()
                    }
                }
            }

            // ---- password prompt ---------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.spaceXs
                visible: panel.promptSsid !== ""
                spacing: Theme.spaceSm

                Rectangle {
                    Layout.fillWidth: true
                    height: 26
                    radius: Theme.radiusChip
                    color: Theme.overlay18
                    border.width: 1
                    border.color: pskField.activeFocus ? Theme.borderHover : Theme.border

                    TextInput {
                        id: pskField
                        anchors { fill: parent; leftMargin: Theme.spaceSm; rightMargin: Theme.spaceSm }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.textPrimary
                        font.pixelSize: Theme.fontSm
                        clip: true
                        selectByMouse: true
                        echoMode: TextInput.Password
                        focus: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pskField.text === ""
                            text: "Password for " + panel.promptSsid
                            color: Theme.textMuted
                            font.pixelSize: Theme.fontSm
                        }

                        onAccepted: {
                            if (pskField.text !== "") {
                                NetBus.connectPsk(panel.promptSsid, pskField.text);
                                pskField.text = "";
                                panel.promptSsid = "";
                            }
                        }
                        Keys.onEscapePressed: {
                            pskField.text = "";
                            panel.promptSsid = "";
                        }
                        // Clicking anywhere else must drop the dangling prompt
                        // row instead of leaving it armed.
                        onActiveFocusChanged: {
                            if (!activeFocus && panel.promptSsid !== "") {
                                text = "";
                                panel.promptSsid = "";
                            }
                        }
                    }
                }

                Rectangle {
                    width: 26; height: 26; radius: Theme.radiusChip
                    color: sendArea.pressed ? Theme.press33 : Theme.accentSoft
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    Image {
                        anchors.centerIn: parent
                        width: 12; height: 12
                        sourceSize.width: 24; sourceSize.height: 24
                        fillMode: Image.PreserveAspectFit
                        source: Theme.themedIcon("go-next-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/go-next-symbolic.svg")
                    }
                    MouseArea {
                        id: sendArea
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (pskField.text !== "") {
                                NetBus.connectPsk(panel.promptSsid, pskField.text);
                                pskField.text = "";
                                panel.promptSsid = "";
                            }
                        }
                    }
                }
            }

            // ---- hidden network form -----------------------------------------
            // Non-broadcasting APs never show up in the scan list, so they are
            // joined by SSID here (Windows "Hidden network" / macOS "Other…").
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: panel.listSlotHeight
                visible: panel.hiddenOpen
                spacing: Theme.spaceSm

                Rectangle {
                    Layout.fillWidth: true
                    height: 26
                    radius: Theme.radiusChip
                    color: Theme.overlay18
                    border.width: 1
                    border.color: hiddenSsidField.activeFocus ? Theme.borderHover : Theme.border

                    TextInput {
                        id: hiddenSsidField
                        anchors { fill: parent; leftMargin: Theme.spaceSm; rightMargin: Theme.spaceSm }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.textPrimary
                        font.pixelSize: Theme.fontSm
                        clip: true
                        selectByMouse: true
                        focus: panel.hiddenOpen

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: hiddenSsidField.text === ""
                            text: "Hidden network name (SSID)"
                            color: Theme.textMuted
                            font.pixelSize: Theme.fontSm
                        }

                        Keys.onDownPressed: hiddenPskField.forceActiveFocus()
                        onAccepted: hiddenPskField.forceActiveFocus()
                        Keys.onEscapePressed: panel.hiddenOpen = false
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spaceSm

                    Rectangle {
                        Layout.fillWidth: true
                        height: 26
                        radius: Theme.radiusChip
                        color: Theme.overlay18
                        border.width: 1
                        border.color: hiddenPskField.activeFocus ? Theme.borderHover : Theme.border

                        TextInput {
                            id: hiddenPskField
                            anchors { fill: parent; leftMargin: Theme.spaceSm; rightMargin: Theme.spaceSm }
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.pixelSize: Theme.fontSm
                            clip: true
                            selectByMouse: true
                            echoMode: TextInput.Password

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: hiddenPskField.text === ""
                                text: "Password (leave empty for open)"
                                color: Theme.textMuted
                                font.pixelSize: Theme.fontSm
                            }

                            Keys.onUpPressed: hiddenSsidField.forceActiveFocus()
                            onAccepted: panel.submitHidden()
                            Keys.onEscapePressed: panel.hiddenOpen = false
                        }
                    }

                    Rectangle {
                        width: 26; height: 26; radius: Theme.radiusChip
                        color: hiddenSendArea.pressed ? Theme.press33 : Theme.accentSoft
                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Image {
                            anchors.centerIn: parent
                            width: 12; height: 12
                            sourceSize.width: 24; sourceSize.height: 24
                            fillMode: Image.PreserveAspectFit
                            source: Theme.themedIcon("go-next-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/actions/go-next-symbolic.svg")
                        }
                        MouseArea {
                            id: hiddenSendArea
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.submitHidden()
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spaceXs
                    text: "Joins a network that does not broadcast its name. "
                          + "Press Enter to move between the fields and to join."
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                    wrapMode: Text.Wrap
                }

                Item { Layout.fillHeight: true }
            }

            // ---- WiFi network list -------------------------------------------
            Flickable {
                Layout.fillWidth: true
                Layout.preferredHeight: panel.listSlotHeight
                visible: NetState.hasWifi && NetState.wifiEnabled && !panel.hiddenOpen
                clip: true
                contentWidth: width
                contentHeight: netCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: netCol
                    width: parent.width
                    spacing: 2

                    Repeater {
                        model: panel.networkList

                        ListRow {
                            Layout.fillWidth: true
                            rowHeight: 34
                            iconSource: Theme.themedIcon(modelData.icon,
                                    "/usr/share/icons/Adwaita/symbolic/status/network-wireless-signal-good-symbolic.svg")
                            title: modelData.name
                            subtitle: modelData.connected ? "connected"
                                    : (modelData.secured ? "secured" : "open")
                            selected: modelData.connected
                            onClicked: {
                                panel.hiddenOpen = false;
                                if (modelData.connected)
                                    NetBus.disconnectWifi();
                                else if (modelData.known)
                                    NetBus.connect(modelData.name);
                                else if (modelData.secured) {
                                    panel.promptSsid = modelData.name;
                                    pskField.forceActiveFocus();
                                } else
                                    NetBus.connectOpen(modelData.name);
                            }

                            // Saved networks get a forget button (nmcli
                            // connection delete); without it a stored profile
                            // could never be removed from the panel.
                            IconButton {
                                visible: modelData.known
                                buttonSize: 22
                                iconSize: 12
                                buttonRadius: Theme.radiusChip
                                iconSource: Theme.themedIcon("user-trash-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/places/user-trash-symbolic.svg")
                                onClicked: NetBus.forget(modelData.name)
                            }
                        }
                    }
                }
            }

            // Always visible below the scrolling list, like the "Hidden
            // network" entry in Windows 11 quick settings.
            ListRow {
                Layout.fillWidth: true
                rowHeight: 34
                visible: NetState.hasWifi && NetState.wifiEnabled
                iconSource: Theme.themedIcon("network-wireless-symbolic",
                        "/usr/share/icons/Adwaita/symbolic/devices/network-wireless-symbolic.svg")
                title: "Hidden network…"
                subtitle: "connect by SSID"
                onClicked: {
                    panel.promptSsid = "";
                    panel.hiddenOpen = !panel.hiddenOpen;
                    if (panel.hiddenOpen)
                        hiddenSsidField.forceActiveFocus();
                }
            }

            // Failure reason: nmcli's own message, so a rejected password or a
            // missing profile is visible instead of silent. Only failures are
            // shown: a successful connect also prints a "successfully
            // activated" line.
            Text {
                Layout.fillWidth: true
                visible: NetBus.lastCode !== 0 && text !== ""
                text: NetBus.lastOutput.trim()
                color: Theme.warn
                font.pixelSize: Theme.fontXs
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            // ---- bluetooth toggle --------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Image {
                    width: 16; height: 16
                    sourceSize.width: 32; sourceSize.height: 32
                    fillMode: Image.PreserveAspectFit
                    opacity: NetState.hasBt ? 1.0 : 0.45
                    source: Theme.themedIcon(
                        (NetState.hasBt && NetState.btEnabled)
                            ? "bluetooth-active-symbolic"
                            : "bluetooth-disabled-symbolic",
                        "/usr/share/icons/Adwaita/symbolic/status/bluetooth-active-symbolic.svg")
                }

                Text {
                    Layout.fillWidth: true
                    text: !NetState.hasBt ? "No Bluetooth adapter"
                          : (NetState.btEnabled ? "Bluetooth" : "Bluetooth off")
                    color: NetState.hasBt ? Theme.textSecondary : Theme.textMuted
                    font.pixelSize: Theme.fontMd
                    elide: Text.ElideRight
                }

                Rectangle {
                    width: 40; height: 22; radius: 11
                    opacity: NetState.hasBt ? 1.0 : 0.4
                    color: (NetState.hasBt && NetState.btEnabled) ? Theme.accent : Theme.track22
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    Rectangle {
                        width: 16; height: 16; radius: 8; y: 3
                        x: (NetState.hasBt && NetState.btEnabled) ? parent.width - width - 3 : 3
                        color: Theme.white
                        Behavior on x { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: NetState.hasBt ? Qt.PointingHandCursor : Qt.ArrowCursor
                        enabled: NetState.hasBt
                        onClicked: NetBus.btPower(!NetState.btEnabled)
                    }
                }
            }

            // ---- bluetooth device list ---------------------------------------
            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: NetState.hasBt && NetState.btEnabled
                clip: true
                contentWidth: width
                contentHeight: btCol.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: btCol
                    width: parent.width
                    spacing: 2

                    Repeater {
                        model: panel.deviceList

                        ListRow {
                            Layout.fillWidth: true
                            rowHeight: 34
                            iconSource: Theme.themedIcon("bluetooth-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/devices/bluetooth-symbolic.svg")
                            title: modelData.name !== "" ? modelData.name : modelData.address
                            subtitle: modelData.connected
                                      ? ("connected" + (modelData.battery >= 0 ? " · " + modelData.battery + "%" : ""))
                                      : (modelData.paired ? "paired" : "available")
                            selected: modelData.connected
                            onClicked: {
                                if (modelData.connected)
                                    NetBus.btDisconnect(modelData.address);
                                else if (modelData.paired)
                                    NetBus.btConnect(modelData.address);
                                else
                                    // Fresh devices need pair+trust before a
                                    // connect will succeed.
                                    NetBus.btPairAndConnect(modelData.address);
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spaceXs
                        visible: panel.deviceList.length === 0
                        text: NetState.btDiscovering ? "Scanning…" : "No devices"
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontSm
                    }
                }
            }
        }
    }
}
