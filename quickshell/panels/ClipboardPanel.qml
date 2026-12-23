// ClipboardPanel.qml — cliphist history browser (SUPER+SHIFT+V).
// Reads the list through ClipboardState, filters as you type, copies the
// selected entry back into the Wayland clipboard and can delete single rows or
// wipe the database. No QtQuick.Controls: the search field is a plain TextInput.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: panel

    screen: ShellState.popoverScreen
    readonly property real screenW: panel.screen ? panel.screen.width : 1920
    readonly property real screenH: panel.screen ? panel.screen.height : 1200
    readonly property int panelWidth: Math.min(460, Math.max(300, Math.round(panel.screenW - 32)))
    readonly property int panelHeight: Math.min(560, Math.max(300, Math.round(panel.screenH - Theme.dockHeight - 64)))

    visible: ShellState.clipboardOpen
    WlrLayershell.namespace: "clarity-clipboard"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    anchors { top: true; left: true }
    margins {
        top: Math.max(48, Math.round((panel.screenH - panel.panelHeight) * 0.25))
        left: Math.max(16, Math.round((panel.screenW - panel.panelWidth) / 2))
    }
    implicitWidth: panel.panelWidth
    implicitHeight: panel.panelHeight
    color: "transparent"

    function close() {
        ShellState.clipboardOpen = false;
    }

    function openAndRefresh() {
        ClipboardState.refresh();
        ShellState.openOnly("clipboard");
    }

    function commitCopy() {
        if (filterDebounce.running) {
            filterDebounce.stop();
            ClipboardState.setQuery(search.text);
        }
        if (ClipboardState.copy(ClipboardState.selectedIndex))
            panel.close();
    }

    // Scrolls the list so the highlighted row is visible.
    function revealSelected() {
        var rowH = 48;                     // 46 + 2 spacing
        var top = ClipboardState.selectedIndex * rowH;
        var bottom = top + 46;
        var target = listFlick.contentY;
        if (top < listFlick.contentY)
            target = top;
        else if (bottom > listFlick.contentY + listFlick.height)
            target = bottom - listFlick.height;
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

    Connections {
        target: ClipboardState
        function onSelectedIndexChanged() {
            if (panel.visible && !listFlick.moving)
                panel.revealSelected();
        }
    }

    property bool _openInitialized: false

    function _focusSearch() {
        if (!panel.visible)
            return;
        search.forceActiveFocus();
    }

    function _onOpened() {
        if (panel._openInitialized)
            return;
        panel._openInitialized = true;
        filterDebounce.stop();
        search.text = "";
        ClipboardState.setQuery("");
        ClipboardState.refresh();
        listFlick.contentY = 0;
        panel._focusSearch();
        Qt.callLater(panel._focusSearch);
        focusRetry.restart();
    }

    // Refresh & reset search each time the panel becomes visible (and on
    // Component.onCompleted when instantiated via LazyLoader while already open).
    onVisibleChanged: {
        if (visible)
            panel._onOpened();
        else {
            focusRetry.stop();
            panel._openInitialized = false;
        }
    }

    Component.onCompleted: {
        if (panel.visible)
            panel._onOpened();
    }

    Timer {
        id: focusRetry
        interval: 40
        repeat: false
        onTriggered: panel._focusSearch()
    }

    // One-frame coalescing so results follow typing without visible lag.
    Timer {
        id: filterDebounce
        interval: 16
        repeat: false
        onTriggered: ClipboardState.setQuery(search.text)
    }

    Item {
        id: focusSink
        anchors.fill: parent
        Keys.onEscapePressed: panel.close()
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassRaised
        showHighlight: false

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceMd

            // ---- header ------------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                SectionHeader { section: "剪贴板" }

                Text {
                    text: ClipboardState.filteredCount + (ClipboardState.query === ""
                        ? "" : " / " + ClipboardState.count)
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                }

                Item { Layout.fillWidth: true }

                // Wipe the whole history.
                Rectangle {
                    width: 22; height: 22
                    radius: Theme.radiusChip
                    color: wipeHover.hovered ? Theme.overlay24 : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: wipeHover }

                    Image {
                        anchors.centerIn: parent
                        width: 12; height: 12
                        sourceSize.width: 24; sourceSize.height: 24
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.75
                        source: Theme.themedIcon("edit-clear-all-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/edit-clear-all-symbolic.svg")
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ClipboardState.wipe()
                    }
                }

                Rectangle {
                    width: 22; height: 22
                    radius: Theme.radiusChip
                    color: xHover.hovered ? Theme.overlay24 : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                    HoverHandler { id: xHover }

                    Image {
                        anchors.centerIn: parent
                        width: 10; height: 10
                        sourceSize.width: 20; sourceSize.height: 20
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.75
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

            // ---- search field ------------------------------------------------
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                radius: Theme.radiusButton
                color: Theme.overlay14
                border.width: 1
                border.color: search.activeFocus ? Theme.borderHover : Theme.border

                Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                RowLayout {
                    anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                    spacing: Theme.spaceSm

                    Image {
                        Layout.preferredWidth: 12
                        Layout.preferredHeight: 12
                        sourceSize.width: 24; sourceSize.height: 24
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.55
                        source: Theme.themedIcon("edit-find-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/edit-find-symbolic.svg")
                    }

                    TextInput {
                        id: search
                        Layout.fillWidth: true
                        color: Theme.textPrimary
                        font.pixelSize: Theme.fontMd
                        selectionColor: Theme.accentSoft
                        selectedTextColor: Theme.textPrimary
                        clip: true
                        focus: panel.visible

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: search.text === ""
                            text: "搜索剪贴板历史…"
                            color: Theme.textMuted
                            font.pixelSize: Theme.fontMd
                        }

                        onTextChanged: filterDebounce.restart()

                        Keys.onEscapePressed: {
                            if (search.text !== "") {
                                filterDebounce.stop();
                                search.text = "";
                                ClipboardState.setQuery("");
                            } else {
                                panel.close();
                            }
                        }
                        // Return / keypad Enter flushes pending filter debounce then copies the highlighted row.
                        Keys.onReturnPressed: panel.commitCopy()
                        Keys.onEnterPressed: panel.commitCopy()
                        Keys.onDownPressed: {
                            ClipboardState.moveSelection(1);
                            panel.revealSelected();
                        }
                        Keys.onUpPressed: {
                            ClipboardState.moveSelection(-1);
                            panel.revealSelected();
                        }
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.separator }

            // ---- empty state -------------------------------------------------
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: ClipboardState.filteredCount === 0

                Column {
                    anchors.centerIn: parent
                    spacing: Theme.spaceSm

                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 28; height: 28
                        sourceSize.width: 56; sourceSize.height: 56
                        fillMode: Image.PreserveAspectFit
                        opacity: 0.35
                        source: Theme.themedIcon("edit-paste-symbolic",
                                "/usr/share/icons/Adwaita/symbolic/actions/edit-paste-symbolic.svg")
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: !ClipboardState.available ? "未安装 cliphist 或 wl-clipboard"
                              : (ClipboardState.loading ? "加载中…"
                              : (ClipboardState.count === 0 ? "剪贴板历史为空"
                                                            : "没有匹配项"))
                        color: Theme.textMuted
                        font.pixelSize: Theme.fontMd
                    }
                }
            }

            // ---- entry list ---------------------------------------------------
            Flickable {
                id: listFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: ClipboardState.filteredCount > 0
                clip: true
                contentWidth: width
                contentHeight: rows.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                onMovementStarted: scrollAnim.stop()

                Rectangle {
                    id: selHighlight
                    width: rows.width
                    height: 46
                    y: Math.max(0, Math.min(ClipboardState.selectedIndex, ClipboardState.filteredCount - 1)) * 48
                    radius: Theme.radiusButton
                    color: Theme.accentTile
                    Behavior on y { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                }

                ColumnLayout {
                    id: rows
                    width: parent.width
                    spacing: 2

                    Repeater {
                        model: ClipboardState.filtered

                        Rectangle {
                            id: rowItem
                            Layout.fillWidth: true
                            Layout.preferredHeight: 46
                            radius: Theme.radiusButton
                            readonly property bool selected: index === ClipboardState.selectedIndex
                            property bool revealed: false
                            readonly property bool masked: modelData.sensitive === true && !revealed
                            color: "transparent"

                            HoverHandler {
                                id: rowHover
                                onHoveredChanged: {
                                    if (hovered)
                                        ClipboardState.selectIndex(index);
                                }
                            }

                            RowLayout {
                                anchors { fill: parent; leftMargin: 10; rightMargin: 6 }
                                spacing: Theme.spaceSm

                                // Type badge: image / binary / text.
                                Rectangle {
                                    Layout.preferredWidth: 22
                                    Layout.preferredHeight: 22
                                    radius: Theme.radiusChip
                                    color: modelData.kind === "image" ? Theme.accentSoft33
                                         : (modelData.kind === "binary" ? Theme.warnSoft
                                         : (modelData.sensitive ? Theme.warnSoft : Theme.overlay18))

                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.kind === "image" ? "IMG"
                                              : (modelData.kind === "binary" ? "BIN"
                                              : (modelData.sensitive ? "***" : "TXT"))
                                        color: Theme.textSecondary
                                        font.pixelSize: 8
                                        font.bold: true
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        Layout.fillWidth: true
                                        text: rowItem.masked
                                              ? "•".repeat(Math.min(12, Math.max(6, String(modelData.preview).length)))
                                              : modelData.preview
                                        color: Theme.textPrimary
                                        font.pixelSize: Theme.fontMd
                                        font.letterSpacing: rowItem.masked ? 1.5 : 0
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.detail || ""
                                        color: Theme.textMuted
                                        font.pixelSize: Theme.fontXs
                                        elide: Text.ElideRight
                                    }
                                }

                                // Reveal toggle for masked rows, only visible on hover.
                                Rectangle {
                                    visible: modelData.sensitive === true
                                    Layout.preferredWidth: 22
                                    Layout.preferredHeight: 22
                                    radius: Theme.radiusChip
                                    opacity: rowHover.hovered || rowItem.revealed ? 1 : 0
                                    color: eyeHover.hovered ? Theme.overlay24 : "transparent"

                                    Behavior on opacity { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                                    HoverHandler { id: eyeHover }

                                    Image {
                                        anchors.centerIn: parent
                                        width: 12; height: 12
                                        sourceSize.width: 24; sourceSize.height: 24
                                        fillMode: Image.PreserveAspectFit
                                        opacity: 0.8
                                        source: rowItem.revealed
                                                ? Theme.themedIcon("view-conceal-symbolic",
                                                      "/usr/share/icons/Adwaita/symbolic/actions/view-conceal-symbolic.svg")
                                                : Theme.themedIcon("view-reveal-symbolic",
                                                      "/usr/share/icons/Adwaita/symbolic/actions/view-reveal-symbolic.svg")
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: rowItem.revealed = !rowItem.revealed
                                    }
                                }

                                // Per-row delete, only visible on hover.
                                Rectangle {
                                    Layout.preferredWidth: 22
                                    Layout.preferredHeight: 22
                                    radius: Theme.radiusChip
                                    opacity: rowHover.hovered ? 1 : 0
                                    color: delHover.hovered ? Theme.dangerBorder : "transparent"

                                    Behavior on opacity { NumberAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                                    HoverHandler { id: delHover }

                                    Image {
                                        anchors.centerIn: parent
                                        width: 10; height: 10
                                        sourceSize.width: 20; sourceSize.height: 20
                                        fillMode: Image.PreserveAspectFit
                                        opacity: 0.8
                                        source: Theme.themedIcon("edit-delete-symbolic",
                                                "/usr/share/icons/Adwaita/symbolic/actions/edit-delete-symbolic.svg")
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: ClipboardState.remove(index)
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                // Keep the delete button on top of the row click.
                                z: -1
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    ClipboardState.selectIndex(index);
                                    ClipboardState.copy(index);
                                    panel.close();
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true; height: Theme.spaceSm }
                }
            }

            // ---- footer -------------------------------------------------------
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm

                Text {
                    text: "↑↓ 选择  ·  ↵ 复制  ·  Esc 关闭"
                    color: Theme.textMuted
                    font.pixelSize: Theme.fontXs
                }

            }
        }
    }
}
