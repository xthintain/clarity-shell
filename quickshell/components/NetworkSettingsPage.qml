// NetworkSettingsPage.qml — the Settings → 网络 page.
//
// Three views:
//   list    — Wi-Fi (NetworkManager or iwd), adapters, PPPoE connections.
//   adapter — runtime status + (NM only) profile / IPv4 / IPv6 editor.
//   pppoe   — standard PPPoE dial-up editor (username, password, service,
//             MTU) backed by NetworkManager + pppd.
// Backend state lives in NetConfig so switching pages keeps selections.
import QtQuick
import QtQuick.Layouts
import ".."

Item {
    id: page

    width: parent ? parent.width : implicitWidth
    implicitHeight: body.implicitHeight

    readonly property bool editable: NetConfig.backendMode === "nm"
                                     && (NetConfig.selectedUuid !== ""
                                         || NetConfig.selectedType === "ethernet")

    function securityLabel(sec, secured) {
        if (!secured) return "开放网络";
        if (sec.indexOf("sae") >= 0) return "WPA3";
        if (sec.indexOf("8021x") >= 0) return "企业网络";
        return "WPA2";
    }

    ColumnLayout {
        id: body
        width: parent.width
        spacing: Theme.spaceMd

        // ================= LIST ==============================================
        ColumnLayout {
            Layout.fillWidth: true
            visible: NetConfig.view === "list"
            spacing: Theme.spaceMd

            SettingsGroup {
                SettingsRow {
                    Layout.fillWidth: true
                    title: "Wi-Fi"
                    subtitle: NetConfig.backendMode === "iwd"
                              ? (NetConfig.iwdStation === "" ? "未检测到适配器"
                                 : (!NetConfig.iwdPowered ? "已关闭"
                                    : (NetConfig.iwdConnectedSsid !== ""
                                       ? "已连接 " + NetConfig.iwdConnectedSsid
                                       : "已开启")))
                              : (!NetState.hasWifi ? "未检测到适配器"
                                 : (!NetState.wifiEnabled ? "已关闭"
                                    : (NetState.currentSsid() !== ""
                                       ? "已连接 " + NetState.currentSsid()
                                       : "已开启")))
                    hasSwitch: NetConfig.backendMode === "iwd"
                               ? (NetConfig.iwdStation !== "")
                               : NetState.hasWifi
                    switchOn: NetConfig.backendMode === "iwd"
                              ? (NetConfig.iwdStation !== "" && NetConfig.iwdPowered)
                              : (NetState.hasWifi && NetState.wifiEnabled)
                    onSwitchToggled: function (v) {
                        if (NetConfig.backendMode === "iwd") {
                            if (NetConfig.iwdStation !== "")
                                NetConfig.iwdPower(v);
                        } else if (NetState.hasWifi) {
                            if (v) NetBus.wifiOn();
                            else NetBus.wifiOff();
                        }
                    }
                }
            }

            // ---- iwd Wi-Fi networks -------------------------------------
            ColumnLayout {
                Layout.fillWidth: true
                visible: NetConfig.backendMode === "iwd" && NetConfig.iwdStation !== ""
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "Wi-Fi 网络"
                }

                SettingsGroup {
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "扫描网络"
                        subtitle: "使用 iwctl 重新扫描附近的 Wi-Fi"
                        valueText: NetConfig.iwdScanning ? "扫描中…" : ""
                        clickable: true
                        chevron: NetConfig.iwdScanning ? false : true
                        divider: NetConfig.iwdNetworks.length > 0
                        onClicked: NetConfig.iwdScan()
                    }

                    Repeater {
                        model: NetConfig.iwdNetworks
                        delegate: SettingsRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            title: modelData.name
                            subtitle: page.securityLabel(modelData.security, modelData.secured)
                                      + " · " + Math.round(modelData.signal * 100) + "%"
                            valueText: modelData.connected ? "已连接" : ""
                            clickable: true
                            divider: index < NetConfig.iwdNetworks.length - 1
                            onClicked: NetConfig.chooseIwdNetwork(modelData)
                        }
                    }

                    SettingsRow {
                        Layout.fillWidth: true
                        visible: NetConfig.iwdNetworks.length === 0 && !NetConfig.iwdScanning
                        title: "未发现网络"
                        subtitle: NetConfig.iwdPowered ? "点“扫描网络”重新查找" : "请先开启 Wi-Fi"
                    }
                }

                SettingsGroup {
                    visible: NetConfig.iwdPromptSsid !== ""
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "连接到 " + NetConfig.iwdPromptSsid
                        subtitle: "输入 Wi-Fi 密码"
                    }
                    SettingsField {
                        label: "密码"
                        secret: true
                        value: NetConfig.iwdPromptPass
                        placeholder: "密码"
                        onValueEdited: function (v) { NetConfig.iwdPromptPass = v; }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 14
                        Layout.bottomMargin: 8
                        spacing: Theme.spaceSm

                        SettingsButton {
                            text: "连接"
                            primary: true
                            enabled: NetConfig.iwdPromptPass !== ""
                            onClicked: NetConfig.submitIwdPrompt()
                        }
                        SettingsButton {
                            text: "取消"
                            onClicked: {
                                NetConfig.iwdPromptSsid = "";
                                NetConfig.iwdPromptPass = "";
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: NetConfig.iwdError !== "" || NetConfig.iwdNotice !== ""
                    text: NetConfig.iwdError !== "" ? NetConfig.iwdError : NetConfig.iwdNotice
                    color: NetConfig.iwdError !== "" ? "#FF6B63" : Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                    wrapMode: Text.Wrap
                }
            }

            // ---- adapters ------------------------------------------------
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "网络适配器"
                }

                SettingsGroup {
                    Repeater {
                        model: NetConfig.adapters
                        delegate: SettingsRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            title: modelData.title
                            subtitle: modelData.subtitle
                            valueText: modelData.ip4
                            clickable: true
                            chevron: true
                            divider: index < NetConfig.adapters.length - 1
                            onClicked: NetConfig.selectDevice(modelData.device)
                        }
                    }

                    SettingsRow {
                        Layout.fillWidth: true
                        visible: NetConfig.adapters.length === 0
                        title: "未检测到网络适配器"
                        subtitle: "没有可管理的以太网或 Wi-Fi 设备"
                    }
                }
            }

            // ---- PPPoE ---------------------------------------------------
            ColumnLayout {
                Layout.fillWidth: true
                visible: NetConfig.pppoeAvailable
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "宽带拨号 (PPPoE)"
                }

                SettingsGroup {
                    Repeater {
                        model: NetConfig.pppoeProfiles
                        delegate: SettingsRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            title: modelData.name
                            subtitle: modelData.active
                                      ? "已连接 · " + modelData.device
                                      : "PPPoE 连接 · " + (modelData.device !== ""
                                                          ? modelData.device : "未连接")
                            clickable: true
                            chevron: true
                            divider: true
                            onClicked: NetConfig.pppoeSelect(modelData.uuid)
                        }
                    }

                    SettingsRow {
                        Layout.fillWidth: true
                        title: "新建 PPPoE 连接…"
                        subtitle: "标准 PPPoE 拨号：用户名、密码、服务名、MTU"
                        clickable: true
                        chevron: true
                        onClicked: NetConfig.pppoeNew()
                    }
                }
            }

            SettingsGroup {
                visible: NetConfig.backendMode === "nm"
                SettingsRow {
                    Layout.fillWidth: true
                    title: "打开网络面板"
                    subtitle: "选择网络、加入隐藏网络，管理已保存的配置"
                    clickable: true
                    chevron: true
                    onClicked: ShellState.openOnly("network")
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                Layout.rightMargin: 4
                text: "当前后端：" + NetConfig.backendLabel()
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontXs
                wrapMode: Text.Wrap
            }
        }

        // ================= ADAPTER DETAIL ===================================
        ColumnLayout {
            Layout.fillWidth: true
            visible: NetConfig.view === "adapter"
            spacing: Theme.spaceMd

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Rectangle {
                    width: 64
                    height: 26
                    radius: Theme.radiusChip
                    color: backHover.hovered ? Theme.overlay14 : Theme.overlay0A
                    border.width: 1
                    border.color: Theme.border

                    HoverHandler { id: backHover }

                    Text {
                        anchors.centerIn: parent
                        text: "‹ 网络"
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NetConfig.clearSelection()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: NetConfig.selectedTitle() + "  ·  " + NetConfig.selectedDevice
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontLg
                    elide: Text.ElideRight
                }

                SettingsButton {
                    text: "刷新"
                    onClicked: NetConfig.refresh()
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "状态"
                }

                SettingsGroup {
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "接口"
                        monoTitle: true
                        valueText: NetConfig.selectedDevice
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "状态"
                        valueText: NetConfig.stateLabel()
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "配置"
                        valueText: NetConfig.selectedProfileName !== "" ? NetConfig.selectedProfileName : "未配置"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "MAC 地址"
                        valueText: NetConfig.runtime.hwaddr !== "" ? NetConfig.runtime.hwaddr : "—"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        visible: NetConfig.selectedType === "wifi"
                        title: "Wi-Fi 网络"
                        valueText: NetConfig.runtime.connection !== "" ? NetConfig.runtime.connection : "—"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "IP 地址"
                        valueText: NetConfig.runtime.ip4 !== "" ? NetConfig.runtime.ip4 : "—"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "路由器"
                        valueText: NetConfig.runtime.gateway4 !== "" ? NetConfig.runtime.gateway4 : "—"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "DNS"
                        valueText: NetConfig.runtime.dns4 !== "" ? NetConfig.runtime.dns4 : "—"
                        divider: NetConfig.runtime.ip6 !== ""
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        visible: NetConfig.runtime.ip6 !== ""
                        title: "IPv6"
                        valueText: NetConfig.runtime.ip6
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                Layout.rightMargin: 4
                visible: NetConfig.backendMode === "iwd"
                text: "当前 Wi-Fi 由 iwd 管理。IP 配置由 systemd-networkd 或 DHCP 客户端提供，此页只读；连接与密码在上一页的 Wi-Fi 网络中管理。"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                wrapMode: Text.Wrap
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: NetConfig.profiles.length > 1
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "配置文件"
                }

                SettingsGroup {
                    Repeater {
                        model: NetConfig.profiles
                        delegate: SettingsRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            title: modelData.name
                            subtitle: modelData.active ? "当前连接" : "已保存的配置"
                            valueText: NetConfig.selectedUuid === modelData.uuid ? "✓" : ""
                            clickable: true
                            divider: index < NetConfig.profiles.length - 1
                            onClicked: NetConfig.selectProfile(modelData.uuid)
                        }
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                Layout.rightMargin: 4
                visible: NetConfig.backendMode === "nm" && !page.editable
                text: "尚未连接任何 Wi-Fi 网络。请先在网络面板连接，再回到这里配置 IPv4 / DNS。"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                wrapMode: Text.Wrap
            }

            // ---- IPv4 -----------------------------------------------------
            ColumnLayout {
                Layout.fillWidth: true
                visible: page.editable
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "IPv4"
                }

                SettingsGroup {
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 14
                        Layout.preferredHeight: 38
                        spacing: 10

                        Text {
                            Layout.preferredWidth: 168
                            Layout.alignment: Qt.AlignVCenter
                            text: "配置方式"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontLg
                        }

                        SettingsSegment {
                            Layout.fillWidth: true
                            Layout.maximumWidth: 280
                            options: [
                                { key: "auto", label: "自动 (DHCP)" },
                                { key: "manual", label: "手动" },
                                { key: "disabled", label: "关闭" }
                            ]
                            value: NetConfig.method4
                            onPicked: function (key) { NetConfig.method4 = key; }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    SettingsField {
                        label: "IP 地址"
                        mono: true
                        visible: NetConfig.method4 === "manual"
                        value: NetConfig.address4
                        placeholder: "192.168.1.10"
                        invalid: NetConfig.fieldInvalid("address4")
                        onValueEdited: function (v) { NetConfig.address4 = v; }
                    }

                    SettingsField {
                        label: "子网掩码"
                        mono: true
                        visible: NetConfig.method4 === "manual"
                        value: NetConfig.mask4
                        placeholder: "255.255.255.0"
                        invalid: NetConfig.fieldInvalid("mask4")
                        onValueEdited: function (v) { NetConfig.mask4 = v; }
                    }

                    SettingsField {
                        label: "路由器"
                        mono: true
                        visible: NetConfig.method4 === "manual"
                        value: NetConfig.gateway4
                        placeholder: "192.168.1.1"
                        invalid: NetConfig.fieldInvalid("gateway4")
                        onValueEdited: function (v) { NetConfig.gateway4 = v; }
                    }

                    SettingsField {
                        label: "DNS 服务器"
                        mono: true
                        visible: NetConfig.method4 === "manual"
                        value: NetConfig.dns4
                        placeholder: "1.1.1.1, 8.8.8.8"
                        invalid: NetConfig.fieldInvalid("dns4")
                        onValueEdited: function (v) { NetConfig.dns4 = v; }
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 14
                        Layout.topMargin: 4
                        Layout.bottomMargin: 10
                        visible: NetConfig.method4 !== "manual"
                        text: NetConfig.method4 === "auto"
                              ? "自动（DHCP）：从网络获取地址、路由器与 DNS；当前租约见上方“状态”。"
                              : "IPv4 已关闭，此适配器不会获得 IPv4 地址。"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        wrapMode: Text.Wrap
                    }
                }
            }

            // ---- IPv6 -----------------------------------------------------
            ColumnLayout {
                Layout.fillWidth: true
                visible: page.editable
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "IPv6"
                }

                SettingsGroup {
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 14
                        Layout.preferredHeight: 38
                        spacing: 10

                        Text {
                            Layout.preferredWidth: 168
                            Layout.alignment: Qt.AlignVCenter
                            text: "配置方式"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontLg
                        }

                        SettingsSegment {
                            Layout.fillWidth: true
                            Layout.maximumWidth: 280
                            options: [
                                { key: "auto", label: "自动" },
                                { key: "manual", label: "手动" },
                                { key: "disabled", label: "关闭" }
                            ]
                            value: NetConfig.method6
                            onPicked: function (key) { NetConfig.method6 = key; }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    SettingsField {
                        label: "IPv6 地址"
                        mono: true
                        visible: NetConfig.method6 === "manual"
                        value: NetConfig.address6
                        placeholder: "2001:db8::10/64"
                        invalid: NetConfig.fieldInvalid("address6")
                        onValueEdited: function (v) { NetConfig.address6 = v; }
                    }

                    SettingsField {
                        label: "路由器"
                        mono: true
                        visible: NetConfig.method6 === "manual"
                        value: NetConfig.gateway6
                        placeholder: "2001:db8::1"
                        invalid: NetConfig.fieldInvalid("gateway6")
                        onValueEdited: function (v) { NetConfig.gateway6 = v; }
                    }

                    SettingsField {
                        label: "DNS 服务器"
                        mono: true
                        visible: NetConfig.method6 === "manual"
                        value: NetConfig.dns6
                        placeholder: "2606:4700:4700::1111"
                        invalid: NetConfig.fieldInvalid("dns6")
                        onValueEdited: function (v) { NetConfig.dns6 = v; }
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 14
                        Layout.topMargin: 4
                        Layout.bottomMargin: 10
                        visible: NetConfig.method6 !== "manual"
                        text: NetConfig.method6 === "auto"
                              ? "自动：使用路由器通告（SLAAC / DHCPv6）。"
                              : "IPv6 已关闭。"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        wrapMode: Text.Wrap
                    }
                }
            }

            SettingsGroup {
                visible: page.editable
                SettingsRow {
                    Layout.fillWidth: true
                    title: "自动连接"
                    subtitle: "网络可用时自动启用此配置"
                    hasSwitch: NetConfig.selectedUuid !== ""
                    switchOn: NetConfig.autoconnect
                    onSwitchToggled: function (v) { NetConfig.setAutoconnect(v); }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SettingsButton {
                    text: "应用"
                    primary: true
                    enabled: (NetConfig.dirty()
                              || (NetConfig.selectedUuid === ""
                                  && NetConfig.selectedType === "ethernet"))
                             && !NetConfig.busy
                    onClicked: NetConfig.apply()
                }

                SettingsButton {
                    text: "还原"
                    enabled: NetConfig.dirty() && !NetConfig.busy && NetConfig.selectedUuid !== ""
                    onClicked: NetConfig.revert()
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: NetConfig.busy ? "正在应用…"
                                        : (NetConfig.notice !== "" ? NetConfig.notice : "")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                }
            }

            Text {
                Layout.fillWidth: true
                visible: NetConfig.error !== ""
                text: NetConfig.error
                color: "#FF6B63"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                wrapMode: Text.Wrap
            }

            Text {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                text: "更改保存到 NetworkManager。若编辑的是当前连接，应用后会短暂重新连接以生效。"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontXs
                wrapMode: Text.Wrap
            }
        }

        // ================= PPPoE DETAIL =====================================
        ColumnLayout {
            Layout.fillWidth: true
            visible: NetConfig.view === "pppoe"
            spacing: Theme.spaceMd

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Rectangle {
                    width: 64
                    height: 26
                    radius: Theme.radiusChip
                    color: pppBackHover.hovered ? Theme.overlay14 : Theme.overlay0A
                    border.width: 1
                    border.color: Theme.border

                    HoverHandler { id: pppBackHover }

                    Text {
                        anchors.centerIn: parent
                        text: "‹ 网络"
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NetConfig.pppoeBack()
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: NetConfig.pppoeName !== "" ? NetConfig.pppoeName : "新建 PPPoE 连接"
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontLg
                    elide: Text.ElideRight
                }

                SettingsButton {
                    text: "刷新"
                    onClicked: NetConfig.refreshPppoe()
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: NetConfig.pppoeRuntime.device !== ""
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "拨号状态"
                }

                SettingsGroup {
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "接口"
                        monoTitle: true
                        valueText: NetConfig.pppoeRuntime.device
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "状态"
                        valueText: NetConfig.pppoeRuntime.stateLabel
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "IP 地址"
                        valueText: NetConfig.pppoeRuntime.ip4 !== "" ? NetConfig.pppoeRuntime.ip4 : "—"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "路由器"
                        valueText: NetConfig.pppoeRuntime.gateway4 !== "" ? NetConfig.pppoeRuntime.gateway4 : "—"
                        divider: true
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "DNS"
                        valueText: NetConfig.pppoeRuntime.dns4 !== "" ? NetConfig.pppoeRuntime.dns4 : "—"
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                SectionHeader {
                    Layout.leftMargin: 4
                    section: "PPPoE 配置"
                }

                SettingsGroup {
                    SettingsField {
                        label: "连接名称"
                        value: NetConfig.pppoeName
                        placeholder: "例如 Home-DSL"
                        onValueEdited: function (v) { NetConfig.pppoeName = v; }
                    }
                    SettingsField {
                        label: "网络接口"
                        mono: true
                        value: NetConfig.pppoeIface
                        placeholder: "enp0s31f6"
                        onValueEdited: function (v) { NetConfig.pppoeIface = v; }
                    }
                    SettingsField {
                        label: "用户名"
                        mono: true
                        value: NetConfig.pppoeUser
                        placeholder: "宽带账号"
                        onValueEdited: function (v) { NetConfig.pppoeUser = v; }
                    }
                    SettingsField {
                        label: "密码"
                        secret: true
                        value: NetConfig.pppoePass
                        placeholder: NetConfig.pppoeUuid === ""
                                     ? "宽带密码" : "留空保持已保存密码"
                        onValueEdited: function (v) { NetConfig.pppoePass = v; }
                    }
                    SettingsField {
                        label: "服务名（可选）"
                        mono: true
                        value: NetConfig.pppoeService
                        placeholder: "留空自动"
                        onValueEdited: function (v) { NetConfig.pppoeService = v; }
                    }
                    SettingsField {
                        label: "MTU"
                        mono: true
                        value: NetConfig.pppoeMtu
                        placeholder: "1492"
                        onValueEdited: function (v) { NetConfig.pppoeMtu = v; }
                    }
                    SettingsRow {
                        Layout.fillWidth: true
                        title: "自动连接"
                        subtitle: "网线可用时自动拨号"
                        hasSwitch: true
                        switchOn: NetConfig.pppoeAutoconnect
                        onSwitchToggled: function (v) { NetConfig.pppoeAutoconnect = v; }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SettingsButton {
                    text: "应用"
                    primary: true
                    enabled: NetConfig.pppoeDirty() && !NetConfig.busy
                    onClicked: NetConfig.pppoeApply()
                }

                SettingsButton {
                    text: NetConfig.pppoeRuntime.device !== "" ? "断开" : "连接"
                    enabled: NetConfig.pppoeUuid !== "" && !NetConfig.busy
                    onClicked: NetConfig.pppoeRuntime.device !== ""
                              ? NetConfig.pppoeDisconnect()
                              : NetConfig.pppoeConnect()
                }

                SettingsButton {
                    text: NetConfig.pppoeDeleteArmed ? "确认删除" : "删除"
                    danger: true
                    enabled: NetConfig.pppoeUuid !== "" && !NetConfig.busy
                    onClicked: NetConfig.pppoeDelete()
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: NetConfig.busy ? "正在处理…"
                                        : (NetConfig.pppoeNotice !== "" ? NetConfig.pppoeNotice : "")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                }
            }

            Text {
                Layout.fillWidth: true
                visible: NetConfig.pppoeError !== ""
                text: NetConfig.pppoeError
                color: "#FF6B63"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                wrapMode: Text.Wrap
            }

            Text {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                text: "PPPoE 通过 NetworkManager + pppd 建立（标准 PPPoE 发现/会话，MTU 通常 1492）。服务名留空时由 ISP 自动协商。"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontXs
                wrapMode: Text.Wrap
            }
        }
    }
}
