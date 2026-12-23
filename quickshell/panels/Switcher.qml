// Switcher.qml — Alt-Tab window switcher (SUPER+Tab) v4.2.
// Fixes: dynamic screen.width/height centering (G5), Liquid Obsidian glass (G8).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import ".."
import "../components"

PanelWindow {
    id: switcher

    screen: ShellState.focusedScreen
    readonly property real screenW: switcher.screen ? switcher.screen.width : 1920
    readonly property real screenH: switcher.screen ? switcher.screen.height : 1200
    readonly property int cellW: 244
    readonly property int cellH: 160
    readonly property int maxCols: Math.max(1, Math.min(4, Math.floor((switcher.screenW - 80) / (switcher.cellW + Theme.spaceMd))))
    readonly property int columns: Math.min(switcher.maxCols, Math.max(1, SwitcherState.count))
    readonly property int rows: Math.max(1, Math.ceil(SwitcherState.count / columns))
    readonly property int maxVisibleRows: Math.max(1, Math.floor((switcher.screenH - Theme.dockHeight - 140) / (switcher.cellH + Theme.spaceMd)))
    readonly property int visibleRows: Math.min(switcher.rows, switcher.maxVisibleRows)

    visible: SwitcherState.open && SwitcherState.count > 0
    onVisibleChanged: {
        if (switcher.visible)
            focusSink.forceActiveFocus();
    }
    WlrLayershell.namespace: "clarity-switcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    anchors { top: true; left: true }
    margins {
        top: Math.max(40, Math.round((switcher.screenH - switcher.implicitHeight) / 2))
        left: Math.max(40, Math.round((switcher.screenW - switcher.implicitWidth) / 2))
    }
    implicitWidth: switcher.columns * switcher.cellW + (switcher.columns - 1) * Theme.spaceMd + Theme.spaceLg * 2
    implicitHeight: switcher.visibleRows * switcher.cellH + (switcher.visibleRows - 1) * Theme.spaceMd + Theme.spaceLg * 2 + 32
    color: "transparent"

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: SwitcherState.closeSwitcher()
        Keys.onReturnPressed: SwitcherState.activate(SwitcherState.selectedIndex)
        Keys.onEnterPressed: SwitcherState.activate(SwitcherState.selectedIndex)
        Keys.onTabPressed: SwitcherState.moveSelection(1)
        Keys.onBacktabPressed: SwitcherState.moveSelection(-1)
        Keys.onPressed: function (ev) {
            if (ev.key === Qt.Key_Right) { SwitcherState.moveSelection(1); ev.accepted = true; }
            else if (ev.key === Qt.Key_Left) { SwitcherState.moveSelection(-1); ev.accepted = true; }
            else if (ev.key === Qt.Key_Down) { SwitcherState.moveSelection(switcher.columns); ev.accepted = true; }
            else if (ev.key === Qt.Key_Up) { SwitcherState.moveSelection(-switcher.columns); ev.accepted = true; }
        }
    }

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        ColumnLayout {
            anchors { fill: parent; margins: Theme.spaceLg }
            spacing: Theme.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm
                SectionHeader { section: "Windows" }
                Text { text: SwitcherState.count; color: Theme.textMuted; font.family: Theme.monoFamily; font.pixelSize: Theme.fontXs }
                Item { Layout.fillWidth: true }
                Text { text: "Tab / arrows · ↵ focus · Esc cancel"; color: Theme.textMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontXs }
            }

            Flickable {
                id: gridFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: gridLayout.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                Connections {
                    target: SwitcherState
                    function onSelectedIndexChanged() {
                        if (!switcher.visible || switcher.columns <= 0)
                            return;
                        var r = Math.floor(SwitcherState.selectedIndex / switcher.columns);
                        var rowStep = switcher.cellH + Theme.spaceMd;
                        var top = r * rowStep;
                        var bottom = top + switcher.cellH;
                        if (top < gridFlick.contentY)
                            gridFlick.contentY = top;
                        else if (bottom > gridFlick.contentY + gridFlick.height)
                            gridFlick.contentY = Math.max(0, bottom - gridFlick.height);
                    }
                }

            GridLayout {
                id: gridLayout
                width: gridFlick.width
                columns: switcher.columns
                rowSpacing: Theme.spaceMd
                columnSpacing: Theme.spaceMd

                Repeater {
                    model: SwitcherState.windows

                    Rectangle {
                        id: cell
                        readonly property bool selected: index === SwitcherState.selectedIndex
                        Layout.preferredWidth: switcher.cellW
                        Layout.preferredHeight: switcher.cellH
                        radius: Theme.radiusCard
                        color: selected ? Theme.squircleHi : Theme.squircle
                        border.width: selected ? 2 : 1
                        border.color: selected ? Theme.accent : Theme.borderInner
                        clip: true

                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        Behavior on border.color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

                        HoverHandler {
                            id: cellHover
                            onHoveredChanged: if (cellHover.hovered) SwitcherState.selectedIndex = index
                        }

                        ScreencopyView {
                            id: thumb
                            anchors { top: parent.top; left: parent.left; right: parent.right }
                            height: parent.height - 36
                            captureSource: modelData
                            live: false
                            paintCursor: false
                            visible: thumb.hasContent
                        }

                        Text {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -16
                            visible: !thumb.hasContent
                            text: SwitcherState.initial(modelData)
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: 34
                            font.weight: Font.Medium
                            opacity: 0.55
                        }

                        Rectangle {
                            anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                            height: 36
                            color: Theme.titleStrip

                            Column {
                                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 1
                                Text {
                                    width: parent.width
                                    text: SwitcherState.label(modelData)
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSm
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width
                                    text: SwitcherState.appLabel(modelData)
                                    visible: text !== ""
                                    color: Theme.textMuted
                                    font.family: Theme.monoFamily
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: SwitcherState.activate(index)
                        }
                    }
                }
            }
            }
        }
    }
}
