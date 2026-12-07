// SettingsPanel.qml — Clarity Settings, laid out like macOS System Settings:
// a grouped sidebar of coloured category tiles on the left and card-style
// setting groups on the right. Covers appearance, wallpaper, dock, displays,
// network, bluetooth, notifications, sound, keyboard, trackpad, fonts,
// language & region and about.
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "../components"

PanelWindow {
    id: panel

    visible: ShellState.settingsOpen
    WlrLayershell.namespace: "clarity-settings"
    // Top layer: the drag layer (Overlay) must sit above this window, and a
    // sibling surface can never be raised above its own root within a layer.
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    readonly property int defaultWidth: 900
    readonly property int defaultHeight: 620
    readonly property real screenW: panel.screen ? panel.screen.width : 1920
    readonly property real screenH: panel.screen ? panel.screen.height : 1200

    // Frame geometry lives in ShellState: SettingsDragLayer is a separate
    // top-level surface and moves this window by rewriting these values.
    anchors { top: true; left: true }
    margins {
        top: ShellState.settingsWinY
        left: ShellState.settingsWinX
    }
    implicitWidth: ShellState.settingsWinW
    implicitHeight: ShellState.settingsWinH
    color: "transparent"

    HyprlandFocusGrab {
        windows: [panel]
        active: panel.visible
        // A layer surface's grab is cleared on map/focus transitions; closing
        // on that made the window vanish right after opening. Close only via
        // the traffic light, ⌘, or Escape.
        onCleared: {}
    }



    property string current: "appearance"
    property string search: ""

    // ---- sidebar model ------------------------------------------------------
    readonly property var navGroups: [
        [
            { key: "about", label: "关于本机", name: "help-about-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/actions/help-about-symbolic.svg", color: "#0A84FF" }
        ],
        [
            { key: "network",   label: "网络", name: "network-wireless-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/devices/network-wireless-symbolic.svg", color: "#0A84FF" },
            { key: "bluetooth", label: "蓝牙", name: "bluetooth-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/devices/bluetooth-symbolic.svg", color: "#0A84FF" }
        ],
        [
            { key: "appearance", label: "外观",         name: "video-display-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/devices/video-display-symbolic.svg",                 color: "#1C1C1E" },
            { key: "wallpaper",  label: "墙纸",         name: "preferences-desktop-wallpaper-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/legacy/preferences-desktop-wallpaper-symbolic.svg", color: "#5E5CE6" },
            { key: "dock",       label: "桌面与程序坞", name: "user-desktop-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/places/user-desktop-symbolic.svg",                  color: "#30B0C7" },
            { key: "apps",       label: "应用快捷方式", name: "view-app-grid-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/actions/view-app-grid-symbolic.svg",              color: "#34C759" },
            { key: "displays",   label: "显示器",       name: "preferences-desktop-display-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/legacy/preferences-desktop-display-symbolic.svg",   color: "#5856D6" }
        ],
        [
            { key: "notifications", label: "通知", name: "preferences-system-notifications-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/legacy/preferences-system-notifications-symbolic.svg", color: "#FF3B30" },
            { key: "sound",         label: "声音", name: "audio-volume-high-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg",                  color: "#FF2D55" }
        ],
        [
            { key: "keyboard", label: "键盘",   name: "preferences-desktop-keyboard-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/legacy/preferences-desktop-keyboard-symbolic.svg", color: "#8E8E93" },
            { key: "touchpad", label: "触摸板", name: "input-touchpad-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/devices/input-touchpad-symbolic.svg",                color: "#48484A" },
            { key: "fonts",    label: "字体",   name: "font-x-generic-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/mimetypes/font-x-generic-symbolic.svg",                color: "#AF52DE" }
        ],
        [
            { key: "language", label: "语言与地区", name: "preferences-desktop-locale-symbolic", icon: "/usr/share/icons/Adwaita/symbolic/legacy/preferences-desktop-locale-symbolic.svg", color: "#636366" }
        ]
    ]

    readonly property var pageTitles: ({
        about: "关于本机", network: "网络", bluetooth: "蓝牙",
        appearance: "外观", wallpaper: "墙纸", dock: "桌面与程序坞", apps: "应用快捷方式", displays: "显示器",
        notifications: "通知", sound: "声音",
        keyboard: "键盘", touchpad: "触摸板", fonts: "字体",
        language: "语言与地区"
    })

    function navMatch(item) {
        if (panel.search === "")
            return true;
        return item.label.toLowerCase().indexOf(panel.search.toLowerCase()) >= 0;
    }

    function groupVisible(items) {
        for (var i = 0; i < items.length; i++) {
            if (panel.navMatch(items[i]))
                return true;
        }
        return false;
    }

    // ---- wallpapers ---------------------------------------------------------
    property var wallpapers: []

    function fileUrl(path) {
        var parts = String(path || "").split("/");
        for (var i = 0; i < parts.length; i++)
            parts[i] = encodeURIComponent(parts[i]);
        return "file://" + parts.join("/");
    }

    Process {
        id: wpList
        command: ["sh", "-c", "ls -1 \"$HOME/.config/hypr/wallpapers\"/*.png \"$HOME/.config/hypr/wallpapers\"/*.jpg \"$HOME/.config/hypr/wallpapers\"/*.jpeg \"$HOME/.config/hypr/wallpapers\"/*.webp 2>/dev/null"]
        stdout: StdioCollector { id: wpOut }
        onExited: {
            var lines = String(wpOut.text || "").split("\n");
            var list = [];
            for (var i = 0; i < lines.length; i++) {
                var l = lines[i].trim();
                if (l !== "")
                    list.push(l);
            }
            panel.wallpapers = list;
        }
    }

    Process {
        id: wpApply
        property string _pendingPath: ""
        command: ["sh", "-c", "true"]
        function applyTo(path) {
            var p = String(path || "");
            if (p === "")
                return;
            if (running) {
                _pendingPath = p;
                return;
            }
            _pendingPath = "";
            command = ["sh", "-c",
                "for m in $(hyprctl monitors -j | jq -r '.[].name'); do "
                + "hyprctl hyprpaper wallpaper \"$m,$1\" >/dev/null 2>&1; done",
                "_", p];
            running = true;
        }
        onExited: {
            if (_pendingPath !== "") {
                var next = _pendingPath;
                _pendingPath = "";
                applyTo(next);
            }
        }
    }

    // ---- about / compositor version ----------------------------------------
    property string hyprlandVersion: "Hyprland"

    Process {
        id: hyprVerProc
        command: ["hyprctl", "version", "-j"]
        stdout: StdioCollector { id: hyprVerOut }
        onExited: function (code) {
            if (code !== 0)
                return;
            try {
                var d = JSON.parse(String(hyprVerOut.text || "{}"));
                var v = d.version || (d.tag ? String(d.tag).replace(/^v/, "") : "");
                if (v !== "")
                    panel.hyprlandVersion = "Hyprland " + v;
            } catch (e) {}
        }
    }

    // ---- fonts --------------------------------------------------------------
    property var fontFamilies: []
    property string fontPick: ""
    property string fontSearch: ""

    Process {
        id: fontList
        command: ["sh", "-c", "fc-list : family | sed 's/,.*//' | sort -u"]
        stdout: StdioCollector { id: fontOut }
        onExited: {
            var lines = String(fontOut.text || "").split("\n");
            var list = [];
            for (var i = 0; i < lines.length; i++) {
                var l = lines[i].trim();
                if (l !== "")
                    list.push(l);
            }
            panel.fontFamilies = list;
        }
    }

    // ---- displays -----------------------------------------------------------
    property string monitorName: "—"
    property int monitorW: 0
    property int monitorH: 0
    property real monitorRefresh: 0
    property real monitorScale: 1

    Process {
        id: monGet
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector { id: monOut }
        onExited: {
            try {
                var list = JSON.parse(String(monOut.text || "[]"));
                for (var i = 0; i < list.length; i++) {
                    if (list[i].focused) {
                        panel.monitorName = list[i].name;
                        panel.monitorW = list[i].width;
                        panel.monitorH = list[i].height;
                        panel.monitorRefresh = list[i].refreshRate;
                        panel.monitorScale = list[i].scale;
                        break;
                    }
                }
            } catch (e) {}
        }
    }

    // ---- locale / timezone --------------------------------------------------
    property string localeLine: ""
    property string timezoneLine: ""

    Process {
        id: localeInfo
        command: ["sh", "-c", "locale | grep '^LANG=' | cut -d= -f2; timedatectl show -p Timezone --value 2>/dev/null"]
        stdout: StdioCollector { id: localeOut }
        onExited: {
            var lines = String(localeOut.text || "").split("\n");
            panel.localeLine = (lines[0] || "").trim();
            panel.timezoneLine = (lines[1] || "").trim();
        }
    }

    // ---- touchpad -----------------------------------------------------------
    readonly property string homeDir: String(Quickshell.env("HOME") || "")
    readonly property string cacheDir: {
        var xdg = String(Quickshell.env("XDG_CACHE_HOME") || "");
        return xdg !== "" ? xdg : (panel.homeDir + "/.cache");
    }
    readonly property string touchpadStatePath: panel.cacheDir + "/hypr_touchpad_state"

    property bool hasTouchpad: false
    property bool touchpadEnabled: true
    property bool touchpadBusy: false

    Process {
        id: tpDetect
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector { id: tpDetectOut }
        onExited: function (code) {
            if (code !== 0)
                return;
            try {
                var d = JSON.parse(String(tpDetectOut.text || "{}"));
                var mice = d.mice || [];
                var found = false;
                for (var i = 0; i < mice.length; i++) {
                    if (mice[i] && /touchpad/i.test(String(mice[i].name || ""))) {
                        found = true;
                        break;
                    }
                }
                panel.hasTouchpad = found;
            } catch (e) {}
        }
    }

    Process {
        id: tpRead
        command: ["sh", "-c", "cat \"$1\" 2>/dev/null", "_", panel.touchpadStatePath]
        stdout: StdioCollector { id: tpReadOut }
        onExited: panel.touchpadEnabled = String(tpReadOut.text || "").trim() !== "off"
    }

    Process {
        id: touchpadToggle
        command: ["sh", panel.homeDir + "/.config/hypr/scripts/touchpad-toggle.sh"]
        onStarted: panel.touchpadBusy = true
        onExited: {
            panel.touchpadBusy = false;
            tpRead.running = true;
        }
    }

    // ---- lifecycle ----------------------------------------------------------
    // Page data is fetched on demand and cached across visits: opening the
    // window or switching pages must not spawn a batch of processes. Fonts and
    // locale are one-shot; wallpaper listings and display state refresh on
    // each visit because they can change externally.
    function ensurePage(key) {
        if (key === "about") {
            if (panel.hyprlandVersion === "Hyprland" && !hyprVerProc.running)
                hyprVerProc.running = true;
        } else if (key === "wallpaper") {
            wpList.running = true;
        } else if (key === "displays") {
            monGet.running = true;
        } else if (key === "touchpad") {
            tpDetect.running = true;
            tpRead.running = true;
        } else if (key === "fonts") {
            if (panel.fontFamilies.length === 0)
                fontList.running = true;
        } else if (key === "language") {
            localeInfo.running = true;
        }
    }

    Connections {
        target: panel
        function onCurrentChanged() { panel.ensurePage(panel.current); }
    }

    onVisibleChanged: {
        if (visible) {
            if (!ShellState.settingsGeometryInit) {
                ShellState.settingsWinW = panel.defaultWidth;
                ShellState.settingsWinH = panel.defaultHeight;
                ShellState.settingsWinX = Math.round(Math.max(16, (panel.screenW - panel.defaultWidth) / 2));
                ShellState.settingsWinY = Math.round(Math.max(16, (panel.screenH - panel.defaultHeight) / 2));
                ShellState.settingsGeometryInit = true;
            }
            panel.ensurePage(panel.current);
        }
    }

    function close() {
        ShellState.settingsOpen = false;
    }

    function applyKeyRepeat() {
        Quickshell.execDetached(["hyprctl", "eval",
            "hl.config({input={repeat_rate=" + ShellState.keyRepeatRate
            + ",repeat_delay=" + ShellState.keyRepeatDelay + "}})"]);
    }

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: {
            if (panel.fontPick !== "")
                panel.fontPick = "";
            else
                panel.close();
        }
        Keys.onPressed: function (ev) {
            if ((ev.modifiers & Qt.ControlModifier) && ev.key === Qt.Key_W) {
                ev.accepted = true;
                panel.close();
            }
        }
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        // ---- window frame ----------------------------------------------
        // The visual title strip; input (drag + traffic lights) lives in
        // dragLayer so the strip is a solid input region on a surface that
        // does not move while dragging.
        Item {
            id: titleBar
            anchors { top: parent.top; left: parent.left; right: parent.right }
            height: 36
            z: 5

            Text {
                anchors.centerIn: parent
                text: "设置"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                font.weight: Font.Medium
            }
        }

        RowLayout {
            anchors { fill: parent; topMargin: 36 }
            spacing: 0

            // ================= sidebar ======================================
            Rectangle {
                Layout.fillHeight: true
                Layout.preferredWidth: 250
                Layout.minimumWidth: 250
                Layout.maximumWidth: 250
                color: Theme.glassDeeper
                radius: Theme.radiusPopover

                // flatten the inner (right) corners
                Rectangle {
                    anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                    width: Theme.radiusPopover
                    color: parent.color
                }

                ColumnLayout {
                    anchors { fill: parent; topMargin: 14; leftMargin: 10; rightMargin: 10 }
                    spacing: 8

                    // search
                    Rectangle {
                        Layout.fillWidth: true
                        height: 30
                        radius: 7
                        color: Theme.overlay0A
                        border.width: 1
                        border.color: Theme.border

                        RowLayout {
                            anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                            spacing: 6

                            Image {
                                Layout.preferredWidth: 12
                                Layout.preferredHeight: 12
                                sourceSize.width: 24
                                sourceSize.height: 24
                                fillMode: Image.PreserveAspectFit
                                opacity: 0.6
                                source: Theme.themedIcon("system-search-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/actions/system-search-symbolic.svg")
                            }

                            TextInput {
                                id: searchField
                                Layout.fillWidth: true
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                selectByMouse: true
                                onTextChanged: panel.search = text
                                Keys.onEscapePressed: text = ""

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: searchField.text === ""
                                    text: "搜索"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSm
                                }
                            }
                        }
                    }

                    Flickable {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: navCol.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: navCol
                            width: parent.width
                            spacing: 8

                            Repeater {
                                model: panel.navGroups

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    visible: panel.groupVisible(modelData)
                                    spacing: 2

                                    Repeater {
                                        model: modelData

                                        Rectangle {
                                            Layout.fillWidth: true
                                            height: 32
                                            radius: 6
                                            visible: panel.navMatch(modelData)
                                            readonly property bool active: panel.current === modelData.key
                                            color: active ? Theme.accent
                                                          : (navHover.hovered ? Theme.overlay14 : "transparent")
                                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                            HoverHandler { id: navHover }

                                            RowLayout {
                                                anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                                spacing: 8

                                                Rectangle {
                                                    Layout.preferredWidth: 20
                                                    Layout.preferredHeight: 20
                                                    radius: 5
                                                    color: modelData.color

                                                    TintedIcon {
                                                        anchors { fill: parent; margins: 4 }
                                                        tint: "white"
                                                        source: Theme.themedIcon(modelData.name, modelData.icon)
                                                    }
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: modelData.label
                                                    color: parent.parent.active ? Theme.textOnAccent : Theme.textPrimary
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontMd
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    panel.current = modelData.key;
                                                    panel.fontPick = "";
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle { Layout.fillHeight: true; width: 1; color: Theme.separator }

            // ================= content ======================================
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // title bar
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 28
                    Layout.rightMargin: 20
                    Layout.topMargin: 18
                    spacing: 8

                    Text {
                        text: panel.pageTitles[panel.current] || ""
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: 19
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }
                }

                Flickable {
                    id: contentFlick
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.topMargin: 12
                    Layout.leftMargin: 28
                    Layout.rightMargin: 24
                    Layout.bottomMargin: 18
                    clip: true
                    contentWidth: width
                    contentHeight: pages.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: pages
                        width: parent.width
                        spacing: Theme.spaceMd

                        // ============ ABOUT =================================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "about"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow { Layout.fillWidth: true; title: "Clarity Shell"; subtitle: "桌面外壳 · Quickshell"; valueText: "v4.3"; divider: true }
                                SettingsRow { Layout.fillWidth: true; title: "窗口管理"; subtitle: "自由重叠窗口 · 点击聚焦 · clarity-wm 原生引擎"; valueText: panel.hyprlandVersion }
                            }

                            SettingsGroup {
                                SettingsRow { Layout.fillWidth: true; title: "窗口配置"; subtitle: "~/.config/hypr/hyprland.lua"; divider: true }
                                SettingsRow { Layout.fillWidth: true; title: "界面配置"; subtitle: "~/.config/quickshell/clarity-shell" }
                            }

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "重新加载外壳"
                                    subtitle: "重新载入 QML，设置保持不变"
                                    clickable: true
                                    chevron: true
                                    onClicked: {
                                        ShellState.flushSettingsRequested();
                                        Quickshell.reload(false);
                                    }
                                }
                            }
                                }
                            }
                        }

                        // ============ NETWORK ===============================
                        // Adapter list + per-adapter IPv4/IPv6 editor. State and
                        // nmcli I/O live in NetConfig (a singleton), so switching
                        // pages does not lose the selection or unsaved edits.
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "network"
                            visible: active
                            onActiveChanged: if (active) NetConfig.activate()
                            sourceComponent: Component {
                                NetworkSettingsPage { }
                            }
                        }

                        // ============ BLUETOOTH =============================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "bluetooth"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "蓝牙"
                                    subtitle: !NetState.hasBt ? "未检测到适配器"
                                              : (NetState.btEnabled ? "已开启" : "已关闭")
                                    hasSwitch: NetState.hasBt
                                    switchOn: NetState.hasBt && NetState.btEnabled
                                    onSwitchToggled: function (v) { if (NetState.hasBt) NetBus.btPower(v); }
                                }
                            }

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "打开蓝牙面板"
                                    subtitle: "配对、连接和断开设备"
                                    clickable: true
                                    chevron: true
                                    onClicked: ShellState.openOnly("network")
                                }
                            }
                                }
                            }
                        }

                        // ============ APPEARANCE ============================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "appearance"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            Text {
                                Layout.fillWidth: true
                                text: "所有面板、Dock、菜单和 clarity-wm 原生标题栏会立即换色，并自动保存到 settings.json。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "外观模式"
                                    subtitle: "深色 / 浅色 / 暖色"
                                    valueText: Theme.variant === "dark" ? "深色"
                                             : (Theme.variant === "light" ? "浅色" : "暖色")
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 40
                                radius: Theme.radiusButton
                                color: Theme.overlay0A
                                border.width: 1
                                border.color: Theme.border

                                RowLayout {
                                    anchors { fill: parent; margins: 3 }
                                    spacing: 3

                                    Repeater {
                                        model: [["dark", "深色"], ["light", "浅色"], ["warm", "暖色"]]

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: Theme.radiusChip
                                            readonly property bool active: Theme.variant === modelData[0]
                                            color: active ? Theme.accentSoft
                                                          : (tHover.hovered ? Theme.overlay18 : "transparent")
                                            border.width: active ? 1 : 0
                                            border.color: Theme.accentBorder
                                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                            HoverHandler { id: tHover }

                                            Text {
                                                anchors.centerIn: parent
                                                text: modelData[1]
                                                color: parent.active ? Theme.textPrimary : Theme.textSecondary
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontMd
                                                font.weight: parent.active ? Font.DemiBold : Font.Normal
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: Theme.variant = modelData[0]
                                            }
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spaceSm

                                Repeater {
                                    model: ["dark", "light", "warm"]

                                    Rectangle {
                                        readonly property bool active: Theme.variant === modelData
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 84
                                        radius: Theme.radiusCard
                                        color: Theme.palettes[modelData] ? Theme.palettes[modelData].glass : "transparent"
                                        border.width: active ? 2 : 1
                                        border.color: active
                                                      ? (Theme.palettes[modelData] ? Theme.palettes[modelData].accent : Theme.accent)
                                                      : (cardHover.hovered ? Theme.borderHover
                                                         : (Theme.palettes[modelData] ? Theme.palettes[modelData].border : Theme.border))
                                        HoverHandler { id: cardHover }

                                        Column {
                                            anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                                            spacing: 4

                                            Text {
                                                text: modelData === "dark" ? "Liquid Obsidian"
                                                      : (modelData === "light" ? "Daylight" : "Parchment")
                                                color: Theme.palettes[modelData] ? Theme.palettes[modelData].textPrimary : Theme.textPrimary
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontSm
                                                font.weight: Font.Medium
                                            }

                                            Text {
                                                text: modelData === "dark" ? "冷调深色玻璃"
                                                      : (modelData === "light" ? "冷调日光玻璃" : "暖调羊皮纸")
                                                color: Theme.palettes[modelData] ? Theme.palettes[modelData].textMuted : Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontXs
                                            }
                                        }

                                        Rectangle {
                                            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                            width: 14
                                            height: 14
                                            radius: 7
                                            color: Theme.palettes[modelData] ? Theme.palettes[modelData].accent : Theme.accent
                                            border.width: parent.active ? 2 : 0
                                            border.color: Theme.palettes[modelData] ? Theme.palettes[modelData].textPrimary : Theme.textPrimary
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: Theme.variant = modelData
                                        }
                                    }
                                }
                            }
                                }
                            }
                        }

                        // ============ WALLPAPER =============================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "wallpaper"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "当前墙纸"
                                    subtitle: ShellState.wallpaperPath !== ""
                                              ? ShellState.wallpaperPath
                                              : "hyprpaper.conf 中配置的壁纸"
                                    valueText: ShellState.wallpaperPath !== ""
                                               ? String(ShellState.wallpaperPath).split("/").pop() : ""
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: "点击缩略图立即应用（所有显示器）。选择会被记住，并在外壳下次启动时重新应用；新壁纸放进 ~/.config/hypr/wallpapers 即可出现在这里。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 10

                                Repeater {
                                    model: panel.wallpapers

                                    Rectangle {
                                        width: 176
                                        height: 99
                                        radius: 8
                                        clip: true
                                        readonly property bool selected: ShellState.wallpaperPath === modelData
                                        color: Theme.overlay0A
                                        border.width: selected ? 2 : 1
                                        border.color: selected ? Theme.accent : Theme.border

                                        Image {
                                            anchors.fill: parent
                                            source: panel.fileUrl(modelData)
                                            sourceSize.width: 352
                                            sourceSize.height: 198
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            smooth: true
                                        }

                                        Rectangle {
                                            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                                            height: 22
                                            color: "#B0000000"

                                            Text {
                                                anchors { fill: parent; leftMargin: 8 }
                                                verticalAlignment: Text.AlignVCenter
                                                text: String(modelData).split("/").pop()
                                                color: "#FFFFFF"
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontXs
                                                elide: Text.ElideMiddle
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                ShellState.wallpaperPath = modelData;
                                                wpApply.applyTo(modelData);
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: panel.wallpapers.length === 0
                                text: "wallpapers 目录里没有图片。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                            }
                                }
                            }
                        }

                        // ============ DESKTOP & DOCK ========================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "dock"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "图标大小"
                                    valueLabel: ShellState.dockIconSize + " px"
                                    value: (ShellState.dockIconSize - 24) / 16.0
                                    onMoved: function (v) { ShellState.dockIconSize = Math.round(24 + v * 16) }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: "Dock 高度固定为 48 px。图标变大时一屏能放下的应用会变少，最小化窗口的缩略图也按同一比例绘制。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }
                                }
                            }
                        }

                        // ============ DISPLAYS ==============================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "displays"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow { Layout.fillWidth: true; title: "显示器"; subtitle: "当前聚焦输出"; valueText: panel.monitorName; divider: true }
                                SettingsRow { Layout.fillWidth: true; title: "分辨率"; valueText: panel.monitorW + " × " + panel.monitorH; divider: true }
                                SettingsRow { Layout.fillWidth: true; title: "刷新率"; valueText: Math.round(panel.monitorRefresh) + " Hz"; divider: true }
                                SettingsRow { Layout.fillWidth: true; title: "缩放"; valueText: panel.monitorScale.toFixed(2) + "×" }
                            }

                            SettingsGroup {
                                visible: PowerState.hasBacklight
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "亮度"
                                    valueLabel: Math.max(1, Math.round(PowerState.brightness * 100)) + "%"
                                    value: PowerState.brightness
                                    onMoved: function (v) {
                                        PowerBus.setBrightness(Math.max(0.01, v));
                                    }
                                }
                            }
                                }
                            }
                        }

                        // ============ NOTIFICATIONS =========================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "notifications"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "免打扰"
                                    subtitle: "通知仍会收进通知中心，但不弹出卡片"
                                    hasSwitch: true
                                    switchOn: ShellState.dndEnabled
                                    onSwitchToggled: function (v) { ShellState.dndEnabled = v }
                                }
                            }

                            SettingsGroup {
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "同时显示的卡片"
                                    valueLabel: ShellState.toastCount + " 张"
                                    value: (ShellState.toastCount - 2) / 6.0
                                    onMoved: function (v) { ShellState.toastCount = Math.round(2 + v * 6) }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: "超出的通知不会消失，会收进通知中心。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }
                                }
                            }
                        }

                        // ============ SOUND =================================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "sound"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            Text {
                                Layout.fillWidth: true
                                text: "输出"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                font.weight: Font.Medium
                            }

                            SettingsGroup {
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "输出音量"
                                    valueLabel: Math.round(AudioState.sinkVolume * 100) + "%"
                                    value: AudioState.sinkVolume
                                    onMoved: function (v) { AudioBus.setSinkVolume(v) }
                                }
                                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "输出静音"
                                    subtitle: AudioState.sinkName || "无输出设备"
                                    hasSwitch: true
                                    switchOn: AudioState.sinkMuted
                                    onSwitchToggled: AudioBus.toggleSinkMute()
                                }
                            }

                            SettingsGroup {
                                visible: AudioState.sinkList.length > 0

                                Repeater {
                                    model: AudioState.sinkList

                                    SettingsRow {
                                        Layout.fillWidth: true
                                        title: modelData.label
                                        subtitle: modelData.isDefault ? "当前默认输出设备" : "点击切换为输出设备"
                                        valueText: modelData.isDefault ? "✓ 已选" : ""
                                        clickable: true
                                        divider: index < AudioState.sinkList.length - 1
                                        onClicked: AudioBus.setDefaultSink(modelData.id)
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.topMargin: 4
                                text: "输入"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                font.weight: Font.Medium
                            }

                            SettingsGroup {
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "输入音量"
                                    valueLabel: Math.round(AudioState.sourceVolume * 100) + "%"
                                    value: AudioState.sourceVolume
                                    onMoved: function (v) { AudioBus.setSourceVolume(v) }
                                }
                                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "麦克风静音"
                                    subtitle: AudioState.sourceName || "无输入设备"
                                    hasSwitch: true
                                    switchOn: AudioState.sourceMuted
                                    onSwitchToggled: AudioBus.toggleSourceMute()
                                }
                            }

                            SettingsGroup {
                                visible: AudioState.sourceList.length > 0

                                Repeater {
                                    model: AudioState.sourceList

                                    SettingsRow {
                                        Layout.fillWidth: true
                                        title: modelData.label
                                        subtitle: modelData.isDefault ? "当前默认输入设备" : "点击切换为输入设备"
                                        valueText: modelData.isDefault ? "✓ 已选" : ""
                                        clickable: true
                                        divider: index < AudioState.sourceList.length - 1
                                        onClicked: AudioBus.setDefaultSource(modelData.id)
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.topMargin: 4
                                visible: AudioState.streamNodes.length > 0
                                text: "应用音量"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                font.weight: Font.Medium
                            }

                            SettingsGroup {
                                visible: AudioState.streamNodes.length > 0

                                Repeater {
                                    model: AudioState.streamNodes

                                    SettingsSlider {
                                        Layout.fillWidth: true
                                        title: AudioState.streamLabel(modelData)
                                        valueLabel: Math.round(((modelData && modelData.audio) ? modelData.audio.volume : 0) * 100) + "%"
                                        value: (modelData && modelData.audio) ? modelData.audio.volume : 0
                                        onMoved: function (v) {
                                            if (modelData)
                                                AudioBus.setStreamVolume(modelData.id, v);
                                        }
                                    }
                                }
                            }
                                }
                            }
                        }

                        // ============ KEYBOARD ==============================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "keyboard"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "按键重复速度"
                                    valueLabel: ShellState.keyRepeatRate + " / 秒"
                                    value: (ShellState.keyRepeatRate - 10) / 70.0
                                    onMoved: function (v) {
                                        ShellState.keyRepeatRate = Math.round(10 + v * 70);
                                        panel.applyKeyRepeat();
                                    }
                                }
                                SettingsSlider {
                                    Layout.fillWidth: true
                                    title: "重复前延迟"
                                    valueLabel: ShellState.keyRepeatDelay + " ms"
                                    value: (ShellState.keyRepeatDelay - 100) / 900.0
                                    onMoved: function (v) {
                                        ShellState.keyRepeatDelay = Math.round(100 + v * 900);
                                        panel.applyKeyRepeat();
                                    }
                                }
                            }

                            SettingsGroup {
                                Repeater {
                                    model: [
                                        ["⌘ Space", "启动器"],
                                        ["⌘ Return", "终端"],
                                        ["⌘ E", "文件管理器"],
                                        ["⌘ Q", "关闭窗口"],
                                        ["⌘ M / ⌘ ⇧ M", "最小化到 Dock / 还原"],
                                        ["⌘ Tab / ⌘ ⇧ Tab", "窗口切换器"],
                                        ["⌃ ← / ⌃ →", "上一个 / 下一个工作区"],
                                        ["⌘ 1–4", "切换到工作区 1–4"],
                                        ["⌘ ← / → / ↑ / ↓", "左右分屏 / 四分屏 / 最大化 / 还原"],
                                        ["⌃ ⌘ F", "最大化（保留 Dock）"],
                                        ["⌃ ⌘ ⇧ F", "真全屏"],
                                        ["⌘ ⇧ 3 / ⌘ ⇧ 4", "全屏截图 / 区域截图"],
                                        ["⌘ ⇧ V", "剪贴板历史"],
                                        ["⌘ N", "通知中心"],
                                        ["⌃ ⌘ Q", "锁屏"],
                                        ["⌘ ,", "设置（本窗口）"],
                                        ["Fn+F8", "触摸板开关"]
                                    ]

                                    SettingsRow {
                                        Layout.fillWidth: true
                                        title: modelData[0]
                                        monoTitle: true
                                        valueText: modelData[1]
                                        divider: index < 16
                                    }
                                }
                            }
                                }
                            }
                        }

                        // ============ TRACKPAD ==============================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "touchpad"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: !panel.hasTouchpad ? "触摸板"
                                           : (panel.touchpadBusy ? "正在切换…" : "触摸板")
                                    subtitle: !panel.hasTouchpad ? "未检测到触摸板设备"
                                              : (panel.touchpadEnabled ? "已启用" : "已禁用")
                                    hasSwitch: panel.hasTouchpad && !panel.touchpadBusy
                                    switchOn: panel.hasTouchpad && panel.touchpadEnabled
                                    onSwitchToggled: function (v) {
                                        if (panel.hasTouchpad && !panel.touchpadBusy)
                                            touchpadToggle.running = true;
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: "Fn+F8 也能切换。Goodix 触摸板在系统里是两个设备（Touchpad 和 Mouse），会一起启用或禁用；状态记录在 ~/.cache/hypr_touchpad_state。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }
                                }
                            }
                        }

                        // ============ FONTS =================================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "fonts"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                visible: panel.fontPick === ""

                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "界面字体"
                                    subtitle: "面板、菜单与 Dock 文案"
                                    valueText: ShellState.uiFont
                                    clickable: true
                                    chevron: true
                                    divider: true
                                    onClicked: {
                                        panel.fontPick = "ui";
                                        panel.fontSearch = "";
                                    }
                                }
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "等宽字体"
                                    subtitle: "时间、快捷键与代码类文本"
                                    valueText: ShellState.monoFont
                                    clickable: true
                                    chevron: true
                                    onClicked: {
                                        panel.fontPick = "mono";
                                        panel.fontSearch = "";
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: panel.fontPick === ""
                                text: "字体来自系统 fontconfig。界面字号保持固定，只更换字体族，不会打乱布局。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: panel.fontPick !== ""
                                spacing: Theme.spaceSm

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spaceSm

                                    Rectangle {
                                        Layout.fillWidth: true
                                        height: 30
                                        radius: 7
                                        color: Theme.overlay0A
                                        border.width: 1
                                        border.color: fontSearchField.activeFocus ? Theme.borderHover : Theme.border

                                        TextInput {
                                            id: fontSearchField
                                            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                            verticalAlignment: TextInput.AlignVCenter
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontSm
                                            selectByMouse: true
                                            focus: panel.fontPick !== ""
                                            onTextChanged: panel.fontSearch = text
                                            Keys.onEscapePressed: {
                                                panel.fontPick = "";
                                                text = "";
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                visible: fontSearchField.text === ""
                                                text: "搜索字体"
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontSm
                                            }
                                        }
                                    }

                                    Rectangle {
                                        width: 64
                                        height: 30
                                        radius: 7
                                        color: cancelHover.hovered ? Theme.overlay18 : Theme.overlay0A
                                        border.width: 1
                                        border.color: Theme.border
                                        HoverHandler { id: cancelHover }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "取消"
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontSm
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: panel.fontPick = ""
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 380
                                    radius: 10
                                    color: Theme.glassRaised
                                    border.width: 1
                                    border.color: Theme.border
                                    clip: true

                                    Flickable {
                                        anchors { fill: parent; margins: 4 }
                                        clip: true
                                        contentWidth: width
                                        contentHeight: fontCol.implicitHeight
                                        boundsBehavior: Flickable.StopAtBounds

                                        ColumnLayout {
                                            id: fontCol
                                            width: parent.width
                                            spacing: 0

                                            Repeater {
                                                model: {
                                                    var out = [];
                                                    var q = panel.fontSearch.toLowerCase();
                                                    for (var i = 0; i < panel.fontFamilies.length; i++) {
                                                        var f = panel.fontFamilies[i];
                                                        if (q === "" || f.toLowerCase().indexOf(q) >= 0)
                                                            out.push(f);
                                                    }
                                                    return out;
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    height: 34
                                                    radius: 6
                                                    color: fontRowHover.hovered ? Theme.overlay12 : "transparent"
                                                    HoverHandler { id: fontRowHover }

                                                    Text {
                                                        anchors { left: parent.left; leftMargin: 10; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                                        text: modelData
                                                        color: Theme.textPrimary
                                                        font.family: modelData
                                                        font.pixelSize: Theme.fontMd
                                                        elide: Text.ElideRight
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            if (panel.fontPick === "ui")
                                                                ShellState.uiFont = modelData;
                                                            else
                                                                ShellState.monoFont = modelData;
                                                            panel.fontPick = "";
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                                }
                            }
                        }

                        // ============ APPS / DESKTOP CREATOR ================
                        // Backend state & helper I/O live in DesktopAppConfig
                        // (singleton) so switching pages keeps edits and previews.
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "apps"
                            visible: active
                            onActiveChanged: if (active) DesktopAppConfig.activate()
                            sourceComponent: Component {
                                DesktopAppSettingsPage { }
                            }
                        }

                        // ============ LANGUAGE & REGION =====================
                        Loader {
                            Layout.fillWidth: true
                            active: panel.current === "language"
                            visible: active
                            sourceComponent: Component {
                                ColumnLayout {
                                    width: parent ? parent.width : implicitWidth
                            spacing: Theme.spaceMd

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "系统语言"
                                    subtitle: "locale 固定为 en_US.UTF-8（中文显示由字体解决）"
                                    valueText: panel.localeLine
                                    divider: true
                                }
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "时区"
                                    subtitle: "由 systemd-timedated 管理"
                                    valueText: panel.timezoneLine
                                }
                            }

                            SettingsGroup {
                                SettingsRow {
                                    Layout.fillWidth: true
                                    title: "24 小时制"
                                    subtitle: "Dock 与锁屏时钟的显示格式"
                                    hasSwitch: true
                                    switchOn: ShellState.use24h
                                    onSwitchToggled: function (v) { ShellState.use24h = v }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: "区域格式（日期、数字）跟随系统 locale。系统语言与 locale 刻意保持英文，中文渲染由 Noto Sans CJK 字体负责。"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                wrapMode: Text.Wrap
                            }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

}
