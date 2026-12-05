// DockMenu.qml — self-drawn right-click menu for a dock icon (v4.2).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: menu

    screen: DockState.dockScreen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

    readonly property real screenW: menu.screen ? menu.screen.width : 1920
    readonly property real screenH: menu.screen ? menu.screen.height : 1200
    readonly property int menuW: 196
    readonly property int rowH: 32
    readonly property int pad: Theme.spaceSm
    readonly property var items: DockState.menuKey === "" ? [] : DockState.menuItems(DockState.menuKey)
    readonly property int rows: menu.items.length

    // Map the surface only once the row set is known, at its final size, so it
    // appears in place instead of being resized after it is shown.
    readonly property bool ready: DockState.menuKey !== "" && menu.rows > 0
    property bool shown: false
    property real latchedTop: 8
    property real latchedLeft: 8

    visible: menu.shown
    WlrLayershell.namespace: "clarity-dock-menu"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    function latchGeometry() {
        var h = menu.pad * 2 + menu.rows * menu.rowH + 26;
        menu.latchedTop = Math.max(8, Math.min(menu.screenH - h - 8, DockState.menuY - h - 6));
        menu.latchedLeft = Math.max(8, Math.min(menu.screenW - menu.menuW - 8,
                                             DockState.menuX - menu.menuW / 2));
    }

    // Map a beat after the menu becomes ready. The right-click already cleared
    // the hover preview, but its layer surface unmaps one frame late; mapping
    // the menu in the same frame made the preview card visible through the
    // menu's glass. One timer tick (~2 frames) lets the preview go away first.
    Timer {
        id: showTimer
        interval: 30
        repeat: false
        onTriggered: {
            if (menu.ready) {
                menu.latchGeometry();
                menu.shown = true;
            }
        }
    }

    onReadyChanged: {
        if (menu.ready) {
            showTimer.restart();
        } else {
            showTimer.stop();
            menu.shown = false;
        }
    }

    Connections {
        target: DockState
        function onMenuXChanged() { if (menu.ready) menu.latchGeometry(); }
        function onMenuYChanged() { if (menu.ready) menu.latchGeometry(); }
    }

    anchors { top: true; left: true }
    margins {
        top: menu.latchedTop
        left: menu.latchedLeft
    }
    implicitWidth: menu.menuW
    implicitHeight: menu.pad * 2 + menu.rows * menu.rowH + 26
    color: "transparent"

    GlassPanel {
        anchors.fill: parent
        raised: true
        panelRadius: Theme.radiusPopover
        showHighlight: true

        ColumnLayout {
            anchors { fill: parent; margins: menu.pad }
            spacing: 2

            Text {
                Layout.fillWidth: true
                Layout.preferredHeight: 20
                leftPadding: 8
                verticalAlignment: Text.AlignVCenter
                text: DockState.menuName
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontXs
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                Layout.bottomMargin: 2
                color: Theme.separator
            }

            Repeater {
                model: menu.items

                Rectangle {
                    id: row
                    Layout.fillWidth: true
                    Layout.preferredHeight: menu.rowH
                    radius: Theme.radiusButton
                    color: modelData.enabled && rowHover.hovered
                           ? (modelData.key === "quit" ? Theme.dangerTint : Theme.glassHover)
                           : "transparent"

                    Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    HoverHandler { id: rowHover }

                    Text {
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: Text.AlignVCenter
                        text: modelData.label
                        color: !modelData.enabled ? Theme.textMuted
                               : (modelData.key === "quit" && rowHover.hovered ? Theme.danger : Theme.textPrimary)
                        opacity: modelData.enabled ? 1.0 : 0.42
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMd
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: modelData.enabled
                        cursorShape: Qt.PointingHandCursor
                        onClicked: DockState.runMenuAction(modelData.key)
                    }
                }
            }
        }
    }

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: DockState.closeMenu()
    }
}
