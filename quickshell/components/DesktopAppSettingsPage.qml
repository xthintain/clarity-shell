// DesktopAppSettingsPage.qml — the Settings → 应用快捷方式 page.
//
// Automates turning any downloaded binary (AppImage, ELF, script, PE) into a
// FreeDesktop .desktop entry: extracts embedded logos directly from the binary,
// copies the binary (or its app folder) into a user-chosen target directory,
// installs the icon + .desktop entry, and manages created shortcuts.
import QtQuick
import QtQuick.Layouts
import ".."

Item {
    id: page

    width: parent ? parent.width : implicitWidth
    implicitHeight: body.implicitHeight

    ColumnLayout {
        id: body
        width: parent.width
        spacing: Theme.spaceMd

        // ---- inline file / directory browser (renders inside Settings) ------
        SettingsGroup {
            visible: DesktopAppConfig.browserOpen

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 12
                Layout.rightMargin: 12
                Layout.topMargin: 10
                Layout.bottomMargin: 10
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: DesktopAppConfig.browserTitle || "选择文件"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontLg
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    SettingsButton {
                        visible: DesktopAppConfig.browserKind === "dir"
                        text: "选择当前目录"
                        primary: true
                        implicitHeight: 26
                        enabled: DesktopAppConfig.browserDir !== ""
                        onClicked: DesktopAppConfig.confirmBrowserDir()
                    }

                    SettingsButton {
                        text: "取消"
                        implicitWidth: 56
                        implicitHeight: 26
                        onClicked: DesktopAppConfig.closeBrowser()
                    }
                }

                // Quick-jump directory pills
                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: DesktopAppConfig.browserShortcuts
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool cur: DesktopAppConfig.browserDir === modelData.path
                            implicitWidth: scTxt.implicitWidth + 14
                            height: 24
                            radius: Theme.radiusPill
                            color: cur ? Theme.accent : (scHover.hovered ? Theme.overlay14 : Theme.overlay0A)
                            border.width: 1
                            border.color: cur ? Theme.accent : Theme.border
                            HoverHandler { id: scHover }
                            Text {
                                id: scTxt
                                anchors.centerIn: parent
                                text: modelData.label
                                color: cur ? Theme.white : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DesktopAppConfig.browseTo(modelData.path)
                            }
                        }
                    }
                }

                // Current path + up + filter toggles
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    SettingsButton {
                        text: "上级"
                        implicitWidth: 52
                        implicitHeight: 24
                        enabled: DesktopAppConfig.browserParent !== ""
                        onClicked: DesktopAppConfig.browseTo(DesktopAppConfig.browserParent)
                    }

                    Text {
                        Layout.fillWidth: true
                        text: DesktopAppConfig.browserDir || "…"
                        color: Theme.textMuted
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontXs
                        elide: Text.ElideMiddle
                    }

                    SettingsButton {
                        visible: DesktopAppConfig.browserKind === "binary"
                        text: DesktopAppConfig.browserShowAll ? "仅二进制" : "显示全部文件"
                        implicitHeight: 24
                        onClicked: DesktopAppConfig.toggleBrowserShowAll()
                    }

                    SettingsButton {
                        text: DesktopAppConfig.browserShowHidden ? "隐藏点文件" : "显示点文件"
                        implicitHeight: 24
                        onClicked: DesktopAppConfig.toggleBrowserShowHidden()
                    }
                }

                // Scrollable entry list
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 340
                    radius: Theme.radiusChip
                    color: Theme.overlay0A
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    Text {
                        anchors.centerIn: parent
                        visible: DesktopAppConfig.browserLoading || DesktopAppConfig.browserEntries.length === 0
                        text: DesktopAppConfig.browserLoading
                              ? "正在读取目录…"
                              : (DesktopAppConfig.browserKind === "dir"
                                 ? "当前目录下没有子文件夹（可直接点上方「选择当前目录」）"
                                 : "当前目录下没有匹配文件（可点「显示全部文件」查看）")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                    }

                    ListView {
                        id: browserList
                        anchors { fill: parent; margins: 4 }
                        visible: !DesktopAppConfig.browserLoading && DesktopAppConfig.browserEntries.length > 0
                        model: DesktopAppConfig.browserEntries
                        spacing: 2
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        delegate: Rectangle {
                            required property var modelData
                            width: browserList.width
                            height: 32
                            radius: 6
                            color: rowHover.hovered ? Theme.overlay14 : "transparent"

                            HoverHandler { id: rowHover }

                            RowLayout {
                                anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                spacing: 8

                                Image {
                                    Layout.preferredWidth: 18
                                    Layout.preferredHeight: 18
                                    sourceSize.width: 36
                                    sourceSize.height: 36
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    source: modelData.isDir
                                            ? Theme.themedIcon("folder-symbolic", "/usr/share/icons/Adwaita/symbolic/places/folder-symbolic.svg")
                                            : (modelData.kind === "icon"
                                               ? DesktopAppConfig.fileUrl(modelData.path)
                                               : Theme.themedIcon("application-x-executable-symbolic", "/usr/share/icons/Adwaita/symbolic/mimetypes/application-x-executable-symbolic.svg"))
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    color: Theme.textPrimary
                                    font.family: modelData.isDir ? Theme.fontFamily : Theme.monoFamily
                                    font.pixelSize: Theme.fontSm
                                    elide: Text.ElideMiddle
                                }

                                Text {
                                    text: modelData.isDir
                                          ? "›"
                                          : (modelData.kindLabel
                                             + (modelData.sizeBytes > 0 ? (" · " + DesktopAppConfig.formatSize(modelData.sizeBytes)) : ""))
                                    color: Theme.textMuted
                                    font.family: Theme.monoFamily
                                    font.pixelSize: Theme.fontXs
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DesktopAppConfig.pickBrowserEntry(modelData)
                            }
                        }
                    }
                }
            }
        }

        // ---- main form (hidden cleanly while inline browser is open) --------
        ColumnLayout {
            Layout.fillWidth: true
            visible: !DesktopAppConfig.browserOpen
            spacing: Theme.spaceMd

        // ---- 1. Source binary picker + recent downloads ---------------------
        SectionHeader {
            Layout.leftMargin: 4
            section: "1. 选择下载的二进制文件"
        }

        SettingsGroup {
            SettingsField {
                label: "二进制文件路径"
                labelWidth: 132
                mono: true
                value: DesktopAppConfig.sourcePath
                placeholder: "/path/to/downloaded.AppImage 或可执行文件"
                onValueEdited: function (v) { DesktopAppConfig.sourcePath = v; }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 2
                Layout.bottomMargin: 8
                spacing: 8

                SettingsButton {
                    text: DesktopAppConfig.picking ? "打开中…" : "浏览文件…"
                    enabled: !DesktopAppConfig.picking
                    onClicked: DesktopAppConfig.pickFile(
                        "binary",
                        "选择下载的二进制文件",
                        DesktopAppConfig.homeDir !== "" ? (DesktopAppConfig.homeDir + "/Downloads") : ""
                    )
                }

                SettingsButton {
                    text: DesktopAppConfig.inspecting ? "提取中…" : "解析并提取 Logo"
                    primary: DesktopAppConfig.sourcePath !== "" && DesktopAppConfig.selectedIconPath === ""
                    enabled: !DesktopAppConfig.inspecting && DesktopAppConfig.sourcePath !== ""
                    onClicked: DesktopAppConfig.inspectSource()
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: DesktopAppConfig.binaryKindLabel !== ""
                    text: DesktopAppConfig.binaryKindLabel
                          + (DesktopAppConfig.binarySizeBytes > 0
                             ? (" · " + DesktopAppConfig.formatSize(DesktopAppConfig.binarySizeBytes))
                             : "")
                    color: Theme.textMuted
                    font.family: Theme.monoFamily
                    font.pixelSize: Theme.fontXs
                }
            }

            Rectangle {
                visible: DesktopAppConfig.recentDownloads.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: 14
                height: 1
                color: Theme.separator
            }

            ColumnLayout {
                visible: DesktopAppConfig.recentDownloads.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 8
                Layout.bottomMargin: 8
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "最近下载的可执行文件（点击自动填入并提取图标）"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                    }
                    Item { Layout.fillWidth: true }
                    SettingsButton {
                        text: DesktopAppConfig.scanning ? "扫描中…" : "刷新"
                        implicitWidth: 54
                        implicitHeight: 24
                        enabled: !DesktopAppConfig.scanning
                        onClicked: DesktopAppConfig.scanDownloads()
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: DesktopAppConfig.recentDownloads
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool picked: DesktopAppConfig.sourcePath === modelData.path
                            implicitWidth: Math.min(260, chipLabel.implicitWidth + 18)
                            height: 26
                            radius: Theme.radiusPill
                            color: picked ? Theme.accent
                                          : (dlHover.hovered ? Theme.overlay14 : Theme.overlay0A)
                            border.width: 1
                            border.color: picked ? Theme.accent : Theme.border

                            HoverHandler { id: dlHover }

                            Text {
                                id: chipLabel
                                anchors { verticalCenter: parent.verticalCenter; left: parent.left; right: parent.right; leftMargin: 9; rightMargin: 9 }
                                text: modelData.name
                                color: picked ? Theme.white : Theme.textPrimary
                                font.family: Theme.monoFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideMiddle
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DesktopAppConfig.selectBinary(modelData.path)
                            }
                        }
                    }
                }
            }
        }

        // ---- 2. Extracted logo preview + candidates -------------------------
        SectionHeader {
            Layout.leftMargin: 4
            section: "2. 自动提取的 Logo 图标"
        }

        SettingsGroup {
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 10
                Layout.bottomMargin: 10
                spacing: 14

                // Live 56x56 macOS-style squircle preview
                Rectangle {
                    Layout.preferredWidth: 56
                    Layout.preferredHeight: 56
                    radius: 14
                    color: Theme.overlay0A
                    border.width: 1
                    border.color: Theme.border

                    Image {
                        anchors.centerIn: parent
                        width: 44
                        height: 44
                        sourceSize.width: 88
                        sourceSize.height: 88
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        cache: false
                        source: DesktopAppConfig.selectedIconPath !== ""
                                ? DesktopAppConfig.fileUrl(DesktopAppConfig.selectedIconPath)
                                : Theme.themedIcon("application-x-executable-symbolic",
                                    "/usr/share/icons/Adwaita/symbolic/mimetypes/application-x-executable-symbolic.svg")
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: DesktopAppConfig.selectedIconPath !== ""
                              ? (DesktopAppConfig.selectedIconLabel || "已自动提取图标")
                              : "选择二进制文件后自动从 AppImage / ELF / 同目录提取 Logo"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMd
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: DesktopAppConfig.selectedIconPath !== ""
                        text: DesktopAppConfig.selectedIconPath
                        color: Theme.textMuted
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontXs
                        elide: Text.ElideMiddle
                    }

                    // Candidate switcher when multiple embedded icons were found
                    RowLayout {
                        visible: DesktopAppConfig.iconCandidates.length > 1
                        Layout.topMargin: 2
                        spacing: 6

                        Repeater {
                            model: DesktopAppConfig.iconCandidates
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool chosen: DesktopAppConfig.selectedIconPath === modelData.path
                                width: 34
                                height: 34
                                radius: 8
                                color: chosen ? Theme.overlay1E : (candHover.hovered ? Theme.overlay12 : Theme.overlay0A)
                                border.width: chosen ? 2 : 1
                                border.color: chosen ? Theme.accent : Theme.border

                                HoverHandler { id: candHover }

                                Image {
                                    anchors.centerIn: parent
                                    width: 24
                                    height: 24
                                    sourceSize.width: 48
                                    sourceSize.height: 48
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    cache: false
                                    source: DesktopAppConfig.fileUrl(modelData.path)
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: DesktopAppConfig.chooseCandidate(modelData)
                                }
                            }
                        }
                    }
                }

                SettingsButton {
                    text: "自定义图标…"
                    enabled: !DesktopAppConfig.picking
                    onClicked: DesktopAppConfig.pickFile(
                        "icon",
                        "选择自定义应用图标",
                        DesktopAppConfig.homeDir !== "" ? (DesktopAppConfig.homeDir + "/Pictures") : ""
                    )
                }
            }
        }

        // ---- 3. Target directory & copy strategy ----------------------------
        SectionHeader {
            Layout.leftMargin: 4
            section: "3. 复制二进制到指定目录"
        }

        SettingsGroup {
            SettingsField {
                label: "目标目录"
                labelWidth: 132
                mono: true
                value: DesktopAppConfig.targetDir
                placeholder: "~/.local/bin"
                onValueEdited: function (v) { DesktopAppConfig.targetDir = v; }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 2
                Layout.bottomMargin: 8
                spacing: 6

                SettingsButton {
                    text: "选择目录…"
                    enabled: !DesktopAppConfig.picking
                    onClicked: DesktopAppConfig.pickFile("dir", "选择二进制复制目标目录", DesktopAppConfig.targetDir)
                }

                Repeater {
                    model: DesktopAppConfig.targetPresets
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool activePreset: DesktopAppConfig.targetDir === modelData.path
                        implicitWidth: presetTxt.implicitWidth + 16
                        height: 26
                        radius: Theme.radiusPill
                        color: activePreset ? Theme.accent
                                            : (presetHover.hovered ? Theme.overlay14 : Theme.overlay0A)
                        border.width: 1
                        border.color: activePreset ? Theme.accent : Theme.border

                        HoverHandler { id: presetHover }

                        Text {
                            id: presetTxt
                            anchors.centerIn: parent
                            text: modelData.label
                            color: activePreset ? Theme.white : Theme.textSecondary
                            font.family: Theme.monoFamily
                            font.pixelSize: Theme.fontXs
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: DesktopAppConfig.targetDir = modelData.path
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                height: 1
                color: Theme.separator
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 8
                Layout.bottomMargin: 8
                spacing: 12

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "复制方式"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontLg
                    }
                    Text {
                        text: DesktopAppConfig.copyMode === "dir"
                              ? "复制整个应用所在目录（适合解压后的 Electron/便携包）"
                              : "仅复制该二进制文件并赋予可执行权限（适合 AppImage / 单文件）"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }

                SettingsSegment {
                    Layout.preferredWidth: 230
                    options: [
                        { key: "file", label: "单文件" },
                        { key: "dir",  label: "整个应用目录" }
                    ]
                    value: DesktopAppConfig.copyMode
                    onPicked: function (k) { DesktopAppConfig.copyMode = k; }
                }
            }
        }

        // ---- 4. Desktop entry metadata & install action ---------------------
        SectionHeader {
            Layout.leftMargin: 4
            section: "4. Desktop 快捷方式信息"
        }

        SettingsGroup {
            SettingsField {
                label: "应用名称"
                labelWidth: 132
                value: DesktopAppConfig.appName
                placeholder: "例如：Clash Verge / Cursor"
                onValueEdited: function (v) { DesktopAppConfig.appName = v; }
            }

            SettingsField {
                label: "快捷方式 ID"
                labelWidth: 132
                mono: true
                value: DesktopAppConfig.slug
                placeholder: "自动生成（英文/数字/短横线）"
                onValueEdited: function (v) { DesktopAppConfig.slug = v; }
            }

            SettingsField {
                label: "应用简介"
                labelWidth: 132
                value: DesktopAppConfig.comment
                placeholder: "可选描述"
                onValueEdited: function (v) { DesktopAppConfig.comment = v; }
            }

            SettingsField {
                label: "启动参数"
                labelWidth: 132
                mono: true
                value: DesktopAppConfig.execArgs
                placeholder: "可选，例如：--ozone-platform=wayland"
                onValueEdited: function (v) { DesktopAppConfig.execArgs = v; }
            }

            SettingsField {
                label: "窗口类 (WMClass)"
                labelWidth: 132
                mono: true
                value: DesktopAppConfig.wmClass
                placeholder: "用于底栏图标匹配（可选）"
                onValueEdited: function (v) { DesktopAppConfig.wmClass = v; }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                height: 1
                color: Theme.separator
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                Layout.rightMargin: 14
                Layout.topMargin: 8
                Layout.bottomMargin: 8
                spacing: 6

                Text {
                    text: "应用分类"
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontLg
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: DesktopAppConfig.categoryOptions
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool activeCat: DesktopAppConfig.category === modelData.key
                            implicitWidth: catTxt.implicitWidth + 16
                            height: 26
                            radius: Theme.radiusPill
                            color: activeCat ? Theme.accent
                                             : (catHover.hovered ? Theme.overlay14 : Theme.overlay0A)
                            border.width: 1
                            border.color: activeCat ? Theme.accent : Theme.border

                            HoverHandler { id: catHover }

                            Text {
                                id: catTxt
                                anchors.centerIn: parent
                                text: modelData.label
                                color: activeCat ? Theme.white : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DesktopAppConfig.category = modelData.key
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: 14
                height: 1
                color: Theme.separator
            }

            SettingsRow {
                Layout.fillWidth: true
                title: "在终端中运行"
                subtitle: "命令行工具开启此项，图形界面程序保持关闭"
                hasSwitch: true
                switchOn: DesktopAppConfig.runInTerminal
                divider: true
                onSwitchToggled: function (v) { DesktopAppConfig.runInTerminal = v; }
            }

            SettingsRow {
                Layout.fillWidth: true
                title: "创建后自动固定到底栏 (Dock)"
                subtitle: "写入 ~/.local/share/applications/ 后立即固定到程序坞"
                hasSwitch: true
                switchOn: DesktopAppConfig.pinToDock
                onSwitchToggled: function (v) { DesktopAppConfig.pinToDock = v; }
            }
        }

        // ---- action bar + fixed-height inline feedback (zero layout shift) --
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 48
            radius: Theme.radiusCard
            color: DesktopAppConfig.error !== ""
                   ? "#22FF6B63"
                   : (DesktopAppConfig.statusKind === "success" ? "#1E34C759" : Theme.glassRaised)
            border.width: 1
            border.color: DesktopAppConfig.error !== ""
                          ? "#66FF6B63"
                          : (DesktopAppConfig.statusKind === "success" ? "#6634C759" : Theme.border)
            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
            Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

            RowLayout {
                anchors { fill: parent; leftMargin: 14; rightMargin: 12 }
                spacing: 8

                // Status indicator dot
                Rectangle {
                    Layout.preferredWidth: 8
                    Layout.preferredHeight: 8
                    radius: 4
                    opacity: (DesktopAppConfig.error !== "" || DesktopAppConfig.notice !== "") ? 1.0 : 0.0
                    color: DesktopAppConfig.error !== ""
                           ? "#FF6B63"
                           : (DesktopAppConfig.statusKind === "success" ? "#34C759" : Theme.accent)
                    Behavior on opacity { NumberAnimation { duration: Motion.animFast } }
                    Behavior on color { ColorAnimation { duration: Motion.animFast } }
                }

                Text {
                    Layout.fillWidth: true
                    text: DesktopAppConfig.error !== ""
                          ? DesktopAppConfig.error
                          : (DesktopAppConfig.notice !== ""
                             ? DesktopAppConfig.notice
                             : "将复制二进制到目标目录并写入 ~/.local/share/applications/")
                    color: DesktopAppConfig.error !== ""
                           ? "#FF6B63"
                           : (DesktopAppConfig.statusKind === "success" ? "#34C759" : Theme.textMuted)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                    font.weight: (DesktopAppConfig.error !== "" || DesktopAppConfig.statusKind === "success")
                                 ? Font.Medium : Font.Normal
                    elide: Text.ElideMiddle
                }

                SettingsButton {
                    visible: DesktopAppConfig.statusKind === "success"
                             && DesktopAppConfig.error === ""
                             && DesktopAppConfig.lastInstalledEntry !== null
                    text: "立即启动"
                    implicitWidth: 74
                    implicitHeight: 28
                    onClicked: DesktopAppConfig.launchManaged(DesktopAppConfig.lastInstalledEntry)
                }

                SettingsButton {
                    text: "重置"
                    implicitWidth: 56
                    implicitHeight: 28
                    enabled: !DesktopAppConfig.installing
                    onClicked: DesktopAppConfig.resetForm()
                }

                // Primary install button with inline success confirmation
                Rectangle {
                    id: createBtn
                    readonly property bool canRun: !DesktopAppConfig.installing
                                                   && DesktopAppConfig.sourcePath !== ""
                                                   && DesktopAppConfig.targetDir !== ""
                                                   && DesktopAppConfig.appName !== ""
                    implicitWidth: Math.max(138, createLbl.implicitWidth + 24)
                    implicitHeight: 30
                    radius: Theme.radiusChip
                    opacity: canRun || DesktopAppConfig.justCreated ? 1.0 : 0.45
                    color: DesktopAppConfig.justCreated
                           ? "#34C759"
                           : (canRun ? (createHover.hovered ? Theme.accentHi : Theme.accent) : Theme.overlay10)
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    Behavior on opacity { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: createHover }

                    Text {
                        id: createLbl
                        anchors.centerIn: parent
                        text: DesktopAppConfig.installing
                              ? "正在安装…"
                              : (DesktopAppConfig.justCreated ? "✓ 创建成功" : "复制并创建 Desktop")
                        color: Theme.white
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: createBtn.canRun
                        cursorShape: createBtn.canRun ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: DesktopAppConfig.installApp()
                    }
                }
            }
        }

        // ---- 5. Managed custom .desktop entries -----------------------------
        SectionHeader {
            Layout.leftMargin: 4
            Layout.topMargin: 6
            section: "已创建的自定义应用（" + DesktopAppConfig.managedApps.length + "）"
        }

        SettingsGroup {
            SettingsRow {
                Layout.fillWidth: true
                visible: DesktopAppConfig.managedApps.length === 0
                title: "尚未创建自定义应用"
                subtitle: "在上方选择下载好的二进制文件即可一键复制并生成 .desktop 快捷方式"
            }

            Repeater {
                model: DesktopAppConfig.managedApps
                delegate: Item {
                    required property var modelData
                    required property int index
                    Layout.fillWidth: true
                    implicitHeight: 56

                    RowLayout {
                        anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 34
                            radius: 8
                            color: Theme.overlay0A
                            border.width: 1
                            border.color: Theme.border

                            Image {
                                anchors.centerIn: parent
                                width: 24
                                height: 24
                                sourceSize.width: 48
                                sourceSize.height: 48
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                cache: false
                                source: modelData.iconPath !== ""
                                        ? DesktopAppConfig.fileUrl(modelData.iconPath)
                                        : Theme.themedIcon("application-x-executable-symbolic",
                                            "/usr/share/icons/Adwaita/symbolic/mimetypes/application-x-executable-symbolic.svg")
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: modelData.name
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMd
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: modelData.binaryPath || modelData.desktopPath
                                color: Theme.textMuted
                                font.family: Theme.monoFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideMiddle
                            }
                        }

                        SettingsButton {
                            text: "启动"
                            implicitWidth: 52
                            implicitHeight: 26
                            onClicked: DesktopAppConfig.launchManaged(modelData)
                        }

                        SettingsButton {
                            text: "固定"
                            implicitWidth: 52
                            implicitHeight: 26
                            onClicked: DesktopAppConfig.pinManaged(modelData)
                        }

                        SettingsButton {
                            text: "删除"
                            danger: true
                            implicitWidth: 52
                            implicitHeight: 26
                            enabled: !DesktopAppConfig.removing
                            onClicked: DesktopAppConfig.removeManaged(modelData, true)
                        }
                    }

                    Rectangle {
                        visible: index < DesktopAppConfig.managedApps.length - 1
                        anchors { left: parent.left; leftMargin: 14; right: parent.right; bottom: parent.bottom }
                        height: 1
                        color: Theme.separator
                    }
                }
            }
        }
        }
    }
}
