// Launcher.qml — Spotlight-style launcher (SUPER+Space) v4.2.
// Fixes: dynamic screen.width centering (G5), flush filterDebounce before Return
// activate + evalMode empty-state guard (G6), Liquid Obsidian Spotlight polish (G8).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: launcher

    screen: ShellState.popoverScreen
    readonly property real screenW: launcher.screen ? launcher.screen.width : 1920
    readonly property real screenH: launcher.screen ? launcher.screen.height : 1200
    readonly property int panelWidth: Math.min(640, Math.max(340, Math.round(launcher.screenW - 32)))
    readonly property int rowHeight: 48
    readonly property int rowSpacing: 2
    readonly property int rowStep: rowHeight + rowSpacing
    readonly property int maxRows: Math.min(8, Math.max(3, Math.floor((launcher.screenH - Theme.dockHeight - 190) / launcher.rowStep)))
    readonly property int footerHeight: 16

    readonly property int visibleRows: Math.max(1,
        Math.min((LauncherState.commandMode || LauncherState.evalMode) ? 1
                                                                       : LauncherState.filteredCount,
                 launcher.maxRows))

    visible: ShellState.launcherOpen
    WlrLayershell.namespace: "clarity-launcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    anchors { top: true; left: true }
    margins {
        top: Math.max(96, Math.round(launcher.screenH * 0.18))
        left: Math.max(16, Math.round((launcher.screenW - launcher.panelWidth) / 2))
    }
    implicitWidth: launcher.panelWidth
    // margins (2 x spaceMd) + search 44 + list + footer + 2 x spaceSm gaps.
    readonly property int listHeight: launcher.visibleRows * launcher.rowStep - launcher.rowSpacing
    implicitHeight: Theme.spaceMd * 2 + 44 + launcher.listHeight
                    + launcher.footerHeight + Theme.spaceSm * 2
    color: "transparent"

    // Outside clicks are dismissed by MenuCatcher (ShellState.anyPopoverOpen).
    // Do not combine HyprlandFocusGrab with WlrKeyboardFocus.Exclusive: on
    // workspace switches and with fcitx5 IME, focus grab races wl_keyboard.enter
    // and leaves the TextInput unable to receive keystrokes.

    function close() {
        ShellState.launcherOpen = false;
    }

    function revealSelected() {
        var top = LauncherState.selectedIndex * launcher.rowStep;
        var bottom = top + launcher.rowHeight;
        var target = listFlick.contentY;
        if (top < listFlick.contentY)
            target = top;
        else if (bottom > listFlick.contentY + listFlick.height)
            target = Math.max(0, bottom - listFlick.height);
        if (target === listFlick.contentY)
            return;
        scrollAnim.stop();
        scrollAnim.to = target;
        scrollAnim.start();
    }

    NumberAnimation {
        id: scrollAnim
        target: listFlick
        property: "contentY"
        duration: Motion.animFast
        easing.type: Motion.easeType
    }

    // Keep the highlight on screen however the selection moved (keys, IPC).
    Connections {
        target: LauncherState
        function onSelectedIndexChanged() {
            if (launcher.visible && !listFlick.moving)
                launcher.revealSelected();
        }
    }

    function commitAndLaunch() {
        if (filterDebounce.running) {
            filterDebounce.stop();
            LauncherState.setQuery(search.text);
        }
        if (LauncherState.activate(LauncherState.selectedIndex))
            launcher.close();
    }

    property bool _openInitialized: false

    function _focusSearch() {
        if (!launcher.visible)
            return;
        search.forceActiveFocus();
    }

    function _onOpened() {
        if (launcher._openInitialized)
            return;
        launcher._openInitialized = true;
        filterDebounce.stop();
        LauncherState.setQuery("");
        search.text = "";
        scrollAnim.stop();
        listFlick.contentY = 0;
        launcher._focusSearch();
        Qt.callLater(launcher._focusSearch);
        focusRetry.restart();
    }

    onVisibleChanged: {
        if (visible)
            launcher._onOpened();
        else {
            focusRetry.stop();
            launcher._openInitialized = false;
        }
    }

    Component.onCompleted: {
        if (launcher.visible)
            launcher._onOpened();
    }

    Timer {
        id: focusRetry
        interval: 40
        repeat: false
        onTriggered: launcher._focusSearch()
    }

    // One-frame coalescing only: the app list is small, so results should
    // track typing immediately (IME commits still arrive as a single burst).
    Timer {
        id: filterDebounce
        interval: 16
        repeat: false
        onTriggered: {
            LauncherState.setQuery(search.text);
            scrollAnim.stop();
            listFlick.contentY = 0;
        }
    }

    Item {
        id: focusSink
        anchors.fill: parent
        Keys.onEscapePressed: launcher.close()
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceMd }
            spacing: Theme.spaceSm

            // ---- Spotlight Search Field -------------------------------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 44
                radius: Theme.radiusCard
                color: Theme.overlay12
                border.width: 1
                border.color: search.activeFocus ? Theme.accentBorder : Theme.border
                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.IBeamCursor
                    onPressed: function (ev) {
                        search.forceActiveFocus();
                        ev.accepted = false;
                    }
                }

                RowLayout {
                    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                    spacing: 10

                    Image {
                        Layout.preferredWidth: 16; Layout.preferredHeight: 16
                        sourceSize.width: 32; sourceSize.height: 32
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.65
                        source: Theme.themedIcon("edit-find-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/edit-find-symbolic.svg")
                    }

                    TextInput {
                        id: search
                        Layout.fillWidth: true
                        focus: true
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXl
                        selectionColor: Theme.accentSoft
                        selectedTextColor: Theme.textPrimary
                        clip: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: search.text === ""
                            text: "Spotlight 搜索"
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontXl
                        }

                        onTextChanged: filterDebounce.restart()

                        Keys.onEscapePressed: {
                            if (search.text !== "") {
                                filterDebounce.stop();
                                search.text = "";
                                LauncherState.setQuery("");
                            } else {
                                launcher.close();
                            }
                        }
                        Keys.onReturnPressed: launcher.commitAndLaunch()
                        Keys.onEnterPressed: launcher.commitAndLaunch()
                        Keys.onDownPressed: {
                            LauncherState.moveSelection(1);
                            launcher.revealSelected();
                        }
                        Keys.onUpPressed: {
                            LauncherState.moveSelection(-1);
                            launcher.revealSelected();
                        }
                    }

                    Rectangle {
                        visible: !LauncherState.commandMode && !LauncherState.evalMode && LauncherState.filteredCount > 0
                        implicitWidth: cntTxt.implicitWidth + 12
                        height: 20; radius: 6
                        color: Theme.overlay12
                        Text {
                            id: cntTxt
                            anchors.centerIn: parent
                            text: LauncherState.filteredCount
                            color: Theme.textMuted
                            font.family: Theme.monoFamily
                            font.pixelSize: Theme.fontXs
                        }
                    }
                }
            }

            // ---- Command Mode Row -------------------------------------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 44
                visible: LauncherState.commandMode
                radius: Theme.radiusCard
                color: Theme.accentTile
                border.width: 1; border.color: Theme.accentBorder

                RowLayout {
                    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                    spacing: Theme.spaceSm
                    Text { text: "Run"; color: Theme.accentHi; font.family: Theme.monoFamily; font.pixelSize: Theme.fontSm; font.bold: true }
                    Text { Layout.fillWidth: true; text: LauncherState.commandText; color: Theme.textPrimary; font.family: Theme.monoFamily; font.pixelSize: Theme.fontMd; elide: Text.ElideRight }
                    Text { text: "↵ 执行"; color: Theme.textMuted; font.pixelSize: Theme.fontXs }
                }
            }

            // ---- Calculator / Eval Mode Row ---------------------------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 44
                visible: LauncherState.evalMode
                radius: Theme.radiusCard
                color: Theme.accentTile
                border.width: 1; border.color: Theme.accentBorder

                RowLayout {
                    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                    spacing: Theme.spaceSm
                    Text { text: "="; color: Theme.accentHi; font.family: Theme.monoFamily; font.pixelSize: Theme.fontLg; font.bold: true }
                    Text { Layout.fillWidth: true; text: LauncherState.evalText; color: Theme.textSecondary; font.family: Theme.monoFamily; font.pixelSize: Theme.fontMd; elide: Text.ElideRight }
                    Text {
                        text: LauncherState.evalResult === "" ? "expression" : LauncherState.evalResult
                        color: LauncherState.evalResult === "invalid" ? Theme.warn : Theme.textPrimary
                        font.family: Theme.monoFamily
                        font.pixelSize: Theme.fontLg
                        font.weight: Font.DemiBold
                    }
                    Text { text: "↵ 复制"; color: Theme.textMuted; font.pixelSize: Theme.fontXs }
                }
            }

            // ---- Results List -----------------------------------------------
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: launcher.listHeight
                visible: !LauncherState.commandMode && !LauncherState.evalMode && LauncherState.filteredCount > 0

            Flickable {
                id: listFlick
                anchors.fill: parent
                clip: true
                contentWidth: width
                contentHeight: rows.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                onMovementStarted: scrollAnim.stop()

                // Single selection highlight that glides between rows instead
                // of each row snapping its own background on/off.
                Rectangle {
                    id: selHighlight
                    visible: LauncherState.filteredCount > 0
                    width: rows.width
                    height: launcher.rowHeight
                    y: Math.max(0, Math.min(LauncherState.selectedIndex, LauncherState.filteredCount - 1))
                       * launcher.rowStep
                    radius: Theme.radiusCard
                    color: Theme.accentTile
                    border.width: 1
                    border.color: Theme.accentBorder
                    Behavior on y { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                }

                ColumnLayout {
                    id: rows
                    width: parent.width
                    spacing: launcher.rowSpacing

                    Repeater {
                        model: LauncherState.filtered

                        Rectangle {
                            id: rowItem
                            readonly property bool selected: index === LauncherState.selectedIndex
                            Layout.fillWidth: true
                            Layout.preferredHeight: launcher.rowHeight
                            radius: Theme.radiusCard
                            color: "transparent"

                            HoverHandler {
                                id: rowHover
                                onHoveredChanged: if (rowHover.hovered) LauncherState.selectedIndex = index
                            }

                            RowLayout {
                                anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                                spacing: Theme.spaceMd

                                Item {
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28

                                    Rectangle {
                                        anchors.fill: parent
                                        visible: appIcon.status !== Image.Ready
                                        radius: 7
                                        color: Theme.overlay16
                                        Text {
                                            anchors.centerIn: parent
                                            text: LauncherState.initial(modelData)
                                            color: Theme.textSecondary
                                            font.pixelSize: Theme.fontLg
                                            font.weight: Font.Medium
                                        }
                                    }

                                    Image {
                                        id: appIcon
                                        anchors.fill: parent
                                        sourceSize.width: 56; sourceSize.height: 56
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        opacity: status === Image.Ready ? 1 : 0
                                        source: LauncherState.iconFor(modelData)
                                        Behavior on opacity { NumberAnimation { duration: Motion.animMed; easing.type: Motion.easeType } }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.name || ""
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMd
                                        font.weight: rowItem.selected ? Font.DemiBold : Font.Normal
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        visible: text !== ""
                                        text: modelData.genericName || modelData.comment || ""
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontXs
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                    }
                                }

                                Text {
                                    visible: rowItem.selected
                                    text: "↵"
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSm
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (LauncherState.activate(index))
                                        launcher.close();
                                }
                            }
                        }
                    }
                }
            }

            // Fade the bottom edge while more results sit below the fold.
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 24
                opacity: listFlick.contentY + listFlick.height < listFlick.contentHeight - 1 ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Motion.animFast } }
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 1.0; color: Theme.glassRaisedBottom }
                }
            }
            }

            // ---- Empty State (FIXED: guarded against evalMode too!) ---------
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: launcher.rowHeight
                visible: !LauncherState.commandMode && !LauncherState.evalMode && LauncherState.filteredCount === 0

                Text {
                    anchors.centerIn: parent
                    text: "没有匹配的应用"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMd
                }
            }

            // ---- Footer -----------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: launcher.footerHeight
                spacing: Theme.spaceSm
                Text {
                    text: "↑↓ 选择  ·  ↵ 打开  ·  > 运行命令  ·  = 计算  ·  Esc 关闭"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontXs
                }
            }
        }
    }
}
