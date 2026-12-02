// SwitcherState.qml — Alt-Tab window switcher state (singleton).
// Window list comes from ToplevelManager (Wayland toplevel-management), so the
// same objects also provide the thumbnail source for ScreencopyView and the
// activate() call used to focus the selection.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Wayland

Item {
    id: root
    width: 0
    height: 0

    // ---- state --------------------------------------------------------------
    property bool open: false
    property int selectedIndex: 0
    property string lastAction: "none"

    // Toplevels that can be switched to: drop popups (parent != null) and
    // minimised ones, which are not meaningful in a switcher grid.
    readonly property var windows: {
        if (!ToplevelManager.toplevels)
            return [];
        var v = ToplevelManager.toplevels.values;
        if (!v)
            return [];
        var out = [];
        for (var i = 0; i < v.length; i++) {
            var t = v[i];
            if (!t)
                continue;
            if (t.parent)
                continue;
            out.push(t);
        }
        return out;
    }

    readonly property int count: root.windows.length

    function label(t) {
        if (!t)
            return "?";
        var title = String(t.title || "");
        if (title !== "")
            return title;
        return String(t.appId || "?");
    }

    function appLabel(t) {
        if (!t)
            return "";
        return String(t.appId || "");
    }

    function initial(t) {
        var s = root.appLabel(t) !== "" ? root.appLabel(t) : root.label(t);
        return s.slice(0, 1).toUpperCase();
    }

    // ---- selection ----------------------------------------------------------
    function openSwitcher() {
        if (root.count === 0)
            return false;
        // Start on the second window so a single Tab press switches away from
        // the current one (matching the old cycle_next behaviour).
        root.selectedIndex = root.count > 1 ? 1 : 0;
        root.open = true;
        root.lastAction = "open:" + root.count;
        return true;
    }

    function closeSwitcher() {
        root.open = false;
    }

    function moveSelection(delta) {
        if (root.count === 0)
            return;
        root.selectedIndex = ((root.selectedIndex + delta) % root.count + root.count) % root.count;
    }

    // The layer surface holds WlrKeyboardFocus.Exclusive while open; calling
    // toplevel.activate() before it unmaps is immediately undone when focus
    // returns to the previous window. So: close first, then activate on the
    // next event-loop turn after the surface is gone.
    property var pendingToplevel: null

    Timer {
        id: activateTimer
        interval: 80
        repeat: false
        onTriggered: {
            if (!root.pendingToplevel)
                return;
            var t = root.pendingToplevel;
            root.pendingToplevel = null;
            try {
                t.activate();
                root.lastAction = "activate:" + root.label(t);
            } catch (e) {
                root.lastAction = "activate-failed";
            }
        }
    }

    function activate(index) {
        if (root.count === 0)
            return false;
        var i = (index === undefined || index === null) ? root.selectedIndex : index;
        if (i < 0 || i >= root.count)
            return false;
        var t = root.windows[i];
        if (!t)
            return false;
        root.pendingToplevel = t;
        root.open = false;
        activateTimer.restart();
        return true;
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        var names = [];
        for (var i = 0; i < root.windows.length && i < 10; i++)
            names.push(root.label(root.windows[i]));
        return JSON.stringify({
            open: root.open,
            count: root.count,
            selected: root.selectedIndex,
            lastAction: root.lastAction,
            windows: names
        });
    }
}
