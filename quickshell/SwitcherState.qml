// SwitcherState.qml — Alt-Tab window switcher state (singleton).
// Window list combines ToplevelManager (Wayland toplevel-management, providing
// ScreencopyView capture sources and pointer-preserving activate()) with
// DockState.allClients (Hyprland workspace/minimized ground truth) so Cmd+Tab
// stays strictly isolated to non-minimized windows on the active workspace.
pragma Singleton
import QtQuick
import Quickshell.Wayland
import Quickshell.Hyprland

Item {
    id: root
    width: 0
    height: 0

    // ---- state --------------------------------------------------------------
    property bool open: false
    property int selectedIndex: 0
    property string lastAction: "none"

    function _isImeClass(cls) {
        var low = String(cls || "").trim().toLowerCase();
        return low === "fcitx" || low === "fcitx5" || low === "ibus-ui-gtk3";
    }

    // Active-workspace, non-minimized, non-IME { toplevel, address, workspaceId }
    // pairs matched 1-to-1 against DockState.allClients.
    readonly property var _windowEntries: {
        var curWs = (Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id > 0)
            ? Number(Hyprland.focusedWorkspace.id) : 0;
        if (curWs <= 0)
            return [];
        if (!ToplevelManager.toplevels)
            return [];
        var v = ToplevelManager.toplevels.values;
        if (!v)
            return [];

        var clients = DockState.allClients;
        if (!clients || clients.length === 0)
            return [];

        var wsClients = [];
        for (var cIdx = 0; cIdx < clients.length; cIdx++) {
            var c = clients[cIdx];
            if (!c || c.minimized || c.workspaceId !== curWs)
                continue;
            if (root._isImeClass(c.class))
                continue;
            wsClients.push(c);
        }
        if (wsClients.length === 0)
            return [];

        var candidates = [];
        for (var i = 0; i < v.length; i++) {
            var t = v[i];
            if (!t || t.parent || t.minimized)
                continue;
            if (root._isImeClass(t.appId))
                continue;
            candidates.push(t);
        }
        if (candidates.length === 0)
            return [];

        var pairs = DockState.toplevelsForClients(wsClients, candidates);
        var entries = [];
        for (var p = 0; p < pairs.length; p++) {
            entries.push({
                toplevel: pairs[p].toplevel,
                address: pairs[p].client ? String(pairs[p].client.address || "") : "",
                workspaceId: curWs
            });
        }
        return entries;
    }

    // Wayland toplevels exposed to Switcher.qml (ScreencopyView captureSource).
    readonly property var windows: {
        var entries = root._windowEntries;
        var out = [];
        for (var i = 0; i < entries.length; i++)
            out.push(entries[i].toplevel);
        return out;
    }

    readonly property int count: root.windows.length

    onCountChanged: {
        if (root.count === 0) {
            root.selectedIndex = 0;
            if (root.open)
                root.open = false;
        } else if (root.selectedIndex >= root.count) {
            root.selectedIndex = root.count - 1;
        } else if (root.selectedIndex < 0) {
            root.selectedIndex = 0;
        }
    }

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
    function openSwitcher(reverse) {
        if (root.count === 0)
            return false;
        if (reverse === true)
            root.selectedIndex = root.count - 1;
        else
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
    property var pendingEntry: null

    Timer {
        id: activateTimer
        interval: 80
        repeat: false
        onTriggered: {
            if (!root.pendingEntry)
                return;
            var entry = root.pendingEntry;
            root.pendingEntry = null;
            var t = entry.toplevel;
            var addr = String(entry.address || "");
            var targetWs = Number(entry.workspaceId || 0);
            var curWs = DockState.activeWorkspaceId();
            // Never jump across workspaces if the user switched workspaces
            // while the switcher was closing.
            if (curWs <= 0 || targetWs !== curWs) {
                root.lastAction = "activate-stale-ws";
                return;
            }
            if (addr !== "") {
                var stillOnWs = false;
                for (var i = 0; i < DockState.allClients.length; i++) {
                    var c = DockState.allClients[i];
                    if (c && c.address === addr && !c.minimized && c.workspaceId === curWs) {
                        stillOnWs = true;
                        break;
                    }
                }
                if (!stillOnWs) {
                    root.lastAction = "activate-stale-client";
                    return;
                }
            }
            try {
                t.activate();
                if (addr !== "")
                    DockState.raiseAddress(addr);
                root.lastAction = "activate:" + root.label(t);
            } catch (e) {
                if (addr !== "" && DockState.focusAddress(addr))
                    root.lastAction = "activate:" + root.label(t);
                else
                    root.lastAction = "activate-failed";
            }
        }
    }

    function activate(index) {
        if (root.count === 0) {
            root.open = false;
            return false;
        }
        var i = (index === undefined || index === null) ? root.selectedIndex : index;
        if (i < 0 || i >= root.count)
            i = Math.max(0, Math.min(root.count - 1, i));
        var entry = root._windowEntries[i];
        if (!entry || !entry.toplevel) {
            root.open = false;
            return false;
        }
        root.pendingEntry = entry;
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
