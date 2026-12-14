// DockPreview.qml — hover thumbnail card above a dock icon (v4.2).
// Fixes: multi-monitor screen binding (P1-23), workspace isolation + other-workspace
// switcher indicator (P1-19), GridLayout wrapping + overflow badge (P1-19).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import ".."
import "../components"

PanelWindow {
    id: preview

    screen: DockState.dockScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    readonly property real screenW: preview.screen ? preview.screen.width : 1920
    readonly property real screenH: preview.screen ? preview.screen.height : 1200
    readonly property real screenX: preview.screen ? preview.screen.x : 0
    readonly property real screenY: preview.screen ? preview.screen.y : 0
    readonly property int cardW: 214
    readonly property int cardH: 136
    readonly property int gap: Theme.spaceMd
    readonly property int maxVisibleCards: 8

    readonly property bool hasActiveWindows: DockState.previewWindows.length > 0
    readonly property bool hasMinimizedWindows: DockState.previewMinimized.length > 0
    readonly property bool isOtherWorkspace: !preview.hasActiveWindows && !preview.hasMinimizedWindows && DockState.previewOtherWs > 0

    // Unified card list: normal windows first, then minimized windows on the
    // active workspace, all rendered at identical cardW x cardH dimensions so
    // mixed states (e.g. 1 normal + 1 minimized) sit cleanly side-by-side.
    readonly property var displayedCards: {
        var out = [];
        var wins = DockState.previewWindows || [];
        var winClients = DockState.previewWindowClients || [];
        for (var i = 0; i < wins.length && out.length < preview.maxVisibleCards; i++) {
            var t = wins[i];
            if (!t)
                continue;
            var wc = i < winClients.length ? winClients[i] : null;
            out.push({
                minimized: false,
                toplevel: t,
                client: wc,
                address: wc ? String(wc.address || "") : "",
                title: DockState.label(t),
                appId: String(t.appId || "")
            });
        }
        var mins = DockState.previewMinimized || [];
        for (var j = 0; j < mins.length && out.length < preview.maxVisibleCards; j++) {
            var m = mins[j];
            if (!m)
                continue;
            out.push({
                minimized: true,
                toplevel: m.toplevel || null,
                client: m,
                address: String(m.address || ""),
                title: String(m.title || m.class || DockState.previewName || "Window"),
                appId: String(m.class || "")
            });
        }
        return out;
    }

    readonly property int overflowCount: Math.max(0,
        (DockState.previewWindows.length + DockState.previewMinimized.length)
        - preview.displayedCards.length)

    readonly property int totalVisibleCount: preview.displayedCards.length
    readonly property int cols: preview.totalVisibleCount > 0
        ? Math.max(1, Math.min(4, preview.totalVisibleCount))
        : 1
    readonly property int cardRows: preview.totalVisibleCount > 0
        ? Math.ceil(preview.totalVisibleCount / preview.cols)
        : 0
    readonly property int panelW: preview.totalVisibleCount > 0
        ? (preview.cols * preview.cardW + (preview.cols - 1) * preview.gap + Theme.spaceLg * 2)
        : 268
    readonly property int panelH: preview.totalVisibleCount > 0
        ? (preview.cardRows * preview.cardH + Math.max(0, preview.cardRows - 1) * preview.gap
           + 36 + Theme.spaceLg * 2)
        : (78 + 36 + Theme.spaceLg * 2)

    visible: (preview.hasActiveWindows || preview.hasMinimizedWindows || preview.isOtherWorkspace) && DockState.menuKey === ""
    WlrLayershell.namespace: "clarity-dock-preview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Bottom-anchored layer surfaces sit directly above the dock's exclusive
    // zone (Theme.dockHeight + Theme.dockMargin), so margins.bottom is only the
    // small visual breathing gap above the dock rail (not dockHeight again).
    readonly property int bottomGap: 4

    anchors { bottom: true; left: true }
    margins {
        bottom: preview.bottomGap
        left: Math.round(Math.max(10, Math.min(preview.screenW - preview.panelW - 10,
                                               DockState.anchorCenter - preview.panelW / 2)))
    }
    implicitWidth: preview.panelW
    implicitHeight: preview.panelH
    color: "transparent"

    // The dock's layer-shell exclusive zone (dock height + Theme.dockMargin).
    readonly property real dockZone: Theme.dockHeight + Theme.dockMargin

    // Ground truth, independent of hover events: while the card is visible,
    // sample the compositor cursor and keep the preview while the pointer is
    // over the card, the vertical corridor between the card and the dock, or
    // the docked icon's slot.
    function checkCursor(line) {
        var p = line.split(",");
        if (p.length < 2)
            return;
        var cx = parseFloat(p[0]);
        var cy = parseFloat(p[1]);
        if (isNaN(cx) || isNaN(cy))
            return;
        var left = preview.screenX + preview.margins.left;
        var top = preview.screenY + preview.screenH - preview.dockZone
                  - preview.implicitHeight - preview.margins.bottom;
        var dockTop = preview.screenY + preview.screenH - preview.dockZone;
        var inCardOrSlope = cx >= left - 14 && cx <= left + preview.panelW + 14
                            && cy >= top - 14 && cy <= dockTop + 24;
        var inSlot = cy >= dockTop - 28
                     && Math.abs(cx - (preview.screenX + DockState.anchorCenter)) <= 38;
        var keep = inCardOrSlope || inSlot || DockState.previewCardHovered || DockState.hoveredKey !== "";
        DockState.previewCursorKeep = keep;
        if (keep)
            DockState.cancelClearPreview();
        else
            DockState.scheduleClearPreview();
    }

    Connections {
        target: preview
        function onVisibleChanged() { cursorWatch.running = preview.visible; }
    }

    Process {
        id: cursorWatch
        command: ["sh", "-c", "while :; do hyprctl cursorpos; sleep 0.15; done"]
        running: false
        stdout: SplitParser {
            onRead: function (line) { preview.checkCursor(line); }
        }
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        // Clicking unused space on the card dismisses it; thumbnail clicks are
        // handled by the MouseAreas drawn above this one.
        MouseArea {
            anchors.fill: parent
            onClicked: DockState.clearPreview()
        }

        // Keep preview alive while cursor rests on the preview card.
        // For single-window previews, hovering anywhere on the preview card
        // immediately expands the full source-size Aero Peek overlay.
        HoverHandler {
            id: previewHover
            onHoveredChanged: {
                DockState.previewCardHovered = previewHover.hovered;
                if (previewHover.hovered) {
                    DockState.cancelClearPreview();
                    if (preview.displayedCards.length === 1 && preview.displayedCards[0].toplevel)
                        DockState.startPeek(preview.displayedCards[0].toplevel, preview.displayedCards[0].client);
                } else {
                    DockState.scheduleClearPreview();
                    DockState.scheduleClearPeek(null);
                }
            }
        }

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader {
                    section: DockState.previewName
                    Layout.maximumWidth: Math.max(60,
                        preview.panelW - Theme.spaceLg * 2
                        - hintLbl.implicitWidth - countLbl.implicitWidth
                        - (overflowChip.visible ? overflowChip.implicitWidth + Theme.spaceSm : 0)
                        - Theme.spaceSm * 3)
                    elide: Text.ElideRight
                }

                Text {
                    id: countLbl
                    text: (preview.hasActiveWindows || preview.hasMinimizedWindows)
                          ? (DockState.previewWindows.length + DockState.previewMinimized.length)
                          : DockState.previewOtherCount
                    color: Theme.textMuted
                    font.family: Theme.monoFamily
                    font.pixelSize: Theme.fontXs
                }

                Rectangle {
                    id: overflowChip
                    visible: preview.overflowCount > 0
                    implicitWidth: overflowLbl.implicitWidth + 10
                    implicitHeight: 18
                    radius: Theme.radiusSmall
                    color: Theme.overlay14
                    border.width: 1
                    border.color: Theme.borderInner

                    Text {
                        id: overflowLbl
                        anchors.centerIn: parent
                        text: "+" + preview.overflowCount + " more"
                        color: Theme.textSecondary
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontXs
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    id: hintLbl
                    text: preview.isOtherWorkspace
                          ? "Click to switch"
                          : (!preview.hasActiveWindows && preview.hasMinimizedWindows ? "Click to restore" : "Click to focus")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontXs
                }
            }

            // Unified window thumbnails (active + minimized on active workspace)
            GridLayout {
                visible: preview.totalVisibleCount > 0
                Layout.fillWidth: true
                columns: preview.cols
                rowSpacing: preview.gap
                columnSpacing: preview.gap

                Repeater {
                    model: preview.displayedCards

                    Rectangle {
                        id: card
                        readonly property bool isMin: Boolean(modelData && modelData.minimized)
                        readonly property var cardToplevel: modelData ? modelData.toplevel : null
                        readonly property var cardClient: modelData ? modelData.client : null
                        readonly property string cardAddr: modelData ? String(modelData.address || "") : ""
                        readonly property string cardTitle: modelData ? String(modelData.title || DockState.previewName || "Window") : ""
                        readonly property string cardAppId: modelData ? String(modelData.appId || "") : ""

                        Layout.preferredWidth: preview.cardW
                        Layout.preferredHeight: preview.cardH
                        radius: Theme.radiusCard
                        color: cardHover.hovered ? Theme.squircleHi : Theme.squircle
                        border.width: 1
                        border.color: cardHover.hovered ? Theme.accent : Theme.borderInner
                        clip: true

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler {
                            id: cardHover
                            onHoveredChanged: {
                                if (cardHover.hovered) {
                                    if (card.cardToplevel)
                                        DockState.startPeek(card.cardToplevel, card.cardClient);
                                    else
                                        DockState.clearPeek();
                                } else if (preview.displayedCards.length > 1 || !previewHover.hovered) {
                                    DockState.scheduleClearPeek(card.cardToplevel);
                                }
                            }
                        }

                        ScreencopyView {
                            id: thumb
                            anchors { top: parent.top; left: parent.left; right: parent.right }
                            height: parent.height - 28
                            captureSource: card.cardToplevel
                            live: false
                            paintCursor: false
                            visible: card.cardToplevel !== null && thumb.hasContent
                            opacity: card.isMin ? 0.88 : 1.0
                        }

                        // Fallback placeholder when a window has no frame buffer yet
                        Column {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -12
                            spacing: 6
                            visible: !thumb.visible

                            Image {
                                id: fallbackIcon
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 32
                                height: 32
                                sourceSize.width: 64
                                sourceSize.height: 64
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                source: (DockState.previewApp && DockState.previewApp.iconSource)
                                        ? DockState.previewApp.iconSource
                                        : (card.cardAppId !== "" ? DockState.resolveIconForAppId(card.cardAppId) : "")
                                visible: source !== "" && status !== Image.Error
                                opacity: card.isMin ? 0.85 : 0.7
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: !fallbackIcon.visible
                                text: String(card.cardAppId || DockState.previewName || "?").slice(0, 1).toUpperCase()
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: 26
                                font.weight: Font.Medium
                                opacity: 0.55
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: card.isMin
                                text: "已最小化 · 点击恢复"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                            }
                        }

                        // Top-left badge for minimized windows (shown over thumbnail)
                        Rectangle {
                            visible: card.isMin
                            anchors { top: parent.top; left: parent.left; topMargin: 6; leftMargin: 6 }
                            implicitWidth: minBadgeLbl.implicitWidth + 10
                            implicitHeight: 18
                            radius: Theme.radiusSmall
                            color: Qt.rgba(0, 0, 0, 0.58)
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.16)

                            Text {
                                id: minBadgeLbl
                                anchors.centerIn: parent
                                text: "最小化"
                                color: Theme.white
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                        }

                        Rectangle {
                            anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                            height: 28
                            color: Theme.titleStrip

                            Text {
                                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                verticalAlignment: Text.AlignVCenter
                                text: card.cardTitle
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                // Snapshot delegate properties BEFORE clearPreview()
                                // destroys this Repeater item synchronously.
                                var isMin = card.isMin;
                                var addr = card.cardAddr;
                                var top = card.cardToplevel;
                                ShellState.closeAll();
                                DockState.clearPeek();
                                if (isMin) {
                                    if (addr !== "")
                                        DockState.restoreMinimized(addr);
                                } else if (top) {
                                    DockState.activateWindow(top);
                                }
                                DockState.clearPreview();
                            }
                        }

                        // Top-right close ("×") button: directly closes this
                        // window (including minimized / background windows)
                        // without restoring or focusing it first.
                        Rectangle {
                            id: closeBtn
                            z: 2
                            anchors { top: parent.top; right: parent.right; topMargin: 6; rightMargin: 6 }
                            width: 22
                            height: 22
                            radius: Theme.radiusSmall
                            color: closeArea.pressed
                                   ? Qt.darker(Theme.danger, 1.15)
                                   : (closeHover.hovered ? Theme.danger : Qt.rgba(0, 0, 0, 0.58))
                            border.width: 1
                            border.color: closeHover.hovered ? Theme.danger : Qt.rgba(1, 1, 1, 0.22)

                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                            Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                            HoverHandler { id: closeHover }

                            TintedIcon {
                                anchors.centerIn: parent
                                width: 10
                                height: 10
                                tint: Theme.white
                                opacity: closeHover.hovered ? 1.0 : 0.92
                                source: Theme.themedIcon("window-close-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                            }

                            MouseArea {
                                id: closeArea
                                anchors.fill: parent
                                anchors.margins: -3
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function (mouse) {
                                    mouse.accepted = true;
                                    // Snapshot delegate properties BEFORE closeWindow()
                                    // updates the Repeater model synchronously.
                                    var addr = card.cardAddr;
                                    var top = card.cardToplevel;
                                    DockState.clearPeek();
                                    DockState.closeWindow(addr, top);
                                }
                            }
                        }
                    }
                }
            }

            // Other-workspace indicator card: switches workspace ONLY via activateApp
            Rectangle {
                visible: preview.isOtherWorkspace
                Layout.fillWidth: true
                Layout.preferredHeight: 74
                radius: Theme.radiusCard
                color: otherHover.hovered ? Theme.squircleHi : Theme.squircle
                border.width: 1
                border.color: otherHover.hovered ? Theme.accent : Theme.borderInner

                Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                HoverHandler {
                    id: otherHover
                    onHoveredChanged: {
                        if (otherHover.hovered)
                            DockState.startPeekOtherWorkspace(DockState.previewApp);
                        else
                            DockState.scheduleClearPeek(null);
                    }
                }

                Column {
                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 42 }
                    spacing: 4

                    Text {
                        width: parent.width
                        text: "On Workspace " + DockState.previewOtherWs
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMd
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: DockState.previewOtherCount === 1
                              ? "1 window · Switch to workspace " + DockState.previewOtherWs
                              : (DockState.previewOtherCount + " windows · Switch to workspace " + DockState.previewOtherWs)
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var targetApp = DockState.previewApp;
                        ShellState.closeAll();
                        DockState.clearPreview();
                        if (targetApp)
                            DockState.activateApp(targetApp);
                    }
                }

                // Top-right close ("×") button for windows on another workspace
                Rectangle {
                    id: otherCloseBtn
                    z: 2
                    anchors { top: parent.top; right: parent.right; topMargin: 8; rightMargin: 8 }
                    width: 22
                    height: 22
                    radius: Theme.radiusSmall
                    color: otherCloseArea.pressed
                           ? Qt.darker(Theme.danger, 1.15)
                           : (otherCloseHover.hovered ? Theme.danger : Theme.overlay14)
                    border.width: 1
                    border.color: otherCloseHover.hovered ? Theme.danger : Theme.borderInner

                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: otherCloseHover }

                    TintedIcon {
                        anchors.centerIn: parent
                        width: 10
                        height: 10
                        tint: otherCloseHover.hovered ? Theme.white : Theme.textPrimary
                        opacity: otherCloseHover.hovered ? 1.0 : 0.85
                        source: Theme.themedIcon("window-close-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg")
                    }

                    MouseArea {
                        id: otherCloseArea
                        anchors.fill: parent
                        anchors.margins: -3
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function (mouse) {
                            mouse.accepted = true;
                            var targetApp = DockState.previewApp;
                            var targetWs = DockState.previewOtherWs;
                            DockState.clearPeek();
                            if (targetApp && targetWs > 0)
                                DockState.closeAppOnWorkspace(targetApp, targetWs);
                        }
                    }
                }
            }
        }
    }
}
