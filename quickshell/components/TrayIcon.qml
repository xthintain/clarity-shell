// TrayIcon.qml — one StatusNotifierItem rendered as a 16px dock icon.
// Left click activate, middle click secondaryActivate, right click opens the
// item's DBusMenu through TrayMenuState (rendered by panels/TrayMenuPopup.qml),
// wheel scroll. Falls back to the title's first letter when the theme has no
// icon.
import QtQuick
import Quickshell
import ".."

Item {
    id: root

    property var item: null
    property int iconSize: 16
    property bool compact: false      // true = inside the overflow popup

    // Absolute screen-space origin of the layer surface this icon lives in.
    // mapToItem() only yields surface-local coordinates; without the origin the
    // menu would be placed against (0,0) of the screen.
    property var hostScreen: null
    property real hostX: 0
    property real hostY: 0

    implicitWidth: root.compact ? 28 : root.iconSize + 6
    implicitHeight: root.compact ? 28 : root.iconSize + 6

    readonly property string iconSource: TrayState.iconFor(root.item)
    readonly property bool attention: TrayState.needsAttention(root.item)

    // A menu handle only exists for items that advertise one.
    readonly property bool hasMenu: !!(root.item && root.item.hasMenu && root.item.menu)
    readonly property bool onlyMenu: !!(root.item && root.item.onlyMenu)

    signal activated()
    signal secondaryActivated()
    signal wheeled(int delta)
    signal menuRequested()

    // Quickshell's QsMenuAnchor needs `//@ pragma UseQApplication`, so the menu
    // is rendered by panels/TrayMenuPopup.qml from the same DBusMenu tree.
    // All we have to do here is hand over the item plus a screen position.
    function openMenu() {
        DockState.clearPreview();
        if (!root.hasMenu) {
            TrayMenuState.record(root.item, "fallback");
            root.activated();          // no menu -> behave like a left click
            return;
        }
        // Close other flyouts, but keep the tray overflow popup itself mapped:
        // right-clicking an icon inside the expanded bar must not make the bar
        // vanish under the user (the context menu is anchored above it).
        if (!root.compact)
            ShellState.closeAll();
        if (root.hostScreen)
            TrayState.popupScreen = root.hostScreen;
        var p = root.mapToItem(null, root.width / 2, root.height / 2);
        // Inside the overflow popup the menu is anchored to the popup's top
        // edge, not the icon centre: the popup stays mapped and a menu growing
        // from the icon would cover it.
        var py = root.compact ? root.hostY - 4 : root.hostY + p.y;
        TrayMenuState.openMenu(root.item, root.hostX + p.x, py);
        root.menuRequested();
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusSmall
        color: hover.hovered ? Theme.overlay1E : "transparent"
        border.width: root.attention ? 1 : 0
        border.color: Theme.warn

        Behavior on color { ColorAnimation { duration: Motion.animFast; easing.type: Motion.easeType } }

        HoverHandler {
            id: hover
            onHoveredChanged: {
                if (!root.compact)
                    return;
                var lbl = root.item ? String(root.item.title || root.item.id || "") : "";
                if (hover.hovered)
                    TrayState.hoveredLabel = lbl;
                else if (TrayState.hoveredLabel === lbl)
                    TrayState.hoveredLabel = "";
            }
        }

        Image {
            id: trayImg
            anchors.centerIn: parent
            width: root.iconSize
            height: root.iconSize
            sourceSize.width: root.iconSize * 2
            sourceSize.height: root.iconSize * 2
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            opacity: status === Image.Ready ? 1 : 0
            source: root.iconSource
        }

        // Letter fallback: shown whenever the icon URL is missing or failed to load.
        Text {
            anchors.centerIn: parent
            visible: trayImg.status !== Image.Ready
            text: TrayState.initial(root.item)
            color: Theme.textSecondary
            font.pixelSize: Theme.fontSm
            font.weight: Font.Medium
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: function (mouse) {
                if (mouse.button === Qt.RightButton) {
                    root.openMenu();
                } else if (mouse.button === Qt.MiddleButton) {
                    TrayMenuState.closeMenu();
                    DockState.clearPreview();
                    ShellState.closeAll();
                    root.secondaryActivated();
                } else if (root.hasMenu && root.onlyMenu) {
                    // SNI spec: onlyMenu items do not respond to activate().
                    root.openMenu();
                } else {
                    TrayMenuState.closeMenu();
                    DockState.clearPreview();
                    ShellState.closeAll();
                    root.activated();
                }
            }
            onWheel: function (wheel) {
                root.wheeled(wheel.angleDelta.y);
            }
        }
    }
}
