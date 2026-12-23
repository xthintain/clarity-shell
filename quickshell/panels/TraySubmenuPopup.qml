// TraySubmenuPopup.qml — one level of tray DBus submenu, in its own layer
// surface. Keeping it out of TrayMenuPopup means the main menu never resizes
// (and therefore never moves) when a submenu is hovered: both surfaces are
// mapped at their final size and simply appear where they belong.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../components"

PanelWindow {
    id: sub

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

    readonly property real screenW: sub.screen ? sub.screen.width : 1920
    readonly property real screenH: sub.screen ? sub.screen.height : 1200
    readonly property int subHeight: {
        var h = 12;
        for (var i = 0; i < sub.entries.length; i++) {
            var e = sub.entries[i];
            h += (e && e.isSeparator) ? sub.separatorHeight : sub.rowHeight;
        }
        return h;
    }

    // Wait for the submenu's DBus rows and the main menu's latched geometry;
    // then map the surface at its final size in one go.
    readonly property bool ready: TrayMenuState.menuVisible
                                  && TrayMenuState.hoveredEntry !== null
                                  && TrayMenuState.menuTop >= 0
                                  && sub.entries.length > 0
    property bool shown: false
    visible: sub.shown

    onReadyChanged: sub.shown = sub.ready

    WlrLayershell.namespace: "clarity-tray-submenu"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Right of the main menu; flip to its left when there is not enough room.
    readonly property real preferredLeft: TrayMenuState.menuLeft + sub.menuWidth
    readonly property real subLeft: sub.preferredLeft + sub.menuWidth <= sub.screenW - 8
                                    ? sub.preferredLeft
                                    : Math.max(8, TrayMenuState.menuLeft - sub.menuWidth)

    anchors { top: true; left: true }
    margins {
        top: Math.max(8, Math.min(sub.screenH - sub.subHeight - 8,
                                  TrayMenuState.menuTop + TrayMenuState.hoveredRowY - 6))
        left: sub.subLeft
    }

    implicitWidth: sub.menuWidth
    implicitHeight: sub.subHeight
    color: "transparent"

    QsMenuOpener {
        id: opener
        menu: TrayMenuState.hoveredEntry ? TrayMenuState.hoveredEntry : null
    }

    GlassPanel {
        anchors.fill: parent
        panelRadius: Theme.radiusPopover
        panelColor: Theme.glassDeeper
        showHighlight: true

        Column {
            anchors { fill: parent; margins: 6 }
            spacing: 0

            Repeater {
                model: sub.entries

                Item {
                    width: sub.menuWidth - 12
                    height: modelData && modelData.isSeparator ? sub.separatorHeight : sub.rowHeight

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
                        color: subHover.hovered && modelData && modelData.enabled
                            ? Theme.overlay1E : "transparent"
                        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }
                    }

                    RowLayout {
                        visible: !(modelData && modelData.isSeparator)
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        spacing: 8

                        // Check / radio toggle indicator column (aligns all submenu labels).
                        Item {
                            Layout.preferredWidth: 12
                            Layout.preferredHeight: 12

                            Rectangle {
                                anchors.centerIn: parent
                                width: 6
                                height: 6
                                radius: 3
                                color: Theme.textPrimary
                                opacity: 0.85
                                visible: !!(modelData
                                            && modelData.checkState === Qt.Checked
                                            && modelData.buttonType === QsMenuButtonType.RadioButton)
                            }

                            Image {
                                anchors.fill: parent
                                visible: !!(modelData
                                            && modelData.checkState === Qt.Checked
                                            && modelData.buttonType !== QsMenuButtonType.RadioButton)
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
                    }

                    HoverHandler { id: subHover }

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
