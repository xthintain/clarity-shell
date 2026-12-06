// Dock.qml — Clarity Shell v4.2 Liquid Obsidian 48px bottom floating rail.
// Fixes: Lua-native workspace/float dispatchers (G1), preview hover bridge (G3),
// popover mutual exclusion (G4), live status icons + unread dot (G7), visual polish (G8).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import ".."
import "../components"

PanelWindow {
    id: dock

    WlrLayershell.namespace: "clarity-dock"
    anchors { bottom: true; left: true; right: true }
    margins { bottom: Theme.dockMargin; left: 10; right: 10 }
    implicitHeight: Theme.dockHeight
    color: "transparent"

    readonly property real screenW: dock.screen ? dock.screen.width : 1920
    readonly property real screenH: dock.screen ? dock.screen.height : 1200
    readonly property real screenX: 10
    readonly property real screenY: dock.screenH - Theme.dockHeight - Theme.dockMargin

    readonly property string clockFormat: ShellState.use24h ? "HH:mm" : "h:mm AP"

    property string clockText: Qt.formatTime(new Date(), dock.clockFormat)

    readonly property var pinnedApps: DockState.pinnedApps

    // HH:mm has no seconds, so wake at the next minute boundary instead of
    // once per second: 60x fewer timer wakeups and dock surface redraws.
    function _msUntilNextMinute() {
        var now = new Date();
        return Math.max(200, 60000 - (now.getSeconds() * 1000 + now.getMilliseconds()) + 50);
    }

    Timer {
        id: clockTimer
        interval: dock._msUntilNextMinute()
        running: true
        repeat: false
        onTriggered: {
            dock.clockText = Qt.formatTime(new Date(), dock.clockFormat);
            clockTimer.interval = dock._msUntilNextMinute();
            clockTimer.restart();
        }
    }

    // Switching 12/24h in Settings must not wait for the next minute.
    onClockFormatChanged: dock.clockText = Qt.formatTime(new Date(), dock.clockFormat)

    // Any dock control click counts as "clicking elsewhere": close tray/dock
    // context menus first (Windows/macOS dismiss flyouts on taskbar clicks).
    function dismissMenus() {
        TrayMenuState.closeMenu();
        DockState.closeMenu();
        DockState.clearPreview();
    }

    function runCmd(cmd) {
        Quickshell.execDetached(["sh", "-c", cmd]);
    }

    // Hyprland 0.57+ Lua-safe direct socket dispatcher (zero fork/exec)
    function dispatchLua(expr) {
        Hyprland.dispatch(expr);
    }

    function focusWorkspace(wsId) {
        var ws = parseInt(wsId, 10);
        if (isNaN(ws) || ws <= 0)
            return;
        dispatchLua("hl.dsp.focus({workspace = \"" + ws + "\"})");
    }

    GlassPanel {
        anchors.fill: parent
        raised: false
        panelRadius: Theme.radiusPanel
        showHighlight: true

        // Empty dock background. Clicking it dismisses open menus/popovers,
        // exactly like clicking outside a menu on Windows/macOS. The content
        // zones are declared after this item, so they stay on top of it.
        MouseArea {
            anchors.fill: parent
            onClicked: {
                TrayMenuState.closeMenu();
                DockState.closeMenu();
                DockState.clearPreview();
                ShellState.closeAll();
            }
        }

        // ---- LEFT ZONE: launcher + workspace morphing dots ------------------
        RowLayout {
            anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: Theme.spaceMd

            IconButton {
                id: launcherBtn
                buttonSize: Theme.dockIcon
                iconSize: 19
                active: ShellState.launcherOpen
                iconSource: Theme.themedIcon("vicinae",
                    "/usr/share/icons/Adwaita/symbolic/actions/system-search-symbolic.svg")
                onClicked: { dock.dismissMenus(); ShellState.toggleOnly("launcher"); }
            }

            Rectangle { width: 1; height: 18; color: Theme.separator }

            Row {
                spacing: Theme.spaceSm
                Repeater {
                    model: 4
                    Rectangle {
                        property int wsId: index + 1
                        property bool isActive: Hyprland.focusedWorkspace
                                                && Hyprland.focusedWorkspace.id === wsId
                        width: isActive ? 20 : 6
                        height: 6
                        radius: Theme.radiusDot
                        color: isActive ? Theme.textPrimary : (wsHover.hovered ? Theme.dotIdle : Theme.dotDim)
                        Behavior on width { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                        Behavior on color { ColorAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                        HoverHandler { id: wsHover }
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -5
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dock.dismissMenus();
                                ShellState.closeAll();
                                dock.focusWorkspace(wsId);
                            }
                        }
                    }
                }
            }
        }

        // ---- CENTER ZONE: pinned apps + dynamic running apps ----------------
        RowLayout {
            anchors.centerIn: parent
            spacing: Theme.spaceMd

            Repeater {
                model: dock.pinnedApps

                Item {
                    id: appSlot
                    readonly property string slotKey: DockState.appKey(modelData)
                    readonly property bool running: DockState.isRunning(modelData)
                    readonly property bool focused: DockState.isFocused(modelData)
                    readonly property int winCount: DockState.windowsFor(modelData).length

                    width: Theme.dockIcon
                    height: Theme.dockIcon

                    // Soft ambient halo behind the focused app icon
                    Rectangle {
                        visible: appSlot.focused
                        anchors { fill: parent; margins: -3 }
                        radius: Theme.radiusButton + 2
                        color: Theme.accentGlow
                        border.width: 1
                        border.color: Theme.accentBorderSoft
                    }

                    Rectangle {
                        id: squircle
                        anchors.fill: parent
                        radius: Theme.radiusButton
                        color: appHover.hovered ? Theme.squircleHi : Theme.squircle
                        border.width: 1
                        border.color: appSlot.focused ? Theme.accentBorder
                                      : (appHover.hovered ? Theme.borderHover : Theme.borderInner)
                        y: appHover.hovered && !appArea.pressed ? Motion.hoverLift : 0
                        scale: appArea.pressed ? Motion.scalePress
                               : (DockState.bounceKey === appSlot.slotKey ? 0.82
                                  : (appHover.hovered ? Motion.scaleHover : 1.0))

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on scale { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on y { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler { id: appHover }

                        Image {
                            anchors.centerIn: parent
                            width: Theme.dockIconImage; height: Theme.dockIconImage
                            sourceSize.width: Theme.dockIconImage * 2
                            sourceSize.height: Theme.dockIconImage * 2
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            source: modelData.iconSource
                                    ? modelData.iconSource
                                    : Theme.themedIcon(modelData.icon)
                        }

                        MouseArea {
                            id: appArea
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            // Drop the hover card on right-button press, not on
                            // release: the preview layer surface takes a frame
                            // to unmap, and if the menu maps before it does the
                            // translucent menu shows the card through its glass
                            // for a frame (a visible flash inside the menu).
                            onPressed: function (mouse) {
                                if (mouse.button === Qt.RightButton) {
                                    DockState.clearPreview();
                                    DockState.previewSuppressed = true;
                                }
                            }
                            onClicked: function (mouse) {
                                if (mouse.button === Qt.RightButton) {
                                    // Dismiss every other popover/menu first.
                                    ShellState.closeAll();
                                    TrayMenuState.closeMenu();
                                    DockState.clearPreview();
                                    var p = appSlot.mapToItem(null, appSlot.width / 2, 0);
                                    DockState.dockScreen = dock.screen;
                                    DockState.openMenu(appSlot.slotKey,
                                                       dock.screenX + p.x,
                                                       dock.screenY + p.y);
                                    return;
                                }
                                // A taskbar/Dock click also dismisses whatever
                                // flyout is open, then performs the action.
                                ShellState.closeAll();
                                TrayMenuState.closeMenu();
                                DockState.closeMenu();
                                if (appSlot.running) {
                                    DockState.suppressPreview();
                                    DockState.activateApp(modelData);
                                } else {
                                    // User-pinned entries carry an appId, not
                                    // an executable; launchApp resolves it.
                                    DockState.launchApp(modelData);
                                }
                            }
                        }

                        Timer {
                            id: hoverTimer
                            // Dwell time before the thumbnail card appears.
                            // Raised from 380 ms: previews popped up while the
                            // pointer was just passing over the dock.
                            interval: 650
                            repeat: false
                            onTriggered: {
                                if (DockState.previewSuppressed)
                                    return;
                                var c = appSlot.mapToItem(null, appSlot.width / 2, 0).x;
                                DockState.dockScreen = dock.screen;
                                DockState.requestPreview(appSlot.slotKey, dock.screenX + c);
                            }
                        }
                        Connections {
                            target: appHover
                            function onHoveredChanged() {
                                DockState.setHovered(modelData, appHover.hovered);
                                if (appHover.hovered) {
                                    DockState.cancelClearPreview();
                                    if (appSlot.running && !DockState.previewSuppressed)
                                        hoverTimer.restart();
                                } else {
                                    hoverTimer.stop();
                                    if (DockState.menuKey === "")
                                        DockState.previewSuppressed = false;
                                    if (DockState.previewKey === appSlot.slotKey)
                                        DockState.scheduleClearPreview();
                                }
                            }
                        }
                    }

                    // Running / focused indicator pill
                    Rectangle {
                        visible: appSlot.running
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                        anchors.bottomMargin: -5
                        width: appSlot.focused ? 14 : 4
                        height: 3
                        radius: 1.5
                        color: appSlot.focused ? Theme.accent : Theme.dotIdle

                        Behavior on width { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                        Behavior on color { ColorAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                    }

                    // Window-count badge
                    Rectangle {
                        visible: appSlot.winCount > 1
                        anchors { top: parent.top; right: parent.right; topMargin: -3; rightMargin: -3 }
                        width: 14; height: 14; radius: 7
                        color: Theme.accent
                        border.width: 1; border.color: Theme.glassBottom
                        Text {
                            anchors.centerIn: parent
                            text: appSlot.winCount
                            color: Theme.white
                            font.family: Theme.monoFamily
                            font.pixelSize: 8
                            font.bold: true
                        }
                    }
                }
            }

            // Divider between pinned apps and dynamic running desktop apps
            Rectangle {
                visible: DockState.unpinnedRunningApps.length > 0
                         || ShellState.settingsOpen || ShellState.finderOpen
                width: 1; height: 20; color: Theme.separatorSoft
            }

            // Dynamic running desktop apps (any open app not in pinnedApps)
            Repeater {
                model: DockState.unpinnedRunningApps

                Item {
                    id: dynSlot
                    readonly property string slotKey: DockState.appKey(modelData)
                    readonly property bool running: true
                    readonly property bool focused: DockState.isFocused(modelData)
                    readonly property int winCount: DockState.windowsFor(modelData).length
                    readonly property string resolvedIcon: modelData.iconSource || ""

                    width: Theme.dockIcon
                    height: Theme.dockIcon

                    Rectangle {
                        visible: dynSlot.focused
                        anchors { fill: parent; margins: -3 }
                        radius: Theme.radiusButton + 2
                        color: Theme.accentGlow
                        border.width: 1
                        border.color: Theme.accentBorderSoft
                    }

                    Rectangle {
                        id: dynSquircle
                        anchors.fill: parent
                        radius: Theme.radiusButton
                        color: dynHover.hovered ? Theme.squircleHi : Theme.squircle
                        border.width: 1
                        border.color: dynSlot.focused ? Theme.accentBorder
                                      : (dynHover.hovered ? Theme.borderHover : Theme.borderInner)
                        y: dynHover.hovered && !dynArea.pressed ? Motion.hoverLift : 0
                        scale: dynArea.pressed ? Motion.scalePress
                               : (DockState.bounceKey === dynSlot.slotKey ? 0.82
                                  : (dynHover.hovered ? Motion.scaleHover : 1.0))

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on scale { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on y { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler { id: dynHover }

                        Image {
                            id: dynImg
                            anchors.centerIn: parent
                            width: Theme.dockIconImage; height: Theme.dockIconImage
                            sourceSize.width: Theme.dockIconImage * 2
                            sourceSize.height: Theme.dockIconImage * 2
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            visible: dynSlot.resolvedIcon !== "" && dynImg.status !== Image.Error
                            source: dynSlot.resolvedIcon
                        }

                        // Clean monogram fallback when an XWayland app has no theme icon
                        Text {
                            anchors.centerIn: parent
                            visible: !dynImg.visible
                            text: String(modelData.name || "?").slice(0, 2).toUpperCase()
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSm
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: dynArea
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            // Same as the pinned delegate: unmap the hover card
                            // while the button is down so the menu never maps
                            // over it with the card still visible through the
                            // glass.
                            onPressed: function (mouse) {
                                if (mouse.button === Qt.RightButton) {
                                    DockState.clearPreview();
                                    DockState.previewSuppressed = true;
                                }
                            }
                            onClicked: function (mouse) {
                                if (mouse.button === Qt.RightButton) {
                                    ShellState.closeAll();
                                    TrayMenuState.closeMenu();
                                    DockState.clearPreview();
                                    var p = dynSlot.mapToItem(null, dynSlot.width / 2, 0);
                                    DockState.dockScreen = dock.screen;
                                    DockState.openMenu(dynSlot.slotKey,
                                                       dock.screenX + p.x,
                                                       dock.screenY + p.y);
                                    return;
                                }
                                ShellState.closeAll();
                                TrayMenuState.closeMenu();
                                DockState.closeMenu();
                                DockState.suppressPreview();
                                DockState.activateApp(modelData);
                            }
                        }

                        Timer {
                            id: dynHoverTimer
                            // Same dwell time as the pinned delegate.
                            interval: 650
                            repeat: false
                            onTriggered: {
                                if (DockState.previewSuppressed)
                                    return;
                                var c = dynSlot.mapToItem(null, dynSlot.width / 2, 0).x;
                                DockState.dockScreen = dock.screen;
                                DockState.requestPreview(dynSlot.slotKey, dock.screenX + c);
                            }
                        }

                        Connections {
                            target: dynHover
                            function onHoveredChanged() {
                                DockState.setHovered(modelData, dynHover.hovered);
                                if (dynHover.hovered) {
                                    DockState.cancelClearPreview();
                                    if (!DockState.previewSuppressed)
                                        dynHoverTimer.restart();
                                } else {
                                    dynHoverTimer.stop();
                                    if (DockState.menuKey === "")
                                        DockState.previewSuppressed = false;
                                    if (DockState.previewKey === dynSlot.slotKey)
                                        DockState.scheduleClearPreview();
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                        anchors.bottomMargin: -5
                        width: dynSlot.focused ? 14 : 4
                        height: 3
                        radius: 1.5
                        color: dynSlot.focused ? Theme.accent : Theme.dotIdle
                        Behavior on width { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                        Behavior on color { ColorAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                    }

                    Rectangle {
                        visible: dynSlot.winCount > 1
                        anchors { top: parent.top; right: parent.right; topMargin: -3; rightMargin: -3 }
                        width: 14; height: 14; radius: 7
                        color: Theme.accent
                        border.width: 1; border.color: Theme.glassBottom
                        Text {
                            anchors.centerIn: parent
                            text: dynSlot.winCount
                            color: Theme.white
                            font.family: Theme.monoFamily
                            font.pixelSize: 8
                            font.bold: true
                        }
                    }
                }
            }

            // Built-in Clarity Shell standalone windows (layer-shell surfaces
            // like Settings and Finder do not appear in Hyprland toplevels, so
            // surface them in the dynamic Dock zone while open).
            Repeater {
                model: [
                    {
                        key: "settings",
                        label: "设置",
                        iconName: "preferences-system-symbolic",
                        fallback: "/usr/share/icons/Adwaita/symbolic/categories/preferences-system-symbolic.svg",
                        badgeColor: "#636366"
                    },
                    {
                        key: "finder",
                        label: "访达",
                        iconName: "folder-symbolic",
                        fallback: "/usr/share/icons/Adwaita/symbolic/places/folder-symbolic.svg",
                        badgeColor: "#0A84FF"
                    }
                ]

                Item {
                    id: shellWinSlot
                    readonly property bool isOpen: modelData.key === "settings"
                                                   ? ShellState.settingsOpen
                                                   : ShellState.finderOpen
                    visible: isOpen
                    width: isOpen ? Theme.dockIcon : 0
                    height: Theme.dockIcon

                    Rectangle {
                        anchors { fill: parent; margins: -3 }
                        radius: Theme.radiusButton + 2
                        color: Theme.accentGlow
                        border.width: 1
                        border.color: Theme.accentBorderSoft
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radiusButton
                        color: shellWinHover.hovered ? Theme.squircleHi : Theme.squircle
                        border.width: 1
                        border.color: shellWinHover.hovered ? Theme.borderHover : Theme.accentBorder
                        y: shellWinHover.hovered && !shellWinArea.pressed ? Motion.hoverLift : 0
                        scale: shellWinArea.pressed ? Motion.scalePress
                               : (shellWinHover.hovered ? Motion.scaleHover : 1.0)

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on scale { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on y { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler { id: shellWinHover }

                        Rectangle {
                            anchors.centerIn: parent
                            width: Theme.dockIconImage
                            height: Theme.dockIconImage
                            radius: Math.max(5, Math.round(Theme.dockIconImage * 0.28))
                            color: modelData.badgeColor

                            TintedIcon {
                                anchors { fill: parent; margins: Math.max(3, Math.round(Theme.dockIconImage * 0.18)) }
                                tint: "#FFFFFF"
                                source: Theme.themedIcon(modelData.iconName, modelData.fallback)
                            }
                        }

                        MouseArea {
                            id: shellWinArea
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dock.dismissMenus();
                                if (modelData.key === "settings")
                                    ShellState.settingsOpen = false;
                                else
                                    ShellState.finderOpen = false;
                            }
                        }
                    }

                    Rectangle {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                        anchors.bottomMargin: -5
                        width: 14
                        height: 3
                        radius: 1.5
                        color: Theme.accent
                    }
                }
            }
        }

        // ---- RIGHT ZONE: SNI tray + chevron + live Control Center cluster + clock ----
        RowLayout {
            anchors { right: parent.right; rightMargin: Theme.spaceLg; verticalCenter: parent.verticalCenter }
            spacing: Theme.spaceMd

            RowLayout {
                spacing: 2
                visible: TrayState.inlineItems.length > 0
                Repeater {
                    model: TrayState.inlineItems
                    TrayIcon {
                        item: modelData
                        hostX: dock.screenX
                        hostY: dock.screenY
                        onActivated: { ShellState.closeAll(); TrayState.activate(modelData); }
                        onSecondaryActivated: { ShellState.closeAll(); TrayState.secondaryActivate(modelData); }
                        onWheeled: function (delta) { TrayState.scroll(modelData, delta); }
                    }
                }
            }

            Rectangle {
                visible: TrayState.inlineItems.length > 0
                width: 1; height: 18; color: Theme.separatorSoft
            }

            // Overflow chevron — a visible chip, not a faint 12px glyph.
            Rectangle {
                id: trayChevronBtn
                width: 22; height: 18
                radius: Theme.radiusSmall
                visible: TrayState.hasOverflow
                color: (trayChevHover.hovered || ShellState.trayOpen)
                       ? Theme.overlay1E : Theme.overlay0A
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                TintedIcon {
                    anchors.centerIn: parent
                    width: 14; height: 14
                    opacity: trayChevHover.hovered || ShellState.trayOpen ? 1.0 : 0.85
                    tint: Theme.textPrimary
                    source: ShellState.trayOpen
                        ? Theme.themedIcon("pan-down-symbolic", "/usr/share/icons/Adwaita/symbolic/ui/pan-down-symbolic.svg")
                        : Theme.themedIcon("pan-up-symbolic",   "/usr/share/icons/Adwaita/symbolic/ui/pan-up-symbolic.svg")
                }
                function syncAnchor() {
                    var p = trayChevronBtn.mapToItem(null, trayChevronBtn.width / 2, 0);
                    TrayState.popupScreen = dock.screen;
                    TrayState.popupAnchorX = dock.screenX + p.x;
                }
                Connections {
                    target: ShellState
                    function onTrayOpenChanged() {
                        if (ShellState.trayOpen)
                            trayChevronBtn.syncAnchor();
                    }
                }
                HoverHandler { id: trayChevHover }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        dock.dismissMenus();
                        trayChevronBtn.syncAnchor();
                        ShellState.toggleOnly("tray");
                    }
                }
            }

            // Dedicated Task Manager quick-launch / focus button (activity pulse logo).
            // Shows an active highlight while Clarity Monitor is running; clicking
            // launches it or focuses/minimizes the running window.
            Rectangle {
                id: monitorPill
                readonly property var monitorApp: ({
                    name: "Monitor",
                    appId: "io.clarity.Monitor",
                    cmd: "clarity-monitor",
                    match: ["io.clarity.monitor", "clarity-monitor"]
                })
                readonly property bool monitorRunning: DockState.isRunning(monitorApp)
                readonly property bool monitorFocused: DockState.isFocused(monitorApp)

                width: 32
                height: 30
                radius: Theme.radiusButton
                color: monitorFocused ? Theme.accentSoft
                       : (monitorHover.hovered ? Theme.overlay14 : Theme.glassFaint)
                border.width: 1
                border.color: monitorFocused ? Theme.accentBorder
                              : (monitorHover.hovered ? Theme.border : "transparent")
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                HoverHandler { id: monitorHover }

                Canvas {
                    id: monitorPulseIcon
                    anchors.centerIn: parent
                    width: 18
                    height: 14
                    property color strokeColor: monitorPill.monitorFocused ? Theme.accent
                                                : (monitorPill.monitorRunning ? Theme.success : Theme.textPrimary)
                    onStrokeColorChanged: requestPaint()
                    Component.onCompleted: requestPaint()
                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        ctx.strokeStyle = strokeColor;
                        ctx.lineWidth = 1.8;
                        ctx.lineCap = "round";
                        ctx.lineJoin = "round";
                        ctx.beginPath();
                        ctx.moveTo(1.0, 8.2);
                        ctx.lineTo(4.2, 8.2);
                        ctx.lineTo(6.2, 3.6);
                        ctx.lineTo(8.8, 12.2);
                        ctx.lineTo(11.4, 1.8);
                        ctx.lineTo(13.4, 8.2);
                        ctx.lineTo(17.0, 8.2);
                        ctx.stroke();
                    }
                }

                // Subtle bottom dot when running
                Rectangle {
                    visible: monitorPill.monitorRunning
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 2 }
                    width: monitorPill.monitorFocused ? 10 : 4
                    height: 2
                    radius: 1
                    color: monitorPill.monitorFocused ? Theme.accent : Theme.success
                    Behavior on width { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        dock.dismissMenus();
                        ShellState.closeAll();
                        if (monitorPill.monitorRunning)
                            DockState.activateApp(monitorPill.monitorApp);
                        else
                            Quickshell.execDetached(["sh", "-c", "\"$HOME/.local/bin/clarity-monitor\" 2>/dev/null || clarity-monitor"]);
                    }
                }
            }

            // Live Control Center status pill (real NetState + AudioState)
            Rectangle {
                implicitWidth: statusRow.implicitWidth + 20
                height: 30; radius: Theme.radiusButton
                color: ShellState.controlCenterOpen ? Theme.overlay1E
                       : (ccHover.hovered ? Theme.overlay14 : Theme.glassFaint)
                border.width: 1
                border.color: ShellState.controlCenterOpen ? Theme.borderStrong
                              : (ccHover.hovered ? Theme.border : "transparent")
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                HoverHandler { id: ccHover }

                Row {
                    id: statusRow
                    anchors.centerIn: parent
                    spacing: Theme.spaceSm

                    TintedIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14
                        opacity: NetState.wifiEnabled ? 0.92 : 0.50
                        tint: Theme.textPrimary
                        source: Theme.themedIcon(
                            NetState.wifiConnected ? "network-wireless-signal-excellent-symbolic"
                                                   : "network-wireless-offline-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/devices/network-wireless-symbolic.svg")
                    }

                    TintedIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14
                        opacity: AudioState.sinkMuted ? 0.50 : 0.92
                        tint: Theme.textPrimary
                        source: Theme.themedIcon(
                            AudioState.sinkMuted ? "audio-volume-muted-symbolic"
                                                 : "audio-volume-high-symbolic",
                            "/usr/share/icons/Adwaita/symbolic/status/audio-volume-high-symbolic.svg")
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { dock.dismissMenus(); ShellState.toggleOnly("controlCenter"); }
                }
            }

            // Dedicated live battery pill (visual gauge + charging state + percentage).
            // Clicking toggles PowerPanel directly for power mode, time left, and brightness.
            Rectangle {
                id: batteryPill
                visible: PowerState.isLaptop
                readonly property real clampedPct: Math.max(0, Math.min(1, PowerState.percentage))
                readonly property int pctInt: Math.round(clampedPct * 100)
                readonly property bool isPlugged: PowerState.isCharging || PowerState.isFull || !PowerState.onBattery
                readonly property bool isCritical: !PowerState.isCharging && clampedPct <= 0.15
                readonly property bool isLow: !PowerState.isCharging && !isCritical && clampedPct <= 0.25
                readonly property color gaugeColor: isCritical ? Theme.danger
                                                    : (isLow ? Theme.warn
                                                       : (isPlugged ? Theme.success : Theme.textPrimary))
                readonly property color frameColor: isCritical ? Theme.danger
                                                    : (isLow ? Theme.warn
                                                       : (PowerState.isCharging ? Theme.success : Theme.textSecondary))

                implicitWidth: batteryRow.implicitWidth + 18
                height: 30
                radius: Theme.radiusButton
                color: ShellState.powerOpen ? Theme.overlay1E
                       : (batteryHover.hovered ? Theme.overlay14
                          : (isCritical ? Theme.dangerTint : Theme.glassFaint))
                border.width: 1
                border.color: ShellState.powerOpen ? Theme.borderStrong
                              : (isCritical ? Theme.dangerBorder
                                 : (PowerState.isCharging ? Theme.successBorder
                                    : (batteryHover.hovered ? Theme.border : "transparent")))

                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                HoverHandler { id: batteryHover }

                Row {
                    id: batteryRow
                    anchors.centerIn: parent
                    spacing: 6

                    // Precision vector battery body + positive terminal nub
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1.5

                        Rectangle {
                            id: batteryBody
                            width: 24
                            height: 12
                            radius: 3.5
                            color: "transparent"
                            border.width: 1.5
                            border.color: batteryPill.frameColor

                            Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                            Rectangle {
                                anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: 2.5 }
                                width: Math.max(2, Math.round((parent.width - 5) * batteryPill.clampedPct))
                                radius: 1.5
                                color: batteryPill.gaugeColor

                                Behavior on width { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 2
                            height: 5
                            radius: 1
                            color: batteryPill.frameColor
                            opacity: 0.85

                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        }
                    }

                    // Crisp vector charging bolt (only visible while actively charging)
                    Canvas {
                        id: chargeBolt
                        visible: PowerState.isCharging
                        anchors.verticalCenter: parent.verticalCenter
                        width: 7
                        height: 11
                        property color boltColor: Theme.success
                        onBoltColorChanged: requestPaint()
                        onVisibleChanged: if (visible) requestPaint()
                        onPaint: {
                            var ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            ctx.fillStyle = boltColor;
                            ctx.beginPath();
                            ctx.moveTo(4.6, 0.2);
                            ctx.lineTo(0.4, 6.0);
                            ctx.lineTo(3.4, 6.0);
                            ctx.lineTo(2.4, 10.8);
                            ctx.lineTo(6.6, 4.8);
                            ctx.lineTo(3.6, 4.8);
                            ctx.closePath();
                            ctx.fill();
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: batteryPill.pctInt + "%"
                        color: batteryPill.isCritical ? Theme.danger
                               : (batteryPill.isLow ? Theme.warn
                                  : (PowerState.isCharging ? Theme.success : Theme.textPrimary))
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontSm
                        font.weight: Font.Medium

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { dock.dismissMenus(); ShellState.toggleOnly("power"); }
                }
            }

            // Clock + Notification Center trigger (with live unread dot)
            Rectangle {
                implicitWidth: clockRow.implicitWidth + 14
                height: 30; radius: Theme.radiusButton
                color: ShellState.notificationCenterOpen ? Theme.overlay1E
                       : (clockHover.hovered ? Theme.overlay12 : "transparent")
                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                HoverHandler { id: clockHover }

                Row {
                    id: clockRow
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: dock.clockText
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontLg
                        font.weight: Font.Medium
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6; height: 6; radius: 3
                        color: ShellState.dndEnabled ? Theme.textMuted : Theme.accent
                        opacity: ShellState.dndEnabled ? 0.5 : 0.95
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { dock.dismissMenus(); ShellState.toggleOnly("notifications"); }
                }
            }
        }
    }
}
