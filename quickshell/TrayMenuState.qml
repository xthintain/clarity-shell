// TrayMenuState.qml — tray DBusMenu state + probing.
// Quickshell's own QsMenuAnchor needs `//@ pragma UseQApplication` (QtWidgets
// platform menus), which would switch the whole shell to QApplication mode.
// Instead the menu is rendered by panels/TrayMenuPopup.qml straight from
// QsMenuOpener, which reads the same DBusMenu tree without that requirement.
pragma Singleton
import QtQuick
import Quickshell

Item {
    id: root
    width: 0
    height: 0

    // Last interaction, used by the `tray menuState` IPC probe.
    property string lastMode: "none"     // none | menu | fallback
    property string lastItemId: ""
    property int openCount: 0

    // The item whose menu is currently requested / shown.
    property var openItem: null
    property bool menuVisible: false

    // Hovered submenu parent (QsMenuEntry with hasChildren).
    property var hoveredEntry: null

    // Popup placement, written by the TrayIcon that opened the menu: absolute
    // screen coordinates of the icon centre. The menu grows upward from there.
    property real anchorX: 0
    property real anchorY: 0

    // Resolved geometry of the main menu once it is shown. Latched so later
    // content changes (submenu hover) can never move it.
    property real menuTop: -1
    property real menuLeft: -1

    // Submenu anchor: y of the hovered parent row inside the main menu.
    property real hoveredRowY: 0

    readonly property bool canOpen: !!(root.openItem && root.openItem.hasMenu && root.openItem.menu)

    // IPC probe: a second opener over an arbitrary item so the DBusMenu tree
    // can be dumped without a pointer (evidence for the design-tree node).
    property var probeItem: null

    readonly property var probeEntries: {
        if (!probeOpener.children)
            return [];
        var v = probeOpener.children.values;
        return v ? v : [];
    }

    QsMenuOpener {
        id: probeOpener
        menu: (root.probeItem && root.probeItem.hasMenu && root.probeItem.menu)
              ? root.probeItem.menu : null
    }

    function setProbe(item) {
        root.probeItem = item ? item : null;
    }

    function entriesJson() {
        var out = [];
        for (var i = 0; i < root.probeEntries.length; i++) {
            var e = root.probeEntries[i];
            out.push({
                text: e.text || "",
                separator: !!e.isSeparator,
                enabled: !!e.enabled,
                hasChildren: !!e.hasChildren,
                checked: e.checkState === Qt.Checked
            });
        }
        return JSON.stringify({
            probeItem: root.probeItem ? (root.probeItem.id || root.probeItem.title || "?") : "none",
            count: out.length,
            entries: out
        });
    }

    function openMenu(item, x, y) {
        if (!item)
            return;
        if (!(item.hasMenu && item.menu)) {
            root.record(item, "fallback");
            item.activate();            // no menu -> behave like a left click
            return;
        }
        root.anchorX = x !== undefined ? x : root.anchorX;
        root.anchorY = y !== undefined ? y : root.anchorY;
        root.hoveredEntry = null;
        root.hoveredRowY = 0;
        root.openItem = item;
        root.menuVisible = true;
        root.record(item, "menu");
    }

    function closeMenu() {
        root.menuVisible = false;
        root.hoveredEntry = null;
        root.hoveredRowY = 0;
        root.openItem = null;
    }

    function record(item, mode) {
        root.lastMode = mode;
        root.lastItemId = item ? (item.id || item.title || "?") : "?";
        root.openCount += 1;
    }

    // Activating an entry. DBusMenuItem exposes sendTriggered(); plain
    // QsMenuEntry only has the `triggered` signal.
    function trigger(entry) {
        if (!entry || !entry.enabled || entry.isSeparator)
            return;
        if (entry.hasChildren) {
            root.hoveredEntry = entry;
            return;
        }
        if (entry.sendTriggered)
            entry.sendTriggered();
        else
            entry.triggered();
        root.closeMenu();
        // The overflow popup stays open while the menu is up; once an action
        // runs, dismiss it together with the menu.
        ShellState.trayOpen = false;
    }

    function snapshot() {
        return JSON.stringify({
            mode: root.lastMode,
            item: root.lastItemId,
            opens: root.openCount,
            menuVisible: root.menuVisible,
            anchorX: root.anchorX,
            anchorY: root.anchorY
        });
    }
}
