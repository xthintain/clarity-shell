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

    readonly property real screenW: launcher.screen ? launcher.screen.width : 1920
    readonly property real screenH: launcher.screen ? launcher.screen.height : 1200
    readonly property int panelWidth: 640
    readonly property int rowHeight: 48
    readonly property int maxRows: 8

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
    implicitHeight: 68 + launcher.visibleRows * launcher.rowHeight + 24
    color: "transparent"

    // Outside clicks are dismissed by MenuCatcher (ShellState.anyPopoverOpen).
    // Do not combine HyprlandFocusGrab with WlrKeyboardFocus.Exclusive: on
    // workspace switches and with fcitx5 IME, focus grab races wl_keyboard.enter
    // and leaves the TextInput unable to receive keystrokes.

    function close() {
        ShellState.launcherOpen = false;
    }

    function revealSelected() {
        var rowH = launcher.rowHeight + 2; // rowHeight + ColumnLayout spacing
        var top = LauncherState.selectedIndex * rowH;
        var bottom = top + launcher.rowHeight;
        if (top < listFlick.contentY)
            listFlick.contentY = top;
        else if (bottom > listFlick.contentY + listFlick.height)
            listFlick.contentY = Math.max(0, bottom - listFlick.height);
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

    Timer {
        id: filterDebounce
        interval: 60
        repeat: false
        onTriggered: {
            LauncherState.setQuery(search.text);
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
                            text: "Spotlight Search…  (> command, = calc)"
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
                    Text { text: "↵ Execute"; color: Theme.textMuted; font.pixelSize: Theme.fontXs }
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
                    Text { text: "↵ Copy"; color: Theme.textMuted; font.pixelSize: Theme.fontXs }
                }
            }

            // ---- Results List -----------------------------------------------
            Flickable {
                id: listFlick
                Layout.fillWidth: true
                Layout.preferredHeight: launcher.visibleRows * launcher.rowHeight
                visible: !LauncherState.commandMode && !LauncherState.evalMode && LauncherState.filteredCount > 0
                clip: true
                contentWidth: width
                contentHeight: rows.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: rows
                    width: parent.width
                    spacing: 2

                    Repeater {
                        model: LauncherState.filtered

                        Rectangle {
                            id: rowItem
                            readonly property bool selected: index === LauncherState.selectedIndex
                            Layout.fillWidth: true
                            Layout.preferredHeight: launcher.rowHeight
                            radius: Theme.radiusCard
                            color: selected ? Theme.accentTile : (rowHover.hovered ? Theme.overlay12 : "transparent")
                            border.width: selected ? 1 : 0
                            border.color: Theme.accentBorder

                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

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
                                    text: modelData.id || ""
                                    color: Theme.textMuted
                                    font.family: Theme.monoFamily
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 140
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

            // ---- Empty State (FIXED: guarded against evalMode too!) ---------
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: launcher.rowHeight
                visible: !LauncherState.commandMode && !LauncherState.evalMode && LauncherState.filteredCount === 0

                Text {
                    anchors.centerIn: parent
                    text: "No matching application"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMd
                }
            }

            // ---- Footer -----------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm
                Text {
                    text: "↑↓ select  ·  ↵ launch  ·  Esc close"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontXs
                }
                Item { Layout.fillWidth: true }
                Text {
                    visible: LauncherState.lastAction !== "none"
                    text: LauncherState.lastAction
                    color: Theme.textMuted
                    font.family: Theme.monoFamily
                    font.pixelSize: Theme.fontXs
                    elide: Text.ElideRight
                    Layout.maximumWidth: 240
                }
            }
        }
    }
}
