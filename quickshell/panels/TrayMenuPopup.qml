// TrayMenuPopup.qml — tray DBusMenu rendered natively by Quickshell.
// QsMenuAnchor would need `//@ pragma UseQApplication` (QtWidgets platform
// menus), which changes the shell's application mode globally. Reading the
// same DBusMenu tree through QsMenuOpener and drawing it ourselves keeps the
// shell in its normal mode and still supports separators, disabled rows,
// check marks and one level of submenu.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: popup

    screen: TrayState.popupScreen || DockState.dockScreen || ShellState.focusedScreen
    readonly property int rowHeight: 28
    readonly property int menuWidth: 248
    readonly property int separatorHeight: 7

    readonly property var entries: {
        if (!opener.children)
            return [];
        var v = opener.children.values;
        return v ? v : [];
    }

    readonly property int mainRows: popup.entries.length

    // Separators are 7px, not rowHeight: sizing every entry as a full row left
    // ~84px of blank glass below the last item in menus with several dividers
    // (user: "这个展开的菜单栏底部留空太大了").
    readonly property int contentHeight: {
        var h = 12;
        for (var i = 0; i < popup.entries.length; i++) {
            var e = popup.entries[i];
            h += (e && e.isSeparator) ? popup.separatorHeight : popup.rowHeight;
        }
        return h;
    }

    // Show only once the DBusMenu rows are present and the geometry has been
    // latched. Otherwise the surface is first mapped at ~0 height and visibly
    // grows (sometimes up, sometimes down) after it appears.
    readonly property bool ready: TrayMenuState.menuVisible && TrayMenuState.canOpen
                                  && popup.mainRows > 0
    property bool shown: false
    property real latchedTop: 8
    property real latchedLeft: 8

    visible: popup.shown
    WlrLayershell.namespace: "clarity-tray-menu"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    onVisibleChanged: {
        if (visible)
            focusSink.forceActiveFocus();
    }

    readonly property real screenW: popup.screen ? popup.screen.width : 1920
    readonly property real screenH: popup.screen ? popup.screen.height : 1200

    function latchGeometry() {
        var h = popup.contentHeight;
        popup.latchedTop = Math.max(8, Math.min(popup.screenH - h - 8,
                                                TrayMenuState.anchorY - h - 6));
        popup.latchedLeft = Math.max(8, Math.min(popup.screenW - popup.menuWidth - 8,
                                                 TrayMenuState.anchorX - popup.menuWidth + 24));
        TrayMenuState.menuTop = popup.latchedTop;
        TrayMenuState.menuLeft = popup.latchedLeft;
    }

    // DBusMenu children can arrive in several batches; latch after a beat so
    // the first frame already has the final row set (and the right height).
    Timer {
        id: showTimer
        interval: 30
        repeat: false
        onTriggered: {
            if (popup.ready) {
                popup.latchGeometry();
                popup.shown = true;
            }
        }
    }

    onReadyChanged: {
        if (popup.ready) {
            showTimer.restart();
        } else {
            showTimer.stop();
            popup.shown = false;
            TrayMenuState.menuTop = -1;
            TrayMenuState.menuLeft = -1;
        }
    }

    // If rows still settle while the menu is mapped, keep its bottom edge
    // pinned by relatching instead of leaving it growing off-screen.
    onContentHeightChanged: {
        if (popup.shown)
            popup.latchGeometry();
    }

    // A different tray item can be opened while the menu is already visible;
    // re-latch on the new anchor instead of leaving the surface where it was.
    Connections {
        target: TrayMenuState
        function onAnchorXChanged() { if (popup.ready) popup.latchGeometry(); }
        function onAnchorYChanged() { if (popup.ready) popup.latchGeometry(); }
    }

    // Fixed offsets: the bottom edge sits 6px above the cursor. The menu is
    // mapped at its final size, so it appears in place with no movement.
    anchors { top: true; left: true }
    margins {
        top: popup.latchedTop
        left: popup.latchedLeft
    }

    implicitWidth: popup.menuWidth
    implicitHeight: popup.contentHeight
    color: "transparent"

    QsMenuOpener {
        id: opener
        menu: TrayMenuState.canOpen ? TrayMenuState.openItem.menu : null
    }

    Item {
        id: focusSink
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: TrayMenuState.closeMenu()
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        GlassPanel {
            Layout.preferredWidth: popup.menuWidth
            Layout.fillHeight: true
            panelRadius: Theme.radiusPopover
            panelColor: Theme.glassDeeper
            showHighlight: true

            Column {
                anchors { fill: parent; margins: 6 }
                spacing: 0

                Repeater {
                    model: popup.entries

                    Item {
                        id: row
                        width: popup.menuWidth - 12
                        height: modelData && modelData.isSeparator ? popup.separatorHeight : popup.rowHeight

                        Rectangle {
                            visible: modelData && modelData.isSeparator
                            anchors.verticalCenter: parent.verticalCenter
                            x: 8
                            width: parent.width - 16
                            height: 1
                            color: Theme.separatorSoft
                        }

                        Rectangle {
                            visible: !(modelData && modelData.isSeparator)
                            anchors.fill: parent
                            anchors.margins: 1
                            radius: Theme.radiusSmall
                            color: rowHover.hovered && modelData && modelData.enabled
                                ? Theme.overlay1E : "transparent"
                            Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                        }

                        RowLayout {
                            visible: !(modelData && modelData.isSeparator)
                            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                            spacing: 8

                            // Check-mark column keeps every label aligned.
                            Item {
                                Layout.preferredWidth: 12
                                Layout.preferredHeight: 12
                                Image {
                                    anchors.fill: parent
                                    visible: modelData && modelData.checkState === Qt.Checked
                                    sourceSize.width: 24
                                    sourceSize.height: 24
                                    fillMode: Image.PreserveAspectFit
                                    opacity: 0.8
                                    source: Theme.themedIcon("object-select-symbolic",
                                            "/usr/share/icons/Adwaita/symbolic/actions/object-select-symbolic.svg")
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: modelData ? modelData.text : ""
                                color: modelData && modelData.enabled ? Theme.textPrimary : Theme.textMuted
                                font.pixelSize: Theme.fontMd
                            }

                            Image {
                                Layout.preferredWidth: 9
                                Layout.preferredHeight: 9
                                visible: modelData && modelData.hasChildren
                                sourceSize.width: 18
                                sourceSize.height: 18
                                fillMode: Image.PreserveAspectFit
                                opacity: 0.6
                                source: Theme.themedIcon("go-next-symbolic",
                                        "/usr/share/icons/Adwaita/symbolic/actions/go-next-symbolic.svg")
                            }
                        }

                        HoverHandler {
                            id: rowHover
                            onHoveredChanged: {
                                if (!modelData || modelData.isSeparator)
                                    return;
                                if (rowHover.hovered && modelData.hasChildren) {
                                    TrayMenuState.hoveredRowY = row.mapToItem(null, 0, 0).y;
                                    TrayMenuState.hoveredEntry = modelData;
                                } else if (rowHover.hovered && !modelData.hasChildren) {
                                    TrayMenuState.hoveredEntry = null;
                                    TrayMenuState.hoveredRowY = 0;
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !!(modelData && modelData.enabled && !modelData.isSeparator)
                            cursorShape: Qt.PointingHandCursor
                            onClicked: TrayMenuState.trigger(modelData)
                        }
                    }
                }
            }
        }

    }
}
