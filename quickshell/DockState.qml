// DockState.qml — dock running-indicator + hover-preview state (singleton).
// Windows come from ToplevelManager (Wayland toplevel-management), which gives
// the same objects ScreencopyView needs for a live thumbnail and the
// activate() call used to focus a window. Hyprland.toplevels was tried first
// but returns an empty list under Hyprland 0.57.2, so the Wayland source is
// authoritative here.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io

Item {
    id: root
    width: 0
    height: 0

    // Built-in dock entries. The dock starts from these until the user pins or
    // unpins something; from then on the persisted list replaces them whole
    // (ShellState.pinnedDockApps, "" = never customized). `match` is matched
    // case-insensitively against the toplevel appId (exact or prefix), so
    // `thunar` also catches `Thunar` and `org.xfce.thunar`.
    readonly property var defaultPinnedApps: [
        { name: "Files",    cmd: "thunar",  icon: "org.xfce.thunar",
          match: ["thunar", "org.xfce.thunar"] },
        { name: "Browser",  cmd: "firefox", icon: "firefox",
          match: ["firefox", "org.mozilla.firefox"] },
        { name: "Cursor",   cmd: "cursor",  icon: "co.anysphere.cursor",
          match: ["cursor", "co.anysphere.cursor"] },
        { name: "Terminal", cmd: "kitty",   icon: "kitty",
          match: ["kitty", "foot", "alacritty", "com.mitchellh.ghostty"] }
    ]

    // Live pinned list, rebuilt from ShellState.pinnedDockApps and mutated by
    // pinApp/unpinApp (which persist the full list back).
    property var pinnedApps: []
    property bool _pinsWriting: false

    // Every switchable toplevel: popups (parent != null) are dropped.
    readonly property var windows: {
        if (!ToplevelManager.toplevels)
            return [];
        var v = ToplevelManager.toplevels.values;
        if (!v)
            return [];
        var out = [];
        for (var i = 0; i < v.length; i++) {
            var t = v[i];
            if (!t || t.parent)
                continue;
            out.push(t);
        }
        return out;
    }

    function _matches(appId, app) {
        var id = String(appId || "").toLowerCase();
        if (id === "" || !app || !app.match)
            return false;
        for (var i = 0; i < app.match.length; i++) {
            var m = String(app.match[i]).toLowerCase();
            if (id === m || id.indexOf(m) === 0)
                return true;
        }
        return false;
    }

    // ---- pinning ------------------------------------------------------------
    function _pinnedEntryFromStored(e) {
        if (!e || typeof e !== "object")
            return null;
        var appId = String(e.appId || "");
        var name = String(e.name || appId);
        if (name === "" && appId === "")
            return null;
        return {
            name: name,
            cmd: String(e.cmd || appId),
            icon: String(e.icon || appId || name),
            iconSource: String(e.iconSource
                               || (appId !== "" ? root.resolveIconForAppId(appId) : "")),
            match: (e.match && e.match.length) ? e.match : [appId || name],
            appId: appId
        };
    }

    function _buildPinned() {
        var stored = String(ShellState.pinnedDockApps || "").trim();
        if (stored === "")
            return root.defaultPinnedApps;
        var arr;
        try { arr = JSON.parse(stored); } catch (err) { return root.defaultPinnedApps; }
        if (!arr || arr.length === undefined)
            return root.defaultPinnedApps;
        var out = [];
        for (var i = 0; i < arr.length; i++) {
            var e = root._pinnedEntryFromStored(arr[i]);
            if (e)
                out.push(e);
        }
        return out;
    }

    function _loadPinned() {
        root.pinnedApps = root._buildPinned();
        root.refreshDynamicApps();
    }

    // Persist the whole list (not a delta): unpinning a built-in entry must
    // survive a reload too, so the persisted JSON is the dock's source of
    // truth once the user touches it.
    function _persistPinned() {
        var arr = [];
        for (var i = 0; i < root.pinnedApps.length; i++) {
            var a = root.pinnedApps[i];
            arr.push({
                name: a.name, cmd: a.cmd, icon: a.icon,
                iconSource: a.iconSource || "", appId: a.appId || "",
                match: a.match || []
            });
        }
        var json = JSON.stringify(arr);
        root._pinsTouched = true;
        root._pinsWriting = true;
        ShellState.pinnedDockApps = json;
        root._pinsWriting = false;
        Quickshell.execDetached(["sh", "-c",
            "mkdir -p " + root._shellQuote(root._pinDir)
            + " && printf '%s' " + root._shellQuote(json)
            + " > " + root._shellQuote(root._pinPath)]);
    }

    Connections {
        target: ShellState
        function onPinnedDockAppsChanged() {
            // Ignore the echo of our own persistence write; also picks up the
            // value restored after a reload.
            if (!root._pinsWriting)
                root._loadPinned();
        }
    }

    // Durable copy. PersistentProperties only survives in-process reloads, so
    // the pinned list is mirrored to a JSON file in the shell's state dir
    // (same pattern as NotificationStore).
    readonly property string _pinDir: Quickshell.statePath("clarity")
    readonly property string _pinPath: Quickshell.statePath("clarity/dock-pins.json")
    property string _pinLoadBuf: ""
    property bool _pinsTouched: false

    function _shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    Process {
        id: pinLoader
        command: ["cat", root._pinPath]
        stdout: SplitParser {
            onRead: function (line) { root._pinLoadBuf += line + "\n"; }
        }
        onExited: function (code) {
            var text = root._pinLoadBuf.trim();
            root._pinLoadBuf = "";
            // A pin made before this read finished wins; otherwise the file is
            // the durable truth (fresh process or soft reload).
            if (code !== 0 || text === "" || root._pinsTouched
                    || text === String(ShellState.pinnedDockApps).trim())
                return;
            root._pinsWriting = true;
            ShellState.pinnedDockApps = text;
            root._pinsWriting = false;
            root._loadPinned();
        }
    }

    function pinnedEntryFor(appId) {
        var id = String(appId || "");
        if (id === "")
            return null;
        for (var i = 0; i < root.pinnedApps.length; i++) {
            if (root._matches(id, root.pinnedApps[i]))
                return root.pinnedApps[i];
        }
        return null;
    }

    function isAppPinned(app) {
        if (!app)
            return false;
        for (var i = 0; i < root.pinnedApps.length; i++) {
            if (root.pinnedApps[i] === app)
                return true;
        }
        if (app.appId && app.appId !== "")
            return root.pinnedEntryFor(app.appId) !== null;
        if (app.match && app.match.length > 0 && app.match[0] !== "")
            return root.pinnedEntryFor(app.match[0]) !== null;
        return false;
    }

    function pinApp(app) {
        if (!app || root.isAppPinned(app))
            return false;
        var appId = String(app.appId || (app.match && app.match[0]) || app.name || "");
        if (appId === "")
            return false;
        root.pinnedApps = root.pinnedApps.concat([{
            name: String(app.name || appId),
            cmd: String(app.cmd || appId),
            icon: String(app.icon || appId),
            iconSource: String(app.iconSource || root.resolveIconForAppId(appId)),
            match: [appId],
            appId: appId
        }]);
        root._persistPinned();
        root.refreshDynamicApps();
        return true;
    }

    function unpinApp(app) {
        if (!app)
            return false;
        var keep = [];
        var removed = false;
        for (var i = 0; i < root.pinnedApps.length; i++) {
            var p = root.pinnedApps[i];
            var same = (p === app);
            if (!same && app.appId && app.appId !== "" && root._matches(app.appId, p))
                same = true;
            if (!same && app.match && app.match.length > 0
                    && root._matches(String(app.match[0]), p))
                same = true;
            if (same)
                removed = true;
            else
                keep.push(p);
        }
        if (!removed)
            return false;
        root.pinnedApps = keep;
        root._persistPinned();
        root.refreshDynamicApps();
        return true;
    }

    // Launch a dock entry. Built-ins carry an executable in `cmd`; dynamic and
    // user-pinned entries carry an appId (e.g. com.anthropic.Claude), which is
    // not executable — resolve the DesktopEntry first, then fall back.
    function launchApp(app) {
        if (!app)
            return false;
        if (app.appId && app.appId !== "") {
            var entry = root._desktopEntryFor(app.appId);
            if (entry) {
                entry.execute();
                return true;
            }
        }
        if (app.cmd && app.cmd !== "") {
            Quickshell.execDetached(["sh", "-c", app.cmd]);
            return true;
        }
        return false;
    }

    // Toplevels belonging to one pinned app (0 = not running).
    function windowsFor(app) {
        var out = [];
        var w = root.windows;
        for (var i = 0; i < w.length; i++) {
            if (root._matches(w[i].appId, app))
                out.push(w[i]);
        }
        return out;
    }

    // Windows parked on special:minimized. ToplevelManager drops hidden
    // toplevels, so without this the dock would lose the app icon entirely
    // after minimizing its last window — Windows/macOS keep the item and use a
    // click on it to restore the window.
    property var minimizedClients: []
    property var allClients: []
    property string _minimizedJson: ""
    // Normalised addresses (no 0x prefix) of the windows currently parked on
    // special:minimized. Raw Hyprland events carry the address without 0x, so
    // this lets an event tell us whether the moved/closed window is one of
    // ours: a restore moves the window to a normal workspace, and that
    // movewindow event does not mention special:minimized at all.
    property var _minimizedAddrs: ({})
    // Last known normal workspace id (> 0) for each window address so
    // minimized windows stay bound to their own workspace and never stack onto
    // another workspace when restored or clicked from elsewhere.
    property var _windowWs: ({})
    property bool _minRefreshQueued: false

    function activeWorkspaceId() {
        return (Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id > 0)
            ? Number(Hyprland.focusedWorkspace.id) : 0;
    }

    function _normalizedAddress(a) {
        var s = String(a || "");
        return s.indexOf("0x") === 0 ? s.slice(2) : s;
    }

    function _eventWindowIsMinimized(data) {
        var addr = root._normalizedAddress(String(data || "").split(",")[0]);
        return addr !== "" && root._minimizedAddrs[addr] === true;
    }

    function _applyMinimizedClients(code, text) {
        if (code !== 0)
            return;
        var all;
        try { all = JSON.parse(String(text || "")); } catch (e) { return; }
        if (!all || all.length === undefined)
            return;
        var out = [];
        var allList = [];
        var addrs = {};
        var liveAddrs = {};
        for (var i = 0; i < all.length; i++) {
            var c = all[i];
            if (!c || !c.address)
                continue;
            liveAddrs[c.address] = true;
            var wsName = (c.workspace && c.workspace.name) ? String(c.workspace.name) : "";
            var wsId = (c.workspace && c.workspace.id) ? Number(c.workspace.id) : 0;
            var isMin = (wsName === "special:minimized");
            if (!isMin && wsId > 0)
                root._windowWs[c.address] = wsId;
            var origWs = isMin ? (root._windowWs[c.address] || 0) : wsId;
            allList.push({
                address: c.address,
                class: c.class,
                title: c.title,
                workspaceId: isMin ? 0 : wsId,
                workspaceName: wsName,
                minimized: isMin,
                origWs: origWs
            });
            if (!isMin)
                continue;
            out.push({ address: c.address, class: c.class, title: c.title, origWs: origWs });
            var a = root._normalizedAddress(c.address);
            if (a !== "")
                addrs[a] = true;
        }
        // Drop closed window addresses from _windowWs.
        var nextWs = {};
        for (var k in root._windowWs) {
            if (liveAddrs[k])
                nextWs[k] = root._windowWs[k];
        }
        root._windowWs = nextWs;
        root.allClients = allList;
        var s = JSON.stringify(out);
        // Re-assigning an identical array would rebuild dynamic-app delegates
        // and reset hover state. Only commit a real change.
        if (s !== root._minimizedJson) {
            root._minimizedJson = s;
            root.minimizedClients = out;
        }
        root._minimizedAddrs = addrs;
        if (root._minRefreshQueued) {
            root._minRefreshQueued = false;
            root.refreshMinimized();
        }
    }

    // `hyprctl clients -j` is a couple of KB of JSON; parsing it here avoids
    // spawning `sh` + `jq` on every refresh.
    Process {
        id: minPoll
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector { id: minOut }
        onExited: function (code) { root._applyMinimizedClients(code, minOut.text); }
    }

    // Refresh when the compositor says window/workspace state changed so
    // allClients and _windowWs stay accurate for workspace isolation.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var name = String(event.name || "");
            var data = String(event.data || "");
            var relevant = false;
            var settle = false;
            if (name === "openwindow" || name === "closewindow" || name === "destroywindow"
                    || name === "movewindow" || name === "movewindowv2") {
                relevant = true;
                settle = data.indexOf("special:minimized") !== -1
                      || root._eventWindowIsMinimized(data);
            } else if (name === "createworkspace" || name === "createworkspacev2"
                    || name === "destroyworkspace" || name === "destroyworkspacev2"
                    || name === "activespecial" || name === "activespecialv2") {
                relevant = data.indexOf("special:minimized") !== -1;
                settle = relevant;
            }
            if (relevant) {
                minRefreshTimer.restart();
                if (settle)
                    minSettleTimer.restart();
            }
        }
    }

    // Events arrive in bursts (move + activespecial + destroyworkspace);
    // coalesce them into one refresh.
    Timer {
        id: minRefreshTimer
        interval: 40
        repeat: false
        onTriggered: root.refreshMinimized()
    }

    Timer {
        id: minSettleTimer
        interval: 700
        repeat: false
        onTriggered: root.refreshMinimized()
    }

    // Safety net only: the event stream covers minimise / restore / close, and
    // a 5 s silence costs one short `hyprctl`, versus the old 800 ms poll of
    // three processes (sh + hyprctl + jq).
    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshMinimized()
    }

    function refreshMinimized() {
        if (minPoll.running) {
            // A poll started before this event may return stale data; queue
            // exactly one follow-up instead of dropping the event.
            root._minRefreshQueued = true;
            return;
        }
        minPoll.running = true;
    }

    function minimizedFor(app) {
        if (!app)
            return null;
        for (var i = 0; i < root.minimizedClients.length; i++) {
            var m = root.minimizedClients[i];
            if (m && root._matches(m.class, app))
                return m;
        }
        return null;
    }

    function minimizedCountFor(app) {
        if (!app)
            return 0;
        var n = 0;
        for (var i = 0; i < root.minimizedClients.length; i++) {
            if (root.minimizedClients[i] && root._matches(root.minimizedClients[i].class, app))
                n += 1;
        }
        return n;
    }

    function isRunning(app) {
        return root.windowsFor(app).length > 0 || root.minimizedFor(app) !== null;
    }

    function isFocused(app) {
        var w = root.windowsFor(app);
        for (var i = 0; i < w.length; i++) {
            if (w[i].activated)
                return true;
        }
        return false;
    }

    // Resolve a running appId to a real icon URL via Quickshell icon theme or DesktopEntries.
    function resolveIconForAppId(appId) {
        var raw = String(appId || "").trim();
        if (raw === "")
            return "";
        var low = raw.toLowerCase();
        var direct = Quickshell.iconPath(raw, true);
        if (direct !== "")
            return direct;
        var directLow = Quickshell.iconPath(low, true);
        if (directLow !== "")
            return directLow;

        // Scan DesktopEntries (same proven source as LauncherState)
        if (DesktopEntries && DesktopEntries.applications && DesktopEntries.applications.values) {
            var vals = DesktopEntries.applications.values;
            for (var i = 0; i < vals.length; i++) {
                var e = vals[i];
                if (!e || !e.icon)
                    continue;
                var eid = String(e.id || "").toLowerCase();
                var sc = String(e.startupClass || "").toLowerCase();
                var nm = String(e.name || "").toLowerCase();
                if (eid === low || sc === low || nm === low
                    || (eid !== "" && (eid.indexOf(low) !== -1 || low.indexOf(eid) !== -1))) {
                    var p = Quickshell.iconPath(e.icon, true);
                    if (p !== "")
                        return p;
                }
            }
        }
        return "";
    }

    // Dynamic list of running desktop apps that are NOT in pinnedApps.
    // Kept in a plain property updated by refreshDynamicApps() instead of a
    // binding: a minimized app must keep its dock slot, and ToplevelManager
    // drops hidden toplevels, which would otherwise move the icon.
    property var unpinnedRunningApps: []
    property var _dynamicOrder: []

    function _dynamicEntry(appId) {
        var shortName = appId;
        var parts = appId.split(".");
        if (parts.length > 1)
            shortName = parts[parts.length - 1];
        shortName = shortName.charAt(0).toUpperCase() + shortName.slice(1);
        return {
            name: shortName,
            appId: appId,
            cmd: appId,
            icon: appId,
            iconSource: root.resolveIconForAppId(appId),
            match: [appId],
            pinned: false
        };
    }

    function refreshDynamicApps() {
        var pinned = root.pinnedApps;
        var byKey = {};
        var encountered = [];

        function consider(rawId) {
            var appId = String(rawId || "").trim();
            if (appId === "")
                return;
            var key = appId.toLowerCase();
            if (key === "fcitx" || key === "fcitx5" || key === "ibus-ui-gtk3")
                return;
            for (var p = 0; p < pinned.length; p++) {
                if (root._matches(appId, pinned[p]))
                    return;
            }
            if (byKey[key])
                return;
            byKey[key] = root._dynamicEntry(appId);
            encountered.push(key);
        }

        var wins = root.windows;
        for (var i = 0; i < wins.length; i++) {
            if (wins[i])
                consider(wins[i].appId);
        }
        for (var m = 0; m < root.minimizedClients.length; m++) {
            var mc = root.minimizedClients[m];
            if (mc)
                consider(mc.class);
        }

        var order = [];
        for (var o = 0; o < root._dynamicOrder.length; o++) {
            var kept = root._dynamicOrder[o];
            if (byKey[kept] && order.indexOf(kept) === -1)
                order.push(kept);
        }
        for (var e = 0; e < encountered.length; e++) {
            if (order.indexOf(encountered[e]) === -1)
                order.push(encountered[e]);
        }
        root._dynamicOrder = order;

        var out = [];
        for (var k = 0; k < order.length; k++)
            out.push(byKey[order[k]]);
        // Same identities in the same order -> keep the existing array so the
        // dynamic Repeater does not recreate its delegates (which resets the
        // hover state and replays entry animations).
        var same = out.length === root.unpinnedRunningApps.length;
        if (same) {
            for (var q = 0; q < out.length; q++) {
                if (String(out[q].appId) !== String(root.unpinnedRunningApps[q].appId)) {
                    same = false;
                    break;
                }
            }
        }
        if (!same)
            root.unpinnedRunningApps = out;
    }

    onWindowsChanged: root.refreshDynamicApps()
    onMinimizedClientsChanged: root.refreshDynamicApps()
    // _loadPinned() ends with refreshDynamicApps(), so one handler covers both.
    Component.onCompleted: {
        root._loadPinned();
        pinLoader.running = true;
    }

    function appByName(name) {
        var p = root.pinnedApps;
        for (var i = 0; i < p.length; i++) {
            if (p[i].name === name)
                return p[i];
        }
        var u = root.unpinnedRunningApps;
        for (var j = 0; j < u.length; j++) {
            if (u[j].name === name || u[j].appId === name)
                return u[j];
        }
        return null;
    }

    function label(t) {
        if (!t)
            return "?";
        var title = String(t.title || "");
        return title !== "" ? title : String(t.appId || "?");
    }

    function appLabel(t) {
        return t ? String(t.appId || "") : "";
    }

    // ---- hover preview ------------------------------------------------------
    property string hoveredName: ""
    property string previewName: ""
    // Set by a dock click: keep the hover preview closed until the pointer
    // leaves the icon (macOS hides previews after a click).
    property bool previewSuppressed: false
    property var previewWindows: []
    // Screen-space centre of the hovered dock icon; the preview panel centres
    // itself on it (clamped to the screen).
    property real anchorCenter: 0
    // Last cursor sample: true while the pointer is over the dock slot, the
    // travel corridor between the slot and the card, or the card itself.
    // DockPreview's watchdog updates this; the hide timer consults it before
    // clearing, so moving from the icon up onto the card never dismisses the
    // preview mid-travel.
    property bool previewCursorKeep: false

    function suppressPreview() {
        root.previewSuppressed = true;
        root.clearPreview();
    }

    function requestPreview(name, center) {
        // The context menu owns the area above the dock: no hover thumbnail
        // may appear while it is open.
        if (root.previewSuppressed || root.menuName !== "")
            return false;
        var app = root.appByName(name);
        var w = root.windowsFor(app);
        if (w.length === 0) {
            root.clearPreview();
            return false;
        }
        root.previewName = name;
        root.previewWindows = w;
        root.anchorCenter = center;
        return true;
    }

    Timer {
        id: previewHideTimer
        interval: 220
        repeat: false
        onTriggered: {
            // The cursor sample may have been taken while the pointer was
            // still on the icon or in the icon->card corridor; in that case
            // the watchdog will schedule another hide once it really leaves.
            if (root.previewCursorKeep)
                return;
            root.clearPreview();
        }
    }

    function scheduleClearPreview() {
        previewHideTimer.restart();
    }

    function cancelClearPreview() {
        previewHideTimer.stop();
    }

    function clearPreview() {
        previewHideTimer.stop();
        root.previewCursorKeep = false;
        root.previewName = "";
        root.previewWindows = [];
    }

    // Focus a window the way a taskbar/Dock click does on Windows and macOS:
    // raise + focus, but never move the pointer.
    //
    // Hyprland's `focuswindow`-style dispatcher warps the cursor to the window
    // centre (measured: hl.dsp.focus({window = ...}) moved the pointer to the
    // exact centre). misc.focus_on_activate = true makes the Wayland xdg
    // activation request focus the window instead, which leaves the pointer
    // alone. The dispatch is kept only as a last resort for the rare client
    // whose activation request is refused, and is skipped for pointer comfort
    // whenever activate() succeeds.
    function activateWindow(t) {
        if (!t)
            return false;
        // Toplevel.activate() returns void, so its success cannot be read
        // back synchronously; with focus_on_activate = true the compositor
        // focuses on activation. Only a throwing call falls back to the
        // cursor-warping dispatcher.
        try {
            t.activate();
            return true;
        } catch (e) {
        }
        var appId = String(t.appId || "");
        if (appId === "")
            return false;
        Quickshell.execDetached(["hyprctl", "dispatch",
            "hl.dsp.focus({window = \"class:" + appId + "\"})"]);
        return true;
    }

    // Restore one window from special:minimized to the monitor's active normal
    // workspace. Hyprland.focusedWorkspace must not be used here: while a
    // special workspace is showing, the focused object can be that special,
    // and moving the window back onto special:minimized is then a no-op.
    property string lastRestoreCmd: ""

    function restoreMinimized(addr) {
        if (!addr || addr === "")
            return false;
        var origWs = root._windowWs[addr] || 0;
        var wsExpr = origWs > 0 ? String(origWs) : "$(hyprctl activeworkspace -j | jq -r .id)";
        var cmd = "ws=" + wsExpr + "; "
            + "hyprctl dispatch \"hl.dsp.focus({workspace = \\\"$ws\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:" + addr + "\\\", "
            + "workspace = \\\"$ws\\\", follow = false})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + addr + "\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + addr + "\\\", "
            + "mode = \\\"top\\\"})\" >/dev/null";
        root.lastRestoreCmd = cmd;
        Quickshell.execDetached(["sh", "-c", cmd]);
        root.refreshMinimized();
        return true;
    }

    // Track recent minimizeAll() calls by class + workspace so rapid
    // click-to-toggle on the same workspace still restores immediately.
    property var _pendingMinimizeUntil: ({})

    function _wasJustMinimized(app, wsId) {
        var cls = root._classFor(app).toLowerCase();
        if (cls === "")
            return false;
        var entry = root._pendingMinimizeUntil[cls];
        if (!entry || Date.now() >= entry.until)
            return false;
        return wsId <= 0 || entry.ws <= 0 || entry.ws === wsId;
    }

    function _clearPendingMinimize(app) {
        var cls = root._classFor(app).toLowerCase();
        if (cls !== "" && root._pendingMinimizeUntil[cls])
            delete root._pendingMinimizeUntil[cls];
    }

    // Restore minimized windows of `app` strictly onto `targetWs` (never
    // pulling minimized windows that belong to a different workspace).
    function restoreAllMinimized(app, targetWs) {
        if (!app)
            return false;
        root._clearPendingMinimize(app);
        var ws = (targetWs && targetWs > 0) ? Number(targetWs) : root.activeWorkspaceId();
        var addrs = [];
        for (var i = 0; i < root.minimizedClients.length; i++) {
            var m = root.minimizedClients[i];
            if (!m || !m.address || !root._matches(m.class, app))
                continue;
            if (ws > 0 && m.origWs > 0 && m.origWs !== ws)
                continue;
            addrs.push(m.address);
        }
        if (addrs.length > 0) {
            var wsAssign = ws > 0 ? ("ws=" + ws) : "ws=$(hyprctl activeworkspace -j | jq -r .id)";
            var lines = [wsAssign];
            for (var j = 0; j < addrs.length; j++) {
                var a = addrs[j];
                lines.push("hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:" + a + "\\\", "
                    + "workspace = \\\"$ws\\\", follow = false})\" >/dev/null");
            }
            var last = addrs[addrs.length - 1];
            lines.push("hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + last + "\\\"})\" >/dev/null");
            lines.push("hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + last + "\\\", "
                + "mode = \\\"top\\\"})\" >/dev/null");
            var cmd = lines.join("; ");
            root.lastRestoreCmd = cmd;
            Quickshell.execDetached(["sh", "-c", cmd]);

            // Optimistically drop restored entries so the very next click can
            // toggle back to minimize without waiting on the async poll.
            var kept = [];
            var keptAddrs = {};
            for (var k = 0; k < root.minimizedClients.length; k++) {
                var mc = root.minimizedClients[k];
                if (mc && addrs.indexOf(mc.address) === -1) {
                    kept.push(mc);
                    var na = root._normalizedAddress(mc.address);
                    if (na !== "")
                        keptAddrs[na] = true;
                }
            }
            root._minimizedJson = JSON.stringify(kept);
            root.minimizedClients = kept;
            root._minimizedAddrs = keptAddrs;
            minRefreshTimer.restart();
            return true;
        }

        // Rapid double-click fallback before minimizedClients refreshed.
        var cls = root._classFor(app);
        if (cls === "")
            return false;
        var fbWs = ws > 0 ? ("ws=" + ws) : "ws=$(hyprctl activeworkspace -j | jq -r .id)";
        var fb = fbWs + "; last=''; "
            + "for a in $(hyprctl clients -j | jq -r '.[] | select(.workspace.name==\"special:minimized\" and .class==\""
            + cls + "\") | .address'); do "
            + "hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:$a\\\", workspace = \\\"$ws\\\", follow = false})\" >/dev/null; "
            + "last=$a; done; "
            + "if [ -n \"$last\" ]; then "
            + "hyprctl dispatch \"hl.dsp.focus({window = \\\"address:$last\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:$last\\\", mode = \\\"top\\\"})\" >/dev/null; fi";
        root.lastRestoreCmd = fb;
        Quickshell.execDetached(["sh", "-c", fb]);
        minRefreshTimer.restart();
        return true;
    }

    // Focus and raise a specific window on the current workspace (no warp).
    function focusAddress(addr) {
        if (!addr || addr === "")
            return false;
        var cmd = "hyprctl dispatch \"hl.dsp.focus({window = \\\"address:" + addr + "\\\"})\" >/dev/null; "
            + "hyprctl dispatch \"hl.dsp.window.alter_zorder({window = \\\"address:" + addr + "\\\", "
            + "mode = \\\"top\\\"})\" >/dev/null";
        Quickshell.execDetached(["sh", "-c", cmd]);
        return true;
    }

    // Workspace-isolated Windows-style taskbar click semantics:
    //   1. If `app` only exists on ANOTHER workspace -> switch directly to that
    //      workspace ONLY (do not minimize, do not restore/open UI, do not
    //      pull windows across workspaces). Subsequent clicks on that workspace
    //      follow the normal toggle loop below.
    //   2. On current workspace, all windows minimized -> restore onto current
    //      workspace & focus.
    //   3. On current workspace, currently focused -> minimize only this app's
    //      windows on the current workspace.
    //   4. On current workspace, visible & unfocused -> focus & raise.
    function activateApp(app) {
        if (!app)
            return false;
        var curWs = root.activeWorkspaceId();
        var onCurVisible = [];
        var onCurMin = [];
        var otherVisible = [];
        var otherMin = [];

        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (!c || !root._matches(c.class, app))
                continue;
            if (c.minimized) {
                if (curWs <= 0 || c.origWs <= 0 || c.origWs === curWs)
                    onCurMin.push(c);
                else
                    otherMin.push(c);
            } else if (c.workspaceId > 0) {
                if (curWs <= 0 || c.workspaceId === curWs)
                    onCurVisible.push(c);
                else
                    otherVisible.push(c);
            }
        }

        // Cross-workspace click: switch workspace only, never mix layers or
        // trigger minimize/restore UI during the switch.
        if (onCurVisible.length === 0 && onCurMin.length === 0
                && !root._wasJustMinimized(app, curWs)
                && (otherVisible.length > 0 || otherMin.length > 0)) {
            var targetWs = otherVisible.length > 0 ? otherVisible[0].workspaceId : otherMin[0].origWs;
            Quickshell.execDetached(["hyprctl", "dispatch",
                "hl.dsp.focus({workspace = \"" + targetWs + "\"})"]);
            return true;
        }

        // Same workspace: normal Windows-style toggle loop.
        if (root._wasJustMinimized(app, curWs)
                || (onCurVisible.length === 0 && onCurMin.length > 0))
            return root.restoreAllMinimized(app, curWs);
        if (root.isFocused(app))
            return root.minimizeAll(app, curWs);
        if (onCurVisible.length > 0)
            return root.focusAddress(onCurVisible[0].address);

        // Fallback if allClients has not finished initial poll yet.
        var w = root.windowsFor(app);
        var m = root.minimizedFor(app);
        if (m && w.length <= root.minimizedCountFor(app))
            return root.restoreAllMinimized(app, curWs);
        if (w.length > 0)
            return root.activateWindow(w[0]);
        if (m)
            return root.restoreAllMinimized(app, curWs);
        return false;
    }

    // ---- context menu -------------------------------------------------------
    // A right-click on a dock slot opens a self-drawn menu in its own layer
    // surface (panels/DockMenu.qml). Coordinates are screen-space, the menu
    // clamps itself to the monitor.
    property string menuName: ""
    property real menuX: 0
    property real menuY: 0

    function openMenu(name, x, y) {
        var app = root.appByName(name);
        if (!app)
            return false;
        root.clearPreview();
        // Keep hover previews suppressed for as long as the menu is open;
        // otherwise the hover timer re-arms 380 ms later and the thumbnail
        // pops back up on top of the menu.
        root.previewSuppressed = true;
        // Coordinates first: menuName makes the popup "ready", and it latches
        // its position at that moment.
        root.menuX = x;
        root.menuY = y;
        root.menuName = name;
        return true;
    }

    function closeMenu() {
        root.menuName = "";
        root.previewSuppressed = false;
    }

    // Menu rows for one app. `enabled` is evaluated here so the QML side only
    // has to render the list.
    function menuItems(name) {
        var app = root.appByName(name);
        if (!app)
            return [];
        var running = root.isRunning(app);
        var pinnedNow = root.isAppPinned(app);
        return [
            { key: "new",       label: "New Window",    enabled: true },
            pinnedNow
                ? { key: "unpin", label: "Unpin from Dock", enabled: true }
                : { key: "pin",   label: "Pin to Dock",     enabled: true },
            { key: "minimize",  label: "Minimize All",  enabled: running },
            { key: "quit",      label: "Quit App",      enabled: running }
        ];
    }

    function runMenuAction(key) {
        var name = root.menuName;
        var app = root.appByName(name);
        root.closeMenu();
        if (!app)
            return false;
        if (key === "new") {
            // Dynamic and user-pinned entries carry the appId as `cmd`, which
            // is not an executable name; launchApp resolves the DesktopEntry.
            root.launchApp(app);
            return true;
        }
        if (key === "pin") {
            root.pinApp(app);
            return true;
        }
        if (key === "unpin") {
            root.unpinApp(app);
            return true;
        }
        if (key === "minimize") {
            root.minimizeAll(app);
            return true;
        }
        if (key === "quit") {
            root.quitApp(app);
            return true;
        }
        return false;
    }

    // ---- window actions -----------------------------------------------------
    // Real Hyprland class for a pinned app: taken from a live toplevel appId,
    // NOT from the match list. Hyprland's class: selector is case-sensitive
    // (measured: class:thunar -> "window not found", class:Thunar -> ok), so
    // using the lowercase matcher silently moved nothing.
    function _classFor(app) {
        var w = root.windowsFor(app);
        if (w.length > 0)
            return String(w[0].appId || "");
        for (var i = 0; i < root.allClients.length; i++) {
            var c = root.allClients[i];
            if (c && c.class && root._matches(c.class, app))
                return String(c.class);
        }
        // Dynamic entries know their class even when only minimized windows
        // remain (ToplevelManager may have dropped the toplevel already).
        if (app && app.appId)
            return String(app.appId);
        return "";
    }

    function _desktopEntryFor(appId) {
        var low = String(appId || "").toLowerCase();
        if (low === "" || !DesktopEntries.applications || !DesktopEntries.applications.values)
            return null;
        var vals = DesktopEntries.applications.values;
        for (var i = 0; i < vals.length; i++) {
            var e = vals[i];
            if (!e)
                continue;
            var eid = String(e.id || "").toLowerCase();
            var sc = String(e.startupClass || "").toLowerCase();
            var nm = String(e.name || "").toLowerCase();
            if (eid === low || sc === low || nm === low
                || (eid !== "" && (eid.indexOf(low) !== -1 || low.indexOf(eid) !== -1)))
                return e;
        }
        return null;
    }

    // Moves every window of the app to special:minimized (the dock's restore
    // slots pick them up) and bounces the icon.
    //
    // A single class: selector only moves the FIRST matching window (measured:
    // 4 Thunar windows -> only 1 landed in special:minimized), so iterate the
    // addresses from hyprctl clients -j instead.
    function minimizeAll(app, onlyWs) {
        var cls = root._classFor(app);
        if (cls === "")
            return false;
        var ws = (onlyWs && onlyWs > 0) ? Number(onlyWs) : 0;
        root._pendingMinimizeUntil[cls.toLowerCase()] = { until: Date.now() + 450, ws: ws };
        root.bounce(app.name);
        var filter = ws > 0
            ? (".class==\"" + cls + "\" and .workspace.id==" + ws)
            : (".class==\"" + cls + "\"");
        Quickshell.execDetached(["sh", "-c",
            "hyprctl clients -j | jq -r '.[] | select(" + filter + ") | .address' | "
            + "while read a; do hyprctl dispatch \"hl.dsp.window.move({window = \\\"address:$a\\\", "
            + "workspace = \\\"special:minimized\\\", follow = false})\" >/dev/null; done"]);
        minRefreshTimer.restart();
        return true;
    }

    // Closes every window of the app, then kills a leftover process (some
    // apps keep a tray-only instance alive after their last window closes).
    function quitApp(app) {
        var cls = root._classFor(app);
        root.bounce(app.name);
        if (cls !== "") {
            // Same reason as minimizeAll: close every window, not just one.
            Quickshell.execDetached(["sh", "-c",
                "hyprctl clients -j | jq -r '.[] | select(.class==\"" + cls + "\") | .address' | "
                + "while read a; do hyprctl dispatch \"hl.dsp.window.close({window = \\\"address:$a\\\"})\" >/dev/null; done"]);
        }
        // Process cleanup for apps that keep a tray/daemon instance alive after
        // their last window closes. `-i` matters: Thunar's process name is
        // "Thunar" (capital T), so a case-sensitive `pkill -x thunar` matched
        // nothing at all (verified with /proc/<pid>/comm).
        var cmd = String(app.cmd);
        Quickshell.execDetached(["sh", "-c",
            "sleep 1.2; pkill -i -x " + cmd + " 2>/dev/null || true"]);
        return true;
    }

    // ---- minimize bounce ----------------------------------------------------
    // Set to the pinned app name for ~420ms; Dock.qml animates the icon scale.
    property string bounceName: ""
    property int bounceSeq: 0

    function bounce(name) {
        root.bounceName = name;
        root.bounceSeq = root.bounceSeq + 1;
        bounceTimer.restart();
    }

    // Used by the CMD+M keybind: the Hyprland side only knows the window class,
    // so map it back onto a pinned app (prefix/exact match, same rules as
    // windowsFor) and bounce that icon. Unknown classes are ignored on purpose.
    function bounceForClass(cls) {
        var c = String(cls || "");
        if (c === "")
            return false;
        var p = root.pinnedApps;
        for (var i = 0; i < p.length; i++) {
            if (root._matches(c, p[i])) {
                root.bounce(p[i].name);
                return true;
            }
        }
        return false;
    }

    Timer {
        id: bounceTimer
        interval: 420
        repeat: false
        onTriggered: root.bounceName = ""
    }

    // ---- probing ------------------------------------------------------------
    function snapshot() {
        var names = [];
        for (var i = 0; i < root.pinnedApps.length; i++) {
            var app = root.pinnedApps[i];
            names.push({
                name: app.name,
                running: root.isRunning(app),
                focused: root.isFocused(app),
                windows: root.windowsFor(app).length
            });
        }
        return JSON.stringify({
            toplevels: root.windows.length,
            pinned: names,
            hovered: root.hoveredName,
            preview: root.previewName,
            previewCount: root.previewWindows.length,
            anchorCenter: root.anchorCenter,
            menu: root.menuName,
            menuX: root.menuX,
            menuY: root.menuY,
            bounce: root.bounceName,
            bounceSeq: root.bounceSeq
        });
    }
}
